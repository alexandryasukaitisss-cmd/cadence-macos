import Foundation

public struct CadenceQueueItem: Identifiable, Equatable, Sendable, Codable {
    public enum Payload: Equatable, Sendable, Codable {
        case music(MusicTrack)
        case podcast(PodcastEpisode)
    }

    public let queueID: UUID
    public var id: UUID { queueID }
    public let payload: Payload
    public init(_ payload: Payload, queueID: UUID = UUID()) {
        self.payload = payload
        self.queueID = queueID
    }
}

/// Entry identity survives navigation; playback identity changes on *every* activation.
public struct PlaybackQueue: Sendable {
    public private(set) var current: CadenceQueueItem?
    public private(set) var upNext: [CadenceQueueItem] = []
    public private(set) var history: [CadenceQueueItem] = []
    public private(set) var playingFrom = ""
    public private(set) var activeRequestID: UUID?

    public init() {}

    private mutating func activate(_ item: CadenceQueueItem?) {
        current = item
        activeRequestID = item.map { _ in UUID() }
    }

    public mutating func playNow(_ payload: CadenceQueueItem.Payload, context: String) {
        playSequence([payload], context: context)
    }

    public mutating func playSequence(_ items: [CadenceQueueItem.Payload], startIndex: Int = 0,
                                      shuffle: Bool = false, context: String) {
        guard items.indices.contains(startIndex) else { return }
        playingFrom = context
        let entries = items.map { CadenceQueueItem($0) }
        history = Array(entries.prefix(startIndex))
        upNext = Array(entries.dropFirst(startIndex + 1))
        if shuffle { upNext.shuffle() }
        activate(entries[startIndex])
    }

    public mutating func playInterruptingAndReturn(_ payload: CadenceQueueItem.Payload) {
        if let current { upNext.insert(current, at: 0) }
        activate(CadenceQueueItem(payload))
    }

    public mutating func enqueue(_ payload: CadenceQueueItem.Payload) { upNext.append(CadenceQueueItem(payload)) }
    public mutating func playNext(_ payload: CadenceQueueItem.Payload) { upNext.insert(CadenceQueueItem(payload), at: 0) }

    @discardableResult public mutating func advance() -> CadenceQueueItem? {
        if let current { history.append(current) }
        activate(upNext.isEmpty ? nil : upNext.removeFirst())
        return current
    }

    @discardableResult public mutating func advance(completing requestID: UUID) -> CadenceQueueItem? {
        guard activeRequestID == requestID else { return nil }
        return advance()
    }

    @discardableResult public mutating func previous() -> CadenceQueueItem? {
        guard let item = history.popLast() else { return nil }
        if let current { upNext.insert(current, at: 0) }
        activate(item)
        return item
    }

    @discardableResult public mutating func jumpToUpNext(queueID: UUID) -> CadenceQueueItem? {
        guard let index = upNext.firstIndex(where: { $0.id == queueID }) else { return nil }
        if let current { history.append(current) }
        history.append(contentsOf: upNext.prefix(index))
        upNext.removeFirst(index)
        activate(upNext.removeFirst())
        return current
    }

    public mutating func removeFromUpNext(queueID: UUID) { upNext.removeAll { $0.id == queueID } }
    public mutating func clearUpNext() { upNext.removeAll() }

    /// Only a permutation of the current entries is valid. Never recreate playback identities.
    public mutating func reorderUpNext(queueIDs: [UUID]) {
        let entries = Dictionary(uniqueKeysWithValues: upNext.map { ($0.id, $0) })
        guard queueIDs.count == entries.count, Set(queueIDs) == Set(entries.keys) else { return }
        upNext = queueIDs.compactMap { entries[$0] }
    }

    public mutating func moveUpNext(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard (0...upNext.count).contains(destination), offsets.allSatisfy(upNext.indices.contains) else { return }
        let moved = offsets.map { upNext[$0] }
        for index in offsets.reversed() { upNext.remove(at: index) }
        upNext.insert(contentsOf: moved, at: destination - offsets.count(in: 0..<destination))
    }
}
