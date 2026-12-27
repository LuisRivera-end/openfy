import Foundation

/// Keep the visual playhead continuous between the player's half-second samples.
/// Small scheduling errors settle over 250 ms. Seeks and transport changes snap.
struct LyricsClock: Equatable {
    let position: Double
    let date: Date
    let playing: Bool
    private let correction: Double
    private static let settle = 0.25
    private static let horizon = 0.75

    init(position: Double = 0, date: Date = Date(), playing: Bool = false, previous: LyricsClock? = nil) {
        self.position = position
        self.date = date
        self.playing = playing
        if playing, let previous, previous.playing {
            let drift = previous.time(at: date) - position
            correction = abs(drift) <= 0.08 ? drift : 0
        } else {
            correction = 0
        }
    }

    func time(at now: Date) -> Double {
        guard playing else { return position }
        let elapsed = min(Self.horizon, max(0, now.timeIntervalSince(date)))
        return position + elapsed + correction * max(0, 1 - elapsed / Self.settle)
    }

    /// Inverse of time(at:). Do not wake the list for individual word frames.
    func wakeDate(for target: Double) -> Date? {
        let delta = target - position
        guard playing, delta > correction, delta <= Self.horizon else { return nil }
        let elapsed = delta < Self.settle
            ? (delta - correction) / (1 - correction / Self.settle)
            : delta
        return date.addingTimeInterval(elapsed)
    }
}

enum LyricsMotion {
    static func scrollDuration(line: LyricsLine, nextTime: Double?) -> Double {
        guard let nextTime else { return 0.56 }
        return min(0.56, max(0.18, (nextTime - line.time) * 0.8))
    }

    /// A soft edge traverses the total advance of all runs of a word, even if wrapped.
    static func sweep(width: CGFloat, progress: Double) -> ClosedRange<CGFloat> {
        let feather = min(16, width * 0.28)
        let end = (width + feather) * CGFloat(min(1, max(0, progress)))
        return (end - feather)...end
    }
}
