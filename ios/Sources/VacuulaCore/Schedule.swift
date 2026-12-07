import Foundation

public enum ScheduleDay: String, Codable, CaseIterable, Identifiable, Sendable {
    case mon, tue, wed, thu, fri, sat, sun
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mon: return "Monday"; case .tue: return "Tuesday"; case .wed: return "Wednesday"
        case .thu: return "Thursday"; case .fri: return "Friday"; case .sat: return "Saturday"; case .sun: return "Sunday"
        }
    }
}

/// Retain the complete command when changing an existing event's timing or enabled state.
public struct CleaningSchedule: Codable, Equatable, Identifiable, Sendable {
    public var id: String?
    public var enabled: Bool
    public var days: [ScheduleDay]
    public var time: String
    public var command: JSONValue
    public init(id: String? = nil, enabled: Bool = true, days: [ScheduleDay], time: String, command: JSONValue) {
        self.id = id; self.enabled = enabled; self.days = days; self.time = time; self.command = command
    }
    public var repeatDescription: String {
        days.count == 7 ? "Every day" : ScheduleDay.allCases.filter { days.contains($0) }.map { String($0.title.prefix(3)) }.joined(separator: ", ")
    }
    public func validate() throws {
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else {
            throw ClientError.message("Choose a valid cleaning time.")
        }
        guard !days.isEmpty, Set(days).count == days.count else { throw ClientError.message("Choose at least one repeat day.") }
    }
    public func updatePayload() throws -> [String: Any] {
        try validate()
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
        return ["ability": "scheduling.update", "event": object]
    }
    public static func create(days: [ScheduleDay], time: String, mode: String, gentle: Bool, mapID: String?, zoneIDs: [String] = []) throws -> CleaningSchedule {
        var command = try RobotCommand.build(.start, generation: "neato.gen4", mode: mode, gentle: gentle, mapID: mapID, zoneIDs: zoneIDs)
        command["auto_localization"] = false
        command["force_floorplan"] = false
        let value = try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: command))
        let event = CleaningSchedule(days: days, time: time, command: value)
        try event.validate()
        return event
    }
    /// Map, rooms, power and navigation stored in the cleaning command.
    public var cleaningPlan: CleaningPlan {
        guard case .object(let root) = command, case .array(let runs) = root["runs"], let first = runs.first, case .object(let run) = first else {
            return CleaningPlan(mode: "eco", gentle: false, mapID: nil, zoneIDs: [])
        }
        let settings: [String: JSONValue] = if case .object(let value) = run["settings"] { value } else { [:] }
        let mode = settings["mode"]?.string ?? "eco"
        let gentle = settings["navigation_mode"]?.string == "gentle"
        var mapID: String?
        var zones: [String] = []
        for item in runs {
            guard case .object(let body) = item, case .object(let map) = body["map"] else { continue }
            if mapID == nil { mapID = map["rank_id"]?.string }
            if let track = map["track_id"]?.string, !track.isEmpty { zones.append(track) }
        }
        return CleaningPlan(mode: mode, gentle: gentle, mapID: mapID, zoneIDs: zones)
    }
    /// Keep this event’s identity and replace its timing and cleaning command.
    public func updating(days: [ScheduleDay], time: String, enabled: Bool, mode: String, gentle: Bool, mapID: String?, zoneIDs: [String]) throws -> CleaningSchedule {
        var event = try CleaningSchedule.create(days: days, time: time, mode: mode, gentle: gentle, mapID: mapID, zoneIDs: zoneIDs)
        event.id = id
        event.enabled = enabled
        return event
    }
    private var comparableCommand: JSONValue {
        guard case .object(var value) = command else { return command }
        // Firmware reports these global/legacy fields independently of the saved event.
        value.removeValue(forKey: "force_floorplan")
        value.removeValue(forKey: "auto_localization")
        return .object(value)
    }
    /// Require a robot-assigned ID and matching saved timing and cleaning runs.
    public func matches(_ other: CleaningSchedule) -> Bool {
        other.id?.isEmpty == false && (id == nil || id == other.id) && enabled == other.enabled && Set(days) == Set(other.days) && time == other.time && comparableCommand == other.comparableCommand
    }
}
public struct CleaningPlan: Equatable, Sendable {
    public var mode: String
    public var gentle: Bool
    public var mapID: String?
    public var zoneIDs: [String]
    public init(mode: String, gentle: Bool, mapID: String?, zoneIDs: [String]) {
        self.mode = mode; self.gentle = gentle; self.mapID = mapID; self.zoneIDs = zoneIDs
    }
    public static let unavailableRoom = "Room no longer available"
    public var powerTitle: String {
        switch mode {
        case "turbo": return "Turbo"
        case "normal": return "Normal"
        case "eco": return "Eco"
        default: return mode.isEmpty ? "Eco" : mode.capitalized
        }
    }
    /// Time stays separate. This is the rest of the row: power, then a room, the whole floor, or the whole home.
    public func listDetail(roomNames: [String: String] = [:], namesReady: Bool = false) -> String {
        "\(powerTitle) · \(areaTitle(roomNames: roomNames, namesReady: namesReady))"
    }
    public func areaTitle(roomNames: [String: String], namesReady: Bool) -> String {
        if mapID?.isEmpty != false { return "Whole home" }
        if zoneIDs.isEmpty { return "Whole floor" }
        if !namesReady { return zoneIDs.count == 1 ? "One room" : "\(zoneIDs.count) rooms" }
        return zoneIDs.map { id in
            let name = roomNames[id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? Self.unavailableRoom : name
        }.joined(separator: ", ")
    }
}

public enum ScheduleCleaningCheck {
    public static let missingMap = "This map is no longer available. Refresh the maps and choose one again. The saved schedule was not changed."
    public static let missingRoom = "A selected room is no longer on the map. Refresh the rooms and choose them again. The saved schedule was not changed."
    public static let roomsUnavailable = "Rooms couldn’t be loaded. Refresh the rooms before saving. The saved schedule was not changed."

