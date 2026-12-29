import Foundation
import GRDB

enum RecapRepository {
    @MainActor
    static func ranking(library: LibraryRepository, period: ListeningPeriod, byMinutes: Bool) async -> RecapRanking {
        let database = library.database
        return await ranking(database: database, period: period, byMinutes: byMinutes)
    }

    static func ranking(database: LibraryDatabase, period: ListeningPeriod, byMinutes: Bool) async -> RecapRanking {
        await Task.detached(priority: .userInitiated) {
            rankingSync(database: database, period: period, byMinutes: byMinutes)
        }.value
    }

    /// Reads the period snapshot and computes the full ranking synchronously off the main thread.
    static func rankingSync(database: LibraryDatabase, period: ListeningPeriod, byMinutes: Bool) -> RecapRanking {
        let since = period.cutoffDay()
        let snapshot = LibraryRepository.mostPlayedSnapshot(
            database: database, since: since, songLimit: Int.max, artistLimit: Int.max
        )
        return LibraryQuery.recapRanking(snapshot, byMinutes: byMinutes)
    }

    @MainActor
    static func annual(library: LibraryRepository, now: Date = Date()) async throws -> RecapAnnual {
        let database = library.database
        return try await Task.detached(priority: .utility) {
            let history = try database.writer.read { db in try readHistory(db) }
            return annual(sessions: history.sessions, metadata: history.metadata, now: now)
        }.value
    }

    static func annual(sessions: [RecapSession], metadata: [String: RecapMeta], now: Date) -> RecapAnnual {
        let year = Recap.calendar.component(.year, from: now)
        let december = Recap.calendar.component(.month, from: now) == 12
        let lastClosed = december ? year : year - 1
        var years = Set(sessions.flatMap { session in
            session.days.keys.compactMap { day -> Int? in
                guard let y = Int(day.prefix(4)) else { return nil }
                return y + (day.prefix(7).hasSuffix("-12") ? 1 : 0)
            }
        })
        // December 2026 also opens the 2027 season.
        if lastClosed >= 2026 { years.insert(2026) }
        for candidate in years.filter({ $0 <= lastClosed }).sorted(by: >) {
            guard let period = Recap.period(String(candidate)) else { continue }
            let summary = Recap.build(sessions, period: period, metadata: metadata, now: now)
            if summary.totals.qualifies {
                return RecapAnnual(summary: summary, remainingMinutes: 0, remainingDays: 0, remainingTracks: 0, year: candidate)
            }
        }
        let upcoming = lastClosed + 1
        let totals = Recap.period(String(upcoming)).map {
            Recap.build(sessions, period: $0, metadata: metadata, now: now).totals
        }
        return RecapAnnual(
            summary: nil, remainingMinutes: max(0, 30 - Int((totals?.listenedMs ?? 0) / 60_000)),
            remainingDays: max(0, 3 - (totals?.activeDays ?? 0)),
            remainingTracks: max(0, 5 - (totals?.distinctTracks ?? 0)), year: upcoming
        )
    }

    struct History: Sendable {
        var sessions: [RecapSession] = []
        var metadata: [String: RecapMeta] = [:]
    }

