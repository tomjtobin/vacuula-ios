import Foundation
import Testing
@testable import VacuulaCore

struct RoomCleanTests {
    @Test func anInactiveMapBlocksBeforeRoomsOrTheBase() {
        let block = RoomCleanReadiness.block(hasActiveMap: false, roomCount: 0, docked: false)
        #expect(block == .mapInactive)
        #expect(block?.explanation == "Activate a floor map in the web app before cleaning a room.")
    }

    @Test func missingRoomsBlockEvenWhenTheRobotIsAwayFromTheBase() {
        let block = RoomCleanReadiness.block(hasActiveMap: true, roomCount: 0, docked: false)
        #expect(block == .noRooms)
        #expect(block?.explanation.contains("Add cleaning zones") == true)
    }

    @Test func aReadyMapStillNeedsTheRobotOnItsBase() {
        let block = RoomCleanReadiness.block(hasActiveMap: true, roomCount: 1, docked: false)
        #expect(block == .notOnBase)
    }

    @Test func oneRoomOnTheActiveMapCanStart() {
        #expect(RoomCleanReadiness.block(hasActiveMap: true, roomCount: 1, docked: true) == nil)
    }

    @Test func anActiveCleanHidesRoomStartEvenOffTheBase() {
        let block = RoomCleanReadiness.block(hasActiveMap: true, roomCount: 1, docked: false, activity: .cleaning)
        #expect(block == .busy(.cleaning))
        #expect(block?.offersRoomChoice == false)
        #expect(block?.explanation == "The robot is already cleaning.")
    }

    @Test func aPausedCleanAndTheReturnTripAlsoBlockANewRoom() {
        #expect(RoomCleanReadiness.activity(state: "paused", action: "cleaning") == .paused)
        #expect(RoomCleanReadiness.activity(state: "busy", action: "docking") == .returning)
        #expect(RoomCleanReadiness.activity(state: "idle", action: "invalid") == nil)
        #expect(RoomCleanReadiness.block(hasActiveMap: true, roomCount: 1, docked: true, activity: .paused)?.explanation.contains("paused") == true)
    }

    @Test func aBusyRobotIsRefusedBeforeTheBaseOrTheRoom() {
        let refusal = RoomStart.refusal(docked: false, startAvailable: false, roomStillValid: false)
        #expect(refusal == .robotBusy)
        #expect(refusal?.explanation(roomName: "Kitchen") == "Kitchen did not start. The robot is busy.")
    }

    @Test func anOffBaseRobotAndAMissingRoomAreNamedSeparately() {
        #expect(RoomStart.refusal(docked: false, startAvailable: true, roomStillValid: true) == .notOnBase)
        #expect(RoomStart.refusal(docked: true, startAvailable: true, roomStillValid: false)?.explanation(roomName: "Kitchen").contains("no longer on the map") == true)
        #expect(RoomStart.refusal(docked: true, startAvailable: true, roomStillValid: true) == nil)
    }

    @Test func theRequestedRoomKeepsItsNameThroughStartAndTimeout() throws {
        let kitchen = try JSONDecoder().decode(Boundary.self, from: Data(#"{"id":"kitchen","name":" Kitchen ","type":"polygon","function":"cleaning","enabled":true,"vertices":[[0,0],[1,0],[1,1]]}"#.utf8))
        let unnamed = try JSONDecoder().decode(Boundary.self, from: Data(#"{"id":"x","name":"  ","type":"polygon","function":"cleaning","enabled":true,"vertices":[[0,0],[1,0],[1,1]]}"#.utf8))
        #expect(RoomStart.displayName(for: [unnamed, kitchen]) == "Kitchen, Unnamed room")
        #expect(RoomStart.progress(roomName: "Kitchen") == "Starting Kitchen…")
        #expect(RoomStart.started(roomName: "Kitchen") == "Kitchen cleaning is in progress.")
        #expect(RoomStart.unconfirmed(roomName: "Kitchen").contains("not sent again"))
    }

    @Test func onlyTheEnabledMapIsActive() throws {
        let idle = try JSONDecoder().decode(FloorMap.self, from: Data(#"{"id":"old","name":"Old","enabled":false}"#.utf8))
        let current = try JSONDecoder().decode(FloorMap.self, from: Data(#"{"id":"now","name":"Now","enabled":true}"#.utf8))
        #expect(FloorMap.active(in: [idle, current], generation: "neato.gen3")?.id == "now")
        #expect(FloorMap.active(in: [idle], generation: "neato.gen3")?.id == nil)
    }
}
