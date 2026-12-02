import Foundation

public enum PodcastRSSParser {
    public enum ParseError: Error { case malformedXML, missingChannelTitle }

    public static func parse(_ data: Data, feedURL: URL) throws -> PodcastLibrarySnapshot {
        let delegate = RSSDelegate(feedURL: feedURL)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil else { throw parser.parserError ?? ParseError.malformedXML }
        return try delegate.snapshot()
    }
}

private final class RSSDelegate: NSObject, XMLParserDelegate {
    private struct Fields {
        var text: [String: String] = [:]
        var artwork: URL?
        var enclosure: URL?
        var summary: String {
            let raw = text["itunes:summary"] ?? text["description"] ?? ""
            return raw.replacingOccurrences(of: #"(?i)<(?:br\s*/?|/p|/div|/li)>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"<[a-zA-Z/!][^>]*>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    private let feedURL: URL
    private var path: [String] = []
    private var value = ""
    private var channel = Fields()
    private var item = Fields()
    private var items: [Fields] = []

    init(feedURL: URL) { self.feedURL = feedURL }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        path.append(name.lowercased())
        guard path.starts(with: ["rss", "channel"]) else { return }
        let inItem = path.dropFirst(2).first == "item"
        if path.count == 3 && inItem { item = Fields() }
        guard path.count == (inItem ? 4 : 3) else {
            if path.count > (inItem ? 4 : 3) { value += " " }
            return
        }
        value = ""
        if name == "itunes:image", let image = podcastWebURL(attributes["href"], relativeTo: feedURL) {
            if inItem { item.artwork = image } else { channel.artwork = image }
        }
        if inItem, name == "enclosure", item.enclosure == nil,
           attributes["type"]?.lowercased().hasPrefix("image/") != true {
            item.enclosure = podcastWebURL(attributes["url"], relativeTo: feedURL)
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { value += String(decoding: data, as: UTF8.self) }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { path.removeLast() }
        guard path.starts(with: ["rss", "channel"]) else { return }
        if path == ["rss", "channel", "item"] { items.append(item); return }
        let inItem = path.dropFirst(2).first == "item"
        guard path.count == (inItem ? 4 : 3) else { return }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if inItem { item.text[name.lowercased()] = trimmed } else { channel.text[name.lowercased()] = trimmed }
        }
    }

    func snapshot() throws -> PodcastLibrarySnapshot {
        guard let title = channel.text["title"] else { throw PodcastRSSParser.ParseError.missingChannelTitle }
        let show = PodcastShow(id: feedURL.absoluteString, title: title, author: channel.text["itunes:author"] ?? "",
                               feedURL: feedURL, artworkURL: channel.artwork, summary: channel.summary, lastUpdated: Date())
        var seen = Set<String>()
        let episodes = items.compactMap { item -> PodcastEpisode? in
            let link = podcastWebURL(item.text["link"], relativeTo: feedURL)
            guard let title = item.text["title"],
                  let key = item.text["guid"] ?? item.enclosure?.absoluteString ?? link?.absoluteString,
                  seen.insert(key).inserted else { return nil }
            let subscriber = item.enclosure?.host?.lowercased() == "play.itunes.apple.com"
            return PodcastEpisode(id: podcastEpisodeID(showID: show.id, key: key), showID: show.id, showTitle: show.title,
                                  title: title, summary: item.summary, audioURL: subscriber ? nil : item.enclosure,
                                  artworkURL: item.artwork ?? show.artworkURL,
                                  publishedAt: item.text["pubdate"].flatMap(parseDate),
                                  duration: Self.duration(item.text["itunes:duration"]), isSubscriberOnly: subscriber,
                                  applePodcastsURL: link)
        }
        return .init(shows: [show], episodes: episodes)
    }

    private let iso = ISO8601DateFormatter()
    private let dateFormatter: DateFormatter = {
        let result = DateFormatter()
        result.locale = Locale(identifier: "en_US_POSIX")
        return result
    }()

    private func parseDate(_ value: String) -> Date? {
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        if let date = iso.date(from: value) { return date }
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z"] {
            dateFormatter.dateFormat = format
            if let date = dateFormatter.date(from: value) { return date }
        }
        return nil
    }

    private static func duration(_ value: String?) -> Double {
        guard let value else { return 0 }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return 0 }
        var result: Double = 0
        for (index, part) in parts.enumerated() {
            guard let n = Double(part), n.isFinite, n >= 0, index == 0 || n < 60 else { return 0 }
            result = result * 60 + n
        }
        return result.isFinite ? result : 0
    }
}
