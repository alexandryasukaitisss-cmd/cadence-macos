import Foundation

public enum CadenceIncomingLink: Equatable, Sendable {
    case musicSong(songID: String, albumID: String?, storefront: String?, originalURL: URL)
    case musicAlbum(albumID: String, storefront: String?, originalURL: URL)
    case musicArtist(artistID: String, storefront: String?, originalURL: URL)
    case musicPlaylist(playlistID: String, slug: String?, storefront: String?, originalURL: URL)
    case podcastShow(collectionID: String, episodeID: String?, storefront: String?, originalURL: URL)
    case podcastFeed(feedURL: URL)
    case unsupported(URL)
}

/// A short-lived delivery receipt shared by both macOS open-URL entry points.
public struct CadenceLinkReceipts {
    private var received: [URL: ContinuousClock.Instant] = [:]
    public init() {}

    public mutating func accept(_ url: URL, at now: ContinuousClock.Instant = .now) -> Bool {
        received = received.filter { $0.value.duration(to: now) < .milliseconds(800) }
        guard received[url] == nil else { return false }
        received[url] = now
        return true
    }
}

public enum CadenceLinkRouter {
    private static let musicHosts: Set<String> = ["music.apple.com", "geo.music.apple.com", "itunes.apple.com"]
    private static let podcastHost = "podcasts.apple.com"
    private static let musicSchemes: Set<String> = ["music", "musics", "itms", "itmss"]
    private static let podcastSchemes: Set<String> = ["podcast", "podcasts"]

    /// Browser and system events carry URLs, not permission to probe arbitrary web pages for RSS.
    public static func parse(_ url: URL) -> CadenceIncomingLink {
        route(url, pasted: false)
    }

    /// The paste sheet can explicitly subscribe to HTTPS feeds whose paths have no file extension.
    public static func parsePasted(_ url: URL) -> CadenceIncomingLink {
        route(url, pasted: true)
    }

    private static func route(_ original: URL, pasted: Bool) -> CadenceIncomingLink {
        let rejected = CadenceIncomingLink.unsupported(original)
        var url = original
        var depth = 0
        while let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(),
              !host.isEmpty, host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              host.rangeOfCharacter(from: .controlCharacters) == nil, parts.user == nil, parts.password == nil {
            if scheme == "cadence" {
                guard depth < 2, host == "open", parts.port == nil,
                      parts.path.isEmpty || parts.path == "/", parts.fragment == nil,
                      let items = parts.queryItems, items.count == 1, items[0].name == "url",
                      let value = items[0].value,
                      let inner = URL(string: value, encodingInvalidCharacters: false) else { return rejected }
                depth += 1
                url = inner
                continue
            }
            let web = scheme == "https" || scheme == "http"
            let apple = musicHosts.contains(host) || host == podcastHost
            if !apple {
                if scheme == "feed" || scheme == "podcast" {
                    var feed = parts
                    feed.scheme = "https"
                    guard let feedURL = feed.url else { return rejected }
                    return .podcastFeed(feedURL: feedURL)
                }
                // Opaque feed URLs are allowed only as direct, deliberate input to the paste sheet.
                guard web, (pasted && depth == 0) || ["rss", "xml", "atom"].contains(url.pathExtension.lowercased()) else { return rejected }
                return .podcastFeed(feedURL: url)
            }

            guard parts.port == nil || (web && parts.port == (scheme == "https" ? 443 : 80)) else { return rejected }
            let segments = parts.percentEncodedPath.split(separator: "/")
            var path = segments.compactMap { $0.removingPercentEncoding }
            guard path.count == segments.count else { return rejected }
            var storefront: String?
            if let first = path.first, first.utf8.count == 2, first.utf8.allSatisfy(isASCIILetter) {
                storefront = first.lowercased()
                path.removeFirst()
            }
            guard (2...3).contains(path.count), let resource = path.first, let last = path.last else { return rejected }
            let itemQueries = (parts.queryItems ?? []).filter { $0.name == "i" }
            let itemID = itemQueries.first?.value
            guard itemQueries.isEmpty || (itemQueries.count == 1 && itemID.flatMap(decimalID) != nil) else { return rejected }

            if resource == "podcast" {
                guard host == podcastHost || host == "itunes.apple.com",
                      web || podcastSchemes.contains(scheme) || (host == "itunes.apple.com" && musicSchemes.contains(scheme)),
                      let id = catalogID(last) else { return rejected }
                return .podcastShow(collectionID: id, episodeID: itemID, storefront: storefront, originalURL: url)
            }
            guard musicHosts.contains(host), web || musicSchemes.contains(scheme) else { return rejected }
            if resource == "playlist" {
                guard last.hasPrefix("pl."), last.utf8.count > 3, last.utf8.count <= 256,
                      last.utf8.dropFirst(3).allSatisfy({ isASCIILetter($0) || (48...57).contains($0) || [45, 46, 95].contains($0) })
                else { return rejected }
                return .musicPlaylist(playlistID: last, slug: path.count == 3 ? path[1] : nil,
                                      storefront: storefront, originalURL: url)
            }
            guard let id = catalogID(last) else { return rejected }
            switch resource {
            case "album":
                if let itemID { return .musicSong(songID: itemID, albumID: id, storefront: storefront, originalURL: url) }
                return .musicAlbum(albumID: id, storefront: storefront, originalURL: url)
            case "song":
                return .musicSong(songID: id, albumID: nil, storefront: storefront, originalURL: url)
            case "artist":
                return .musicArtist(artistID: id, storefront: storefront, originalURL: url)
            default: return rejected
            }
        }
        return rejected
    }

    private static func isASCIILetter(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func catalogID(_ text: String) -> String? {
        decimalID(text.hasPrefix("id") ? String(text.dropFirst(2)) : text)
    }

    private static func decimalID(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let id = Int(text), id > 0 else { return nil }
        return text
    }
}
