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
