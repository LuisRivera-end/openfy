import XCTest
@testable import Openfy

@MainActor
final class MacContractsTests: XCTestCase {
    func testEachSectionKeepsItsOwnBackAndForward() {
        let navigation = MacNavigation()
        navigation.open(.mostPlayed)
        navigation.open(.history)
        navigation.back()
        XCTAssertEqual(navigation.path, [.mostPlayed])
        XCTAssertTrue(navigation.canGoForward)
        navigation.section = .library
        XCTAssertFalse(navigation.canGoBack)
        XCTAssertFalse(navigation.canGoForward)
        navigation.section = .home
        navigation.forward()
        XCTAssertEqual(navigation.path, [.mostPlayed, .history])
        navigation.back()
        navigation.open(.playlist("a"))
        XCTAssertFalse(navigation.canGoForward)
    }

    func testAFailureOnlyOffersRetryWhenItCanHelp() {
        let center = NoticeCenter()
        center.fail("search", AlertFailure(cause: "timeout"), retry: {})
        XCTAssertNotNil(center.failure?.retry)
        center.fail("import", AlertFailure(cause: "noSpace"), retry: {})
        XCTAssertNil(center.failure?.retry)
        center.dismissFailure()
        XCTAssertNil(center.failure)
    }
}
