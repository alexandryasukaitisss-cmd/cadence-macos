import AppKit
import CadenceCore
import Foundation

struct NowPlayingSnapshot {
    var source: PlaybackSource
    var title: String
    var subtitle: String
    var album: String
    var artwork: NSImage?
    var artworkKey: String
    var isPlaying: Bool
    var position: TimeInterval
    var duration: TimeInterval
    var canSeek: Bool
    var canSkip: Bool
    var isFavorite: Bool
    var volume: Double
    var playbackRate: Double?
    var queueCount = 0
    var isPodcast = false
    var episodeID: String?
    var trackID: Int?
    var artworkURL: URL?

    var progress: Double {
        guard duration > 0, duration.isFinite else { return 0 }
        return max(0, min(1, position / duration))
    }
}

@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published private(set) var snapshot: NowPlayingSnapshot?
    @Published private(set) var activeSource: PlaybackSource = .music

    var onRequestSource: ((PlaybackSource) -> Void)?

    @Published private(set) var queue = PlaybackQueue() {
        didSet {
            if snapshot != nil {
                snapshot?.queueCount = queue.upNext.count
                snapshot?.canSkip = !queue.upNext.isEmpty
            }
        }
    }
    @Published private(set) var playbackRate: Double = 1
    @Published private(set) var shuffleEnabled = false
    @Published private(set) var repeatMode = "off"
    private var originalOrder: [UUID] = []
    let store: NativePodcastStore
    let podcast: PodcastAudioEngine
    var onError: ((Error) -> Void)?
    private var transition: Task<Void, Never>?
    private var transitionID = UUID()
    private var retryNeeded = false
    private var interruptedEpisodes: Set<String> = []
    private weak var music: MusicPlaybackBackend?
    private let artwork: ArtworkStore

    private var musicState: MusicPlaybackState?
    private var artworkTask: Task<Void, Never>?
    private var nextArtworkAttempt = Date.distantPast
    private var currentArtworkKey: String = ""
    private var lastArtworkRevision = -1

    init(artwork: ArtworkStore, store: NativePodcastStore = NativePodcastStore()) {
        self.artwork = artwork
        self.store = store
        self.podcast = PodcastAudioEngine(store: store)
        podcast.onStateChange = { [weak self] id, episode, position, duration, playing, volume in
            guard let self, self.queue.activeRequestID == id else { return }
            let previousCover = self.snapshot.flatMap { $0.episodeID == episode.id ? $0.artwork : nil }
            let image = previousCover ?? self.artwork.cachedRemoteImage(url: episode.artworkURL)
            self.snapshot = NowPlayingSnapshot(source: .podcasts, title: episode.title,
                subtitle: episode.showTitle, album: episode.showTitle, artwork: image,
                artworkKey: episode.id, isPlaying: playing, position: position, duration: duration,
                canSeek: duration > 0, canSkip: !self.queue.upNext.isEmpty, isFavorite: false,
                volume: volume, playbackRate: self.playbackRate, queueCount: self.queue.upNext.count,
                isPodcast: true, episodeID: episode.id, artworkURL: episode.artworkURL)
            if image == nil, self.artworkTask == nil, Date() >= self.nextArtworkAttempt, let url = episode.artworkURL {
                self.artworkTask = Task { [weak self] in
                    guard let self else { return }
                    let cover = await self.artwork.remoteImage(url: url)
                    guard !Task.isCancelled,
                          self.queue.activeRequestID == id, self.snapshot?.artworkKey == episode.id else { return }
                    self.artworkTask = nil
                    self.nextArtworkAttempt = Date().addingTimeInterval(30)
                    if let cover { self.snapshot?.artwork = cover }
                }
            }
        }
        podcast.onEpisodeEnded = { [weak self] request in
            guard let self, self.queue.activeRequestID == request else { return }
            if case .podcast(let episode) = self.queue.current?.payload { self.interruptedEpisodes.remove(episode.id) }
            self.completed(request)
        }
        podcast.onError = { [weak self] id, error in
            guard let self, self.queue.activeRequestID == id else { return }
            self.retryNeeded = true
            self.onError?(error)
        }
    }

    func connect(music: MusicPlaybackBackend) {
        self.music = music
        music.onTrackEnded = { [weak self] in self?.completed($0) }
        music.onExternalIntervention = { [weak self] id in
            guard let self, self.queue.activeRequestID == id else { return }
            self.queue = PlaybackQueue()
            self.transitionID = UUID()
            self.activeSource = .music
        }
    }

    func ingestMusic(_ state: MusicPlaybackState) {
        musicState = state
        if queue.current == nil {
            shuffleEnabled = state.shuffle
            repeatMode = state.repeatMode
        }
        if activeSource == .podcasts, transition == nil, state.isPlaying {
            // Music was started outside Cadence after the acknowledged pause.
            // Yield without issuing a competing Apple event.
            if let id = podcast.activeEpisodeID { interruptedEpisodes.insert(id) }
            podcast.stop()
            queue = PlaybackQueue()
            activeSource = .music
            Task {
                do { try await podcast.flushProgress() } catch { onError?(error) }
            }
        }
        guard activeSource == .music else { return }
        if case .music(let track) = queue.current?.payload, !track.persistentID.isEmpty,
           state.persistentID != track.persistentID { return }
        buildMusicSnapshot()
    }

    func playSequence(_ items: [CadenceQueueItem.Payload], startIndex: Int = 0,
                      shuffle: Bool? = nil, context: String) {
        guard items.indices.contains(startIndex) else { return }
        queue.playSequence(items, startIndex: startIndex, context: context)
        if shuffle ?? shuffleEnabled {
            shuffleEnabled = false
            toggleShuffle()
        } else { shuffleEnabled = false }
        switchCurrent()
    }

    func playNow(_ item: CadenceQueueItem.Payload, context: String) {
        playSequence([item], context: context)
    }

    func playInterruptingAndReturn(_ item: CadenceQueueItem.Payload) {
        queue.playInterruptingAndReturn(item)
        switchCurrent()
    }

    func enqueue(_ item: CadenceQueueItem.Payload) { queue.enqueue(item) }
    func playNext(_ item: CadenceQueueItem.Payload) { queue.playNext(item) }
    func removeFromUpNext(queueID: UUID) { queue.removeFromUpNext(queueID: queueID) }
    func clearUpNext() { queue.clearUpNext() }
    func moveUpNext(fromOffsets offsets: IndexSet, toOffset offset: Int) {
        queue.moveUpNext(fromOffsets: offsets, toOffset: offset)
    }
    func jumpToUpNext(queueID: UUID) {
        if queue.jumpToUpNext(queueID: queueID) != nil { switchCurrent() }
    }

    private func completed(_ requestID: UUID) {
        guard queue.activeRequestID == requestID else { return }
        if case .music = queue.current?.payload {
            if repeatMode == "one", let current = queue.current { queue.playNext(current.payload) }
            if repeatMode == "all", queue.upNext.isEmpty, let current = queue.current {
                let cycle = queue.history + [current]
                playSequence(cycle.map(\.payload), context: queue.playingFrom)
                return
            }
        }
        queue.advance(completing: requestID)
        switchCurrent()
    }

    /// Stop the native player synchronously. Serialize asynchronous Apple events and
    /// checkpoint writes so that a superseded launch cannot outlive its replacement.
    private func switchCurrent() {
        if let id = podcast.activeEpisodeID { interruptedEpisodes.insert(id) }
        podcast.stop()
        music?.releaseRequest()
        artworkTask?.cancel()
        artworkTask = nil
        nextArtworkAttempt = .distantPast
        snapshot = nil
        retryNeeded = false
        let predecessor = transition
        let token = UUID()
        transitionID = token
        let item = queue.current
        let request = queue.activeRequestID
        if case .podcast = item?.payload { activeSource = .podcasts } else { activeSource = .music }
        transition = Task { [weak self] in
            await predecessor?.value
            guard let self, self.transitionID == token, let music = self.music else { return }
            defer { if self.transitionID == token { self.transition = nil } }
            do {
                // Do not trust a cached isPlaying flag. Wait for Music to acknowledge pause.
                switch item?.payload {
                case .music: break
                default: try await music.pauseForHandoff()
                }
                try await self.podcast.flushProgress()
                guard self.transitionID == token, let request else { return }
                switch item?.payload {
                case .music(let track):
                    try await music.playTrack(track, requestID: request)
                case .podcast(let episode):
                    let saved = try await self.store.episode(id: episode.id)
                    if saved == nil { try await self.store.saveEpisode(episode) }
                    guard self.transitionID == token else { return }
                    try self.podcast.play(saved ?? episode, requestID: request,
                                          exactResume: self.interruptedEpisodes.contains(episode.id))
                case nil: break
                }
            } catch {
                guard self.transitionID == token else { return }
                self.retryNeeded = true
                self.onError?(error)
            }
        }
    }

    private func buildMusicSnapshot() {
        guard let state = musicState, state.hasTrack else {
            snapshot = nil
            return
        }
        let key = state.artworkKey
        let image = artwork.cachedImage(for: key)
        snapshot = NowPlayingSnapshot(
            source: .music,
            title: state.displayTitle,
            subtitle: state.displayArtist,
            album: state.album,
            artwork: image,
            artworkKey: key,
            isPlaying: state.isPlaying,
            position: state.position,
            duration: state.duration,
            canSeek: state.duration > 0,
            canSkip: !queue.upNext.isEmpty,
            isFavorite: state.favorited,
            volume: state.volume, queueCount: queue.upNext.count, trackID: state.databaseID
        )
        loadArtworkIfNeeded(key: key, musicState: state)
    }

    private func loadArtworkIfNeeded(key: String, musicState: MusicPlaybackState) {
        if artwork.revision != lastArtworkRevision {
            lastArtworkRevision = artwork.revision
            currentArtworkKey = ""
            artworkTask?.cancel()
            artworkTask = nil
        }
        if key == currentArtworkKey, snapshot?.artwork != nil { return }
        if key == currentArtworkKey, artworkTask != nil { return }
        currentArtworkKey = key
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let self else { return }
            let image = await self.artwork.image(
                forAlbumKey: musicState.artworkKey,
                trackID: musicState.databaseID
            )
            guard !Task.isCancelled, let image else { return }
            await MainActor.run {
                guard var snapshot = self.snapshot, snapshot.artworkKey == key else { return }
                snapshot.artwork = image
                self.snapshot = snapshot
            }
        }
    }

    // MARK: - Transport

    func toggle() {
        if retryNeeded { resume(); return }
        if transition != nil { pause(); return }
        if activeSource == .podcasts {
            if snapshot?.isPlaying == true { podcast.pause() } else { podcast.resume() }
        } else { music?.toggle() }
    }
    func resume() {
        if retryNeeded, queue.current != nil { switchCurrent(); return }
        if activeSource == .podcasts { podcast.resume() }
        else if musicState?.isPlaying != true { music?.toggle() }
    }
    func pause() {
        if let pending = transition {
            transitionID = UUID()
            let token = transitionID
            music?.releaseRequest()
            podcast.pause()
            retryNeeded = true
            transition = Task {
                await pending.value
                guard transitionID == token else { return }
                do { try await music?.pauseForHandoff() } catch { onError?(error) }
                if transitionID == token { transition = nil }
            }
        } else if activeSource == .podcasts { podcast.pause() } else { music?.pause() }
    }
    /// Invalidate outstanding AVPlayer seeks so they cannot overwrite a manual played/unplayed edit.
    func suspendForProgressEdit(episodeID: String, position: Double) {
        guard case .podcast(let episode) = queue.current?.payload, episode.id == episodeID else { return }
        transitionID = UUID()
        podcast.stop()
        interruptedEpisodes.remove(episodeID)
        retryNeeded = true
        snapshot?.position = position
        snapshot?.isPlaying = false
    }

    func next() {
        if queue.current != nil || !queue.upNext.isEmpty { queue.advance(); switchCurrent() }
        else { music?.next() }
    }
    func previous() {
        if queue.previous() != nil { switchCurrent() }
        else if queue.current != nil { seek(to: 0) }
        else { music?.previous() }
    }
    func seek(to position: TimeInterval) {
        if activeSource == .podcasts { podcast.seek(to: position) } else { music?.seek(to: position) }
    }
    func skip(_ interval: TimeInterval) { seek(to: max(0, (snapshot?.position ?? 0) + interval)) }
    func setVolume(_ volume: Double) {
        if activeSource == .podcasts { podcast.setVolume(volume) } else { music?.setVolume(volume) }
    }
    func toggleShuffle() {
        guard queue.current != nil else {
            music?.toggleShuffle()
            return
        }
        shuffleEnabled.toggle()
        let currentOrder = queue.upNext.map(\.id)
        let order: [UUID]
        if shuffleEnabled {
            originalOrder = currentOrder
            order = currentOrder.shuffled()
        } else {
            let existing = Set(currentOrder)
            let original = Set(originalOrder)
            order = originalOrder.filter(existing.contains) + currentOrder.filter { !original.contains($0) }
        }
        queue.reorderUpNext(queueIDs: order)
    }

    func cycleRepeat() {
        if queue.current == nil { music?.cycleRepeat(); return }
        repeatMode = repeatMode == "off" ? "all" : repeatMode == "all" ? "one" : "off"
    }

    func setPlaybackRate(_ rate: Double) {
        guard [0.75, 1, 1.25, 1.5, 1.75, 2].contains(rate) else { return }
        playbackRate = rate
        podcast.setRate(rate)
    }
    func toggleFavorite() { if activeSource == .music { music?.toggleFavorite() } }
    func revealCurrentInMusic() { if activeSource == .music { music?.revealCurrentTrack() } }
    func openSource() { onRequestSource?(activeSource) }
}
