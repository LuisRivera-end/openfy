extension SongActionTarget {
    static func localActionTarget(_ track: Track) -> SongActionTarget? {
        guard track.isLocal else { return nil }
        return .record(SongRecord(
            id: track.songId, title: track.title, artist: track.artistLine, album: track.album,
            artwork: track.artwork, source: track.source, path: track.localPath
        ))
    }
}
