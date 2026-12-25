import XCTest
@testable import Openfy

final class MixStallTraceTests: XCTestCase {
    func testLinesAreChronologicalAndFitTheLog() {
        let entries = (0..<200).reversed().map { MixStallTrace.Entry(name: "GAP", atMs: Double($0) * 50, ms: 33.4) }
        let lines = MixStallTrace.lines(entries)
        XCTAssertTrue(lines[0].hasPrefix("GAP@0+33 GAP@50+33"))
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertTrue(lines.allSatisfy { $0.count <= MixStallTrace.maxLine })
        XCTAssertEqual(lines.flatMap { $0.split(separator: " ") }.count, 200)
    }

    func testRedrawSummaryIsStable() {
        XCTAssertEqual(MixStallTrace.summary([:]), "")
        XCTAssertEqual(MixStallTrace.summary(["row": 12, "home": 1]), "[home=1,row=12]")
    }

    @MainActor
    func testMeasureReturnsTheResult() {
        XCTAssertEqual(MixStallTrace.shared.measure("idle") { 7 }, 7)
    }
}
