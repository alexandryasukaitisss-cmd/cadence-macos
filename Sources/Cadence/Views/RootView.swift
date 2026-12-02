import AppKit
import CadenceCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.system.rawValue
    @Environment(\.openWindow) private var openWindow
    @State private var didAppear = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                SpotifastTopBar()
                Divider()
                HStack(spacing: 0) {
                    if model.showSidebar {
                        SpotifastSidebarView().frame(width: 248)
                        Divider()
                    }
                    MusicLibraryView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.showQueueDrawer {
                        Divider()
                        QueueDrawerView().frame(width: 296)
                    }
                }
                Divider()
                NowPlayingBar(music: model.music)
            }
            .id(appLanguageRaw)
            .background(Color(nsColor: .windowBackgroundColor))

            if let toast = model.toast {
                Text(toast.text)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
                    .padding(.bottom, Theme.playerHeight + 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if model.isPalettePresented {
                CommandPaletteOverlay()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(.easeOut(duration: 0.16), value: model.toast?.id)
        .animation(.easeOut(duration: 0.14), value: model.isPalettePresented)
        .frame(minWidth: 980, minHeight: 680)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowConfigurator())
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showOpenLink) { OpenLinkSheet().environmentObject(model) }
        .onOpenURL { model.handleIncomingURL($0) }
        .onAppear {
            let open = openWindow
            model.openMainWindow = { open(id: "main") }
            guard !didAppear else { return }
            didAppear = true
            DebugSupport.log("RootView.onAppear")
            model.bootstrap()
            DebugSupport.scheduleSnapshotIfRequested()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cadenceFocusSearch)) { _ in
            model.focusSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cadenceTogglePlayback)) { _ in
            model.togglePlayPause()
        }

    }
}

extension Notification.Name {
    static let cadenceFocusSearch = Notification.Name("CadenceFocusSearch")
    static let cadenceTogglePlayback = Notification.Name("CadenceTogglePlayback")
}

private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.title = "Cadence"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = .windowBackgroundColor
            window.minSize = NSSize(width: 980, height: 680)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct OpenLinkSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var input = ""

    private var validURL: URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines),
                            encodingInvalidCharacters: false) else { return nil }
        if case .unsupported = CadenceLinkRouter.parsePasted(url) { return nil }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Открыть ссылку", "Open Link")).font(.title2.bold())
            Text(L("Вставьте ссылку Apple Music, Apple Podcasts или адрес RSS-ленты.",
                   "Paste an Apple Music link, an Apple Podcasts link, or an RSS feed address."))
            TextField(L("Адрес ссылки", "Link address"), text: $input).focused($focused)
            if !input.isEmpty && validURL == nil {
                Text(L("Этот адрес не поддерживается.", "This address isn’t supported.")).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L("Отмена", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Открыть", "Open")) {
                    guard let url = validURL else { return }
                    dismiss()
                    model.handleIncomingURL(url, pasted: true)
                }.keyboardShortcut(.defaultAction).disabled(validURL == nil)
            }
        }.padding(20).frame(width: 440).onAppear { focused = true }
    }
}
