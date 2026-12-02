import CadenceCore
import SwiftUI

struct SideAView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var artwork: ArtworkStore

    @State private var targetMinutes: Int = 23
    @State private var onlyFavorites: Bool = false
    @State private var seed: UInt64 = UInt64(Date().timeIntervalSinceReferenceDate)
    @State private var activeDepartureDate: Date?
    @State private var playedTrackIDs: Set<Int> = []
    @State private var plan: SideAPlan?

    private let quickPresets = [15, 23, 30, 45, 60]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                if let plan {
                    summaryCard(plan)
                    if !plan.tracks.isEmpty {
                        trackList(plan)
                    }
                } else {
                    EmptyStateView(
                        systemImage: "timer",
                        title: L("Медиатека не загружена", "Library Not Loaded"),
                        message: L(
                            "Подключите Music.app, чтобы Cadence мог подобрать целые треки точно под время до выхода.",
                            "Connect Music.app so Cadence can build an exact whole-track sequence before you leave."
                        ),
                        actionTitle: L("Обновить медиатеку", "Refresh Library")
                    ) {
                        Task { await model.refreshLibrary() }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            rebuildPlan(resetDeparture: true)
        }
        .onChange(of: targetMinutes) { _, _ in
            rebuildPlan(resetDeparture: true)
        }
        .onChange(of: onlyFavorites) { _, _ in
            rebuildPlan(resetDeparture: true)
        }
        .onChange(of: model.library?.songs.count) { _, _ in
            rebuildPlan(resetDeparture: true)
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Сторона А на N минут", "Side A for N Minutes"))
                        .font(.system(size: 18, weight: .bold))
                    Text(L(
                        "Подбирает целые треки из вашей медиатеки так, чтобы музыка закончилась точно до выхода — без обрывов на полуслове.",
                        "Builds a sequence of whole tracks from your library that finishes before you leave — never cutting a song in half."
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                HStack(spacing: 6) {
                    Stepper(value: $targetMinutes, in: 3...180) {
                        Text(L("\(targetMinutes) мин", "\(targetMinutes) min"))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .frame(minWidth: 64, alignment: .trailing)
                    }
                    .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                ForEach(quickPresets, id: \.self) { mins in
                    let selected = targetMinutes == mins
                    Button {
                        targetMinutes = mins
                    } label: {
                        Text(L("\(mins) мин", "\(mins) min"))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(
                                selected ? Theme.musicAccent : Color.primary.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 18)

                Toggle(L("Только любимые", "Favorites only"), isOn: $onlyFavorites)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(.system(size: 12))

                Spacer()

                Button {
                    seed &+= 1
                    rebuildPlan(resetDeparture: true)
                } label: {
                    Label(L("Пересобрать", "Shuffle fit"), systemImage: "shuffle")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .controlSize(.small)
            }
        }
        .padding(16)
        .cardSurface()
    }

    private func summaryCard(_ plan: SideAPlan) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if let overrun = plan.currentTrackOverrunSeconds {
                    Label(
                        L(
                            "Текущий трек длиннее остатка до выхода на \(overrun.musicDurationText)",
                            "Current track exceeds departure time by \(overrun.musicDurationText)"
                        ),
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
                    Text(L(
                        "Дослушайте текущий трек или пропустите его, затем пересчитайте остаток.",
                        "Finish the current track or skip it, then recalculate remaining time."
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                } else if plan.noWholeTrackFits {
                    Text(L("Ни один целый трек не помещается в \(targetMinutes) мин", "No whole track fits within \(targetMinutes) min"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(L(
                        "Увеличьте время или отключите фильтр «Только любимые» — Cadence не обрезает концовки треков.",
                        "Increase the time or turn off Favorites only — Cadence never trims track endings."
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                } else {
                    Text(summaryHeadline(plan))
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                    if let departure = plan.departureDate {
                        Text(L(
                            "Выход в \(formatClock(departure)) · музыка завершится в \(formatClock(Date().addingTimeInterval(plan.totalDuration)))",
                            "Departure at \(formatClock(departure)) · music ends at \(formatClock(Date().addingTimeInterval(plan.totalDuration)))"
                        ))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 10)

            if activeDepartureDate != nil, playback.snapshot?.source == .music {
                Button(L("Пересчитать остаток", "Recalculate")) {
                    replanForCurrentPlayback()
                }
                .controlSize(.small)
                .help(L(
                    "Пересчитать только ещё не начатые треки после паузы или пропуска",
                    "Recalculate only unplayed tracks after a pause or skip"
                ))
            }

            if !plan.tracks.isEmpty {
                PillButton(
                    title: L("Слушать подборку", "Play Side A"),
                    systemImage: "play.fill",
                    accent: Theme.musicAccent
                ) {
                    activeDepartureDate = Date().addingTimeInterval(TimeInterval(targetMinutes * 60))
                    playedTrackIDs = []
                    model.play(tracks: plan.tracks, shuffle: false, context: L("Сторона А", "Side A"))
                }
            }
        }
        .padding(14)
        .cardSurface()
    }

    private func trackList(_ plan: SideAPlan) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(plan.tracks.enumerated()), id: \.element.id) { index, track in
                let endOffset = plan.tracks.prefix(index + 1).reduce(0.0) { $0 + $1.duration }
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, alignment: .trailing)

                    ArtworkImage(
                        image: artwork.cachedImage(for: track.artworkKey),
                        seed: track.artworkKey,
                        size: 36,
                        cornerRadius: 6
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Text("\(track.displayArtist) · \(track.displayAlbum)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Text("+\(endOffset.musicDurationText)")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(width: 52, alignment: .trailing)

                    Text(track.duration.musicDurationText)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    let remaining = Array(plan.tracks.dropFirst(index))
                    model.play(tracks: remaining, shuffle: false, context: L("Сторона А", "Side A"))
                }
                if index + 1 < plan.tracks.count {
                    Divider().padding(.leading, 48)
                }
            }
        }
        .cardSurface()
    }

    private func rebuildPlan(resetDeparture: Bool) {
        guard let songs = model.library?.songs else {
            plan = nil
            return
        }
        let budget = TimeInterval(targetMinutes * 60)
        let departure = resetDeparture ? Date().addingTimeInterval(budget) : (activeDepartureDate ?? Date().addingTimeInterval(budget))
        if resetDeparture {
            activeDepartureDate = nil
            playedTrackIDs = []
        }
        plan = SideAPlanner.plan(
            from: songs,
            budgetSeconds: budget,
            departureDate: departure,
            onlyFavorites: onlyFavorites,
            seed: seed
        )
    }

    private func replanForCurrentPlayback() {
        guard let songs = model.library?.songs, let departure = activeDepartureDate else {
            rebuildPlan(resetDeparture: true)
            return
        }
        let snap = playback.snapshot
        let currentRem = max(0, (snap?.duration ?? 0) - (snap?.position ?? 0))
        if let currentDBID = model.music.state.databaseID as Int?, currentDBID > 0 {
            playedTrackIDs.insert(currentDBID)
        }
        seed &+= 1
        plan = SideAPlanner.replanRemaining(
            from: songs,
            departureDate: departure,
            now: Date(),
            currentTrackRemainingSeconds: currentRem,
            onlyFavorites: onlyFavorites,
            excludingTrackIDs: playedTrackIDs,
            seed: seed
        )
        if let tracks = plan?.tracks, !tracks.isEmpty {
            model.showToast(L(
                "Пересчитано: \(RU.tracks(tracks.count)) до \(formatClock(departure))",
                "Recalculated: \(RU.tracks(tracks.count)) until \(formatClock(departure))"
            ))
        }
    }

    private func summaryHeadline(_ plan: SideAPlan) -> String {
        let countText = RU.tracks(plan.tracks.count)
        let total = plan.totalDuration.musicDurationText
        let slack = plan.remainingSlackSeconds.musicDurationText
        return L(
            "\(countText) · \(total) · запас \(slack)",
            "\(countText) · \(total) · \(slack) spare"
        )
    }

    private func formatClock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
