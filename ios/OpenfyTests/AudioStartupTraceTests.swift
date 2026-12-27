import XCTest
@testable import Openfy

final class AudioStartupTraceTests: XCTestCase {
    func testOnlySummarizesKnownCategoriesAndResetsBetweenSongs() {
        let calls = ProviderDurations()
        calls.add(ProviderStage(path: "/youtubei/v1/player"), milliseconds: 120)
        calls.add(ProviderStage(path: "/iframe_api"), milliseconds: 35)
        calls.add(ProviderStage(path: "/s/player/opaque/base.js"), milliseconds: 89)
        calls.add(ProviderStage(path: "/unknown"), milliseconds: 52)
        XCTAssertEqual(calls.drain(), "sesión=52 script=124 metadatos=120")
        XCTAssertEqual(calls.drain(), "sesión=0 script=0 metadatos=0")
    }

    func testIgnoresProbeAndKeepsFirstTransferAndFirstMilestone() {
        let trace = AudioStartupTrace()
        trace.mark(.resolve, at: 15)
        trace.mark(.resolve, at: 800)
        trace.received(bytes: 2, metrics: "probe")
        XCTAssertFalse(trace.summary().contains("primerBloque"))
        trace.received(bytes: 65536, metrics: "respuesta=122")
        trace.received(bytes: 32768, metrics: "respuesta=500")
        let report = trace.summary()
        XCTAssertTrue(report.contains("solicitud=15 "))
        XCTAssertTrue(report.contains("primerBloque=65536B"))
        XCTAssertTrue(report.contains("respuesta=122"))
        XCTAssertFalse(report.contains("respuesta=500"))
        XCTAssertTrue(report.contains("renovaciones=0"))
    }

    func testRecoveryUsesTheRejectedReadAndCountsOnlyBytesDeliveredByReady() throws {
        let trace = AudioStartupTrace()
        let first = trace.beginBlock(0..<32, read: 1, at: 20)
        trace.endBlock(first, error: AudioStreamError.badStatus(403), at: 75)
        let renewal = try XCTUnwrap(trace.beginRenewal(read: 1, offset: 0, at: 80))
        trace.endRenewal(renewal, success: true, at: 210)
        let other = trace.beginBlock(0..<32, read: 2, at: 100)
        trace.endBlock(other, at: 214)
        trace.delivered(other, bytes: 2, at: 216)
        XCTAssertTrue(trace.summary().contains("recuperación=—"))
        let retry = trace.beginBlock(0..<32, read: 1, at: 220)
        trace.endBlock(retry, at: 248)
        trace.delivered(retry, bytes: 32, at: 255)
        trace.mark(.ready, at: 250)
        let report = trace.summary()
        XCTAssertTrue(report.contains("Entregados hasta AVListo=2B"))
        XCTAssertTrue(report.contains("#1 L1 0+32B 20→75 (55ms) HTTP403"))
        XCTAssertTrue(report.contains("Renovación #1 HTTP403 80→210 (130ms) OK recuperación=180ms"))
        XCTAssertTrue(report.contains("renovaciones=1 HTTP=403"))
    }

    func testFailedRenewalDoesNotReportRecovery() throws {
        let trace = AudioStartupTrace()
        let id = trace.beginBlock(12..<25, read: 1, at: 50)
        trace.endBlock(id, error: AudioStreamError.badStatus(403), at: 90)
        let renewal = try XCTUnwrap(trace.beginRenewal(read: 1, offset: 12, at: 91))
        trace.endRenewal(renewal, success: false, at: 160)
        XCTAssertTrue(trace.summary().contains("91→160 (69ms) fallo recuperación=—"))
    }

    func testIndexedBytesAreCountedSeparatelyFromNetworkReads() {
        let trace = AudioStartupTrace()
        let block = trace.beginBlock(0..<196608, read: 1, at: 1)
        trace.endBlock(block, at: 2)
        trace.delivered(block, bytes: 196608, at: 3)
        trace.sentSegment("init.mp4", bytes: 668)
        trace.sentSegment("0.m4s", bytes: 161999)
        trace.mark(.ready, at: 9999)
        let report = trace.summary()
        XCTAssertTrue(report.contains("Entregados hasta AVListo=162667B"))
        XCTAssertTrue(report.contains("Proveedor hasta AVListo=196608B"))
    }

    func testMissingConnectionTimesAreNotCountedAsZeroDuration() {
        let now = Date(timeIntervalSince1970: 50)
        XCTAssertEqual(AudioRequestMetrics.ms(nil, now), "—")
        XCTAssertEqual(AudioRequestMetrics.ms(now, now.addingTimeInterval(-1)), "—")
        XCTAssertEqual(AudioRequestMetrics.ms(now, now.addingTimeInterval(0.125)), "125")
    }
}
