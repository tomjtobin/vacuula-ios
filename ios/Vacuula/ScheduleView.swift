import SwiftUI
import VacuulaCore

struct ScheduleView: View {
    @EnvironmentObject private var store: AppStore
    @State private var editor: CleaningEditor?
    var body: some View {
        if store.robot?.type == "neato.gen3" {
            Gen3ScheduleContent()
        } else {
            robotSchedule
        }
    }
    private var robotSchedule: some View {
        List {
            if store.robot?.type != "neato.gen4" {
                ContentUnavailableView("Scheduling unavailable", systemImage: "calendar", description: Text("Scheduling isn’t available for this robot."))
            } else {
                if store.robot?.connected != true { Text("Connect the robot to view or change its schedule.").foregroundStyle(.secondary) }
                if store.scheduleLoading {
                    Section {
                        ProgressView("Loading schedule…")
                        Text("Checking the robot’s saved times before changes are available.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.accessibilityIdentifier("schedule-loading")
                } else if let error = store.scheduleError {
                    Section {
                        Label("Schedule unavailable", systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                        Text(error).font(.subheadline).foregroundStyle(.secondary)
                        Button("Try again") { store.loadSchedule() }.disabled(store.robot?.connected != true)
                    }.accessibilityIdentifier("schedule-error")
                } else if !store.scheduleLoaded || store.scheduleNeedsRefresh {
                    Section {
                        Label(store.scheduleLoaded ? "Schedule needs refreshing" : "Schedule not loaded", systemImage: "calendar.badge.clock")
                        Text("Saved times will appear after the robot answers. Schedule changes are unavailable until then.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Load schedule") { store.loadSchedule() }.disabled(store.robot?.connected != true)
                    }.accessibilityIdentifier("schedule-incomplete")
                }
                if store.scheduleLoaded {
                    if store.schedules.isEmpty {
                        ContentUnavailableView("No scheduled cleans", systemImage: "calendar", description: Text("Add a time and repeat days to clean automatically."))
                    } else {
                        Section {
                            ForEach(store.schedules, id: \.id) { event in
                                VStack(alignment: .leading, spacing: 8) {
                                    Toggle(isOn: Binding(get: { event.enabled }, set: { enabled in
                                        var changed = event; changed.enabled = enabled
                                        Task { _ = await store.saveSchedule(changed) }
                                    })) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(event.time).font(.title2.bold()).monospacedDigit()
                                            Text(event.repeatDescription).font(.subheadline).foregroundStyle(.secondary)
                                            Text(planDetail(event)).font(.subheadline).foregroundStyle(.secondary)
                                                .accessibilityIdentifier("schedule-plan")
                                        }
                                    }.tint(store.canEditSchedule ? .teal : .gray).disabled(!store.canEditSchedule || event.id == nil)
                                    Button { editor = .edit(event) } label: { Label("Edit", systemImage: "pencil").foregroundStyle(store.canEditSchedule ? Color.teal : Color.secondary) }
                                        .buttonStyle(.borderless)
                                        .disabled(!store.canEditSchedule || event.id == nil)
                                }.padding(.vertical, 4)
                            }
                        } footer: { if !store.scheduleEnabled { Text("The robot reports scheduling is disabled.") } }
                    }
                }
                Section {
                    Button { editor = .add } label: {
                        Label("Add schedule", systemImage: "plus")
                            .foregroundStyle(store.canEditSchedule ? Color.teal : Color.secondary)
                    }
                        .disabled(!store.canEditSchedule).accessibilityIdentifier("add-schedule")
                } footer: {
                    Text(store.demo ? "Preview schedules stay in this session. The robot is not changed." : store.readOnly ? "Read-only preview. Schedule changes are disabled." : "Schedules repeat every week. Leave the robot charged on its base before the scheduled time.")
                }
                Section {
                    LabeledContent("Time zone", value: store.serverInfo?.timezone ?? "Robot’s configured time zone")
                } footer: { Text("Choose the time at the robot’s location. Saving a schedule does not start cleaning immediately. Scheduled outcomes appear in Activity when the robot reports them.") }
            }
        }
        .scheduleChrome(store: store)
        .sheet(item: $editor) { request in
            NavigationStack {
                switch request {
                case .add: ScheduleEditor()
                case .edit(let event): ScheduleEditor(original: event)
                }
            }
        }
    }
    private var roomNames: [String: String] {
        Dictionary(store.cleanableRooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
    private func planDetail(_ event: CleaningSchedule) -> String {
        let ready = store.roomsReady && store.activeMap?.id == event.cleaningPlan.mapID
        return event.cleaningPlan.listDetail(roomNames: roomNames, namesReady: ready)
    }
}

private enum CleaningEditor: Identifiable {
    case add
    case edit(CleaningSchedule)
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let event): return "edit-\(event.id ?? event.time)"
        }
    }
}

