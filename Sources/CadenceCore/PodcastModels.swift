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
        applePodcastsURL: URL? = nil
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
        self.applePodcastsURL = applePodcastsURL
    }
}

public struct PodcastLibrarySnapshot: Hashable, Codable, Sendable {
    public var shows: [PodcastShow]
    public var episodes: [PodcastEpisode]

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
