import Foundation

public struct SideAPlan: Equatable, Sendable {
    public let tracks: [MusicTrack]
    public let budgetSeconds: TimeInterval
    public let gapSecondsPerTransition: TimeInterval
    public let departureDate: Date?
    public let currentTrackOverrunSeconds: TimeInterval?

    public init(
        tracks: [MusicTrack],
        budgetSeconds: TimeInterval,
        gapSecondsPerTransition: TimeInterval = 0,
        departureDate: Date? = nil,
        currentTrackOverrunSeconds: TimeInterval? = nil
    ) {
        self.tracks = tracks
        self.budgetSeconds = max(0, budgetSeconds)
        self.gapSecondsPerTransition = gapSecondsPerTransition
        self.departureDate = departureDate
        self.currentTrackOverrunSeconds = currentTrackOverrunSeconds
    }

    public var totalDuration: TimeInterval {
        guard !tracks.isEmpty else { return 0 }
        let raw = tracks.reduce(0.0) { $0 + max(0, $1.duration) }
        let transitions = Double(max(0, tracks.count - 1)) * gapSecondsPerTransition
        return max(0, raw + transitions)
    }

    public var remainingSlackSeconds: TimeInterval {
        max(0, budgetSeconds - totalDuration)
    }

    public var noWholeTrackFits: Bool {
        tracks.isEmpty && currentTrackOverrunSeconds == nil
    }
}

public enum SideAPlanner {
    /// Builds a sequence of whole, non-repeating tracks whose total playback duration
    /// strictly satisfies `totalDuration <= budgetSeconds`, minimizing unused slack.
    public static func plan(
        from libraryTracks: [MusicTrack],
        budgetSeconds: TimeInterval,
        departureDate: Date? = nil,
        gapSecondsPerTransition: TimeInterval = 0,
        onlyFavorites: Bool = false,
        excludingTrackIDs: Set<Int> = [],
        seed: UInt64 = 1
    ) -> SideAPlan {
        let safeBudget = max(0, budgetSeconds)
        let budgetInt = Int(floor(safeBudget))
        guard budgetInt >= 1 else {
            return SideAPlan(tracks: [], budgetSeconds: safeBudget, gapSecondsPerTransition: gapSecondsPerTransition, departureDate: departureDate)
        }

        // Filter eligible whole tracks with known positive duration and deduplicate by track ID.
        var seenIDs = excludingTrackIDs
        var eligible: [MusicTrack] = []
        eligible.reserveCapacity(libraryTracks.count)
        for track in libraryTracks {
            guard !track.isMissing, track.duration >= 1, !seenIDs.contains(track.id) else { continue }
            if onlyFavorites && !track.favorited { continue }
            if track.duration <= safeBudget {
                seenIDs.insert(track.id)
                eligible.append(track)
            }
        }

        guard !eligible.isEmpty else {
            return SideAPlan(tracks: [], budgetSeconds: safeBudget, gapSecondsPerTransition: gapSecondsPerTransition, departureDate: departureDate)
        }

        // Seeded shuffle so repeated builds offer fresh combinations while staying deterministic in tests.
        var rng = SplitMix64(seed: seed)
        for i in stride(from: eligible.count - 1, through: 1, by: -1) {
            let j = Int(rng.next() % UInt64(i + 1))
            if i != j { eligible.swapAt(i, j) }
        }

        // Select a balanced pool of up to 120 tracks spanning short, medium, and long durations for fast exact DP.
        let pool: [MusicTrack]
        if eligible.count <= 120 {
            pool = eligible
        } else {
            let sorted = eligible.sorted { $0.duration < $1.duration }
            var picked: [MusicTrack] = []
            picked.reserveCapacity(120)
            for idx in 0..<120 {
                let mapped = idx * (sorted.count - 1) / 119
                picked.append(sorted[mapped])
            }
            // Re-shuffle the balanced pool with the seed so order feels natural.
            for i in stride(from: picked.count - 1, through: 1, by: -1) {
                let j = Int(rng.next() % UInt64(i + 1))
                if i != j { picked.swapAt(i, j) }
            }
            pool = picked
        }

        // Account for inter-track gap/crossfade by adjusting each track's effective weight (+gap) and budget (+gap).
        let gapInt = Int(gapSecondsPerTransition.rounded())
        let effectiveCap = min(14_400, max(1, budgetInt + gapInt)) // cap DP table at 4 hours (14,400s) for instant runtime.

        // Standard 0/1 subset-sum DP storing parent index to reconstruct the exact whole-track sequence.
        var reachable = [Bool](repeating: false, count: effectiveCap + 1)
        var pickedTrackIdx = [Int](repeating: -1, count: effectiveCap + 1)
        var prevSum = [Int](repeating: -1, count: effectiveCap + 1)
        reachable[0] = true

        for (i, track) in pool.enumerated() {
            // Round track duration UP to integer seconds so we never silently exceed the budget by fractional seconds.
            let weight = max(1, Int(ceil(track.duration)) + gapInt)
            guard weight <= effectiveCap else { continue }
            var s = effectiveCap
            while s >= weight {
                if !reachable[s] && reachable[s - weight] {
                    reachable[s] = true
                    pickedTrackIdx[s] = i
                    prevSum[s] = s - weight
                }
                s -= 1
            }
            if reachable[effectiveCap] {
                break
            }
        }

        var bestSum = effectiveCap
        while bestSum > 0 && !reachable[bestSum] {
            bestSum -= 1
        }
        guard bestSum > 0 else {
            return SideAPlan(tracks: [], budgetSeconds: safeBudget, gapSecondsPerTransition: gapSecondsPerTransition, departureDate: departureDate)
        }

        var chosen: [MusicTrack] = []
        var cursor = bestSum
        while cursor > 0 {
            let idx = pickedTrackIdx[cursor]
            guard idx >= 0 else { break }
            chosen.append(pool[idx])
            cursor = prevSum[cursor]
        }

        // Verify strict upper bound with floating-point durations (in case negative crossfade/rounding edge occurs).
        while !chosen.isEmpty {
            let candidate = SideAPlan(
                tracks: chosen,
                budgetSeconds: safeBudget,
                gapSecondsPerTransition: gapSecondsPerTransition,
                departureDate: departureDate
            )
            if candidate.totalDuration <= safeBudget + 0.001 {
                return candidate
            }
            chosen.removeLast()
        }

        return SideAPlan(tracks: [], budgetSeconds: safeBudget, gapSecondsPerTransition: gapSecondsPerTransition, departureDate: departureDate)
    }

