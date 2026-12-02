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
            Label(L("Синхронизировать с Apple Podcasts", "Sync from Apple Podcasts"), systemImage: "square.and.arrow.down")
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
    var counts: String?
    var showsActions = false
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                        HStack(spacing: 4) {
                            if show.isPinned { Image(systemName: "pin.fill") }
                            Text(show.isSubscribed ? L("Подписка", "Following") : L("В истории", "Listened"))
                        }.font(.caption).foregroundStyle(.secondary)
                        if let counts { Text(counts).font(.caption).monospacedDigit() }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsActions {
                HStack {
                    if show.isSubscribed {
                        Button(L("Отписаться", "Unsubscribe")) { model.unsubscribePodcast(showID: show.id) }
                    } else {
                        Button(L("Подписаться", "Subscribe")) {
                            if let url = show.feedURL { model.subscribePodcast(feedURL: url) }
                        }.disabled(show.feedURL == nil)
                    }
                    Spacer()
                    let pinLabel = show.isPinned ? L("Открепить", "Unpin") : L("Закрепить", "Pin")
                    Button { model.togglePinPodcast(showID: show.id) } label: {
                        Image(systemName: show.isPinned ? "pin.slash" : "pin")
                    }.accessibilityLabel(pinLabel + ": " + show.title).help(pinLabel)
                }.controlSize(.small).disabled(model.isUpdatingPodcasts)
            }
        }.padding(9).cardSurface()
    }
}

private struct HubEpisodes {
    let byShow: [String: [PodcastEpisode]]
    let continuing: [PodcastEpisode]
    let fresh: [PodcastEpisode]
    let played: [PodcastEpisode]

    init(_ snapshot: PodcastLibrarySnapshot, shows: [PodcastShow]) {
        let ids = Set(shows.map(\.id))
        let episodes = snapshot.episodes.filter { ids.contains($0.showID) }
        byShow = Dictionary(grouping: episodes, by: \.showID)
        func newest(_ a: PodcastEpisode, _ b: PodcastEpisode) -> Bool {
            if a.publishedAt == b.publishedAt { return a.id < b.id }
            return (a.publishedAt ?? .distantPast) > (b.publishedAt ?? .distantPast)
        }
        func recent(_ a: PodcastEpisode, _ b: PodcastEpisode) -> Bool {
            if a.lastPlayedAt == b.lastPlayedAt { return newest(a, b) }
            return (a.lastPlayedAt ?? .distantPast) > (b.lastPlayedAt ?? .distantPast)
        }
        continuing = episodes.filter { !$0.isPlayed && $0.playhead > 5 }.sorted(by: recent)
        fresh = episodes.filter { !$0.isPlayed && $0.playhead <= 5 }.sorted(by: newest)
        played = episodes.filter(\.isPlayed).sorted(by: recent)
    }
}

struct PodcastsDirectoryView: View {
    private enum Tab { case overview, unplayed, played, shows }
    @EnvironmentObject private var model: AppModel
    @State private var tab = Tab.overview
    @State private var includePaid = false
    @State private var selectedShow: String?

