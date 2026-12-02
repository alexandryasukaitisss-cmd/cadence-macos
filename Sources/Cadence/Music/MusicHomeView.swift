import CadenceCore
import SwiftUI

struct MusicHomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                Text(greeting).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                let entries = quickEntries
                if !entries.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        quickGrid(entries, columns: 4).frame(minWidth: 650)
                        quickGrid(entries, columns: 2)
                    }
                }
                let continuing = model.podcastSnapshot.episodes.filter {
                    !$0.isPlayed && $0.playhead > 5 && !$0.isSubscriberOnly && ($0.audioURL != nil || $0.localFileURL != nil)
                }.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
                if !continuing.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Продолжить подкасты", "Continue listening")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(continuing.prefix(8)) { episode in resumeCard(episode) }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle(title: L("Ваши подкасты", "Your podcasts"), actionTitle: L("Все подкасты", "All podcasts")) {
                        model.selectMusic(.podcasts)
                    }
                    let shows = model.podcastSnapshot.shows.filter(\.isSubscribed)
                    if shows.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack { addPrompt; Spacer(); PodcastActionsView(showsRefresh: false) }
                            VStack(alignment: .leading, spacing: 8) { addPrompt; PodcastActionsView(showsRefresh: false) }
                        }.padding(12).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(shows) { show in
                                    Button { model.selectMusic(.podcastShow(show.id)) } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ShellCover(entry: .show(show), size: 112)
                                            Text(show.title).fontWeight(.semibold).lineLimit(2)
                                            Text(show.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }.frame(width: 112, alignment: .leading)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.vertical, 2)
                        }
                    }
                }
                if let library = model.library {
                    if !library.recentlyAddedAlbums.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(title: L("Недавно добавленные альбомы", "Recently added albums"),
                                         actionTitle: L("Все альбомы", "All albums")) { model.selectMusic(.albums) }
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 16) {
                                    ForEach(library.recentlyAddedAlbums.prefix(12)) { AlbumCard(album: $0) }
                                }
                            }
                        }
                    }
                    shelf(L("Часто играет", "Frequently played"), tracks: Array(library.frequentlyPlayed.prefix(6)))
                    shelf(L("Любимые песни", "Favorite songs"), tracks: Array(library.favoriteTracks.prefix(6)))
                    if library.songs.isEmpty { emptyMusic }
                } else if model.libraryStatus == .loading {
                    ProgressView(L("Читаем медиатеку…", "Reading your music library…"))
                } else { emptyMusic }
            }
            .padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var addPrompt: some View {
        Text(L("Подпишитесь по RSS или импортируйте подписки.", "Add an RSS feed or import your subscriptions."))
            .font(.callout).foregroundStyle(.secondary)
    }
    private var emptyMusic: some View {
        HStack {
            Text(L("В медиатеке нет песен.", "No songs in your library.")).foregroundStyle(.secondary)
            Spacer()
            Button(L("Обновить", "Refresh")) { Task { await model.refreshLibrary() } }.disabled(model.isRefreshingLibrary)
        }
    }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return L("Доброе утро", "Good morning")
        case 12..<18: return L("Добрый день", "Good afternoon")
        default: return L("Добрый вечер", "Good evening")
        }
    }

    private var quickEntries: [ShellEntry] {
        let shows = model.podcastSnapshot.shows.filter(\.isSubscribed).sorted { $0.isPinned && !$1.isPinned }.map(ShellEntry.show)
        let libraryPlaylists = model.library?.userPlaylists ?? []
        let pinned = libraryPlaylists.first(where: \.isFavoriteSongs) ?? model.library?.generatedFavorites
        let playlists = libraryPlaylists.lazy.filter { !$0.isFavoriteSongs }.prefix(8).map(ShellEntry.playlist)
        let albums = model.library?.recentlyAddedAlbums.prefix(8).map(ShellEntry.album) ?? []
        let artists = model.library?.artists.prefix(8).map(ShellEntry.artist) ?? []
        let sources: [[ShellEntry]] = [shows, albums, Array(playlists), artists]
        var result: [ShellEntry] = pinned.map { [.playlist($0)] } ?? []
        for index in 0..<8 {
            for source in sources where index < source.count {
                result.append(source[index])
                if result.count == 8 { return result }
            }
        }
        return result
    }

    private func quickGrid(_ entries: [ShellEntry], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(entries) { entry in QuickTile(entry: entry) }
        }
    }

    private func resumeCard(_ episode: PodcastEpisode) -> some View {
        Button { model.playEpisode(episode) } label: {
            HStack(spacing: 10) {
                PodcastArt(url: episode.artworkURL, seed: episode.id, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title).fontWeight(.semibold).lineLimit(1)
                    Text(episode.showTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if episode.duration > 0 {
                        ProgressView(value: min(1, episode.playhead / episode.duration)).progressViewStyle(.linear)
                        let remaining = Int(ceil(max(0, episode.duration - episode.playhead) / 60))
                        Text(L("Осталось \(remaining) мин", "\(remaining) min left")).font(.caption2).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").accessibilityHidden(true)
            }.padding(9).frame(width: 260).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityLabel(L("Продолжить: \(episode.title)", "Resume \(episode.title)"))
    }

    @ViewBuilder private func shelf(_ title: String, tracks: [MusicTrack]) -> some View {
        if !tracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: title, actionTitle: L("Все песни", "All songs")) { model.selectMusic(.songs) }
                TrackList(tracks: tracks, showAlbum: false, contextTitle: title)
            }
        }
    }
}

private struct QuickTile: View {
    let entry: ShellEntry
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlaybackCoordinator
    @State private var hovered = false

    var body: some View {
        let playing = entry.current(in: player) && player.snapshot?.isPlaying == true
        Button { model.selectMusic(entry.destination) } label: {
            HStack(spacing: 8) {
                ShellCover(entry: entry, size: 56)
                Text(entry.title).fontWeight(.semibold).lineLimit(2)
                    .padding(.trailing, hovered ? 27 : 0)
                Spacer(minLength: 4)
            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 56)
            .background(.primary.opacity(hovered ? 0.11 : 0.065), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            Button {
                if entry.current(in: player) { model.togglePlayPause() } else { entry.play(model) }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .foregroundStyle(.white).frame(width: 26, height: 26)
                    .background(Color.accentColor, in: Circle())
            }.buttonStyle(.plain).padding(.trailing, 5).opacity(hovered ? 1 : 0)
            .accessibilityLabel(playing ? L("Приостановить", "Pause") : L("Воспроизвести", "Play"))
        }
        .onHover { hovered = $0 }
        .contextMenu { Button(L("Воспроизвести", "Play")) { entry.play(model) } }
    }
}