    /// Sync persists each remote session by UUID and applies its delta to the daily table.
    /// Only add the part of each historical daily total not already covered by a session.
    static func readHistory(_ db: Database) throws -> History {
        var history = History()
        let decoder = JSONDecoder()
        var canonical: [String: String] = [:]
        let songs = try SongRecord.fetchCursor(db, sql: """
            SELECT * FROM songs WHERE id IN (SELECT songId FROM listening)
                OR id IN (SELECT trackKey FROM listening_sessions)
                OR (hash IS NOT NULL AND 'portable:' || lower(hash) IN (SELECT trackKey FROM listening_sessions))
            """)
        while let song = try songs.next() {
            let key = song.hash.flatMap { song.isLocal && !$0.isEmpty ? "portable:\($0.lowercased())" : nil } ?? song.id
            canonical[song.id] = key
            history.metadata[key] = metadata(for: song)
        }
        var covered: [String: (ms: Int64, plays: Int)] = [:]
        let rows = try ListeningSessionRecord.fetchCursor(db, sql: "SELECT * FROM listening_sessions ORDER BY updatedAt DESC")
        while let row = try rows.next() {
            let key = canonical[row.trackKey] ?? row.trackKey
            if history.metadata[key] == nil,
               let entry = try? decoder.decode(ListeningEntryWire.self, from: Data(row.entryJson.utf8)) {
                history.metadata[key] = metadata(for: entry)
            }
            let days = (try? decoder.decode([String: Int64].self, from: Data(row.daysJson.utf8))) ?? [:]
            let qualified = row.qualifiedAt.map { Date(timeIntervalSince1970: Double($0) / 1000) }
            let start = Date(timeIntervalSince1970: Double(row.startedAt) / 1000)
            history.sessions.append(RecapSession(key: key, startedAt: start, qualifiedAt: qualified, days: days, synthetic: row.synthetic))
            for (day, ms) in days where ms > 0 { covered["\(day):\(key)", default: (0, 0)].ms += ms }
            if let qualified {
                covered["\(ListeningClock.dayString(for: qualified)):\(key)", default: (0, 0)].plays += 1
            }
        }
        let daily = try ListeningRecord.fetchCursor(db)
        while let row = try daily.next() {
            let key = canonical[row.songId] ?? row.songId
            let id = "\(row.day):\(key)"
            let counted = covered[id] ?? (ms: Int64(0), plays: 0)
            let ms = max(0, row.listenedMs - counted.ms)
            let plays = max(0, row.plays - counted.plays)
            covered[id] = (max(0, counted.ms - row.listenedMs), max(0, counted.plays - row.plays))
            guard ms > 0 || plays > 0 else { continue }
            let parts = row.day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { continue }
            let last = Date(timeIntervalSince1970: Double(row.lastPlayedAt) / 1000)
            let hour = row.lastPlayedAt > 0 ? Recap.calendar.component(.hour, from: last) : 12
            guard let date = Recap.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour)) else { continue }
            history.sessions.append(RecapSession(
                key: key, startedAt: date, qualifiedAt: plays > 0 ? date : nil, days: [row.day: ms], plays: plays, synthetic: true
            ))
        }
        return history
    }

    private static func metadata(for song: SongRecord) -> RecapMeta {
        struct Fields: Decodable {
            let artistRefs: [YouTubeArtistRef]?
            let albumId: String?
        }
        let fields = try? JSONDecoder().decode(Fields.self, from: Data(song.metadata.utf8))
        let names = song.artists
        let ids: [String?] = names.enumerated().map { index, name in
            fields?.artistRefs?.first(where: { $0.name == name })?.id ?? (index == 0 ? song.artistId : nil)
        }
        return RecapMeta(
            title: song.title, artists: names, artistIds: ids, album: song.album,
            albumId: song.albumId ?? fields?.albumId, artwork: song.artwork,
            genres: LibraryQuery.genres(for: song), source: song.source, item: song
        )
    }

    private static func metadata(for entry: ListeningEntryWire) -> RecapMeta {
        switch entry {
        case .portable(let local):
            return RecapMeta(title: local.title, artists: local.artist.components(separatedBy: ", "),
                             artistIds: nil, album: local.album, albumId: nil, artwork: nil,
                             genres: [], source: "local", item: nil)
        case .youtube(let track):
            let data = try? JSONEncoder().encode(track)
            let song = SongRecord(id: SongRecord.youtubeId(track.videoId), title: track.title,
                                  artist: track.artists.joined(separator: ", "), album: track.album,
                                  artwork: track.artwork, metadata: data.map { String(decoding: $0, as: UTF8.self) } ?? "{}",
                                  albumId: track.albumId)
            return metadata(for: song)
        }
    }
}
