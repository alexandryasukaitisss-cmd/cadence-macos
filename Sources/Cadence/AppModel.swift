import AppKit
import CadenceCore
import Combine
import Foundation
import SwiftUI

enum MusicDestination: Hashable {
    case search, podcasts, podcastShow(String)
    case home
    case sideA
    case songs
    case albums
    case artists
    case playlists
    case album(String)
    case artist(String)
    case playlist(String)
}

enum SidebarLibraryFilter: String, CaseIterable {
    case all, playlists, albums, artists, podcasts
}

enum LibraryStatus: Equatable {
    case idle
    case loading
    case ready
    case stale
    case error
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var showOpenLink = false
    var openMainWindow: (() -> Void)?
    private var recentLinks = CadenceLinkReceipts()
    private var routingTask: Task<Void, Never>?
    private var initialLibraryLoad: Task<Void, Never>?
    @Published var showQueueDrawer = false
    @Published var sidebarFilter: SidebarLibraryFilter = .all
    @Published private(set) var podcastSnapshot = PodcastLibrarySnapshot()
    @Published private(set) var isUpdatingPodcasts = false
    private var backStack: [MusicDestination] = []
    private var forwardStack: [MusicDestination] = []
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    private var catalogTask: Task<Void, Never>?
    @Published var musicDestination: MusicDestination = .home
    @Published var showSidebar = true
    @Published var isPalettePresented = false
    @Published var searchText = "" {
        didSet { if searchText != oldValue { updateSearch() } }
    }
    @Published var searchFocusToken = 0
    @Published var library: MusicLibraryIndex?
    @Published var libraryStatus: LibraryStatus = .idle
    @Published var libraryError: String?
    @Published var libraryWarning: String?
    @Published var isRefreshingLibrary = false
    @Published var lastLibraryRefresh: Date?
    @Published var showOnboarding = false
    @Published var showMiniPlayer = false
    @Published var wantsMusic = false
    @Published var musicAccessGranted = false
    @Published var catalogItems: [CatalogItem] = []
    @Published var catalogQuery: String?
    @Published var isCatalogLoading = false
    @Published var catalogError: String?
    @Published var showCatalog = false
    @Published var toast: ToastMessage?

    let music: MusicController
    let playback: PlaybackCoordinator
    let artwork: ArtworkStore
    let catalog: CatalogSearchService
    let catalogCountry: String
    let libraryService: ITLibraryMusicLibraryService
    let cache: MusicLibraryCache

    private var miniPlayerWindow: MiniPlayerWindowController?
    private var didBootstrap = false
    private var pendingExplicitRefresh = false
    private var cancellables = Set<AnyCancellable>()
    private var hasSeenOnboarding = false

