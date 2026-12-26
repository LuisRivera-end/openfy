import QuartzCore

/// Times the main-thread work around an automatic mix. Written to `DiagnosticsLog` once the mix
/// has settled, so the measurement itself never adds disk work to the animation.
/// Contains only step names and durations: no titles, identifiers or URLs.
@MainActor
final class MixStallTrace: NSObject {
    static let shared = MixStallTrace()

    struct Entry: Equatable {
        let name: String
        let atMs: Double
        let ms: Double
    }

    nonisolated static let minStepMs = 2.0
    nonisolated static let minGapMs = 30.0
    /// Below the `DiagnosticsLog` limit, which would cut the line.
    nonisolated static let maxLine = 700
    private static let maxEntries = 300
    private static let settleSec = 3.0
    private static let maxSec = 60.0

    private var origin = 0.0
    private var lastFrame: Double?
    private var frames = 0
    private var stopAt = Double.infinity
    private var entries: [Entry] = []
    private var link: CADisplayLink?
    private var timeout: Task<Void, Never>?
    private var redraws: [String: Int] = [:]

    var running: Bool { link != nil }

    /// `host` is the scheduled start of the mix on the host clock, which `CACurrentMediaTime` shares.
    func start(host: Double) {
        if running { finish(reason: "restarted") }
        origin = host
        lastFrame = nil
        frames = 0
        entries = []
        redraws = [:]
        stopAt = max(host, CACurrentMediaTime()) + Self.maxSec
        guard let link = DisplayLink.make(target: self, selector: #selector(frame(_:))) else { return }
        link.add(to: .main, forMode: .common)
        self.link = link
        scheduleTimeout()
    }

    private func scheduleTimeout() {
        timeout?.cancel()
        let delay = max(0, stopAt - CACurrentMediaTime())
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// Keeps watching for a moment, because SwiftUI draws the result after the call returns.
    func settle() {
        guard running else { return }
        stopAt = min(stopAt, CACurrentMediaTime() + Self.settleSec)
        scheduleTimeout()
    }

    func event(_ name: String) {
        guard running else { return }
        add(name, CACurrentMediaTime(), 0)
    }

    /// Counts how often a view was rebuilt since the last frame, to explain a `GAP`.
    func redraw(_ view: String) {
        guard running else { return }
        redraws[view, default: 0] += 1
    }

    @discardableResult
    func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard running else { return try body() }
        let start = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - start) * 1000
            if ms >= Self.minStepMs { add(name, start, ms) }
        }
        return try body()
    }

    @objc private func frame(_ link: CADisplayLink) {
        // The callback time shows when the main thread was free, not when the frame was due.
        let now = CACurrentMediaTime()
        frames += 1
        if let lastFrame, (now - lastFrame) * 1000 >= Self.minGapMs {
            add("GAP" + Self.summary(redraws), lastFrame, (now - lastFrame) * 1000)
        }
        lastFrame = now
        if !redraws.isEmpty { redraws.removeAll(keepingCapacity: true) }
        if now >= stopAt { finish(reason: "done") }
    }

    private func add(_ name: String, _ start: Double, _ ms: Double) {
        guard entries.count < Self.maxEntries else { return }
        entries.append(Entry(name: name, atMs: (start - origin) * 1000, ms: ms))
    }

    func stop() {
        if running { finish(reason: "stopped") }
    }

    private func finish(reason: String) {
        timeout?.cancel()
        timeout = nil
        link?.invalidate()
        link = nil
        let header = "Trace \(reason) frames=\(frames) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)"
        DiagnosticsLog.info("MixTrace", header)
        for line in Self.lines(entries) { DiagnosticsLog.info("MixTrace", line) }
        entries = []
    }

    nonisolated static func summary(_ redraws: [String: Int]) -> String {
        guard !redraws.isEmpty else { return "" }
        return "[" + redraws.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") + "]"
    }

    /// `name@start+duration`, in milliseconds from the start of the mix, in chronological order.
    nonisolated static func lines(_ entries: [Entry]) -> [String] {
        var lines: [String] = []
        for entry in entries.sorted(by: { $0.atMs < $1.atMs }) {
            let text = "\(entry.name)@\(Int(entry.atMs.rounded()))+\(Int(entry.ms.rounded()))"
            if let last = lines.last, last.count + text.count + 1 <= maxLine {
                lines[lines.count - 1] = last + " " + text
            } else {
                lines.append(text)
            }
        }
        return lines
    }
}
