import Foundation

/// Typed calls to the provider, the iOS twin of the Android catalog wrappers.
struct Catalog: Sendable {
    let runtime: ProviderRuntime

    /// Resolution is bounded well below the provider's 60 s default so a bad connection fails fast
    /// instead of stalling playback (YouTubeDataSource.kt RESOLVE_TIMEOUT_MS).
    static let resolveTimeout: TimeInterval = 15

    func searchSongs(_ query: String, cursor: String? = nil) async throws -> SongPage {
        try await runtime.call("search", params: params(["query": query, "kind": "songs", "cursor": cursor]), as: SongPage.self)
    }

    func searchArtists(_ query: String, cursor: String? = nil) async throws -> ArtistPage {
        try await runtime.call("search", params: params(["query": query, "kind": "artists", "cursor": cursor]), as: ArtistPage.self)
    }

    func searchAlbums(_ query: String, cursor: String? = nil) async throws -> AlbumPage {
        try await runtime.call("search", params: params(["query": query, "kind": "albums", "cursor": cursor]), as: AlbumPage.self)
    }

    func searchSuggestions(_ query: String) async throws -> [String] {
        try await runtime.call("searchSuggestions", params: ["query": query], as: [String].self)
    }

    func searchVideos(_ query: String, cursor: String? = nil) async throws -> VideoPage {
        try await runtime.call("searchVideos", params: params(["query": query, "cursor": cursor]), as: VideoPage.self)
    }

    func artistVideos(_ id: String, cursor: String? = nil) async throws -> VideoPage {
        try await runtime.call("artistVideos", params: params(["id": id, "cursor": cursor]), as: VideoPage.self)
    }

    func resolveMusicVideo(_ song: YouTubeSong) async throws -> MusicVideoMatch {
        let payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(song))
        return try await runtime.call("resolveMusicVideo", params: ["song": payload],
                                      timeout: Self.resolveTimeout, as: MusicVideoMatch.self)
    }

    /// The provider returns the same signed byte-range descriptor as audio plus a height.
    func resolveVideo(_ id: String, cellular: Bool, renew: Bool) async throws -> ResolvedAudio {
        let stream = try await runtime.call("resolveVideo", params: [
            "id": id, "quality": cellular ? 360 : 1080, "renew": renew,
        ], timeout: Self.resolveTimeout, as: ResolvedAudio.self)
        guard stream.mime.lowercased().hasPrefix("video/mp4"), ProviderHTTP.isAllowed(URL(string: stream.url)) else {
            throw ProviderError.invalidResponse
        }
        return stream
    }

    func album(_ id: String) async throws -> YouTubeAlbumDetail {
        try await runtime.call("album", params: ["id": id], as: YouTubeAlbumDetail.self)
    }

    func artist(_ id: String) async throws -> YouTubeArtistProfile {
        try await runtime.call("artist", params: ["id": id], as: YouTubeArtistProfile.self)
    }

    func artistSongs(_ id: String, cursor: String? = nil) async throws -> SongPage {
        try await runtime.call("artistSongs", params: params(["id": id, "cursor": cursor]), as: SongPage.self)
    }

    func artistReleases(_ id: String, kind: String, cursor: String? = nil) async throws -> AlbumPage {
        try await runtime.call("artistReleases", params: params(["id": id, "kind": kind, "cursor": cursor]), as: AlbumPage.self)
    }

    func resolve(_ videoId: String, renew: Bool) async throws -> ResolvedAudio {
        do {
            return try await runtime.call("resolve", params: ["id": videoId, "renew": renew], timeout: Self.resolveTimeout, as: ResolvedAudio.self)
        } catch {
            if case let ProviderError.provider(code, _, _) = error, let code,
               ["HUMAN_CHECK", "LOGIN_REQUIRED", "UNAVAILABLE", "UNSUPPORTED_FORMAT"].contains(code) {
                await MainActor.run { AccessSeriesView.record(code, id: videoId) }
            }
            throw error
        }
    }

    func recommendations(seed: YouTubeSong, excluded: [String], year: Int) async throws -> RecommendationsResponse {
        let seedData = try JSONEncoder().encode(seed)
        guard let seedObject = try JSONSerialization.jsonObject(with: seedData) as? [String: Any] else {
            throw ProviderError.invalidResponse
        }
        return try await runtime.call(
            "recommendations",
            params: [
                "seed": seedObject,
                "excluded": excluded,
                "year": year,
            ],
            as: RecommendationsResponse.self
        )
    }

    func spotifyMatch(
        title: String,
        artists: [String],
        album: String? = nil,
        durationMs: Int64? = nil,
        isrc: String? = nil
    ) async throws -> SpotifyMatchResponse {
        var track: [String: Any] = [
            "title": title,
            "artists": artists,
        ]
        if let album { track["album"] = album }
        if let durationMs { track["durationMs"] = durationMs }
        if let isrc { track["isrc"] = isrc }
        return try await runtime.call("spotifyMatch", params: ["track": track], as: SpotifyMatchResponse.self)
    }

    private func params(_ values: [String: Any?]) -> [String: Any] {
        values.compactMapValues { $0 }
    }
}

struct VideoPage: Codable, Sendable {
    let videos: [YouTubeSong]
    let nextCursor: String?
}

struct MusicVideoMatch: Codable, Equatable, Sendable {
    let videoId: String?
    let duration: Double?
    let kind: String?
}

/// `openfy.recommendations` result: candidate songs and albums for one seed artist.
struct RecommendationsResponse: Codable, Equatable, Sendable {
    let songs: [YouTubeSong]
    let albums: [YouTubeAlbum]
}

/// Classification returned by `openfy.spotifyMatch`.
enum SpotifyMatchStatus: String, Codable, Equatable, Sendable {
    case matched
    case review
    case missing
}

/// `openfy.spotifyMatch` result: confidence status, best match, and up to three review candidates.
struct SpotifyMatchResponse: Codable, Equatable, Sendable {
    let status: SpotifyMatchStatus
    let song: YouTubeSong?
    let candidates: [YouTubeSong]
    let score: Double

    private enum CodingKeys: String, CodingKey {
        case status
        case song
        case candidates
        case score
    }

    init(
        status: SpotifyMatchStatus,
        song: YouTubeSong? = nil,
        candidates: [YouTubeSong] = [],
        score: Double = 0
    ) {
        self.status = status
        self.song = song
        self.candidates = candidates
        self.score = score
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(SpotifyMatchStatus.self, forKey: .status)
        song = try container.decodeIfPresent(YouTubeSong.self, forKey: .song)
        candidates = try container.decodeIfPresent([YouTubeSong].self, forKey: .candidates) ?? []
        score = try container.decodeIfPresent(Double.self, forKey: .score) ?? 0
    }
}
