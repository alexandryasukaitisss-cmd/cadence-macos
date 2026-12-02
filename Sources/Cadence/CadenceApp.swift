import AppKit
import CadenceCore
import SwiftUI

@main
struct CadenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared
    @StateObject private var updater = GitHubCommitUpdater(
        repository: "alexandryasukaitisss-cmd/cadence-macos",
        bundleName: "Cadence.app",
        executableName: "Cadence"
    )

    var body: some Scene {
        Window("Cadence", id: "main") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.playback)
                .environmentObject(model.music)
                .environmentObject(model.artwork)
                .environmentObject(updater)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            CadenceCommands(model: model, updater: updater)
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(model.playback)
                .environmentObject(model.music)
                .environmentObject(model.artwork)
                .environmentObject(updater)
        }

        MenuBarExtra {
            MenuBarPanel()
                .environmentObject(model)
                .environmentObject(model.playback)
                .environmentObject(model.music)
                .environmentObject(updater)
        } label: {
            Label("Cadence", systemImage: menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIcon: String {
        model.playback.snapshot?.isPlaying == true ? "waveform" : "music.note"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty, event.charactersIgnoringModifiers == " " else {
                return event
            }
            if let responder = NSApp.keyWindow?.firstResponder {
                let name = String(describing: type(of: responder))
                if responder is NSTextView || name.contains("WKContent") || name.contains("TextField") {
                    return event
                }
            }
            NotificationCenter.default.post(name: .cadenceTogglePlayback, object: nil)
            return nil
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { AppModel.shared.handleIncomingURL(url) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        return true
    }
}

struct CadenceCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: GitHubCommitUpdater
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.system.rawValue

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("Открыть ссылку…", "Open Link…")) { model.presentOpenLink() }
                .keyboardShortcut("l", modifiers: .command)
        }
        CommandGroup(after: .appInfo) {
            if let candidate = updater.availableUpdate {
                Button(L("Обновить до коммита \(candidate.shortSHA)…", "Update to Commit \(candidate.shortSHA)…")) {
                    updater.installAvailableUpdate()
                }
            } else {
                Button(L("Проверить обновления…", "Check for Updates…")) {
                    updater.checkForUpdates(manual: true)
                    model.openSettings()
                }
            }
        }

        CommandMenu(L("Воспроизведение", "Playback")) {
            Button(model.playback.snapshot?.isPlaying == true ? L("Пауза", "Pause") : L("Играть", "Play")) {
                model.togglePlayPause()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Button(L("Следующий трек", "Next Track")) { model.nextTrack() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button(L("Предыдущий трек", "Previous Track")) { model.previousTrack() }
                .keyboardShortcut(.leftArrow, modifiers: .command)

            Divider()

            Button(model.showMiniPlayer ? L("Скрыть мини-плеер", "Hide Mini Player") : L("Показать мини-плеер", "Show Mini Player")) {
                model.toggleMiniPlayer()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Button(L("Показать текущий трек в Music", "Reveal Current Track in Music")) {
                model.playback.revealCurrentInMusic()
            }
        }

        CommandMenu(L("Переход", "Navigate")) {
            Button(L("Главная", "Home")) { model.selectMusic(.home) }
                .keyboardShortcut("1", modifiers: .command)
            Button(L("Подкасты", "Podcasts")) { model.selectSource(.podcasts) }
                .keyboardShortcut("2", modifiers: .command)

            Divider()

            Button(L("Поиск в медиатеке", "Search Library")) { model.focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
            Button(L("Искать в Cadence", "Search Cadence")) { model.focusSearch() }
                .keyboardShortcut("k", modifiers: .command)
            Button(L("Командная палитра", "Command Palette")) { model.togglePalette() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button(L("Назад", "Back")) { model.goBack() }
                .keyboardShortcut("[", modifiers: .command).disabled(!model.canGoBack)
            Button(L("Вперёд", "Forward")) { model.goForward() }
                .keyboardShortcut("]", modifiers: .command).disabled(!model.canGoForward)
            Button(L("Очередь", "Queue")) { model.showQueueDrawer.toggle() }
                .keyboardShortcut("u", modifiers: .command)

            Divider()

            Button(L("Сторона А на N минут", "Side A for N Minutes")) {
                model.selectMusic(.sideA)
            }
            .keyboardShortcut("3", modifiers: .command)
            Button(L("Песни", "Songs")) { model.selectMusic(.songs) }
            Button(L("Альбомы", "Albums")) { model.selectMusic(.albums) }
            Button(L("Исполнители", "Artists")) { model.selectMusic(.artists) }
            Button(L("Плейлисты", "Playlists")) { model.selectMusic(.playlists) }

            Divider()

            Button(model.showSidebar ? L("Скрыть боковое меню", "Hide Sidebar") : L("Показать боковое меню", "Show Sidebar")) {
                model.toggleSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)

            Button(L("Обновить медиатеку", "Refresh Library")) {
                Task { await model.refreshLibrary() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }
    }
}

private struct MenuBarPanel: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var playback: PlaybackCoordinator
    @EnvironmentObject private var updater: GitHubCommitUpdater
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.system.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Theme.musicAccent, Theme.podcastAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text("Cadence")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if let source = playback.snapshot?.source {
                    Text(source.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(source.accent)
                }
            }

            if let snapshot = playback.snapshot {
                HStack(spacing: 10) {
                    ArtworkImage(
                        image: snapshot.artwork,
                        seed: snapshot.artworkKey,
                        size: 48,
                        cornerRadius: 8,
                        systemImage: snapshot.source == .music ? "music.note" : "mic.fill"
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snapshot.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(snapshot.subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Button {
                        playback.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                    }
                    .accessibilityLabel(L("Предыдущий", "Previous"))
                    Button {
                        playback.toggle()
                    } label: {
                        Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 24, height: 24)
                            .background(snapshot.source.accent, in: Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel(snapshot.isPlaying ? L("Пауза", "Pause") : L("Играть", "Play"))
                    Button {
                        playback.next()
                    } label: {
                        Image(systemName: "forward.fill")
                    }
                    .accessibilityLabel(L("Следующий", "Next"))
                    Spacer()
                    Text("\(snapshot.position.musicDurationText) / \(snapshot.duration.musicDurationText)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(L("Ничего не играет", "Nothing playing"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Button(L("Открыть Cadence", "Open Cadence")) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
            }
            Button(model.showMiniPlayer ? L("Скрыть мини-плеер", "Hide Mini Player") : L("Показать мини-плеер", "Show Mini Player")) {
                model.toggleMiniPlayer()
            }
            Button(L("Настройки…", "Settings…")) {
                model.openSettings()
            }
            if let candidate = updater.availableUpdate {
                Button(L("Обновить до \(candidate.shortSHA)…", "Update to \(candidate.shortSHA)…")) {
                    updater.installAvailableUpdate()
                }
            }
            Divider()
            Button(L("Выйти из Cadence", "Quit Cadence")) {
                NSApp.terminate(nil)
            }
        }
        .id(appLanguageRaw)
        .padding(12)
        .frame(width: 300)
    }
}
