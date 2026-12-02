import Foundation

/// A Music poll can briefly describe the *previous* track after play succeeds.
public struct MusicTrackBoundary: Sendable {
    public enum Event: Equatable { case ended, externalIntervention }
    private var observed = false
    private var nearEnd = false
    private var wasPlaying = false

    public init() {}

    public mutating func poll(matches: Bool, hasTrack: Bool, playing: Bool, paused: Bool,
                              stopped: Bool, position: Double, duration: Double,
                              userActive: Bool, startupExpired: Bool) -> Event? {
        if matches && playing {
            observed = true
            wasPlaying = true
            nearEnd = duration > 0 && position >= max(0, duration - 2)
            return nil
        }
        guard observed || startupExpired else { return nil }
        if stopped || (hasTrack && !matches) {
            if userActive && !nearEnd { return .externalIntervention }
            return .ended
        }
        if paused && wasPlaying && userActive { return .externalIntervention }
        wasPlaying = false
        return nil
    }
}
