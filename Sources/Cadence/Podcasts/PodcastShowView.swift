import AppKit
import CadenceCore
import SwiftUI

struct PodcastEpisodeRow: View {
    let episode: PodcastEpisode
    var showContext = false
    var showsMarkUnplayed = false
    @EnvironmentObject private var model: AppModel

    private var playable: Bool { !episode.isSubscriberOnly && (episode.audioURL != nil || episode.localFileURL != nil) }
    private var remaining: TimeInterval { max(0, episode.duration - episode.playhead) }

    var body: some View {
        HStack(spacing: 12) {
            PodcastArt(url: episode.artworkURL, seed: episode.showID, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.headline).lineLimit(2)
                if showContext {
                    Text(episode.showTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if episode.isPlayed, let listened = episode.lastPlayedAt {
                        Text(L("Прослушано: ", "Listened: ") + listened.formatted(date: .abbreviated, time: .omitted))
                    } else if let date = episode.publishedAt { Text(date, style: .date) }
                    if episode.duration > 0 { Text(episode.duration.musicDurationText) }
                    if episode.isPlayed && episode.lastPlayedAt == nil {
                        Label(L("Прослушано", "Played"), systemImage: "checkmark")
                    } else if !episode.isPlayed && episode.playhead > 0 && remaining > 0 {
                        Text(L("Осталось ", "Remaining: ") + remaining.musicDurationText)
                    }
                }
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if !episode.isPlayed && episode.playhead > 0 && episode.duration > 0 {
                    ProgressView(value: min(1, episode.playhead / episode.duration))
                        .frame(maxWidth: 140).tint(Theme.podcastAccent)
                        .accessibilityLabel(L("Прослушано", "Progress"))
                }
            }
            Spacer(minLength: 4)
            if episode.isSubscriberOnly {
                VStack(alignment: .trailing, spacing: 4) {
                    Label(L("Apple Podcasts+", "Apple Podcasts+"), systemImage: "lock.fill")
                        .font(.caption.bold()).foregroundStyle(Theme.podcastAccent)
                        .accessibilityLabel(L("Только по подписке Apple Podcasts+", "Apple Podcasts+ subscribers only"))
                    if let url = episode.applePodcastsURL {
                        Button { model.openInApplePodcasts(url) } label: {
                            Label(L("Открыть в Apple Podcasts", "Open in Apple Podcasts"), systemImage: "arrow.up.right.square")
                                .font(.caption)
                        }.buttonStyle(.borderless)
                    }
                }
            } else if playable {
                Button { model.playEpisode(episode) } label: { Image(systemName: episode.isPlayed ? "arrow.counterclockwise" : "play.fill") }
                    .accessibilityLabel(playLabel + ": " + episode.title)
                    .help(playLabel)
            } else {
                Text(L("Нет аудио", "Audio unavailable")).font(.caption).foregroundStyle(.secondary)
            }
            if showsMarkUnplayed && episode.isPlayed {
                Button { model.markEpisodePlayed(episode, isPlayed: false) } label: {
                    Image(systemName: "circle")
                }
                .disabled(model.isUpdatingPodcasts)
                .accessibilityLabel(L("Отметить непрослушанным: ", "Mark unplayed: ") + episode.title)
                .help(L("Отметить непрослушанным", "Mark unplayed"))
            }
            Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("Действия с выпуском: ", "Episode actions: ") + episode.title)
        }
        .padding(.horizontal, 10).padding(.vertical, 8).cardSurface()
        .contextMenu { actions }
    }

    private var playLabel: String {
        if episode.isPlayed { return L("Слушать снова", "Replay") }
        return episode.playhead > 5 ? L("Продолжить слушать", "Resume listening") : L("Играть", "Play")
    }

    @ViewBuilder private var actions: some View {
        if playable {
            Button(playLabel) { model.playEpisode(episode) }
            Button(L("Играть следующим", "Play Next")) { model.playEpisodeNext(episode) }
            Button(L("Добавить в очередь", "Add to Queue")) { model.enqueueEpisode(episode) }
            Divider()
        }
        Button(episode.isPlayed ? L("Отметить непрослушанным", "Mark Unplayed") : L("Отметить прослушанным", "Mark Played")) {
            model.markEpisodePlayed(episode, isPlayed: !episode.isPlayed)
        }
        if episode.isSubscriberOnly, let url = episode.applePodcastsURL {
            Button(L("Открыть в Apple Podcasts", "Open in Apple Podcasts")) { model.openInApplePodcasts(url) }
        }
    }
}

struct PodcastShowView: View {
    let show: PodcastShow
    @EnvironmentObject private var model: AppModel
    @State private var expanded = false
    private enum Filter { case unplayed, all, played }
    @State private var filter: Filter = .all

    var body: some View {
        let current = model.podcastSnapshot.shows.first { $0.id == show.id } ?? show
        let allEpisodes = model.podcastSnapshot.episodes.filter { $0.showID == current.id }
        let episodes = allEpisodes.filter { filter == .all || $0.isPlayed == (filter == .played) }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Button { model.selectMusic(.podcasts) } label: {
                    Label(L("Подкасты", "Podcasts"), systemImage: "chevron.left")
                }.buttonStyle(.borderless)
                HStack(alignment: .top, spacing: 20) {
                    PodcastArt(url: current.artworkURL, seed: current.id, size: 148)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(current.title).font(.largeTitle.bold())
                        if !current.author.isEmpty { Text(current.author).font(.headline).foregroundStyle(.secondary) }
                        if !current.summary.isEmpty {
                            Text(current.summary).lineLimit(expanded ? nil : 3)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(expanded ? L("Свернуть", "Show less") : L("Подробнее", "Show more")) { expanded.toggle() }
                                .buttonStyle(.borderless)
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    if current.isSubscribed {
                        Button(L("Отписаться", "Unsubscribe")) { model.unsubscribePodcast(showID: current.id) }
                        Button { model.refreshPodcast(showID: current.id) } label: {
                            Label(L("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                        }.disabled(current.feedURL == nil)
                    } else if let url = current.feedURL {
                        Button(L("Подписаться", "Subscribe")) { model.subscribePodcast(feedURL: url) }
                    }
                    Button(current.isPinned ? L("Открепить", "Unpin") : L("Закрепить", "Pin")) {
                        model.togglePinPodcast(showID: current.id)
                    }
                }.disabled(model.isUpdatingPodcasts)
                Text(L("Выпуски", "Episodes")).font(.title2.bold())
                Picker(L("Фильтр выпусков", "Filter episodes"), selection: $filter) {
                    Text(L("Непрослушанные", "Unplayed")).tag(Filter.unplayed)
                    Text(L("Все", "All")).tag(Filter.all)
                    Text(L("Прослушанные", "Played")).tag(Filter.played)
                }.pickerStyle(.segmented).labelsHidden()
                .accessibilityLabel(L("Фильтр выпусков", "Filter episodes"))
                if episodes.isEmpty {
                    Text(filter == .played ? L("Прослушанных выпусков нет.", "No played episodes.") : filter == .unplayed ? L("Непрослушанных выпусков нет.", "No unplayed episodes.") :
                            L("Выпусков пока нет.", "No episodes yet.")).foregroundStyle(.secondary)
                }
                ForEach(episodes) { PodcastEpisodeRow(episode: $0) }
            }.padding(24)
        }
        .onChange(of: show.id, initial: true) { _, _ in
            expanded = false
            filter = allEpisodes.contains { !$0.isPlayed } ? .unplayed : .all
        }
    }
}
