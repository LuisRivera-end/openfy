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
        trace.failed(status: 403)
        trace.renewed()
        let report = trace.summary()
        XCTAssertTrue(report.contains("solicitud=15 "))
        XCTAssertTrue(report.contains("primerBloque=65536B"))
        XCTAssertTrue(report.contains("respuesta=122"))
        XCTAssertFalse(report.contains("respuesta=500"))
        XCTAssertTrue(report.contains("renovaciones=1 HTTP=403"))
    }

    func testMissingConnectionTimesAreNotCountedAsZeroDuration() {
        let now = Date(timeIntervalSince1970: 50)
        XCTAssertEqual(AudioRequestMetrics.ms(nil, now), "—")
        XCTAssertEqual(AudioRequestMetrics.ms(now, now.addingTimeInterval(-1)), "—")
        XCTAssertEqual(AudioRequestMetrics.ms(now, now.addingTimeInterval(0.125)), "125")
    }
}