struct Gen3ScheduleContent: View {
    @EnvironmentObject private var store: AppStore
    @State private var editor: Gen3Editor?
    var body: some View {
        List {
            if store.robot?.connected != true { Text("Connect the robot to view or change its schedule.").foregroundStyle(.secondary) }
            if store.scheduleLoading {
                Section {
                    ProgressView("Loading schedule…")
                    Text("Checking the robot’s saved times before changes are available.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else if let error = store.scheduleError {
                Section {
                    Label("Schedule unavailable", systemImage: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                    Text(error).font(.subheadline).foregroundStyle(.secondary)
                    Button("Try again") { store.loadSchedule() }.disabled(store.robot?.connected != true)
                }
            } else if !store.scheduleLoaded || store.scheduleNeedsRefresh {
                Section {
                    Label(store.scheduleLoaded ? "Schedule needs refreshing" : "Schedule not loaded", systemImage: "calendar.badge.clock")
                    Text("Saved times will appear after the robot answers. Schedule changes are unavailable until then.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Load schedule") { store.loadSchedule() }.disabled(store.robot?.connected != true)
                }
            }
            if store.scheduleLoaded {
                Section {
                    Toggle("Schedule enabled", isOn: Binding(get: { store.scheduleEnabled }, set: { enabled in
                        Task { _ = await store.setGen3ScheduleEnabled(enabled) }
                    }))
                    .tint(store.canEditSchedule ? .teal : .gray)
                    .disabled(!store.canEditSchedule)
                } footer: { Text("This switch turns all saved times on or off together. Each time repeats weekly.") }
                if store.gen3Events.isEmpty {
                    ContentUnavailableView("No scheduled cleans", systemImage: "calendar", description: Text("Add a day and time to clean automatically."))
                } else {
                    Section {
                        ForEach(Array(store.gen3Events.enumerated()), id: \.offset) { index, event in
                            Button { editor = .edit(index: index, event: event) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(event.startTime).font(.title2.bold()).monospacedDigit().foregroundStyle(.primary)
                                    Text(event.planLine(rooms: store.cleanableRooms, roomsReady: store.roomsReady))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                        .accessibilityIdentifier("schedule-plan")
                                    Text("Edit").foregroundStyle(store.canEditSchedule ? Color.teal : Color.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!store.canEditSchedule)
                            .accessibilityIdentifier("edit-schedule-\(index)")
                            .padding(.vertical, 4)
                        }
                    }
                }
                Section {
                    Button { editor = .add } label: { Label("Add schedule", systemImage: "plus").foregroundStyle(store.canEditSchedule ? Color.teal : Color.secondary) }
                        .disabled(!store.canEditSchedule)
                } footer: { Text("Times use the robot’s time zone. Saving a schedule does not start cleaning immediately.") }
            }
            Section { LabeledContent("Time zone", value: store.serverInfo?.timezone ?? "Robot’s configured time zone") }
        }
        .scheduleChrome(store: store)
        .sheet(item: $editor) { request in
            NavigationStack {
                switch request {
                case .add: Gen3ScheduleEditor()
                case .edit(let index, let event): Gen3ScheduleEditor(editing: event, index: index)
                }
            }
        }
    }
}

private enum Gen3Editor: Identifiable {
    case add
    case edit(index: Int, event: Gen3ScheduleEvent)
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let index, let event): return "edit-\(index)-\(event.day)-\(event.startTime)-\(event.mode)-\(event.boundaryId ?? "")"
        }
    }
}

private extension View {
    func scheduleChrome(store: AppStore) -> some View {
        navigationTitle("Schedule")
            .onAppear { store.loadSchedule() }
            .refreshable { await store.refreshSchedule() }
            .onChange(of: store.isActive) { _, active in
                if active { store.loadSchedule() }
            }
            .toolbar {
                Button { store.loadSchedule() } label: {
                    Label("Refresh schedule", systemImage: "arrow.clockwise")
                        .foregroundStyle(store.scheduleLoading || store.pending != nil || store.robot?.connected != true ? Color.secondary : Color.teal)
                }
                .disabled(store.scheduleLoading || store.pending != nil || store.robot?.connected != true)
            }
    }
}

struct Gen3ScheduleEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var editing: Gen3ScheduleEvent? = nil
    var index: Int? = nil
    @State private var time: Date
    @State private var day: Int
    @State private var mode: Int
    @State private var floors = [FloorMap]()
    @State private var mapID = ""
    @State private var rooms = [Boundary]()
    @State private var roomID: String
    @State private var roomsLoading = false
    @State private var error: String?
    @State private var saving = false
    @State private var confirmingDelete = false
    private let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    init(editing: Gen3ScheduleEvent? = nil, index: Int? = nil) {
        self.editing = editing
        self.index = index
        let parts = (editing?.startTime ?? "09:00").split(separator: ":")
        let hour = Int(parts.first ?? "9") ?? 9
        let minute = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        _time = State(initialValue: Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)) ?? Date())
        _day = State(initialValue: editing?.day ?? 1)
        _mode = State(initialValue: editing?.mode == 2 ? 2 : 1)
        _roomID = State(initialValue: editing?.boundaryId ?? "")
    }
    var body: some View {
        Form {
            Section {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                Picker("Day", selection: $day) { ForEach(0..<7, id: \.self) { Text(days[$0]).tag($0) } }
                Picker("Power", selection: $mode) { Text("Eco").tag(1); Text("Normal").tag(2) }
            } footer: { Text("Time at the robot’s location: \(store.serverInfo?.timezone ?? "robot’s configured time zone").") }
            Section {
                if floors.isEmpty { Text("No enabled map. This clean covers the whole home.").foregroundStyle(.secondary) }
                else {
                    Picker("Map", selection: $mapID) {
                        Text("Whole home").tag("")
                        ForEach(floors) { floor in Text(floor.displayName).tag(floor.id) }
                    }
                    if roomsLoading { ProgressView("Loading rooms…") }
                    else if !mapID.isEmpty {
                        Picker("Room", selection: $roomID) {
                            Text("Whole map").tag("")
                            ForEach(rooms) { room in Text(room.name.isEmpty ? "Unnamed room" : room.name).tag(room.id) }
                            if !roomID.isEmpty, !rooms.contains(where: { $0.id == roomID }) {
                                Text(missingRoomTitle).tag(roomID)
                            }
                        }
                        .accessibilityIdentifier("schedule-room")
                    }
                }
            } footer: {
                if mustChooseAnotherRoom {
                    Text(Gen3ScheduleEvent.chooseAnotherRoom)
                } else {
                    Text("This robot cleans one room at a time. Leave the room empty to clean the whole home.")
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if editing != nil {
                Section {
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                        .disabled(saving || !store.canEditSchedule)
                        .accessibilityIdentifier("delete-schedule")
                }
            }
        }
        .navigationTitle(editing == nil ? "New schedule" : "Edit schedule")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this scheduled clean?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete schedule", role: .destructive) { Task { await deleteSaved() } }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }.disabled(saving || !store.canEditSchedule || mustChooseAnotherRoom)
            }
        }
        .task {
            guard let api = store.api, let robot = store.robot else { return }
            floors = (try? await api.maps(robot))?.filter { $0.canClean(generation: robot.type) } ?? []
            if mapID.isEmpty, editing?.boundaryId?.isEmpty == false, let floor = floors.first { mapID = floor.id }
        }
        .task(id: mapID) { await loadRooms() }
    }
    private var mustChooseAnotherRoom: Bool {
        guard let saved = editing?.boundaryId, !saved.isEmpty, !roomID.isEmpty else { return false }
        if rooms.contains(where: { $0.id == roomID }) { return false }
        if roomsLoading { return true }
        return !mapID.isEmpty || (editing?.boundaryName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false)
    }
    private var missingRoomTitle: String {
        let name = editing?.boundaryName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Saved room" : name
    }
    private func loadRooms() async {
        let preserved = roomID
        rooms = []; roomsLoading = false
        guard let floor = floors.first(where: { $0.id == mapID }), let robot = store.robot, let api = store.api else { return }
        roomsLoading = true
        defer { if !Task.isCancelled { roomsLoading = false } }
        rooms = (try? await api.boundaries(robot, map: floor).filter(\.isRoom)) ?? []
        if preserved.isEmpty || rooms.contains(where: { $0.id == preserved }) || editing != nil {
            roomID = preserved
        } else {
            roomID = ""
        }
    }
    private func save() async {
        saving = true; error = nil
        defer { saving = false }
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        let text = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
        let chosen = rooms.first { $0.id == roomID }
        let event = Gen3ScheduleEvent(day: day, startTime: text, mode: mode, boundaryId: roomID.isEmpty ? nil : roomID, boundaryName: chosen?.name)
        do {
            try event.validate()
            let events: [Gen3ScheduleEvent]
            if let editing, let index {
                events = try Gen3ScheduleEvent.replacing(store.gen3Events, index: index, original: editing, with: event)
            } else {
                events = store.gen3Events + [event]
            }
            _ = await store.saveGen3Schedule(events)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func deleteSaved() async {
        guard let editing, let index else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let events = try Gen3ScheduleEvent.removing(store.gen3Events, index: index, original: editing)
            if await store.saveGen3Schedule(events) { dismiss() }
            else if let message = store.scheduleError { error = message }
        } catch { self.error = error.localizedDescription }
    }
}

