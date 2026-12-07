import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let item = try? value.decode(Bool.self) { self = .bool(item) }
        else if let item = try? value.decode(String.self) { self = .string(item) }
        else if let item = try? value.decode(Double.self) { self = .number(item) }
        else if let item = try? value.decode([String: JSONValue].self) { self = .object(item) }
        else { self = .array(try value.decode([JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .bool(let item): try value.encode(item)
        case .object(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .null: try value.encodeNil()
        }
    }
    public var string: String? { if case .string(let item) = self { return item }; return nil }
}

public struct RobotNotification: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let robot: String
    public let messageCode: String
    public let payload: [String: JSONValue]?
    public let receivedAt: String
    enum CodingKeys: String, CodingKey {
        case id, robot, payload
        case messageCode = "message_code", receivedAt = "received_at"
    }
    public init(id: Int64, robot: String, messageCode: String, payload: [String: JSONValue]? = nil, receivedAt: String) {
        self.id = id; self.robot = robot; self.messageCode = messageCode; self.payload = payload; self.receivedAt = receivedAt
    }
    public var date: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: receivedAt) ?? ISO8601DateFormatter().date(from: receivedAt)
    }
    public var roomName: String? {
        for key in ["zone_name", "boundary_name", "room_name", "room"] {
            let name = payload?[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty { return name }
        }
        return nil
    }
    public var presentation: ActivityPresentation { RobotEventCopy.activity(code: messageCode, room: roomName) }
}

/// English titles for the events a D7 actually reports. An unknown code stays readable and does not describe the robot’s current state.
public enum RobotEventCopy {
    public static func activity(code: String, room: String?) -> ActivityPresentation {
        let known = catalog[code]
        var detail = known?.detail ?? "The robot reported this. Its current status is unchanged."
        if code == "nav_floorplan_zone_unreachable" {
            detail = room.map { "The robot couldn’t reach \($0). Check that the route is clear." } ?? "The robot couldn’t reach a selected room. Check its access."
        } else if let room, !detail.localizedCaseInsensitiveContains(room) {
            detail += " Room: \(room)."
        }
        if let known {
            return ActivityPresentation(title: known.title, detail: detail, attention: known.attention, symbol: known.symbol)
        }
        return ActivityPresentation(title: readable(code), detail: detail, attention: false, symbol: "info.circle")
    }
    public static func issue(code: String) -> (title: String, detail: String) {
        switch code {
        case "dustbin_missing": return ("Dirt bin missing", "Put the dirt bin back in securely before resuming cleaning.")
        case "picked_up": return ("Robot lifted", "Place the robot on the floor before resuming cleaning.")
        default:
            if let known = catalog[code] { return (known.title, known.detail) }
            return (readable(code), "Check the robot before continuing.")
        }
    }
    private static func readable(_ code: String) -> String {
        code.replacingOccurrences(of: "_", with: " ").capitalized
    }
    private struct Copy {
        let title: String
        let detail: String
        let attention: Bool
        let symbol: String
    }
    private static let catalog: [String: Copy] = [
        "routine_cleaning_start": .init(title: "Scheduled clean started", detail: "The robot started its scheduled clean.", attention: false, symbol: "calendar.badge.clock"),
        "sched_reminder": .init(title: "Scheduled clean is about to start", detail: "A saved time is about to begin.", attention: false, symbol: "calendar.badge.clock"),
        "cleaning_started": .init(title: "Cleaning started", detail: "The robot started cleaning.", attention: false, symbol: "play.circle"),
        "returning_to_base": .init(title: "Returning to base", detail: "The robot is going back to its base.", attention: false, symbol: "house"),
        "clean_done": .init(title: "Cleaning finished", detail: "The robot finished this clean.", attention: false, symbol: "checkmark.circle"),
        "routine_cleaning_start_offbase_error": .init(title: "Scheduled clean couldn’t start", detail: "The robot was off its base. Place it on the base before the next scheduled clean.", attention: true, symbol: "calendar.badge.exclamationmark"),
        "routine_cleaning_start_low_battery_error": .init(title: "Scheduled clean couldn’t start", detail: "The battery was too low. Let the robot charge on its base.", attention: true, symbol: "battery.25percent"),
        "not_on_charge_base": .init(title: "Not on the base", detail: "Put the robot on its base before starting.", attention: true, symbol: "house"),
        "nav_floorplan_zone_unreachable": .init(title: "Room couldn’t be reached", detail: "The robot couldn’t reach a selected room. Check its access.", attention: true, symbol: "door.left.hand.closed"),
        "persistent_relocalization_fail": .init(title: "Robot couldn’t locate itself", detail: "The robot couldn’t match its surroundings to the saved map. Check its current status before starting another clean.", attention: true, symbol: "map"),
        "persistent_relocalization_fail_clean": .init(title: "Robot couldn’t locate itself", detail: "The robot couldn’t match its surroundings to the saved map. Check its current status before starting another clean.", attention: true, symbol: "map"),
        "persistent_relocalization_fail_cancel": .init(title: "Robot couldn’t locate itself", detail: "The robot couldn’t match its surroundings to the saved map. Check its current status before starting another clean.", attention: true, symbol: "map"),
        "fuel_less_than_10": .init(title: "Battery was low", detail: "The robot reported a low battery. Check its current charging status.", attention: true, symbol: "battery.0percent"),
        "batt_low": .init(title: "Battery is low", detail: "Put the robot on its base to charge.", attention: true, symbol: "battery.25percent"),
        "batt_deep_discharge": .init(title: "Battery is critically low", detail: "Put the robot on its base to charge.", attention: true, symbol: "battery.0percent"),
        "batt_temperature_warning": .init(title: "Battery is too warm", detail: "Let the battery cool down before cleaning.", attention: true, symbol: "thermometer.medium"),
        "batt_safety_shutdown": .init(title: "Battery safety shutdown", detail: "Let the robot cool down, then restart it.", attention: true, symbol: "battery.0percent"),
        "batt_base_no_power": .init(title: "Base has no power", detail: "Check that the charge base is plugged in.", attention: true, symbol: "powerplug"),
        "clean_completed_to_start": .init(title: "Return the robot to its base", detail: "The clean finished away from the base. Put the robot back on its base.", attention: true, symbol: "house"),
        "clean_incomplete_to_start": .init(title: "Return the robot to its base", detail: "The clean stopped before it finished. Put the robot back on its base.", attention: true, symbol: "house"),
        "nav_stuck": .init(title: "Robot is stuck", detail: "Clear its path so it can move.", attention: true, symbol: "exclamationmark.triangle"),
        "nav_undocking_failed": .init(title: "Couldn’t leave the base", detail: "Clear the path in front of the base.", attention: true, symbol: "door.left.hand.closed"),
        "maint_brush_stuck": .init(title: "Brush is stuck", detail: "Clear the brush before continuing.", attention: true, symbol: "exclamationmark.triangle"),
        "dustbin_full": .init(title: "Dirt bin is full", detail: "Empty the dirt bin before continuing.", attention: true, symbol: "trash"),
        "dustbin_missing": .init(title: "Dirt bin missing", detail: "Put the dirt bin back in.", attention: true, symbol: "trash"),
        "gen_picked_up": .init(title: "Robot was lifted", detail: "Put the robot back on the floor.", attention: true, symbol: "arrow.up"),
    ]
}

