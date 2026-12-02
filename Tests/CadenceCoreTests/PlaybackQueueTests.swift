import XCTest
@testable import CadenceCore

final class PlaybackQueueTests: XCTestCase {
    private func song(_ id: Int) -> CadenceQueueItem.Payload {
        .music(.init(id: id, persistentID: String(format: "%016llX", id),
                     title: "Song \(id)", artist: "", album: "", albumArtist: "", duration: 60))
    }

    private func podcast(_ id: String) -> CadenceQueueItem.Payload {
        .podcast(.init(id: id, showID: "show", showTitle: "Show", title: id, playhead: 23.75))
    }

    func testInterruptAndReturnRetainsQueueIdentityButInvalidatesOldCompletions() throws {
        var queue = PlaybackQueue()
        queue.playNow(podcast("ep"), context: "Mixed")
        let episode = try XCTUnwrap(queue.current)
        let oldRequest = try XCTUnwrap(queue.activeRequestID)
        queue.enqueue(song(2))
        queue.playInterruptingAndReturn(song(1))
        let songRequest = try XCTUnwrap(queue.activeRequestID)
        XCTAssertNotEqual(songRequest, oldRequest)
        XCTAssertEqual(queue.upNext.map(\.payload), [episode.payload, song(2)])
        XCTAssertNil(queue.advance(completing: oldRequest))
        XCTAssertEqual(queue.current?.payload, song(1))
        XCTAssertEqual(queue.advance(completing: songRequest), episode)
        let resumedRequest = try XCTUnwrap(queue.activeRequestID)
        XCTAssertNotEqual(resumedRequest, oldRequest)
        XCTAssertNil(queue.advance(completing: songRequest))
        XCTAssertNil(queue.advance(completing: oldRequest))
        XCTAssertEqual(queue.current, episode)
        XCTAssertEqual(queue.advance(completing: resumedRequest)?.payload, song(2))
        XCTAssertNil(queue.advance())
        XCTAssertNil(queue.activeRequestID)
    }

    func testPlayNextDoesNotInterruptAndPreviousReturnsToPodcast() throws {
        var queue = PlaybackQueue()
        queue.playNow(podcast("ep"), context: "Show")
        let episode = try XCTUnwrap(queue.current)
        let original = queue.activeRequestID
        queue.enqueue(podcast("second"))
        queue.playNext(song(1))
        XCTAssertEqual(queue.activeRequestID, original)
        XCTAssertEqual(queue.current, episode)
        XCTAssertEqual(queue.advance()?.payload, song(1))
        XCTAssertEqual(queue.previous(), episode)
        XCTAssertNotEqual(queue.activeRequestID, original)
        XCTAssertEqual(queue.upNext.map(\.payload), [song(1), podcast("second")])
        XCTAssertEqual(queue.playingFrom, "Show")
    }

    func testMoveJumpRemoveAndClearOperateOnEntryIDsNotDuplicatePayloads() throws {
        var queue = PlaybackQueue()
        queue.playSequence([song(0), song(1), song(2), song(1), song(3)], context: "Album")
        let entries = queue.upNext
        XCTAssertNotEqual(entries[0].id, entries[2].id)
        queue.moveUpNext(fromOffsets: IndexSet([0,2]), toOffset: 4)
        XCTAssertEqual(queue.upNext, [entries[1], entries[3], entries[0], entries[2]])
        queue.removeFromUpNext(queueID: entries[0].id)
        XCTAssertEqual(queue.upNext, [entries[1], entries[3], entries[2]])
        let request = queue.activeRequestID
        XCTAssertNil(queue.jumpToUpNext(queueID: entries[0].id))
        XCTAssertEqual(request, queue.activeRequestID)
        XCTAssertEqual(queue.jumpToUpNext(queueID: entries[3].id), entries[3])
        XCTAssertEqual(queue.history.last, entries[1])
        queue.clearUpNext()
        XCTAssertTrue(queue.upNext.isEmpty)
        XCTAssertEqual(queue.current, entries[3])
    }

    func testShuffleRestorationOnlyAcceptsExactEntryPermutation() {
        var queue = PlaybackQueue()
        queue.playSequence([song(0), song(1), song(1), song(2)], context: "Album")
        let entries = queue.upNext
        let request = queue.activeRequestID
        queue.reorderUpNext(queueIDs: entries.reversed().map(\.id))
        XCTAssertEqual(queue.upNext, entries.reversed())
        queue.reorderUpNext(queueIDs: [entries[0].id, entries[0].id, UUID()])
        XCTAssertEqual(queue.upNext, entries.reversed())
        queue.reorderUpNext(queueIDs: entries.map(\.id))
        XCTAssertEqual(queue.upNext, entries)
        XCTAssertEqual(queue.activeRequestID, request)
    }

    func testShuffleWithSelectedStartDoesNotLoseOrDuplicateEntries() {
        var queue = PlaybackQueue()
        queue.playSequence((0..<9).map(song), startIndex: 2, shuffle: true, context: "Playlist")
        XCTAssertEqual(queue.history.map(\.payload), [song(0), song(1)])
        XCTAssertEqual(queue.current?.payload, song(2))
        let remainingIDs = queue.upNext.compactMap { item -> Int? in
            if case let .music(track) = item.payload { return track.id }
            return nil
        }
        XCTAssertEqual(remainingIDs.sorted(), Array(3..<9))
        let active = queue.activeRequestID
        queue.playSequence([], context: "Empty")
        XCTAssertEqual(queue.activeRequestID, active)
        XCTAssertEqual(queue.playingFrom, "Playlist")
    }
}
