import XCTest
@testable import CadenceCore

final class MusicTrackBoundaryTests: XCTestCase {
    func testPendingPlayDoesNotConsumeStalePollAndFrontmostNaturalEndAdvances() {
        var boundary = MusicTrackBoundary()
        XCTAssertNil(boundary.poll(matches: false, hasTrack: true, playing: true, paused: false,
                                   stopped: false, position: 4, duration: 60, userActive: false, startupExpired: false))
        XCTAssertNil(boundary.poll(matches: true, hasTrack: true, playing: true, paused: false,
                                   stopped: false, position: 59, duration: 60, userActive: true, startupExpired: false))
        XCTAssertEqual(boundary.poll(matches: false, hasTrack: false, playing: false, paused: false,
                                     stopped: true, position: 0, duration: 0, userActive: true, startupExpired: true), .ended)
    }

    func testVisibleManualTrackChangeYieldsWhileHiddenTransitionAdvances() {
        for active in [true, false] {
            var boundary = MusicTrackBoundary()
            _ = boundary.poll(matches: true, hasTrack: true, playing: true, paused: false,
                              stopped: false, position: 12, duration: 60, userActive: active, startupExpired: false)
            XCTAssertEqual(boundary.poll(matches: false, hasTrack: true, playing: true, paused: false,
                                         stopped: false, position: 0, duration: 60, userActive: active, startupExpired: true),
                           active ? .externalIntervention : .ended)
        }
    }
}
