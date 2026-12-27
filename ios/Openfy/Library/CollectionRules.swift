import Foundation

/// Cross-platform playlist entry rules matching Android's `CollectionRules.kt`.
enum CollectionRules {
    static func downloadableSongs(
        _ songs: [SongRecord], downloads: [String: DownloadRecord], automatic: Bool = false
    ) -> [SongRecord] {
        var seen = Set<String>()
        return songs.filter { song in
            guard song.source == "youtube", isPortableId(song.id), !song.offlineReady,
                  seen.insert(song.id).inserted else { return false }
            guard let state = downloads[song.id]?.downloadState else { return true }
            return !automatic && (state == .paused || state == .error || state == .removed)
        }
    }

    static func entries(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded
    }

    static func encode(_ values: [String]) -> String {
        guard let data = try? JSONEncoder().encode(values),
              let encoded = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return encoded
    }

    static func portable(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(values.count)
        for value in values where isPortableId(value) {
            if seen.insert(value).inserted {
                result.append(value)
            }
        }
        return result
    }

    /// Replaces only portable (`youtube:`) slots; existing local entries never cross a device boundary.
    static func applyPortable(existing: [String], incoming: [String]) -> [String] {
        let portableIds = portable(incoming)
        guard let last = existing.lastIndex(where: { $0.hasPrefix("youtube:") }) else {
            return existing + portableIds
        }
        var index = 0
        var result: [String] = []
        result.reserveCapacity(existing.count + portableIds.count)
        for (position, id) in existing.enumerated() {
            if id.hasPrefix("youtube:") {
                if index < portableIds.count {
                    result.append(portableIds[index])
                    index += 1
                }
            } else {
                result.append(id)
            }
            if position == last {
                while index < portableIds.count {
                    result.append(portableIds[index])
                    index += 1
                }
            }
        }
        return result
    }

    private static func isPortableId(_ id: String) -> Bool {
        let prefix = "youtube:"
        guard id.hasPrefix(prefix) else { return false }
        let videoId = id.dropFirst(prefix.count)
        guard videoId.count == 11 else { return false }
        return videoId.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || v == 0x5F                // _
                || v == 0x2D                // -
        }
    }
}
