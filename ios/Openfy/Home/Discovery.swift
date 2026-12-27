import Foundation

/// Cross-platform discovery rules mirroring `shared/utils/discovery.ts` and Android's `HomeModel.kt`.
enum Discovery {
    static let version = 2
    static let maxSeeds = 3
    static let maxSongs = 12
    static let maxReleases = 12
    static let maxQuickAccess = 8
    static let maxCollections = 12
    static let homeTimeZone = TimeZone(identifier: "America/Mexico_City") ?? TimeZone(secondsFromGMT: -6 * 3600)!

    private static let esLocale = Locale(identifier: "es")
    private static let quickAccessKinds: Set<RecentContextKind> = [.playlist, .album, .artist]

    private static let bracketsRegex = try! NSRegularExpression(pattern: "\\([^)]*\\)|\\[[^\\]]*\\]", options: [])
    private static let featuringRegex = try! NSRegularExpression(pattern: "\\b(?:feat\\.?|ft\\.?|featuring)\\b.*$", options: [.caseInsensitive])
    private static let qualifiersRegex = try! NSRegularExpression(
        pattern: "\\b(?:official|oficial|audio|video|lyrics?|letra|visualizer|remaster(?:ed)?|version|single|deluxe|edition|anniversary|sped up|slowed|reverb)\\b",
        options: [.caseInsensitive]
    )
    private static let yearRegex = try! NSRegularExpression(pattern: "\\b(?:19|20)\\d{2}\\b", options: [])
    private static let topicRegex = try! NSRegularExpression(pattern: "\\s*-\\s*topic$", options: [.caseInsensitive])
    private static let nonWordRegex = try! NSRegularExpression(pattern: "[^\\p{L}\\p{N}]+", options: [])
    private static let artistSeparatorRegex = try! NSRegularExpression(pattern: "[,;]\\s*", options: [])

    /// Returns the calendar year in `America/Mexico_City` (or an explicit time zone for tests).
    static func homeYear(at date: Date = Date(), timeZone: TimeZone = homeTimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.component(.year, from: date)
    }

