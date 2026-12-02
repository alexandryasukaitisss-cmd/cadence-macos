import Foundation
import SQLite3
import XCTest
@testable import CadenceCore

final class ApplePodcastsSQLiteImporterTests: XCTestCase {
    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    func testMissingDatabaseIsNotCreated() throws {
        try withDirectory { directory in
            let url = directory.appendingPathComponent("missing.sqlite")
            XCTAssertThrowsError(try ApplePodcastsSQLiteImporter(databaseURL: url).load()) { error in
                XCTAssertEqual(error as? ApplePodcastsSQLiteImporter.ImportError, .missingFile)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testModernHistoryAndVisibility() throws {
        try withDirectory { directory in
            let url = directory.appendingPathComponent("modern.sqlite")
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
            defer { sqlite3_close(db) }
            let sql = """
            CREATE TABLE ZMTPODCAST (Z_PK INTEGER PRIMARY KEY, ZTITLE, ZSUBSCRIBED, ZLASTDATEPLAYED, ZUPDATEDDATE);
            CREATE TABLE ZMTEPISODE (ZPODCAST, ZUUID, ZTITLE, ZCURRENTMEDIAENCLOSURE, ZPLAYHEAD, ZHASBEENPLAYED, ZPLAYSTATE, ZLASTDATEPLAYED, ZSAVED, ZPUBDATE);
            CREATE TABLE ZMTMEDIAENCLOSURE (Z_PK INTEGER PRIMARY KEY);
            INSERT INTO ZMTPODCAST VALUES (1,'History',0,80,40),(2,'Legacy history',0,NULL,NULL),(3,'Empty',0,NULL,NULL),(4,'Following',1,NULL,120);
            INSERT INTO ZMTEPISODE VALUES
              (1,'a','Played',NULL,0,NULL,0,60,1,16),
              (1,'b','Resume',NULL,1373.5,NULL,1,90,0,24),
              (1,'c','New',NULL,0,NULL,2,NULL,NULL,32),
              (2,'d','Legacy',NULL,0,1,NULL,NULL,NULL,48);
            """
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            let snapshot = try ApplePodcastsSQLiteImporter(databaseURL: url).load()
            XCTAssertEqual(snapshot.episodes.map(\.isPlayed), [true, false, false, true])
            XCTAssertEqual(snapshot.episodes.map(\.isSaved), [true, false, false, false])
            XCTAssertEqual(snapshot.episodes[1].playhead, 1373.5)
            XCTAssertEqual(snapshot.episodes[0].lastPlayedAt, Date(timeIntervalSinceReferenceDate: 60))
            XCTAssertNil(snapshot.episodes[2].lastPlayedAt)
            XCTAssertEqual(snapshot.visibleShows.map(\.title), ["Following", "History", "Legacy history"])
            XCTAssertEqual(snapshot.visibleShows.map(\.lastUpdated), [120, 90, 48].map { Date(timeIntervalSinceReferenceDate: $0) })
            var pinned = snapshot
            pinned.shows[1].isPinned = true
            XCTAssertEqual(pinned.visibleShows.first?.title, "Legacy history")
        }
    }

    func testEpisodeCacheWithoutListeningMetadataStillDecodes() throws {
        let episode = PodcastEpisode(id: "e", showID: "s", showTitle: "Show", title: "Test")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(episode)) as? [String: Any])
        json.removeValue(forKey: "isSaved")
        json.removeValue(forKey: "lastPlayedAt")
        XCTAssertEqual(try JSONDecoder().decode(PodcastEpisode.self, from: JSONSerialization.data(withJSONObject: json)), episode)
    }

    func testReadOnlyJoinClassificationAndCoreDataEpoch() throws {
        try withDirectory { directory in
            let dbURL = directory.appendingPathComponent("MTLibrary.sqlite")
            let local = directory.appendingPathComponent("download.mp3")
            try Data([0]).write(to: local)
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
            let sql = """
            CREATE TABLE ZMTPODCAST (Z_PK INTEGER PRIMARY KEY, ZTITLE, ZAUTHOR, ZFEEDURL, ZSTORECOLLECTIONID, ZSUBSCRIBED, ZARTWORKTEMPLATEURL, ZIMAGEURL);
            CREATE TABLE ZMTEPISODE (ZPODCAST, ZUUID, ZGUID, ZTITLE, ZCURRENTMEDIAENCLOSURE, ZPUBDATE, ZPLAYHEAD, ZHASBEENPLAYED, ZSTORETRACKID, ZWEBPAGEURL);
            CREATE TABLE ZMTMEDIAENCLOSURE (Z_PK INTEGER PRIMARY KEY, ZDURATION, ZREMOTEURL, ZLOCALURL, ZPRICETYPE);
            INSERT INTO ZMTPODCAST VALUES (7, 'Show', 'Author', 'https://example.org/feed', 42, 1, NULL, 'https://example.org/show.png');
            INSERT INTO ZMTMEDIAENCLOSURE VALUES (1, 120.5, 'https://example.org/ep.mp3', '\(local.absoluteString)', 'STDQ'),
              (2, 200, 'https://example.org/restricted', NULL, 'PSUB'),
              (3, 300, 'https://example.org/paid', NULL, 'PLUS'),
              (4, 400, 'https://play.itunes.apple.com/asset', NULL, 'STDQ');
            INSERT INTO ZMTEPISODE VALUES (7,'uuid','guid','Public',1,0,15.25,1,1,NULL),
              (7,'uuid2',NULL,'Paid subscription',2,1,0,0,2,NULL),
              (7,'uuid3',NULL,'Premium',3,2,0,0,3,'https://podcasts.apple.com/episode/3'),
              (7,'uuid4',NULL,'Restricted URL',4,NULL,0,0,4,NULL);
            """
            let code = sqlite3_exec(db, sql, nil, nil, nil)
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            XCTAssertEqual(code, SQLITE_OK, message)
            let before = try Data(contentsOf: dbURL)
            let result = try ApplePodcastsSQLiteImporter(databaseURL: dbURL).load()
            XCTAssertEqual(before, try Data(contentsOf: dbURL))
            let show = try XCTUnwrap(result.shows.first)
            XCTAssertTrue(show.isSubscribed)
            XCTAssertEqual(show.storeCollectionID, 42)
            XCTAssertEqual(show.artworkURL?.lastPathComponent, "show.png")
            XCTAssertEqual(result.episodes.map(\.isSubscriberOnly), [false, true, true, true])
            let standard = result.episodes[0]
            XCTAssertEqual(standard.showID, show.id)
            XCTAssertEqual(standard.publishedAt, Date(timeIntervalSinceReferenceDate: 0))
            XCTAssertEqual(standard.playhead, 15.25)
            XCTAssertEqual(standard.duration, 120.5)
            XCTAssertTrue(standard.isPlayed)
            XCTAssertEqual(standard.audioURL?.lastPathComponent, "ep.mp3")
            XCTAssertEqual(standard.localFileURL?.standardizedFileURL, local.standardizedFileURL)
            for premium in result.episodes.dropFirst() {
                XCTAssertNil(premium.audioURL)
                XCTAssertEqual(premium.applePodcastsURL?.host, "podcasts.apple.com")
            }
            XCTAssertNil(result.episodes.last?.publishedAt)
            let rss = "<rss><channel><title>Show</title><item><title>Public</title><guid>guid</guid></item></channel></rss>"
            let parsed = try PodcastRSSParser.parse(Data(rss.utf8), feedURL: XCTUnwrap(show.feedURL))
            XCTAssertEqual(parsed.episodes.first?.id, standard.id)
        }
    }
}
