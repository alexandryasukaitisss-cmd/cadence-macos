import AppKit
import CadenceCore
import SwiftUI

struct PodcastArt: View {
    let url: URL?
    let seed: String
    let size: CGFloat
    @EnvironmentObject private var artwork: ArtworkStore
    @State private var image: NSImage?

    var body: some View {
        ArtworkImage(image: image, seed: seed, size: size, cornerRadius: size > 100 ? 14 : 8, systemImage: "mic.fill")
            .accessibilityHidden(true)
            .task(id: url) {
                image = nil
                let loaded = await artwork.remoteImage(url: url)
                if !Task.isCancelled { image = loaded }
            }
    }
}

struct PodcastActionsView: View {
    var showsRefresh = true
    @EnvironmentObject private var model: AppModel
    @State private var adding = false
    @State private var feed = ""
    @State private var submitted: URL?
    @State private var failure: String?
    @FocusState private var editing: Bool

    private var validURL: URL? {
        let text = feed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { actionButtons }
            VStack(alignment: .leading) { actionButtons }
        }
        .sheet(isPresented: $adding) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Добавить подкаст по RSS", "Add a podcast by RSS")).font(.title2.bold())
                Text(L("Введите HTTPS-адрес RSS-ленты подкаста.", "Enter the HTTPS address of the podcast feed."))
                    .foregroundStyle(.secondary)
                TextField(L("https://…", "https://…"), text: $feed)
                    .disabled(submitted != nil)
                    .accessibilityLabel(L("Адрес RSS-ленты", "RSS feed address"))
                    .focused($editing)
                    .onSubmit(addFeed)
                if !feed.isEmpty && validURL == nil {
                    Text(L("Нужен адрес с https:// и именем сайта.", "Include https:// and the website name."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let failure {
                    Text(failure).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    if submitted != nil {
                        ProgressView().controlSize(.small)
                        Text(L("Загрузка ленты…", "Loading feed…")).font(.caption)
                    }
                    Spacer()
                    Button(submitted == nil ? L("Отмена", "Cancel") : L("Закрыть", "Close")) { adding = false }.keyboardShortcut(.cancelAction)
                    Button(L("Подписаться", "Subscribe"), action: addFeed)
                        .keyboardShortcut(.defaultAction).disabled(validURL == nil || submitted != nil)
                }
            }
            .padding(24).frame(width: 420)
            .onAppear { editing = true }
            .onReceive(model.$isUpdatingPodcasts) { busy in
                guard !busy, let url = submitted else { return }
                submitted = nil
                if model.podcastSnapshot.shows.contains(where: { $0.isSubscribed && $0.feedURL == url }) {
                    adding = false
                    feed = ""
                } else {
                    failure = model.toast?.text ?? L("Не удалось добавить ленту. Проверьте адрес и повторите попытку.",
                                                     "Couldn't add this feed. Check the address and try again.")
                    editing = true
                }
            }
            .onDisappear { submitted = nil }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        Button { failure = nil; adding = true } label: {
            Label(L("Добавить RSS", "Add RSS"), systemImage: "plus")
        }.disabled(model.isUpdatingPodcasts)
        Button { model.importApplePodcasts() } label: {
            Label(L("Импорт из Apple Podcasts", "Import from Apple Podcasts"), systemImage: "square.and.arrow.down")
        }
        .disabled(model.isUpdatingPodcasts)
        .help(L("Прочитать подписки и прогресс из Apple Podcasts на этом Mac. Исходная медиатека не изменится.",
                "Read subscriptions and progress from Apple Podcasts on this Mac without changing its library."))
        if showsRefresh {
            Button { model.refreshPodcasts() } label: {
                Label(L("Обновить RSS", "Refresh RSS"), systemImage: "arrow.clockwise")
            }.disabled(model.isUpdatingPodcasts)
        }
        if model.isUpdatingPodcasts { ProgressView().controlSize(.small) }
    }

    private func addFeed() {
        guard submitted == nil, !model.isUpdatingPodcasts, let validURL else { return }
        submitted = validURL
        failure = nil
        model.subscribePodcast(feedURL: validURL)
    }
}

struct PodcastShowCard: View {
    let show: PodcastShow
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button {
            model.selectMusic(.podcastShow(show.id))
        } label: {
            HStack(spacing: 10) {
                PodcastArt(url: show.artworkURL, seed: show.id, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(show.title).font(.headline).lineLimit(2)
                    if !show.author.isEmpty {
                        Text(show.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if show.isPinned { Image(systemName: "pin.fill").foregroundStyle(Theme.podcastAccent) }
            }
            .padding(9).cardSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(show.title + (show.author.isEmpty ? "" : ", " + show.author))
    }
}

struct PodcastsDirectoryView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let shows = model.podcastSnapshot.shows.filter(\.isSubscribed).sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        let ids = Set(shows.map(\.id))
        let episodes = model.podcastSnapshot.episodes.filter { ids.contains($0.showID) && !$0.isPlayed }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                MusicPageHeader(L("Подкасты", "Podcasts"))
                PodcastActionsView()
                Text(L("Мои подписки", "Following")).font(.title2.bold())
                if shows.isEmpty {
                    Text(L("Добавьте RSS-ленту, импортируйте подписки или найдите подкаст в поиске.",
                           "Add an RSS feed, import subscriptions, or find a podcast in Search."))
                        .foregroundStyle(.secondary)
                    Button(L("Найти подкаст", "Find a podcast")) { model.focusSearch() }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                        ForEach(shows) { PodcastShowCard(show: $0) }
                    }
                    Text(L("Новые выпуски", "New episodes")).font(.title2.bold())
                    if episodes.isEmpty {
                        Text(L("Непрослушанных выпусков нет.", "You're caught up.")).foregroundStyle(.secondary)
                    }
                    ForEach(episodes) { PodcastEpisodeRow(episode: $0) }
                }
            }.padding(24)
        }
    }
}
