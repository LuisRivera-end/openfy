import XCTest
import ServiceManagement
@testable import Openfy

@MainActor final class LoginItemTests: XCTestCase {
    private final class Login: LoginItemControlling {
        var status: SMAppService.Status = .notRegistered
        func register() throws { status = .enabled }
        func unregister() throws { status = .notRegistered }
        func openSystemSettings() {}
    }

    func testStatesAndSilentLaunch() throws {
        let login = Login()
        XCTAssertEqual(LoginItem.state(login), .disabled)
        try login.register()
        XCTAssertEqual(LoginItem.state(login), .active)
        try login.unregister()
        XCTAssertEqual(LoginItem.state(login), .disabled)
        login.status = .requiresApproval
        XCTAssertEqual(LoginItem.state(login), .approval)
        login.status = .notFound
        XCTAssertEqual(LoginItem.state(login), .unavailable)
        for fromLogin in [false, true] {
            for menu in [false, true] {
                XCTAssertEqual(LoginItem.silent(login: fromLogin, menuBar: menu), fromLogin && menu)
            }
        }
    }
}
