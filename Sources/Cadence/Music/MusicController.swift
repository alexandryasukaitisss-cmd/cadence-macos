import AppKit
import CadenceCore
import Combine
import Foundation

struct MusicPlaybackState: Equatable, Sendable {
    var hasTrack: Bool
    var isPlaying: Bool
    var isPaused: Bool
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var position: TimeInterval
    var persistentID: String
    var databaseID: Int
    var volume: Double
    var shuffle: Bool
    var repeatMode: String
    var favorited: Bool
    var stopped = false
    var albumArtist: String

    static let idle = MusicPlaybackState(
        hasTrack: false,
        isPlaying: false,
        isPaused: false,
        title: "",
        artist: "",
        album: "",
        duration: 0,
        position: 0,
        persistentID: "",
        databaseID: 0,
        volume: 0.7,
        shuffle: false,
        repeatMode: "off",
        favorited: false,
        albumArtist: ""
    )

    var displayTitle: String {
        title.isEmpty ? "Music" : title
    }

    var displayArtist: String {
        artist.isEmpty ? "Apple Music" : artist
    }

    var artworkKey: String {
        let albumName = album.isEmpty ? title : album
        let artistName = albumArtist.isEmpty ? artist : albumArtist
        return MusicText.normalized(albumName) + "\u{1F}" + MusicText.normalized(artistName)
    }
}

struct MusicScriptError: LocalizedError, Sendable {
    let code: Int
    let message: String

    var isNotAuthorized: Bool { code == -1743 }
    var isNotRunning: Bool { code == -600 }

    var errorDescription: String? {
        if isNotAuthorized {
            return "Нет доступа к Music. Разрешите управление в «Системные настройки → Конфиденциальность и безопасность → Автоматизация»."
        }
        if isNotRunning {
            return "Music не запущен."
        }
        return message
    }
}

/// Serial AppleScript bridge for playback and now-playing polling.
/// All NSAppleScript objects live and execute on one private queue.
final class MusicScriptRunner {
    private let queue = DispatchQueue(label: "com.cadence.music.applescript", qos: .userInitiated)
    private var pollScript: NSAppleScript?

    private static let pollSource = """
    if application "Music" is not running then error number -600
    tell application "Music"
      set isPlaying to (player state is playing)
      set isPaused to (player state is paused)
      set vol to sound volume
      set shuf to shuffle enabled
      set rep to song repeat as text
      try
        set t to current track
        set hasTrack to true
        set nm to name of t
        set ar to artist of t
        set al to album of t
      on error
        set hasTrack to false
        set nm to ""
        set ar to ""
        set al to ""
      end try
      if hasTrack then
        try
          set dur to duration of t
        on error
          set dur to 0
        end try
        try
          set pos to player position
        on error
          set pos to 0
        end try
        try
          set pid to persistent ID of t
        on error
          set pid to ""
        end try
        try
          set dbid to database ID of t
        on error
          set dbid to 0
        end try
        try
          set fav to favorited of t
        on error
          set fav to false
        end try
        try
          set aa to album artist of t
        on error
          set aa to ""
        end try
      else
        set dur to 0
        set pos to 0
        set pid to ""
        set dbid to 0
        set fav to false
        set aa to ""
      end if
      return {hasTrack, isPlaying, isPaused, nm, ar, al, dur, pos, pid, dbid, vol, shuf, rep, fav, aa, (player state is stopped)}
    end tell
    """

    func poll(completion: @escaping (Result<MusicPlaybackState, MusicScriptError>) -> Void) {
        queue.async {
            if self.pollScript == nil {
                self.pollScript = NSAppleScript(source: Self.pollSource)
            }
            guard let script = self.pollScript else {
                completion(.failure(MusicScriptError(code: -1, message: "Не удалось скомпилировать AppleScript.")))
                return
            }
            var error: NSDictionary?
            let descriptor = script.executeAndReturnError(&error)
            if let error {
                completion(.failure(Self.mapError(error)))
                return
            }
            do {
                let state = try Self.parsePoll(descriptor)
                completion(.success(state))
            } catch let error as MusicScriptError {
                completion(.failure(error))
            } catch {
                completion(.failure(MusicScriptError(code: -1, message: error.localizedDescription)))
            }
        }
    }

    func run(_ source: String, completion: ((Result<Void, MusicScriptError>) -> Void)? = nil) {
        queue.async {
            guard let script = NSAppleScript(source: source) else {
                completion?(.failure(MusicScriptError(code: -1, message: "Не удалось скомпилировать AppleScript.")))
                return
            }
            var error: NSDictionary?
            _ = script.executeAndReturnError(&error)
            if let error {
                completion?(.failure(Self.mapError(error)))
            } else {
                completion?(.success(()))
            }
        }
    }