    /// A reason to refuse the write. Nil means the chosen map and rooms are still present.
    public static func refusal(mapID: String?, mapExists: Bool, zoneIDs: [String], availableZoneIDs: Set<String>, roomsLoaded: Bool) -> String? {
        if let mapID, !mapID.isEmpty, !mapExists { return missingMap }
        if !zoneIDs.isEmpty, !roomsLoaded { return roomsUnavailable }
        if !Set(zoneIDs).isSubset(of: availableZoneIDs) { return missingRoom }
        return nil
    }
}

public struct RobotSchedule: Decodable, Sendable {
    public let enabled: Bool
    public let events: [CleaningSchedule]
}

extension VacuulaAPI {
    public func schedule(_ robot: Robot) async throws -> RobotSchedule {
        guard robot.type == "neato.gen4" else { throw ClientError.message("Scheduling is currently available for Gen4 robots.") }
        struct Envelope: Decodable { let body: RobotSchedule }
        return try JSONDecoder().decode(Envelope.self, from: await data(["robot", robot.id, "command"], payload: ["ability": "scheduling.show"], timeout: 40)).body
    }
}

/// One weekly Gen3 event. The robot stores a single day, a power mode and an optional room.
public struct Gen3ScheduleEvent: Codable, Equatable, Sendable {
    public var day: Int
    public var startTime: String
    public var mode: Int
    public var boundaryId: String?
    /// Display only. The robot schedule is compared without it, so a missing name does not fail confirmation.
    public var boundaryName: String?
    public init(day: Int, startTime: String, mode: Int, boundaryId: String? = nil, boundaryName: String? = nil) {
        self.day = day; self.startTime = startTime; self.mode = mode; self.boundaryId = boundaryId; self.boundaryName = boundaryName
    }
    public var dayTitle: String {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][safe: day] ?? "Day"
    }
    public var modeTitle: String { mode == 2 ? "Normal" : "Eco" }
    public var roomTitle: String {
        guard let boundaryId, !boundaryId.isEmpty else { return "Whole home" }
        let name = boundaryName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "One room" : name
    }
    public var summary: String { planLine() }
    /// Uses the current map when its rooms have loaded, so a saved id without a name can be shown as gone.
    public func planLine(rooms: [Boundary] = [], roomsReady: Bool = false) -> String {
        "\(dayTitle) · \(modeTitle) · \(areaTitle(rooms: rooms, roomsReady: roomsReady))"
    }
    public func areaTitle(rooms: [Boundary], roomsReady: Bool) -> String {
        guard let boundaryId, !boundaryId.isEmpty else { return "Whole home" }
        if let match = rooms.first(where: { $0.id == boundaryId }) {
            let name = match.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Unnamed room" : name
        }
        if roomsReady { return CleaningPlan.unavailableRoom }
        return roomTitle
    }
    public static let chooseAnotherRoom = "Choose another room. This one is no longer available."
    /// Replace one saved time and leave every other event untouched.
    public static func replacing(_ events: [Gen3ScheduleEvent], index: Int, original: Gen3ScheduleEvent, with updated: Gen3ScheduleEvent) throws -> [Gen3ScheduleEvent] {
        var copy = events
        if events.indices.contains(index), events[index].sameSlot(as: original) {
            copy[index] = updated
            return copy
        }
        let matches = events.indices.filter { events[$0].sameSlot(as: original) }
        guard matches.count == 1, let only = matches.first else {
            throw ClientError.message("This schedule changed. Refresh the list and edit it again.")
        }
        copy[only] = updated
        return copy
    }
    /// Remove one saved time and leave every other event untouched.
    public static func removing(_ events: [Gen3ScheduleEvent], index: Int, original: Gen3ScheduleEvent) throws -> [Gen3ScheduleEvent] {
        var copy = events
        if events.indices.contains(index), events[index].sameSlot(as: original) {
            copy.remove(at: index)
            return copy
        }
        let matches = events.indices.filter { events[$0].sameSlot(as: original) }
        guard matches.count == 1, let only = matches.first else {
            throw ClientError.message("This schedule changed. Refresh the list and edit it again.")
        }
        copy.remove(at: only)
        return copy
    }
    public func sameSlot(as other: Gen3ScheduleEvent) -> Bool {
        day == other.day && mode == other.mode && (boundaryId ?? "") == (other.boundaryId ?? "") && Self.clock(startTime) == Self.clock(other.startTime)
    }
    public func validate() throws {
        guard (0...6).contains(day) else { throw ClientError.message("Choose a day of the week.") }
        guard mode == 1 || mode == 2 else { throw ClientError.message("Choose Eco or Normal cleaning.") }
        let parts = startTime.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else {
            throw ClientError.message("Choose a valid cleaning time.")
        }
    }
    public func payload() throws -> [String: Any] {
        try validate()
        var event: [String: Any] = ["mode": mode, "day": day, "startTime": startTime]
        if let boundaryId, !boundaryId.isEmpty { event["boundaryId"] = boundaryId }
        return event
    }
    public static func sameList(_ lhs: [Gen3ScheduleEvent], _ rhs: [Gen3ScheduleEvent]) -> Bool {
        lhs.map(normalized).sorted(by: ordered) == rhs.map(normalized).sorted(by: ordered)
    }
    private static func clock(_ time: String) -> String {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return time }
        return String(format: "%02d:%02d", hour, minute)
    }
    private static func normalized(_ event: Gen3ScheduleEvent) -> Gen3ScheduleEvent {
        var copy = event
        copy.startTime = clock(event.startTime)
        copy.boundaryName = nil
        return copy
    }
    private static func ordered(_ lhs: Gen3ScheduleEvent, _ rhs: Gen3ScheduleEvent) -> Bool {
        (lhs.day, lhs.startTime, lhs.mode, lhs.boundaryId ?? "") < (rhs.day, rhs.startTime, rhs.mode, rhs.boundaryId ?? "")
    }
}

