import Darwin
import XCTest
@testable import Openfy

final class MacWatchdogTests: XCTestCase {
    private func nanoseconds(_ milliseconds: Int) -> UInt64 { UInt64(milliseconds) * 1_000_000 }

    func testOnePingIsOutstandingAtATime() {
        var detector = HangDetector()
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(50)), .ping)
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(100)), .waiting)
        XCTAssertNil(detector.answer(nowNs: nanoseconds(101)))
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(150)), .ping)
    }

    func testThresholdsAre100And250Milliseconds() {
        for (delay, level) in [(99, nil), (100, "notice"), (249, "notice"), (250, "block"), (900, "block")] as [(Int, String?)] {
            var detector = HangDetector()
            _ = detector.tick(nowNs: nanoseconds(1_000))
            let hang = detector.answer(nowNs: nanoseconds(1_000 + delay))
            XCTAssertEqual(hang?.level, level, "\(delay) ms")
            if level != nil { XCTAssertEqual(hang?.ms, delay) }
        }
    }

    func testAMainThreadThatNeverAnswersIsReportedOnce() {
        var detector = HangDetector()
        _ = detector.tick(nowNs: nanoseconds(1_000))
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(5_999)), .waiting)
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(6_000)), .stuck(ms: 5_000))
        XCTAssertEqual(detector.tick(nowNs: nanoseconds(7_000)), .waiting)
    }

    func testResetForgetsTheOutstandingPing() {
        var detector = HangDetector()
        _ = detector.tick(nowNs: nanoseconds(1_000))
        detector.reset()
        XCTAssertNil(detector.answer(nowNs: nanoseconds(9_000)))
    }

    func testARealBlockIsMeasuredFromAnotherThread() async throws {
        let blocked = expectation(description: "block reported")
        blocked.assertForOverFulfill = false
        let watchdog = MainThreadWatchdog(readsStacks: true, screen: { "test" }, sink: { record in
            #if arch(arm64)
            guard (record.stacks?.first?.split(separator: " ").count ?? 0) > 3 else { return }
            #endif
            if record.level == "block" && record.screen == "test" { blocked.fulfill() }
        })
        watchdog.start()
        defer { watchdog.stop() }
        try await Task.sleep(for: .milliseconds(200))
        await MainActor.run { _ = usleep(500_000) }
        await fulfillment(of: [blocked], timeout: 5)
    }

    func testTheFootprintOfTheAppIsMeasured() {
        XCTAssertGreaterThan(MemorySampler.ownFootprint(), 1_000_000)
        XCTAssertGreaterThan(MemorySampler.footprint(of: getpid()), 1_000_000)
    }
}
