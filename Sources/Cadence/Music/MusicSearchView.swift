import AppKit
import CadenceCore
import SwiftUI

struct MusicSearchView: View {
    @EnvironmentObject private var model: AppModel

    private var query: String {
        model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [MusicSearchResult] {
        model.library?.search(query, limit: 40) ?? []
    }

    var body: some View {
        let local = results
        let tracks = local.compactMap { if case let .track(v) = $0 { return v }; return nil }
        let albums = local.compactMap { if case let .album(v) = $0 { return v }; return nil }
        let artists = local.compactMap { if case let .artist(v) = $0 { return v }; return nil }
        let playlists = local.compactMap { if case let .playlist(v) = $0 { return v }; return nil }
        let subscribed = model.podcastSnapshot.shows.filter(\.isSubscribed)
        let showIDs = Set(subscribed.map(\.id))
        let shows = query.isEmpty ? [] : subscribed.filter {
            $0.title.localizedStandardContains(query) || $0.author.localizedStandardContains(query)
        }
        let episodes = query.isEmpty ? [] : model.podcastSnapshot.episodes.filter {
            showIDs.contains($0.showID) && ($0.title.localizedStandardContains(query) || $0.showTitle.localizedStandardContains(query))
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                MusicPageHeader(L("Поиск", "Search"), subtitle: query.isEmpty
                                ? L("Начните с раздела медиатеки.", "Browse a section of your library.")
                                : L("Результаты для «", "Results for “") + query + L("»", "”"))
                if query.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        let library = model.library
                        browse(.songs, "music.note", L("Песни", "Songs"), library?.songs.count ?? 0)
                        browse(.albums, "opticaldisc", L("Альбомы", "Albums"), library?.albums.count ?? 0)
                        browse(.artists, "person.2", L("Исполнители", "Artists"), library?.artists.count ?? 0)
                        browse(.playlists, "music.note.list", L("Плейлисты", "Playlists"), library?.userPlaylists.count ?? 0)
                        browse(.podcasts, "mic", L("Подкасты", "Podcasts"), subscribed.count)
                        browse(.sideA, "timer", L("Сторона А", "Side A"), library?.songs.count ?? 0,
                               unit: L("треков в медиатеке", "library tracks"))
                    }
                    Text(L("Введите запрос, чтобы найти музыку и выпуски в медиатеке, Apple Music и Apple Podcasts.",
                           "Type to search your library and the Apple Music and Apple Podcasts catalogs."))
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    if !tracks.isEmpty {
                        section(L("Песни в медиатеке", "Library songs")) { TrackList(tracks: tracks).cardSurface() }
                    }
                    if !albums.isEmpty { section(L("Альбомы", "Albums")) { AlbumGrid(albums: albums) } }
                    if !artists.isEmpty { section(L("Исполнители", "Artists")) { ArtistGrid(artists: artists) } }
                    if !playlists.isEmpty { section(L("Плейлисты", "Playlists")) { PlaylistGrid(playlists: playlists) } }
                    if !shows.isEmpty {
                        section(L("Подкасты в медиатеке", "Library podcasts")) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))]) {
                                ForEach(shows.prefix(40)) { PodcastShowCard(show: $0) }
                            }
                        }
                    }
                    if !episodes.isEmpty {
                        section(L("Выпуски", "Episodes")) {
                            ForEach(episodes.prefix(40)) { PodcastEpisodeRow(episode: $0) }
                        }
                    }
                    if local.isEmpty && shows.isEmpty && episodes.isEmpty {
                        Text(L("В медиатеке ничего не найдено.", "No matches in your library.")).foregroundStyle(.secondary)
                    }
                    if model.isCatalogLoading {
                        HStack { ProgressView().controlSize(.small); Text(L("Поиск в каталоге…", "Searching the catalog…")) }
                    }
                    if let error = model.catalogError { Text(error).font(.callout).foregroundStyle(.secondary) }
                    if model.catalogQuery == query {
                        let music = model.catalogItems.filter { $0.kind != .podcast }
                        let podcasts = model.catalogItems.filter { $0.kind == .podcast }
                        if !music.isEmpty || !podcasts.isEmpty {
                            Text(L("Каталог Apple", "Apple Catalog")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        }
                        if !music.isEmpty {
                            section(L("В Apple Music", "Apple Music")) {
                                ForEach(music) { item in CatalogResultRow(item: item) { model.openCatalogItem(item) } }
                            }
                        }
                        if !podcasts.isEmpty {
                            section(L("В Apple Podcasts", "Apple Podcasts")) {
                                ForEach(podcasts) { item in catalogPodcast(item) }
                            }
                        }
                        if !model.isCatalogLoading && model.catalogError == nil && model.catalogItems.isEmpty {
                            Text(L("В каталоге совпадений нет.", "No matches in the catalog.")).foregroundStyle(.secondary)
                        }
                    }
                }
            }.padding(24)
        }
    }

    private func browse(_ destination: MusicDestination, _ icon: String, _ title: String, _ count: Int,
                        unit: String? = nil) -> some View {
        Button { model.selectMusic(destination) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: icon).foregroundStyle(Color.accentColor)
                    Spacer(minLength: 2)
                    Text(count, format: .number).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Text(title).font(.callout.weight(.semibold)).lineLimit(1)
            }
            .padding(9).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
        .accessibilityValue([String(count), unit].compactMap { $0 }.joined(separator: " "))
        .help(unit.map { "\(title): \(count) \($0)" } ?? title)
    }

    private func catalogPodcast(_ item: CatalogItem) -> some View {
        let existing = model.podcastSnapshot.shows.first { show in
            (item.feedURL != nil && show.feedURL == item.feedURL) || show.storeCollectionID.map(String.init) == item.id
        }
        return HStack(spacing: 10) {
            PodcastArt(url: item.largeArtworkURL, seed: item.id, size: 42)
            VStack(alignment: .leading) {
                Text(item.title).font(.headline)
                Text(item.artist).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let existing, existing.isSubscribed {
                Button(L("Открыть", "Open")) { model.selectMusic(.podcastShow(existing.id)) }
            } else {
                Button(L("Подписаться", "Subscribe")) { model.subscribePodcast(catalogItem: item) }
                    .disabled(model.isUpdatingPodcasts)
            }
        }.padding(8).cardSurface()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            content()
        }
    }
}
