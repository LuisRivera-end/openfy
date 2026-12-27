import Foundation

struct DownloadListSnapshot: Sendable {
    struct Entry: Identifiable, Sendable {
        let record: DownloadRecord
        let song: SongRecord

        var id: String { record.id }
    }

    let entries: [Entry]
    let readySongs: [SongRecord]
    let states: Set<DownloadState>

    init(records: [String: DownloadRecord] = [:], songs: [String: SongRecord] = [:]) {
        let sorted = records.values.compactMap { record -> Entry? in
            guard record.downloadState != .removed, let song = songs[record.id] else { return nil }
            return Entry(record: record, song: song)
        }.sorted { lhs, rhs in
            let left = Self.rank(lhs.record.downloadState)
            let right = Self.rank(rhs.record.downloadState)
            if left != right { return left < right }
            let order = lhs.song.title.localizedCaseInsensitiveCompare(rhs.song.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        entries = sorted
        readySongs = sorted.compactMap { $0.record.downloadState == .ready ? $0.song : nil }
        states = Set(records.values.map(\.downloadState))
    }

    private static func rank(_ state: DownloadState) -> Int {
        switch state {
        case .downloading, .verifying: return 0
        case .queued: return 1
        case .paused: return 2
        case .error: return 3
        case .ready: return 4
        case .removing, .removed: return 5
        }
    }
}
