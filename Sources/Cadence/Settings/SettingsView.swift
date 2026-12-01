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

            Section(L("Горячие клавиши", "Keyboard Shortcuts")) {
                shortcutRow(L("Командная палитра", "Command Palette"), "⌘K")
                shortcutRow(L("Поиск в медиатеке", "Search Library"), "⌘F")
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
                    "Cadence управляет Music через AppleScript. Доступ к медиатеке требует разрешения Automation; веб-каталог Apple Music в WKWebView не используется.",
                    "Cadence controls Music via AppleScript. Library access requires Automation permission; no WKWebView Apple Music catalog is used."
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
    var body: some View {
        Form {
            Section {
                Button(L("Открыть Apple Podcasts", "Open Apple Podcasts")) {
                    if let url = URL(string: "https://podcasts.apple.com/") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            } header: {
                Text("Apple Podcasts")
            } footer: {
                Text(L(
                    "Cadence не встраивает веб-плеер и не принимает данные аккаунта Apple. Кнопка открывает официальный каталог в браузере по умолчанию. Встроенный плеер и синхронизация подписок появятся после отдельной проверки сценария входа.",
                    "Cadence does not embed a web player or collect Apple Account credentials. The button opens the official catalog in your default browser."
                ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettingsView: View {
    @EnvironmentObject private var model: AppModel

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.2.6"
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
                aboutRow("mic.fill", L("Подкасты открываются в браузере, без встроенного входа.", "Podcasts open in your browser with no embedded login."))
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
