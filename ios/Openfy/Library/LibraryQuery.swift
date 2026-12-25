import Foundation

/// Aggregated listening metrics for a single song.
struct SongListeningStats: Equatable, Hashable, Sendable {
    let plays: Int
    let listenedMs: Int64
}

/// Ranked song returned by listening history queries.
struct MostPlayedSong: Identifiable, Equatable, Hashable, Sendable {
    let song: SongRecord
    let plays: Int
    let listenedMs: Int64

    var id: String { song.id }

    var minutes: Int {
        Int(max(Int64(0), listenedMs) / 60_000)
    }
}

/// Aggregate listening totals for a selected period.
struct ListeningTotals: Equatable, Hashable, Sendable {
    let plays: Int
    let listenedMs: Int64

    static let zero = ListeningTotals(plays: 0, listenedMs: 0)

    var minutes: Int {
        Int(max(Int64(0), listenedMs) / 60_000)
    }
}

/// Ranked artist aggregated from listening history.
struct MostPlayedArtist: Identifiable, Equatable, Hashable, Sendable {
    let name: String
    let artistId: String?
    let artwork: String?
    let plays: Int
    let listenedMs: Int64

    var id: String {
        if let artistId, !artistId.isEmpty {
            return artistId
        }
        return name.lowercased()
    }
}

/// Combined listening history payload loaded off the main thread for "Más escuchadas".
struct MostPlayedSnapshot: Equatable, Hashable, Sendable {
    let totals: ListeningTotals
    let songs: [MostPlayedSong]
    let artists: [MostPlayedArtist]

    static let empty = MostPlayedSnapshot(totals: .zero, songs: [], artists: [])
}

/// Time windows for "Más escuchadas", matching Android's `listening` cutoffs.
enum ListeningPeriod: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case sevenDays
    case thirtyDays
    case thisYear
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sevenDays: return "7 días"
        case .thirtyDays: return "30 días"
        case .thisYear: return "Este año"
        case .all: return "Todo"
        }
    }

    /// Inclusive `YYYY-MM-DD` cutoff day for SQL `day >= ?`, or `nil` for `.all`.
    /// Cutoffs match Android: today - 6 days, today - 29 days, Jan 1 of current year, or none.
    func cutoffDay(
        relativeTo date: Date = Date(),
        timeZone: TimeZone = ListeningClock.timeZone
    ) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfToday = calendar.startOfDay(for: date)

        switch self {
        case .sevenDays:
            guard let target = calendar.date(byAdding: .day, value: -6, to: startOfToday) else {
                return Self.formatDay(startOfToday, calendar: calendar)
            }
            return Self.formatDay(target, calendar: calendar)
        case .thirtyDays:
            guard let target = calendar.date(byAdding: .day, value: -29, to: startOfToday) else {
                return Self.formatDay(startOfToday, calendar: calendar)
            }
            return Self.formatDay(target, calendar: calendar)
        case .thisYear:
            let year = calendar.component(.year, from: startOfToday)
            return String(format: "%04d-01-01", year)
        case .all:
            return nil
        }
    }

    private static func formatDay(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

/// Source filter for songs in Library.
enum LibrarySourceFilter: String, CaseIterable, Codable, Identifiable, Equatable, Hashable, Sendable {
    case all
    case local
    case youtube

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Todo"
        case .local: return "Local"
        case .youtube: return "YouTube"
        }
    }
}

/// Sort criteria for songs in Library, matching Android's FilterDialog.
enum LibrarySortOrder: String, CaseIterable, Codable, Identifiable, Equatable, Hashable, Sendable {
    case original
    case title
    case artist
    case album
    case duration
    case plays
    case minutes
    case date

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .title: return "Título"
        case .artist: return "Artista"
        case .album: return "Álbum"
        case .duration: return "Duración"
        case .plays: return "Reproducciones"
        case .minutes: return "Minutos"
        case .date: return "Fecha"
        }
    }
}

/// Sort options for local Albums and Artists sections.
enum CollectionSortOrder: String, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case alphabetical
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alphabetical: return "A–Z"
        case .dateAdded: return "Fecha de añadido"
        }
    }
}

