import Foundation

enum CarPlayList: Equatable {
    case home, favorites, playlists, offline, songs, upcoming
    case playlist(String)

    /// Collection recorded with the listening session; loose songs have none.
    func origin(playlists: [PlaylistRecord]) -> RecentContext? {
        switch self {
        case .favorites: .favorites
        case .playlist(let id): RecentContext(kind: .playlist, id: id, title: playlists.first { $0.id == id }?.name ?? "")
        default: nil
        }
    }

    func songs(in songs: [SongRecord], byID: [String: SongRecord], playlists: [PlaylistRecord]) -> [SongRecord] {
        switch self {
        case .favorites: return songs.filter(\.favorite)
        case .offline: return songs.filter { $0.isLocal || $0.offlineReady }
        case .songs: return songs
        case .playlist(let id):
            return playlists.first { $0.id == id }?.entryIds.compactMap { byID[$0] } ?? []
        default: return []
        }
    }

    /// Resolve the full collection only on selection, preserving duplicate occurrences.
    nonisolated static func queue(_ songs: [SongRecord], selected: Int) -> (tracks: [Track], index: Int)? {
        guard songs.indices.contains(selected) else { return nil }
        var tracks = [Track]()
        var index: Int?
        for (offset, song) in songs.enumerated() {
            guard let track = song.track else { continue }
            if offset == selected { index = tracks.count }
            tracks.append(track)
        }
        guard let index else { return nil }
        return (tracks, index)
    }
}

/// Page in place to keep the navigation stack shallow even in cars with short lists.
struct CarPlayPage {
    let range: Range<Int>
    let previous: Int?
    let next: Int?

    init(count: Int, offset: Int, limit: Int) {
        let size = max(1, count <= limit ? limit : limit - 2)
        let start = min(max(0, offset / size), max(0, count - 1) / size) * size
        let end = min(count, start + size)
        range = start..<end
        previous = start > 0 && limit >= 3 ? start - size : nil
        next = end < count && limit >= 2 ? end : nil
    }
}
