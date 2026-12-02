import CadenceCore
import SwiftUI

struct SpotifastSidebarView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filterText = ""
    @State private var showFilter = false
    @State private var sortByTitle = false
    @State private var visibleEntries: [ShellEntry] = []

    private struct ListRevision: Equatable {
        let fetchedAt: Date?
        let shows: [PodcastShow]
        let filter: SidebarLibraryFilter
        let text: String
        let sortByTitle: Bool
    }
    @FocusState private var filterFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) {
                navigation(.home, "house", L("Главная", "Home"))
                navigation(.search, "magnifyingglass", L("Поиск", "Search"))
                navigation(.podcasts, "mic.fill", L("Подкасты", "Podcasts"), badge: playableUnplayed)
                navigation(.sideA, "record.circle", L("Сторона А", "Side A"))
            }.padding(10)
            Divider()
            HStack(spacing: 6) {
                Text(L("Медиатека", "Library")).font(.headline)
                Spacer()
                Button {
                    showFilter.toggle()
                    if !showFilter { filterText = "" } else { filterFocused = true }
                } label: { Image(systemName: "line.3.horizontal.decrease").frame(width: 24, height: 24) }
                .buttonStyle(.plain).help(L("Фильтр по названию", "Filter by name"))
                .accessibilityLabel(L("Фильтр по названию", "Filter by name"))
                Menu {
                    Picker(L("Порядок", "Sort order"), selection: $sortByTitle) {
                        Text(L("Недавние", "Recent")).tag(false)
                        Text(L("По названию", "Title")).tag(true)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 22, height: 24) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("Порядок", "Sort order")).help(L("Порядок", "Sort order"))
            }.padding(.horizontal, 14).padding(.top, 8)
            if showFilter {
                TextField(L("Фильтр медиатеки", "Filter library"), text: $filterText)
                    .focused($filterFocused).textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12).padding(.top, 4)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible())], spacing: 4) {
                ForEach([SidebarLibraryFilter.playlists, .albums, .artists, .podcasts], id: \.self) { filter in
                    let selected = model.sidebarFilter == filter
                    Button {
                        model.sidebarFilter = selected ? .all : filter
                        guard !selected else { return }
                        switch filter {
                        case .podcasts: model.selectMusic(.podcasts)
                        case .albums: model.selectMusic(.albums)
                        case .artists: model.selectMusic(.artists)
                        case .playlists: model.selectMusic(.playlists)
                        case .all: break
                        }
                    } label: {
                        Text(chipTitle(filter)).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.055),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(selected ? L("Снять фильтр", "Show all categories") : L("Выбрать категорию", "Filter by category"))
                }
            }.padding(.horizontal, 10).padding(.vertical, 8)
            ScrollView {
                LazyVStack(spacing: 1) {
                    if visibleEntries.isEmpty {
                        Text(filterText.isEmpty ? L("Здесь пока пусто", "Nothing here yet") : L("Нет совпадений", "No matches"))
                            .font(.callout).foregroundStyle(.secondary).padding(.top, 14)
                    }
                    ForEach(visibleEntries) { entry in SidebarEntryRow(entry: entry) }
                }.padding(.horizontal, 6)
            }
            Divider()
            HStack {
                let songs = model.library?.songs.count ?? 0
                let shows = model.podcastSnapshot.visibleShows.count
                Text(L("Песни: \(songs) · Шоу: \(shows)", "Songs: \(songs) · Shows: \(shows)"))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if model.isRefreshingLibrary { ProgressView().controlSize(.small) }
                else {
                    Button { Task { await model.refreshLibrary() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).help(L("Обновить медиатеку", "Refresh library"))
                        .accessibilityLabel(L("Обновить медиатеку", "Refresh library"))
                }
            }.padding(.horizontal, 14).frame(height: 38)
        }
        .background(.bar)
        // Playhead updates change episodes, not the sidebar. Only rebuild/sort
        // the potentially large library when a visible input actually changes.
        .onChange(of: ListRevision(fetchedAt: model.library?.snapshot.fetchedAt,
                                   shows: model.podcastSnapshot.visibleShows, filter: model.sidebarFilter,
                                   text: filterText, sortByTitle: sortByTitle), initial: true) { _, _ in
            visibleEntries = entries()
        }
    }

    private var playableUnplayed: Int {
        model.podcastSnapshot.episodes.filter {
            !$0.isPlayed && !$0.isSubscriberOnly && ($0.audioURL != nil ||
                $0.localFileURL.map { FileManager.default.isReadableFile(atPath: $0.path) } == true)
        }.count
    }

    private func navigation(_ destination: MusicDestination, _ icon: String, _ title: String, badge: Int = 0) -> some View {
        let selected: Bool
        if case .podcastShow = model.musicDestination { selected = destination == .podcasts }
        else { selected = model.musicDestination == destination }
        return Button {
            if destination == .search { model.focusSearch() } else { model.selectMusic(destination) }
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if badge > 0 {
                    Text(String(badge)).font(.caption.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 6).background(.primary.opacity(0.08), in: Capsule())
                        .accessibilityLabel(L("Доступных непрослушанных: \(badge)", "Playable unplayed episodes: \(badge)"))
                }
            }
            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(.primary.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func chipTitle(_ value: SidebarLibraryFilter) -> String {
        switch value {
        case .all: return L("Все", "All")
        case .playlists: return L("Плейлисты", "Playlists")
        case .albums: return L("Альбомы", "Albums")
        case .artists: return L("Артисты", "Artists")
        case .podcasts: return L("Подкасты", "Podcasts")
        }
    }

    private func entries() -> [ShellEntry] {
        let filter = model.sidebarFilter
        var entries: [ShellEntry] = []
        if let library = model.library {
            if filter == .all || filter == .playlists {
                entries += library.userPlaylists.map { .playlist($0) }
                if let generated = library.generatedFavorites { entries.append(.playlist(generated)) }
            }
            if filter == .all || filter == .albums { entries += library.albums.map { .album($0) } }
            if filter == .all || filter == .artists { entries += library.artists.map { .artist($0) } }
        }
        if filter == .all || filter == .podcasts {
            entries += model.podcastSnapshot.visibleShows.map { .show($0) }
        }
        if !filterText.isEmpty { entries = entries.filter { $0.title.localizedCaseInsensitiveContains(filterText) } }
        let dates: [String: Date]
        if sortByTitle { dates = [:] } else {
            // Decorate once, not once per sort comparison. A playlist has no
            // own dates in ITLibrary, so use its most recently played/added track.
            let songDates = Dictionary(model.library?.songs.map {
                ($0.id, max($0.playedDate ?? .distantPast, $0.dateAdded ?? .distantPast))
            } ?? [], uniquingKeysWith: max)
            dates = Dictionary(entries.map { entry in
                let date: Date
                switch entry {
                case .playlist(let p): date = p.trackIDs.compactMap { songDates[$0] }.max() ?? .distantPast
                case .album(let a): date = a.tracks.compactMap { songDates[$0.id] }.max() ?? .distantPast
                case .artist(let a): date = a.tracks.compactMap { songDates[$0.id] }.max() ?? .distantPast
                case .show(let s): date = s.lastUpdated ?? .distantPast
                }
                return (entry.id, date)
            }, uniquingKeysWith: max)
        }
        let ranks = Dictionary(uniqueKeysWithValues: model.podcastSnapshot.visibleShows.enumerated().map { ($1.id, $0) })
        return entries.sorted { lhs, rhs in
            if lhs.pinRank != rhs.pinRank { return lhs.pinRank < rhs.pinRank }
            if !sortByTitle {
                switch (lhs, rhs) {
                case let (.show(a), .show(b)): return ranks[a.id, default: 0] < ranks[b.id, default: 0]
                case (.show, _): return true
                case (_, .show): return false
                default: break
                }
            }
            if let a = dates[lhs.id], let b = dates[rhs.id], a != b { return a > b }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }
}

enum ShellEntry: Identifiable {
    case playlist(MusicPlaylist), album(MusicAlbum), artist(MusicArtist), show(PodcastShow)
    var id: String {
        switch self {
        case .playlist(let p): return "p:" + p.id
        case .album(let a): return "a:" + a.id
        case .artist(let a): return "r:" + a.id
        case .show(let s): return "s:" + s.id
        }
    }
    var title: String {
        switch self {
        case .playlist(let p): return p.name
        case .album(let a): return a.title
        case .artist(let a): return a.name
        case .show(let s): return s.title
        }
    }
    var subtitle: String {
        switch self {
        case .playlist(let p): return L("Плейлист · \(p.trackCount)", "Playlist · \(p.trackCount)")
        case .album(let a): return L("Альбом · ", "Album · ") + a.artist
        case .artist: return L("Исполнитель", "Artist")
        case .show(let s): return (s.isSubscribed ? L("Подписка", "Following") : L("В истории", "Listened")) + (s.author.isEmpty ? "" : " · " + s.author)
        }
    }
    var pinRank: Int {
        switch self {
        case .playlist(let p) where p.isFavoriteSongs: return 0
        case .show(let s) where s.isPinned: return 1
        default: return 2
        }
    }
    var destination: MusicDestination {
        switch self {
        case .playlist(let p): return .playlist(p.id)
        case .album(let a): return .album(a.id)
        case .artist(let a): return .artist(a.name)
        case .show(let s): return .podcastShow(s.id)
        }
    }
    var symbol: String {
        switch self {
        case .playlist: return pinRank == 0 ? "heart.fill" : "music.note.list"
        case .album: return "opticaldisc"
        case .artist: return "person.fill"
        case .show: return "mic.fill"
        }
    }
    var isArtist: Bool { if case .artist = self { return true }; return false }
    @MainActor func current(in player: PlaybackCoordinator) -> Bool {
        guard let payload = player.queue.current?.payload else { return false }
        switch (self, payload) {
        case let (.show(s), .podcast(e)): return e.showID == s.id
        case let (.album(a), .music(t)): return a.id == t.artworkKey
        case let (.artist(a), .music(t)): return a.name == t.artist || a.name == t.albumArtist
        case let (.playlist(p), .music(t)): return p.id == player.queue.playingFrom || (p.name == player.queue.playingFrom && p.trackIDs.contains(t.id))
        default: return false
        }
    }
    @MainActor func play(_ model: AppModel) {
        switch self {
        case .playlist(let p): model.play(playlist: p)
        case .album(let a): model.play(album: a)
        case .artist(let a): model.play(tracks: a.tracks, context: a.name)
        case .show(let s):
            let episodes = model.podcastSnapshot.episodes.filter { $0.showID == s.id && !$0.isSubscriberOnly && ($0.audioURL != nil || $0.localFileURL != nil) }
            if let e = episodes.filter({ !$0.isPlayed }).max(by: { ($0.publishedAt ?? .distantPast) < ($1.publishedAt ?? .distantPast) }) ?? episodes.first {
                model.playEpisode(e)
            } else { model.selectMusic(destination) }
        }
    }
}

struct ShellCover: View {
    let entry: ShellEntry
    let size: CGFloat
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var artwork: ArtworkStore
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            Theme.artworkGradient(for: entry.id)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: entry.symbol).foregroundStyle(.white).font(.system(size: size * 0.42)) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: entry.isArtist ? size / 2 : 5))
        .accessibilityHidden(true)
        .task(id: "\(entry.id):\(artwork.revision)") {
            let result: NSImage?
            switch entry {
            case .album(let a): result = await artwork.image(for: a)
            case .artist(let a):
                if let album = a.albums.first { result = await artwork.image(for: album) } else { result = nil }
            case .show(let s): result = await artwork.remoteImage(url: s.artworkURL)
            case .playlist(let p):
                if let track = model.library?.tracks(in: p).first { result = await artwork.image(forAlbumKey: track.artworkKey, trackID: track.id) }
                else { result = nil }
            }
            if !Task.isCancelled { image = result }
        }
    }
}

