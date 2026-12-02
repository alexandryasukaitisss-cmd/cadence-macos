import AppKit
import CadenceCore
import SwiftUI

struct MusicLibraryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            bannerArea
            MusicContentRouter().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var bannerArea: some View {
        VStack(spacing: 8) {
            if !model.musicAccessGranted && model.wantsMusic && model.music.permissionDenied {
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
        if (!model.musicAccessGranted && model.wantsMusic && model.music.permissionDenied) || model.libraryError != nil || model.libraryWarning != nil {
            return 12
        }
        return 0
    }
}

private struct MusicContentRouter: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
                switch model.musicDestination {
                case .search:
                    MusicSearchView()
                case .podcasts:
                    PodcastsDirectoryView()
                case .podcastShow(let id):
                    if let show = model.podcastSnapshot.shows.first(where: { $0.id == id }) {
                        PodcastShowView(show: show)
                    } else {
                        EmptyStateView(systemImage: "mic", title: L("Подкаст не найден", "Show not found"),
                            message: L("Откройте каталог подкастов.", "Open the podcast directory."),
                            actionTitle: L("К подкастам", "Go to Podcasts")) { model.selectMusic(.podcasts) }
                    }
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
                    if let playlist = model.library?.userPlaylists.first(where: { $0.id == id })
                        ?? (id == "cadence:favorites" ? model.library?.generatedFavorites : nil) {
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
