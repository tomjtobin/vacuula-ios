import Foundation
import SwiftUI
import UIKit
import UserNotifications
import VacuulaCore

@MainActor
final class AppStore: ObservableObject {
    enum Connection { case searching, connecting, choose, manual, failed, unreachable, connected }
    @Published var connection: Connection = .searching
    @Published var candidates = [ServerIdentity]()
    @Published var candidateErrors = [String: String]()
    @Published var server: ServerIdentity?
    @Published var serverInfo: ServerInfo?
    @Published var savedAddresses = SavedServerAddresses()
    @Published var activeRoute: SavedServerAddresses.Kind?
    @Published var routeErrors: [SavedServerAddresses.Kind: String] = [:]
    @Published var connectionDetail: String?
    @Published var robots = [Robot]()
    @Published var selectedID: String?
    @Published var state: RobotState?
    @Published var observedAt: Date?
    /// False while `state` is the last session’s status, shown before the robot answers.
    @Published var stateConfirmed = true
    @Published var maps = [FloorMap]()
    @Published var roomBoundaries = [Boundary]()
    @Published var roomsReady = false
    @Published var roomsError: String?
    @Published var startingRoomName: String?
    private var roomStartSent = false
    @Published var notice: String?
    @Published var connectionMessage: String?
    @Published var pending: String?
    @Published var refreshing = false
    @Published var mapRotation: MapRotation = .degrees0 { didSet { if !demo { mapRotation.save(defaults: defaults) } } }
    @Published var mode = "eco" { didSet { saveCleaningPreferences() } }
    @Published var gentle = false { didSet { saveCleaningPreferences() } }
    @Published var isActive = true
    @Published var requiresReconciliation = false
    @Published var cleaningHistory = [CleaningRecord]()
    @Published var historyLoading = false
    @Published var historyLoaded = false
    @Published var historyError: String?
    @Published var requestedAreas = [String: RequestedAreaEstimate]()
    @Published var areaEstimateError: String?
    @Published var schedules = [CleaningSchedule]()
    @Published var gen3Events = [Gen3ScheduleEvent]()
    @Published var scheduleLoaded = false
    @Published var scheduleLoading = false
    @Published var scheduleError: String?
    @Published var scheduleNeedsRefresh = false
    @Published var scheduleEnabled = true
    @Published var activity = ActivityTimeline()
    @Published var activityLoading = false
    @Published var activityLoaded = false
    @Published var activityError: String?
    @Published var nextActivityCursor: Int64?
    @Published var activityBanner: RobotNotification?
    @Published var showActivity = false
    @Published var focusedActivityID: Int64?
    private var restoringCleaningPreferences = false
    private var historyUpdatedAt: Date?
    private var bannerTask: Task<Void, Never>?
    private let discovery = ServerDiscovery()
    private var lifecycleTask: Task<Void, Never>?
    private var inventoryTask: Task<Void, Never>?
    private var robotTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var scheduleReadTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var session = UUID()
    private var robotSession = UUID()
    private let defaults: UserDefaults
    private let homeServerKey = "home-server"
    @Published private(set) var demo: Bool
    let readOnly: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        demo = ProcessInfo.processInfo.arguments.contains("--demo")
        readOnly = ProcessInfo.processInfo.arguments.contains("--read-only")
        mapRotation = MapRotation.load(defaults: defaults)
        savedAddresses = SavedServerAddresses.load(defaults: defaults)
    }
    var robot: Robot? { robots.first { $0.id == selectedID } }
    var activeMap: FloorMap? { robot.flatMap { FloorMap.active(in: maps, generation: $0.type) } }
    var roomCleanActivity: RoomCleanActivity? {
        guard let state else { return nil }
        return RoomCleanReadiness.activity(state: state.state, action: state.action)
    }
    var cleanableRooms: [Boundary] { roomBoundaries.filter(\.isRoom) }
    var api: VacuulaAPI? { demo ? nil : server.map { VacuulaAPI(origin: $0.origin) } }
    var isFresh: Bool { stateConfirmed && (observedAt.map { Date().timeIntervalSince($0) < 60 } ?? false) }
    var canControl: Bool { isActive && !demo && !readOnly && !requiresReconciliation && robot?.connected == true && robot?.supported == true && isFresh && pending == nil && !refreshing }
    var saved: ServerIdentity? {
        guard let data = defaults.data(forKey: "server") else { return nil }
        return try? JSONDecoder().decode(ServerIdentity.self, from: data)
    }
    private var selectionKey: String { "robot:" + (server?.origin.absoluteString ?? "") }
    private var activityReadKey: String { "activity-read:" + (server?.origin.absoluteString ?? "") + ":" + (selectedID ?? "") }

    private func saveCleaningPreferences() {
        guard !restoringCleaningPreferences, !demo, let origin = server?.origin, let selectedID else { return }
        CleaningPreferences(mode: mode, gentle: gentle).save(defaults: defaults, server: origin, robotID: selectedID)
    }
    private func restoreCleaningPreferences() {
        restoringCleaningPreferences = true
        defer { restoringCleaningPreferences = false }
        let value: CleaningPreferences
        if let origin = server?.origin, let selectedID {
            value = CleaningPreferences.load(defaults: defaults, server: origin, robotID: selectedID)
        } else { value = .init() }
        mode = value.mode; gentle = value.gentle
    }
    var canEditSchedule: Bool {
        let generation = robot?.type == "neato.gen4" || robot?.type == "neato.gen3"
        return isActive && !readOnly && generation && robot?.connected == true && pending == nil && !scheduleLoading && scheduleLoaded && scheduleError == nil && !scheduleNeedsRefresh
    }
    private func resetSchedule() {
        scheduleReadTask?.cancel(); scheduleReadTask = nil
        restoreCleaningPreferences(); historyUpdatedAt = nil
        cleaningHistory = []; historyLoading = false; historyLoaded = false; historyError = nil
        requestedAreas = [:]; areaEstimateError = nil
        schedules = []; gen3Events = []; scheduleLoaded = false; scheduleLoading = false; scheduleError = nil; scheduleNeedsRefresh = false; scheduleEnabled = true
    }
    func areaUnavailableReason(_ record: CleaningRecord) -> String {
        if historyLoading { return "Estimating requested area…" }
        return areaEstimateError ?? "The requested saved map or rooms could not be identified."
    }
    private func calculateRequestedAreas(_ records: [CleaningRecord], maps: [SavedMapArea]) async -> [String: RequestedAreaEstimate] {
        await Task.detached(priority: .utility) {
            var results = [String: RequestedAreaEstimate]()
            for record in records {
                if Task.isCancelled { break }
                results[record.id] = SavedMapArea.estimate(record: record, maps: maps)
            }
            return results
        }.value
    }
    func refreshHistory() async {
        guard isActive, !historyLoading else { return }
        if demo {
            if !historyLoaded {
                let demoSession = robotSession
                cleaningHistory = CleaningRecord.sessions((try? DemoContent.history()) ?? [], robot: "preview")
                if let map = try? DemoContent.floor(), let raster = try? DemoContent.raster(),
                   let zones = try? DemoContent.boundaries(), let saved = try? SavedMapArea(map: map, raster: raster, boundaries: zones) {
                    let areas = await calculateRequestedAreas(cleaningHistory, maps: [saved])
                    guard demo, robotSession == demoSession else { return }
                    requestedAreas = areas
                }
                guard demo, robotSession == demoSession else { return }
                historyLoaded = true
            }
            return
        }
        guard let api, let robot, robot.type == "neato.gen4" || robot.type == "neato.gen3" else { return }
        let token = robotSession
        historyLoading = true; historyError = nil
        defer { if token == robotSession { historyLoading = false } }
        do {
            let value = try await api.cleaningHistory(robot)
            try assertCurrent(token)
            cleaningHistory = value; historyLoaded = true; historyUpdatedAt = Date()
            requestedAreas = [:]; areaEstimateError = nil
            guard robot.type == "neato.gen4" else { return }
            do {
                let floors = try await api.maps(robot)
                try assertCurrent(token)
                var savedMaps = [SavedMapArea]()
                for floor in floors {
                    async let raster = api.map(robot, map: floor)
                    async let zones = api.boundaries(robot, map: floor)
                    let (image, boundaries) = try await (raster, zones)
                    try assertCurrent(token)
                    let saved = try await Task.detached(priority: .utility) { try SavedMapArea(map: floor, raster: image, boundaries: boundaries) }.value
                    savedMaps.append(saved)
                }
                let estimates = await calculateRequestedAreas(value, maps: savedMaps)
                try assertCurrent(token)
                requestedAreas = estimates
            } catch {
                if token == robotSession, !Task.isCancelled, !RequestFailure.isCancellation(error) {
                    areaEstimateError = "Saved map area couldn’t be loaded. Pull to refresh to try again."
                }
            }
        } catch {
            if token == robotSession, !Task.isCancelled, !RequestFailure.isCancellation(error) {
                historyError = "Cleaning history couldn’t be loaded. " + error.localizedDescription
            }
        }
    }
    func loadSchedule() {
        guard scheduleReadTask == nil, !scheduleLoading else { return }
        let token = robotSession
        scheduleReadTask = Task {
            defer { if token == robotSession { scheduleReadTask = nil } }
            while !Task.isCancelled, token == robotSession, refreshing {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled, token == robotSession else { return }
            await refreshSchedule()
        }
    }
    func refreshSchedule() async {
        if demo {
            if ProcessInfo.processInfo.arguments.contains("--demo-schedule-loading") { scheduleLoading = true; return }
            if ProcessInfo.processInfo.arguments.contains("--demo-schedule-error") { scheduleError = "The robot couldn’t be reached. Try again when it reconnects."; scheduleNeedsRefresh = true; return }
            scheduleLoaded = true; return
        }
        guard isActive, !scheduleLoading, pending == nil, let api, let robot, robot.connected, robot.type == "neato.gen4" || robot.type == "neato.gen3" else { return }
        let token = robotSession
        scheduleLoading = true; scheduleError = nil; scheduleNeedsRefresh = true
        defer { if token == robotSession { scheduleLoading = false } }
        do {
            if robot.type == "neato.gen3" {
                let result = try await api.gen3Schedule(robot)
                try assertCurrent(token)
                gen3Events = result.events; scheduleEnabled = result.enabled; scheduleLoaded = true; scheduleNeedsRefresh = false; scheduleError = nil
            } else {
                let result = try await api.schedule(robot)
                try assertCurrent(token)
                schedules = result.events; scheduleEnabled = result.enabled; scheduleLoaded = true; scheduleNeedsRefresh = false; scheduleError = nil
            }
        } catch {
            if token == robotSession, !Task.isCancelled, !RequestFailure.isCancellation(error) {
                scheduleError = "The schedule couldn’t be loaded. Check the robot connection and try again. " + error.localizedDescription
            }
        }
    }
    /// Writes once, then reads back. An ambiguous result requires an explicit refresh before another write.
    func saveSchedule(_ event: CleaningSchedule?, deleting id: String? = nil) async -> Bool {
        guard canEditSchedule, let robot else { return false }
        let token = robotSession
        pending = "Saving schedule…"; scheduleError = nil
        defer { if token == robotSession { pending = nil } }
        do {
            let payload: [String: Any]
            if let id { payload = ["ability": "scheduling.delete", "id": id] }
            else if let event { payload = try event.updatePayload() }
            else { return false }
            if demo {
                if let id { schedules.removeAll { $0.id == id } }
                else if var event {
                    event.id = event.id ?? UUID().uuidString
                    schedules.removeAll { $0.id == event.id }; schedules.append(event)
                }
                return true
            }
            guard let api else { return false }
            try assertCurrent(token)
            try await api.command(robot, payload: payload)
            try assertCurrent(token)
            let result = try await api.schedule(robot)
            try assertCurrent(token)
            schedules = result.events; scheduleEnabled = result.enabled; scheduleLoaded = true
            let confirmed = id.map { deleted in !result.events.contains { $0.id == deleted } } ?? event.map { expected in result.events.contains { expected.matches($0) } } ?? false
            guard confirmed else { throw ClientError.message("The robot’s saved schedule didn’t match the change.") }
            return true
        } catch {
            if token == robotSession {
                scheduleNeedsRefresh = true
                scheduleError = "Couldn’t confirm the saved schedule. Refresh and check the list before trying again. " + (RequestFailure.isCancellation(error) ? "The connection changed while saving." : error.localizedDescription)
            }
            return false
        }
    }
    func saveGen3Schedule(_ events: [Gen3ScheduleEvent]) async -> Bool {
        guard canEditSchedule, let robot, robot.type == "neato.gen3", !demo else { return false }
        let token = robotSession
        pending = "Saving schedule…"; scheduleError = nil
        defer { if token == robotSession { pending = nil } }
        do {
            guard let api else { return false }
            for event in events { try event.validate() }
            try assertCurrent(token)
            try await api.replaceGen3Schedule(robot, events: events)
            try assertCurrent(token)
            let result = try await api.gen3Schedule(robot)
            try assertCurrent(token)
            gen3Events = result.events; scheduleEnabled = result.enabled; scheduleLoaded = true
            guard Gen3ScheduleEvent.sameList(result.events, events) else { throw ClientError.message("The robot’s saved schedule didn’t match the change.") }
            return true
        } catch {
            if token == robotSession {
                scheduleNeedsRefresh = true
                scheduleError = "Couldn’t confirm the saved schedule. Refresh and check the list before trying again. " + (RequestFailure.isCancellation(error) ? "The connection changed while saving." : error.localizedDescription)
            }
            return false
        }
    }
    func setGen3ScheduleEnabled(_ enabled: Bool) async -> Bool {
        guard canEditSchedule, let robot, robot.type == "neato.gen3", !demo else { return false }
        let token = robotSession
        pending = enabled ? "Turning schedule on…" : "Turning schedule off…"; scheduleError = nil
        defer { if token == robotSession { pending = nil } }
        do {
            guard let api else { return false }
            try assertCurrent(token)
            try await api.setGen3ScheduleEnabled(robot, enabled)
            try assertCurrent(token)
            let result = try await api.gen3Schedule(robot)
            try assertCurrent(token)
            gen3Events = result.events; scheduleEnabled = result.enabled; scheduleLoaded = true
            guard result.enabled == enabled else { throw ClientError.message("The robot’s saved schedule didn’t match the change.") }
            return true
        } catch {
            if token == robotSession {
                scheduleNeedsRefresh = true
                scheduleError = "Couldn’t confirm the saved schedule. Refresh and check the list before trying again. " + (RequestFailure.isCancellation(error) ? "The connection changed while saving." : error.localizedDescription)
            }
            return false
        }
    }

    private func resetActivity() {
        dismissActivityBanner()
        let ids = defaults.data(forKey: activityReadKey).flatMap { try? JSONDecoder().decode([Int64].self, from: $0) } ?? []
        activity = ActivityTimeline(readIDs: Set(ids))
        activityLoaded = false; activityLoading = false; activityError = nil; nextActivityCursor = nil
        activityBaseline = nil
    }
    func markActivityRead(_ id: Int64? = nil) {
        if let id, activity.readIDs.contains(id) || !activity.items.contains(where: { $0.id == id }) { return }
        if let id { activity.markRead(id) } else { activity.markAllRead() }
        guard !demo else { return }
        if let data = try? JSONEncoder().encode(Array(activity.readIDs)) { defaults.set(data, forKey: activityReadKey) }
    }
    func refreshActivity(older: Bool = false) async {
        guard !demo, !activityLoading, let api, let robot, robot.type == "neato.gen4" || robot.type == "neato.gen3" else { return }
        if older && nextActivityCursor == nil { return }
        let token = robotSession
        let cursor = older ? nextActivityCursor : nil
        activityLoading = true
        defer { if token == robotSession { activityLoading = false } }
        do {
            let page = try await api.notifications(robot, before: cursor)
            guard token == robotSession, !Task.isCancelled else { return }
            activity.merge(page.notifications, robot: robot.id)
            nextActivityCursor = page.nextBefore
            activityLoaded = true; activityError = nil
        } catch {
            if token == robotSession, !Task.isCancelled {
                if Self.missingActivityHistory(error) {
                    activityLoaded = true
                    activityError = nil
                } else {
                    activityError = "Activity couldn’t be refreshed. Check the server connection and try again."
                }
            }
        }
    }
    private func receiveNotification(_ item: RobotNotification, token: UUID) {
        guard token == robotSession, item.robot == selectedID, isActive else { return }
        let added = activity.merge([item], robot: item.robot)
        if !demo, let notice = SystemEventNotice.live(item: item, wasNew: !added.isEmpty, historyReady: activityLoaded) {
            Task { await SystemAlerts.shared.deliver(notice) }
        }
        guard !added.isEmpty, activityLoaded, !showActivity,
              let date = item.date, abs(date.timeIntervalSinceNow) < 120 else { return }
        bannerTask?.cancel(); activityBanner = item
        UIAccessibility.post(notification: .announcement, argument: item.presentation.title)
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled else { return }
            activityBanner = nil
        }
    }
    func dismissActivityBanner() { bannerTask?.cancel(); bannerTask = nil; activityBanner = nil }
    func openActivity(event id: Int64? = nil) {
        dismissActivityBanner()
        focusedActivityID = id
        showActivity = true
    }

    func start() {
        guard lifecycleTask == nil else { return }
        lifecycleTask = Task {
            if demo { loadDemo(); return }
            if ProcessInfo.processInfo.arguments.contains("--demo-entry") { connection = .manual; return }
            if savedAddresses.hasEndpoint {
                await connectSavedRoutes()
                return
            }
            if let saved {
                connection = .connecting; server = saved
                let target = (try? await discovery.remembered(saved)) ?? saved
                guard !Task.isCancelled else { return }
                if await connect(target) { return }
                if target.origin != saved.origin, await connect(saved) { return }
            }
            await discover()
        }
    }
    func findServers() {
        guard !demo, pending == nil else { return }
        suspend(); lifecycleTask = nil
        isActive = true
        lifecycleTask = Task { await discover() }
    }
    func retrySavedRoutes() {
        guard !demo, pending == nil else { return }
        suspend(); lifecycleTask = nil
        isActive = true
        lifecycleTask = Task { await connectSavedRoutes() }
    }
    private func discover() async {
        guard !demo, !Task.isCancelled else { return }
        connection = .searching; connectionDetail = nil; connectionMessage = nil; candidates = []; candidateErrors = [:]
        do {
            let found = try await discovery.scan()
            try Task.checkCancellation()
            if found.isEmpty {
                if await fallbackToSavedVPN(homeNote: "No Vacuula server answered on the home network.") { return }
                connection = .manual
                return
            }
            var valid = [ServerIdentity]()
            for candidate in found {
                do { _ = try await VacuulaAPI(origin: candidate.origin).server(); valid.append(candidate) }
                catch { candidateErrors[candidate.origin.absoluteString] = error.localizedDescription }
                try Task.checkCancellation()
            }
            candidates = found
            if valid.count == 1 {
                if await connect(valid[0]) { return }
                try Task.checkCancellation()
            }
            connection = .choose
        } catch is CancellationError { }
        catch { connectionMessage = error.localizedDescription; connection = .failed }
    }
    /// Tries the last known home address immediately, then a Bonjour refresh if that address fails, then VPN.
    private func connectSavedRoutes() async {
        guard !demo, !Task.isCancelled else { return }
        connection = .searching
        connectionDetail = "Trying your home network."
        connectionMessage = nil
        routeErrors = [:]
        var errors: [SavedServerAddresses.Kind: String] = [:]
        var tried = Set<String>()
        let remembered = storedHomeIdentity
        let plan = ConnectionPlan.make(addresses: savedAddresses, rememberedHome: remembered?.origin)
        if let message = plan.homeError { errors[.home] = message }
        let resolve: Task<ServerIdentity?, Never>? = {
            guard let remembered, remembered.serviceName != nil else { return nil }
            return Task { try? await discovery.remembered(remembered) }
        }()
        if !plan.home.isEmpty, let origin = await firstReachable(plan.home) {
            if Task.isCancelled { resolve?.cancel(); return }
            if await connect(homeIdentity(origin, remembered: remembered), route: .home) {
                if let resolved = await resolve?.value { saveNumericHome(resolved, remembered: remembered) }
                return
            }
            tried.insert(origin.absoluteString)
            errors[.home] = connectionMessage ?? "The home network didn’t answer."
        } else if !plan.home.isEmpty {
            plan.home.forEach { tried.insert($0.absoluteString) }
            if errors[.home] == nil { errors[.home] = "The home network didn’t answer." }
        }
        if let resolved = await resolve?.value, !tried.contains(resolved.origin.absoluteString) {
            if Task.isCancelled { return }
            connectionDetail = "Trying your home network."
            if await connect(resolved, route: .home) { return }
            tried.insert(resolved.origin.absoluteString)
            errors[.home] = connectionMessage ?? "The home network didn’t answer."
        }
        if plan.home.isEmpty, remembered == nil {
            do {
                let found = try await discovery.scan(startupAttempts: 15, browse: .seconds(1))
                if Task.isCancelled { return }
                var valid = [ServerIdentity]()
                for candidate in found {
                    do { _ = try await VacuulaAPI(origin: candidate.origin).server(); valid.append(candidate) }
                    catch { candidateErrors[candidate.origin.absoluteString] = error.localizedDescription }
                    if Task.isCancelled { return }
                }
                candidates = found
                if valid.count > 1 {
                    connectionDetail = nil
                    connection = .choose
                    return
                }
                if let only = valid.first {
                    if await connect(only, route: .home) { return }
                    tried.insert(only.origin.absoluteString)
                    errors[.home] = connectionMessage ?? "The home network didn’t answer."
                }
            } catch is CancellationError { return }
            catch { errors[.home] = error.localizedDescription }
        }
        if errors[.home] == nil {
            errors[.home] = "No Vacuula server answered on the home network."
        }
        if let message = plan.vpnError {
            errors[.vpn] = message
        } else if let origin = plan.vpn {
            connection = .searching
            connectionDetail = "Trying the VPN address."
            let target = ServerIdentity(origin: origin, name: origin.host ?? "Vacuula Server")
            if await connect(target, route: .vpn) { return }
            errors[.vpn] = connectionMessage ?? "The VPN address didn’t answer."
        }
        if Task.isCancelled { return }
        routeErrors = errors
        connectionDetail = nil
        connectionMessage = nil
        connection = .unreachable
    }
    private func fallbackToSavedVPN(homeNote: String) async -> Bool {
        guard savedAddresses.hasEndpoint else { return false }
        if await connectConfiguredVPN() { return true }
        if Task.isCancelled { return true }
        routeErrors[.home] = routeErrors[.home] ?? homeNote
        connectionDetail = nil
        connection = .unreachable
        return true
    }
    private func connectConfiguredVPN() async -> Bool {
        let plan = ConnectionPlan.make(addresses: savedAddresses)
        if let message = plan.vpnError {
            routeErrors[.vpn] = message
            return false
        }
        guard let origin = plan.vpn else { return false }
        connection = .searching
        connectionDetail = "Trying the VPN address."
        let target = ServerIdentity(origin: origin, name: origin.host ?? "Vacuula Server")
        if await connect(target, route: .vpn) { return true }
        routeErrors[.vpn] = connectionMessage ?? "The VPN address didn’t answer."
        return false
    }
    private func homeIdentity(_ origin: URL, remembered: ServerIdentity?) -> ServerIdentity {
        let same = remembered?.origin.absoluteString == origin.absoluteString
        return ServerIdentity(origin: origin,
                              name: (same ? remembered?.name : nil) ?? origin.host ?? "Vacuula Server",
                              serviceName: remembered?.serviceName,
                              serviceType: remembered?.serviceType,
                              serviceDomain: remembered?.serviceDomain)
    }
    /// Keeps a numeric address for the next launch. The session that just connected stays on the address that answered.
    private func saveNumericHome(_ resolved: ServerIdentity, remembered: ServerIdentity?) {
        guard connection == .connected, activeRoute == .home, let host = resolved.origin.host, Self.isIPv4(host) else { return }
        var updated = resolved
        updated.name = remembered?.name ?? updated.name
        updated.serviceName = remembered?.serviceName ?? resolved.serviceName
        updated.serviceType = remembered?.serviceType ?? resolved.serviceType
        updated.serviceDomain = remembered?.serviceDomain ?? resolved.serviceDomain
        guard let data = try? JSONEncoder().encode(updated) else { return }
        defaults.set(data, forKey: "server")
        defaults.set(data, forKey: homeServerKey)
    }
    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in Int(part).map { (0...255).contains($0) } ?? false }
    }
    private func firstReachable(_ origins: [URL]) async -> URL? {
        var seen = Set<String>()
        let unique = origins.filter { seen.insert($0.absoluteString).inserted }
        guard let first = unique.first else { return nil }
        if unique.count == 1 {
            do { _ = try await VacuulaAPI(origin: first).server(); return first }
            catch { return nil }
        }
        return await withTaskGroup(of: URL?.self) { group in
            for origin in unique {
                group.addTask {
                    do { _ = try await VacuulaAPI(origin: origin).server(); return origin }
                    catch { return nil }
                }
            }
            for await found in group {
                if let found { group.cancelAll(); return found }
            }
            return nil
        }
    }
    private var storedHomeIdentity: ServerIdentity? {
        if let data = defaults.data(forKey: homeServerKey),
           let identity = try? JSONDecoder().decode(ServerIdentity.self, from: data) {
            return identity
        }
        guard let saved else { return nil }
        if let vpn = try? savedAddresses.origin(.vpn), vpn.absoluteString == saved.origin.absoluteString { return nil }
        return saved
    }
    private func inferredRoute(for origin: URL) -> SavedServerAddresses.Kind {
        if let vpn = try? savedAddresses.origin(.vpn), vpn.absoluteString == origin.absoluteString { return .vpn }
        return .home
    }
    func choose(_ target: ServerIdentity) {
        guard !demo else { return }
        lifecycleTask?.cancel()
        lifecycleTask = Task {
            if !(await connect(target)), !Task.isCancelled { connection = .choose }
        }
    }
    func updateSavedAddress(_ kind: SavedServerAddresses.Kind, text: String) {
        savedAddresses = savedAddresses.setting(kind, text: text)
        savedAddresses.save(defaults: defaults)
    }

    /// Confirms one saved address. Leaves the connected server unchanged.
    func probeSavedAddress(_ kind: SavedServerAddresses.Kind) async throws -> ServerInfo {
        if demo { throw ClientError.message("Demo stores addresses and does not contact a server.") }
        let origin = try savedAddresses.origin(kind)
        return try await VacuulaAPI(origin: origin).server()
    }

    func manual(_ text: String) {
        guard !demo else { return }
        do {
            let url = try ServerIdentity.normalizedURL(text)
            let target = ServerIdentity(origin: url, name: url.host ?? "Vacuula Server")
            lifecycleTask?.cancel()
            lifecycleTask = Task {
                if !(await connect(target)), !Task.isCancelled { connection = .manual }
            }
        } catch { connectionMessage = error.localizedDescription }
    }
    @discardableResult private func connect(_ target: ServerIdentity, route: SavedServerAddresses.Kind? = nil) async -> Bool {
        guard !demo else { return false }
        connection = .connecting; connectionMessage = nil
        do {
            let api = VacuulaAPI(origin: target.origin)
            let info = try await api.server()
            try Task.checkCancellation()
            stopStreams(); session = UUID(); robotSession = UUID()
            let chosen = route ?? inferredRoute(for: target.origin)
            server = target; serverInfo = info; state = nil; observedAt = nil; robots = []; selectedID = nil; maps = []
            roomBoundaries = []; roomsReady = false; roomsError = nil
            resetActivity(); resetSchedule()
            let encoded = try JSONEncoder().encode(target)
            defaults.set(encoded, forKey: "server")
            if chosen == .home { defaults.set(encoded, forKey: homeServerKey) }
            activeRoute = chosen
            routeErrors = [:]
            connectionDetail = nil
            connection = .connected
            await refreshInventory()
            startStreams()
            return true
        } catch {
            if !Task.isCancelled { connectionMessage = error.localizedDescription }
            return false
        }
    }
    func select(_ id: String) {
        guard !demo, pending == nil else { return }
        robotTask?.cancel(); commandTask?.cancel(); refreshTask?.cancel()
        selectedID = id; robotSession = UUID(); state = nil; observedAt = nil; stateConfirmed = true; maps = []; notice = nil; requiresReconciliation = false
        roomBoundaries = []; roomsReady = false; roomsError = nil
        resetActivity(); resetSchedule()
        restoreStatus(robotID: id)
        refreshing = true
        defaults.set(id, forKey: selectionKey)
        let token = robotSession
        refreshTask = Task { await refresh(); if token == robotSession { startRobotStream() } }
    }
    func refreshInventory() async {
        guard let api else { return }
        let token = session
        do {
            let inventory = try await api.robots()
            guard token == session, !Task.isCancelled else { return }
            applyInventory(inventory)
        } catch { if token == session, !Task.isCancelled { notice = "Couldn’t refresh robots. \(error.localizedDescription)" } }
    }
    private func applyInventory(_ inventory: [Robot]) {
        let wasOnline = robot?.connected == true
        robots = inventory
        if selectedID == nil || !inventory.contains(where: { $0.id == selectedID }) {
            let remembered = defaults.string(forKey: selectionKey)
            if let chosen = inventory.first(where: { $0.id == remembered }) ?? inventory.first(where: { $0.connected }) ?? inventory.first { select(chosen.id) }
        } else if robot?.connected != true {
            state = nil; observedAt = nil
        } else if !wasOnline {
            refreshTask?.cancel(); refreshTask = Task { await refresh() }
        }
    }
    func refresh() async {
        guard !demo, let api, let robot, robot.connected, robot.supported else { return }
        let token = robotSession
        refreshing = true
        defer { if token == robotSession { refreshing = false } }
        do {
            let value = try await api.state(robot)
            guard token == robotSession, !Task.isCancelled else { return }
            receiveState(value, token: token); requiresReconciliation = false
            refreshing = false
            do {
                let floors = try await api.maps(robot)
                guard token == robotSession, !Task.isCancelled else { return }
                maps = floors
                await loadActiveRooms(floors, robot: robot, api: api, token: token)
            } catch { if token == robotSession { notice = "Status updated. Maps couldn’t be refreshed: \(error.localizedDescription)"; roomsReady = true } }
        } catch { if token == robotSession, !Task.isCancelled { if stateConfirmed { observedAt = nil }; notice = error.localizedDescription } }
        if token == robotSession { Task { await refreshHistory() } }
    }
    private func loadActiveRooms(_ floors: [FloorMap], robot: Robot, api: VacuulaAPI, token: UUID) async {
        guard let floor = FloorMap.active(in: floors, generation: robot.type) else {
            guard token == robotSession else { return }
            roomBoundaries = []; roomsError = nil; roomsReady = true
            return
        }
        do {
            let zones = try await api.boundaries(robot, map: floor)
            guard token == robotSession, !Task.isCancelled else { return }
            roomBoundaries = zones
            roomsError = nil
            roomsReady = true
        } catch {
            guard token == robotSession, !Task.isCancelled else { return }
            roomBoundaries = []
            roomsError = "Rooms couldn’t be loaded. \(error.localizedDescription)"
            roomsReady = true
        }
    }
    func perform(_ action: RobotAction, map: FloorMap? = nil, zones: Set<String> = []) {
        guard canControl, let robot, let api else { return }
        let token = robotSession
        let roomStart = action == .start && map != nil && !zones.isEmpty
        roomStartSent = false
        if roomStart {
            let known = roomBoundaries.filter { $0.isRoom && zones.contains($0.id) }
            startingRoomName = RoomStart.displayName(for: known)
            pending = RoomStart.progress(roomName: startingRoomName ?? "Room")
        } else {
            startingRoomName = nil
            pending = action == .returnToBase ? "Checking return to base…" : "Checking robot…"
        }
        notice = nil
        commandTask = Task {
            defer { if token == robotSession { pending = nil; startingRoomName = nil; roomStartSent = false } }
            do {
                let fresh = try await api.state(robot)
                try assertCurrent(token)
                receiveState(fresh, token: token)
                if action == .returnToBase {
                    if fresh.docked { notice = "The robot is already on the base."; return }
                    if !fresh.commands.contains(.returnToBase) {
                        guard fresh.commands.contains(.pause) else { throw ClientError.message("Return to base isn’t available right now. Refresh the robot’s status and try again.") }
                        pending = "Pausing cleaning…"
                        try await api.command(robot, payload: RobotCommand.build(.pause, generation: robot.type))
                        try assertCurrent(token)
                        try await waitFor(robot, api: api, token: token, seconds: 15) { $0.commands.contains(.returnToBase) || $0.docked }
                        if state?.docked == true { notice = "The robot is on the base."; return }
                    }
                    try assertCurrent(token)
                    pending = "Returning to base…"
                    try await api.command(robot, payload: RobotCommand.build(.returnToBase, generation: robot.type))
                    try await waitFor(robot, api: api, token: token, seconds: 120) { $0.docked }
                    notice = "The robot is on the base."
                } else if roomStart, let map {
                    try await startRoom(map, zones: zones, robot: robot, api: api, token: token, fresh: fresh)
                } else {
                    guard fresh.commands.contains(action) else { throw ClientError.message("That action isn’t available right now. Refresh the robot’s status and try again.") }
                    var cleaningMapID = map?.id
                    if action == .start && map == nil && robot.type == "neato.gen4" {
                        // Use the active floorplan so its uploaded no-go areas apply to house cleaning.
                        let floors = try await api.maps(robot)
                        cleaningMapID = floors.first(where: { $0.promoted == true })?.id
                    }
                    try assertCurrent(token)
                    pending = "Sending request…"
                    try await api.command(robot, payload: RobotCommand.build(action, generation: robot.type, mode: mode, gentle: gentle, mapID: cleaningMapID, zoneIDs: zones.sorted()))
                    try assertCurrent(token)
                    pending = "Waiting for robot…"
                    try await waitFor(robot, api: api, token: token, seconds: 15) { reported in
                        switch action {
                        case .start, .resume: return reported.state == "busy"
                        case .pause: return reported.state == "paused"
                        case .stop: return reported.state == "idle"
                        case .returnToBase: return reported.docked
                        }
                    }
                    notice = "Robot status updated."
                }
            } catch is CancellationError { }
            catch {
                if token == robotSession {
                    if roomStartSent, let name = startingRoomName {
                        requiresReconciliation = true
                        let outcome = RoomStart.unconfirmed(roomName: name)
                        // The command was already sent. Refresh the status and never send it again.
                        await refresh()
                        if token == robotSession { notice = outcome }
                    } else if roomStart {
                        let reason = error.localizedDescription
                        await refresh()
                        if token == robotSession { notice = reason }
                    } else {
                        requiresReconciliation = true
                        notice = error.localizedDescription + " No action will be sent again automatically."
                        await refresh()
                    }
                }
            }
        }
    }
    private func startRoom(_ map: FloorMap, zones: Set<String>, robot: Robot, api: VacuulaAPI, token: UUID, fresh: RobotState) async throws {
        let floors = try await api.maps(robot)
        try assertCurrent(token)
        guard floors.contains(where: { $0.id == map.id && $0.canClean(generation: robot.type) }) else {
            notice = RoomStart.mapInactive(roomName: startingRoomName ?? "Room")
            return
        }
        let boundaries = try await api.boundaries(robot, map: map)
        try assertCurrent(token)
        roomBoundaries = boundaries
        roomsError = nil
        roomsReady = true
        let chosen = boundaries.filter { $0.isRoom && zones.contains($0.id) }
        if !chosen.isEmpty { startingRoomName = RoomStart.displayName(for: chosen) }
        let name = startingRoomName ?? "Room"
        pending = RoomStart.progress(roomName: name)
        let stillValid = !zones.isEmpty && zones.isSubset(of: Set(boundaries.filter(\.isRoom).map(\.id)))
        if let refusal = RoomStart.refusal(docked: fresh.docked, startAvailable: fresh.commands.contains(.start), roomStillValid: stillValid) {
            notice = refusal.explanation(roomName: name)
            return
        }
        try assertCurrent(token)
        roomStartSent = true
        try await api.command(robot, payload: RobotCommand.build(.start, generation: robot.type, mode: mode, gentle: gentle, mapID: map.id, zoneIDs: zones.sorted()))
        try assertCurrent(token)
        do {
            try await waitFor(robot, api: api, token: token, seconds: 15) { $0.state == "busy" }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UnconfirmedRoomStart()
        }
        notice = RoomStart.started(roomName: name)
    }
    private func assertCurrent(_ token: UUID) throws {
        try Task.checkCancellation()
        guard token == robotSession, isActive else { throw CancellationError() }
    }
    private func waitFor(_ robot: Robot, api: VacuulaAPI, token: UUID, seconds: Int, predicate: (RobotState) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(Double(seconds))
        while Date() < deadline {
            try assertCurrent(token)
            let value = try await api.state(robot)
            try assertCurrent(token)
            receiveState(value, token: token)
            if predicate(value) { return }
            try await Task.sleep(for: .seconds(2))
        }
        throw ClientError.message("The request was accepted, but the robot hasn’t confirmed the expected status. Refresh to check its progress.")
    }
    private func startStreams() {
        guard !demo, inventoryTask == nil, let api else { return }
        let token = session
        inventoryTask = Task { [self] in
            var failures = 0
            while !Task.isCancelled, token == session {
                do {
                    try await api.events(["events"]) { [weak self] frame in
                        guard frame.event == "robots", let data = frame.data.data(using: .utf8), let robots = try? Robot.inventory(data) else { return }
                        await self?.receiveInventory(robots, token: token)
                    }
                } catch { }
                guard !Task.isCancelled else { break }
                failures += 1
                if failures >= 3 {
                    do { _ = try await api.server(); failures = 0 }
                    catch {
                        if pending == nil { lifecycleTask = nil; findServers(); return }
                    }
                }
                try? await Task.sleep(for: .seconds(min(30, failures * 2 + Int.random(in: 0...2))))
                await refreshInventory()
            }
        }
        startRobotStream()
    }
    private func receiveInventory(_ robots: [Robot], token: UUID) { if token == session { applyInventory(robots) } }
    private func startRobotStream() {
        robotTask?.cancel()
        guard !demo, let api, let robot, robot.supported else { return }
        let token = robotSession
        robotTask = Task { [self] in
            var failures = 0
            while !Task.isCancelled, token == robotSession {
                do {
                    try await api.events(["robot", robot.id, "connect"], connected: { [weak self] in
                        await self?.refreshActivity()
                    }) { [weak self] frame in
                        if frame.event == "notification" {
                            if let data = frame.data.data(using: .utf8), let item = try? JSONDecoder().decode(RobotNotification.self, from: data) {
                                await self?.receiveNotification(item, token: token)
                            }
                            return
                        }
                        guard frame.event == "message" else { return }
                        guard let data = frame.data.data(using: .utf8), let value = try? RobotState.decode(data, generation: robot.type, event: true) else { return }
                        await self?.receiveState(value, token: token)
                    }
                } catch { }
                guard !Task.isCancelled else { break }
                failures += 1
                try? await Task.sleep(for: .seconds(min(30, failures * 2 + Int.random(in: 0...2))))
                await refresh()
            }
        }
    }
    private struct StatusSnapshot: Codable {
        var state: String
        var action: String
        var battery: Int?
        var docked: Bool
        var charging: Bool
        var commands: [String]
        var errors: [String]
        var at: Date
    }
    private func statusKey(_ robotID: String) -> String? {
        guard let origin = server?.origin.absoluteString else { return nil }
        return "robot-status:" + origin + ":" + robotID
    }
    private func rememberStatus(_ value: RobotState, robotID: String) {
        guard !demo, let key = statusKey(robotID) else { return }
        let snapshot = StatusSnapshot(state: value.state, action: value.action, battery: value.battery, docked: value.docked, charging: value.charging, commands: value.commands.map(\.rawValue), errors: value.errors, at: Date())
        if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: key) }
    }
    private func restoreStatus(robotID: String) {
        guard !demo, let key = statusKey(robotID),
              let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(StatusSnapshot.self, from: data) else { return }
        state = RobotState(state: snapshot.state, action: snapshot.action, battery: snapshot.battery, docked: snapshot.docked, charging: snapshot.charging,
                           commands: Set(snapshot.commands.compactMap(RobotAction.init(rawValue:))), errors: snapshot.errors)
        observedAt = snapshot.at
        stateConfirmed = false
    }
    private static func missingActivityHistory(_ error: Error) -> Bool {
        if error is DecodingError { return true }
        let text = error.localizedDescription
        return text.contains("(404)") || text.localizedCaseInsensitiveContains("not found")
    }
    private var activityBaseline: RobotState?
    private var localActivityID = Int64(Date().timeIntervalSince1970 * 1000)
    private func receiveState(_ value: RobotState, token: UUID) {
        guard token == robotSession else { return }
        if let previous = activityBaseline, let code = ObservedActivity.code(from: previous, to: value), let robot = selectedID {
            localActivityID += 1
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            receiveNotification(RobotNotification(id: localActivityID, robot: robot, messageCode: code, receivedAt: formatter.string(from: Date())), token: token)
        }
        activityBaseline = value
        state = value; observedAt = Date(); stateConfirmed = true
        if let robot = selectedID { rememberStatus(value, robotID: robot) }
    }
    func tick() async {
        guard isActive, connection == .connected, !demo, pending == nil, !refreshing else { return }
        await refreshInventory()
        if observedAt.map({ Date().timeIntervalSince($0) > 40 }) ?? true { await refresh() }
        await refreshActivity()
        if historyUpdatedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { await refreshHistory() }
    }
    private func stopStreams() { inventoryTask?.cancel(); inventoryTask = nil; robotTask?.cancel(); robotTask = nil; refreshTask?.cancel(); refreshTask = nil }
    private var backgroundHold: UIBackgroundTaskIdentifier = .invalid
    /// Keep the server session while iOS allows background time, so a new event can reach Notification Center after the phone locks.
    func holdSessionWhileBackgrounded() {
        endBackgroundHold()
        backgroundHold = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in
                self?.suspend()
                self?.endBackgroundHold()
            }
        }
    }
    func endBackgroundHold() {
        guard backgroundHold != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundHold)
        backgroundHold = .invalid
    }
    func suspend() {
        isActive = false; lifecycleTask?.cancel(); lifecycleTask = nil; discovery.stop(); stopStreams()
        commandTask?.cancel(); commandTask = nil; pending = nil; observedAt = nil
        session = UUID(); robotSession = UUID(); refreshing = false
        scheduleReadTask?.cancel(); scheduleReadTask = nil
        dismissActivityBanner(); activityLoading = false; historyLoading = false; scheduleLoading = false; scheduleNeedsRefresh = true
    }
    func resume() {
        isActive = true
        if demo {
            if state == nil { loadDemo() }
            else { observedAt = Date(); scheduleNeedsRefresh = false }
            return
        }
        if connection == .connected {
            lifecycleTask = Task {
                guard let api else { return }
                do { _ = try await api.server(); await refreshInventory(); await refresh(); startStreams() }
                catch {
                    if savedAddresses.hasEndpoint { await connectSavedRoutes() }
                    else { await discover() }
                }
            }
        } else { start() }
    }
    func enterDemo() {
        guard !demo, pending == nil else { return }
        suspend()
        demo = true; isActive = true; showActivity = false
        loadDemo()
    }
    func exitDemo() {
        guard demo else { return }
        suspend(); showActivity = false
        server = nil; serverInfo = nil; robots = []; selectedID = nil; maps = []
        roomBoundaries = []; roomsReady = false; roomsError = nil
        state = nil; notice = nil; requiresReconciliation = false
        resetActivity(); resetSchedule()
        mapRotation = MapRotation.load(defaults: defaults)
        demo = false; isActive = true; connection = .searching
        start()
    }
    private func loadDemo() {
        server = ServerIdentity(origin: URL(string: "http://vacuula.local")!, name: "Vacuula Server")
        robots = [Robot(id: "preview", type: "neato.gen4", connected: true, name: "Vacuula", labelSerial: "Preview")]
        selectedID = "preview"; connection = .connected
        resetActivity(); resetSchedule()
        activity = ActivityTimeline()
        mapRotation = .degrees0
        maps = (try? DemoContent.floor()).map { [$0] } ?? []
        roomBoundaries = (try? DemoContent.boundaries()) ?? []
        roomsReady = true
        roomsError = nil
        schedules = ProcessInfo.processInfo.arguments.contains("--demo-empty-schedules") ? [] : (try? DemoContent.schedules()) ?? []
        scheduleLoaded = true
        serverInfo = try? JSONDecoder().decode(ServerInfo.self, from: Data(#"{"version":"Demo","timezone":"America/Los_Angeles"}"#.utf8))
        if !ProcessInfo.processInfo.arguments.contains("--demo") || ProcessInfo.processInfo.arguments.contains("--demo-activity") {
            let now = Date()
            let formatter = ISO8601DateFormatter()
            let samples = [
                RobotNotification(id: 1, robot: "preview", messageCode: "routine_cleaning_start", receivedAt: formatter.string(from: now.addingTimeInterval(-7200))),
                RobotNotification(id: 2, robot: "preview", messageCode: "nav_floorplan_zone_unreachable", payload: ["zone_name": .string("Kitchen")], receivedAt: formatter.string(from: now.addingTimeInterval(-3600))),
                RobotNotification(id: 3, robot: "preview", messageCode: "routine_cleaning_start_low_battery_error", receivedAt: formatter.string(from: now.addingTimeInterval(-300)))
            ]
            activity.merge(samples, robot: "preview"); activityLoaded = true
            if ProcessInfo.processInfo.arguments.contains("--demo-banner") {
                let token = robotSession
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    receiveNotification(.init(id: 4, robot: "preview", messageCode: "nav_floorplan_zone_unreachable", payload: ["zone_name": .string("Kitchen")], receivedAt: formatter.string(from: Date())), token: token)
                }
            }
        } else { activityLoaded = true }
        let cleaning = ProcessInfo.processInfo.arguments.contains("--demo-cleaning")
        let json = cleaning ? """
        {"body":{"state":"busy","action":"cleaning","details":{"charge":86,"is_docked":false,"is_charging":false},"available_commands":{"pause":true,"cancel":true,"return_to_base":true},"errors":null}}
        """ : """
        {"body":{"state":"idle","action":"invalid","details":{"charge":86,"is_docked":true,"is_charging":true},"available_commands":{"start":true},"errors":null}}
        """
        state = try? RobotState.decode(Data(json.utf8), generation: "neato.gen4"); observedAt = Date()
        if ProcessInfo.processInfo.arguments.contains("--demo-bin-missing") {
            state = try? RobotState.decode(Data(#"{"body":{"state":"error","action":"cleaning","errors":[{"code":"dustbin_missing","severity":"error"}],"available_commands":{"cancel":true,"resume":false},"details":{"charge":85,"is_docked":false,"is_charging":false}}}"#.utf8), generation: "neato.gen4")
        }
        notice = nil
    }
}

@MainActor
final class SystemAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SystemAlerts()
    weak var store: AppStore?
    func deliver(_ notice: SystemEventNotice) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard allowed else { return }
        case .authorized, .provisional, .ephemeral:
            break
        default:
            return
        }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.userInfo = ["eventID": NSNumber(value: notice.id)]
        try? await center.add(UNNotificationRequest(identifier: "vacuula-event-\(notice.id)", content: content, trigger: nil))
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        UIApplication.shared.applicationState == .active ? [.list, .sound] : [.banner, .list, .sound]
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = (response.notification.request.content.userInfo["eventID"] as? NSNumber)?.int64Value
        store?.openActivity(event: id)
    }
}
