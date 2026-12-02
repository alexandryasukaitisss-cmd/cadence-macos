import AppKit
import CadenceCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.system.rawValue

    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label(L("Общие", "General"), systemImage: "gearshape") }
            MusicSettingsView()
                .tabItem { Label("Music", systemImage: "music.note") }
            PodcastSettingsView()
                .tabItem { Label(L("Подкасты", "Podcasts"), systemImage: "mic") }
            AboutSettingsView()
                .tabItem { Label(L("О Cadence", "About"), systemImage: "info.circle") }
        }
        .id(appLanguageRaw)
        .frame(width: 580, height: 590)
    }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var updater: GitHubCommitUpdater
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.system.rawValue

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { AppLanguage(rawValue: appLanguageRaw) ?? .system },
            set: { appLanguageRaw = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section(L("Обновления с GitHub", "GitHub Updates")) {
                CommitUpdateRowView(updater: updater)
            }

            Section(L("Интерфейс", "Interface")) {
                Picker(L("Язык интерфейса", "Language"), selection: languageBinding) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)

                LabeledContent {
                    Button(model.showMiniPlayer ? L("Скрыть", "Hide") : L("Открыть", "Open")) {
                        model.toggleMiniPlayer()
                    }
                    .controlSize(.small)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Мини-плеер", "Mini Player"))
                        Text(L("Плавающее окно поверх всех приложений.", "Floating window above other apps."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                LabeledContent {
                    Toggle("", isOn: $model.showSidebar)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel(L("Боковое меню", "Sidebar"))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Боковое меню", "Sidebar"))
                        Text(L("Медиатека, плейлисты и разделы.", "Library, playlists, and sections."))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            BrowserLinksSection()

            Section(L("Горячие клавиши", "Keyboard Shortcuts")) {
                shortcutRow(L("Командная палитра", "Command Palette"), "⌘⇧K")
                shortcutRow(L("Поиск в медиатеке", "Search Library"), "⌘F / ⌘K")
                shortcutRow(L("Открыть ссылку…", "Open Link…"), "⌘L")
                shortcutRow(L("Music / Подкасты", "Music / Podcasts"), "⌘1 / ⌘2")
                shortcutRow(L("Играть или пауза", "Play / Pause"), "⌘⇧P")
                shortcutRow(L("Мини-плеер", "Mini Player"), "⌘⇧M")
                shortcutRow(L("Обновить медиатеку", "Refresh Library"), "⌘⇧R")
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, _ shortcut: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(shortcut)
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

private struct BrowserLinksSection: View {
    private typealias Group = DefaultLinkHandlerManager.Group
    private let manager = DefaultLinkHandlerManager()
    @State private var statuses: [Group: String] = [:]
    @State private var working: Group?
    @State private var feedback: String?

    var body: some View {
        Section {
            ForEach(Group.allCases, id: \.self) { group in
                let title = group == .music ? "Apple Music" : "Apple Podcasts"
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).fontWeight(.medium)
                    Text(statuses[group] ?? "—")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("Включить Cadence", "Enable Cadence")) { change(group, restore: false) }
                            .accessibilityLabel(L("Открывать ссылки \(title) в Cadence", "Open \(title) links in Cadence"))
                        Button(L("Восстановить", "Restore")) { change(group, restore: true) }
                            .help(L("Вернуть ссылки в \(title)", "Restore links to \(title)"))
                            .accessibilityLabel(L("Вернуть ссылки в \(title)", "Restore links to \(title)"))
                        if working == group {
                            ProgressView().controlSize(.small)
                                .accessibilityLabel(L("Изменение назначения", "Changing handler"))
                        }
                    }.controlSize(.small).disabled(working != nil)
                }
            }
            if let feedback { Text(feedback).font(.callout).textSelection(.enabled) }
        } header: {
            Text(L("Ссылки из браузера", "Browser Links"))
        } footer: {
            Text(L("macOS может запросить подтверждение. Для обычных HTTPS-ссылок Apple установите необязательное расширение Chromium из Extras/BrowserRedirector/.",
                   "macOS may ask for confirmation. For standard Apple HTTPS links, install the optional Chromium extension from Extras/BrowserRedirector/."))
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        statuses = Dictionary(uniqueKeysWithValues: Group.allCases.map { ($0, manager.status(for: $0)) })
    }

    private func change(_ group: Group, restore: Bool) {
        guard working == nil else { return }
        working = group
        feedback = nil
        Task { @MainActor in
            defer { refresh(); working = nil }
            do {
                switch (group, restore) {
                case (.music, false): try await manager.setCadenceAsAppleMusicHandler()
                case (.music, true): try await manager.restoreSystemAppleMusicHandler()
                case (.podcasts, false): try await manager.setCadenceAsPodcastsHandler()
                case (.podcasts, true): try await manager.restoreSystemPodcastsHandler()
                }
                feedback = L("Назначения обновлены.", "Link handlers updated.")
            } catch { feedback = error.localizedDescription }
        }
    }
}

private struct MusicSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section(L("Медиатека", "Library")) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Состояние", "Status"))
                        Text(statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.isRefreshingLibrary {
                        ProgressView().controlSize(.small)
                    } else if !model.musicAccessGranted {
                        Button(L("Подключить", "Connect")) { model.connectMusic() }
                            .controlSize(.small)
                    } else {
                        Button(L("Обновить", "Refresh")) {
                            Task { await model.refreshLibrary() }
                        }
                        .controlSize(.small)
                    }
                }
                if let library = model.library {
                    LabeledContent(L("Треки", "Tracks"), value: "\(library.songs.count)")
                        .monospacedDigit()
                    LabeledContent(L("Альбомы", "Albums"), value: "\(library.albums.count)")
                        .monospacedDigit()
                    LabeledContent(L("Исполнители", "Artists"), value: "\(library.artists.count)")
                        .monospacedDigit()
                    LabeledContent(L("Плейлисты", "Playlists"), value: "\(library.userPlaylists.count)")
                        .monospacedDigit()
                }
            }

            Section {
                LabeledContent(L("Музыка", "Music"), value: L("Наследуется из Music.app", "Inherited from Music.app"))
                LabeledContent("Lossless", value: StreamingQuality.losslessEnabled ? L("включён", "enabled") : L("выключен", "disabled"))
                LabeledContent("Dolby Atmos", value: StreamingQuality.atmosDownloadsEnabled ? L("включён", "enabled") : L("выключен", "disabled"))
                Button(L("Открыть Music", "Open Music")) { model.openMusicApp() }
                    .controlSize(.small)
            } header: {
                Text(L("Качество стриминга", "Streaming Quality"))
            } footer: {
                Text(L(
                    "Профиль задаётся в Music → Настройки → Воспроизведение. При запуске Cadence показывает кэш; Music запускается скрыто по Play, «Подключить» или «Открыть Music».",
                    "Quality is configured in Music → Settings → Playback. On launch Cadence shows the cache; Music starts hidden on Play, Connect, or Open Music."
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent(L("Регион каталога", "Catalog Region"), value: model.catalogCountry.uppercased())
                HStack {
                    Button(L("Открыть Music", "Open Music")) { model.openMusicApp() }
                    Button(L("Настройки автоматизации", "Automation Settings")) { model.openAutomationSettings() }
                }
                .controlSize(.small)
            } header: {
                Text("Music.app")
            } footer: {
                Text(L(
                    "Cadence управляет Music через AppleScript. Просмотр медиатеки не требует запуска Music; управление воспроизведением требует разрешения.",
                    "Cadence controls Music via AppleScript. Browsing does not launch Music; playback control requires Automation permission."
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch model.libraryStatus {
        case .idle: return model.musicAccessGranted ? L("Не подключено", "Not connected") : L("Music не подключён", "Music not connected")
        case .loading: return L("Читаем медиатеку…", "Reading library…")
        case .ready: return L("Обновлено \(refreshedText)", "Updated \(refreshedText)")
        case .stale: return L("Показан кэш · \(refreshedText)", "Showing cache · \(refreshedText)")
        case .error: return model.libraryError ?? L("Ошибка", "Error")
        }
    }

    private var refreshedText: String {
        guard let date = model.lastLibraryRefresh else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: AppLanguage.current.isRussian ? "ru_RU" : "en_US")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}

private struct PodcastSettingsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Form {
            Section {
                LabeledContent(L("Подписки", "Subscribed shows"), value: String(model.podcastSnapshot.shows.filter(\.isSubscribed).count))
                    .monospacedDigit()
                Button(L("Синхронизировать из Apple Podcasts", "Sync from Apple Podcasts")) { model.importApplePodcasts() }
                Button(L("Обновить RSS", "Refresh RSS")) { model.refreshPodcasts() }
                if let toast = model.toast { Text(toast.text).foregroundStyle(.secondary) }
            } header: {
                Text(L("Подкасты", "Podcasts"))
            } footer: {
                Text(L("При первом запуске с пустой медиатекой Cadence читает историю из Apple Podcasts. Повторная синхронизация не меняет базу Apple.",
                       "An empty Cadence library loads Apple Podcasts history automatically. Sync reads the Apple library without changing it."))
            }
            .disabled(model.isUpdatingPodcasts)
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettingsView: View {
    @EnvironmentObject private var model: AppModel

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? L("локальная сборка", "local build")
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Theme.musicAccent, Theme.podcastAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "waveform")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .padding(.top, 12)

            Text(L("Версия \(appVersion) · нативная медиатека Apple Music", "Version \(appVersion) · native Apple Music library"))
                .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                aboutRow("music.note", L("Music играет через Music.app и AppleScript.", "Music plays via Music.app and AppleScript."))
                aboutRow("mic.fill", L("Публичные подкасты играют в Cadence.", "Public podcasts play in Cadence."))
                aboutRow("lock.shield", L("Без телеметрии и внешних серверов.", "No telemetry or external servers."))
                aboutRow("bolt.fill", L("SwiftUI + AppKit. Без Electron.", "SwiftUI + AppKit. No Electron."))
            }
            .padding(.top, 8)

            Spacer()

            Text(L(
                "Cadence не аффилирован с Apple. Apple Music и Apple Podcasts — товарные знаки Apple Inc.",
                "Cadence is not affiliated with Apple. Apple Music and Apple Podcasts are trademarks of Apple Inc."
            ))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func aboutRow(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.musicAccent)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 28)
    }
}
