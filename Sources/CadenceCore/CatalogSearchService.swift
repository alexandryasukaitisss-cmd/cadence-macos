import Foundation

/// Searches the Apple iTunes catalog (songs, podcasts, albums) through an
/// injectable loader so tests run on fixture JSON and never touch the network.
public final class CatalogSearchService: CatalogSearching {
    /// The iTunes Search API rejects limits outside 1...200.
    private static let maximumLimit = 200

    private let loader: CatalogDataLoading
    private let country: String

    /// - Parameters:
    ///   - loader: Performs the HTTP request; inject fixtures in tests.
    ///   - country: Two-letter iTunes storefront code.
    public init(loader: CatalogDataLoading = URLSessionCatalogLoader(), country: String = "pl") {
        self.loader = loader
        self.country = country
    }

    public func searchMusic(term: String, limit: Int = 20) async throws -> [CatalogItem] {
        try await search(term: term, media: "music", entity: "song", limit: limit)
    }

    public func searchPodcasts(term: String, limit: Int = 20) async throws -> [CatalogItem] {
        try await search(term: term, media: "podcast", entity: "podcast", limit: limit)
    }

    /// Not part of `CatalogSearching`, but the mapping is needed for album artwork lookups.
    public func searchAlbums(term: String, limit: Int = 20) async throws -> [CatalogItem] {
        try await search(term: term, media: "music", entity: "album", limit: limit)
    }

    /// Look up the exact catalog identity; a related result is not a substitution.
    public func lookupItem(id: String, country: String? = nil) async throws -> CatalogItem? {
        let storefront = country ?? self.country
        guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(id), number > 0,
              storefront.utf8.count == 2, storefront.utf8.allSatisfy({
                  (65...90).contains($0) || (97...122).contains($0)
              }) else { throw CatalogSearchError.invalidResponse }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/lookup"
        components.queryItems = [URLQueryItem(name: "id", value: String(number)),
                                 URLQueryItem(name: "country", value: storefront.lowercased())]
        guard let url = components.url else { throw CatalogSearchError.invalidResponse }
        return try await fetch(url).first { $0.id == String(number) }
    }

