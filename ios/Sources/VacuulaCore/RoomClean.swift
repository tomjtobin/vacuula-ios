import Foundation

/// A clean already in progress. Starting another room is not offered.
public enum RoomCleanActivity: Equatable, Sendable {
    case cleaning
    case paused
    case returning
}

/// Why a one-room clean cannot start yet.
public enum RoomCleanBlock: Equatable, Sendable {
    case mapInactive
    case noRooms
    case notOnBase
    case busy(RoomCleanActivity)

    /// The room picker stays available only when the robot is idle and off its base.
    public var offersRoomChoice: Bool {
        if case .notOnBase = self { return true }
        return false
    }

    public var explanation: String {
        switch self {
        case .mapInactive:
            return "Activate a floor map in the web app before cleaning a room."
        case .noRooms:
            return "No rooms configured. Add cleaning zones in the web app."
        case .notOnBase:
            return "Place the robot on its base before starting room cleaning."
        case .busy(.cleaning):
            return "The robot is already cleaning."
        case .busy(.paused):
            return "This clean is paused. Resume or stop it before starting a room."
        case .busy(.returning):
            return "The robot is returning to base."
        }
    }
}

public enum RoomCleanReadiness {
    /// Docking, a paused clean and any busy run come before setup and the base.
    public static func activity(state: String, action: String) -> RoomCleanActivity? {
        if action == "docking" { return .returning }
        if state == "paused" { return .paused }
        if state == "busy" { return .cleaning }
        return nil
    }

    public static func block(hasActiveMap: Bool, roomCount: Int, docked: Bool, activity: RoomCleanActivity? = nil) -> RoomCleanBlock? {
        if let activity { return .busy(activity) }
        if !hasActiveMap { return .mapInactive }
        if roomCount == 0 { return .noRooms }
        if !docked { return .notOnBase }
        return nil
    }
}

/// A room start that was refused before any command was sent.
public enum RoomStartRefusal: Equatable, Sendable {
    case notOnBase
    case roomUnavailable
    case robotBusy

    public func explanation(roomName: String) -> String {
        switch self {
        case .notOnBase:
            return "\(roomName) did not start. The robot is not on its base."
        case .roomUnavailable:
            return "\(roomName) did not start. That room is no longer on the map."
        case .robotBusy:
            return "\(roomName) did not start. The robot is busy."
        }
    }
}

/// The request was sent once and the robot did not confirm it. It must not be sent again.
public struct UnconfirmedRoomStart: Error {
    public init() {}
}

public enum RoomStart {
    /// Busy wins over the base, because a cleaning robot is also away from it.
    public static func refusal(docked: Bool, startAvailable: Bool, roomStillValid: Bool) -> RoomStartRefusal? {
        if !startAvailable { return .robotBusy }
        if !docked { return .notOnBase }
        if !roomStillValid { return .roomUnavailable }
        return nil
    }

    public static func displayName(for boundaries: [Boundary]) -> String {
        let names = boundaries.map { boundary -> String in
            let trimmed = boundary.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Unnamed room" : trimmed
        }.sorted()
        return names.isEmpty ? "Room" : names.joined(separator: ", ")
    }

    public static func progress(roomName: String) -> String { "Starting \(roomName)…" }
    public static func started(roomName: String) -> String { "\(roomName) cleaning is in progress." }
    public static func unconfirmed(roomName: String) -> String {
        "\(roomName) was requested once. The robot has not confirmed it, so the status was refreshed and the command was not sent again."
    }
    public static func mapInactive(roomName: String) -> String { "\(roomName) did not start. This map is not active." }
}