struct ScheduleEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var original: CleaningSchedule? = nil
    @State private var time = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: 9))!

    init(original: CleaningSchedule? = nil) {
        self.original = original
        guard let original else { return }
        let plan = original.cleaningPlan
        _mode = State(initialValue: plan.mode)
        _gentle = State(initialValue: plan.gentle)
        _enabled = State(initialValue: original.enabled)
        _days = State(initialValue: Set(original.days))
        _mapID = State(initialValue: plan.mapID ?? "")
        _zones = State(initialValue: Set(plan.zoneIDs))
        _pendingZones = State(initialValue: Set(plan.zoneIDs))
        let parts = original.time.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2, let value = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: parts[0], minute: parts[1])) {
            _time = State(initialValue: value)
        }
    }
    @State private var days = Set<ScheduleDay>()
    @State private var enabled = true
    @State private var mode = "eco"
    @State private var gentle = false
    @State private var floors = [FloorMap]()
    @State private var mapID = ""
    @State private var rooms = [Boundary]()
    @State private var zones = Set<String>()
    @State private var pendingZones = Set<String>()
    @State private var mapsReady = false
    @State private var roomsLoading = false
    @State private var roomsError: String?
    @State private var error: String?
    @State private var saving = false
    @State private var confirmingDelete = false
    private var canSave: Bool { !days.isEmpty && mapsReady && !roomsLoading && !saving && store.canEditSchedule }
    var body: some View {
        Form {
            Section {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                Toggle("Enabled", isOn: $enabled)
            } footer: { Text("Time at the robot’s location: \(store.serverInfo?.timezone ?? "robot’s configured time zone").") }
            Section("Repeat") {
                ForEach(ScheduleDay.allCases) { day in
                    Button {
                        days = days.contains(day) ? days.subtracting([day]) : days.union([day])
                    } label: {
                        HStack {
                            Text(day.title).foregroundStyle(.primary)
                            Spacer()
                            if days.contains(day) { Image(systemName: "checkmark").foregroundStyle(.teal) }
                        }.frame(maxWidth: .infinity, minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("schedule-day-" + day.rawValue)
                    .accessibilityValue(days.contains(day) ? "Selected" : "Not selected")
                }
            }
            Section {
                Picker("Power", selection: $mode) {
                    Text("Eco").tag("eco")
                    Text("Turbo").tag("turbo")
                    if mode != "eco" && mode != "turbo" { Text(mode.capitalized).tag(mode) }
                }
                Toggle("Gentle navigation", isOn: $gentle)
                if !mapsReady { ProgressView("Loading saved maps…") }
                else {
                    Picker("Saved map", selection: $mapID) {
                        Text("Without a map").tag("")
                        ForEach(floors) { floor in Text(floor.displayName).tag(floor.id) }
                        if !mapID.isEmpty, !floors.contains(where: { $0.id == mapID }) { Text("Saved map").tag(mapID) }
                    }
                }
            } header: { Text("Cleaning options") } footer: {
                if !mapID.isEmpty, mapsReady, !floors.contains(where: { $0.id == mapID }) {
                    Text(ScheduleCleaningCheck.missingMap)
                } else {
                    Text(mapID.isEmpty ? "Cleaning without a saved map cannot use saved no-go areas or rooms." : "Saved no-go areas are applied. Leave all rooms unselected to clean the whole floor.")
                }
            }
            if !mapID.isEmpty {
                Section("Rooms") {
                    if roomsLoading { ProgressView("Loading rooms…") }
                    else if let roomsError { Text(roomsError).foregroundStyle(.secondary) }
                    else if rooms.isEmpty && missingZones.isEmpty { Text("No cleaning zones configured. The whole floor will be cleaned.").foregroundStyle(.secondary) }
                    else {
                        ForEach(rooms) { room in
                            Toggle(room.name.isEmpty ? "Unnamed room" : room.name, isOn: Binding(get: { zones.contains(room.id) }, set: { selected in
                                if selected { zones.insert(room.id) } else { zones.remove(room.id) }
                            }))
                        }
                        ForEach(missingZones, id: \.self) { id in
                            Toggle("Saved room", isOn: Binding(get: { zones.contains(id) }, set: { selected in
                                if selected { zones.insert(id) } else { zones.remove(id) }
                            }))
                        }
                        if !missingZones.isEmpty { Text(ScheduleCleaningCheck.missingRoom).foregroundStyle(.secondary) }
                    }
                }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if let error = store.scheduleError { Section { Text(error).foregroundStyle(.secondary) } }
            if store.scheduleNeedsRefresh {
                Button("Refresh saved schedules") { Task { await store.refreshSchedule(); if !store.scheduleNeedsRefresh { dismiss() } } }.disabled(saving || store.pending != nil)
            }
            Section { Text("Repeats weekly on the selected days. You can turn it off or delete it after testing Activity.").foregroundStyle(.secondary) }
            if original != nil {
                Section {
                    Button("Delete", role: .destructive) { confirmingDelete = true }
                        .disabled(saving || !store.canEditSchedule || original?.id == nil)
                        .accessibilityIdentifier("delete-schedule")
                }
            }
        }
        .disabled(saving)
        .confirmationDialog("Delete this repeating schedule?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete schedule", role: .destructive) { Task { await deleteSaved() } }
        }
        .navigationTitle(original == nil ? "New schedule" : "Edit schedule")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .foregroundStyle(canSave ? Color.teal : Color.secondary)
                    .disabled(!canSave)
                    .accessibilityIdentifier("save-schedule")
            }
        }
        .task {
            if let original {
                days = Set(original.days); enabled = original.enabled
                let parts = original.time.split(separator: ":").compactMap { Int($0) }
                if parts.count == 2, let value = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: parts[0], minute: parts[1])) { time = value }
                let plan = original.cleaningPlan
                mode = plan.mode; gentle = plan.gentle
                pendingZones = Set(plan.zoneIDs)
                mapID = plan.mapID ?? ""
            } else {
                mode = store.mode; gentle = store.gentle
            }
            if store.demo {
                floors = store.maps.filter { $0.canClean(generation: store.robot?.type ?? "neato.gen4") }
                if original == nil { mapID = floors.first?.id ?? "" }
                mapsReady = true
                return
            }
            guard let api = store.api, let robot = store.robot else { mapsReady = true; return }
            do {
                floors = try await api.maps(robot).filter { $0.canClean(generation: robot.type) }
                if original == nil { mapID = floors.first?.id ?? "" }
                mapsReady = true
            } catch { self.error = "Couldn’t load maps. Close this form and try again. " + error.localizedDescription; mapsReady = true }
        }
        .task(id: mapID + "|" + floors.map(\.id).sorted().joined(separator: ",") + (mapsReady ? "|ready" : "")) { await loadRooms() }
    }
    private var missingZones: [String] {
        let available = Set(rooms.map(\.id))
        return zones.subtracting(available).sorted()
    }
    private func loadRooms() async {
        rooms = []; roomsError = nil; roomsLoading = false
        guard !mapID.isEmpty else { zones = []; return }
        guard mapsReady else { return }
        if store.demo {
            rooms = (try? DemoContent.boundaries().filter(\.isRoom)) ?? []
            restoreZones()
            return
        }
        guard let floor = floors.first(where: { $0.id == mapID }), let robot = store.robot, let api = store.api else {
            restoreZones()
            return
        }
        roomsLoading = true
        defer { if !Task.isCancelled { roomsLoading = false } }
        do {
            let value = try await api.boundaries(robot, map: floor)
            guard !Task.isCancelled else { return }
            rooms = value.filter(\.isRoom)
            restoreZones()
        } catch { if !Task.isCancelled { roomsError = ScheduleCleaningCheck.roomsUnavailable } }
    }
    private func restoreZones() {
        if !pendingZones.isEmpty {
            zones = pendingZones
            pendingZones = []
        } else {
            zones = zones.intersection(Set(rooms.map(\.id)))
        }
    }
    private func save() async {
        let selectedRobot = store.selectedID
        let selectedServer = store.server?.origin
        saving = true; error = nil
        defer { saving = false }
        do {
            let components = Calendar.current.dateComponents([.hour, .minute], from: time)
            let text = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
            let ordered = ScheduleDay.allCases.filter { days.contains($0) }
            let chosenMap = mapID.isEmpty ? nil : mapID
            if !store.demo, let api = store.api, let robot = store.robot {
                let current = try await api.maps(robot).filter { $0.canClean(generation: robot.type) }
                let mapExists = chosenMap == nil || current.contains { $0.id == chosenMap }
                var available = Set<String>()
                var roomsLoaded = roomsError == nil
                if mapExists, let chosenMap, let floor = current.first(where: { $0.id == chosenMap }) {
                    let boundaries = try await api.boundaries(robot, map: floor)
                    available = Set(boundaries.filter(\.isRoom).map(\.id))
                    roomsLoaded = true
                }
                if let refusal = ScheduleCleaningCheck.refusal(mapID: chosenMap, mapExists: mapExists, zoneIDs: zones.sorted(), availableZoneIDs: available, roomsLoaded: roomsLoaded || zones.isEmpty) {
                    throw ClientError.message(refusal)
                }
            }
            let event: CleaningSchedule
            if let original {
                event = try original.updating(days: ordered, time: text, enabled: enabled, mode: mode, gentle: gentle, mapID: chosenMap, zoneIDs: zones.sorted())
            } else {
                var created = try CleaningSchedule.create(days: ordered, time: text, mode: mode, gentle: gentle, mapID: chosenMap, zoneIDs: zones.sorted())
                created.enabled = enabled
                event = created
            }
            guard store.selectedID == selectedRobot, store.server?.origin == selectedServer else {
                throw ClientError.message("The selected robot changed. Close this form and try again.")
            }
            if await store.saveSchedule(event) { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
    private func deleteSaved() async {
        guard let id = original?.id else { return }
        saving = true
        error = nil
        defer { saving = false }
        if await store.saveSchedule(nil, deleting: id) { dismiss() }
        else if let message = store.scheduleError { error = message }
    }
}
