import XCTest
@testable import Openfy

final class SongRowRangeTests: XCTestCase {
    private func range(_ y: CGFloat, _ height: CGFloat = 520, count: Int = 5_000) -> Range<Int> {
        SongRowRange.visible(in: CGRect(x: 0, y: y, width: 800, height: height), count: count, rowHeight: 52)
    }

    func testAlwaysCoversTheVisibleRowsWithFewExtra() {
        for y in stride(from: CGFloat(0), through: 5_000 * 52 - 520, by: 777) {
            let shown = range(y)
            XCTAssertLessThanOrEqual(shown.lowerBound, Int(y / 52))
            XCTAssertGreaterThanOrEqual(shown.upperBound, min(5_000, Int(((y + 520) / 52).rounded(.up))))
            XCTAssertLessThanOrEqual(shown.count, 60)
        }
    }

    func testSmallScrollStepsKeepTheSameRows() {
        XCTAssertEqual(range(52 * 25), range(52 * 26))
    }

    func testEdgesStayInsideTheList() {
        XCTAssertEqual(range(-300).lowerBound, 0)
        XCTAssertEqual(range(5_000 * 52).upperBound, 5_000)
        XCTAssertEqual(range(0, count: 3), 0..<3)
        XCTAssertEqual(range(0, count: 0), 0..<0)
        // A list that shrank while scrolled down.
        XCTAssertLessThanOrEqual(range(9_000, count: 10).upperBound, 10)
    }

    func testWithoutAScrollViewEveryRowIsShown() {
        XCTAssertEqual(SongRowRange.visible(in: nil, count: 80, rowHeight: 52), 0..<80)
    }
}
