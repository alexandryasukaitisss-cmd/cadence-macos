import SwiftUI

struct SpotifastTopBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var playback: PlaybackCoordinator
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            control("sidebar.left", model.showSidebar ? L("Скрыть медиатеку", "Hide sidebar") : L("Показать медиатеку", "Show sidebar")) {
                model.toggleSidebar()
            }
            control("chevron.left", L("Назад", "Back")) { model.goBack() }.disabled(!model.canGoBack)
            control("chevron.right", L("Вперёд", "Forward")) { model.goForward() }.disabled(!model.canGoForward)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(L("Найти музыку или подкаст", "Search music or podcasts"), text: $model.searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.escape) {
                        if model.searchText.isEmpty { searchFocused = false } else { model.searchText = "" }
                        return .handled
                    }
                if !model.searchText.isEmpty {
                    control("xmark.circle.fill", L("Очистить поиск", "Clear search")) {
                        model.searchText = ""; searchFocused = true
                    }
                } else {
                    Text("⌘K").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: 420).frame(height: 30)
            .background(.primary.opacity(0.065), in: Capsule())
            .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor : .clear))
            Spacer(minLength: 4)
            let count = playback.queue.upNext.count
            control("list.bullet", L("Очередь: \(count)", "Queue: \(count)")) { model.showQueueDrawer.toggle() }
                .foregroundStyle(model.showQueueDrawer ? Color.accentColor : .primary)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text(count > 99 ? "99+" : String(count)).font(.system(size: 9, weight: .bold)).monospacedDigit()
                            .padding(.horizontal, 3).background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            control("pip", L("Мини-плеер", "Mini Player")) { model.toggleMiniPlayer() }
            SettingsLink {
                Image(systemName: "gearshape").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(L("Настройки", "Settings")).help(L("Настройки", "Settings"))
        }
        .padding(.leading, 76).padding(.trailing, 14)
        .frame(height: 50)
        .background(.bar)
        .onChange(of: model.musicDestination) { _, destination in
            if destination != .search { searchFocused = false }
        }
        .onChange(of: model.searchFocusToken) { _, _ in searchFocused = true }
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}
