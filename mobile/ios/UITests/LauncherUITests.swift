import XCTest

final class LauncherUITests: XCTestCase {
    private func openLauncherWithNickname() -> XCUIApplication {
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
        return app
    }

    func testOpensBuiltInPortAndReturnsToLauncher() {
        let app = openLauncherWithNickname()
        let settings = app.buttons["openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        let enter = app.buttons["enterPort"]
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
        if !enter.isHittable { app.swipeUp() }
        XCTAssertTrue(enter.isEnabled)
        enter.tap()
        XCTAssertTrue(app.staticTexts["portTitle"].waitForExistence(timeout: 8))
        let reset = app.buttons["resetPortCamera"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(app.staticTexts["portTitle"].exists)
        app.buttons["exitPort"].tap()
        let back = app.navigationBars.buttons["Bastion RP"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        back.tap()
        XCTAssertTrue(app.buttons["enterOnline"].waitForExistence(timeout: 6))
    }

    func testOpensFirstPartyGameConnection() {
        let app = openLauncherWithNickname()
        let online = app.buttons["enterOnline"]
        if !online.isHittable { app.swipeUp() }
        online.tap()
        XCTAssertTrue(app.textFields["onlineAddress"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["selectGameMap"].exists)
        app.buttons["Выйти"].tap()
        XCTAssertTrue(online.waitForExistence(timeout: 6))
    }
}
