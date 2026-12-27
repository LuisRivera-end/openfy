import Foundation

/// Search playlist names independently of the song predicates. All filters must match the same entry.
enum LibraryPlaylistQuery {
    static func select(
        _ playlists: [PlaylistRecord], search: String, eligibleSongIDs: Set<String>?, sort: CollectionSortOrder
    ) -> [PlaylistRecord] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return playlists.filter { playlist in
            guard term.isEmpty || playlist.name.containsFolded(term) else { return false }
            guard let eligibleSongIDs else { return true }
            return !eligibleSongIDs.isDisjoint(with: playlist.entryIds)
        }.sorted { lhs, rhs in
            if sort == .dateAdded, lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }
}

/// Grouping model for local albums and artists in `LibraryView`.
struct LocalCollectionGroup: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case album
        case artist
    }

    let kind: Kind
    let name: String
    /// Album artist, only for albums.
    let artist: String?
    let artwork: String?
    let count: Int
    let latestAddedAt: Int64
    /// YouTube album, only when it is saved whole in the library.
    let albumId: String?

    var id: String { albumId.map { "saved:\($0)" } ?? "\(kind):\(name):\(artist.map(LibraryQuery.artistKey) ?? "")" }

    init(
        kind: Kind,
        name: String,
        artist: String? = nil,
        artwork: String?,
        count: Int,
        latestAddedAt: Int64 = 0,
        albumId: String? = nil
    ) {
        self.kind = kind
        self.name = name
        self.artist = artist
        self.artwork = artwork
        self.count = count
        self.latestAddedAt = latestAddedAt
        self.albumId = albumId
    }
}
