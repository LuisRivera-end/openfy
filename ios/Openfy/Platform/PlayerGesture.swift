import Foundation

/// Decisions behind the player drags, with the same thresholds as Android.
enum PlayerGesture {
    enum Axis: Equatable { case horizontal, vertical }
    enum Skip: Equatable { case next, previous }

    static let slop: CGFloat = 10
    static let dismissThreshold: CGFloat = 60
    static let skipThreshold: CGFloat = 72
    static let openThreshold: CGFloat = 60
    static let damping: CGFloat = 0.35

    static func axis(for translation: CGSize, allowsSkip: Bool) -> Axis? {
        guard max(abs(translation.width), abs(translation.height)) >= slop else { return nil }
        let horizontal = abs(translation.width) > abs(translation.height)
        if horizontal { return allowsSkip ? .horizontal : nil }
        return .vertical
    }

    /// The cover follows a downward drag one to one and barely gives way upwards.
    static func dismissOffset(_ dy: CGFloat) -> CGFloat {
        dy >= 0 ? dy : max(dy * 0.15, -14)
    }

    static func dismisses(_ dy: CGFloat, predicted: CGFloat) -> Bool {
        dy >= dismissThreshold || (dy >= 24 && predicted >= 240)
    }

    /// Follows the finger up to the threshold and resists beyond it.
    /// Without a next song the artwork only gives way a little.
    static func skipOffset(_ dx: CGFloat, hasNext: Bool) -> CGFloat {
        if dx < 0, !hasNext { return max(dx * 0.15, -14) }
        return damped(dx, threshold: skipThreshold)
    }

    static func skip(for dx: CGFloat, hasNext: Bool) -> Skip? {
        if dx >= skipThreshold { return .previous }
        if dx <= -skipThreshold, hasNext { return .next }
        return nil
    }

    /// Upward travel of the mini player as a negative offset.
    static func openOffset(_ translation: CGSize) -> CGFloat {
        guard translation.height < 0, abs(translation.height) > abs(translation.width) else { return 0 }
        return max(damped(translation.height, threshold: 24), -48)
    }

    static func opens(_ translation: CGSize) -> Bool {
        translation.height <= -openThreshold && abs(translation.height) > abs(translation.width)
    }

    private static func damped(_ value: CGFloat, threshold: CGFloat) -> CGFloat {
        let distance = abs(value)
        let travel = min(distance, threshold) + max(0, distance - threshold) * damping
        return value < 0 ? -travel : travel
    }
}

enum BackSwipe {
    static func committed(_ delta: CGSize, rtl: Bool) -> Bool {
        let forward = rtl ? -delta.width : delta.width
        return forward >= 64 && forward > abs(delta.height) * 1.4
    }
}
