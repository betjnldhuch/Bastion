import XCTest

final class LauncherUITests: XCTestCase {
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "bastion-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    private func openLauncherWithNickname(world: String? = nil, landscape: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        if let world { app.launchEnvironment["BASTION_UI_WORLD"] = world }
        app.launch()
        let nickname = app.textFields["nickname"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 12))
        if nickname.value as? String != "Ivan_Petrov" {
            XCTAssertTrue(nickname.isHittable)
            nickname.tap()
            // A cold simulator can take several seconds to launch the input service.
            if !app.keyboards.firstMatch.waitForExistence(timeout: 8) {
                capture("nickname-focus")
                nickname.tap()
            }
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
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 8))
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
        let back = app.buttons["closeSettings"]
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
        capture("portrait")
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
         "gps":{"x":2000,"y":-1680,"z":15},
         "drive":{"canEnter":true,"canControl":false,"canEnterPassenger":true},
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
        XCTAssertTrue(app.buttons["За руль"].exists)
        XCTAssertTrue(app.buttons["Пассажиром · G"].exists)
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
        let shift = app.buttons["chatKey_⇧"]
        XCTAssertTrue(shift.waitForExistence(timeout: 6))
        shift.tap()
        app.buttons["chatKey_ё"].tap()
        app.buttons["chatKey_ж"].tap()
        XCTAssertEqual(input.value as? String, "Ёж")
        XCTAssertEqual(app.staticTexts["chatCount"].label, "2/128")
        capture("chat-russian")
        let erase = app.buttons["chatKey_⌫"]
        erase.tap()
        erase.tap()
        app.buttons["chatKey_en"].tap()
        app.buttons["chatKey_/"].tap()
        let gpsSuggestion = app.buttons["chatSuggestion/gps"]
        XCTAssertTrue(gpsSuggestion.waitForExistence(timeout: 6))
        app.buttons["chatKey_g"].tap()
        gpsSuggestion.tap()
        XCTAssertEqual(input.value as? String, "/gps")
        XCTAssertFalse(gpsSuggestion.exists)
        erase.tap()
        erase.tap()
        erase.tap()
        XCTAssertEqual(input.value as? String, "/")
        app.buttons["switchChatKeyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText("gp")
        app.buttons["switchChatKeyboard"].tap()
        let last = app.buttons["chatKey_s"]
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        last.tap()
        XCTAssertEqual(input.value as? String, "/gps")
        XCTAssertEqual(app.staticTexts["chatCount"].label, "4/128")
        XCTAssertTrue(app.buttons["Отправить"].isEnabled)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        app.buttons["onlineChat"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        XCTAssertEqual(input.value as? String, "/gps")
        XCTAssertFalse(app.staticTexts["chatWarning"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        app.buttons["openWorldMap"].tap()
        let overview = app.buttons["Весь мир"]
        XCTAssertTrue(overview.waitForExistence(timeout: 6))
        let span = app.staticTexts["mapSpan"]
        XCTAssertEqual(span.label, "400 м")
        app.buttons["Приблизить"].tap()
        XCTAssertEqual(span.label, "200 м")
        app.buttons["Отдалить"].tap()
        XCTAssertEqual(span.label, "400 м")
        overview.tap()
        XCTAssertEqual(span.label, "6 км")
        app.buttons["Показать цель GPS"].tap()
        XCTAssertNotEqual(span.label, "6 км")
        capture("gps")
        app.buttons["К персонажу"].tap()
        XCTAssertEqual(span.label, "400 м")
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        guard app.buttons["resumeOnline"].waitForExistence(timeout: 10) else {
            capture("menu-missed")
            return XCTFail("Меню после возврата с карты не открылось")
        }
        XCTAssertTrue(app.buttons["rpShortcut_gps"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
    }

    func testLandscapeLauncherAndInteriorOverview() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":2549,"y":-1287,"z":1060,"spawned":true,
         "virtualWorld":51,"interior":2,"sequence":5,"messages":[],"nearby":[]}
        """#
        let app = openLauncherWithNickname(world: snapshot, landscape: true)
        let online = app.buttons["enterOnline"]
        XCTAssertTrue(online.waitForExistence(timeout: 6))
        XCTAssertTrue(online.isHittable)
        capture("landscape")
        XCTAssertTrue(app.buttons["serverRefresh"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["launcher.banner"].exists)
        app.buttons["openSettings"].tap()
        let done = app.buttons["closeSettings"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Лимит FPS"].exists)
        XCTAssertTrue(app.buttons["launcher.downloadGameCache"].isHittable)
        capture("settings")
        let files = app.buttons["settings.files"]
        let reset = app.buttons["resetServers"]
        let custom = app.buttons["chooseServer"]
        for _ in 0..<3 where !files.exists || !files.isHittable || !reset.exists || !reset.isHittable || !custom.exists || !custom.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(files.isHittable)
        XCTAssertTrue(reset.isHittable)
        XCTAssertTrue(custom.isHittable)
        XCTAssertTrue(app.textFields["nickname"].isHittable)
        XCTAssertTrue(online.isHittable)
        capture("settings-scroll")
        done.tap()
        XCTAssertTrue(app.buttons["openSettings"].waitForExistence(timeout: 6))
        online.tap()
        let map = app.buttons["openWorldMap"]
        XCTAssertTrue(map.waitForExistence(timeout: 6))
        map.tap()
        XCTAssertTrue(app.buttons["Весь мир"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["К персонажу"].exists)
        XCTAssertFalse(app.buttons["Показать цель GPS"].exists)
        XCTAssertEqual(app.staticTexts["mapSpan"].label, "6 км")
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(map.waitForExistence(timeout: 6))
    }
}
