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
        guard session.origin == session.origin?.handoffOrigin, songs.indices.contains(session.index), session.position.isFinite, session.position >= 0,
              session.position <= 86_400, (0...Int64.max / 2).contains(carriedMs),
              !(sleepAtTrackEnd && sleepEndsAtMs != nil),
              songs.allSatisfy({ song in
                  guard song.localPath == nil, song.artwork == nil || ListeningEntryCodec.isValidYouTubeArtwork(song.artwork),
                        song.duration.map({ $0.isFinite && (0...86_400).contains($0) }) ?? true else { return false }
                  if song.isLocal { return song.portableHash != nil && song.videoId.isEmpty }
                  return song.source == "youtube" && ListeningEntryCodec.isValidYouTubeVideoId(song.videoId)
                      && song.songId == "youtube:" + song.videoId
              })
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

extension ListeningContextWire {
    var handoffOrigin: Self {
        switch self {
        case let .album(id, title, subtitle, artwork):
            return .album(id: id, title: title, subtitle: subtitle,
                          artwork: ListeningEntryCodec.isValidYouTubeArtwork(artwork) ? artwork : nil)
        case let .artist(id, title, subtitle, artwork):
            return .artist(id: id, title: title, subtitle: subtitle,
                           artwork: ListeningEntryCodec.isValidYouTubeArtwork(artwork) ? artwork : nil)
        case .song, .favorites, .playlist:
            return self
        }
    }
}

extension Track {
    var portableHash: String? {
        guard isLocal, songId.hasPrefix("portable:") else { return nil }
        let hash = songId.dropFirst("portable:".count)
        guard hash.utf8.count == 64, hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return hash.lowercased()
    }

    /// Device paths never travel over Link. Reuse the portable identity from sync.
    func handoffTrack(hash: String? = nil) -> Track {
        let artwork = ListeningEntryCodec.isValidYouTubeArtwork(self.artwork) ? self.artwork : nil
        let portable = "portable:" + (hash?.lowercased() ?? portableHash ?? "")
        return Track(videoId: isLocal ? "" : videoId, title: title, artists: artists, album: album, artwork: artwork,
                     duration: duration, songId: isLocal ? portable : songId,
                     source: source, videoType: videoType, artistRefs: artistRefs)
    }
}