    public func lookupPodcast(collectionID: Int) async throws -> CatalogItem? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/lookup"
        components.queryItems = [
            URLQueryItem(name: "id", value: String(collectionID)),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "country", value: country),
        ]
        guard let url = components.url else { throw CatalogSearchError.invalidResponse }
        return try await fetch(url).first { $0.kind == .podcast && $0.id == String(collectionID) }
    }

    private func search(term: String, media: String, entity: String, limit: Int) async throws -> [CatalogItem] {
        let clampedLimit = min(max(limit, 1), Self.maximumLimit)
        guard let url = Self.makeURL(term: term, media: media, entity: entity, limit: clampedLimit, country: country) else {
            throw CatalogSearchError.invalidResponse
        }

        return try await fetch(url)
    }

    private func fetch(_ url: URL) async throws -> [CatalogItem] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await loader.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CatalogSearchError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw CatalogSearchError.httpStatus(http.statusCode) }

        let decoded: CatalogSearchResponse
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            decoded = try decoder.decode(CatalogSearchResponse.self, from: data)
        } catch {
            throw CatalogSearchError.decoding(error.localizedDescription)
        }
        return decoded.results.compactMap(Self.item(from:))
    }

    /// Visible for tests: term and country go through `URLComponents`, which
    /// percent-encodes both.
    static func makeURL(term: String, media: String, entity: String, limit: Int, country: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "itunes.apple.com"
        components.path = "/search"
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: media),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
        ]
        return components.url
    }

    // MARK: - Response decoding

    private struct CatalogSearchResponse: Decodable {
        var resultCount: Int
        var results: [CatalogResult]
    }

    private struct CatalogResult: Decodable {
        var wrapperType: String?
        var kind: String?
        var artistId: Int?
        var collectionType: String?
        var artistLinkUrl: String?
        var trackId: Int?
        var collectionId: Int?
        var trackName: String?
        var collectionName: String?
        var artistName: String?
        var artworkUrl100: String?
        var artworkUrl600: String?
        var feedUrl: String?
        var trackViewUrl: String?
        var collectionViewUrl: String?
        var previewUrl: String?
        var releaseDate: Date?
        var trackCount: Int?

        /// iTunes IDs are per-entity integers; the string form is stable enough for `Identifiable`.
        var identifier: String? {
            if let trackId { return String(trackId) }
            if let collectionId { return String(collectionId) }
            return nil
        }

        func url(_ string: String?) -> URL? {
            string.flatMap(URL.init(string:))
        }

        func firstURL(_ candidates: [String?]) -> URL? {
            for candidate in candidates {
                if let url = url(candidate) { return url }
            }
            return nil
        }
    }

    /// Classifies one result: songs and podcasts by `kind`, albums by `wrapperType`.
    /// Anything else (music videos, episodes) is skipped.
    private static func item(from result: CatalogResult) -> CatalogItem? {
        if result.wrapperType == "artist" {
            guard let id = result.artistId, id > 0, let name = result.artistName, !MusicText.normalized(name).isEmpty else { return nil }
            // CatalogItem's existing Codable kind has no artist case. Preserve the
            // entity identity in a canonical artist URL, never a song or album link.
            let canonical = URL(string: "https://music.apple.com/artist/\(id)")!
            let supplied = result.url(result.artistLinkUrl)
            let url = supplied.flatMap { CatalogItem.isArtistURL($0, id: String(id)) ? $0 : nil } ?? canonical
            return CatalogItem(id: String(id), kind: .album, title: name, artist: name, viewURL: url)
        }
        guard let id = result.identifier else { return nil }
        switch result.kind ?? "" {
        case "song":
            return CatalogItem(
                id: id,
                kind: .song,
                title: result.trackName ?? "",
                artist: result.artistName ?? "",
                collectionName: result.collectionName,
                artworkURL: result.firstURL([result.artworkUrl100, result.artworkUrl600]),
                viewURL: result.url(result.trackViewUrl),
                previewURL: result.url(result.previewUrl),
                releaseDate: result.releaseDate,
                trackCount: nil
            )
        case "podcast":
            return CatalogItem(
                id: id,
                kind: .podcast,
                title: result.collectionName ?? result.trackName ?? "",
                artist: result.artistName ?? "",
                collectionName: nil,
                artworkURL: result.firstURL([result.artworkUrl600, result.artworkUrl100]),
                viewURL: result.firstURL([result.collectionViewUrl, result.trackViewUrl]),
                previewURL: nil,
                releaseDate: result.releaseDate,
                trackCount: result.trackCount,
                feedURL: result.url(result.feedUrl)
            )
        default:
            guard result.wrapperType == "collection", result.collectionType == "Album" else { return nil }
            return CatalogItem(
                id: id,
                kind: .album,
                title: result.collectionName ?? "",
                artist: result.artistName ?? "",
                collectionName: nil,
                artworkURL: result.firstURL([result.artworkUrl100, result.artworkUrl600]),
                viewURL: result.url(result.collectionViewUrl),
                previewURL: nil,
                releaseDate: result.releaseDate,
                trackCount: result.trackCount
            )
        }
    }
}


extension CatalogItem {
    /// Artist lookups use an official artist URL rather than expanding the persisted Kind schema.
    public var isLookupArtist: Bool {
        kind == .album && viewURL.map { Self.isArtistURL($0, id: id) } == true
    }

    fileprivate static func isArtistURL(_ url: URL, id: String) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              ["music.apple.com", "itunes.apple.com"].contains(url.host?.lowercased() ?? "") else { return false }
        let parts = url.path.split(separator: "/")
        let path = parts.first?.count == 2 ? Array(parts.dropFirst()) : Array(parts)
        return (path.count == 2 || path.count == 3) && path.first == "artist" &&
            (path.last == Substring(id) || path.last == Substring("id" + id))
    }
}
