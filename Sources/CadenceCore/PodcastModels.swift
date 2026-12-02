import Foundation

public struct PodcastShow: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var author: String
    public var feedURL: URL?
    public var artworkURL: URL?
    public var summary: String
    public var storeCollectionID: Int?
    public var isSubscribed: Bool
    public var isPinned: Bool
    public var lastUpdated: Date?

    public init(
        id: String,
        title: String,
        author: String = "",
        feedURL: URL? = nil,
        artworkURL: URL? = nil,
        summary: String = "",
        storeCollectionID: Int? = nil,
        isSubscribed: Bool = true,
        isPinned: Bool = false,
        lastUpdated: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.feedURL = feedURL
        self.artworkURL = artworkURL
        self.summary = summary
        self.storeCollectionID = storeCollectionID
        self.isSubscribed = isSubscribed
        self.isPinned = isPinned
        self.lastUpdated = lastUpdated
    }
}

public struct PodcastEpisode: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var showID: String
    public var showTitle: String
    public var title: String
    public var summary: String
    public var audioURL: URL?
    public var localFileURL: URL?
    public var artworkURL: URL?
    public var publishedAt: Date?
    public var duration: Double
    public var playhead: Double
    public var isPlayed: Bool
    public var isSubscriberOnly: Bool
    public var lastPlayedAt: Date?
    public var isSaved: Bool
    public var applePodcastsURL: URL?

    public init(
        id: String,
        showID: String,
        showTitle: String,
        title: String,
        summary: String = "",
        audioURL: URL? = nil,
        localFileURL: URL? = nil,
        artworkURL: URL? = nil,
        publishedAt: Date? = nil,
        duration: Double = 0,
        playhead: Double = 0,
        isPlayed: Bool = false,
        isSubscriberOnly: Bool = false,
        applePodcastsURL: URL? = nil,
        lastPlayedAt: Date? = nil,
        isSaved: Bool = false
    ) {
        self.id = id
        self.showID = showID
        self.showTitle = showTitle
        self.title = title
        self.summary = summary
        self.audioURL = audioURL
        self.localFileURL = localFileURL
        self.artworkURL = artworkURL
        self.publishedAt = publishedAt
        self.duration = duration
        self.playhead = playhead
        self.isPlayed = isPlayed
        self.isSubscriberOnly = isSubscriberOnly
        self.lastPlayedAt = lastPlayedAt
        self.isSaved = isSaved
        self.applePodcastsURL = applePodcastsURL
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            showID: try values.decode(String.self, forKey: .showID),
            showTitle: try values.decode(String.self, forKey: .showTitle),
            title: try values.decode(String.self, forKey: .title),
            summary: try values.decode(String.self, forKey: .summary),
            audioURL: try values.decodeIfPresent(URL.self, forKey: .audioURL),
            localFileURL: try values.decodeIfPresent(URL.self, forKey: .localFileURL),
            artworkURL: try values.decodeIfPresent(URL.self, forKey: .artworkURL),
            publishedAt: try values.decodeIfPresent(Date.self, forKey: .publishedAt),
            duration: try values.decode(Double.self, forKey: .duration),
            playhead: try values.decode(Double.self, forKey: .playhead),
            isPlayed: try values.decode(Bool.self, forKey: .isPlayed),
            isSubscriberOnly: try values.decode(Bool.self, forKey: .isSubscriberOnly),
            applePodcastsURL: try values.decodeIfPresent(URL.self, forKey: .applePodcastsURL),
            lastPlayedAt: try values.decodeIfPresent(Date.self, forKey: .lastPlayedAt),
            isSaved: try values.decodeIfPresent(Bool.self, forKey: .isSaved) ?? false
        )
    }
}

public struct PodcastLibrarySnapshot: Hashable, Codable, Sendable {
    public var shows: [PodcastShow]
    public var episodes: [PodcastEpisode]

    /// Even an undated played episode is history. Only empty, unfollowed shows stay hidden.
    public var visibleShows: [PodcastShow] {
        let represented = Set(episodes.map(\.showID))
        var recent: [String: Date] = [:]
        for episode in episodes {
            if let date = episode.lastPlayedAt, date > recent[episode.showID, default: .distantPast] {
                recent[episode.showID] = date
            }
        }
        return shows.filter { $0.isSubscribed || represented.contains($0.id) }.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            if $0.isSubscribed != $1.isSubscribed { return $0.isSubscribed }
            let lhs = recent[$0.id] ?? .distantPast, rhs = recent[$1.id] ?? .distantPast
            if lhs != rhs { return lhs > rhs }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    public init(
        shows: [PodcastShow] = [],
        episodes: [PodcastEpisode] = []
    ) {
        self.shows = shows
        self.episodes = episodes
    }
}

// A GUID is unique within a feed, not necessarily across publishers.
func podcastEpisodeID(showID: String, key: String) -> String {
    "\(showID.utf8.count):\(showID)\(key)"
}

func podcastWebURL(_ string: String?, relativeTo base: URL? = nil) -> URL? {
    guard let string, !string.isEmpty,
          let url = URL(string: string, relativeTo: base)?.absoluteURL,
          ["https", "http"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else { return nil }
    return url
}
