import Foundation

/// Latest release highlight for an artist detail page.
struct ArtistLatestRelease: Equatable, Sendable {
    let album: YouTubeAlbum
    let isSingle: Bool

    var kindLabel: String {
        isSingle ? "Single / EP" : "Álbum"
    }
}

/// Album or artist detail page state: header metadata, tracks, discography, and similar artists.
@MainActor
final class DetailModel: ObservableObject {
    enum Target: Hashable {
        case album(id: String, title: String)
        case artist(id: String, name: String)
    }

    let target: Target
    @Published private(set) var title: String
    @Published private(set) var subtitle = ""
    @Published private(set) var artwork: String?
    @Published private(set) var banner: String?
    @Published private(set) var descriptionText: String?
    @Published private(set) var songs: [YouTubeSong] = []
    /// Album detail only: artists credited on the album.
    @Published private(set) var albumArtists: [YouTubeArtistRef] = []
    /// Album detail only: release year.
    @Published private(set) var albumYear: Int?
    /// Artist detail only: studio albums (separated from singles/EPs).
    @Published private(set) var albums: [YouTubeAlbum] = []
    /// Artist detail only: singles and EPs (separated from studio albums).
    @Published private(set) var singles: [YouTubeAlbum] = []
    /// Artist detail only: related artists ("Fans también escuchan").
    @Published private(set) var similarArtists: [YouTubeArtist] = []
    /// Artist detail only: latest release by year across albums and singles.
    @Published private(set) var latestRelease: ArtistLatestRelease?
    /// Artist detail only: whether additional popular songs can be loaded.
    @Published private(set) var hasMoreSongs = false
    @Published private(set) var isLoadingMoreSongs = false
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var errorMessage: String?

    private let catalog: Catalog
    private var artistSongsCursor: String?
    /// A saved album opens with its stored tracks when YouTube Music cannot answer.
    private let storedAlbum: @MainActor (String) -> YouTubeAlbumDetail?

    init(target: Target, catalog: Catalog, storedAlbum: @escaping @MainActor (String) -> YouTubeAlbumDetail? = { _ in nil }) {
        self.storedAlbum = storedAlbum
        self.target = target
        self.catalog = catalog
        switch target {
        case let .album(_, title): self.title = title
        case let .artist(_, name): self.title = name
        }
    }

    /// Total duration of all loaded songs in seconds.
    var totalDurationSeconds: Double {
        songs.compactMap(\.duration).filter { $0.isFinite && $0 > 0 }.reduce(0, +)
    }

    /// Human-readable Spanish duration summary matching Android ("40 min", "1 h 5 min").
    var formattedTotalDuration: String {
        Self.formatCollectionDuration(totalDurationSeconds)
    }

    /// Album metadata line: "Álbum · 2026 · 7 canciones · 26 min".
    var albumMetadataSummary: String {
        var parts: [String] = ["Álbum"]
        if let albumYear {
            parts.append(String(albumYear))
        }
        if !songs.isEmpty {
            parts.append(songs.count == 1 ? "1 canción" : "\(songs.count) canciones")
        }
        let duration = formattedTotalDuration
        if !duration.isEmpty {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch target {
            case let .album(id, _):
                let album: YouTubeAlbumDetail
                do {
                    album = try await catalog.album(id)
                } catch {
                    guard !Task.isCancelled, let stored = storedAlbum(id) else { throw error }
                    album = stored
                }
                title = album.title
                albumArtists = album.artists
                albumYear = album.year
                subtitle = [
                    album.artists.map(\.name).joined(separator: ", "),
                    album.year.map(String.init),
                ]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
                artwork = album.artwork
                descriptionText = Self.trimmedNonEmpty(album.description)
                // Album tracks inherit the album cover and album metadata when omitted.
                let enriched = album.songs.map { song in
                    YouTubeSong(
                        videoId: song.videoId,
                        title: song.title,
                        artists: song.artists,
                        album: song.album ?? album.title,
                        artwork: song.artwork ?? album.artwork,
                        duration: song.duration,
                        artistRefs: song.artistRefs ?? (album.artists.isEmpty ? nil : album.artists),
                        albumId: song.albumId ?? album.id,
                        videoType: song.videoType,
                        trackNumber: song.trackNumber
                    )
                }
                songs = SearchCatalogLogic.deduplicateSongs(enriched)
                hasLoaded = true

            case let .artist(id, _):
                let artist = try await catalog.artist(id)
                title = artist.name
                subtitle = "Artista"
                artwork = artist.artwork
                banner = artist.banner
                descriptionText = Self.trimmedNonEmpty(artist.description)
                songs = SearchCatalogLogic.deduplicateSongs(artist.topSongs)
                let separated = Self.separateReleases(albums: artist.albums, singles: artist.singles)
                albums = separated.albums
                singles = separated.singles
                latestRelease = Self.selectLatestRelease(albums: separated.albums, singles: separated.singles)
                similarArtists = SearchCatalogLogic.deduplicateArtists(artist.similar ?? [])
                artistSongsCursor = nil
                hasMoreSongs = artist.expandable?.songs == true
                hasLoaded = true
            }
        } catch {
            errorMessage = catalogMessage(error)
        }
    }