    /// Recalculates ONLY unplayed tracks relative to a fixed departure time after pause or skip.
    /// If even the currently playing track will finish past departure, reports `currentTrackOverrunSeconds`
    /// and leaves the choice to the listener instead of silently truncating.
    public static func replanRemaining(
        from libraryTracks: [MusicTrack],
        departureDate: Date,
        now: Date = Date(),
        currentTrackRemainingSeconds: TimeInterval,
        gapSecondsPerTransition: TimeInterval = 0,
        onlyFavorites: Bool = false,
        excludingTrackIDs: Set<Int> = [],
        seed: UInt64 = 1
    ) -> SideAPlan {
        let timeLeft = max(0, departureDate.timeIntervalSince(now))
        let currentRem = max(0, currentTrackRemainingSeconds)

        if currentRem > timeLeft + 0.5 {
            return SideAPlan(
                tracks: [],
                budgetSeconds: timeLeft,
                gapSecondsPerTransition: gapSecondsPerTransition,
                departureDate: departureDate,
                currentTrackOverrunSeconds: currentRem - timeLeft
            )
        }

        let remainingAfterCurrent = max(0, timeLeft - currentRem - max(0, gapSecondsPerTransition))
        return plan(
            from: libraryTracks,
            budgetSeconds: remainingAfterCurrent,
            departureDate: departureDate,
            gapSecondsPerTransition: gapSecondsPerTransition,
            onlyFavorites: onlyFavorites,
            excludingTrackIDs: excludingTrackIDs,
            seed: seed
        )
    }
}

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
