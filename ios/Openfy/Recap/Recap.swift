import Foundation

struct RecapTrack: Codable, Equatable, Identifiable, Sendable {
    let key, title, artist: String
    let album, artwork: String?
    let source: String
    let listenedMs: Int64
    let plays: Int
    let item: SongRecord?
    var id: String { key }
}

struct RecapGroup: Codable, Equatable, Sendable {
    let name, subtitle: String
    var id, artwork: String?
    var listenedMs: Int64 = 0
    var plays = 0
    var trackKey: String?
}

struct RecapGenre: Codable, Equatable, Sendable {
    let name: String
    let listenedMs: Int64
}

struct RecapTotals: Codable, Equatable, Sendable {
    let listenedMs: Int64
    let plays, distinctTracks, distinctArtists, activeDays: Int
    var qualifies: Bool { listenedMs >= 1_800_000 && activeDays >= 3 && distinctTracks >= 5 }
}

struct RecapHabits: Codable, Equatable, Sendable {
    struct Streak: Codable, Equatable, Sendable {
        let days: Int
        let from, to: String
    }
    struct Day: Codable, Equatable, Sendable {
        let day: String
        let listenedMs: Int64
    }
    let hours: [Int]
    let weekdays: [Int64]
    let favoriteHour, favoriteWeekday: Int?
    let longestStreak: Streak?
    let biggestDay: Day?
}

struct RecapSong: Codable, Equatable, Sendable {
    let key, title, artist, album: String
    let genres: [String]
    let plays: Int
}

struct RecapSummary: Codable, Equatable, Identifiable, Sendable {
    struct Top: Codable, Equatable, Sendable {
        let tracks: [RecapTrack]
        var artists, albums: [RecapGroup]
        let genres: [RecapGenre]
    }
    struct Discoveries: Codable, Equatable, Sendable {
        let newTracks, newArtists: Int
        let topNew: [RecapTrack]
    }
    let version: Int
    let periodId, kind, from, to, timezone: String
    let partial: Bool
    let dataFrom: String?
    let generatedAt: Int64
    let totals: RecapTotals
    var top: Top
    let habits: RecapHabits
    let discoveries: Discoveries
    var soundtrack: [RecapSong]? = nil
    var artistTracks: Int? = nil
    var highlight: RecapHighlight? = nil
    var id: String { periodId }
}

struct RecapAnnual: Equatable, Sendable {
    let summary: RecapSummary?
    let remainingMinutes, remainingDays, remainingTracks, year: Int
}

struct RecapRanking: Equatable, Sendable {
    let totals: ListeningTotals
    let songs: [MostPlayedSong]
    let artists: [MostPlayedArtist]
    let albums: [MostPlayedAlbum]
    static let empty = RecapRanking(totals: .zero, songs: [], artists: [], albums: [])
}

struct MostPlayedAlbum: Identifiable, Equatable, Sendable {
    let id, title, artist: String
    let albumId, artwork: String?
    let plays: Int
    let listenedMs: Int64
}

struct RecapSession: Sendable {
    let key: String
    let startedAt: Date
    let qualifiedAt: Date?
    let days: [String: Int64]
    var plays = 1
    var synthetic = false
}

struct RecapMeta: Decodable, Sendable {
    let title: String
    let artists: [String]
    let artistIds: [String?]?
    let album, albumId: String?
    var artwork: String?
    let genres: [String]
    let source: String
    var item: SongRecord?
}

enum Recap {
    struct Period: Equatable, Sendable {
        let id, kind, from, to: String
        func contains(_ day: String) -> Bool { day >= from && day <= to }
        func available(on date: Date) -> Bool {
            let today = ListeningClock.dayString(for: date)
            return kind == "year" ? today >= "\(id)-12-01" : today > to
        }
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ListeningClock.timeZone
        return calendar
    }

    /// Clients feature a yearly Recap on Home only from 1 to 31 December of its year.
    static func isHomePeriodEligible(_ id: String, now: Date = Date()) -> Bool {
        guard period(id)?.kind == "year" else { return false }
        return ListeningClock.dayString(for: now).hasPrefix("\(id)-12-")
    }

    static func period(_ id: String) -> Period? {
        guard id.range(of: #"^[0-9]{4}(-(0[1-9]|1[0-2]))?$"#, options: .regularExpression) != nil,
              let year = Int(id.prefix(4)) else { return nil }
        if id.count == 4 {
            return Period(id: id, kind: "year", from: "\(year - 1)-12-01", to: id == "2026" ? "2026-12-23" : "\(id)-11-30")
        }
        guard let month = Int(id.suffix(2)),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return nil }
        return Period(id: id, kind: "month", from: "\(id)-01", to: "\(id)-\(count)")
    }

