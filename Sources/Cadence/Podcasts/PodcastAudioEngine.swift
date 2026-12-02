import AVFoundation
import CadenceCore
import Combine
import Foundation

@MainActor
final class PodcastAudioEngine: ObservableObject {
    var onStateChange: ((UUID, PodcastEpisode, Double, Double, Bool, Double) -> Void)?
    var onProgressSaved: ((String, Double, Double, Bool) -> Void)?
    var onEpisodeEnded: ((UUID) -> Void)?
    var onError: ((UUID, Error) -> Void)?

    private let store: NativePodcastStore
    private let player = AVPlayer()
    private var request: UUID?
    private var episode: PodcastEpisode?
    private var itemObservation: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var timer: Any?
    private var pendingSave: Task<Void, Error>?
    private var lastSave = ContinuousClock.now
    private var wantsPlay = false
    private var ready = false
    private var seeking: UUID?
    private var requestedPosition: Double?
    private var rate: Float = 1
    private var exactResume = false

    init(store: NativePodcastStore) {
        self.store = store
        player.actionAtItemEnd = .pause
    }

    deinit {
        itemObservation?.invalidate()
        notifications.forEach(NotificationCenter.default.removeObserver)
        if let timer { player.removeTimeObserver(timer) }
    }

    func play(_ episode: PodcastEpisode, requestID: UUID, exactResume: Bool = false) throws {
        stop()
        guard !episode.isSubscriberOnly else { throw PlaybackError.subscriberOnly }
        let url: URL
        if let local = episode.localFileURL, local.isFileURL,
           (try? local.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
           FileManager.default.isReadableFile(atPath: local.path) {
            url = local
        } else if let remote = episode.audioURL, ["http", "https"].contains(remote.scheme?.lowercased()),
                  let host = remote.host?.lowercased(), host != "play.itunes.apple.com" {
            url = remote
        } else {
            throw PlaybackError.noAudio
        }

        self.exactResume = exactResume
        self.episode = episode
        request = requestID
        wantsPlay = true
        ready = false
        lastSave = .now
        let item = AVPlayerItem(url: url)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.request == requestID, self.player.currentItem === item else { return }
                switch item.status {
                case .readyToPlay: self.didBecomeReady()
                case .failed: self.fail(item.error ?? PlaybackError.unavailable, requestID)
                default: break
                }
            }
        }
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended(requestID) }
        })
        notifications.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.fail(error ?? PlaybackError.unavailable, requestID) }
        })
        timer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.request == requestID, self.ready, self.seeking == nil else { return }
                self.emit()
                if self.wantsPlay, self.lastSave.duration(to: .now) >= .seconds(5) {
                    self.save()
                }
            }
        }
        player.replaceCurrentItem(with: item)
        emit()
    }

    private func didBecomeReady() {
        guard !ready, let episode else { return }
        ready = true
        if let requestedPosition {
            seek(to: requestedPosition)
        } else if exactResume && episode.playhead > 0
                    || (episode.playhead > 2 && (duration == 0 || episode.playhead < duration - 10)) {
            seek(to: episode.playhead)
        } else {
            if wantsPlay { player.playImmediately(atRate: rate) }
            emit()
        }
    }

    var activeEpisodeID: String? { episode?.id }

    func pause() {
        wantsPlay = false
        player.pause()
        save()
        emit()
    }

    func resume() {
        guard request != nil else { return }
        wantsPlay = true
        if ready && seeking == nil { player.playImmediately(atRate: rate) }
        emit()
    }

    func seek(to seconds: Double) {
        guard let request, seconds.isFinite else { return }
        let target = max(0, duration > 0 ? min(duration, seconds) : seconds)
        requestedPosition = target
        guard ready else { return }
        let token = UUID()
        seeking = token
        player.pause()
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] completed in
            Task { @MainActor in
                guard let self, self.request == request, self.seeking == token else { return }
                self.seeking = nil
                self.requestedPosition = nil
                guard completed else {
                    self.fail(PlaybackError.seekFailed, request)
                    return
                }
                self.save()
                if self.wantsPlay { self.player.playImmediately(atRate: self.rate) }
                self.emit()
            }
        }
    }

    func skipBackward() { seek(to: position - 15) }
    func skipForward() { seek(to: position + 30) }

    func setRate(_ value: Double) {
        guard [0.75, 1, 1.25, 1.5, 1.75, 2].contains(value) else { return }
        rate = Float(value)
        if ready, wantsPlay, seeking == nil { player.playImmediately(atRate: rate) }
        emit()
    }

    func setVolume(_ value: Double) {
        guard value.isFinite else { return }
        player.volume = Float(min(1, max(0, value)))
        emit()
    }

    func stop() {
        player.pause()
        save()
        detach()
    }

    func flushProgress() async throws {
        try await pendingSave?.value
    }

    private func fail(_ error: Error, _ id: UUID) {
        guard id == request else { return }
        stop()
        onError?(id, error)
    }

    private func ended(_ id: UUID) {
        guard id == request, seeking == nil else { return }
        wantsPlay = false
        save(played: true)
        emit()
        detach()
        onEpisodeEnded?(id)
    }

    private func detach() {
        request = nil
        episode = nil
        ready = false
        wantsPlay = false
        seeking = nil
        requestedPosition = nil
        itemObservation?.invalidate()
        itemObservation = nil
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
        if let timer { player.removeTimeObserver(timer) }
        timer = nil
        player.replaceCurrentItem(with: nil)
    }

    private var duration: Double {
        let measured = player.currentItem?.duration.seconds ?? 0
        return measured.isFinite && measured > 0 ? measured : max(0, episode?.duration ?? 0)
    }

    private var position: Double {
        if let requestedPosition { return requestedPosition }
        guard ready else { return episode?.playhead ?? 0 }
        let measured = player.currentTime().seconds
        return measured.isFinite ? max(0, measured) : episode?.playhead ?? 0
    }

    private func emit() {
        guard let request, let episode else { return }
        onStateChange?(request, episode, position, duration, player.timeControlStatus == .playing, Double(player.volume))
    }

    private func save(played: Bool = false) {
        // A stopped loading item reports zero even when an episode has a saved playhead.
        guard ready, let request, let episode else { return }
        let duration = self.duration
        let position = played && duration > 0 ? duration : self.position
        let previous = pendingSave
        lastSave = .now
        pendingSave = Task { [weak self, store] in
            // Serialize snapshots in capture order, including stop during a handoff.
            _ = await previous?.result
            do {
                try await store.updateProgress(episodeID: episode.id, position: position, duration: duration, isPlayed: played)
                self?.onProgressSaved?(episode.id, position, duration, played)
            } catch {
                if self?.request == request { self?.onError?(request, error) }
                throw error
            }
        }
    }

    private enum PlaybackError: LocalizedError {
        case noAudio, subscriberOnly, unavailable, seekFailed
        var errorDescription: String? {
            switch self {
            case .noAudio: return "Episode has no playable audio."
            case .subscriberOnly: return "Open this subscriber episode in Apple Podcasts."
            case .unavailable: return "Episode playback failed."
            case .seekFailed: return "Could not seek to the requested position."
            }
        }
    }
}
