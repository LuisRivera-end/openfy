import XCTest
@testable import Openfy

@MainActor final class MenuBarControllerTests: XCTestCase {
    private func settle(_ done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testPreferenceInsertsAndRemovesTheItem() async throws {
        let name = "openfy.tests.menubar." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var bar: MenuBarController? = MenuBarController(services: .shared, defaults: defaults)
        weak var released = bar
        bar?.start()
        XCTAssertEqual(bar?.isInserted, true, "Shown unless the person turns it off")

        defaults.set(false, forKey: MacPreferenceKeys.menuBar)
        await settle { bar?.isInserted == false }
        XCTAssertEqual(bar?.isInserted, false)

        defaults.set(true, forKey: MacPreferenceKeys.menuBar)
        await settle { bar?.isInserted == true }
        XCTAssertEqual(bar?.isInserted, true)

        bar?.stop()
        XCTAssertEqual(bar?.isInserted, false)
        defaults.set(false, forKey: MacPreferenceKeys.menuBar)
        defaults.set(true, forKey: MacPreferenceKeys.menuBar)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(bar?.isInserted, false, "A stopped item does not come back")
        bar = nil
        await settle { released == nil }
        XCTAssertNil(released)
    }
}