    struct AvailablePeriod: Equatable, Sendable {
        let id, kind: String
        let partial: Bool
        let listenedMs: Int64
        let activeDays: Int
    }

    static func availablePeriods(_ sessions: [RecapSession], now: Date) -> [AvailablePeriod] {
        var ids = Set<String>()
        for session in sessions {
            for (day, value) in session.days where value > 0 {
                guard let year = Int(day.prefix(4)) else { continue }
                ids.insert(String(day.prefix(7)))
                if day >= "2026-12-01" && day <= "2026-12-23" { ids.insert("2026") }
                ids.insert(String(year + (day.prefix(7).hasSuffix("-12") ? 1 : 0)))
            }
        }
        let candidates = ids.compactMap(period).filter { $0.available(on: now) }
            .sorted { $0.to == $1.to ? $0.id.count < $1.id.count : $0.to > $1.to }
        return candidates.compactMap { candidate in
            let summary = build(sessions, period: candidate, metadata: [:], now: now)
            guard summary.totals.qualifies else { return nil }
            return AvailablePeriod(id: candidate.id, kind: candidate.kind, partial: summary.partial,
                                   listenedMs: summary.totals.listenedMs, activeDays: summary.totals.activeDays)
        }
    }

    private struct Stats {
        var ms: Int64 = 0
        var plays = 0
    }

    private static func ordered(_ lhs: (Int64, Int, String, String), _ rhs: (Int64, Int, String, String)) -> Bool {
        if lhs.0 != rhs.0 { return lhs.0 > rhs.0 }
        if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
        let comparison = lhs.2.compare(rhs.2, locale: Locale(identifier: "es"))
        if comparison != .orderedSame { return comparison == .orderedAscending }
        return lhs.3 < rhs.3
    }

