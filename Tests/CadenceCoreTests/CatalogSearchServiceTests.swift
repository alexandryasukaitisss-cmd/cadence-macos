import XCTest
@testable import CadenceCore

final class CatalogSearchServiceTests: XCTestCase {
    // MARK: - Fixtures

    private var songFixture: Data {
        Data(
            """
            {
              "resultCount": 2,
              "results": [
                {
                  "wrapperType": "track",
                  "kind": "song",
                  "trackId": 1440926883,
                  "trackName": "Go Easy",
                  "artistName": "Dua Lipa",
                  "collectionName": "Radical Optimism",
                  "collectionId": 1440926870,
                  "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/song-100x100bb.jpg",
                  "trackViewUrl": "https://music.apple.com/album/1440926870?i=1440926883",
                  "previewUrl": "https://is1-ssl.mzstatic.com/audio/preview.m4a",
                  "releaseDate": "2024-05-03T07:00:00Z"
                },
                {
                  "wrapperType": "track",
                  "kind": "music-video",
                  "trackId": 777,
                  "trackName": "Video",
                  "artistName": "Someone"
                }
              ]
            }
            """.utf8
        )
    }

    private var albumFixture: Data {
        Data(
            """
            {
              "resultCount": 1,
              "results": [
                {
                  "wrapperType": "collection",
                  "collectionType": "Album",
                  "collectionId": 1440926870,
                  "collectionName": "Radical Optimism",
                  "artistName": "Dua Lipa",
                  "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/album-100x100bb.jpg",
                  "collectionViewUrl": "https://music.apple.com/album/1440926870",
                  "releaseDate": "2024-05-03T07:00:00Z",
                  "trackCount": 11
                }
              ]
            }
            """.utf8
        )
    }

    private var podcastFixture: Data {
        Data(
            """
            {
              "resultCount": 2,
              "results": [
                {
                  "wrapperType": "track",
                  "kind": "podcast",
                  "trackId": 120034348,
                  "collectionId": 120034348,
                  "collectionName": "The Daily",
                  "artistName": "The New York Times",
                  "artworkUrl600": "https://is1-ssl.mzstatic.com/image/thumb/daily-600x600bb.jpg",
                  "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/daily-100x100bb.jpg",
                  "collectionViewUrl": "https://podcasts.apple.com/podcast/the-daily/id120034348",
                  "releaseDate": "2026-01-05T05:00:00Z",
                  "feedUrl": "https://example.test/daily.xml",
                  "trackCount": 999
                },
                {
                  "wrapperType": "track",
                  "kind": "podcast",
                  "trackId": 998877,
                  "collectionId": 998877,
                  "trackName": "Minimal Cast",
                  "artistName": "Minimal Media",
                  "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/minimal-100x100bb.jpg",
                  "trackViewUrl": "https://podcasts.apple.com/podcast/minimal/id998877"
                }
              ]
            }
            """.utf8
        )
    }