    private static func mapError(_ error: NSDictionary) -> MusicScriptError {
        let code = error["NSAppleScriptErrorNumber"] as? Int ?? -1
        let message = error["NSAppleScriptErrorMessage"] as? String ?? "Неизвестная ошибка Music."
        return MusicScriptError(code: code, message: message)
    }

    private static func parsePoll(_ descriptor: NSAppleEventDescriptor) throws -> MusicPlaybackState {
        func bool(_ index: Int) -> Bool {
            descriptor.atIndex(index)?.booleanValue ?? false
        }
        func text(_ index: Int) -> String {
            descriptor.atIndex(index)?.stringValue ?? ""
        }
        func number(_ index: Int) -> Double {
            descriptor.atIndex(index)?.doubleValue ?? 0
        }
        func integer(_ index: Int) -> Int {
            Int(descriptor.atIndex(index)?.int32Value ?? 0)
        }

        guard descriptor.numberOfItems >= 15 else {
            throw MusicScriptError(code: -1, message: "Music вернул неполное состояние плеера.")
        }

        return MusicPlaybackState(
            hasTrack: bool(1),
            isPlaying: bool(2),
            isPaused: bool(3),
            title: text(4),
            artist: text(5),
            album: text(6),
            duration: number(7),
            position: number(8),
            persistentID: text(9),
            databaseID: integer(10),
            volume: max(0, min(1, number(11) / 100.0)),
            shuffle: bool(12),
            repeatMode: text(13).lowercased(),
            favorited: bool(14),
            stopped: bool(16),
            albumArtist: text(15)
        )
    }
}

/// Transport seam: queue ownership and source switching belong to the coordinator.
@MainActor
protocol MusicPlaybackBackend: AnyObject {
    var onTrackEnded: ((UUID) -> Void)? { get set }
    var onExternalIntervention: ((UUID) -> Void)? { get set }
    func playTrack(_ track: MusicTrack, requestID: UUID) async throws
    func pauseForHandoff() async throws
    func releaseRequest()
    func toggle()
    func pause()
    func next()
    func previous()
    func seek(to position: TimeInterval)
    func setVolume(_ volume: Double)
    func toggleFavorite()
    func toggleShuffle()
    func cycleRepeat()
    func revealCurrentTrack()
}

@MainActor
final class MusicController: ObservableObject, MusicPlaybackBackend {
    @Published private(set) var state: MusicPlaybackState = .idle
    @Published private(set) var permissionDenied = false
    @Published private(set) var lastError: String?
    @Published private(set) var isCommandInFlight = false

    var onStateChange: ((MusicPlaybackState) -> Void)?

    private let runner = MusicScriptRunner()
    private var timer: Timer?
    var onTrackEnded: ((UUID) -> Void)?
    var onExternalIntervention: ((UUID) -> Void)?
    var onPlaySequence: (([MusicTrack], Bool) -> Void)?
    var libraryTrackIDs: [String: Int] = [:]
    private var requested: (id: UUID, track: MusicTrack)?
    private var generation = UUID()
    private var boundary = MusicTrackBoundary()
    private var requestedAt = ContinuousClock.now
    private var launchedHiddenByCadence = false
    private var userAllowedMusicWindow = false
    private var launchWaiters: [(Bool) -> Void] = []
    private var suppressedProcess: pid_t?
    private var hideObservers: [NSObjectProtocol] = []
    private var suppressionGeneration = UUID()
    private var pollInFlight = false
    private var started = false
    private var permissionBlockedUntil: Date?

    init() {
        state = .idle
    }