/// Persisted filter and sort configuration for the Library songs list.
struct LibraryFilters: Codable, Equatable, Hashable, Sendable {
    static let userDefaultsKey = "openfy.library.filters.v1"

    var artist: String = ""
    var album: String = ""
    var genre: String = ""
    var source: LibrarySourceFilter = .all
    var onlyDownloaded: Bool = false
    var onlyFavorites: Bool = false
    var sortOrder: LibrarySortOrder = .original
    var descending: Bool = false

    static let `default` = LibraryFilters()

    /// True when at least one narrowing filter is active. Sort order alone does not count.
    var hasActiveFilters: Bool {
        !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || source != .all
            || onlyDownloaded
            || onlyFavorites
    }

    static func load(from defaults: UserDefaults = .standard) -> LibraryFilters {
        guard let data = defaults.data(forKey: userDefaultsKey),
              let decoded = try? JSONDecoder().decode(LibraryFilters.self, from: data)
        else {
            return .default
        }
        return decoded
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.userDefaultsKey)
    }
}

extension String {
    /// Search and filters never depend on case or accents, in any section.
    func containsFolded(_ needle: String) -> Bool {
        range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], locale: nil) != nil
    }
}

/// Pure filtering, sorting, and grouping logic for Library views.
enum LibraryQuery {
    private struct GenreMetadata: Decodable {
        let genres: [String]?
        let genre: String?
    }

