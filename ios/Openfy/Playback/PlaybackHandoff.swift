import Foundation

struct PlaybackHandoff: Codable, Equatable, Sendable {
    var id: UUID
    var session: PlaybackSession
    var playing: Bool
    var sampledAtMs: Int64
    var videoMode: Bool
    var sleepEndsAtMs: Int64?
    var sleepAtTrackEnd: Bool
    var carriedMs: Int64
    var carriedQualified: Bool

    var isValid: Bool {
        let songs = session.queue
        guard songs.indices.contains(session.index), session.position.isFinite, session.position >= 0,
              session.position <= 86_400, (0...Int64.max / 2).contains(carriedMs),
              !(sleepAtTrackEnd && sleepEndsAtMs != nil),
              songs.allSatisfy({ $0.duration.map { $0.isFinite && (0...86_400).contains($0) } ?? true })
        else { return false }
        if let keys = session.queueEntryKeys {
            let valid = Set(keys)
            guard keys.count == songs.count, valid.count == keys.count, !valid.contains("") else { return false }
            if let original = session.originalOrder, original.count != keys.count || Set(original) != valid { return false }
            return valid.isSuperset(of: session.manualKeys ?? []) && valid.isSuperset(of: session.addedKeys ?? [])
        }
        return session.manualKeys == nil && session.addedKeys == nil && session.originalOrder == nil
    }
}

extension Track {
    /// Device paths never travel over Link. Reuse the portable identity from sync.
    func handoffTrack(hash: String? = nil) -> Track {
        let artwork = ListeningEntryCodec.isValidYouTubeArtwork(self.artwork) ? self.artwork : nil
        let portable = hash.map { "portable:" + $0.lowercased() }
        return Track(videoId: videoId, title: title, artists: artists, album: album, artwork: artwork,
                     duration: duration, songId: isLocal ? portable ?? songId : songId,
                     source: source, videoType: videoType, artistRefs: artistRefs)
    }
}
