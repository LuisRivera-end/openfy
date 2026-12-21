import XCTest
@testable import Openfy

final class BugReportTests: XCTestCase {
    func testOnlyPublicReleaseMetadataIsPrefilled() throws {
        let url = BugReport.url(version: "0.19.1", build: "42")
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "https")
        XCTAssertEqual(parts.host, "github.com")
        XCTAssertEqual(parts.path, "/LuisRivera-end/openfy/issues/new")
        XCTAssertEqual(parts.queryItems, [
            URLQueryItem(name: "template", value: "bug.yml"),
            URLQueryItem(name: "environment", value: "iOS · Openfy 0.19.1 (42)")
        ])
    }
}
