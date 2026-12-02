import Foundation
import SQLite3
import XCTest
@testable import CadenceCore

final class NativePodcastStoreTests: XCTestCase {
    private let feed = URL(string: "https://example.test/a.xml")!
    private let xml = Data("""
        <rss version="2.0"><channel><title>Channel</title><item><guid>ep</guid><title>First</title>
        <enclosure url="https://example.test/episode.mp3" type="audio/mpeg"/></item></channel></rss>
        """.utf8)

    private actor Loader: CatalogDataLoading {
        let data: Data
        private var blocked = false
        private var waiting: CheckedContinuation<Void, Never>?
        private var suspended: CheckedContinuation<Void, Never>?
        init(_ data: Data) { self.data = data }

        func blockNextRequest() { blocked = true }
        func waitUntilBlocked() async {
            if suspended == nil { await withCheckedContinuation { waiting = $0 } }
        }
        func resume() {
            suspended?.resume()
            suspended = nil
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            if blocked {
                blocked = false
                await withCheckedContinuation {
                    suspended = $0
                    waiting?.resume()
                    waiting = nil
                }
            }
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func temporaryFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("podcasts.json")
    }

    func testProgressAndPinSurviveFeedRefreshAndRelaunch() async throws {
        let file = try temporaryFile()
        let store = NativePodcastStore(fileURL: file, loader: Loader(xml))
        let item = CatalogItem(id: "42", kind: .podcast, title: "Channel", artist: "", feedURL: feed)
        try await store.subscribe(item)
        let initial = try await store.snapshot()
        let ep = try XCTUnwrap(initial.episodes.first)
        try await store.setPinned(true, showID: ep.showID)
        try await store.updateProgress(episodeID: ep.id, position: 15.75, duration: 62, isPlayed: false)
        let failures = try await store.refresh()
        XCTAssertTrue(failures.isEmpty)
        let relaunched = try await NativePodcastStore(fileURL: file).snapshot()
        XCTAssertEqual(relaunched.episodes.count, 1)
        XCTAssertEqual(relaunched.episodes.first?.playhead, 15.75)
        XCTAssertEqual(relaunched.episodes.first?.duration, 62)
        XCTAssertEqual(relaunched.shows.first?.storeCollectionID, 42)
        XCTAssertEqual(relaunched.shows.first?.isPinned, true)
    }

    func testUnsubscribeDuringRefreshDoesNotResubscribe() async throws {
        let loader = Loader(xml)
        let store = NativePodcastStore(fileURL: try temporaryFile(), loader: loader)
        try await store.subscribe(feedURL: feed)
        let library = try await store.snapshot()
        let show = try XCTUnwrap(library.shows.first)
        await loader.blockNextRequest()
        let refresh = Task { try await store.refresh() }
        await loader.waitUntilBlocked()
        try await store.unsubscribe(showID: show.id)
        await loader.resume()
        _ = try await refresh.value
        let result = try await store.snapshot()
        XCTAssertEqual(result.shows.first?.isSubscribed, false)
        XCTAssertEqual(result.episodes.count, 1)
    }

    func testCorruptLibraryIsNotOverwritten() async throws {
        let file = try temporaryFile()
        let invalid = Data("invalid".utf8)
        try invalid.write(to: file)
        let store = NativePodcastStore(fileURL: file, loader: Loader(xml))
        do { try await store.subscribe(feedURL: feed); XCTFail("Expected corrupt library error") }
        catch is DecodingError {}
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testManualImportPreservesExplicitRestartAndRestrictedEnclosureAcrossRefresh() async throws {
        let file = try temporaryFile()
        let database = file.deletingLastPathComponent().appendingPathComponent("MTLibrary.sqlite")
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &handle), SQLITE_OK)
        let sql = """
            CREATE TABLE ZMTPODCAST (Z_PK, ZTITLE, ZFEEDURL, ZSUBSCRIBED);
            CREATE TABLE ZMTEPISODE (ZPODCAST, ZTITLE, ZGUID, ZCURRENTMEDIAENCLOSURE, ZPLAYHEAD);
            CREATE TABLE ZMTMEDIAENCLOSURE (Z_PK, ZREMOTEURL, ZPRICETYPE);
            INSERT INTO ZMTPODCAST VALUES (1, 'Channel', 'https://example.test/a.xml', 1);
            INSERT INTO ZMTEPISODE VALUES (1, 'First', 'ep', 1, 25);
            INSERT INTO ZMTMEDIAENCLOSURE VALUES (1, 'https://example.test/paid', 'PSUB');
            """
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        sqlite3_close(handle)
        XCTAssertEqual(status, SQLITE_OK)
        let store = NativePodcastStore(fileURL: file, loader: Loader(xml))
        try await store.subscribe(feedURL: feed)
        let initial = try await store.snapshot()
        let ep = try XCTUnwrap(initial.episodes.first)
        try await store.updateProgress(episodeID: ep.id, position: 0, duration: 60, isPlayed: false)
        try await store.importApplePodcasts(.init(databaseURL: database))
        _ = try await store.refresh()
        let result = try await store.episode(id: ep.id)
        XCTAssertEqual(result?.playhead, 0)
        XCTAssertEqual(result?.isSubscriberOnly, true)
        XCTAssertNil(result?.audioURL)
        // The persisted marker prevents even opening a different, missing database.
        try await NativePodcastStore(fileURL: file).importApplePodcastsIfEmpty(from: .init(databaseURL: database.appendingPathExtension("missing")))
    }

