import XCTest

final class LauncherUITests: XCTestCase {
    private func openLauncherWithNickname(world: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if let world { app.launchEnvironment["BASTION_UI_WORLD"] = world }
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
        XCTAssertTrue(app.buttons["connectOnline"].isEnabled)
        XCTAssertTrue(app.buttons["selectGameMap"].exists)
        app.buttons["Выйти"].tap()
        XCTAssertTrue(online.waitForExistence(timeout: 6))
    }

    func testSpawnedWorldKeepsControlsAfterOpeningMenu() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"health":92,"armour":50,"money":150,
         "messages":["Привет"],"canMove":true,"canKey":true,"nearby":[
           {"id":5,"name":"Mobile_Player","x":1745,"y":-1859,"z":13.58,"skin":11}]}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let online = app.buttons["enterOnline"]
        if !online.isHittable { app.swipeUp() }
        online.tap()
        let menu = app.buttons["onlineMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let stick = app.descendants(matching: .any)["onlineStick"]
        XCTAssertTrue(stick.isHittable)
        app.staticTexts["Привет"].tap()
        XCTAssertTrue(menu.isHittable)
        app.buttons["openWorldMap"].tap()
        let overview = app.buttons["Весь мир"]
        XCTAssertTrue(overview.waitForExistence(timeout: 6))
        overview.tap()
        app.buttons["К персонажу"].tap()
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
        menu.tap()
        XCTAssertTrue(app.buttons["resumeOnline"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["rpShortcut_gps"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
    }
}