    deinit {
        timer?.invalidate()
        for observer in hideObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    func start() {
        if started {
            pollIfPossible()
            return
        }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollIfPossible()
            }
        }
        timer?.tolerance = 0.2
        pollIfPossible()
    }

    /// Retries after the user grants Automation in System Settings.
    func connectForPlayback(completion: @escaping (Bool) -> Void) {
        ensureMusicRunning { [weak self] running in
            if running { self?.requestAccess() }
            completion(running)
        }
    }

    func requestAccess() {
        permissionDenied = false
        permissionBlockedUntil = nil
        start()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        started = false
    }

    var isPlaying: Bool { state.isPlaying }

    private var isMusicRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
    }

    private func pollIfPossible() {
        if let permissionBlockedUntil, Date() < permissionBlockedUntil {
            return
        }
        guard !pollInFlight else { return }
        guard isMusicRunning else {
            if let request = requested { releaseRequest(); onExternalIntervention?(request.id) }
            if state != .idle {
                state = .idle
                onStateChange?(state)
            }
            return
        }
        pollInFlight = true
        let pollGeneration = generation
        runner.poll { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.pollInFlight = false
                guard pollGeneration == self.generation else { return }
                switch result {
                case .success(var state):
                    if let id = self.libraryTrackIDs[state.persistentID] { state.databaseID = id }
                    let prior = self.state
                    self.permissionDenied = false
                    self.permissionBlockedUntil = nil
                    self.lastError = nil
                    let changed = state != self.state
                    self.state = state
                    if let request = self.requested {
                        let same = request.track.persistentID.isEmpty
                            ? state.databaseID == request.track.id
                            : state.persistentID == request.track.persistentID
                        let visible = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
                            .contains { $0.isActive && !$0.isHidden }
                        if let event = self.boundary.poll(matches: same, hasTrack: state.hasTrack, playing: state.isPlaying,
                            paused: state.isPaused, stopped: state.stopped, position: state.position, duration: state.duration,
                            userActive: visible, startupExpired: self.requestedAt.duration(to: .now) > .seconds(3)) {
                            self.releaseRequest()
                            if event == .externalIntervention { self.onExternalIntervention?(request.id) }
                            else { self.onTrackEnded?(request.id) }
                        }
                    }
                    if changed || !prior.hasTrack {
                        self.onStateChange?(state)
                    }
                case let .failure(error):
                    if error.isNotAuthorized {
                        self.permissionDenied = true
                        self.permissionBlockedUntil = Date().addingTimeInterval(30)
                    }
                    if error.isNotRunning {
                        self.state = .idle
                        self.onStateChange?(self.state)
                    } else if !error.isNotAuthorized {
                        self.lastError = error.localizedDescription
                    }
                }
            }
        }
    }

    func refreshNow() {
        permissionBlockedUntil = nil
        pollIfPossible()
    }

    // MARK: - Playback commands

    func play(track: MusicTrack) { play(queue: [track]) }

    func play(queue tracks: [MusicTrack], shuffle: Bool? = nil) {
        onPlaySequence?(tracks, shuffle == true)
    }

    func releaseRequest() {
        generation = UUID()
        requested = nil
    }

    func playTrack(_ track: MusicTrack, requestID: UUID) async throws {
        releaseRequest()
        guard DebugSupport.fixtureDirectory == nil else { throw MusicLibraryError.musicNotRunning }
        let token = generation
        let running = await withCheckedContinuation { continuation in
            ensureMusicRunning { continuation.resume(returning: $0) }
        }
        guard token == generation, !Task.isCancelled else { throw CancellationError() }
        guard running else { throw MusicLibraryError.musicNotRunning }
        // Do not pass "with once": on macOS Music.app it silently no-ops for cloud Apple Music tracks.
        // MusicTrackBoundary + PlaybackCoordinator.pauseForHandoff() stop Music.app at track end.
        try await command("tell application \"Music\" to play (\(trackSelector(track)))")
        guard token == generation, !Task.isCancelled else { throw CancellationError() }
        generation = UUID() // discard polls submitted before play completed
        boundary = MusicTrackBoundary()
        requestedAt = .now
        requested = (requestID, track)
        start()
    }

    func pauseForHandoff() async throws {
        releaseRequest()
        guard DebugSupport.fixtureDirectory == nil, isMusicRunning else { return }
        try await command("""
        if application "Music" is running then
          tell application "Music" to pause
        end if
        """)
    }

    private func command(_ source: String) async throws {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                runner.run(source) { continuation.resume(with: $0.mapError { $0 as Error }) }
            }
        } catch let error as MusicScriptError {
            permissionDenied = error.isNotAuthorized
            lastError = error.localizedDescription
            throw error
        }
    }

    func reveal(track: MusicTrack) {
        allowMusicWindow()
        ensureMusicRunning { [weak self] running in
            guard let self, running else { return }
            self.run("""
            tell application "Music"
              activate
              try
                reveal (\(self.trackSelector(track)))
              end try
            end tell
            """)
        }
    }

    private func appleScriptLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    /// Prefer the stable persistent ID. A cached database ID can point at a
    /// different track after Music rebuilds its library.
    private func trackSelector(_ track: MusicTrack) -> String {
        if track.persistentID.isEmpty {
            return "first track of library playlist 1 whose database ID is \(track.id)"
        }
        return "first track of library playlist 1 whose persistent ID is \"\(appleScriptLiteral(track.persistentID))\""
    }

    func toggle() {
        ensureMusicRunning { [weak self] running in
            guard let self, running else { return }
            self.run("""
            tell application "Music"
              playpause
            end tell
            """)
            self.scheduleRefresh()
        }
    }

    func pause() {
        guard state.isPlaying else { return }
        runner.run("""
        tell application "Music"
          pause
        end tell
        """)
        scheduleRefresh()
    }

    func next() {
        runner.run("""
        tell application "Music"
          next track
        end tell
        """)
        scheduleRefresh()
    }

    func previous() {
        if state.position > 3.0 {
            seek(to: 0)
            return
        }
        runner.run("""
        tell application "Music"
          previous track
        end tell
        """)
        scheduleRefresh()
    }

    func seek(to position: TimeInterval) {
        let clamped = max(0, min(position, max(0, state.duration - 0.2)))
        runner.run("""
        tell application "Music"
          set player position to \(clamped)
        end tell
        """)
        var optimistic = state
        optimistic.position = clamped
        state = optimistic
        onStateChange?(state)
    }

    func setVolume(_ volume: Double) {
        let clamped = max(0, min(1, volume))
        var optimistic = state
        optimistic.volume = clamped
        state = optimistic
        onStateChange?(state)
        runner.run("""
        tell application "Music"
          set sound volume to \(Int((clamped * 100).rounded()))
        end tell
        """)
    }

    func toggleShuffle() {
        let nextValue = !state.shuffle
        var optimistic = state
        optimistic.shuffle = nextValue
        state = optimistic
        onStateChange?(state)
        runner.run("""
        tell application "Music"
          set shuffle enabled to \(nextValue ? "true" : "false")
        end tell
        """)
        scheduleRefresh()
    }

    func cycleRepeat() {
        let nextMode: String
        switch state.repeatMode {
        case "off": nextMode = "all"
        case "all": nextMode = "one"
        default: nextMode = "off"
        }
        runner.run("""
        tell application "Music"
          set song repeat to \(nextMode)
        end tell
        """)
        var optimistic = state
        optimistic.repeatMode = nextMode
        state = optimistic
        onStateChange?(state)
        scheduleRefresh(delay: 0.25)
    }

    func toggleFavorite() {
        guard state.hasTrack else { return }
        let nextValue = !state.favorited
        var optimistic = state
        optimistic.favorited = nextValue
        state = optimistic
        onStateChange?(state)
        runner.run("""
        tell application "Music"
          set favorited of current track to \(nextValue ? "true" : "false")
        end tell
        """)
        scheduleRefresh()
    }

    func revealCurrentTrack() {
        allowMusicWindow()
        runner.run("""
        tell application "Music"
          activate
          try
            reveal current track
          end try
        end tell
        """)
    }

    // MARK: - Helpers

    private func scheduleRefresh(delay: TimeInterval = 0.15) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.pollIfPossible()
        }
    }

    func allowMusicWindow() {
        userAllowedMusicWindow = true
        stopSuppression()
    }

    private func stopSuppression() {
        for observer in hideObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        hideObservers.removeAll()
        launchedHiddenByCadence = false
        suppressedProcess = nil
        suppressionGeneration = UUID()
    }

    private func beginSuppression() {
        stopSuppression()
        launchedHiddenByCadence = true
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            hideObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.launchedHiddenByCadence, !self.userAllowedMusicWindow,
                          let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.bundleIdentifier == "com.apple.Music",
                          self.suppressedProcess == nil || self.suppressedProcess == app.processIdentifier else { return }
                    self.suppressedProcess = app.processIdentifier
                    if !app.isHidden { app.hide() }
                }
            })
        }
    }

    private func ensureMusicRunning(completion: @escaping (Bool) -> Void) {
        if !launchWaiters.isEmpty {
            launchWaiters.append(completion)
            return
        }
        if isMusicRunning {
            completion(true)
            return
        }
        launchWaiters.append(completion)
        let url = URL(fileURLWithPath: "/System/Applications/Music.app")
        let configuration = NSWorkspace.OpenConfiguration()
        // An existing process took the early return: never attach suppression to it.
        if !userAllowedMusicWindow { beginSuppression() }
        let launchToken = suppressionGeneration
        configuration.activates = false
        configuration.hides = !userAllowedMusicWindow
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else {
                    completion(false)
                    return
                }
                let waiters = self.launchWaiters
                self.launchWaiters.removeAll()
                if let error {
                    self.stopSuppression()
                    self.lastError = error.localizedDescription
                    waiters.forEach { $0(false) }
                    return
                }
                self.permissionDenied = false
                if launchToken == self.suppressionGeneration, self.launchedHiddenByCadence {
                    self.suppressedProcess = app?.processIdentifier
                    if let app, !app.isHidden { app.hide() }
                    // Launch suppression is bounded; a later Dock click belongs to the user.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                        guard self?.suppressionGeneration == launchToken else { return }
                        self?.stopSuppression()
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    waiters.forEach { $0(app != nil) }
                }
            }
        }
    }

    private func run(_ source: String) {
        isCommandInFlight = true
        runner.run(source) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.isCommandInFlight = false
                switch result {
                case .success:
                    self.permissionDenied = false
                case let .failure(error):
                    if error.isNotAuthorized {
                        self.permissionDenied = true
                        self.permissionBlockedUntil = Date().addingTimeInterval(30)
                    } else {
                        self.lastError = error.localizedDescription
                    }
                }
            }
        }
    }
}
