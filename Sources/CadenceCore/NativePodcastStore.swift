import Foundation

/// A library mutation is published in memory only after its atomic disk write succeeds.
public actor NativePodcastStore {
    public enum StoreError: Error, Equatable {
        case invalidFeedURL, missingFeedURL, notAPodcast, invalidFeed, invalidProgress
        case unknownShow(String), unknownEpisode(String)
    }

    private struct DiskLibrary: Codable {
        var shows: [PodcastShow] = []
        var episodes: [PodcastEpisode] = []
        var importedAppleLibrary: Bool?
        var savedProgressIDs: Set<String>?
    }

    public static let defaultURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Cadence/podcasts.json")
    private let fileURL: URL
    private let loader: CatalogDataLoading
    private let catalog: CatalogSearchService
    private var library: DiskLibrary?
    // Discard requests superseded by a new subscription, refresh, or unsubscribe.
    private var feedRequests: [URL: UUID] = [:]

    public init(fileURL: URL = NativePodcastStore.defaultURL, loader: CatalogDataLoading = URLSessionCatalogLoader()) {
        self.fileURL = fileURL
        self.loader = loader
        catalog = CatalogSearchService(loader: loader)
    }

    public func snapshot() throws -> PodcastLibrarySnapshot {
        let data = try read()
        return .init(shows: data.shows, episodes: data.episodes)
    }

    public func episode(id: String) throws -> PodcastEpisode? {
        try read().episodes.first { $0.id == id }
    }

    /// Register a queued episode without replacing progress saved by a previous request.
    public func saveEpisode(_ episode: PodcastEpisode) throws {
        var data = try read()
        guard !data.episodes.contains(where: { $0.id == episode.id }) else { return }
        data.episodes.append(episode)
        try commit(data)
    }

    public func updateProgress(episodeID: String, position: Double, duration: Double, isPlayed: Bool) throws {
        guard position.isFinite, duration.isFinite, position >= 0, duration >= 0 else { throw StoreError.invalidProgress }
        var data = try read()
        guard let i = data.episodes.firstIndex(where: { $0.id == episodeID }) else { throw StoreError.unknownEpisode(episodeID) }
        if duration > 0 { data.episodes[i].duration = duration }
        let limit = data.episodes[i].duration
        data.episodes[i].playhead = limit > 0 ? min(position, limit) : position
        data.episodes[i].isPlayed = isPlayed
        if data.savedProgressIDs == nil { data.savedProgressIDs = [] }
        data.savedProgressIDs?.insert(episodeID)
        try commit(data)
    }

    public func subscribe(feedURL: URL) async throws {
        try await subscribe(url: feedURL, collectionID: nil)
    }

    public func subscribe(_ item: CatalogItem) async throws {
        guard item.kind == .podcast else { throw StoreError.notAPodcast }
        let collectionID = Int(item.id)
        var url = item.feedURL
        if url == nil, let collectionID { url = try await catalog.lookupPodcast(collectionID: collectionID)?.feedURL }
        guard let url else { throw StoreError.missingFeedURL }
        try await subscribe(url: url, collectionID: collectionID)
    }

    private func subscribe(url: URL, collectionID: Int?) async throws {
        let token = UUID()
        feedRequests[url] = token
        defer { if feedRequests[url] == token { feedRequests[url] = nil } }
        let parsed = try await Self.fetch(url, loader: loader)
        try Task.checkCancellation()
        guard feedRequests[url] == token else { throw CancellationError() }
        try mergeFeed(parsed, collectionID: collectionID)
    }

    /// Keep episodes and progress available for history, queued items and re-subscriptions.
    public func unsubscribe(showID: String) throws {
        var data = try read()
        guard let i = data.shows.firstIndex(where: { $0.id == showID }) else { throw StoreError.unknownShow(showID) }
        data.shows[i].isSubscribed = false
        data.shows[i].isPinned = false
        try commit(data)
        if let url = data.shows[i].feedURL { feedRequests[url] = nil }
    }

    public func setPinned(_ pinned: Bool, showID: String) throws {
        var data = try read()
        guard let i = data.shows.firstIndex(where: { $0.id == showID }) else { throw StoreError.unknownShow(showID) }
        data.shows[i].isPinned = pinned
        try commit(data)
    }

    /// A failed feed does not prevent other feeds from updating. Errors are keyed by feed URL.
    @discardableResult
    public func refresh() async throws -> [URL: String] {
        let urls = Set(try read().shows.filter(\.isSubscribed).compactMap(\.feedURL))
        let available = urls.filter { feedRequests[$0] == nil }
        let token = UUID()
        // Reserve every token before awaiting: unsubscribe invalidates even an unscheduled feed.
        for url in available { feedRequests[url] = token }
        defer {
            for url in available where feedRequests[url] == token { feedRequests[url] = nil }
        }
        var pending = available.makeIterator()
        var failures: [URL: String] = [:]
        let loader = self.loader
        await withTaskGroup(of: (URL, Result<PodcastLibrarySnapshot, Error>).self) { group in
            func scheduleNext() {
                while let url = pending.next() {
                    guard feedRequests[url] == token, !Task.isCancelled else { continue }
                    group.addTask {
                        do { return (url, .success(try await Self.fetch(url, loader: loader))) }
                        catch { return (url, .failure(error)) }
                    }
                    return
                }
            }
            for _ in 0..<4 { scheduleNext() }
            while let (url, result) = await group.next() {
                if feedRequests[url] == token, !Task.isCancelled {
                    do { try mergeFeed(result.get(), collectionID: nil) }
                    catch { failures[url] = error.localizedDescription }
                }
                scheduleNext()
            }
        }
        try Task.checkCancellation()
        return failures
    }

    /// Never invoked implicitly. The success marker is committed with the imported data.
    public func importApplePodcasts(_ importer: ApplePodcastsSQLiteImporter = .init()) throws {
        var data = try read()
        guard data.importedAppleLibrary != true else { return }
        let imported = try importer.load()
        var showIDs = Set(data.shows.map(\.id))
        for show in imported.shows where showIDs.insert(show.id).inserted { data.shows.append(show) }
        mergeEpisodes(imported.episodes, into: &data, importing: true)
        data.importedAppleLibrary = true
        try commit(data)
    }

    private static func fetch(_ url: URL, loader: CatalogDataLoading) async throws -> PodcastLibrarySnapshot {
        guard ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else {
            throw StoreError.invalidFeedURL
        }
        let (bytes, response) = try await loader.data(for: URLRequest(url: url, timeoutInterval: 30))
        guard let http = response as? HTTPURLResponse else { throw CatalogSearchError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw CatalogSearchError.httpStatus(http.statusCode) }
        return try PodcastRSSParser.parse(bytes, feedURL: url)
    }

    private func mergeFeed(_ feed: PodcastLibrarySnapshot, collectionID: Int?) throws {
        guard var show = feed.shows.first else { throw StoreError.invalidFeed }
        var data = try read()
        show.isSubscribed = true
        show.lastUpdated = Date()
        if let i = data.shows.firstIndex(where: { $0.id == show.id }) {
            show.isPinned = data.shows[i].isPinned
            show.storeCollectionID = collectionID ?? data.shows[i].storeCollectionID
            data.shows[i] = show
        } else {
            show.storeCollectionID = collectionID
            data.shows.append(show)
        }
        mergeEpisodes(feed.episodes, into: &data, importing: false)
        try commit(data)
    }

    private func mergeEpisodes(_ incoming: [PodcastEpisode], into data: inout DiskLibrary, importing: Bool) {
        var indices: [String: Int] = [:]
        for (i, episode) in data.episodes.enumerated() { indices[episode.id] = i }
        for var episode in incoming {
            if let i = indices[episode.id] {
                let existing = data.episodes[i]
                if !importing || data.savedProgressIDs?.contains(episode.id) == true || existing.playhead > 0 || existing.isPlayed {
                    episode.playhead = existing.playhead
                    episode.isPlayed = existing.isPlayed
                }
                if episode.duration == 0 { episode.duration = existing.duration }
                // An RSS entry can omit or mislabel the enclosure. Do not lose an
                // imported entitlement restriction for the same episode identity.
                episode.isSubscriberOnly = existing.isSubscriberOnly || episode.isSubscriberOnly
                if episode.isSubscriberOnly {
                    episode.audioURL = nil
                    episode.localFileURL = nil
                } else {
                    episode.audioURL = episode.audioURL ?? existing.audioURL
                    episode.localFileURL = episode.localFileURL ?? existing.localFileURL
                }
                episode.applePodcastsURL = episode.applePodcastsURL ?? existing.applePodcastsURL
                data.episodes[i] = episode
            } else {
                indices[episode.id] = data.episodes.count
                data.episodes.append(episode)
            }
        }
    }

    private func read() throws -> DiskLibrary {
        if let library { return library }
        let loaded: DiskLibrary
        do { loaded = try JSONDecoder().decode(DiskLibrary.self, from: Data(contentsOf: fileURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { loaded = DiskLibrary() }
        library = loaded
        return loaded
    }

    private func commit(_ data: DiskLibrary) throws {
        let bytes = try JSONEncoder().encode(data)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: fileURL, options: .atomic)
        library = data
    }
}