    static func build(_ sessions: [RecapSession], period: Period, metadata: [String: RecapMeta], now: Date) -> RecapSummary {
        var stats: [String: Stats] = [:]
        var first: [String: String] = [:]
        var perDay: [String: Int64] = [:]
        var hours = [Int64](repeating: 0, count: 24)
        let calendar = self.calendar
        for session in sessions {
            let key = session.key
            var ms: Int64 = 0
            for (day, amount) in session.days where amount > 0 {
                first[key] = min(first[key] ?? day, day)
                guard period.contains(day) else { continue }
                ms += amount
                perDay[day, default: 0] += amount
            }
            let played = session.qualifiedAt.map { period.contains(ListeningClock.dayString(for: $0)) } ?? false
            if ms == 0 && !played { continue }
            hours[calendar.component(.hour, from: session.startedAt)] += ms
            stats[key, default: Stats()].ms += ms
            if played { stats[key, default: Stats()].plays += session.plays }
        }

        var tracks: [RecapTrack] = []
        var newTracks = Set<String>()
        for (key, value) in stats {
            guard let meta = metadata[key] else { continue }
            if (first[key] ?? period.from) >= period.from && value.ms > 0 { newTracks.insert(key) }
            let artist = meta.artists.joined(separator: ", ")
            tracks.append(RecapTrack(
                key: key, title: meta.title, artist: artist.isEmpty ? "Artista desconocido" : artist,
                album: meta.album, artwork: meta.artwork, source: meta.source,
                listenedMs: value.ms, plays: value.plays, item: meta.item
            ))
        }
        tracks.sort { ordered(($0.listenedMs, $0.plays, $0.title, $0.key), ($1.listenedMs, $1.plays, $1.title, $1.key)) }
        var artists: [String: RecapGroup] = [:]
        var albums: [String: RecapGroup] = [:]
        var genres: [String: Int64] = [:]
        var firstArtist: [String: String] = [:]
        // Process ranked tracks first so that IDs and artwork follow each group's strongest track.
        for track in tracks {
            guard let meta = metadata[track.key] else { continue }
            var credited = Set<String>()
            for (index, name) in meta.artists.enumerated() where !name.isEmpty {
                var group = artists[name] ?? RecapGroup(name: name, subtitle: "", trackKey: track.key)
                if group.id == nil, let ids = meta.artistIds, ids.indices.contains(index) { group.id = ids[index] }
                if credited.insert(name).inserted {
                    group.listenedMs += track.listenedMs
                    group.plays += track.plays
                }
                artists[name] = group
                let day = first[track.key] ?? period.from
                firstArtist[name] = min(firstArtist[name] ?? day, day)
            }
            if let album = track.album, !album.isEmpty {
                let artist = meta.artists.first ?? ""
                let id = meta.albumId.flatMap { $0.isEmpty ? nil : $0 } ?? "\(album)|\(artist)"
                var group = albums[id] ?? RecapGroup(name: album, subtitle: artist, id: meta.albumId, trackKey: track.key)
                group.listenedMs += track.listenedMs
                group.plays += track.plays
                if group.artwork == nil { group.artwork = track.artwork }
                albums[id] = group
            }
            for genre in Set(meta.genres) where !genre.isEmpty { genres[genre, default: 0] += track.listenedMs }
        }
        func topGroups(_ groups: [String: RecapGroup]) -> [RecapGroup] {
            Array(groups.values.sorted {
                ordered(($0.listenedMs, $0.plays, $0.name, $0.subtitle), ($1.listenedMs, $1.plays, $1.name, $1.subtitle))
            }.prefix(5))
        }
        let rankedGenres = genres.map { RecapGenre(name: $0.key, listenedMs: $0.value) }.sorted {
            ordered(($0.listenedMs, 0, $0.name, $0.name), ($1.listenedMs, 0, $1.name, $1.name))
        }
        let activeArtists = artists.values.filter { $0.listenedMs > 0 }
        let totals = RecapTotals(
            listenedMs: perDay.values.reduce(0, +), plays: stats.values.reduce(0) { $0 + $1.plays },
            distinctTracks: stats.values.filter { $0.ms > 0 }.count,
            distinctArtists: activeArtists.count, activeDays: perDay.count
        )
        let candidates = tracks.filter { $0.listenedMs > 0 }
        let leader = topGroups(artists).first?.name ?? ""
        let artistSongs = candidates.filter { metadata[$0.key]?.artists.contains(leader) == true }
        let genre = rankedGenres.first?.name ?? ""
        let album = topGroups(albums).first?.name
        var keys = Set(candidates.prefix(24).map(\.key))
        keys.formUnion(artistSongs.prefix(3).map(\.key))
        keys.formUnion(candidates.filter { metadata[$0.key]?.genres.contains(genre) == true }.prefix(3).map(\.key))
        keys.formUnion(candidates.filter { $0.album == album }.prefix(3).map(\.key))
        keys.formUnion(candidates.sorted { $0.plays > $1.plays }.prefix(2).map(\.key))
        let songs = candidates.filter { keys.contains($0.key) }.map { track in
            RecapSong(key: track.key, title: track.title, artist: track.artist, album: track.album ?? "",
                      genres: metadata[track.key]?.genres ?? [], plays: track.plays)
        }
        let start = first.values.min()
        return RecapSummary(
            version: 1, periodId: period.id, kind: period.kind, from: period.from, to: period.to,
            timezone: "America/Mexico_City", partial: start.map { $0 > period.from } ?? false, dataFrom: start,
            generatedAt: Int64((now.timeIntervalSince1970 * 1000).rounded()), totals: totals,
            top: .init(tracks: Array(tracks.prefix(5)), artists: topGroups(artists),
                       albums: topGroups(albums), genres: Array(rankedGenres.prefix(5))),
            habits: habits(hours: hours, days: perDay),
            discoveries: .init(newTracks: newTracks.count,
                               newArtists: activeArtists.filter { (firstArtist[$0.name] ?? period.from) >= period.from }.count,
                               topNew: Array(tracks.filter { newTracks.contains($0.key) }.prefix(3))),
            soundtrack: songs, artistTracks: artistSongs.count,
            highlight: highlight(sessions, tracks: tracks, first: first, period: period, now: now)
        )
    }

    private static func habits(hours: [Int64], days: [String: Int64]) -> RecapHabits {
        let calendar = self.calendar
        var weekdays = [Int64](repeating: 0, count: 7)
        var biggest: RecapHabits.Day?
        var longest: RecapHabits.Streak?
        var length = 0
        var start = ""
        var previous: Date?
        for day in days.keys.sorted() {
            let fields = day.split(separator: "-").compactMap { Int($0) }
            guard fields.count == 3, let value = days[day],
                  let date = calendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2], hour: 12)) else { continue }
            weekdays[calendar.component(.weekday, from: date) - 1] += value
            if value > (biggest?.listenedMs ?? 0) { biggest = .init(day: day, listenedMs: value) }
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == date {
                length += 1
            } else {
                length = 1
                start = day
            }
            previous = date
            if length > (longest?.days ?? 0) { longest = .init(days: length, from: start, to: day) }
        }
        func favorite(_ values: [Int64]) -> Int? {
            guard let peak = values.max(), peak > 0 else { return nil }
            return values.firstIndex(of: peak)
        }
        return RecapHabits(hours: hours.map { Int((Double($0) / 60_000).rounded()) }, weekdays: weekdays,
                           favoriteHour: favorite(hours), favoriteWeekday: favorite(weekdays),
                           longestStreak: longest, biggestDay: biggest)
    }
}
