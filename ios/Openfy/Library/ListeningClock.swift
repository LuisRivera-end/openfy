import Foundation

/// Counts only an advancing audible clock, matching Android's `ListeningClock.kt` and web `telemetry.ts`.
/// Splits accumulated milliseconds across local midnight in `America/Mexico_City` and marks a play
/// counted at the 90 % threshold with a 250 ms position-advance grace window.
struct ListeningClock: Sendable {
    static let timeZone = TimeZone(identifier: "America/Mexico_City") ?? TimeZone(secondsFromGMT: -6 * 3600) ?? .current

    private var hasAnchor = false
    private var position: Int64 = 0
    private var clock: Int64 = 0
    private var wall: Int64 = 0
    private var audible = false
    private(set) var listenedMs: Int64 = 0
    private(set) var days: [String: Int64] = [:]
    private(set) var carriedMs: Int64 = 0
    private(set) var qualified = false

    init() {}

    /// Resets the sample anchor on playback discontinuities (such as seeks) without
    /// clearing accumulated listening time, per-day breakdown, or qualification state.
    mutating func rebase() {
        hasAnchor = false
        position = 0
        clock = 0
        wall = 0
        audible = false
    }

    /// Full reset for a new track, clearing both the anchor and all accumulated state.
    mutating func reset(carriedMs: Int64 = 0, carriedQualified: Bool = false) {
        self.carriedMs = max(0, carriedMs)
        rebase()
        listenedMs = 0
        days = [:]
        qualified = carriedQualified
    }

    /// Records a playback sample. Returns `true` only at the instant the play crosses 90 %.
    @discardableResult
    mutating func sample(
        positionMs: Int64,
        durationMs: Int64,
        monotonicMs: Int64,
        at: Date,
        playing: Bool
    ) -> Bool {
        let atMs = Int64((at.timeIntervalSince1970 * 1000.0).rounded())
        guard hasAnchor else {
            hasAnchor = true
            position = positionMs
            clock = monotonicMs
            wall = atMs
            audible = playing
            return false
        }

        let advance = positionMs - position
        let elapsed = max(Int64(0), monotonicMs - clock)
        let amount: Int64
        if audible && advance >= 0 && advance <= elapsed + 250 {
            amount = min(advance, elapsed)
        } else {
            amount = 0
        }

        if amount > 0 {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = Self.timeZone
            var start = max(wall, atMs - amount)
            while start < atMs {
                let startDate = Date(timeIntervalSince1970: Double(start) / 1000.0)
                let components = calendar.dateComponents([.year, .month, .day], from: startDate)
                let dayKey = String(
                    format: "%04d-%02d-%02d",
                    components.year ?? 0,
                    components.month ?? 0,
                    components.day ?? 0
                )
                let startOfDay = calendar.startOfDay(for: startDate)
                let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)
                    ?? Date(timeIntervalSince1970: Double(atMs) / 1000.0)
                let midnightMs = Int64((nextDay.timeIntervalSince1970 * 1000.0).rounded())
                let end = min(atMs, midnightMs)
                let slice = end - start
                if slice > 0 {
                    days[dayKey, default: 0] += slice
                    start = end
                } else {
                    break
                }
            }
            listenedMs = days.values.reduce(0, +)
        }

        let counted = !qualified && durationMs > 0 && Double(listenedMs) + Double(carriedMs) >= Double(durationMs) * 0.9
        if counted {
            qualified = true
        }

        position = positionMs
        clock = monotonicMs
        wall = atMs
        audible = playing
        return counted
    }

    static func dayString(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
