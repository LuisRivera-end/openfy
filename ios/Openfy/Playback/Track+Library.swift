import Foundation

extension Track {
    var isLocal: Bool { source == "local" }
}

extension SongRecord {
    /// Converts a persisted library song row into a playable `Track`.
    var track: Track? {
        let durationSeconds: Double? = duration > 0 ? Double(duration) / 1000.0 : nil
        if isLocal {
            return Track(
                videoId: "",
                title: title,
                artists: artists,
                album: album,
                artwork: artwork,
                duration: durationSeconds,
                songId: id,
                source: "local",
                localPath: path
            )
        }
        if let data = metadata.data(using: .utf8),
           let song = try? JSONDecoder().decode(YouTubeSong.self, from: data),
           !song.videoId.isEmpty {
            return Track(
                videoId: song.videoId,
                title: song.title.isEmpty ? title : song.title,
                artists: song.artists.isEmpty ? artists : song.artists,
                album: song.album ?? album,
                artwork: artwork ?? song.artwork,
                duration: durationSeconds ?? song.duration,
                songId: id,
                source: source,
                localPath: path,
                videoType: song.videoType,
                artistRefs: song.artistRefs
            )
        }
        guard let vid = videoId, !vid.isEmpty else { return nil }
        return Track(
            videoId: vid,
            title: title,
            artists: artists,
            album: album,
            artwork: artwork,
            duration: durationSeconds,
            songId: id,
            source: source,
            localPath: path
        )
    }
}