private struct SidebarEntryRow: View {
    let entry: ShellEntry
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: PlaybackCoordinator
    @State private var hovered = false
    var body: some View {
        let active = entry.current(in: player)
        let playing = active && player.snapshot?.isPlaying == true
        HStack(spacing: 9) {
            Button {
                if active { model.togglePlayPause() } else { entry.play(model) }
            } label: {
                ShellCover(entry: entry, size: 36)
                    .overlay { if hovered {
                        ZStack { Color.black.opacity(0.55); Image(systemName: playing ? "pause.fill" : "play.fill").foregroundStyle(.white) }
                            .clipShape(RoundedRectangle(cornerRadius: entry.isArtist ? 18 : 5))
                    } }
            }.buttonStyle(.plain)
                .accessibilityLabel(playing ? L("Пауза: \(entry.title)", "Pause \(entry.title)") : L("Играть: \(entry.title)", "Play \(entry.title)"))
            Button { model.selectMusic(entry.destination) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).fontWeight(.medium).lineLimit(1)
                        HStack(spacing: 3) {
                            if entry.pinRank < 2 { Image(systemName: "pin.fill").font(.caption2) }
                            Text(entry.subtitle).lineLimit(1)
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if playing { Image(systemName: "waveform").foregroundStyle(Color.accentColor).accessibilityLabel(L("Играет", "Playing")) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 7).frame(height: 50)
        .background(.primary.opacity(model.musicDestination == entry.destination ? 0.12 : (hovered ? 0.055 : 0)),
                    in: RoundedRectangle(cornerRadius: 6))
        .onHover { hovered = $0 }
    }
}


extension MusicLibraryIndex {
    // Older Music libraries may have ratings/favorites but no system Favorites playlist.
    var generatedFavorites: MusicPlaylist? {
        guard !favoriteTracks.isEmpty, !userPlaylists.contains(where: \.isFavoriteSongs) else { return nil }
        return MusicPlaylist(id: "cadence:favorites", name: L("Любимые песни", "Favorite Songs"),
                             trackCount: favoriteTracks.count, trackIDs: favoriteTracks.map(\.id))
    }
}
