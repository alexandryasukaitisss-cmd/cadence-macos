import CadenceCore
import SwiftUI

struct QueueDrawerView: View {
    private enum Tab { case queue, recent }
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var playback: PlaybackCoordinator
    @State private var tab = Tab.queue

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker(L("Раздел очереди", "Queue section"), selection: $tab) {
                    Text(L("Очередь", "Queue")).tag(Tab.queue)
                    Text(L("Недавние", "Recent")).tag(Tab.recent)
                }.pickerStyle(.segmented).labelsHidden()
                IconButton(systemName: "xmark", help: L("Закрыть очередь", "Close queue"), size: 24) { model.showQueueDrawer = false }
            }.padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if tab == .queue { queueContent } else { historyContent }
                }.padding(12)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .frame(width: 296)
    }

    @ViewBuilder private var queueContent: some View {
        if !playback.queue.playingFrom.isEmpty || !playback.queue.upNext.isEmpty {
            HStack {
                if !playback.queue.playingFrom.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Источник", "Playing from")).font(.caption).foregroundStyle(.secondary)
                        Text(playback.queue.playingFrom).font(.callout.weight(.medium)).lineLimit(2)
                    }
                }
                Spacer()
                if !playback.queue.upNext.isEmpty {
                    Button(L("Очистить", "Clear")) { playback.clearUpNext() }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("Очистить предстоящую очередь", "Clear up next"))
                }
            }.padding(.bottom, 8)
        }
        section(L("Сейчас играет", "Now playing"))
        if let item = playback.queue.current {
            QueueItemLabel(item: item)
        } else if let snapshot = playback.snapshot {
            HStack {
                ArtworkImage(image: snapshot.artwork, seed: snapshot.artworkKey, size: 34, cornerRadius: 6, systemImage: snapshot.source.icon)
                VStack(alignment: .leading) {
                    Text(snapshot.title).lineLimit(1)
                    Text(snapshot.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(snapshot.duration.musicDurationText).font(.caption).monospacedDigit()
            }.padding(5)
        } else { hint(L("Ничего не играет", "Nothing playing")) }

        section(L("Далее", "Up next") + " · " + String(playback.queue.upNext.count))
        if playback.queue.upNext.isEmpty {
            hint(L("Добавьте песню или выпуск через меню «В очередь».", "Use Add to Queue on a song or episode."))
        }
        ForEach(playback.queue.upNext) { item in
            UpcomingQueueRow(item: item)
        }
    }

    @ViewBuilder private var historyContent: some View {
        section(L("История очереди", "Queue history"))
        if playback.queue.history.isEmpty { hint(L("Здесь появятся предыдущие треки и выпуски.", "Previous songs and episodes appear here.")) }
        ForEach(Array(playback.queue.history.reversed())) { item in
            HStack(spacing: 4) {
                Button { replay(item) } label: { QueueItemLabel(item: item) }
                    .buttonStyle(.plain)
                    .help(L("Играть сейчас", "Play now"))
                Menu {
                    Button(L("Играть сейчас", "Play now")) { replay(item) }
                    Button(L("Играть следующим", "Play next")) { playback.playNext(item.payload) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("Действия: \(item.payload.rowTitle)", "Actions: \(item.payload.rowTitle)"))
            }
        }
    }

    private func replay(_ item: CadenceQueueItem) {
        playback.playNow(item.payload, context: L("Недавние", "Recent"))
    }
    private func section(_ title: String) -> some View {
        Text(title).font(.headline).monospacedDigit().padding(.top, 8).accessibilityAddTraits(.isHeader)
    }
    private func hint(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
    }
}

private struct UpcomingQueueRow: View {
    let item: CadenceQueueItem
    @EnvironmentObject private var playback: PlaybackCoordinator
    @State private var hovered = false
    @State private var dropTarget = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            Button { playback.jumpToUpNext(queueID: item.id) } label: { QueueItemLabel(item: item) }
                .buttonStyle(.plain).focused($focused)
                .help(L("Перейти к элементу", "Jump to this item"))
            if hovered || focused {
                IconButton(systemName: "xmark", help: L("Удалить из очереди", "Remove from queue"), size: 20) { remove() }
            }
            Menu {
                Button(L("Выше", "Move up")) { move(-1) }.disabled(!canMove(-1))
                Button(L("Ниже", "Move down")) { move(1) }.disabled(!canMove(1))
                Divider()
                Button(L("Удалить из очереди", "Remove from queue")) { remove() }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("Действия: \(item.payload.rowTitle)", "Actions: \(item.payload.rowTitle)"))
        }
        .background(hovered ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if dropTarget { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1) }
        }
        .onHover { hovered = $0 }
        .draggable(item.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard ids.count == 1, let id = UUID(uuidString: ids[0]), id != item.id,
                  let from = playback.queue.upNext.firstIndex(where: { $0.id == id }),
                  let to = playback.queue.upNext.firstIndex(where: { $0.id == item.id }) else { return false }
            playback.moveUpNext(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
            return true
        } isTargeted: { dropTarget = $0 }
    }

    private func canMove(_ delta: Int) -> Bool {
        guard let i = playback.queue.upNext.firstIndex(where: { $0.id == item.id }) else { return false }
        return playback.queue.upNext.indices.contains(i + delta)
    }
    private func move(_ delta: Int) {
        guard canMove(delta), let i = playback.queue.upNext.firstIndex(where: { $0.id == item.id }) else { return }
        playback.moveUpNext(fromOffsets: IndexSet(integer: i), toOffset: delta < 0 ? i - 1 : i + 2)
    }
    private func remove() { playback.removeFromUpNext(queueID: item.id) }
}

private extension CadenceQueueItem.Payload {
    var rowTitle: String {
        switch self { case .music(let track): return track.title; case .podcast(let ep): return ep.title }
    }
}

private struct QueueItemLabel: View {
    let item: CadenceQueueItem
    @EnvironmentObject private var artwork: ArtworkStore
    @State private var cover: NSImage?

    var body: some View {
        let data = details
        HStack(spacing: 7) {
            ArtworkImage(image: cover, seed: data.key, size: 32, cornerRadius: 6, systemImage: data.source.icon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.payload.rowTitle).font(.callout.weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    Circle().fill(data.source.accent).frame(width: 5, height: 5)
                    Text(data.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 2)
            Text(data.duration.musicDurationText).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(4).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(data.source.title), \(item.payload.rowTitle), \(data.subtitle), \(data.duration.musicDurationText)")
        .task(id: item.payload) {
            switch item.payload {
            case .music(let track):
                cover = artwork.cachedImage(for: track.artworkKey)
                if cover == nil {
                    let result = await artwork.image(forAlbumKey: track.artworkKey, trackID: track.id)
                    if !Task.isCancelled { cover = result }
                }
            case .podcast(let ep):
                cover = artwork.cachedRemoteImage(url: ep.artworkURL)
                if cover == nil {
                    let result = await artwork.remoteImage(url: ep.artworkURL)
                    if !Task.isCancelled { cover = result }
                }
            }
        }
    }
    private var details: (source: PlaybackSource, subtitle: String, key: String, duration: Double) {
        switch item.payload {
        case .music(let track): return (.music, track.displayArtist, track.artworkKey, track.duration)
        case .podcast(let ep): return (.podcasts, ep.showTitle, ep.id, ep.duration)
        }
    }
}
