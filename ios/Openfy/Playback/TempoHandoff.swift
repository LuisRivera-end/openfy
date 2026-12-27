import AVFoundation

/// Returns a beatmatched song to its own tempo without retiming the deck that is being heard.
///
/// Every `AVPlayer.rate` change on a playing deck stops its clock for a moment (47-78 ms with
/// `.spectral` in the iOS simulator, none at a fixed rate), which can be heard as a gap. The song is opened again on
/// the idle deck at normal speed, started muted and aligned on the host clock, and then cross-faded.
@MainActor
enum TempoHandoff {
    /// Muted playback before the fade: proves the new deck really runs before anything is heard.
    nonisolated static let settleSec = 0.4
    nonisolated static let fadeSec = 0.1
    nonisolated static let maxDriftSec = 0.06
    nonisolated static let maxAttempts = 3
    nonisolated static let retrySec = 10.0
    private nonisolated static let minLeadSec = 0.1
    private nonisolated static let readyTimeoutSec = 15.0

    /// Distance to the cue. A slow network gets more room on each attempt.
    nonisolated static func lead(attempt: Int) -> Double { 3 * pow(2, Double(max(0, attempt))) }

    /// Host time at which a deck cued at `cue` must start at normal speed so both decks are at the
    /// same point of the song when the fade begins, `settle` seconds later.
    nonisolated static func startHost(now: Double, position: Double, rate: Double, cue: Double,
                          settle: Double = settleSec) -> Double? {
        guard now.isFinite, position.isFinite, cue.isFinite, rate > 0 else { return nil }
        let start = now + (cue + settle - position) / rate - settle
        return start - now >= minLeadSec ? start : nil
    }

    private static var hostSeconds: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private static func isPlaying(_ deck: AVPlayer, _ item: AVPlayerItem) -> Bool {
        deck.currentItem === item && deck.timeControlStatus == .playing && deck.rate > 0
    }

    /// Leaves `standby` playing muted at normal speed, aligned with `active`. Never touches `active`.
    static func align(active: AVPlayer, standby: AVPlayer, attempt: Int = 0,
                      prepare: () async -> Void = {}) async -> Bool {
        guard let source = active.currentItem, let item = standby.currentItem else { return false }
        let deadline = hostSeconds + readyTimeoutSec
        while item.status != .readyToPlay || standby.status != .readyToPlay {
            guard !Task.isCancelled, standby.currentItem === item, item.status != .failed,
                  hostSeconds < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        await prepare()
        guard !Task.isCancelled, isPlaying(active, source), standby.currentItem === item else { return false }

        let cue = active.currentTime().seconds + lead(attempt: attempt) * Double(active.rate)
        guard cue.isFinite else { return false }
        let cueTime = CMTime(seconds: cue, preferredTimescale: 1_000_000)
        let sought = await standby.seek(to: cueTime, toleranceBefore: .zero, toleranceAfter: .zero)
        guard !Task.isCancelled, sought, standby.currentItem === item, standby.rate == 0,
              standby.status == .readyToPlay, item.status == .readyToPlay else { return false }
        let ready = await standby.preroll(atRate: 1)
        guard !Task.isCancelled, ready, isPlaying(active, source), standby.currentItem === item,
              let start = startHost(now: hostSeconds, position: active.currentTime().seconds,
                                    rate: Double(active.rate), cue: cue) else { return false }
        standby.setRate(1, time: cueTime, atHostTime: CMTime(seconds: start, preferredTimescale: 1_000_000_000))
        try? await Task.sleep(for: .seconds(max(0, start + settleSec - hostSeconds)))
        guard !Task.isCancelled, isPlaying(active, source), isPlaying(standby, item) else { return false }
        return abs(active.currentTime().seconds - standby.currentTime().seconds) <= maxDriftSec
    }

    /// Both decks carry the same signal, so a linear fade keeps the level constant.
    static func fade(from old: AVPlayer, to new: AVPlayer,
                     apply: (AVPlayer, Float) -> Void = { $0.volume = $1 }) async {
        let start = hostSeconds
        while !Task.isCancelled {
            let progress = Float(min(1, (hostSeconds - start) / fadeSec))
            apply(new, progress)
            apply(old, 1 - progress)
            if progress >= 1 { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
