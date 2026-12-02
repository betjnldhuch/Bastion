import XCTest

final class LauncherUITests: XCTestCase {
    func testOpensBuiltInPortAndReturnsToLauncher() {
        let app = XCUIApplication()
        app.launch()
        let nickname = app.textFields["nickname"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 12))
        nickname.tap()
        if let old = nickname.value as? String, old == "Ivan_Petrov" {
            app.typeText("\n")
        } else {
            nickname.typeText("Ivan_Petrov\n")
        }
        let enter = app.buttons["enterPort"]
        if !enter.isHittable { app.swipeUp() }
        XCTAssertTrue(enter.isEnabled)
        enter.tap()
        XCTAssertTrue(app.staticTexts["portTitle"].waitForExistence(timeout: 8))
        app.buttons["exitPort"].tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
    }
}
