import Foundation

extension Track {
    func counterpartRecording(_ match: MusicVideoMatch?) -> Track? {
        guard source == "youtube", videoType != "UGC", match?.kind == "counterpart",
              let id = match?.videoId, id != videoId, ListeningEntryCodec.isValidYouTubeVideoId(id) else { return nil }
        let length = match?.duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return Track(videoId: id, title: title, artists: artists, album: album, artwork: artwork,
                     duration: length, videoType: "OMV", artistRefs: artistRefs)
    }
}

/// Shared with music-video.ts and Android. All positions are in seconds.
enum MusicVideoSync {
    static let retryDelaysMs = [1000, 2000, 4000, 6000, 8000]
    static let retries = retryDelaysMs.count
    static let hideControlsMs = 3000
    static let seekLeadSeconds = 0.15
    static let firstFrameTimeoutMs = 8000
    // A real video surface may still be receiving its first bytes. Never impose
    // the full frame timeout on audio playing in the background.
    static func startWaitMs(attached: Bool) -> Int { attached ? firstFrameTimeoutMs : 800 }
    static func shouldRaceVideo(waiting: Bool, ready: Bool, elapsed: Duration) -> Bool {
        waiting && !ready && elapsed >= .milliseconds(1500)
    }
    static let retryFrameTimeoutMs = 4000
    static let lateSwitchSeconds = 5.0

    // Same scroll geometry as Android's VideoScroll and video-scroll-contract.json.
    static let revealFraction = 0.62

    static func queueRevealed(offset: Double, height: Double) -> Bool {
        offset.isFinite && offset >= max(24, (height * 0.08).rounded())
    }

    static func columns(width: Double) -> Int {
        guard width.isFinite else { return 1 }
        return width >= 900 ? 3 : width >= 520 ? 2 : 1
    }

    enum Drift: Equatable {
        case none
        case nudge(Double)
        case seek(Double)
    }

    struct Recovery: Decodable, Equatable {
        let videoId: String
        let position: Double
    }

    struct QueueCard: Decodable, Equatable {
        enum Kind: String, Decodable { case video, pending, audio }
        let kind: Kind
        let videoId: String?
    }

    static func mapPosition(_ position: Double, from: Double?, to: Double?) -> Double {
        let safe = position.isFinite ? position : 0
        let upper = to.flatMap { $0.isFinite && $0 != 0 ? $0 - 1 : nil } ?? safe
        guard let from, let to, from.isFinite, to.isFinite, from > 0, to > 0 else {
            return min(max(0, safe), max(0, upper))
        }
        return min(max(0, safe / from * to), max(0, upper))
    }

    static func drift(audio: Double, video: Double) -> Drift {
        let delta = audio - video
        if abs(delta) < 0.08 { return .none }
        if abs(delta) <= 0.4 { return .nudge(delta > 0 ? 1.03 : 0.97) }
        return .seek(audio)
    }

    static func isSelfVideo(_ type: String?) -> Bool { type == "OMV" }
    static func shouldLateSwitch(_ position: Double) -> Bool { position < lateSwitchSeconds }

    static func controlsHidden(overlay: Bool, idle: Bool, playing: Bool, queueOpen: Bool) -> Bool {
        overlay && idle && playing && !queueOpen
    }

    static func failureRecovery(songVideoId: String, songDuration: Double?, audibleVideoId: String,
                                audibleDuration: Double?, position: Double) -> Recovery? {
        guard audibleVideoId != songVideoId else { return nil }
        return Recovery(videoId: songVideoId, position: mapPosition(position, from: audibleDuration, to: songDuration))
    }

    static func usableMatch(_ match: MusicVideoMatch?, failed: Set<String>) -> MusicVideoMatch? {
        if let id = match?.videoId, failed.contains(id) { return nil }
        return match
    }

    static func queueCard(source: String, videoType: String?, songVideoId: String?, resolved: Bool,
                          matchVideoId: String?, failed: Set<String>) -> QueueCard {
        guard source == "youtube" else { return QueueCard(kind: .audio, videoId: nil) }
        // A thumbnail alone is never proof of a music video.
        for candidate in [matchVideoId, isSelfVideo(videoType) ? songVideoId : nil] {
            if let id = candidate, !id.isEmpty, !failed.contains(id) {
                return QueueCard(kind: .video, videoId: id)
            }
        }
        return QueueCard(kind: resolved ? .audio : .pending, videoId: nil)
    }
}
