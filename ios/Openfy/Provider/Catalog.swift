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

    func album(_ id: String) async throws -> YouTubeAlbumDetail {
        try await runtime.call("album", params: ["id": id], as: YouTubeAlbumDetail.self)
    }

    func artist(_ id: String) async throws -> YouTubeArtistProfile {
        try await runtime.call("artist", params: ["id": id], as: YouTubeArtistProfile.self)
    }

    func resolve(_ videoId: String, renew: Bool) async throws -> ResolvedAudio {
        try await runtime.call("resolve", params: ["id": videoId, "renew": renew], timeout: Self.resolveTimeout, as: ResolvedAudio.self)
    }

    private func params(_ values: [String: Any?]) -> [String: Any] {
        values.compactMapValues { $0 }
    }
}