public struct Gen3Schedule: Equatable, Sendable {
    public var enabled: Bool
    public var events: [Gen3ScheduleEvent]
    public static func decode(_ data: Data) throws -> Gen3Schedule {
        struct BoundaryRef: Decodable { let id: String?; let name: String? }
        struct Event: Decodable {
            let day: Int
            let startTime: String
            let mode: Int
            let boundaryId: String?
            let boundary: BoundaryRef?
        }
        struct Body: Decodable { let enabled: Bool; let events: [Event]? }
        struct Envelope: Decodable { let data: Body }
        let body = try JSONDecoder().decode(Envelope.self, from: data).data
        let events = (body.events ?? []).map { event in
            let boundary = event.boundaryId?.isEmpty == false ? event.boundaryId : event.boundary?.id
            let name = event.boundary?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Gen3ScheduleEvent(day: event.day, startTime: event.startTime, mode: event.mode, boundaryId: boundary?.isEmpty == false ? boundary : nil, boundaryName: name?.isEmpty == false ? name : nil)
        }
        return Gen3Schedule(enabled: body.enabled, events: events)
    }
}

private extension Array where Element == String {
    subscript(safe index: Int) -> String? { indices.contains(index) ? self[index] : nil }
}

extension VacuulaAPI {
    public func gen3Schedule(_ robot: Robot) async throws -> Gen3Schedule {
        guard robot.type == "neato.gen3" else { throw ClientError.message("This schedule belongs to a different robot.") }
        return try Gen3Schedule.decode(await data(["robot", robot.id, "command"], payload: ["cmd": "getSchedule"], timeout: 40))
    }
    public func replaceGen3Schedule(_ robot: Robot, events: [Gen3ScheduleEvent]) async throws {
        guard robot.type == "neato.gen3" else { throw ClientError.message("This schedule belongs to a different robot.") }
        let payload = ["cmd": "setSchedule", "params": ["events": try events.map { try $0.payload() }]] as [String: Any]
        _ = try await data(["robot", robot.id, "command"], payload: payload, timeout: 40)
    }
    public func setGen3ScheduleEnabled(_ robot: Robot, _ enabled: Bool) async throws {
        guard robot.type == "neato.gen3" else { throw ClientError.message("This schedule belongs to a different robot.") }
        _ = try await data(["robot", robot.id, "command"], payload: ["cmd": enabled ? "enableSchedule" : "disableSchedule"], timeout: 40)
    }
}