    /// Normalizes text by stripping combining diacritics and lowercasing in Spanish locale.
    static func normalizeText(_ value: String) -> String {
        let decomposed = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .decomposedStringWithCompatibilityMapping
        let stripped = String(decomposed.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                return false
            default:
                return true
            }
        })
        return stripped
            .lowercased(with: esLocale)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Audio/video uploads and remasters must not reintroduce an already known song.
    static func discoveryTitle(_ value: String) -> String {
        var text = normalizeText(value)
        text = replacing(bracketsRegex, in: text, with: " ")
        text = replacing(featuringRegex, in: text, with: "")
        text = replacing(qualifiersRegex, in: text, with: " ")
        text = replacing(yearRegex, in: text, with: " ")
        text = replacing(nonWordRegex, in: text, with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalizes an artist name and strips YouTube's `- Topic` channel suffix.
    static func discoveryArtist(_ value: String) -> String {
        var text = normalizeText(value)
        text = replacing(topicRegex, in: text, with: "")
        text = replacing(nonWordRegex, in: text, with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns distinct normalized artist names plus `id:<channelId>` keys for a YouTube song.
    static func discoveryArtistKeys(artists: [String], artistRefs: [YouTubeArtistRef]? = nil) -> [String] {
        var seen = Set<String>()
        var keys: [String] = []
        for artist in artists {
            let normalized = discoveryArtist(artist)
            if !normalized.isEmpty, seen.insert(normalized).inserted {
                keys.append(normalized)
            }
        }
        for ref in artistRefs ?? [] {
            if let rawId = ref.id?.trimmingCharacters(in: .whitespacesAndNewlines), !rawId.isEmpty {
                let idKey = "id:\(rawId)"
                if seen.insert(idKey).inserted {
                    keys.append(idKey)
                }
            }
        }
        return keys
    }

    /// Normalized `(artist, title)` identity keys for a remote YouTube song.
    static func songIdentities(_ song: YouTubeSong) -> [String] {
        let title = discoveryTitle(song.title)
        guard !title.isEmpty else { return [] }
        return discoveryArtistKeys(artists: song.artists, artistRefs: song.artistRefs)
            .map { "\($0)\u{001F}\(title)" }
    }

    /// Normalized `(artist, title)` identity keys for a persisted library song.
    static func discoverySongKeys(_ song: SongRecord) -> [String] {
        let title = discoveryTitle(song.title)
        guard !title.isEmpty else { return [] }
        var seen = Set<String>()
        var artistKeys: [String] = []

        if song.source == "youtube", let yt = youtubeSong(from: song) {
            for key in discoveryArtistKeys(artists: yt.artists, artistRefs: yt.artistRefs) {
                if seen.insert(key).inserted {
                    artistKeys.append(key)
                }
            }
        }
        for part in splitArtists(song.artist) {
            let normalized = discoveryArtist(part)
            if !normalized.isEmpty, seen.insert(normalized).inserted {
                artistKeys.append(normalized)
            }
        }
        if let rawId = song.artistId?.trimmingCharacters(in: .whitespacesAndNewlines), !rawId.isEmpty {
            let idKey = "id:\(rawId)"
            if seen.insert(idKey).inserted {
                artistKeys.append(idKey)
            }
        }
        return artistKeys.map { "\($0)\u{001F}\(title)" }
    }

    /// Computes known IDs, song identities, artists, and albums from a collection of songs.
    static func knownMusic(_ items: [SongRecord]) -> KnownMusic {
        var ids = Set<String>()
        var songs = Set<String>()
        var artists = Set<String>()
        var albums = Set<String>()
        var albumIds = Set<String>()

        for item in items {
            ids.insert(item.id)
            let title = discoveryTitle(item.title)
            let albumTitle: String? = {
                guard let album = item.album, !album.isEmpty, album != "YouTube Music" else { return nil }
                let normalized = discoveryTitle(album)
                return normalized.isEmpty ? nil : normalized
            }()

            var names: [String] = []
            if item.source == "youtube", let yt = youtubeSong(from: item) {
                names = discoveryArtistKeys(artists: yt.artists, artistRefs: yt.artistRefs)
            } else {
                names = splitArtists(item.artist)
                    .map(discoveryArtist)
                    .filter { !$0.isEmpty }
            }
            if let rawArtistId = item.artistId?.trimmingCharacters(in: .whitespacesAndNewlines), !rawArtistId.isEmpty {
                let idKey = "id:\(rawArtistId)"
                if !names.contains(idKey) {
                    names.append(idKey)
                }
            }

            for artist in names {
                artists.insert(artist)
                if !title.isEmpty {
                    songs.insert("\(artist)\u{001F}\(title)")
                }
                if let albumTitle {
                    albums.insert("\(artist)\u{001F}\(albumTitle)")
                }
            }

            if let rawAlbumId = item.albumId?.trimmingCharacters(in: .whitespacesAndNewlines), !rawAlbumId.isEmpty {
                albums.insert(rawAlbumId)
                albumIds.insert(rawAlbumId)
            }
        }

        return KnownMusic(
            ids: ids,
            songs: songs,
            artists: artists,
            albums: albums,
            albumIds: albumIds
        )
    }

    /// Returns `true` when `song` does not match any known song ID or normalized identity.
    static func isUnknownSong(_ song: YouTubeSong, known: KnownMusic) -> Bool {
        let id = SongRecord.youtubeId(song.videoId)
        if known.ids.contains(id) {
            return false
        }
        return !songIdentities(song).contains(where: { known.songs.contains($0) })
    }

    /// Returns `true` when `song` has at least one non-empty artist name in `artists` or `artistRefs`.
    static func hasNamedArtist(_ song: YouTubeSong) -> Bool {
        if song.artists.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return true
        }
        return song.artistRefs?.contains(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? false
    }

    /// Picks up to `limit` (default 3) YouTube songs ordered by accumulated `listenedMs` descending,
    /// without repeating an artist name or artist channel ID, and discarding seeds with no artist name.
    static func seeds(
        songs: [SongRecord],
        listening: [ListeningRecord],
        limit: Int = maxSeeds
    ) -> [SongRecord] {
        guard limit > 0 else { return [] }
        var youtubeById: [String: SongRecord] = [:]
        for song in songs where song.source == "youtube" {
            youtubeById[song.id] = song
        }

        var listenedTotals: [String: Int64] = [:]
        for row in listening {
            listenedTotals[row.songId, default: 0] += row.listenedMs
        }

        let ranked = listenedTotals
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }

        var artistIds = Set<String>()
        var artistNames = Set<String>()
        var selected: [SongRecord] = []
        selected.reserveCapacity(limit)

        for entry in ranked {
            guard selected.count < limit else { break }
            guard let song = youtubeById[entry.key] else { continue }
            guard let yt = youtubeSong(from: song), hasNamedArtist(yt) else { continue }
            let songPrimary = song.artist
                .split(separator: ",", maxSplits: 1)
                .first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let rawPrimary = (songPrimary?.isEmpty == false ? songPrimary : nil)
                ?? yt.artists.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                ?? yt.artistRefs?.first(where: { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.name
                ?? ""
            let name = discoveryArtist(rawPrimary)
            let artistId = song.artistId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if (name.isEmpty && artistId.isEmpty)
                || (!name.isEmpty && artistNames.contains(name))
                || (!artistId.isEmpty && artistIds.contains(artistId)) {
                continue
            }
            if !name.isEmpty { artistNames.insert(name) }
            if !artistId.isEmpty { artistIds.insert(artistId) }
            selected.append(song)
        }
        return selected
    }

    /// Interleaves candidate groups round-robin while removing duplicates by `key`.
    static func interleave<T, K: Hashable>(_ groups: [[T]], by key: (T) -> K) -> [T] {
        let maxCount = groups.map(\.count).max() ?? 0
        guard maxCount > 0 else { return [] }
        var seen = Set<K>()
        var result: [T] = []
        for index in 0..<maxCount {
            for group in groups {
                guard index < group.count else { continue }
                let element = group[index]
                if seen.insert(key(element)).inserted {
                    result.append(element)
                }
            }
        }
        return result
    }

    /// Interleaves album candidate groups deduplicated by `(id, year)` and excludes known album IDs.
    static func distinctAlbums(
        _ groups: [[YouTubeAlbum]],
        excludedAlbumIds: Set<String> = []
    ) -> [YouTubeAlbum] {
        struct AlbumYearKey: Hashable {
            let id: String
            let year: Int?
        }
        return interleave(groups, by: { AlbumYearKey(id: $0.id, year: $0.year) })
            .filter { album in
                let trimmed = album.id.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && !excludedAlbumIds.contains(trimmed)
            }
    }

    /// Keeps distinct albums whose release year matches `year`, capped at `limit` (default 12).
    static func currentYearReleases(
        _ albums: [YouTubeAlbum],
        year: Int = homeYear(),
        limit: Int = maxReleases
    ) -> [YouTubeAlbum] {
        guard limit > 0 else { return [] }
        var seenIds = Set<String>()
        var result: [YouTubeAlbum] = []
        result.reserveCapacity(min(limit, albums.count))
        for album in albums {
            guard result.count < limit else { break }
            let id = album.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, album.year == year else { continue }
            if seenIds.insert(id).inserted {
                result.append(album)
            }
        }
        return result
    }

    /// Builds the 2-column quick access tiles: Favorites, then recent playlists/albums/artists,
    /// then playlists. Hidden (returns empty) when fewer than 2 items remain.
    static func quickAccess(
        hasFavorites: Bool,
        recents: [RecentContext],
        playlists: [RecentContext]
    ) -> [RecentContext] {
        var seen = Set<String>()
        var items: [RecentContext] = []

        func appendIfNew(_ context: RecentContext) {
            guard items.count < maxQuickAccess else { return }
            if seen.insert(context.homeKey).inserted {
                items.append(context)
            }
        }

        if hasFavorites {
            appendIfNew(.favorites)
        }
        for recent in recents where quickAccessKinds.contains(recent.kind) {
            appendIfNew(recent)
        }
        for playlist in playlists {
            appendIfNew(playlist)
        }
        return items.count >= 2 ? items : []
    }

    /// Reconstructs a `YouTubeSong` from a persisted `SongRecord` for provider seed calls.
    static func youtubeSong(from record: SongRecord) -> YouTubeSong? {
        if let data = record.metadata.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(YouTubeSong.self, from: data),
           !decoded.videoId.isEmpty {
            return decoded
        }
        guard let videoId = record.videoId, !videoId.isEmpty else { return nil }
        let refs: [YouTubeArtistRef]? = {
            let primaryName = (record.artists.first ?? record.artist).trimmingCharacters(in: .whitespacesAndNewlines)
            if let artistId = record.artistId?.trimmingCharacters(in: .whitespacesAndNewlines), !artistId.isEmpty {
                return [YouTubeArtistRef(id: artistId, name: primaryName)]
            }
            return nil
        }()
        return YouTubeSong(
            videoId: videoId,
            title: record.title,
            artists: record.artists,
            album: record.album,
            artwork: record.artwork,
            duration: record.duration > 0 ? Double(record.duration) / 1000.0 : nil,
            artistRefs: refs,
            albumId: record.albumId
        )
    }

    // MARK: - Private helpers

    private static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func splitArtists(_ value: String) -> [String] {
        let range = NSRange(value.startIndex..., in: value)
        let matches = artistSeparatorRegex.matches(in: value, options: [], range: range)
        guard !matches.isEmpty else { return [value] }
        var parts: [String] = []
        var cursor = value.startIndex
        for match in matches {
            guard let swiftRange = Range(match.range, in: value) else { continue }
            parts.append(String(value[cursor..<swiftRange.lowerBound]))
            cursor = swiftRange.upperBound
        }
        parts.append(String(value[cursor...]))
        return parts
    }
}

/// Snapshot of known library items used by `Discovery.isUnknownSong`.
struct KnownMusic: Equatable, Sendable {
    let ids: Set<String>
    let songs: Set<String>
    let artists: Set<String>
    let albums: Set<String>
    let albumIds: Set<String>
}

/// Reactive exclusion filter mirroring Android's `DiscoveryExclusions`.
/// Known songs = playlist entries ∪ saved/favorite/local/offlineReady songs ∪ listened songs.
struct DiscoveryExclusions: Sendable {
    let collectionIds: Set<String>
    let knownIds: Set<String>
    let albumIds: Set<String>
    private let songsByKey: [String: Set<String>]

    init(
        songs: [SongRecord],
        playlists: [PlaylistRecord],
        listenedIds: Set<String>
    ) {
        var collection = Set<String>()
        for playlist in playlists {
            for entryId in playlist.entryIds {
                collection.insert(entryId)
            }
        }
        for song in songs where song.saved || song.favorite || song.source == "local" || song.offlineReady {
            collection.insert(song.id)
        }
        self.collectionIds = collection

        let known = collection.union(listenedIds)
        self.knownIds = known

        var keyMap: [String: Set<String>] = [:]
        var knownAlbums = Set<String>()
        for song in songs where known.contains(song.id) {
            for key in Discovery.discoverySongKeys(song) {
                keyMap[key, default: []].insert(song.id)
            }
            if let albumId = song.albumId?.trimmingCharacters(in: .whitespacesAndNewlines), !albumId.isEmpty {
                knownAlbums.insert(albumId)
            }
        }
        self.songsByKey = keyMap
        self.albumIds = knownAlbums
    }

    /// YouTube video IDs to pass as `excluded` to `openfy.recommendations`.
    var excludedVideoIds: [String] {
        knownIds.compactMap { id -> String? in
            guard id.hasPrefix("youtube:") else { return nil }
            let videoId = String(id.dropFirst("youtube:".count))
            return videoId.isEmpty ? nil : videoId
        }.sorted()
    }

    /// Returns `true` when `song` should be shown in suggestions.
    /// Keeps the currently playing card in place while its first listen is recorded.
    func permits(_ song: YouTubeSong, activeId: String? = nil) -> Bool {
        let songId = SongRecord.youtubeId(song.videoId)
        let allowedId: String? = {
            guard let activeId, activeId == songId, !collectionIds.contains(activeId) else { return nil }
            return activeId
        }()
        if songId != allowedId && knownIds.contains(songId) {
            return false
        }
        for key in Discovery.songIdentities(song) {
            if let matches = songsByKey[key], matches.contains(where: { $0 != allowedId }) {
                return false
            }
        }
        return true
    }
}
