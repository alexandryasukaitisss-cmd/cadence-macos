import CadenceCore
import Foundation
import XCTest

final class SideAPlannerTests: XCTestCase {
    private func makeTrack(id: Int, seconds: TimeInterval, favorite: Bool = false) -> MusicTrack {
        MusicTrack(
            id: id,
            persistentID: "PID-\(id)",
            title: "Track \(id)",
            artist: "Artist \(id)",
            album: "Album",
            albumArtist: "Artist \(id)",
            duration: seconds,
            favorited: favorite
        )
    }

    func testFindsExactWholeTrackSequenceWithoutExceedingBudgetOrRepeating() {
        let library = [
            makeTrack(id: 1, seconds: 240), // 4:00
            makeTrack(id: 2, seconds: 195), // 3:15
            makeTrack(id: 3, seconds: 310), // 5:10
            makeTrack(id: 4, seconds: 275), // 4:35
            makeTrack(id: 5, seconds: 360), // 6:00
            makeTrack(id: 6, seconds: 180)  // 3:00
        ]
        // 23 minutes = 1380s. Subset {1(240), 2(195), 3(310), 4(275), 5(360)} = 1380s exact!
        let plan = SideAPlanner.plan(from: library, budgetSeconds: 23 * 60, seed: 42)
        XCTAssertFalse(plan.tracks.isEmpty)
        XCTAssertLessThanOrEqual(plan.totalDuration, 23 * 60)
        XCTAssertEqual(Set(plan.tracks.map(\.id)).count, plan.tracks.count, "No duplicate tracks")
        XCTAssertEqual(plan.remainingSlackSeconds, 0, accuracy: 0.01)
    }

    func testReportsNoWholeTrackFitsWhenAllTracksExceedBudget() {
        let library = [
            makeTrack(id: 1, seconds: 300),
            makeTrack(id: 2, seconds: 250)
        ]
        let plan = SideAPlanner.plan(from: library, budgetSeconds: 180)
        XCTAssertTrue(plan.tracks.isEmpty)
        XCTAssertTrue(plan.noWholeTrackFits)
    }

    func testReplanReportsOverrunWhenCurrentTrackExceedsDepartureTime() {
        let now = Date(timeIntervalSince1970: 10_000)
        let departure = now.addingTimeInterval(90)
        let library = [makeTrack(id: 1, seconds: 180), makeTrack(id: 2, seconds: 60)]

        let plan = SideAPlanner.replanRemaining(
            from: library,
            departureDate: departure,
            now: now,
            currentTrackRemainingSeconds: 135,
            excludingTrackIDs: [1]
        )
        XCTAssertTrue(plan.tracks.isEmpty)
        XCTAssertEqual(plan.currentTrackOverrunSeconds ?? 0, 45, accuracy: 0.1)
    }

    func testReplanFitsOnlyUnplayedTracksAfterCurrentTrack() {
        let now = Date(timeIntervalSince1970: 10_000)
        let departure = now.addingTimeInterval(600) // 10:00 left
        let library = [
            makeTrack(id: 1, seconds: 200),
            makeTrack(id: 2, seconds: 210),
            makeTrack(id: 3, seconds: 180),
            makeTrack(id: 4, seconds: 300)
        ]
        // Current track has 120s left -> 480s remaining for unplayed tracks excluding #1.
        // Best fit from {2(210), 3(180), 4(300)} <= 480 is {3(180), 4(300)} = 480s exact!
        let plan = SideAPlanner.replanRemaining(
            from: library,
            departureDate: departure,
            now: now,
            currentTrackRemainingSeconds: 120,
            excludingTrackIDs: [1]
        )
        XCTAssertNil(plan.currentTrackOverrunSeconds)
        XCTAssertFalse(plan.tracks.contains(where: { $0.id == 1 }))
        XCTAssertEqual(plan.totalDuration, 480, accuracy: 0.01)
    }
}
