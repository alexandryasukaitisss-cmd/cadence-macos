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
        // Dirty since the last sync, including IDs written by v0.4.0/v0.4.1.
        var savedProgressIDs: Set<String>?
        var protectedAppleStates: [String: ListeningState]?
    }

    /// The Apple state we declined to apply because a local edit won. Repeating
    /// the same import must not undo that decision; a later Apple edit can sync.
    private struct ListeningState: Codable, Equatable {
        let playhead: Double
        let isPlayed: Bool
        let lastPlayedAt: Date?

        init(_ episode: PodcastEpisode) {
            playhead = episode.playhead
            isPlayed = episode.isPlayed
            lastPlayedAt = episode.lastPlayedAt
        }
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
        let playhead = limit > 0 ? min(position, limit) : position
        if (playhead > 0 && playhead != data.episodes[i].playhead) || (isPlayed && !data.episodes[i].isPlayed) {
            data.episodes[i].lastPlayedAt = Date()
        }
        data.episodes[i].playhead = playhead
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

    /// Optional bootstrap only. A missing Apple library is normal on a clean Mac.
    public func importApplePodcastsIfEmpty(from importer: ApplePodcastsSQLiteImporter = .init()) throws {
        let data = try read()
        guard data.shows.isEmpty, data.importedAppleLibrary != true else { return }
        do { try importApplePodcasts(importer) }
        catch ApplePodcastsSQLiteImporter.ImportError.missingFile { return }
    }

    /// Manual sync also repairs existing pre-v0.4.2 imports. Cadence owns pins
    /// and subscription choices for shows that already exist in its library.
    public func importApplePodcasts(_ importer: ApplePodcastsSQLiteImporter = .init()) throws {
        var data = try read()
        let imported = try importer.load()
        var indices: [String: Int] = [:]
        for (i, show) in data.shows.enumerated() { indices[show.id] = i }
        for show in imported.shows {
            if let i = indices[show.id] {
                data.shows[i].lastUpdated = [data.shows[i].lastUpdated, show.lastUpdated].compactMap { $0 }.max()
            } else {
                indices[show.id] = data.shows.count
                data.shows.append(show)
            }
        }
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
                let appleState = ListeningState(episode)
                let dirty = importing && data.savedProgressIDs?.remove(episode.id) != nil
                let keepProgress = !importing || dirty || data.protectedAppleStates?[episode.id] == appleState
                if importing {
                    if keepProgress && ListeningState(existing) != appleState {
                        if data.protectedAppleStates == nil { data.protectedAppleStates = [:] }
                        data.protectedAppleStates?[episode.id] = appleState
                    } else {
                        data.protectedAppleStates?[episode.id] = nil
                    }
                }
                if keepProgress {
                    episode.playhead = existing.playhead
                    episode.isPlayed = existing.isPlayed
                    episode.lastPlayedAt = existing.lastPlayedAt ?? episode.lastPlayedAt
                }
                // RSS has no Apple saved flag; progress edits never edit this flag.
                if !importing { episode.isSaved = existing.isSaved }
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
