import XCTest
@testable import Openfy

final class BugReportTests: XCTestCase {
    func testEmailContainsOnlyTheTemplateAndRelease() throws {
        let url = BugReport.url(version: "0.19.1", build: "42", title: "Reportar un error",
                                questions: "¿Qué pasó? & #1\n\nPasos")
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "mailto")
        XCTAssertEqual(parts.path, "leliezerrivera@gmail.com")
        XCTAssertNil(parts.fragment)
        XCTAssertEqual(parts.queryItems, [
            URLQueryItem(name: "subject", value: "[Openfy · iOS] Reportar un error"),
            URLQueryItem(name: "body", value: "iOS · Openfy 0.19.1 (42)\r\n\r\n¿Qué pasó? & #1\r\n\r\nPasos")
        ])
    }
}
