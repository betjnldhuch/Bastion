import XCTest

final class LauncherUITests: XCTestCase {
    private func openLauncherWithNickname(world: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        if let world { app.launchEnvironment["BASTION_UI_WORLD"] = world }
        app.launch()
        let nickname = app.textFields["nickname"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 12))
        if nickname.value as? String != "Ivan_Petrov" {
            nickname.tap()
            nickname.typeText("Ivan_Petrov\n")
        }
        XCTAssertEqual(nickname.value as? String, "Ivan_Petrov")
        return app
    }

    func testOpensBuiltInPortAndReturnsToLauncher() {
        let app = openLauncherWithNickname()
        let settings = app.buttons["openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 6))
        settings.tap()
        let enter = app.buttons["enterPort"]
        XCTAssertTrue(app.navigationBars["Настройки"].waitForExistence(timeout: 6))
        for _ in 0..<3 where !enter.exists || !enter.isHittable { app.swipeUp() }
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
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
        let download = app.buttons["launcher.downloadGameCache"]
        XCTAssertTrue(download.waitForExistence(timeout: 8))
        XCTAssertTrue(download.isEnabled)
        XCTAssertEqual(download.label, "УСТАНОВИТЬ")
        XCTAssertTrue(app.staticTexts["launcher.cacheSize"].label.contains("440"))
        XCTAssertTrue(app.staticTexts["Полный кэш Peace с текстурами интерьеров и транспорта."].exists)
        download.tap()
        let confirmation = app.alerts["Установить кэш игры?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        XCTAssertTrue(confirmation.buttons["Скачать и установить"].isEnabled)
        confirmation.buttons["Отменить"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["launcher.cancelGameInstall"].exists)
        let online = app.buttons["enterOnline"]
        XCTAssertEqual(online.label, "Ручной вход")
        if !online.isHittable { app.swipeUp() }
        online.tap()
        XCTAssertTrue(app.textFields["onlineAddress"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["connectOnline"].isEnabled)
        XCTAssertTrue(app.buttons["downloadGameCache"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["downloadGameCache"].isEnabled)
        XCTAssertTrue(app.buttons["selectGameMap"].exists)
        XCTAssertTrue(app.buttons["installGameZip"].exists)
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
        let line = app.staticTexts["lastMessage"]
        guard line.waitForExistence(timeout: 10) else {
            return XCTFail("Сообщение из тестового мира не появилось на экране")
        }
        XCTAssertEqual(line.label, "Привет")
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(menu.isHittable)
        app.buttons["onlineChat"].tap()
        let input = app.textFields["chatInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        input.typeText("/gps")
        XCTAssertTrue(app.buttons["Отправить"].isEnabled)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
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

    func testLandscapeLauncherAndInteriorOverview() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":2549,"y":-1287,"z":1060,"spawned":true,
         "virtualWorld":51,"interior":2,"sequence":5,"messages":[],"nearby":[]}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let online = app.buttons["enterOnline"]
        XCTAssertTrue(online.waitForExistence(timeout: 6))
        XCTAssertTrue(online.isHittable)
        online.tap()
        let map = app.buttons["openWorldMap"]
        XCTAssertTrue(map.waitForExistence(timeout: 6))
        map.tap()
        XCTAssertTrue(app.buttons["Весь мир"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["К персонажу"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(map.waitForExistence(timeout: 6))
    }
}
