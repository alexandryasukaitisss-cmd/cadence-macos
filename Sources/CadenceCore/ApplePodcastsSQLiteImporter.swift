import Foundation
import SQLite3

/// An optional snapshot of the user's Podcasts database. No migrations, attach,
/// temporary tables or updates; schema variations in optional columns yield NULL.
public struct ApplePodcastsSQLiteImporter: Sendable {
    public enum ImportError: Error, Equatable {
        case missingFile
        case database(String)
        case unsupportedSchema(String)
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Documents/MTLibrary.sqlite")
    }
    private let databaseURL: URL
    public init(databaseURL: URL = Self.defaultURL) { self.databaseURL = databaseURL }

    public func load() throws -> PodcastLibrarySnapshot {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { throw ImportError.missingFile }
        var database: OpaquePointer?
        let status = sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(database) }
        guard status == SQLITE_OK, let database else { throw ImportError.database(String(cString: sqlite3_errmsg(database))) }
        // Keep both queries on the same read snapshot even if Podcasts changes its library.
        guard sqlite3_exec(database, "BEGIN", nil, nil, nil) == SQLITE_OK else {
            throw ImportError.database(String(cString: sqlite3_errmsg(database)))
        }
        let podcasts = try Table(database, "ZMTPODCAST", required: ["Z_PK", "ZTITLE"])
        let episodes = try Table(database, "ZMTEPISODE", required: ["ZPODCAST", "ZTITLE", "ZCURRENTMEDIAENCLOSURE"])
        let media = try Table(database, "ZMTMEDIAENCLOSURE", required: ["Z_PK"])
        var snapshot = PodcastLibrarySnapshot()
        var shows: [Int64: PodcastShow] = [:]
        var showIDs = Set<String>(), episodeIDs = Set<String>()
        let showColumns = podcasts.select(["Z_PK", "ZTITLE", "ZAUTHOR", "ZFEEDURL", "ZSTORECOLLECTIONID",
                                          "ZSUBSCRIBED", "ZARTWORKTEMPLATEURL", "ZIMAGEURL",
                                          "ZLASTDATEPLAYED", "ZUPDATEDDATE"], alias: "p")
        try rows(database, "SELECT \(showColumns) FROM ZMTPODCAST p ORDER BY p.Z_PK") { row in
            guard let title = row.text(1) else { return }
            let pk = sqlite3_column_int64(row, 0), feedURL = podcastWebURL(row.text(3))
            let collection = row.text(4).flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            let id = feedURL?.absoluteString ?? collection.map { "apple:\($0)" } ?? "sqlite:\(pk)"
            let artwork = row.text(6)?.replacingOccurrences(of: "{w}", with: "600")
                .replacingOccurrences(of: "{h}", with: "600").replacingOccurrences(of: "{f}", with: "jpg")
            let show = PodcastShow(id: id, title: title, author: row.text(2) ?? "", feedURL: feedURL,
                                   artworkURL: podcastWebURL(artwork) ?? podcastWebURL(row.text(7)),
                                   storeCollectionID: collection, isSubscribed: sqlite3_column_int(row, 5) != 0,
                                   lastUpdated: [row.date(8), row.date(9)].compactMap { $0 }.max())
            shows[pk] = show
            if showIDs.insert(id).inserted { snapshot.shows.append(show) }
        }

