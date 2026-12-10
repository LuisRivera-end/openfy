import XCTest
@testable import Openfy

final class CollectionRulesTests: XCTestCase {
    func testEntriesAndEncodeRoundTrip() {
        let ids = ["local-1", "youtube:abcdefghijk", "local-2"]
        let encoded = CollectionRules.encode(ids)
        XCTAssertEqual(CollectionRules.entries(encoded), ids)
        XCTAssertEqual(CollectionRules.entries("not-json"), [])
    }

    func testPortableFiltersAndDeduplicates() {
        let input = [
            "local-a",
            "youtube:abcdefghijk",
            "youtube:short",
            "youtube:abcdefghijk",
            "youtube:123456789012",
            "youtube:abc$efghijk",
            "youtube:A1_b2-C3d4E"
        ]
        XCTAssertEqual(
            CollectionRules.portable(input),
            ["youtube:abcdefghijk", "youtube:A1_b2-C3d4E"]
        )
    }

    func testMixedPlaylistProjectionPreservesAllLocalSlots() {
        XCTAssertEqual(
            CollectionRules.applyPortable(
                existing: ["local-a", "youtube:abcdefghijk", "local-b", "youtube:12345678901", "local-c"],
                incoming: ["youtube:12345678901", "youtube:abcdefghijk", "youtube:ABCDEFGHIJK"]
            ),
            ["local-a", "youtube:12345678901", "local-b", "youtube:abcdefghijk", "youtube:ABCDEFGHIJK", "local-c"]
        )
        XCTAssertEqual(
            CollectionRules.applyPortable(
                existing: ["local-a", "youtube:abcdefghijk", "local-b"],
                incoming: []
            ),
            ["local-a", "local-b"]
        )
        XCTAssertEqual(
            CollectionRules.applyPortable(
                existing: ["local-a"],
                incoming: ["youtube:abcdefghijk"]
            ),
            ["local-a", "youtube:abcdefghijk"]
        )
    }
}