/// One meaningful change in the live robot status. The first status after connecting is a baseline and produces nothing.
public enum ObservedActivity {
    public static func code(from previous: RobotState, to current: RobotState) -> String? {
        if let code = current.primaryIssue?.code, code != previous.primaryIssue?.code { return code }
        if current.state == "error" { return nil }
        if previous.state != "busy", current.state == "busy", current.action == "cleaning" { return "cleaning_started" }
        if previous.action != "docking", current.action == "docking" { return "returning_to_base" }
        let wasWorking = previous.state == "busy" || previous.state == "paused"
        let stillWorking = current.state == "busy" || current.state == "paused"
        if wasWorking, !stillWorking, current.action != "docking" { return "clean_done" }
        return nil
    }
}

/// A Notification Center item for one new live event. History loaded on reconnect does not produce one.
public struct SystemEventNotice: Equatable, Sendable {
    public let id: Int64
    public let title: String
    public let body: String
    public init(id: Int64, title: String, body: String) {
        self.id = id; self.title = title; self.body = body
    }
    public static func live(item: RobotNotification, wasNew: Bool, historyReady: Bool) -> SystemEventNotice? {
        guard wasNew, historyReady, let date = item.date, abs(date.timeIntervalSinceNow) < 120 else { return nil }
        let text = item.presentation
        return SystemEventNotice(id: item.id, title: text.title, body: text.detail)
    }
}

public struct ActivityPresentation: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let attention: Bool
    public let symbol: String
}

public struct NotificationPage: Decodable, Sendable {
    public let notifications: [RobotNotification]
    public let nextBefore: Int64?
    enum CodingKeys: String, CodingKey { case notifications; case nextBefore = "next_before" }
}

/// Read markers are device-local. IDs are scoped by server and robot in AppStore.
public struct ActivityTimeline: Sendable {
    public private(set) var items: [RobotNotification] = []
    public private(set) var readIDs: Set<Int64>
    public init(readIDs: Set<Int64> = []) { self.readIDs = readIDs }
    public var unreadCount: Int { items.filter { !readIDs.contains($0.id) }.count }
    public func isUnread(_ item: RobotNotification) -> Bool { !readIDs.contains(item.id) }
    @discardableResult public mutating func merge(_ incoming: [RobotNotification], robot: String) -> [RobotNotification] {
        let known = Set(items.map(\.id))
        var merged = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for item in incoming where item.robot == robot && item.id > 0 { merged[item.id] = item }
        items = merged.values.sorted { $0.id > $1.id }
        return items.filter { !known.contains($0.id) }
    }
    public mutating func markRead(_ id: Int64) { readIDs.insert(id) }
    public mutating func markAllRead() { readIDs.formUnion(items.map(\.id)) }
}