        let epColumns = episodes.select(["ZPODCAST", "ZGUID", "ZUUID", "ZTITLE", "ZPUBDATE", "ZPLAYHEAD",
                                         "ZHASBEENPLAYED", "ZWEBPAGEURL", "ZSTORETRACKID"], alias: "e")
        let mediaColumns = media.select(["ZDURATION", "ZREMOTEURL", "ZLOCALURL", "ZPRICETYPE"], alias: "m")
        let historyColumns = episodes.select(["ZPLAYSTATE", "ZLASTDATEPLAYED", "ZSAVED"], alias: "e")
        var latest: [String: Date] = [:]
        try rows(database, """
            SELECT \(epColumns), \(mediaColumns), \(historyColumns) FROM ZMTEPISODE e
            LEFT JOIN ZMTMEDIAENCLOSURE m ON e.ZCURRENTMEDIAENCLOSURE = m.Z_PK ORDER BY e.rowid
            """) { row in
            guard let show = shows[sqlite3_column_int64(row, 0)], let title = row.text(3) else { return }
            let remote = podcastWebURL(row.text(10)), storeID = row.text(8).flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            guard let key = row.text(1) ?? remote?.absoluteString ?? row.text(2) ?? storeID.map(String.init) else { return }
            let id = podcastEpisodeID(showID: show.id, key: key)
            guard episodeIDs.insert(id).inserted else { return }
            let paid = ["PSUB", "PLUS"].contains(row.text(12)?.uppercased()) || remote?.host?.lowercased() == "play.itunes.apple.com"
            let webpage = podcastWebURL(row.text(7))
            let appleURL = Self.appleLink(webpage: webpage, collectionID: show.storeCollectionID, trackID: storeID,
                                          title: title, paid: paid)
            let publishedAt = row.date(4), lastPlayedAt = row.date(14)
            if let date = [publishedAt, lastPlayedAt].compactMap({ $0 }).max(),
               date > latest[show.id, default: .distantPast] { latest[show.id] = date }
            snapshot.episodes.append(PodcastEpisode(
                id: id, showID: show.id, showTitle: show.title, title: title, audioURL: paid ? nil : remote,
                localFileURL: paid ? nil : Self.localFile(row.text(11)), artworkURL: show.artworkURL,
                publishedAt: publishedAt,
                duration: max(0, row.number(9) ?? 0), playhead: max(0, row.number(5) ?? 0),
                isPlayed: row.number(13).map { $0 == 0 } ?? (sqlite3_column_int(row, 6) != 0),
                isSubscriberOnly: paid, applePodcastsURL: appleURL,
                lastPlayedAt: lastPlayedAt, isSaved: sqlite3_column_int(row, 15) != 0))
        }
        for i in snapshot.shows.indices {
            let show = snapshot.shows[i]
            snapshot.shows[i].lastUpdated = [show.lastUpdated, latest[show.id]].compactMap { $0 }.max()
        }
        return snapshot
    }

    private static func localFile(_ path: String?) -> URL? {
        guard let path else { return nil }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
        guard let url, url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    private static func appleLink(webpage: URL?, collectionID: Int?, trackID: Int?, title: String, paid: Bool) -> URL? {
        if webpage?.host?.lowercased() == "podcasts.apple.com" { return webpage }
        if let collectionID {
            var url = URLComponents(string: "https://podcasts.apple.com/podcast/id\(collectionID)")
            if let trackID { url?.queryItems = [URLQueryItem(name: "i", value: String(trackID))] }
            return url?.url
        }
        guard paid else { return webpage }
        var search = URLComponents(string: "https://podcasts.apple.com/search")
        search?.queryItems = [URLQueryItem(name: "term", value: title)]
        return search?.url
    }
}

// Column identifiers come exclusively from hard-coded projections, never the database.
private struct Table {
    private var columns = Set<String>()
    init(_ db: OpaquePointer, _ name: String, required: Set<String>) throws {
        try rows(db, "PRAGMA table_info(\(name))") { row in
            if let column = row.text(1) { columns.insert(column.uppercased()) }
        }
        guard required.isSubset(of: columns) else {
            throw ApplePodcastsSQLiteImporter.ImportError.unsupportedSchema(name)
        }
    }

    func select(_ names: [String], alias: String) -> String {
        names.map { columns.contains($0) ? "\(alias).\($0)" : "NULL" }.joined(separator: ", ")
    }
}

private func rows(_ db: OpaquePointer, _ sql: String, _ body: (OpaquePointer) -> Void) throws {
    var statement: OpaquePointer?
    defer { sqlite3_finalize(statement) }
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
        throw ApplePodcastsSQLiteImporter.ImportError.database(String(cString: sqlite3_errmsg(db)))
    }
    while true {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: body(statement)
        case SQLITE_DONE: return
        default: throw ApplePodcastsSQLiteImporter.ImportError.database(String(cString: sqlite3_errmsg(db)))
        }
    }
}

private extension OpaquePointer {
    func text(_ column: Int32) -> String? {
        guard let value = sqlite3_column_text(self, column) else { return nil }
        let string = String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
        return string.isEmpty ? nil : string
    }
    func date(_ column: Int32) -> Date? { number(column).map(Date.init(timeIntervalSinceReferenceDate:)) }
    func number(_ column: Int32) -> Double? {
        guard sqlite3_column_type(self, column) != SQLITE_NULL else { return nil }
        let value = sqlite3_column_double(self, column)
        return value.isFinite ? value : nil
    }
}
