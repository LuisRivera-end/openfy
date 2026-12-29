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
            // 10 visible rows: every extra one is paid when a page opens and when the theme changes.
            XCTAssertLessThanOrEqual(shown.count, 24)
        }
    }

    func testSmallScrollStepsKeepTheSameRows() {
        XCTAssertEqual(range(52 * 25), range(52 * 26))
    }

    func testEdgesStayInsideTheList() {
        XCTAssertEqual(range(-300).lowerBound, 0)
        XCTAssertEqual(range(5_000 * 52).upperBound, 5_000)
        XCTAssertEqual(range(0, count: 3), 0..<3)
        XCTAssertEqual(range(5_000 * 52).count, range(0).count)
        XCTAssertEqual(range(0, count: 0), 0..<0)
        // A list that shrank while scrolled down.
        XCTAssertLessThanOrEqual(range(9_000, count: 10).upperBound, 10)
    }

    func testScrollingReusesEveryView() {
        let ids = { (range: Range<Int>) in Set(SongRowRange.slots(range).map(\.id)) }
        let start = range(0)
        for y in stride(from: CGFloat(0), through: 5_000 * 52, by: 1_234) {
            let shown = range(y)
            XCTAssertEqual(ids(shown), ids(start))
            XCTAssertEqual(SongRowRange.slots(shown).map(\.row), Array(shown))
        }
        XCTAssertEqual(ids(0..<3).count, 3)
        XCTAssertTrue(SongRowRange.slots(0..<0).isEmpty)
    }

    func testTheTitleTakesTheRemainingWidth() {
        XCTAssertEqual(SongRowColumns.resolved([.number, .title, .more], available: 500), [28, 416, 36])
        XCTAssertEqual(SongRowColumns.resolved([.number, .title, .more], available: 200), [28, 116, 36])
        XCTAssertEqual(SongRowColumns.resolved([.number, .title, .more], available: 150), [28, 112, 36])
        // The minutes come with the queue button.
        XCTAssertEqual(SongRowColumns.resolved([.title, .minutes, .more], available: 500), [376, 50, 54])
        XCTAssertEqual(SongRowColumns.resolved([], available: 200), [])
    }

    func testArtistAndAlbumGrowOnceTheTitleIsComfortable() {
        let columns: [SongTableColumn] = [.title, .artist, .album]
        XCTAssertEqual(SongRowColumns.resolved(columns, available: 448), [200, 124, 104])
        XCTAssertEqual(SongRowColumns.resolved(columns, available: 548), [250, 149, 129])
        XCTAssertEqual(SongRowColumns.resolved(columns, available: 1_400), [940, 220, 220])
    }

    func testWithoutAScrollViewEveryRowIsShown() {
        XCTAssertEqual(SongRowRange.visible(in: nil, count: 80, rowHeight: 52), 0..<80)
    }
}