    var body: some View {
        let shows = model.podcastSnapshot.visibleShows
        let episodes = HubEpisodes(model.podcastSnapshot, shows: shows)
        VStack(alignment: .leading, spacing: 12) {
            MusicPageHeader(L("Подкасты", "Podcasts"))
            PodcastActionsView().controlSize(.small)
            Picker(L("Раздел подкастов", "Podcast section"), selection: $tab) {
                Text(L("Обзор", "Overview")).tag(Tab.overview)
                Text(L("Новые", "Unplayed")).tag(Tab.unplayed)
                Text(L("Прослушанные", "Played")).tag(Tab.played)
                Text(L("Шоу", "Shows")).tag(Tab.shows)
            }.labelsHidden().pickerStyle(.segmented)
            .accessibilityLabel(L("Раздел подкастов", "Podcast section"))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if shows.isEmpty {
                        hint(L("Добавьте RSS-ленту, импортируйте историю или найдите подкаст в поиске.",
                               "Add an RSS feed, import listening history, or find a podcast in Search."))
                        Button(L("Найти подкаст", "Find a podcast")) { model.focusSearch() }
                    } else {
                        switch tab {
                        case .overview:
                            heading(L("Продолжить слушать", "Continue listening"))
                            rows(episodes.continuing, empty: L("Нет начатых выпусков.", "No episodes in progress."))
                            heading(L("Новые выпуски", "New episodes"))
                            paidToggle
                            let newEpisodes = episodes.fresh.filter { includePaid || !$0.isSubscriberOnly }
                            rows(Array(newEpisodes.prefix(6)), empty: L("Нет новых выпусков.", "No new episodes."))
                            if newEpisodes.count > 6 {
                                Button(L("Все непрослушанные", "All unplayed episodes")) { selectedShow = nil; tab = .unplayed }
                            }
                            heading(L("Мои шоу", "Shows"))
                            showGrid(shows, episodes: episodes)
                            heading(L("Недавно прослушанные", "Recently played"))
                            rows(Array(episodes.played.prefix(while: { $0.lastPlayedAt != nil }).prefix(6)),
                                 empty: L("Нет прослушиваний с известной датой.", "No dated listening history."))
                            if !episodes.played.isEmpty {
                                Button(L("Показать все", "Show all")) { tab = .played }
                            }
                        case .unplayed:
                            Picker(L("Шоу", "Show"), selection: $selectedShow) {
                                Text(L("Все шоу", "All shows")).tag(nil as String?)
                                ForEach(shows) { Text($0.title).tag(Optional($0.id)) }
                            }.fixedSize()
                            paidToggle
                            rows((episodes.continuing + episodes.fresh).filter {
                                (selectedShow == nil || selectedShow == $0.showID) && (includePaid || !$0.isSubscriberOnly)
                            }, empty: L("По этому фильтру выпусков нет.", "No episodes match these filters."))
                        case .played:
                            heading(L("История прослушивания", "Listening history"))
                            rows(episodes.played, empty: L("Прослушанных выпусков пока нет.", "No played episodes yet."), history: true)
                        case .shows:
                            heading(L("Подписки", "Following"))
                            let following = shows.filter(\.isSubscribed)
                            if following.isEmpty { hint(L("Подписок пока нет.", "No followed shows yet.")) }
                            showGrid(following, episodes: episodes, actions: true)
                            heading(L("Прослушанные шоу", "Listened shows"))
                            let history = shows.filter { !$0.isSubscribed }
                            if history.isEmpty { hint(L("Других шоу в истории нет.", "No other shows in your history.")) }
                            showGrid(history, episodes: episodes, actions: true)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 20)
            }.id(tab)
        }.padding(24)
        .onChange(of: shows.map(\.id)) { _, ids in
            if let selectedShow, !ids.contains(selectedShow) { self.selectedShow = nil }
        }
    }

    private var paidToggle: some View {
        Toggle(L("Показывать Apple Podcasts+", "Include Apple Podcasts+"), isOn: $includePaid)
            .toggleStyle(.switch).controlSize(.small)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.bold()).padding(.top, 6).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private func rows(_ episodes: [PodcastEpisode], empty: String, history: Bool = false) -> some View {
        if episodes.isEmpty { hint(empty) }
        ForEach(episodes) { PodcastEpisodeRow(episode: $0, showContext: true, showsMarkUnplayed: history) }
    }

    private func showGrid(_ shows: [PodcastShow], episodes: HubEpisodes, actions: Bool = false) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(shows) { show in
                let items = episodes.byShow[show.id] ?? []
                let newCount = items.filter { !$0.isPlayed && $0.playhead <= 5 }.count
                let remaining = items.filter { !$0.isPlayed }.count
                let count = newCount > 0 ? L("Новые: \(newCount)", "New: \(newCount)") :
                    remaining > 0 ? L("Начатые: \(remaining)", "In progress: \(remaining)") :
                    L("Прослушано: \(items.count)", "Played: \(items.count)")
                PodcastShowCard(show: show, counts: count, showsActions: actions)
            }
        }
    }
}
