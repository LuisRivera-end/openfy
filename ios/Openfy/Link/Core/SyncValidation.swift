import Foundation

enum SyncValidation {
    static let timestamp: ClosedRange<Int64> = 0...8_640_000_000_000_000
    static let safe: ClosedRange<Int64> = 0...9_007_199_254_740_991

    static func text(_ value: String, max: Int = 1000) -> Bool {
        (1...max).contains(value.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count)
    }

    static func artwork(_ value: String?) -> Bool {
        guard let value else { return true }
        guard value.utf16.count <= 4000, let url = URL(string: value),
              url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return ["ytimg.com","googleusercontent.com","ggpht.com"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func artists(_ values: [YouTubeArtistRef]) -> Bool {
        values.count <= 50 && values.allSatisfy { text($0.name) && ($0.id?.utf16.count ?? 0) <= 300 }
    }

    static func song(_ value: YouTubeSong) -> Bool {
        guard !CollectionRules.portable(["youtube:" + value.videoId]).isEmpty, text(value.title),
              value.artists.count <= 50, value.artists.allSatisfy({ text($0) }),
              (value.album?.utf16.count ?? 0) <= 1000, artwork(value.artwork),
              (0...86400).contains(value.duration ?? 0), artists(value.artistRefs ?? []),
              (value.albumId?.utf16.count ?? 0) <= 300 else { return false }
        return value.videoType.map { ["ATV","OMV","UGC"].contains($0) } ?? true
    }

    static func album(_ value: SavedAlbumWire) -> Bool {
        value.id.range(of: "^[A-Za-z0-9_-]{1,300}$", options: .regularExpression) != nil &&
            text(value.title) && artists(value.artists) && artwork(value.artwork) &&
            (0...9999).contains(value.year ?? 0) && timestamp.contains(value.savedAt) && timestamp.contains(value.updatedAt) &&
            (value.deleted || !value.songs.isEmpty) && value.songs.count <= 1000 && value.songs.allSatisfy(song)
    }

    static func session(_ s: ListeningSessionWire, now: Int64) -> Bool {
        guard UUID(uuidString: s.deviceId) != nil, timestamp.contains(s.startedAt), timestamp.contains(s.updatedAt),
              s.updatedAt >= s.startedAt, s.updatedAt - 300_000 <= now,
              (0...(s.updatedAt - s.startedAt + 1000)).contains(s.listenedMs), s.days.count <= 3660,
              s.durationMs.map({ (1...86_400_000).contains($0) }) ?? true else { return false }
        if let at = s.qualifiedAt {
            guard let duration = s.durationMs, Double(s.listenedMs) >= Double(duration) * 0.9,
                  (s.startedAt...s.updatedAt).contains(at) else { return false }
        }
        let start = SyncHistory.listeningDay(epochMs: s.startedAt), end = SyncHistory.listeningDay(epochMs: s.updatedAt)
        var sum: Int64 = 0
        let calendar = Calendar(identifier: .gregorian)
        for (day, ms) in s.days {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard (0...86_400_000).contains(ms), day >= start, day <= end, parts.count == 3,
                  day.range(of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", options: .regularExpression) != nil,
                  DateComponents(year: parts[0], month: parts[1], day: parts[2]).isValidDate(in: calendar) else { return false }
            sum += ms
        }
        guard sum == s.listenedMs else { return false }
        switch s.entry {
        case .youtube(let value): return song(value)
        case .portable(let value):
            return value.hash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil && text(value.title)
        }
    }
}
