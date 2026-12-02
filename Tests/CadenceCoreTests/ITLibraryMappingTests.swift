import XCTest
import iTunesLibrary
@testable import CadenceCore

final class ITLibraryMappingTests: XCTestCase {
    func testPersistentIDsPreserveUnsignedBitsAndLeadingZeros() {
        XCTAssertEqual(ITLibraryMapping.hex(0xab), "00000000000000AB")
        XCTAssertEqual(ITLibraryMapping.hex(.max), "FFFFFFFFFFFFFFFF")
    }

    func testIntegerIDsArePositiveUniqueAndIndependentOfEnumerationOrder() {
        let keys: [UInt64] = [0, 1, 2, 1 << 63, (1 << 63) | 2, .max]
        let ids = ITLibraryMapping.trackIDs(keys + [2])
        XCTAssertEqual(Set(ids.values).count, keys.count)
        XCTAssertTrue(ids.values.allSatisfy { $0 > 0 })
        XCTAssertEqual(ids[2], 2)
        XCTAssertEqual(ids, ITLibraryMapping.trackIDs(keys.reversed()))
    }

    func testEmptyUserAndFavoritePlaylistsRemainVisible() {
        let playlists = [MusicPlaylist(name: "New", trackCount: 0),
                         MusicPlaylist(name: "Favourite Songs", trackCount: 0),
                         MusicPlaylist(name: "Movies", trackCount: 2, specialKind: "Movies")]
        let index = MusicLibraryIndex(snapshot: .init(tracks: [], playlists: playlists))
        XCTAssertEqual(Set(index.userPlaylists.map(\.name)), ["New", "Favourite Songs"])
    }

    func testSystemMediaPlaylistsDoNotReachHomeAndSidebar() throws {
        let cases: [(UInt, String)] = [(50, "Домашние видео"), (53, "ТВ и фильмы"), (5, "Tones"),
            (14, "Voice Memos"), (26, "iTunes U"), (51, "Apps"), (0, "My Mix"), (52, "Favourite Songs")]
        let playlists = try cases.map { raw, name in
            let kind = try XCTUnwrap(ITLibDistinguishedPlaylistKind(rawValue: raw))
            return MusicPlaylist(name: name, trackCount: 0,
                                 specialKind: ITLibraryMapping.specialKind(kind, primary: false))
        }
        let index = MusicLibraryIndex(snapshot: .init(tracks: [], playlists: playlists))
        XCTAssertEqual(Set(index.userPlaylists.map(\.name)), ["My Mix", "Favourite Songs"])
    }

    func testPlaylistClassificationRetainsFavoritesAndOrdinaryPlaylists() {
        XCTAssertEqual(ITLibraryMapping.specialKind(ITLibDistinguishedPlaylistKind(rawValue: 0)!, primary: true), "Library")
        for (kind, expected): (UInt, String) in [
            (3, "Music"), (2, "TV Shows"), (1, "Movies"), (7, "Podcasts"),
            (47, "Music Videos"), (49, "Music Videos"), (4, "Audiobooks"),
            (50, "Movies"), (53, "TV Shows"), (52, "none"), (0, "none")
        ] {
            XCTAssertEqual(ITLibraryMapping.specialKind(ITLibDistinguishedPlaylistKind(rawValue: kind)!, primary: false), expected)
        }
    }
}
