import Foundation

// Swift mirrors of shared/types/music.ts. Unknown keys are ignored by Codable, so new provider
// fields never break decoding.

struct YouTubeArtistRef: Codable, Hashable, Sendable {
    let id: String?
    let name: String
}

struct YouTubeSong: Codable, Hashable, Identifiable, Sendable {
    var id: String { videoId }
    let videoId: String
    let title: String
    let artists: [String]
    let album: String?
    let artwork: String?
    let duration: Double?
    let artistRefs: [YouTubeArtistRef]?
    let albumId: String?
    let videoType: String?
    let trackNumber: Int?
    let views: String?

    init(videoId: String, title: String, artists: [String], album: String? = nil, artwork: String? = nil,
         duration: Double? = nil, artistRefs: [YouTubeArtistRef]? = nil, albumId: String? = nil, videoType: String? = nil,
         trackNumber: Int? = nil, views: String? = nil) {
        self.videoId = videoId
        self.title = title
        self.artists = artists
        self.album = album
        self.artwork = artwork
        self.duration = duration
        self.artistRefs = artistRefs
        self.albumId = albumId
        self.videoType = videoType
        self.trackNumber = trackNumber
        self.views = views
    }
}

struct YouTubeArtist: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let artwork: String?
}

struct YouTubeAlbum: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let artists: [YouTubeArtistRef]
    let artwork: String?
    let year: Int?

    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
}

struct YouTubeAlbumDetail: Codable, Hashable, Sendable {
    let id: String
    let title: String
    let artists: [YouTubeArtistRef]
    let artwork: String?
    let year: Int?
    let songs: [YouTubeSong]
    let description: String?
}

struct YouTubeArtistExpandable: Codable, Hashable, Sendable {
    let songs: Bool?
    let albums: Bool?
    let singles: Bool?
    let videos: Bool?
}

struct YouTubeArtistProfile: Codable, Hashable, Sendable {
    let id: String
    let name: String
    let artwork: String?
    let banner: String?
    let description: String?
    let topSongs: [YouTubeSong]
    let albums: [YouTubeAlbum]
    let singles: [YouTubeAlbum]
    let similar: [YouTubeArtist]?
    let expandable: YouTubeArtistExpandable?

    init(
        id: String,
        name: String,
        artwork: String? = nil,
        banner: String? = nil,
        description: String? = nil,
        topSongs: [YouTubeSong] = [],
        albums: [YouTubeAlbum] = [],
        singles: [YouTubeAlbum] = [],
        similar: [YouTubeArtist]? = nil,
        expandable: YouTubeArtistExpandable? = nil
    ) {
        self.id = id
        self.name = name
        self.artwork = artwork
        self.banner = banner
        self.description = description
        self.topSongs = topSongs
        self.albums = albums
        self.singles = singles
        self.similar = similar
        self.expandable = expandable
    }
}

struct SongPage: Codable, Sendable {
    let songs: [YouTubeSong]
    let nextCursor: String?
}

struct ArtistPage: Codable, Sendable {
    let artists: [YouTubeArtist]
    let nextCursor: String?
}

struct AlbumPage: Codable, Sendable {
    let albums: [YouTubeAlbum]
    let nextCursor: String?
}

/// `openfy.resolve` result: a signed GoogleVideo URL for the AAC stream.
struct ResolvedAudio: Codable, Equatable, Sendable {
    let url: String
    let mime: String
    let bytes: Int64?
    let expires: Double
    let resource: String?
    let loudnessDb: Double?

    init(url: String, mime: String, bytes: Int64?, expires: Double, resource: String?, loudnessDb: Double? = nil) {
        self.url = url
        self.mime = mime
        self.bytes = bytes
        self.expires = expires
        self.resource = resource
        self.loudnessDb = loudnessDb
    }
}

/// A queue entry. Persisted (JSON) so the paused session survives relaunches without asking YouTube.
struct Track: Codable, Hashable, Identifiable, Sendable {
    var id: String { songId }
    let videoId: String
    let title: String
    let artists: [String]
    let album: String?
    let artwork: String?
    let duration: Double?
    let songId: String
    let source: String
    let localPath: String?
    let videoType: String?
    let artistRefs: [YouTubeArtistRef]?

    private enum CodingKeys: String, CodingKey {
        case videoId
        case title
        case artists
        case album
        case artwork
        case duration
        case songId
        case source
        case localPath
        case videoType
        case artistRefs
    }

    init(
        videoId: String,
        title: String,
        artists: [String],
        album: String?,
        artwork: String?,
        duration: Double?,
        songId: String? = nil,
        source: String = "youtube",
        localPath: String? = nil,
        videoType: String? = nil,
        artistRefs: [YouTubeArtistRef]? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artists = artists
        self.album = album
        self.artwork = artwork
        self.duration = duration
        self.songId = songId ?? "youtube:\(videoId)"
        self.source = source
        self.localPath = localPath
        self.videoType = videoType
        self.artistRefs = artistRefs
    }

    init(song: YouTubeSong) {
        self.init(videoId: song.videoId, title: song.title, artists: song.artists, album: song.album,
                  artwork: song.artwork, duration: song.duration, videoType: song.videoType, artistRefs: song.artistRefs)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let videoId = try container.decode(String.self, forKey: .videoId)
        self.videoId = videoId
        self.title = try container.decode(String.self, forKey: .title)
        self.artists = try container.decode([String].self, forKey: .artists)
        self.album = try container.decodeIfPresent(String.self, forKey: .album)
        self.artwork = try container.decodeIfPresent(String.self, forKey: .artwork)
        self.duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        self.songId = try container.decodeIfPresent(String.self, forKey: .songId) ?? "youtube:\(videoId)"
        self.source = try container.decodeIfPresent(String.self, forKey: .source) ?? "youtube"
        self.localPath = try container.decodeIfPresent(String.self, forKey: .localPath)
        self.videoType = try container.decodeIfPresent(String.self, forKey: .videoType)
        self.artistRefs = try container.decodeIfPresent([YouTubeArtistRef].self, forKey: .artistRefs)
    }

    var artistLine: String { artists.joined(separator: ", ") }
}
