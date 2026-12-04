import Foundation
import Testing
@testable import VacuulaCore

struct ScheduleTests {
    @Test func createWholeFloorAndRooms() throws {
        let floor = try CleaningSchedule.create(days: [.mon, .fri], time: "09:05", mode: "eco", gentle: true, mapID: "floor")
        let payload = try floor.updatePayload()
        #expect(payload["ability"] as? String == "scheduling.update")
        let event = try #require(payload["event"] as? [String: Any])
        #expect(event["id"] == nil)
        let command = try #require(event["command"] as? [String: Any])
        let runs = try #require(command["runs"] as? [[String: Any]])
        let map = try #require(runs[0]["map"] as? [String: Any])
        #expect(map["rank_id"] as? String == "floor")
        #expect(map["track_id"] is NSNull)
        #expect(map["nogo_enabled"] as? Bool == true)
        #expect((runs[0]["settings"] as? [String: String])?["navigation_mode"] == "gentle")
        let rooms = try CleaningSchedule.create(days: [.sun], time: "23:59", mode: "turbo", gentle: false, mapID: "floor", zoneIDs: ["kitchen", "hall"])
        let roomEvent = try #require(try rooms.updatePayload()["event"] as? [String: Any])
        let roomRuns = try #require((roomEvent["command"] as? [String: Any])?["runs"] as? [[String: Any]])
        #expect(roomRuns.count == 2)
        #expect((roomRuns[1]["map"] as? [String: Any])?["track_id"] as? String == "hall")
    }
    @Test func editsPreserveExistingCommandAndID() throws {
        let data = Data("""
        {"id":"42","enabled":true,"days":["tue"],"time":"10:00","command":{"ability":"cleaning.start","force_floorplan":true,"future":{"value":[null,3]},"runs":[{"settings":{"mode":"max"},"map":null}]}}
        """.utf8)
        let original = try JSONDecoder().decode(CleaningSchedule.self, from: data)
        var edited = original
        edited.enabled = false; edited.time = "11:30"; edited.days = [.wed]
        let event = try #require(try edited.updatePayload()["event"] as? [String: Any])
        let roundTrip = try JSONDecoder().decode(CleaningSchedule.self, from: JSONSerialization.data(withJSONObject: event))
        #expect(roundTrip.command == original.command)
        #expect(roundTrip.id == "42")
        #expect(!roundTrip.enabled)
    }
    @Test func editingCleaningOptionsKeepsTheSameEvent() throws {
        var original = try CleaningSchedule.create(days: [.mon], time: "09:00", mode: "eco", gentle: false, mapID: "floor", zoneIDs: ["kitchen"])
        original.id = "42"
        #expect(original.cleaningPlan == CleaningPlan(mode: "eco", gentle: false, mapID: "floor", zoneIDs: ["kitchen"]))
        let updated = try original.updating(days: [.tue], time: "18:00", enabled: false, mode: "turbo", gentle: true, mapID: "floor", zoneIDs: ["hall"])
        #expect(updated.id == "42")
        #expect(updated.time == "18:00")
        #expect(updated.days == [.tue])
        #expect(!updated.enabled)
        #expect(updated.cleaningPlan == CleaningPlan(mode: "turbo", gentle: true, mapID: "floor", zoneIDs: ["hall"]))
    }
    @Test func aMissingMapOrRoomStopsTheSave() throws {
        let saved = Data(#"{"id":"42","enabled":true,"days":["tue"],"time":"10:00","command":{"ability":"cleaning.start","runs":[{"settings":{"mode":"turbo","navigation_mode":"gentle"},"map":{"rank_id":"floor","track_id":null}}]}}"#.utf8)
        let event = try JSONDecoder().decode(CleaningSchedule.self, from: saved)
        #expect(event.cleaningPlan == CleaningPlan(mode: "turbo", gentle: true, mapID: "floor", zoneIDs: []))
        #expect(ScheduleCleaningCheck.refusal(mapID: "floor", mapExists: false, zoneIDs: [], availableZoneIDs: [], roomsLoaded: true) == ScheduleCleaningCheck.missingMap)
        #expect(ScheduleCleaningCheck.refusal(mapID: "floor", mapExists: true, zoneIDs: ["kitchen"], availableZoneIDs: [], roomsLoaded: true) == ScheduleCleaningCheck.missingRoom)
        #expect(ScheduleCleaningCheck.refusal(mapID: "floor", mapExists: true, zoneIDs: ["kitchen"], availableZoneIDs: [], roomsLoaded: false) == ScheduleCleaningCheck.roomsUnavailable)
        #expect(ScheduleCleaningCheck.refusal(mapID: "floor", mapExists: true, zoneIDs: ["kitchen"], availableZoneIDs: ["kitchen"], roomsLoaded: true) == nil)
    }
    @Test func rejectsInvalidTimesAndDays() throws {
        for time in ["24:00", "12:60", "9:00", "-1:30", "12:3", "12:30:00"] {
            #expect(throws: (any Error).self) { try CleaningSchedule.create(days: [.mon], time: time, mode: "eco", gentle: false, mapID: nil) }
        }
        #expect(throws: (any Error).self) { try CleaningSchedule.create(days: [], time: "09:00", mode: "eco", gentle: false, mapID: nil) }
        #expect(throws: (any Error).self) { try CleaningSchedule.create(days: [.mon, .mon], time: "09:00", mode: "eco", gentle: false, mapID: nil) }
        #expect(throws: (any Error).self) { try CleaningSchedule.create(days: [.mon], time: "09:00", mode: "eco", gentle: false, mapID: nil, zoneIDs: ["zone"]) }
    }
    @Test func confirmsAssignedIDsAndDetectsMismatches() throws {
        let draft = try CleaningSchedule.create(days: [.mon, .fri], time: "09:00", mode: "eco", gentle: false, mapID: nil)
        var saved = draft; saved.id = "new-id"; saved.days = [.fri, .mon]
        #expect(draft.matches(saved))
        if case .object(var fields) = saved.command {
            fields["force_floorplan"] = .bool(true)
            fields["auto_localization"] = .bool(true)
            saved.command = .object(fields)
        }
        #expect(draft.matches(saved))
        #expect(!draft.matches(draft)) // A newly created event needs an assigned ID.
        saved.time = "09:01"
        #expect(!draft.matches(saved))
        #expect(!saved.matches(draft))
    }
    @Test func gen3ScheduleOmitsRoomUnlessOneIsChosen() throws {
        let home = Gen3ScheduleEvent(day: 1, startTime: "09:05", mode: 1)
        let room = Gen3ScheduleEvent(day: 6, startTime: "18:30", mode: 2, boundaryId: "kitchen")
        let homePayload = try home.payload()
        #expect(homePayload["boundaryId"] == nil)
        #expect(homePayload["day"] as? Int == 1)
        #expect(homePayload["mode"] as? Int == 1)
        #expect(try room.payload()["boundaryId"] as? String == "kitchen")
        #expect(Gen3ScheduleEvent.sameList([home], [Gen3ScheduleEvent(day: 1, startTime: "9:05", mode: 1)]))
        #expect(throws: (any Error).self) { try Gen3ScheduleEvent(day: 7, startTime: "09:00", mode: 1).validate() }
        let decoded = try Gen3Schedule.decode(Data(#"{"data":{"enabled":false,"events":[{"day":1,"startTime":"09:05","mode":1,"boundary":{"id":"kitchen","name":"Kitchen"}}]}}"#.utf8))
        #expect(!decoded.enabled)
        #expect(decoded.events.first?.boundaryId == "kitchen")
        #expect(decoded.events.first?.boundaryName == "Kitchen")
        #expect(decoded.events.first?.summary.contains("Kitchen") == true)
        #expect(home.summary.contains("Whole home"))
        let gone = Gen3ScheduleEvent(day: 1, startTime: "09:00", mode: 1, boundaryId: "old")
        #expect(gone.planLine().contains("One room"))
        #expect(gone.planLine(rooms: [], roomsReady: true).contains(CleaningPlan.unavailableRoom))
        let floor = CleaningPlan(mode: "eco", gentle: false, mapID: "floor", zoneIDs: [])
        #expect(floor.listDetail() == "Eco · Whole floor")
        let named = CleaningPlan(mode: "turbo", gentle: false, mapID: "floor", zoneIDs: ["kitchen"])
        #expect(named.listDetail(roomNames: ["kitchen": "Kitchen"], namesReady: true) == "Turbo · Kitchen")
        #expect(named.listDetail(roomNames: [:], namesReady: true) == "Turbo · \(CleaningPlan.unavailableRoom)")
        #expect(CleaningPlan(mode: "eco", gentle: false, mapID: nil, zoneIDs: []).listDetail() == "Eco · Whole home")
        let renamed = Gen3ScheduleEvent(day: 1, startTime: "09:05", mode: 1, boundaryId: "kitchen", boundaryName: "Cook room")
        #expect(Gen3ScheduleEvent.sameList([decoded.events[0]], [renamed]))
        let other = Gen3ScheduleEvent(day: 2, startTime: "07:00", mode: 1)
        let edited = Gen3ScheduleEvent(day: 3, startTime: "10:15", mode: 2, boundaryId: "hall")
        let replaced = try Gen3ScheduleEvent.replacing([other, home], index: 1, original: home, with: edited)
        #expect(replaced == [other, edited])
        #expect(throws: (any Error).self) { try Gen3ScheduleEvent.replacing([other, other], index: 0, original: home, with: edited) }
        #expect(try Gen3ScheduleEvent.removing([other, home], index: 1, original: home) == [other])
        #expect(throws: (any Error).self) { try Gen3ScheduleEvent.removing([other, other], index: 0, original: home) }
    }
}
