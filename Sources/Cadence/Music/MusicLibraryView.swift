import AppKit
import CadenceCore
import SwiftUI

struct MusicLibraryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            if model.showSidebar {
                MusicSidebar()
                    .frame(width: Theme.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(width: 1)
            }
            VStack(spacing: 0) {
                MusicTopBar()
                bannerArea
                MusicContentRouter()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeOut(duration: 0.18), value: model.showSidebar)
    }

    @ViewBuilder
    private var bannerArea: some View {
        VStack(spacing: 8) {
            if !model.musicAccessGranted && model.wantsMusic {
                BannerView(
                    kind: .warning,
                    message: L(
                        "Music ещё не подключён. Нажмите «Подключить» и разрешите управление Music в системном запросе.",
                        "Music is not connected yet. Click Connect and allow controlling Music in the system prompt."
                    ),
                    actionTitle: L("Подключить", "Connect")
                ) {
                    model.connectMusic()
                }
            } else if let error = model.libraryError {
                BannerView(
                    kind: .error,
                    message: error,
                    actionTitle: L("Повторить", "Retry")
                ) {
                    Task { await model.refreshLibrary() }
                }
            } else if let warning = model.libraryWarning {
                BannerView(
                    kind: .info,
                    message: warning,
                    actionTitle: model.musicIsRunning ? L("Обновить", "Refresh") : L("Открыть Music", "Open Music")
                ) {
                    if model.musicIsRunning {
                        Task { await model.refreshLibrary() }
                    } else {
                        model.openMusicApp()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, bannerPadding)
    }

    private var bannerPadding: CGFloat {
        if (!model.musicAccessGranted && model.wantsMusic) || model.libraryError != nil || model.libraryWarning != nil {
            return 12
        }
        return 0
    }
}

private struct MusicSidebar: View {
    @EnvironmentObject private var model: AppModel

    private var selection: Binding<MusicDestination?> {
        Binding(
            get: {
                switch model.musicDestination {
                case .album: return .albums
                case .artist: return .artists
                default: return model.musicDestination
                }
            },
            set: { newValue in
                if let newValue {
                    model.selectMusic(newValue)
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: selection) {
                Section {
                    sidebarRow(.home, title: L("Обзор", "Overview"), icon: "home")
                    sidebarRow(.sideA, title: L("Сторона А", "Side A"), icon: "timer")
                    sidebarRow(.songs, title: L("Песни", "Songs"), icon: "music.note.list", count: model.library?.songs.count)
                    sidebarRow(.albums, title: L("Альбомы", "Albums"), icon: "square.stack", count: model.library?.albums.count)
                    sidebarRow(.artists, title: L("Исполнители", "Artists"), icon: "person.2", count: model.library?.artists.count)
                } header: {
                    sectionHeader(L("Медиатека", "Library"))
                }

                Section {
                    sidebarRow(.playlists, title: L("Все плейлисты", "All Playlists"), icon: "music.note.list", count: model.library?.userPlaylists.count)
                    if let playlists = model.library?.userPlaylists {
                        ForEach(playlists) { playlist in
                            HStack(spacing: 8) {
                                Image(systemName: "music.note.list")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.podcastAccent)
                                    .frame(width: 16)
                                Text(playlist.name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Text("\(playlist.trackCount)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            .tag(MusicDestination.playlist(playlist.id))
                        }
                    }
                } header: {
                    sectionHeader(L("Плейлисты", "Playlists"))
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(.regularMaterial)

            sidebarFooter
        }
        .background(.regularMaterial)
    }

    private func sidebarRow(_ destination: MusicDestination, title: String, icon: String, count: Int? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(model.musicDestination == destination ? Theme.musicAccent : .secondary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let count {
                Text("\(count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .tag(destination)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .textCase(.uppercase)
    }

    private var sidebarFooter: some View {
        VStack(spacing: 8) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if let library = model.library {
                        Text(RU.tracks(library.snapshot.tracks.count))
                            .font(.system(size: 10.5, weight: .medium))
                        Text("\(RU.albums(library.albums.count)) · \(RU.playlists(library.userPlaylists.count))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    } else if model.libraryStatus == .loading {
                        Text(L("Читаем медиатеку…", "Reading library…"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L("Медиатека не подключена", "Library not connected"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if model.isRefreshingLibrary {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 24, height: 24)
                } else {
                    IconButton(systemName: "arrow.clockwise", help: L("Обновить медиатеку", "Refresh Library"), size: 24) {
                        Task { await model.refreshLibrary() }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }
}

private struct MusicTopBar: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            IconButton(
                systemName: "sidebar.left",
                help: model.showSidebar ? L("Скрыть меню (⌘⇧S)", "Hide Sidebar (⌘⇧S)") : L("Показать меню (⌘⇧S)", "Show Sidebar (⌘⇧S)"),
                size: 26
            ) {
                model.toggleSidebar()
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                TextField(L("Поиск в медиатеке", "Search library"), text: $model.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .onSubmit {
                        searchFocused = false
                    }
                    .onKeyPress(.escape) {
                        if !model.searchText.isEmpty {
                            model.searchText = ""
                            return .handled
                        }
                        searchFocused = false
                        return .handled
                    }
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help(L("Очистить поиск", "Clear search"))
                }
            }
            .padding(.horizontal, 9)
            .frame(width: 300, height: 26)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))

            Spacer(minLength: 8)

            if musicPermissionNeedsAttention {
                Button(L("Подключить Music", "Connect Music")) {
                    model.connectMusic()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            IconButton(systemName: "music.note.house", help: L("Открыть Music", "Open Music"), size: 26) {
                model.openMusicApp()
            }

            if model.isRefreshingLibrary {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 26, height: 26)
            } else {
                IconButton(systemName: "arrow.clockwise", help: L("Обновить медиатеку (⌘⇧R)", "Refresh Library (⌘⇧R)"), size: 26) {
                    Task { await model.refreshLibrary() }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.82))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
        }
        .onChange(of: model.searchFocusToken) { _, _ in
            searchFocused = true
        }
    }

    private var musicPermissionNeedsAttention: Bool {
        !model.musicAccessGranted
    }
}

private struct MusicContentRouter: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if !model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MusicSearchView()
            } else {
                switch model.musicDestination {
                case .home:
                    MusicHomeView()
                case .sideA:
                    SideAView()
                case .songs:
                    MusicSongsView()
                case .albums:
                    MusicAlbumsView()
                case .artists:
                    MusicArtistsView()
                case .playlists:
                    MusicPlaylistsView()
                case let .album(id):
                    if let album = model.library?.album(forKey: id) {
                        AlbumDetailView(album: album)
                    } else {
                        EmptyStateView(
                            systemImage: "square.stack",
                            title: L("Альбом не найден", "Album Not Found"),
                            message: L("Возможно, медиатека изменилась. Вернитесь к списку альбомов.", "Your library may have changed. Return to the albums list."),
                            actionTitle: L("К альбомам", "Back to Albums")
                        ) {
                            model.selectMusic(.albums)
                        }
                    }
                case let .artist(name):
                    if let artist = model.library?.artist(named: name) {
                        ArtistDetailView(artist: artist)
                    } else {
                        EmptyStateView(
                            systemImage: "person.2",
                            title: L("Исполнитель не найден", "Artist Not Found"),
                            message: L("Возможно, медиатека изменилась.", "Your library may have changed."),
                            actionTitle: L("К исполнителям", "Back to Artists")
                        ) {
                            model.selectMusic(.artists)
                        }
                    }
                case let .playlist(id):
                    if let playlist = model.library?.userPlaylists.first(where: { $0.id == id }) {
                        PlaylistDetailView(playlist: playlist)
                    } else {
                        EmptyStateView(
                            systemImage: "music.note.list",
                            title: L("Плейлист не найден", "Playlist Not Found"),
                            message: L("Возможно, плейлист был переименован или удалён.", "This playlist may have been renamed or deleted."),
                            actionTitle: L("К плейлистам", "Back to Playlists")
                        ) {
                            model.selectMusic(.playlists)
                        }
                    }
                }
            }
        }
    }
}
