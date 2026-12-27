import Foundation

struct RecapHighlight: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case obsession, loop }
    let kind: Kind
    let track: RecapTrack
    let plays, previousPlays: Int
    let from, to: String
    let firstListenMs: Int64?
}

extension Recap {
    static func highlight(_ sessions: [RecapSession], tracks: [RecapTrack],
                          first: [String: String], period: Period, now: Date) -> RecapHighlight? {
        guard period.kind == "year", !tracks.isEmpty, let start = first.values.min() else { return nil }
        let byKey = Dictionary(uniqueKeysWithValues: tracks.map { ($0.key, $0) })
        let calendar = self.calendar
        let parts = max(start, period.from).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, var date = calendar.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2], hour: 12
        )) else { return nil }
        var days: [String] = []
        let through = min(period.to, ListeningClock.dayString(for: now))
        while ListeningClock.dayString(for: date) <= through {
            days.append(ListeningClock.dayString(for: date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        let index = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element, $0.offset) })
        var daily: [String: [Int: Int]] = [:]
        var earliest: [String: RecapSession] = [:]
        var ordered: [(session: RecapSession, day: Int?)] = []
        for session in sessions {
            let day = session.qualifiedAt.flatMap { index[ListeningClock.dayString(for: $0)] }
            if let day { daily[session.key, default: [:]][day, default: 0] += session.plays }
            guard !session.synthetic, day != nil || session.days.contains(where: {
                $0.value > 0 && period.contains($0.key)
            }) else { continue }
            ordered.append((session, day))
        }
        ordered.sort {
            $0.session.startedAt == $1.session.startedAt ? $0.session.key < $1.session.key
                : $0.session.startedAt < $1.session.startedAt
        }
        var runKey = "", runFrom = "", run = 0
        var best: RecapHighlight?
        for (session, day) in ordered {
            let key = session.key
            if earliest[key] == nil { earliest[key] = session }
            if key != runKey { runKey = key; run = 0 }
            guard let day, let track = byKey[key] else { continue }
            if run == 0 { runFrom = days[day] }
            run += 1
            if run >= 3 && run > (best?.plays ?? 0) {
                best = .init(kind: .loop, track: track, plays: run, previousPlays: 0,
                             from: runFrom, to: days[day], firstListenMs: nil)
            }
        }
        if best != nil || days.count < 14 { return best }

        // A play moves into the prior window after seven days and leaves it after fourteen.
        for (key, counts) in daily {
            guard let track = byKey[key], let low = counts.keys.min(), let high = counts.keys.max() else { continue }
            var current = 0, previous = 0
            for end in low...min(high + 6, days.count - 1) {
                let outgoing = counts[end - 7, default: 0]
                current += counts[end, default: 0] - outgoing
                previous += outgoing - counts[end - 14, default: 0]
                guard end >= 13, current > previous else { continue }
                if let old = best {
                    let delta = current - previous, prior = old.plays - old.previousPlays
                    if delta < prior || (delta == prior && (current < old.plays ||
                        (current == old.plays && (days[end], key) >= (old.to, old.track.key)))) { continue }
                }
                var short: Int64?
                if let session = earliest[key], session.qualifiedAt == nil, let day = first[key],
                   day == ListeningClock.dayString(for: session.startedAt), day < days[end - 6] {
                    let ms = session.days.values.reduce(0, +)
                    if ms >= 1000 && ms < 30_000 { short = ms }
                }
                best = .init(kind: .obsession, track: track, plays: current, previousPlays: previous,
                             from: days[end - 6], to: days[end], firstListenMs: short)
            }
        }
        return best
    }
}