    private static let emptyFixture = Data(#"{"resultCount":0,"results":[]}"#.utf8)

    /// Serves fixture JSON by the request's `entity` parameter, the way the real
    /// API serves a different result set per entity. No network is involved.
    private final class MockCatalogLoader: CatalogDataLoading, @unchecked Sendable {
        private let lock = NSLock()
        private let dataByEntity: [String: Data]
        private let response: URLResponse
        private var capturedRequests: [URLRequest] = []

        init(dataByEntity: [String: Data], response: URLResponse) {
            self.dataByEntity = dataByEntity
            self.response = response
        }

        var requests: [URLRequest] {
            lock.lock()
            defer { lock.unlock() }
            return capturedRequests
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            lock.withLock { capturedRequests.append(request) }

            let entity = request.url.flatMap { url in
                URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first { $0.name == "entity" }?
                    .value
            }
            let data = dataByEntity[entity ?? ""] ?? CatalogSearchServiceTests.emptyFixture
            return (data, response)
        }
    }

    /// The service and its mock loader, so tests can inspect captured requests.
    private func makeService(
        dataByEntity: [String: Data] = [:],
        status: Int = 200,
        response: URLResponse? = nil,
        country: String = "pl"
    ) throws -> (service: CatalogSearchService, loader: MockCatalogLoader) {
        let urlResponse: URLResponse
        if let response {
            urlResponse = response
        } else {
            urlResponse = try XCTUnwrap(
                HTTPURLResponse(
                    url: URL(string: "https://itunes.apple.com/search")!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: nil
                )
            )
        }
        let loader = MockCatalogLoader(dataByEntity: dataByEntity, response: urlResponse)
        let service = CatalogSearchService(loader: loader, country: country)
        return (service, loader)
    }

    private func isoDate(_ string: String) -> Date? {
        ISO8601DateFormatter().date(from: string)
    }

    private func queryValues(of request: URLRequest) throws -> [String: String] {
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = try XCTUnwrap(components.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    // MARK: - Mapping

    func testSearchMusicMapsSongFieldsAndSkipsVideos() async throws {
        let (service, loader) = try makeService(dataByEntity: ["song": songFixture])

        let items = try await service.searchMusic(term: "go easy", limit: 10)

        XCTAssertEqual(loader.requests.count, 1)
        XCTAssertEqual(items.count, 1)
        let song = try XCTUnwrap(items.first)
        XCTAssertEqual(song.kind, .song)
        XCTAssertEqual(song.id, "1440926883")
        XCTAssertEqual(song.title, "Go Easy")
        XCTAssertEqual(song.artist, "Dua Lipa")
        XCTAssertEqual(song.collectionName, "Radical Optimism")
        XCTAssertEqual(song.artworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/song-100x100bb.jpg")
        XCTAssertEqual(song.largeArtworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/song-600x600bb.jpg")
        XCTAssertEqual(song.viewURL?.absoluteString, "https://music.apple.com/album/1440926870?i=1440926883")
        XCTAssertEqual(song.previewURL?.absoluteString, "https://is1-ssl.mzstatic.com/audio/preview.m4a")
        XCTAssertEqual(song.releaseDate, isoDate("2024-05-03T07:00:00Z"))
        XCTAssertNil(song.trackCount)
    }

    func testSearchPodcastsMapsPodcastFields() async throws {
        let (service, _) = try makeService(dataByEntity: ["podcast": podcastFixture])

        let items = try await service.searchPodcasts(term: "daily", limit: 15)

        XCTAssertEqual(items.count, 2)
        let daily = try XCTUnwrap(items.first { $0.title == "The Daily" })
        XCTAssertEqual(daily.kind, .podcast)
        XCTAssertEqual(daily.id, "120034348")
        XCTAssertEqual(daily.artist, "The New York Times")
        XCTAssertEqual(daily.artworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/daily-600x600bb.jpg")
        XCTAssertEqual(daily.viewURL?.absoluteString, "https://podcasts.apple.com/podcast/the-daily/id120034348")
        XCTAssertNil(daily.previewURL)
        XCTAssertEqual(daily.releaseDate, isoDate("2026-01-05T05:00:00Z"))
        XCTAssertEqual(daily.trackCount, 999)
        XCTAssertEqual(daily.feedURL?.absoluteString, "https://example.test/daily.xml")

        // The minimal entry falls back to artworkUrl100 and trackViewUrl.
        let minimal = try XCTUnwrap(items.first { $0.title == "Minimal Cast" })
        XCTAssertEqual(minimal.artworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/minimal-100x100bb.jpg")
        XCTAssertEqual(minimal.viewURL?.absoluteString, "https://podcasts.apple.com/podcast/minimal/id998877")
        XCTAssertNil(minimal.feedURL)
        XCTAssertNil(minimal.releaseDate)
        XCTAssertNil(minimal.trackCount)
    }

    func testPodcastLookupUsesCollectionID() async throws {
        let (service, loader) = try makeService(dataByEntity: ["podcast": podcastFixture])
        let item = try await service.lookupPodcast(collectionID: 120034348)
        XCTAssertEqual(item?.feedURL?.absoluteString, "https://example.test/daily.xml")
        let request = try XCTUnwrap(loader.requests.first)
        XCTAssertEqual(request.url?.path, "/lookup")
        XCTAssertEqual(try queryValues(of: request)["id"], "120034348")
    }

    func testOldCatalogItemsDecodeWithoutFeedURL() throws {
        let data = Data(#"{"id":"1","kind":"podcast","title":"Show","artist":"Host"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(CatalogItem.self, from: data).feedURL)
    }

    func testSearchAlbumsMapsAlbumFields() async throws {
        let (service, _) = try makeService(dataByEntity: ["album": albumFixture])

        let items = try await service.searchAlbums(term: "radical", limit: 5)

        XCTAssertEqual(items.count, 1)
        let album = try XCTUnwrap(items.first)
        XCTAssertEqual(album.kind, .album)
        XCTAssertEqual(album.id, "1440926870")
        XCTAssertEqual(album.title, "Radical Optimism")
        XCTAssertEqual(album.artist, "Dua Lipa")
        XCTAssertEqual(album.largeArtworkURL?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/album-600x600bb.jpg")
        XCTAssertEqual(album.viewURL?.absoluteString, "https://music.apple.com/album/1440926870")
        XCTAssertNil(album.previewURL)
        XCTAssertEqual(album.releaseDate, isoDate("2024-05-03T07:00:00Z"))
        XCTAssertEqual(album.trackCount, 11)
    }

    func testLookupUsesRequestedStorefrontAndRequiresExactID() async throws {
        let (service, loader) = try makeService(dataByEntity: ["": songFixture], country: "gb")
        let song = try await service.lookupItem(id: "1440926883", country: "TR")
        XCTAssertEqual(song?.kind, .song)
        let request = try XCTUnwrap(loader.requests.first)
        XCTAssertEqual(request.url?.host, "itunes.apple.com")
        XCTAssertEqual(request.url?.path, "/lookup")
        XCTAssertEqual(try queryValues(of: request), ["id": "1440926883", "country": "tr"])
        let unrelated = try await service.lookupItem(id: "123")
        XCTAssertNil(unrelated)
        XCTAssertEqual(try queryValues(of: XCTUnwrap(loader.requests.last))["country"], "gb")
    }

    func testLookupInvalidIDOrStorefrontDoesNotSendRequest() async throws {
        let (service, loader) = try makeService()
        for (id, country) in [("", "us"), ("0", "us"), ("1,2", "us"), ("3", "u1")] {
            do {
                _ = try await service.lookupItem(id: id, country: country)
                XCTFail("Expected invalid lookup")
            } catch CatalogSearchError.invalidResponse {}
        }
        XCTAssertTrue(loader.requests.isEmpty)
    }

    func testLookupArtistCanonicalIdentityAndMatch() async throws {
        let fixture = Data(#"{"resultCount":2,"results":[{"wrapperType":"artist","artistId":8,"artistName":"Björk","artistLinkUrl":"https://music.apple.com/is/artist/bjork/8?uo=4"},{"wrapperType":"artist","artistId":9,"artistName":"Other"}]}"#.utf8)
        let (service, _) = try makeService(dataByEntity: ["": fixture])
        let first = try await service.lookupItem(id: "8")
        let artist = try XCTUnwrap(first)
        XCTAssertTrue(artist.isLookupArtist)
        XCTAssertEqual(artist.title, "Björk")
        let second = try await service.lookupItem(id: "9")
        XCTAssertEqual(second?.viewURL?.absoluteString, "https://music.apple.com/artist/9")
        let index = linkLibrary
        guard case let .artist(match) = index.match(catalogItem: artist) else { return XCTFail("Expected artist") }
        XCTAssertEqual(match.name, "BJORK")
    }

    func testLookupAlbumAndMatchWithNormalizedAlbumArtist() async throws {
        let (service, _) = try makeService(dataByEntity: ["": albumFixture])
        let result = try await service.lookupItem(id: "1440926870")
        XCTAssertEqual(result?.kind, .album)
        let album = CatalogItem(id: "7", kind: .album, title: " DAYLIGHT ", artist: "Björk")
        guard case let .album(match) = linkLibrary.match(catalogItem: album) else { return XCTFail("Expected album") }
        XCTAssertEqual(match.title, "Daylight")
        XCTAssertNil(linkLibrary.match(catalogItem: CatalogItem(id: "7", kind: .album, title: "Daylight", artist: "Other")))
    }

    func testMatchSongRequiresNormalizedTitleAndArtistAndDisambiguatesEditions() {
        let index = linkLibrary
        func song(_ title: String, _ artist: String, _ collection: String? = nil) -> CatalogItem {
            CatalogItem(id: "999", kind: .song, title: title, artist: artist, collectionName: collection)
        }
        XCTAssertNil(index.match(catalogItem: song("Night", "Wrong")))
        XCTAssertNil(index.match(catalogItem: song("Night", "")))
        XCTAssertNil(index.match(catalogItem: song("Nigh", "BJORK")))
        XCTAssertNil(index.match(catalogItem: song("Night", "BJORK")))
        guard case let .track(track) = index.match(catalogItem: song(" NIGHT ", "Björk", "DAYLIGHT")) else {
            return XCTFail("Expected the requested edition")
        }
        XCTAssertEqual(track.id, 1)
    }

    private var linkLibrary: MusicLibraryIndex {
        let tracks = ["Daylight", "Live"].enumerated().map { index, album in
            MusicTrack(id: index + 1, persistentID: String(index + 1), title: "Night", artist: "BJORK",
                       album: album, albumArtist: "BJORK", duration: 180)
        }
        return MusicLibraryIndex(snapshot: .init(tracks: tracks, playlists: []))
    }

    // MARK: - Request encoding

    func testRequestEncodingAndParameters() async throws {
        let (service, loader) = try makeService(dataByEntity: ["song": songFixture], country: "us")

        _ = try await service.searchMusic(term: "Дуа Липа & Friends", limit: 7)

        let request = try XCTUnwrap(loader.requests.first)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.host, "itunes.apple.com")
        XCTAssertEqual(url.path, "/search")
        XCTAssertEqual(request.timeoutInterval, 10)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")

        let values = try queryValues(of: request)
        XCTAssertEqual(values["term"], "Дуа Липа & Friends")
        XCTAssertEqual(values["media"], "music")
        XCTAssertEqual(values["entity"], "song")
        XCTAssertEqual(values["limit"], "7")
        XCTAssertEqual(values["country"], "us")
        // Non-ASCII and reserved characters must be percent-encoded on the wire.
        XCTAssertTrue(url.absoluteString.contains("%D0%94"))
        XCTAssertTrue(url.absoluteString.contains("%26"))
    }

    func testPodcastRequestUsesPodcastEntityAndDefaults() async throws {
        let (service, loader) = try makeService(dataByEntity: ["podcast": podcastFixture])

        _ = try await service.searchPodcasts(term: "daily")

        let request = try XCTUnwrap(loader.requests.first)
        let values = try queryValues(of: request)
        XCTAssertEqual(values["media"], "podcast")
        XCTAssertEqual(values["entity"], "podcast")
        XCTAssertEqual(values["limit"], "20")
        XCTAssertEqual(values["country"], "pl")
    }

    // MARK: - Errors

    func testHTTPStatusThrows() async throws {
        let (service, _) = try makeService(status: 403)

        do {
            _ = try await service.searchMusic(term: "x")
            XCTFail("Expected httpStatus error")
        } catch let error as CatalogSearchError {
            guard case let .httpStatus(code) = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertEqual(code, 403)
        }
    }

    func testNonHTTPResponseThrowsInvalidResponse() async throws {
        let plain = URLResponse(
            url: URL(string: "https://itunes.apple.com/search")!,
            mimeType: nil,
            expectedContentLength: -1,
            textEncodingName: nil
        )
        let (service, _) = try makeService(response: plain)

        do {
            _ = try await service.searchPodcasts(term: "x")
            XCTFail("Expected invalidResponse error")
        } catch let error as CatalogSearchError {
            guard case .invalidResponse = error else { return XCTFail("Wrong error: \(error)") }
        }
    }

    func testMalformedJSONThrowsDecoding() async throws {
        let (service, _) = try makeService(dataByEntity: ["song": Data("{ not json".utf8)])

        do {
            _ = try await service.searchMusic(term: "x")
            XCTFail("Expected decoding error")
        } catch let error as CatalogSearchError {
            guard case let .decoding(message) = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertFalse(message.isEmpty)
        }
    }

    func testEmptyCatalogResponseDecodesToEmptyList() async throws {
        let (service, _) = try makeService()

        let items = try await service.searchMusic(term: "nothing")

        XCTAssertTrue(items.isEmpty)
    }
}