    var musicIsRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.apple.Music"
        }
    }

    init() {
        let fixture = DebugSupport.fixtureDirectory
        let cacheURL = fixture?.appendingPathComponent("library.json") ?? Self.defaultCacheURL()
        let cache = MusicLibraryCache(url: cacheURL)
        self.cache = cache
        self.libraryService = ITLibraryMusicLibraryService(cache: cache)
        let artwork = ArtworkStore(directory: fixture?.appendingPathComponent("Artwork"))
        artwork.configure(service: ITLibraryMusicArtworkService(library: libraryService))
        artwork.allowServiceFetch = fixture == nil
        self.artwork = artwork
        let catalogCountry = Locale.current.region?.identifier.lowercased() ?? "us"
        self.catalogCountry = catalogCountry
        self.catalog = CatalogSearchService(country: catalogCountry)
        self.music = MusicController()
        self.playback = PlaybackCoordinator(artwork: artwork, store: NativePodcastStore(fileURL: fixture?.appendingPathComponent("podcasts.json") ?? NativePodcastStore.defaultURL))
        self.playback.connect(music: music)

        let defaults = UserDefaults.standard
        let legacySeen = defaults.object(forKey: "hasCompletedOnboarding") as? Bool
        let seen = defaults.object(forKey: "hasSeenOnboarding") as? Bool ?? legacySeen ?? false
        self.hasSeenOnboarding = seen
        self.wantsMusic = defaults.object(forKey: "wantsMusic") as? Bool ?? seen
        self.musicAccessGranted = defaults.object(forKey: "musicAccessGranted") as? Bool ?? false

        playback.podcast.onProgressSaved = { [weak self] id, position, duration, played in
            guard let self, let i = self.podcastSnapshot.episodes.firstIndex(where: { $0.id == id }) else { return }
            let previous = self.podcastSnapshot.episodes[i]
            if (position > 0 && position != previous.playhead) || (played && !previous.isPlayed) {
                self.podcastSnapshot.episodes[i].lastPlayedAt = Date()
            }
            self.podcastSnapshot.episodes[i].playhead = position
            self.podcastSnapshot.episodes[i].duration = duration
            self.podcastSnapshot.episodes[i].isPlayed = played
        }
        playback.onError = { [weak self] error in self?.showToast(error.localizedDescription) }
        music.onPlaySequence = { [weak self] tracks, shuffle in
            self?.playback.playSequence(tracks.map(CadenceQueueItem.Payload.music), shuffle: shuffle ? true : nil,
                                        context: L("Музыка", "Music"))
        }
        music.onStateChange = { [weak self] state in
            guard let self else { return }
            if !self.music.permissionDenied {
                self.markMusicGranted(true)
            }
            self.playback.ingestMusic(state)
        }
        music.$permissionDenied
            .sink { [weak self] denied in
                guard denied else { return }
                Task { @MainActor in
                    self?.markMusicGranted(false)
                    self?.music.stop()
                }
            }
            .store(in: &cancellables)
        playback.onRequestSource = { [weak self] source in
            self?.selectSource(source)
        }
    }

    static func defaultCacheURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support
            .appendingPathComponent("Cadence", isDirectory: true)
            .appendingPathComponent("library.json")
    }

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        showQueueDrawer = DebugSupport.showQueue
        switch DebugSupport.initialDestination {
        case "search": selectMusic(.search)
        case "podcasts": selectMusic(.podcasts)
        default: if DebugSupport.startWithPodcasts { selectMusic(.podcasts) }
        }
        Task {
            do {
                podcastSnapshot = try await playback.store.snapshot()
                if DebugSupport.fixtureDirectory == nil, podcastSnapshot.shows.isEmpty {
                    try await playback.store.importApplePodcastsIfEmpty()
                    podcastSnapshot = try await playback.store.snapshot()
                }
                // Opt-in screenshot fixtures never request external audio or start Music.
                if let fixture = DebugSupport.fixtureDirectory, DebugSupport.autoplayPodcast,
                   let episode = podcastSnapshot.episodes.first(where: { episode in
                       guard let file = episode.localFileURL, file.isFileURL, !episode.isSubscriberOnly else { return false }
                       return file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
                           fixture.resolvingSymlinksInPath().standardizedFileURL.path &&
                           FileManager.default.isReadableFile(atPath: file.path)
                   }) {
                    playEpisode(episode)
                    if let track = library?.songs.first { enqueueTrack(track) }
                    enqueueEpisode(episode)
                }
            } catch { showPodcastError(error) }
        }
        DebugSupport.log("AppModel.bootstrap cache=\(cache.read() != nil)")

        if let cached = cache.read() {
            apply(snapshot: cached, stale: true, warning: nil)
        }

        if DebugSupport.skipOnboarding {
            hasSeenOnboarding = true
        }
        if !hasSeenOnboarding {
            showOnboarding = true
        } else if wantsMusic, musicAccessGranted, !DebugSupport.disableMusicAutomation, DebugSupport.fixtureDirectory == nil {
            music.start()
        }
        if DebugSupport.fixtureDirectory == nil { initialLibraryLoad = Task { await refreshLibrary(launchMusic: false) } }

        if DebugSupport.showPaletteAtLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.isPalettePresented = true
            }
        }
        if DebugSupport.showMiniPlayerAtLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.toggleMiniPlayer()
            }
        }

        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            DispatchQueue.main.async {
                window.title = "Cadence"
            }
        }
    }

    func completeOnboarding() {
        hasSeenOnboarding = true
        wantsMusic = true
        persistMusicState()
        showOnboarding = false
        connectMusic()
    }

    func skipOnboarding() {
        hasSeenOnboarding = true
        wantsMusic = false
        persistMusicState()
        showOnboarding = false
        selectSource(.podcasts)
    }

    /// The one explicit place that asks macOS for Music Automation access.
    /// Onboarding, the connect banner and Settings all call this.
    func connectMusic() {
        wantsMusic = true
        persistMusicState()
        // An explicit connection may launch Music. Wait before offering script fallback.
        music.connectForPlayback { [weak self] running in
            guard running else { return }
            Task { await self?.refreshLibrary(launchMusic: true) }
        }
    }

    private func persistMusicState() {
        let defaults = UserDefaults.standard
        defaults.set(hasSeenOnboarding, forKey: "hasSeenOnboarding")
        defaults.set(wantsMusic, forKey: "wantsMusic")
        defaults.set(musicAccessGranted, forKey: "musicAccessGranted")
    }

    private func markMusicGranted(_ granted: Bool) {
        guard musicAccessGranted != granted else { return }
        musicAccessGranted = granted
        persistMusicState()
    }

    func refreshLibrary(launchMusic: Bool = false) async {
        guard !isRefreshingLibrary else {
            if launchMusic { pendingExplicitRefresh = true }
            return
        }
        isRefreshingLibrary = true
        libraryError = nil
        if library == nil {
            libraryStatus = .loading
        }
        do {
            let result = try await libraryService.loadLibrary(allowAppleScriptFallback: launchMusic)
            if await libraryService.usingScriptSnapshot {
                artwork.configure(service: AppleScriptMusicArtworkService(), requiresRunningMusic: true)
            } else {
                artwork.configure(service: ITLibraryMusicArtworkService(library: libraryService))
            }
            apply(snapshot: result.snapshot, stale: result.isStale, warning: result.warning)
        } catch {
            libraryError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if case MusicLibraryError.notAuthorized = error {
                markMusicGranted(false)
                music.stop()
            }
            if library == nil {
                libraryStatus = .error
            }
        }
        isRefreshingLibrary = false
        if pendingExplicitRefresh {
            pendingExplicitRefresh = false
            await refreshLibrary(launchMusic: true)
        }
    }

    private func apply(snapshot: MusicLibrarySnapshot, stale: Bool, warning: String?) {
        music.libraryTrackIDs = Dictionary(snapshot.tracks.filter { !$0.persistentID.isEmpty }
            .map { ($0.persistentID, $0.id) }, uniquingKeysWith: { first, _ in first })
        artwork.allowServiceFetch = DebugSupport.fixtureDirectory == nil
        let index = MusicLibraryIndex(snapshot: snapshot)
        library = index
        lastLibraryRefresh = snapshot.fetchedAt
        libraryWarning = warning
        libraryError = nil
        libraryStatus = stale ? .stale : .ready
        if let playlistID = currentPlaylistID, index.userPlaylists.contains(where: { $0.id == playlistID }) == false, index.generatedFavorites?.id != playlistID {
            musicDestination = .playlists
        }
    }

    var currentPlaylistID: String? {
        if case let .playlist(id) = musicDestination { return id }
        return nil
    }

    var selectedPlaylist: MusicPlaylist? {
        guard let id = currentPlaylistID else { return nil }
        return library?.userPlaylists.first { $0.id == id } ?? (library?.generatedFavorites?.id == id ? library?.generatedFavorites : nil)
    }

    var selectedAlbum: MusicAlbum? {
        if case let .album(id) = musicDestination {
            return library?.album(forKey: id)
        }
        return nil
    }

    var selectedArtist: MusicArtist? {
        if case let .artist(name) = musicDestination {
            return library?.artist(named: name)
        }
        return nil
    }

    func selectSource(_ source: PlaybackSource) {
        selectMusic(source == .music ? .home : .podcasts)
    }

    func selectMusic(_ destination: MusicDestination) {
        guard destination != musicDestination else { return }
        backStack.append(musicDestination)
        forwardStack.removeAll()
        musicDestination = destination
    }

    func goBack() {
        guard let destination = backStack.popLast() else { return }
        forwardStack.append(musicDestination)
        musicDestination = destination
    }

    func goForward() {
        guard let destination = forwardStack.popLast() else { return }
        backStack.append(musicDestination)
        musicDestination = destination
    }

    func goBackInMusic() { goBack() }

    func focusSearch() {
        closePalette()
        selectMusic(.search)
        searchFocusToken += 1
    }

    // MARK: - Playback

    private func prepareMusicUse() {
        if !wantsMusic {
            wantsMusic = true
            persistMusicState()
        }
        music.start()
    }

    func play(track: MusicTrack) {
        prepareMusicUse()
        music.play(track: track)
    }

    func play(tracks: [MusicTrack], shuffle: Bool? = nil, context: String? = nil) {
        guard !tracks.isEmpty else { return }
        prepareMusicUse()
        playback.playSequence(tracks.map(CadenceQueueItem.Payload.music), shuffle: shuffle, context: context ?? L("Музыка", "Music"))
    }

    func play(album: MusicAlbum, shuffle: Bool = false) {
        prepareMusicUse()
        playback.playSequence(album.tracks.map(CadenceQueueItem.Payload.music), shuffle: shuffle,
                              context: album.title)
    }

    func playAllSongs(shuffle: Bool = false) {
        prepareMusicUse()
        music.play(queue: library?.songs ?? [], shuffle: shuffle)
    }

    func play(playlist: MusicPlaylist) {
        prepareMusicUse()
        playback.playSequence((library?.tracks(in: playlist) ?? []).map(CadenceQueueItem.Payload.music),
                              context: playlist.name)
    }

    func togglePlayPause() {
        if playback.queue.current == nil, !playback.queue.upNext.isEmpty { playback.next(); return }
        if playback.activeSource == .music {
            guard musicAccessGranted else { showToast(L("Сначала подключите Music.", "Connect Music first.")); return }
            music.start()
        }
        playback.toggle()
    }

    func nextTrack() {
        if !playback.queue.upNext.isEmpty { playback.next(); return }
        if playback.activeSource == .music {
            guard musicAccessGranted else { showToast(L("Сначала подключите Music.", "Connect Music first.")); return }
            music.start()
        }
        playback.next()
    }

    func previousTrack() {
        if playback.activeSource == .music {
            guard musicAccessGranted else { showToast(L("Сначала подключите Music.", "Connect Music first.")); return }
            music.start()
        }
        playback.previous()
    }

    // MARK: - UI actions

    func toggleSidebar() {
        showSidebar.toggle()
    }

    func togglePalette() {
        isPalettePresented.toggle()
    }

    func closePalette() {
        isPalettePresented = false
    }

    func toggleMiniPlayer() {
        if miniPlayerWindow == nil {
            miniPlayerWindow = MiniPlayerWindowController(model: self)
        }
        guard let miniPlayerWindow else { return }
        miniPlayerWindow.toggle()
        showMiniPlayer = miniPlayerWindow.isVisible
    }

    func hideMiniPlayer() {
        miniPlayerWindow?.hide()
        showMiniPlayer = false
    }

    func openMusicApp() {
        music.allowMusicWindow()
        let url = URL(fileURLWithPath: "/System/Applications/Music.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
    }

    func openSettings() {
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(track: MusicTrack) {
        guard musicAccessGranted else { showToast(L("Сначала подключите Music.", "Connect Music first.")); return }
        music.start()
        music.reveal(track: track)
    }

    func openCatalogItem(_ item: CatalogItem) {
        guard let viewURL = item.viewURL else { return }
        music.allowMusicWindow()
        let musicURL = URL(fileURLWithPath: "/System/Applications/Music.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([viewURL], withApplicationAt: musicURL, configuration: configuration) { [weak self] _, error in
            if let error {
                Task { @MainActor in
                    self?.showToast(L("Не удалось открыть Music: ", "Could not open Music: ") + error.localizedDescription)
                }
            }
        }
    }

    func openInApplePodcasts(_ url: URL) {
        DefaultLinkHandlerManager.openInPodcasts(url) { [weak self] error in
            if let error { self?.showToast(L("Не удалось открыть Подкасты: ", "Could not open Podcasts: ") + error.localizedDescription) }
        }
    }

    private func focusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openMainWindow?()
    }

    func presentOpenLink() {
        focusMainWindow()
        showOpenLink = true
    }

    func handleIncomingURL(_ url: URL, pasted: Bool = false) {
        guard recentLinks.accept(url) else { return }
        bootstrap()
        focusMainWindow()
        let link = pasted ? CadenceLinkRouter.parsePasted(url) : CadenceLinkRouter.parse(url)
        // Process a multi-URL Apple event in order; a slow earlier lookup must not override a later result.
        let previous = routingTask
        routingTask = Task {
            await previous?.value
            do { try await route(link) }
            catch { showToast(L("Не удалось открыть ссылку: ", "Could not open link: ") + error.localizedDescription) }
        }
    }

    private func route(_ link: CadenceIncomingLink) async throws {
        switch link {
        case .unsupported:
            showToast(L("Эта ссылка не поддерживается.", "This link is not supported."))
        case let .musicPlaylist(id, slug, _, _):
            searchFromLink(slug?.replacingOccurrences(of: "-", with: " ") ?? id,
                           message: L("Ищем плейлист по названию.", "Searching for the linked playlist."))
        case let .musicSong(id, _, country, url), let .musicAlbum(id, country, url), let .musicArtist(id, country, url):
            let fallback = url.deletingLastPathComponent().lastPathComponent
            let query = ["album", "artist", "song"].contains(fallback) ? id : fallback.replacingOccurrences(of: "-", with: " ")
            let item: CatalogItem?
            do { item = try await catalog.lookupItem(id: id, country: country ?? catalogCountry) }
            catch {
                searchFromLink(query, message: L("Каталог недоступен. Открыт поиск по ссылке.", "Catalog unavailable. Showing search for this link."))
                return
            }
            guard let item else {
                searchFromLink(query, message: L("В каталоге нет данных для ссылки.", "No catalog details for this link."))
                return
            }
            if library == nil { await initialLibraryLoad?.value }
            switch (link, library?.match(catalogItem: item)) {
            case let (.musicSong, .track(track)):
                selectMusic(library?.album(forKey: track.albumKey).map { .album($0.id) } ?? .songs)
                prepareMusicUse()
                playback.playNow(.music(track), context: L("По ссылке", "Opened from a link"))
                showToast(L("Выбран трек: ", "Selected track: ") + track.title)
            case let (.musicAlbum, .album(album)): selectMusic(.album(album.id))
            case let (.musicArtist, .artist(artist)): selectMusic(.artist(artist.name))
            default:
                let terms = item.isLookupArtist ? item.artist : [item.title, item.artist].filter { !$0.isEmpty }.joined(separator: " ")
                searchFromLink(terms, message: L("Нет точного совпадения в медиатеке. Открыт поиск.",
                                                 "No exact match in your library. Showing search results."))
            }
        case let .podcastShow(id, _, country, _):
            guard let collectionID = Int(id) else { throw CatalogSearchError.invalidResponse }
            let store = playback.store
            podcastSnapshot = try await store.snapshot()
            if let show = podcastSnapshot.shows.first(where: { $0.isSubscribed && $0.storeCollectionID == collectionID }) {
                selectMusic(.podcastShow(show.id))
                return
            }
            let service = country.map { CatalogSearchService(country: $0) } ?? catalog
            guard let item = try await service.lookupPodcast(collectionID: collectionID), let url = item.feedURL else {
                showToast(L("RSS-лента подкаста не найдена.", "No RSS feed was found for this show."))
                return
            }
            try await store.subscribe(item)
            try await openSubscribedFeed(url)
        case let .podcastFeed(url):
            try await playback.store.subscribe(feedURL: url)
            try await openSubscribedFeed(url)
        }
    }

    private func openSubscribedFeed(_ url: URL) async throws {
        podcastSnapshot = try await playback.store.snapshot()
        if let show = podcastSnapshot.shows.first(where: { $0.isSubscribed && $0.feedURL == url }) {
            selectMusic(.podcastShow(show.id))
        }
    }

    private func searchFromLink(_ query: String, message: String) {
        selectMusic(.search)
        if searchText == query { updateSearch() } else { searchText = query }
        showToast(message)
    }

    private func updateSearch() {
        catalogTask?.cancel()
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        catalogItems = []
        catalogError = nil
        catalogQuery = term
        showCatalog = !term.isEmpty
        isCatalogLoading = !term.isEmpty
        guard !term.isEmpty else { return }
        selectMusic(.search)
        catalogTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(350))
                async let songs = catalog.searchMusic(term: term, limit: 12)
                async let shows = catalog.searchPodcasts(term: term, limit: 8)
                let items = try await songs + shows
                try Task.checkCancellation()
                catalogItems = items
            } catch {
                guard !Task.isCancelled else { return }
                catalogError = L("Каталог Apple недоступен. Проверьте подключение.", "Apple Catalog is unavailable. Check your connection.")
            }
            isCatalogLoading = false
        }
    }

    private func podcastAction(_ operation: @escaping (NativePodcastStore) async throws -> Void,
                               completion: (() -> Void)? = nil) {
        guard !isUpdatingPodcasts else {
            showToast(L("Дождитесь завершения операции с подкастами.", "Wait for the current podcast action to finish.")); return
        }
        isUpdatingPodcasts = true
        Task {
            defer { isUpdatingPodcasts = false }
            do {
                try await operation(playback.store)
                podcastSnapshot = try await playback.store.snapshot()
                completion?()
            } catch { showPodcastError(error) }
        }
    }

    private func showPodcastError(_ error: Error) {
        if let failure = error as? ApplePodcastsSQLiteImporter.ImportError, failure == .missingFile {
            showToast(L("Медиатека Apple Podcasts не найдена на этом Mac.", "No Apple Podcasts library was found on this Mac."))
        } else {
            showToast(L("Не удалось обновить подкасты: ", "Could not update podcasts: ") + error.localizedDescription)
        }
    }

    func refreshPodcasts() {
        var failed = 0
        podcastAction({ store in failed = try await store.refresh().count }) {
            self.showToast(failed == 0 ? L("Подкасты обновлены.", "Podcasts refreshed.") :
                L("Не обновлено RSS-лент: \(failed).", "Feeds that could not refresh: \(failed)."))
        }
    }

    func refreshPodcast(showID: String) {
        guard let show = podcastSnapshot.shows.first(where: { $0.id == showID && $0.isSubscribed }),
              let url = show.feedURL else { return }
        podcastAction({ try await $0.subscribe(feedURL: url) }) {
            self.showToast(L("Подкаст обновлён.", "Show refreshed."))
        }
    }

    func importApplePodcasts() {
        var added: [PodcastEpisode] = []
        var showCount = 0
        podcastAction({ store in
            let before = try await store.snapshot()
            try await store.importApplePodcasts()
            let after = try await store.snapshot()
            let known = Set(before.episodes.map(\.id))
            added = after.episodes.filter { !known.contains($0.id) }
            showCount = after.shows.count - before.shows.count
        }) {
            let paid = added.filter(\.isSubscriberOnly).count
            self.showToast(added.isEmpty && showCount == 0 ? L("История синхронизирована с Apple Podcasts.", "Listening history synced from Apple Podcasts.") :
                L("Добавлено шоу: \(showCount). Выпуски: \(added.count-paid) публичных, \(paid) только в Apple Podcasts.",
                  "Added \(showCount) shows. Episodes: \(added.count-paid) public, \(paid) Apple Podcasts only."))
        }
    }

    func subscribePodcast(feedURL: URL) {
        podcastAction({ try await $0.subscribe(feedURL: feedURL) }) {
            if let show = self.podcastSnapshot.shows.first(where: { $0.feedURL == feedURL }) {
                self.selectMusic(.podcastShow(show.id))
            }
        }
    }

    func subscribePodcast(catalogItem: CatalogItem) {
        podcastAction({ try await $0.subscribe(catalogItem) }) {
            if let show = self.podcastSnapshot.shows.first(where: {
                ($0.storeCollectionID.map(String.init) == catalogItem.id) || ($0.feedURL != nil && $0.feedURL == catalogItem.feedURL)
            }) { self.selectMusic(.podcastShow(show.id)) }
        }
    }

    func unsubscribePodcast(showID: String) { podcastAction { try await $0.unsubscribe(showID: showID) } }
    func togglePinPodcast(showID: String) {
        guard let show = podcastSnapshot.shows.first(where: { $0.id == showID }) else { return }
        podcastAction { try await $0.setPinned(!show.isPinned, showID: showID) }
    }
    func markEpisodePlayed(_ episode: PodcastEpisode, isPlayed: Bool) {
        guard !isUpdatingPodcasts else { return }
        playback.suspendForProgressEdit(episodeID: episode.id, position: isPlayed ? episode.duration : 0)
        podcastAction { store in
            try await self.playback.podcast.flushProgress()
            try await store.updateProgress(episodeID: episode.id, position: isPlayed ? episode.duration : 0,
                                           duration: episode.duration, isPlayed: isPlayed)
        }
    }
    func playEpisode(_ episode: PodcastEpisode) {
        guard !episode.isSubscriberOnly else { return }
        guard episode.isPlayed && episode.playhead > 0 else {
            playback.playNow(.podcast(episode), context: episode.showTitle)
            return
        }
        guard !isUpdatingPodcasts else { return }
        playback.suspendForProgressEdit(episodeID: episode.id, position: 0)
        podcastAction({ store in
            try await self.playback.podcast.flushProgress()
            try await store.updateProgress(episodeID: episode.id, position: 0, duration: episode.duration, isPlayed: false)
        }) {
            self.playback.playNow(.podcast(episode), context: episode.showTitle)
        }
    }
    func playEpisodeNext(_ episode: PodcastEpisode) {
        if !episode.isSubscriberOnly { playback.playNext(.podcast(episode)) }
    }
    func enqueueEpisode(_ episode: PodcastEpisode) {
        if !episode.isSubscriberOnly { playback.enqueue(.podcast(episode)) }
    }
    func playTrackNext(_ track: MusicTrack) { playback.playNext(.music(track)) }
    func enqueueTrack(_ track: MusicTrack) { playback.enqueue(.music(track)) }
    func interruptWithTrack(_ track: MusicTrack) {
        prepareMusicUse()
        if playback.activeSource == .podcasts { playback.playInterruptingAndReturn(.music(track)) }
        else { play(track: track) }
    }

    func showToast(_ text: String) {
        let message = ToastMessage(text: text)
        toast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toast?.id == message.id {
                toast = nil
            }
        }
    }

}
