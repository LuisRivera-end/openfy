import XCTest

final class SondaUITests: XCTestCase {
    func testDrive() {
        let app = XCUIApplication()
        app.launch()
        let button = app.buttons["button"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        for _ in 0..<8 {
            button.click()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(app.staticTexts["count 8"].waitForExistence(timeout: 5))
        let gl = app.staticTexts.matching(identifier: "gl").firstMatch
        let value = (gl.value as? String) ?? gl.label
        print("SONDA UI gl=\(value) window=\(app.windows.firstMatch.frame)")
        XCTAssertTrue(value.hasPrefix("WebGL2 "))
        let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        shot.name = "window"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
