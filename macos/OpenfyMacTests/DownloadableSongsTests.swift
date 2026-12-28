import XCTest
@testable import Openfy

final class DownloadableSongsTests: XCTestCase {
    /// The list is walked again only when it or the downloads change.
    func testWalksTheListOnlyWhenItChanges() {
        let downloadable = DownloadableSongs<Int>()
        var walked = 0
        func ask(_ items: [Int], _ downloads: [String: DownloadRecord] = [:]) -> [String] {
            downloadable(items, downloads: downloads) { item in
                walked += 1
                return SongRecord(id: "youtube:video\(item)00000", title: "\(item)", artist: "A")
            }.map(\.id)
        }
        let first = ask([1, 2])
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(ask([1, 2]), first)
        XCTAssertEqual(walked, 2)
        _ = ask([1, 2, 3])
        XCTAssertEqual(walked, 5)
    }
}