    /// Loads additional popular songs for an artist when expandable.
    func loadMoreArtistSongs() async {
        guard case let .artist(id, _) = target, hasMoreSongs, !isLoadingMoreSongs else { return }
        isLoadingMoreSongs = true
        defer { isLoadingMoreSongs = false }
        do {
            let page = try await catalog.artistSongs(id, cursor: artistSongsCursor)
            songs = SearchCatalogLogic.deduplicateSongs(songs + page.songs)
            artistSongsCursor = page.nextCursor
            hasMoreSongs = page.nextCursor != nil
        } catch {
            // Keep existing songs intact; user can tap again to retry.
        }
    }

    // MARK: - Pure helpers (internal for unit tests)

    /// Separates studio albums from singles/EPs, removing duplicates within and across both lists.
    nonisolated static func separateReleases(
        albums: [YouTubeAlbum],
        singles: [YouTubeAlbum]
    ) -> (albums: [YouTubeAlbum], singles: [YouTubeAlbum]) {
        let uniqueAlbums = SearchCatalogLogic.deduplicateAlbums(albums)
        let albumIds = Set(uniqueAlbums.map(\.id))
        let uniqueSingles = SearchCatalogLogic.deduplicateAlbums(singles).filter { !albumIds.contains($0.id) }
        return (uniqueAlbums, uniqueSingles)
    }

    /// Picks the most recent release by year across albums and singles.
    nonisolated static func selectLatestRelease(
        albums: [YouTubeAlbum],
        singles: [YouTubeAlbum]
    ) -> ArtistLatestRelease? {
        let candidates: [ArtistLatestRelease] =
            albums.map { ArtistLatestRelease(album: $0, isSingle: false) } +
            singles.map { ArtistLatestRelease(album: $0, isSingle: true) }
        guard !candidates.isEmpty else { return nil }
        return candidates.max { lhs, rhs in
            let leftYear = lhs.album.year ?? Int.min
            let rightYear = rhs.album.year ?? Int.min
            if leftYear != rightYear {
                return leftYear < rightYear
            }
            // Prefer albums over singles when both share the same year.
            return lhs.isSingle && !rhs.isSingle
        }
    }

    /// Formats total duration in seconds into Spanish concise form ("26 min", "1 h 5 min").
    nonisolated static func formatCollectionDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let totalMinutes = max(1, Int((seconds / 60.0).rounded()))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 && minutes > 0 {
            return "\(hours) h \(minutes) min"
        }
        if hours > 0 {
            return "\(hours) h"
        }
        return "\(minutes) min"
    }

    /// Returns the track number to display for an album track at `index` (1-based fallback).
    nonisolated static func trackNumber(for song: YouTubeSong, at index: Int) -> Int {
        if let number = song.trackNumber, number > 0 {
            return number
        }
        return index + 1
    }

    nonisolated private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
