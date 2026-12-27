import Foundation

enum SleepTimer {
    static let fadeDuration = Duration.seconds(3)
    static let fadeSteps = 60

    static func end(minutes: Int, now: Date = Date()) -> Date {
        now.addingTimeInterval(Double(max(0, minutes)) * 60)
    }

    /// Recheck wall time after suspension or a clock change.
    @MainActor
    static func schedule(until end: Date, expire: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            while end.timeIntervalSinceNow > 0 {
                do {
                    try await Task.sleep(for: .seconds(min(30, max(0, end.timeIntervalSinceNow))))
                } catch { return }
            }
            if !Task.isCancelled { expire() }
        }
    }
}