    private func execute(_ sql: String, at url: URL) throws {
        var handle: OpaquePointer?
        let status = sqlite3_open(url.path, &handle)
        defer { sqlite3_close(handle) }
        guard status == SQLITE_OK, sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "test.sqlite", code: Int(sqlite3_errcode(handle)))
        }
    }

    private func modernDB(nextTo file: URL) throws -> URL {
        let db = file.deletingLastPathComponent().appendingPathComponent("MTLibrary.sqlite")
        try execute("""
            CREATE TABLE ZMTPODCAST (Z_PK, ZTITLE, ZFEEDURL, ZSUBSCRIBED);
            CREATE TABLE ZMTEPISODE (ZPODCAST, ZTITLE, ZGUID, ZCURRENTMEDIAENCLOSURE,
                ZPLAYHEAD, ZHASBEENPLAYED, ZPLAYSTATE, ZLASTDATEPLAYED, ZSAVED);
            CREATE TABLE ZMTMEDIAENCLOSURE (Z_PK, ZREMOTEURL);
            INSERT INTO ZMTPODCAST VALUES (1, 'Channel', 'https://example.test/a.xml', 1);
            INSERT INTO ZMTEPISODE VALUES (1, 'First', 'ep', 1, 25, NULL, 1, 1000, 1);
            INSERT INTO ZMTMEDIAENCLOSURE VALUES (1, 'https://example.test/episode.mp3');
            """, at: db)
        return db
    }

    func testAutomaticImportOnlyForEmptyUnimportedLibrary() async throws {
        let file = try temporaryFile()
        let store = NativePodcastStore(fileURL: file)
        let missing = file.deletingLastPathComponent().appendingPathComponent("missing")
        try await store.importApplePodcastsIfEmpty(from: .init(databaseURL: missing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let db = try modernDB(nextTo: file)
        let importer = ApplePodcastsSQLiteImporter(databaseURL: db)
        try await store.importApplePodcastsIfEmpty(from: importer)
        var snapshot = try await store.snapshot()
        XCTAssertEqual(snapshot.episodes.first?.playhead, 25)
        try execute("UPDATE ZMTEPISODE SET ZPLAYHEAD = 55", at: db)
        try await store.importApplePodcastsIfEmpty(from: importer)
        snapshot = try await store.snapshot()
        XCTAssertEqual(snapshot.episodes.first?.playhead, 25)

        let otherFile = try temporaryFile()
        let other = NativePodcastStore(fileURL: otherFile, loader: Loader(xml))
        try await other.subscribe(feedURL: feed)
        let before = try Data(contentsOf: otherFile)
        try await other.importApplePodcastsIfEmpty(from: importer)
        XCTAssertEqual(try Data(contentsOf: otherFile), before)

        let emptyFile = try temporaryFile()
        let marked = Data(#"{"shows":[],"episodes":[],"importedAppleLibrary":true}"#.utf8)
        try marked.write(to: emptyFile)
        try await NativePodcastStore(fileURL: emptyFile).importApplePodcastsIfEmpty(from: importer)
        XCTAssertEqual(try Data(contentsOf: emptyFile), marked)
    }

    func testManualSyncRepairsLegacyStateAndPreservesLocalEditsAcrossRefreshAndRelaunch() async throws {
        let file = try temporaryFile()
        let db = try modernDB(nextTo: file)
        let importer = ApplePodcastsSQLiteImporter(databaseURL: db)
        let feedSnapshot = try PodcastRSSParser.parse(xml, feedURL: feed)
        let id = try XCTUnwrap(feedSnapshot.episodes.first?.id)
        // v0.4.1 JSON: import marker set; no saved flag or listening date.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(feedSnapshot)) as? [String: Any])
        legacy["importedAppleLibrary"] = true
        var rows = try XCTUnwrap(legacy["episodes"] as? [[String: Any]])
        rows[0]["lastPlayedAt"] = nil
        rows[0]["isSaved"] = nil
        legacy["episodes"] = rows
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
        var store = NativePodcastStore(fileURL: file, loader: Loader(xml))
        try execute("UPDATE ZMTEPISODE SET ZPLAYSTATE=0", at: db)
        try await store.importApplePodcasts(importer)
        _ = try await store.refresh()
        var ep = try await store.episode(id: id)
        XCTAssertEqual(ep?.isPlayed, true)
        XCTAssertEqual(ep?.lastPlayedAt, Date(timeIntervalSinceReferenceDate: 1000))
        XCTAssertEqual(ep?.isSaved, true)
        XCTAssertEqual(ep?.playhead, 25)

        try await store.updateProgress(episodeID: id, position: 14, duration: 60, isPlayed: false)
        ep = try await store.episode(id: id)
        let listened = try XCTUnwrap(ep?.lastPlayedAt)
        XCTAssertGreaterThan(listened, Date(timeIntervalSinceReferenceDate: 1000))
        try await store.importApplePodcasts(importer)
        store = NativePodcastStore(fileURL: file, loader: Loader(xml))
        try await store.importApplePodcasts(importer)
        ep = try await store.episode(id: id)
        XCTAssertEqual(ep?.isPlayed, false)
        XCTAssertEqual(ep?.playhead, 14)
        XCTAssertEqual(ep?.lastPlayedAt, listened)
        XCTAssertEqual(ep?.isSaved, true)

        // A subsequent change on Apple's side applies in the absence of a local edit.
        try execute("UPDATE ZMTEPISODE SET ZPLAYSTATE=2, ZPLAYHEAD=0, ZSAVED=0, ZLASTDATEPLAYED=NULL", at: db)
        try await store.importApplePodcasts(importer)
        ep = try await store.episode(id: id)
        XCTAssertEqual(ep?.playhead, 0)
        XCTAssertNil(ep?.lastPlayedAt)
        XCTAssertEqual(ep?.isSaved, false)
    }

    func testNonHTTPFeedRejectedBeforeLoading() async throws {
        let store = NativePodcastStore(fileURL: try temporaryFile(), loader: Loader(xml))
        do { try await store.subscribe(feedURL: URL(fileURLWithPath: "/feed.xml")); XCTFail("Expected invalid feed") }
        catch NativePodcastStore.StoreError.invalidFeedURL {}
        let library = try await store.snapshot()
        XCTAssertTrue(library.shows.isEmpty)
    }
}
