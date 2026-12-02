import AppKit
import CadenceCore
import SwiftUI

struct PodcastEpisodeRow: View {
    let episode: PodcastEpisode
    @EnvironmentObject private var model: AppModel

    private var playable: Bool { !episode.isSubscriberOnly && (episode.audioURL != nil || episode.localFileURL != nil) }
    private var remaining: TimeInterval { max(0, episode.duration - episode.playhead) }

    var body: some View {
        HStack(spacing: 12) {
            PodcastArt(url: episode.artworkURL, seed: episode.showID, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.headline).lineLimit(2)
                HStack(spacing: 6) {
                    if let date = episode.publishedAt { Text(date, style: .date) }
                    if episode.duration > 0 { Text(episode.duration.musicDurationText) }
                    if episode.isPlayed {
                        Label(L("Прослушано", "Played"), systemImage: "checkmark")
                    } else if episode.playhead > 0 && remaining > 0 {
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
                Button { model.playEpisode(episode) } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel(L("Играть: ", "Play: ") + episode.title)
                    .help(L("Играть", "Play"))
            } else {
                Text(L("Нет аудио", "Audio unavailable")).font(.caption).foregroundStyle(.secondary)
            }
            Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("Действия с выпуском: ", "Episode actions: ") + episode.title)
        }
        .padding(.horizontal, 10).padding(.vertical, 8).cardSurface()
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        if playable {
            Button(L("Играть", "Play")) { model.playEpisode(episode) }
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
    @State private var unplayed = false

    var body: some View {
        let current = model.podcastSnapshot.shows.first { $0.id == show.id } ?? show
        let episodes = model.podcastSnapshot.episodes.filter { $0.showID == current.id && (!unplayed || !$0.isPlayed) }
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
                        Button(current.isPinned ? L("Открепить", "Unpin") : L("Закрепить", "Pin")) {
                            model.togglePinPodcast(showID: current.id)
                        }
                        Button { model.refreshPodcast(showID: current.id) } label: {
                            Label(L("Обновить", "Refresh"), systemImage: "arrow.clockwise")
                        }.disabled(current.feedURL == nil)
                    } else if let url = current.feedURL {
                        Button(L("Подписаться", "Subscribe")) { model.subscribePodcast(feedURL: url) }
                    }
                }.disabled(model.isUpdatingPodcasts)
                HStack {
                    Text(L("Выпуски", "Episodes")).font(.title2.bold())
                    Spacer()
                    Picker(L("Фильтр выпусков", "Filter episodes"), selection: $unplayed) {
                        Text(L("Все", "All")).tag(false)
                        Text(L("Непрослушанные", "Unplayed")).tag(true)
                    }.pickerStyle(.segmented).fixedSize()
                }
                if episodes.isEmpty {
                    Text(unplayed ? L("Непрослушанных выпусков нет.", "No unplayed episodes.") :
                            L("Выпусков пока нет.", "No episodes yet.")).foregroundStyle(.secondary)
                }
                ForEach(episodes) { PodcastEpisodeRow(episode: $0) }
            }.padding(24)
        }
        .onChange(of: show.id) { _, _ in expanded = false; unplayed = false }
    }
}
