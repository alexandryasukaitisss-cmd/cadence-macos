import Foundation
import XCTest
@testable import CadenceCore

final class CadenceLinkRouterTests: XCTestCase {
    func testDualDeliveryDeduplicatesAcrossInterleavedLinksButAllowsReopen() throws {
        let start = ContinuousClock.now
        let first = try XCTUnwrap(URL(string: "music://music.apple.com/us/song/123"))
        let second = try XCTUnwrap(URL(string: "music://music.apple.com/us/song/456"))
        var receipts = CadenceLinkReceipts()
        XCTAssertTrue(receipts.accept(first, at: start))
        XCTAssertTrue(receipts.accept(second, at: start + .milliseconds(200)))
        XCTAssertFalse(receipts.accept(first, at: start + .milliseconds(799)))
        XCTAssertTrue(receipts.accept(first, at: start + .milliseconds(800)))
        XCTAssertFalse(receipts.accept(second, at: start + .milliseconds(801)))
    }

    private func url(_ value: String) -> URL { URL(string: value)! }

    private func wrap(_ inner: URL) -> URL {
        // encodeURIComponent-style encoding, including any query delimiters and existing percent escapes.
        let escaped = inner.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        return url("cadence://open?url=" + escaped)
    }

    func testMusicLinksKeepInnermostURLAndTrackSelection() {
        for scheme in ["https", "music", "musics", "itms", "itmss"] {
            let album = url("\(scheme)://music.apple.com/tr/album/name/123?i=456&l=en")
            let expected = CadenceIncomingLink.musicSong(songID: "456", albumID: "123", storefront: "tr", originalURL: album)
            XCTAssertEqual(CadenceLinkRouter.parse(album), expected)
            XCTAssertEqual(CadenceLinkRouter.parse(wrap(wrap(album))), expected)
        }
        let legacy = url("https://itunes.apple.com/us/album/demo/id123?i=456")
        XCTAssertEqual(CadenceLinkRouter.parse(legacy), .musicSong(songID: "456", albumID: "123", storefront: "us", originalURL: legacy))
        let song = url("https://music.apple.com/us/song/demo/456")
        XCTAssertEqual(CadenceLinkRouter.parse(song), .musicSong(songID: "456", albumID: nil, storefront: "us", originalURL: song))
    }

    func testAlbumArtistAndPlaylist() {
        let album = url("https://geo.music.apple.com/album/123")
        XCTAssertEqual(CadenceLinkRouter.parse(album), .musicAlbum(albumID: "123", storefront: nil, originalURL: album))
        let artist = url("music://music.apple.com/GB/artist/artist-name/987")
        XCTAssertEqual(CadenceLinkRouter.parse(artist), .musicArtist(artistID: "987", storefront: "gb", originalURL: artist))
        let list = url("https://music.apple.com/br/playlist/my%20mix/pl.u-AB12")
        XCTAssertEqual(CadenceLinkRouter.parse(wrap(list)), .musicPlaylist(playlistID: "pl.u-AB12", slug: "my mix", storefront: "br", originalURL: list))
    }

    func testPodcastsPreserveEpisodeAndFeedMetadata() {
        for scheme in ["https", "podcasts", "podcast"] {
            let show = url("\(scheme)://podcasts.apple.com/us/podcast/show/id1492099371?i=1000123456789")
            XCTAssertEqual(CadenceLinkRouter.parse(show), .podcastShow(collectionID: "1492099371", episodeID: "1000123456789", storefront: "us", originalURL: show))
        }
        for scheme in ["feed", "podcast"] {
            let feed = url("\(scheme)://example.org:8443/path%20here?key=a%2Bb")
            XCTAssertEqual(CadenceLinkRouter.parse(feed), .podcastFeed(feedURL: url("https://example.org:8443/path%20here?key=a%2Bb")))
        }
        let atom = url("https://example.org/show.rss?format=audio")
        XCTAssertEqual(CadenceLinkRouter.parse(atom), .podcastFeed(feedURL: atom))
        XCTAssertEqual(CadenceLinkRouter.parse(wrap(atom)), .podcastFeed(feedURL: atom))
        let opaque = url("https://example.org/listen?channel=abc")
        XCTAssertEqual(CadenceLinkRouter.parse(opaque), .unsupported(opaque))
        XCTAssertEqual(CadenceLinkRouter.parsePasted(opaque), .podcastFeed(feedURL: opaque))
        XCTAssertEqual(CadenceLinkRouter.parsePasted(wrap(opaque)), .unsupported(wrap(opaque)))
    }

    func testRejectsUntrustedHostsMalformedIDsAndAmbiguousWrappers() {
        for invalid in ["music://other.example/album/123", "https://music.apple.com.example.org/us/song/123",
                        "https://user@music.apple.com/song/123", "file:///tmp/file.rss", "feed:///no-host",
                        "https://music.apple.com/search", "https://music.apple.com/song/id-3",
                        "https://music.apple.com/song/１２", "https://music.apple.com/album/12?i=abc",
                        "https://music.apple.com/album/123?i=1&i=2", "https://podcasts.apple.com/song/123",
                        "cadence://open?url=javascript%3Aalert(1)", "cadence://open?url=a&url=b",
                        "cadence://wrong?url=https://music.apple.com/song/123"] {
            let input = url(invalid)
            XCTAssertEqual(CadenceLinkRouter.parse(input), .unsupported(input), invalid)
        }
        let tooDeep = wrap(wrap(wrap(url("https://music.apple.com/song/123"))))
        XCTAssertEqual(CadenceLinkRouter.parse(tooDeep), .unsupported(tooDeep))
        let unsupportedPage = url("https://music.apple.com/browse")
        XCTAssertEqual(CadenceLinkRouter.parsePasted(unsupportedPage), .unsupported(unsupportedPage))
    }
}
