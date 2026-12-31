import Foundation
import os

/// One block of the main thread, as seen from another thread.
struct HangRecord: Codable, Equatable, Sendable {
    let at: Int64
    let ms: Int
    let screen: String
    let level: String
    /// Processor time the main thread used meanwhile. Far below `ms`, it was waiting or not being scheduled.
    var cpu: Int?
    /// Run loop mode of the main thread after a second without an answer. Pings only run in the common ones.
    var mode: String?
    /// Measurement runs only: the main thread at each of `MainThreadWatchdog.stackMs`, as addresses.
    var stacks: [String]?
    /// Measurement runs only: turns of the main run loop during the block. With many, the main thread was alive and only
    /// the main queue went unattended.
    var turns: Int?
}

/// Pure bookkeeping of one outstanding ping. No clock and no threads, so it is tested directly.
struct HangDetector: Equatable {
    static let noticeMs = 100
    static let blockMs = 250
    /// A ping unanswered for this long is reported even if the main thread never comes back.
    static let stuckMs = 5_000

    private(set) var sentNs: UInt64?
    private var reportedStuck = false

    enum Tick: Equatable {
        /// Post a new ping to the main thread.
        case ping
        case waiting
        case stuck(ms: Int)
    }

    mutating func tick(nowNs: UInt64) -> Tick {
        guard let sent = sentNs else {
            sentNs = nowNs
            reportedStuck = false
            return .ping
        }
        let ms = Self.elapsed(from: sent, to: nowNs)
        guard ms >= Self.stuckMs, !reportedStuck else { return .waiting }
        reportedStuck = true
        return .stuck(ms: ms)
    }

    /// Duration and severity of the block that delayed this answer, or nil if it was on time.
    mutating func answer(nowNs: UInt64) -> (ms: Int, level: String)? {
        guard let sent = sentNs else { return nil }
        sentNs = nil
        let ms = Self.elapsed(from: sent, to: nowNs)
        guard ms >= Self.noticeMs else { return nil }
        return (ms, Self.level(ms))
    }

    mutating func reset() {
        sentNs = nil
        reportedStuck = false
    }

    static func level(_ ms: Int) -> String { ms >= blockMs ? "block" : "notice" }

    private static func elapsed(from: UInt64, to: UInt64) -> Int {
        to > from ? Int((to - from) / 1_000_000) : 0
    }
}

/// Posts a ping to the main thread from a utility queue and measures how late it runs.
/// `start` and `stop` may be called from any thread; all state lives on `queue`.
final class MainThreadWatchdog: @unchecked Sendable {
    /// Measurement runs ping every 50 ms. Real use pings less often, so the main thread is not woken 20 times a second.
    static let measuring: DispatchTimeInterval = .milliseconds(50)
    static let everyday: DispatchTimeInterval = .milliseconds(250)

    /// How long a ping has waited when the stack is read.
    static let stackMs: [UInt64] = [150, 300, 600, 1_000, 3_000]

    private let interval: DispatchTimeInterval
    private let readsStacks: Bool

    private let queue = DispatchQueue(label: "app.openfy.watchdog", qos: .utility)
    private let screen: @MainActor () -> String
    private let sink: @Sendable (HangRecord) -> Void
    private var detector = HangDetector()
    private var timer: DispatchSourceTimer?
    private var lastScreen = "launch"
    private var lastCpuNs: UInt64 = 0
    private var mode: String?
    private var mainThread: thread_t?
    private var stacks: [String] = []
    private let turns = OSAllocatedUnfairLock(initialState: 0)
    private var turnsAtPing = 0
    private var observer: CFRunLoopObserver?
    /// Discards the answer of a ping that was posted before a stop.
    private var generation = 0

    init(interval: DispatchTimeInterval = MainThreadWatchdog.measuring, readsStacks: Bool = false,
         screen: @escaping @MainActor () -> String, sink: @escaping @Sendable (HangRecord) -> Void) {
        self.interval = interval
        self.readsStacks = readsStacks
        self.screen = screen
        self.sink = sink
    }

    deinit {
        timer?.cancel()
        if let observer { CFRunLoopObserverInvalidate(observer) }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            if self.readsStacks, self.observer == nil {
                let turns = self.turns
                self.observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeTimers.rawValue, true, 0) { _, _ in
                    turns.withLock { $0 += 1 }
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), self.observer, .commonModes)
            }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + self.interval, repeating: self.interval, leeway: .milliseconds(10))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.timer?.cancel()
            self.timer = nil
            self.generation &+= 1
            self.detector.reset()
        }
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        if let sent = detector.sentNs, now > sent, now - sent > 1_000_000_000, mode == nil {
            mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()).map { $0.rawValue as String } ?? "none"
        }
        if readsStacks, let mainThread, let sent = detector.sentNs, now > sent, stacks.count < Self.stackMs.count,
           now - sent >= Self.stackMs[stacks.count] * 1_000_000 {
            stacks.append(MainThreadStack.capture(mainThread).map { String($0, radix: 16) }.joined(separator: " "))
        }
        switch detector.tick(nowNs: now) {
        case .ping:
            turnsAtPing = turns.withLock { $0 }
            ping(generation)
        case .waiting: break
        case .stuck(let ms): sink(HangRecord(at: Self.epochMs, ms: ms, screen: lastScreen, level: "stuck", mode: mode,
                                              turns: turnsSincePing))
        }
    }

    private var turnsSincePing: Int? { readsStacks ? turns.withLock { $0 } - turnsAtPing : nil }

    private func ping(_ current: Int) {
        let screen = self.screen
        DispatchQueue.main.async { [weak self] in
            let now = DispatchTime.now().uptimeNanoseconds
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            // The main queue is the main actor.
            let name = MainActor.assumeIsolated { screen() }
            let thread = pthread_mach_thread_np(pthread_self())
            self?.queue.async { self?.answered(current, at: now, cpuNs: cpu, screen: name, thread: thread) }
        }
    }

    private func answered(_ current: Int, at now: UInt64, cpuNs: UInt64, screen: String, thread: thread_t) {
        defer {
            mainThread = thread
            stacks.removeAll(keepingCapacity: true)
            lastCpuNs = cpuNs
            mode = nil
        }
        guard current == generation else { return }
        // The screen seen by the previous ping is the one that was showing when the block began.
        if let hang = detector.answer(nowNs: now) {
            sink(HangRecord(at: Self.epochMs, ms: hang.ms, screen: lastScreen, level: hang.level,
                            cpu: cpuNs > lastCpuNs ? Int((cpuNs - lastCpuNs) / 1_000_000) : 0, mode: mode,
                            stacks: hang.ms >= HangDetector.blockMs && !stacks.isEmpty ? stacks : nil,
                            turns: turnsSincePing))
        }
        lastScreen = screen
    }

    static var epochMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