    /// Extracts genre strings from a song's JSON metadata blob.
    static func genres(for song: SongRecord) -> [String] {
        guard let data = song.metadata.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(GenreMetadata.self, from: data)
        else {
            return []
        }
        var result: [String] = []
        if let list = decoded.genres {
            for item in list {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(trimmed)
                }
            }
        }
        if let single = decoded.genre?.trimmingCharacters(in: .whitespacesAndNewlines),
           !single.isEmpty,
           !result.contains(where: { $0.caseInsensitiveCompare(single) == .orderedSame }) {
            result.append(single)
        }
        return result
    }

    /// Filters and sorts `songs` according to search text, `LibraryFilters`, download states, and listening stats.
    static func filterAndSort(
        songs: [SongRecord],
        searchQuery: String = "",
        filters: LibraryFilters = .default,
        downloads: [String: DownloadRecord] = [:],
        listeningStats: [String: SongListeningStats] = [:]
    ) -> [SongRecord] {
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = filters.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAlbum = filters.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGenre = filters.genre.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered = songs.filter { song in
            if !trimmedSearch.isEmpty {
                let matchesTitle = song.title.containsFolded(trimmedSearch)
                let matchesArtist = song.artist.containsFolded(trimmedSearch)
                    || song.artists.contains(where: { $0.containsFolded(trimmedSearch) })
                let matchesAlbum = song.album?.containsFolded(trimmedSearch) ?? false
                if !(matchesTitle || matchesArtist || matchesAlbum) {
                    return false
                }
            }

            if !trimmedArtist.isEmpty {
                let matchesArtist = song.artist.containsFolded(trimmedArtist)
                    || song.artists.contains(where: { $0.containsFolded(trimmedArtist) })
                if !matchesArtist { return false }
            }

            if !trimmedAlbum.isEmpty {
                guard let album = song.album, album.containsFolded(trimmedAlbum) else {
                    return false
                }
            }

            if !trimmedGenre.isEmpty {
                let songGenres = genres(for: song)
                guard songGenres.contains(where: { $0.containsFolded(trimmedGenre) }) else {
                    return false
                }
            }

            switch filters.source {
            case .all:
                break
            case .local:
                if !song.isLocal { return false }
            case .youtube:
                if song.isLocal { return false }
            }

            if filters.onlyDownloaded {
                let isReady = song.isLocal
                    || song.offlineReady
                    || downloads[song.id]?.downloadState == .ready
                if !isReady { return false }
            }

            if filters.onlyFavorites && !song.favorite {
                return false
            }

            return true
        }

        if filters.sortOrder == .original {
            return filters.descending ? Array(filtered.reversed()) : filtered
        }

        return filtered.sorted { lhs, rhs in
            let order = compare(lhs, rhs, by: filters.sortOrder, listeningStats: listeningStats)
            if order == .orderedSame {
                return lhs.id < rhs.id
            }
            return filters.descending ? (order == .orderedDescending) : (order == .orderedAscending)
        }
    }

    private static func compare(
        _ lhs: SongRecord,
        _ rhs: SongRecord,
        by sortOrder: LibrarySortOrder,
        listeningStats: [String: SongListeningStats]
    ) -> ComparisonResult {
        switch sortOrder {
        case .original:
            return .orderedSame
        case .title:
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .artist:
            let primary = lhs.artist.localizedCaseInsensitiveCompare(rhs.artist)
            if primary != .orderedSame { return primary }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .album:
            let primary = (lhs.album ?? "").localizedCaseInsensitiveCompare(rhs.album ?? "")
            if primary != .orderedSame { return primary }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .duration:
            if lhs.duration != rhs.duration {
                return lhs.duration < rhs.duration ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .plays:
            let lPlays = listeningStats[lhs.id]?.plays ?? 0
            let rPlays = listeningStats[rhs.id]?.plays ?? 0
            if lPlays != rPlays {
                return lPlays < rPlays ? .orderedAscending : .orderedDescending
            }
            let lMs = listeningStats[lhs.id]?.listenedMs ?? 0
            let rMs = listeningStats[rhs.id]?.listenedMs ?? 0
            if lMs != rMs {
                return lMs < rMs ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .minutes:
            let lMs = listeningStats[lhs.id]?.listenedMs ?? 0
            let rMs = listeningStats[rhs.id]?.listenedMs ?? 0
            if lMs != rMs {
                return lMs < rMs ? .orderedAscending : .orderedDescending
            }
            let lPlays = listeningStats[lhs.id]?.plays ?? 0
            let rPlays = listeningStats[rhs.id]?.plays ?? 0
            if lPlays != rPlays {
                return lPlays < rPlays ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        case .date:
            if lhs.addedAt != rhs.addedAt {
                return lhs.addedAt < rhs.addedAt ? .orderedAscending : .orderedDescending
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        }
    }

    static func albumName(_ song: SongRecord) -> String {
        let name = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Sin álbum" : name
    }

    private struct AlbumArtistMetadata: Decodable {
        let albumArtist: String?
        let album_artist: String?
    }

    static func albumArtist(_ song: SongRecord) -> String {
        if song.metadata.contains("album"),
           let tags = try? JSONDecoder().decode(AlbumArtistMetadata.self, from: Data(song.metadata.utf8)),
           let name = (tags.albumArtist ?? tags.album_artist)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        return primaryArtist(song)
    }

    /// Albums that share a name but belong to different artists stay separate.
    static func albumSongs(_ songs: [SongRecord], name: String, artist: String?) -> [SongRecord] {
        let named = songs.filter { albumName($0) == name }
        guard let artist else { return named }
        let own = named.filter { artistKey(albumArtist($0)) == artistKey(artist) }
        return own.isEmpty ? named : own
    }

    private struct AlbumKey: Hashable {
        let name, artist: String
    }

    /// Groups songs by album and album artist, sorted either alphabetically or by most recently added.
    /// A saved album shows complete and replaces the group its loose songs would form.
    static func albumGroups(
        from songs: [SongRecord],
        saved: [SavedAlbumRecord] = [],
        sort: CollectionSortOrder = .alphabetical
    ) -> [LocalCollectionGroup] {
        let grouped = Dictionary(grouping: songs) { song -> AlbumKey in
            let hasAlbum = !(song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return AlbumKey(name: albumName(song), artist: hasAlbum ? artistKey(albumArtist(song)) : "")
        }
        let whole = saved.map { album in
            LocalCollectionGroup(kind: .album, name: album.title, artist: album.artistNames.isEmpty ? nil : album.artistNames,
                                 artwork: album.artwork, count: album.songs.count, latestAddedAt: album.savedAt, albumId: album.id)
        }
        let known = saved.map { (id: $0.id, songIds: Set($0.songs.map { SongRecord.youtubeId($0.videoId) })) }
        let loose = grouped.filter { _, songs in
            !known.contains { SavedAlbums.coversGroup(albumId: $0.id, songIds: $0.songIds, group: songs) }
        }
        let items = whole + loose.map { key, groupSongs in
            LocalCollectionGroup(
                kind: .album,
                name: key.name,
                artist: key.artist.isEmpty ? nil : groupSongs.first.map(albumArtist),
                artwork: groupSongs.compactMap(\.artwork).first(where: { !$0.isEmpty }),
                count: groupSongs.count,
                latestAddedAt: groupSongs.map(\.addedAt).max() ?? 0
            )
        }
        return sortGroups(items, by: sort)
    }

    static func artistKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func primaryArtist(_ song: SongRecord) -> String {
        let primary = song.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = primary.isEmpty ? song.artist.trimmingCharacters(in: .whitespacesAndNewlines) : primary
        return name.isEmpty ? "Artista desconocido" : name
    }

    /// Groups songs by primary artist name and sorts either alphabetically or by most recently added.
    static func artistGroups(
        from songs: [SongRecord],
        sort: CollectionSortOrder = .alphabetical
    ) -> [LocalCollectionGroup] {
        let grouped = Dictionary(grouping: songs) { song -> String in
            artistKey(primaryArtist(song))
        }
        let items = grouped.values.map { groupSongs in
            let counts = Dictionary(grouping: groupSongs, by: primaryArtist).mapValues { $0.count }
            let name = counts.keys.sorted {
                let lhs = counts[$0] ?? 0
                let rhs = counts[$1] ?? 0
                return lhs == rhs ? $0 < $1 : lhs > rhs
            }.first ?? "Artista desconocido"
            return LocalCollectionGroup(
                kind: .artist,
                name: name,
                artwork: groupSongs.compactMap(\.artwork).first(where: { !$0.isEmpty }),
                count: groupSongs.count,
                latestAddedAt: groupSongs.map(\.addedAt).max() ?? 0
            )
        }
        return sortGroups(items, by: sort)
    }

    private static func sortGroups(
        _ groups: [LocalCollectionGroup],
        by sort: CollectionSortOrder
    ) -> [LocalCollectionGroup] {
        switch sort {
        case .alphabetical:
            return groups.sorted {
                let order = $0.name.localizedCaseInsensitiveCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        case .dateAdded:
            return groups.sorted { lhs, rhs in
                if lhs.latestAddedAt != rhs.latestAddedAt {
                    return lhs.latestAddedAt > rhs.latestAddedAt
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }
}

extension LibraryQuery {
    /// Pages are cut by the caller only after sorting all songs and grouping their albums.
    static func recapRanking(_ snapshot: MostPlayedSnapshot, byMinutes: Bool) -> RecapRanking {
        func precedes(_ lhs: (Int64, Int, String), _ rhs: (Int64, Int, String)) -> Bool {
            if byMinutes && lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
            return lhs.2 < rhs.2
        }
        let songs = snapshot.songs.sorted {
            precedes(($0.listenedMs, $0.plays, $0.id), ($1.listenedMs, $1.plays, $1.id))
        }
        let artists = snapshot.artists.sorted {
            precedes(($0.listenedMs, $0.plays, $0.id), ($1.listenedMs, $1.plays, $1.id))
        }
        var groups: [String: MostPlayedAlbum] = [:]
        for row in songs {
            let song = row.song
            guard let title = song.album?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
            let artist = song.artists.first ?? song.artist
            let key = song.albumId.flatMap { $0.isEmpty ? nil : $0 } ?? "\(title)|\(artist)".lowercased()
            let previous = groups[key]
            groups[key] = MostPlayedAlbum(
                id: key, title: previous?.title ?? title, artist: previous?.artist ?? artist,
                albumId: song.albumId, artwork: previous?.artwork ?? song.artwork,
                plays: (previous?.plays ?? 0) + row.plays, listenedMs: (previous?.listenedMs ?? 0) + row.listenedMs
            )
        }
        let albums = groups.values.sorted {
            precedes(($0.listenedMs, $0.plays, $0.id), ($1.listenedMs, $1.plays, $1.id))
        }
        return RecapRanking(totals: snapshot.totals, songs: songs, artists: artists, albums: albums)
    }
}
