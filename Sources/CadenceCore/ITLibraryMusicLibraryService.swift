import AppKit
import iTunesLibrary

enum ITLibraryMapping {
    static func hex(_ value: UInt64) -> String {
        String(format: "%016llX", value)
    }

    /// The public model uses positive Ints; the framework uses all 64 bits.
    /// Reserve natural IDs first, then resolve collisions in persistent-ID order.
    static func trackIDs(_ values: [UInt64]) -> [UInt64: Int] {
        let sorted = Set(values).sorted()
        var ids: [UInt64: Int] = [:]
        var used = Set<Int>()
        var collisions: [UInt64] = []
        for value in sorted {
            let id = Int(value & UInt64(Int.max))
            if id != 0, used.insert(id).inserted {
                ids[value] = id
            } else {
                collisions.append(value)
            }
        }
        var spare = 1
        for value in collisions {
            while used.contains(spare) { spare += 1 }
            ids[value] = spare
            spare += 1
        }
        return ids
    }

    static func specialKind(_ kind: ITLibDistinguishedPlaylistKind, primary: Bool) -> String {
        if primary { return "Library" }
        // Stable values from ITLibPlaylist.h: Swift importer case names differ across SDKs.
        switch kind.rawValue {
        case 3: return "Music"
        case 1, 50: return "Movies"
        case 2, 53: return "TV Shows"
        case 7, 14, 22, 26: return "Podcasts" // Also excludes voice recordings and iTunes U.
        case 4, 5: return "Audiobooks" // Books and ringtones share a non-song filter bucket.
        case 51: return "Library" // Applications: a system collection, not a user playlist.
        case 47, 49: return "Music Videos"
        default: return "none"
        }
    }
}

/// All framework objects (including lazily loaded artwork) stay on this actor.
/// Refresh replaces the index and its originating library together.
public actor ITLibraryMusicLibraryService: MusicLibraryProviding {
    private let cache: MusicLibraryCache?
    private var library: ITLibrary?
    public private(set) var usingScriptSnapshot = false
    private var artworkItems: [Int: ITLibMediaItem] = [:]

    public init(cache: MusicLibraryCache? = nil) {
        self.cache = cache
    }

    public func loadLibrary() async throws -> MusicLibraryLoadResult {
        try await loadLibrary(allowAppleScriptFallback: false)
    }

    public func loadLibrary(allowAppleScriptFallback: Bool) async throws -> MusicLibraryLoadResult {
        try Task.checkCancellation()
        usingScriptSnapshot = false
        do {
            let snapshot = try readNative()
            do {
                try cache?.write(snapshot)
                return MusicLibraryLoadResult(snapshot: snapshot, isStale: false)
            } catch {
                return MusicLibraryLoadResult(snapshot: snapshot, isStale: false, warning: error.localizedDescription)
            }
        } catch {
            // Cached AppleScript database IDs are not necessarily native track IDs.
            artworkItems.removeAll()
            library = nil
            let nativeError = error
            if allowAppleScriptFallback {
                // Don't mix playlist IDs from a native cache with script database IDs.
                let script = AppleScriptMusicLibraryService(launchMusicIfNeeded: false)
                do {
                    let result = try await script.loadLibrary()
                    usingScriptSnapshot = !result.isStale
                    try? cache?.write(result.snapshot)
                    return result
                } catch {
                    if error is CancellationError { throw error }
                    if let cached = cache?.read() {
                        return MusicLibraryLoadResult(snapshot: cached, isStale: true,
                            warning: "\(nativeError.localizedDescription) / \(error.localizedDescription)")
                    }
                    throw error
                }
            }
            if let cached = cache?.read() {
                return MusicLibraryLoadResult(snapshot: cached, isStale: true, warning: nativeError.localizedDescription)
            }
            throw nativeError
        }
    }

    private func readNative() throws -> MusicLibrarySnapshot {
        let lib = try ITLibrary(apiVersion: "1.0")
        let songs = lib.allMediaItems.filter { $0.mediaKind.rawValue == 2 /* ITLibMediaItemMediaKindSong */ }
        let ids = ITLibraryMapping.trackIDs(songs.map { $0.persistentID.uint64Value })
        var favorites = Set<UInt64>()
        let playlists = lib.allPlaylists.map { playlist in
            var tracks: [Int] = []
            let isFavorite = playlist.distinguishedKind.rawValue == 52 /* ITLibDistinguishedPlaylistKindLovedSongs */
            for item in playlist.items {
                let key = item.persistentID.uint64Value
                guard let id = ids[key] else { continue }
                tracks.append(id)
                if isFavorite { favorites.insert(key) }
            }
            let result = MusicPlaylist(persistentID: ITLibraryMapping.hex(playlist.persistentID.uint64Value),
                name: playlist.name, trackCount: tracks.count,
                specialKind: ITLibraryMapping.specialKind(playlist.distinguishedKind, primary: playlist.isPrimary),
                isFolder: playlist.kind == .folder, trackIDs: tracks)
            if !isFavorite && result.isFavoriteSongs {
                favorites.formUnion(playlist.items.map { $0.persistentID.uint64Value })
            }
            return result
        }
        var items: [Int: ITLibMediaItem] = [:]
        let tracks = songs.compactMap { item -> MusicTrack? in
            let key = item.persistentID.uint64Value
            guard let id = ids[key], items[id] == nil else { return nil }
            items[id] = item
            return MusicTrack(id: id, persistentID: ITLibraryMapping.hex(key), title: item.title,
                artist: item.artist?.name ?? "", album: item.album.title ?? "", albumArtist: item.album.albumArtist ?? "",
                duration: Double(item.totalTime) / 1000, trackNumber: Int(clamping: item.trackNumber),
                discNumber: Int(clamping: item.album.discNumber), year: Int(clamping: item.year), genre: item.genre,
                playedCount: Int(clamping: item.playCount), favorited: favorites.contains(key) || item.rating >= 80,
                kind: item.kind ?? "", dateAdded: item.addedDate, playedDate: item.lastPlayedDate)
        }
        library = lib
        artworkItems = items
        return MusicLibrarySnapshot(tracks: tracks, playlists: playlists, musicVersion: lib.applicationVersion)
    }

    fileprivate func artworkData(for id: Int) -> Data? {
        guard let artwork = artworkItems[id]?.artwork else { return nil }
        if let data = artwork.imageData, !data.isEmpty { return data }
        return artwork.image?.tiffRepresentation
    }
}

public final class ITLibraryMusicArtworkService: MusicArtworkProviding, Sendable {
    private let library: ITLibraryMusicLibraryService

    public init(library: ITLibraryMusicLibraryService) {
        self.library = library
    }

    public func artworkData(for trackID: Int) async throws -> Data? {
        await library.artworkData(for: trackID)
    }
}
