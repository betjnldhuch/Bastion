import XCTest

final class LauncherUITests: XCTestCase {
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "bastion-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    private func waitForTap(_ element: XCUIElement, timeout: TimeInterval = 12) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { object, _ in
            guard let item = object as? XCUIElement else { return false }
            return item.exists && item.isEnabled && item.isHittable
        }, object: element)
        return XCTWaiter.wait(for: [ready], timeout: timeout) == .completed
    }

    // On launch, rotation or dismissal the accessibility element can exist
    // before UIKit has an activation point. Asking for isHittable on that
    // intermediate frame can fail the test instead of returning false.
    private func settled(_ element: XCUIElement, in app: XCUIApplication, landscape: Bool,
                         timeout requested: TimeInterval? = nil) -> Bool {
        // On Intel with the full map, a single pass through the accessibility
        // tree can take 15 s. Keep both matching frames and the hit test.
        #if arch(x86_64) && BASTION_FULL_CACHE
        let timeout: TimeInterval = 40
        #else
        let timeout: TimeInterval = 12
        #endif
        let until = ProcessInfo.processInfo.systemUptime + (requested ?? timeout)
        var previous: CGRect?
        repeat {
            let screen = app.frame
            var current: CGRect?
            if !screen.isEmpty, (screen.width > screen.height) == landscape, element.exists {
                let box = element.frame
                if !box.isEmpty, screen.contains(box), element.isEnabled {
                    if previous == box, element.isHittable { return true }
                    current = box
                }
            }
            previous = current
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        } while ProcessInfo.processInfo.systemUptime < until
        return false
    }

    private func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "sliding your finger across the letters")).firstMatch
        guard tip.exists else { return }
        let next = app.buttons["Continue"]
        guard waitForTap(next, timeout: 8) else { return XCTFail("Не закрывается подсказка клавиатуры") }
        next.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    }

    private func acceptNickname(_ app: XCUIApplication, landscape: Bool, typed: String, expected: String) {
        let nickname = app.textFields["nickname"]
        let correction = app.buttons["nickname.correct"]
        let offered = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "Исправить на " + expected),
            object: correction)
        guard XCTWaiter.wait(for: [offered], timeout: 30) == .completed,
              settled(correction, in: app, landscape: landscape, timeout: 30),
              nickname.value as? String == typed else {
            capture("nickname-incomplete")
            return XCTFail("Не предложено исправление для полного имени \(typed)")
        }
        // One tap must both commit the suggested value and dismiss the
        // keyboard. Recheck after focus changes, before a possible relaunch.
        correction.tap()
        let applied = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value == %@", expected), object: nickname)
        let closed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        guard XCTWaiter.wait(for: [applied, closed], timeout: 30) == .completed,
              !correction.exists, nickname.value as? String == expected else {
            capture("nickname-correction-failure")
            return XCTFail("После одного нажатия не сохранился ник \(expected)")
        }
    }

    private func openLauncherWithNickname(world: String? = nil, landscape: Bool = false, checkSkins: Bool = false, recall: Bool = false, buses: Bool = false, holdBus: Bool = false, crossing: Bool = false, lostCar: Bool = false, turn: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchEnvironment["BASTION_UI_CATALOG"] = "bundled"
        if let world { app.launchEnvironment["BASTION_UI_WORLD"] = world }
        let run = UUID().uuidString
        app.launchEnvironment["BASTION_UI_RUN"] = run
        // Vehicle input tests start with a saved name. Correcting a name
        // can leave XCTest waiting for keyboard animations on every tap.
        // Keep real keyboard entry in the dedicated edit and upgrade tests.
        if crossing || lostCar || turn || buses {
            app.launchArguments += ["-nickname", "Ivan_Petrov"]
        }
        if buses { app.launchEnvironment["BASTION_UI_BUS"] = run }
        if crossing || lostCar || turn { app.launchEnvironment["BASTION_UI_CROSSING"] = run }
        if turn { app.launchEnvironment["BASTION_UI_TURN"] = run }
        if lostCar { app.launchEnvironment["BASTION_UI_LOST_CAR"] = run }
        if holdBus { app.launchEnvironment["BASTION_UI_HOLD_BUS"] = run }
        if checkSkins { app.launchEnvironment["BASTION_SKIN_CHECK"] = run }
        if recall { app.launchEnvironment["BASTION_UI_RECALL"] = "1" }
        app.launch()
        let nickname = app.textFields["nickname"]
        guard settled(nickname, in: app, landscape: landscape, timeout: 60) else {
            capture("nickname-unreachable")
            XCTFail("Поле ника недоступно для ввода после запуска")
            return app
        }
        if nickname.value as? String != "Ivan_Petrov" {
            nickname.tap()
            // A cold simulator can take several seconds to launch the input service.
            if !app.keyboards.firstMatch.waitForExistence(timeout: 8) {
                capture("nickname-focus")
                nickname.tap()
            }
            dismissKeyboardTip(app)
            nickname.typeText("ivan petrov")
            acceptNickname(app, landscape: landscape, typed: "ivan petrov", expected: "Ivan_Petrov")
        }
        XCTAssertEqual(nickname.value as? String, "Ivan_Petrov")
        return app
    }

    #if BASTION_FULL_CACHE
    private var stationSnapshot: String { #"""
        {"nick":"Ivan_Petrov","skin":99,"heading":0,"x":1743,"y":-1862,"z":13.58,
         "spawned":true,"virtualWorld":0,"interior":0,"sequence":1,"canMove":true,"messages":[],
         "nearby":[{"id":1,"name":"Left_Player","skin":146,"heading":90,"x":1741,"y":-1859,"z":13.58},
                   {"id":2,"name":"Right_Player","skin":228,"heading":180,"x":1745,"y":-1859,"z":13.58}]}
        """#
    }

    // Both identifiers are also used before the saved cache is indexed
    // (manual entry and install). Wait for the restored action itself.
    // A cold simulator can take over 10 s for a single accessibility query.
    private func restoredAction(_ button: XCUIElement, label: String, timeout: TimeInterval = 120) -> Bool {
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", label), object: button)
        guard XCTWaiter.wait(for: [ready], timeout: timeout) == .completed else { return false }
        return waitForTap(button, timeout: 45) && button.label == label
    }

    func testBasePeaceUpgradesInPlaceAndKeepsProfile() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname(world: stationSnapshot, checkSkins: true)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "server.")).firstMatch
        XCTAssertTrue(selected.isSelected)
        let server = selected.identifier
        let play = app.buttons["enterOnline"]
        let update = app.buttons["launcher.downloadGameCache"]
        let textures = "Полные текстуры · 440 МБ"
        app.terminate()
        app.launchEnvironment["BASTION_UI_LEGACY_PEACE"] = app.launchEnvironment["BASTION_UI_RUN"]
        app.launch()
        guard restoredAction(play, label: "ИГРАТЬ", timeout: 600),
              restoredAction(update, label: textures) else {
            capture("legacy-install-failure")
            return XCTFail("Нет игры с предложением текстур после установки базовой карты")
        }
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "BASTION_UI_LEGACY_PEACE")
        app.launch()
        guard restoredAction(play, label: "ИГРАТЬ") else {
            capture("legacy-restore-failure")
            return XCTFail("После перезапуска с базовой картой недоступна кнопка игры")
        }
        guard restoredAction(update, label: textures) else {
            capture("legacy-offer-failure")
            return XCTFail("На восстановленной карте не предложены полные текстуры")
        }
        XCTAssertEqual(play.label, "ИГРАТЬ")
        let controls = ["launcher.downloadGameCache", "nickname", "enterOnline"]
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            guard let frames = settledFrames(app, controls, orientation) else { return }
            let screen = frames[0], offer = frames[1], nickname = frames[2], enter = frames[3]
            XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(offer))
            XCTAssertGreaterThanOrEqual(offer.height, 43)
            XCTAssertFalse(offer.intersects(nickname))
            XCTAssertFalse(offer.intersects(enter))
            if orientation == .portrait {
                XCTAssertGreaterThanOrEqual(offer.width, min(1120, screen.width - 32) - 1)
                XCTAssertLessThanOrEqual(offer.maxY, min(nickname.minY, enter.minY))
            }
            XCTAssertTrue(update.isHittable)
            XCTAssertTrue(play.isHittable)
            XCTAssertEqual(update.label, textures)
            XCTAssertEqual(app.buttons.matching(identifier: "launcher.downloadGameCache").count, 1)
            if orientation == .landscapeLeft { capture("legacy-wide-update") }
        }
        XCTAssertTrue(app.buttons[server].isSelected)
        XCTAssertEqual(app.textFields["nickname"].value as? String, "Ivan_Petrov")
        capture("legacy-before-update")
        update.tap()
        let upgrade = app.alerts.firstMatch.buttons["Обновить и играть"]
        guard waitForTap(upgrade, timeout: 30) else {
            capture("legacy-confirmation-missing")
            return XCTFail("Нет действия обновления с входом")
        }
        upgrade.tap()
        let scene = app.descendants(matching: .any)["onlineWorld3D"]
        guard scene.waitForExistence(timeout: 600),
              waitForTap(app.descendants(matching: .any)["onlineStick"], timeout: 60) else {
            capture("legacy-upgrade-failure")
            return XCTFail("Не открылась игра после обновления")
        }
        let rendered = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH %@", "station: 3 upright, level camera frames="),
            object: scene)
        let result = XCTWaiter.wait(for: [rendered], timeout: 60)
        capture("legacy-upgraded")
        XCTAssertEqual(result, .completed, scene.value as? String ?? "Нет кадра с моделями")
        app.terminate()
        app.launch()
        guard restoredAction(play, label: "ИГРАТЬ") else {
            capture("legacy-upgraded-restore-failure")
            return XCTFail("Нет входа после перезапуска с полными текстурами")
        }
        XCTAssertEqual(play.label, "ИГРАТЬ")
        XCTAssertFalse(update.exists)
        XCTAssertTrue(app.buttons[server].isSelected)
        XCTAssertEqual(app.textFields["nickname"].value as? String, "Ivan_Petrov")
        capture("legacy-relaunch")
        app.buttons["openSettings"].tap()
        let files = app.buttons["settings.files"]
        for _ in 0..<4 where !files.isHittable { app.swipeUp() }
        guard waitForTap(files) else { return XCTFail("Нет управления файлами") }
        files.tap()
        let verify = app.buttons["verifyInstalledCache"]
        XCTAssertTrue(verify.waitForExistence(timeout: 10))
        for _ in 0..<3 where !verify.isHittable { app.swipeUp() }
        guard waitForTap(verify) else { return XCTFail("Нет проверки установленной карты") }
        verify.tap()
        let report = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Сверка SHA-256 пройдена")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 180))
        capture("legacy-integrity")
    }

    func testStationWithDownloadedSkins() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let snapshot = stationSnapshot
        let app = openLauncherWithNickname(world: snapshot, checkSkins: true)
        let install = app.buttons["launcher.downloadGameCache"]
        guard install.waitForExistence(timeout: 12) else { return XCTFail("Нет загрузки Peace") }
        install.tap()
        let play = app.alerts.firstMatch.buttons["Установить и играть"]
        guard play.waitForExistence(timeout: 6) else { return XCTFail("Нет установки с входом") }
        play.tap()
        let scene = app.descendants(matching: .any)["onlineWorld3D"]
        guard scene.waitForExistence(timeout: 600) else {
            capture("cache-install-failure")
            return XCTFail("После загрузки не открылась сцена вокзала")
        }
        // A menu exists during loading too. Do not query its hit point while
        // SwiftUI is replacing the overlay with the playable controls.
        let playableStick = app.descendants(matching: .any)["onlineStick"]
        guard playableStick.waitForExistence(timeout: 60),
              waitForTap(playableStick, timeout: 60),
              waitForTap(app.buttons["onlineMenu"], timeout: 60) else {
            capture("station-loading-timeout")
            return XCTFail("Управление не появилось после загрузки окружения")
        }
        XCTAssertFalse(app.descendants(matching: .any)["onlineRegionLoading"].exists)
        var originalViewport: String?
        func check(_ name: String, yaw: Float? = nil, minimumBack: Float = 0) {
            // Require a fresh render after each gesture, not a cached accessibility value.
            let prior = scene.value as? String ?? ""
            let predicate = NSPredicate(format: "(value BEGINSWITH %@ AND value != %@) OR value BEGINSWITH %@ OR value BEGINSWITH %@",
                                        "station: 3 upright, level camera frames=", prior, "camera failure", "skin failure")
            let ready = XCTNSPredicateExpectation(predicate: predicate, object: scene)
            let result = XCTWaiter.wait(for: [ready], timeout: 60)
            capture(name)
            let report = scene.value as? String ?? "scene unavailable"
            print("Bastion \(name) \(report)")
            let instance = report.components(separatedBy: " view=").last ?? ""
            XCTAssertNotNil(UUID(uuidString: instance), report)
            if let originalViewport {
                XCTAssertEqual(instance, originalViewport, "После возврата создан новый SCNView")
            } else {
                originalViewport = instance
            }
            let log = XCTAttachment(string: report)
            log.name = name + "-camera"
            log.lifetime = .keepAlways
            add(log)
            XCTAssertEqual(result, .completed, report)
            XCTAssertTrue(report.hasPrefix("station: 3 upright, level camera frames="), report)
            if let yaw {
                func measure(_ key: String) -> Float? {
                    guard let field = report.split(separator: " ").first(where: { $0.hasPrefix(key) }) else { return nil }
                    return Float(field.dropFirst(key.count))
                }
                guard let actual = measure("yaw="), let back = measure("back="),
                      actual.isFinite, back.isFinite else { return XCTFail(report) }
                XCTAssertEqual(actual, yaw, accuracy: yaw == 0 ? 0.1 : 6, report)
                XCTAssertGreaterThan(back, minimumBack, report)
            }
        }
        guard settled(scene, in: app, landscape: false) else {
            capture("station-unsettled")
            return XCTFail("Область камеры не готова для жеста \(scene.frame), экран \(app.frame)")
        }
        check("station-skins", yaw: 0, minimumBack: 2)
        let turnedYaw = -Float(scene.frame.width) * 0.44 * 0.28
        let start = scene.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.40))
        let end = scene.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.55))
        start.press(forDuration: 0.1, thenDragTo: end)
        let reset = app.buttons["resetFollowCamera"]
        guard reset.waitForExistence(timeout: 5) else {
            capture("station-swipe-failure")
            return XCTFail("Нет возврата камеры после свайпа \(scene.frame), экран \(app.frame), \(scene.value as? String ?? "нет кадра")")
        }
        check("station-turned", yaw: turnedYaw, minimumBack: 2.5)
        app.buttons["onlineChat"].tap()
        guard app.textFields["chatInput"].waitForExistence(timeout: 8) else { return XCTFail("Не открыт чат") }
        XCTAssertFalse(app.buttons["onlineMenu"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 6))
        check("station-after-chat")
        XCUIDevice.shared.orientation = .landscapeLeft
        let input = app.textFields["chatInput"]
        let send = app.buttons["Отправить"]
        app.buttons["onlineChat"].tap()
        guard input.waitForExistence(timeout: 8) else { return XCTFail("Не открыт чат в альбомном режиме") }
        for key in ["й", "о", "у"] { app.buttons["chatKey_" + key].tap() }
        XCTAssertEqual(input.value as? String, "йоу")
        send.tap()
        let line = app.staticTexts["lastMessage"]
        guard line.waitForExistence(timeout: 8) else { return XCTFail("Нет ответа на сообщение") }
        XCTAssertEqual(line.label, "Ivan_Petrov говорит: йоу")
        XCTAssertFalse(input.exists)
        XCTAssertTrue(reset.waitForExistence(timeout: 6))
        check("station-after-send")

        app.buttons["onlineChat"].tap()
        guard input.waitForExistence(timeout: 8) else { return XCTFail("Чат не открылся повторно") }
        app.buttons["chatKey_en"].tap()
        for key in ["/", "r", "u", "l", "e", "s"] { app.buttons["chatKey_" + key].tap() }
        XCTAssertEqual(input.value as? String, "/rules")
        send.tap()
        let accept = app.buttons["dialogAccept"]
        // WebKit may automatically fall back to the native form after 8 seconds.
        // Wait for that transition before trying to switch the presentation.
        if !accept.waitForExistence(timeout: 12) {
            let native = app.buttons["Вид iOS"]
            if waitForTap(native, timeout: 4), !accept.exists { native.tap() }
        }
        guard waitForTap(accept) else {
            capture("station-dialog-timeout")
            return XCTFail("Нет окна правил")
        }
        XCTAssertFalse(app.buttons["onlineMenu"].exists)
        capture("station-dialog")
        accept.tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 8))
        check("station-after-dialog")
        XCUIDevice.shared.orientation = .portrait
        let portraitMenu = app.buttons["onlineMenu"]
        guard settled(portraitMenu, in: app, landscape: false) else {
            capture("station-menu-layout")
            return XCTFail("Меню недоступно после поворота")
        }
        check("station-before-menu")
        portraitMenu.tap()
        let back = app.buttons["resumeOnline"]
        guard waitForTap(back) else {
            capture("station-menu-failure")
            return XCTFail("Не открылось меню")
        }
        back.tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 6))
        check("station-after-menu")
        app.buttons["openWorldMap"].tap()
        let resume = app.buttons["resumeOnline"]
        let overview = app.buttons["Весь мир"]
        XCTAssertTrue(overview.waitForExistence(timeout: 6))
        XCTAssertTrue(resume.waitForExistence(timeout: 6))
        XCUIDevice.shared.orientation = .landscapeLeft
        // Reproduce the overview-to-world transition in the phone recording.
        guard settled(overview, in: app, landscape: true) else {
            capture("station-overview-layout")
            return XCTFail("Кнопка обзора недоступна после поворота")
        }
        overview.tap()
        let span = app.staticTexts["mapSpan"]
        XCTAssertTrue(span.waitForExistence(timeout: 6))
        XCTAssertEqual(span.label, "6 км")
        capture("station-map-overview")
        resume.tap()
        XCTAssertFalse(span.exists)
        XCTAssertTrue(reset.waitForExistence(timeout: 6))
        check("station-skins-after-map", yaw: turnedYaw, minimumBack: 2.5)
        reset.tap()
        XCTAssertFalse(reset.exists)
        check("station-reset", yaw: 0, minimumBack: 2)

        let stick = app.descendants(matching: .any)["onlineStick"]
        guard stick.waitForExistence(timeout: 8), stick.isHittable else {
            return XCTFail("После карты недоступен джойстик")
        }
        let forward = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16))
        forward.press(forDuration: 0.85)
        let stopped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Шаг вперёд и остановка"), object: line)
        guard XCTWaiter.wait(for: [stopped], timeout: 10) == .completed else {
            capture("station-walk-failure")
            return XCTFail("После карты нет принятого шага вперёд и последующей остановки")
        }
        XCTAssertEqual(stick.value as? String, "По центру")
        check("station-after-walk")

        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        // Face the station from the road with a textured vehicle in view.
        app.launchEnvironment["BASTION_UI_WORLD"] = #"""
        {"nick":"Ivan_Petrov","skin":99,"heading":180,"x":1743,"y":-1873,"z":13.58,
         "spawned":true,"virtualWorld":0,"interior":0,"sequence":1,"canMove":true,"messages":[],
         "vehicles":[{"id":46,"model":416,"x":1741,"y":-1878,"z":13.58,"angle":90,"color1":1,"color2":3}],
         "nearby":[{"id":1,"name":"Left_Player","skin":146,"heading":90,"x":1745,"y":-1876,"z":13.58},
                   {"id":2,"name":"Right_Player","skin":228,"heading":180,"x":1741,"y":-1876,"z":13.58}]}
        """#
        app.launch()
        let savedNick = app.textFields["nickname"]
        guard savedNick.waitForExistence(timeout: 20) else { return XCTFail("Не открыт лаунчер после перезапуска") }
        XCTAssertEqual(savedNick.value as? String, "Ivan_Petrov")
        let replay = app.buttons["enterOnline"]
        guard restoredAction(replay, label: "ИГРАТЬ") else {
            capture("cache-relaunch-failure")
            return XCTFail("После перезапуска кэш Peace не восстановлен")
        }
        XCTAssertEqual(replay.label, "ИГРАТЬ")
        XCTAssertFalse(install.exists)
        capture("cache-relaunch")
        replay.tap()
        guard scene.waitForExistence(timeout: 90) else { return XCTFail("Не открыт вокзал после перезапуска") }
        originalViewport = nil
        XCUIDevice.shared.orientation = .landscapeLeft
        check("station-relaunch")
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["BASTION_UI_WORLD"] = snapshot
        let profile = app.launchEnvironment["BASTION_UI_RUN"]
        app.launchEnvironment["BASTION_UI_MOVED"] = profile
        app.launch()
        let moved = app.buttons["server.192.0.2.27:25015"]
        guard moved.waitForExistence(timeout: 60) else { return XCTFail("Не сменился каталог") }
        XCTAssertTrue(moved.isSelected)
        let enter = app.buttons["enterOnline"]
        guard enter.waitForExistence(timeout: 120) else {
            capture("cache-move-failure")
            return XCTFail("После смены адреса кэш не восстановлен")
        }
        XCTAssertEqual(enter.label, "ИГРАТЬ")
        XCTAssertFalse(install.exists)
        capture("cache-moved")
        enter.tap()
        guard scene.waitForExistence(timeout: 90) else { return XCTFail("Не открыт вокзал после переноса") }
        originalViewport = nil
        check("station-moved")
        checkStationDrive(app)
        checkStationDrive(app, crowd: true)
        checkStationDrive(app, crowd: true, boundary: true)
        checkStationDrive(app, convoy: true)
    }

    private var coldStationAssets: String?

    private func checkStationDrive(_ app: XCUIApplication, crowd: Bool = false, boundary: Bool = false,
                                   convoy: Bool = false) {
        let route = convoy ? "convoy" : (boundary ? "boundary" : (crowd ? "crowd" : "road"))
        // Keep this installation and profile. Use the normal renderer and
        // frame meter instead of the continuous camera test delegate.
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "BASTION_SKIN_CHECK")
        let profile = app.launchEnvironment["BASTION_UI_RUN"]
        app.launchEnvironment["BASTION_UI_STATION_DRIVE"] = profile
        app.launchEnvironment["BASTION_UI_CONVOY"] = convoy ? profile : nil
        app.launchEnvironment["BASTION_UI_WORLD"] = #"""
        {"nick":"Ivan_Petrov","skin":99,"heading":270,"x":1736,"y":-1859,"z":13.58,
         "spawned":true,"virtualWorld":0,"interior":0,"sequence":5,"canKey":true,"messages":[],
         "drive":{"canEnter":false,"canControl":true,"vehicleID":12,"seat":0},
         "vehicles":[{"id":12,"model":420,"x":1736,"y":-1859,"z":13.58,"angle":270,"color1":6,"color2":1,"occupied":true},
                     {"id":25,"model":416,"x":1756,"y":-1859,"z":13.58,"angle":270,"color1":1,"color2":3,"occupied":true}],
         "nearby":[{"id":1,"name":"Rider","skin":146,"heading":270,"x":1736,"y":-1859,"z":13.58,"vehicleID":12,"seat":1},
                   {"id":2,"name":"Walker","skin":228,"heading":270,"x":1746,"y":-1862.7,"z":13.58},
                   {"id":3,"name":"Medic","skin":146,"heading":270,"x":1756,"y":-1859,"z":13.58,"vehicleID":25,"seat":0}]}
        """#
        if crowd {
            guard let source = app.launchEnvironment["BASTION_UI_WORLD"],
                  var json = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [String: Any],
                  var walkers = json["nearby"] as? [[String: Any]] else { return XCTFail("Нет сцены вокзала") }
            for i in 0..<3 {
                let extra: [String: Any] = ["id": i + 4, "name": ["Anton", "Max", "Oleg"][i],
                    "skin": [99, 146, 228][i], "heading": 270, "x": [1741.0, 1743.4, 1748.0][i],
                    "y": -1862.7, "z": 13.58]
                walkers.append(extra)
            }
            if boundary {
                // Start 5 m before the x=1728 streaming boundary. Keep both
                // vehicle gaps and sidewalk offsets identical to the crowd run.
                guard var cars = json["vehicles"] as? [[String: Any]] else { return XCTFail("Нет машин") }
                func shifted(_ row: [String: Any]) -> [String: Any] {
                    var copy = row
                    guard let x = row["x"] as? Double else { XCTFail("Нет координаты"); return row }
                    copy["x"] = x - 13
                    return copy
                }
                json = shifted(json)
                cars = cars.map(shifted)
                json["vehicles"] = cars
                walkers = walkers.map(shifted)
            }
            json["nearby"] = walkers
            guard let data = try? JSONSerialization.data(withJSONObject: json) else {
                return XCTFail("Не удалось подготовить группу")
            }
            app.launchEnvironment["BASTION_UI_WORLD"] = String(decoding: data, as: UTF8.self)
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let enter = app.buttons["enterOnline"]
        guard waitForTap(enter, timeout: 120), enter.label == "ИГРАТЬ" else {
            capture(route + "-relaunch-failure")
            return XCTFail("Не восстановлен кэш для поездки")
        }
        enter.tap()
        let scene = app.descendants(matching: .any)["onlineWorld3D"]
        let gas = app.descendants(matching: .any)["drive.gas"]
        let prefix = "road: 2 textured cars, rider aligned, pedestrian, x="
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", prefix), object: scene)
        guard scene.waitForExistence(timeout: 90), waitForTap(gas, timeout: 60),
              XCTWaiter.wait(for: [ready], timeout: 60) == .completed else {
            capture(route + "-texture-failure")
            return XCTFail(scene.value as? String ?? "Не загружена дорога с машинами")
        }
        let companions = app.staticTexts["ride.companions"]
        func checkCompanions() {
            guard companions.waitForExistence(timeout: 8) else { return XCTFail("Нет подписи попутчика") }
            XCTAssertEqual(companions.label, "С вами · Rider [1]")
            XCTAssertTrue(app.frame.contains(companions.frame))
            XCTAssertFalse(companions.frame.intersects(gas.frame))
            XCTAssertFalse(companions.frame.intersects(app.buttons["Выйти из машины"].frame))
            XCTAssertLessThan(companions.frame.maxY, app.buttons["Выйти из машины"].frame.minY)
            XCTAssertTrue(app.buttons["Выйти из машины"].isHittable)
            XCTAssertFalse(companions.frame.intersects(app.buttons["onlineMenu"].frame))
        }
        checkCompanions()
        let start = scene.value as? String
        capture(route + "-start")
        gas.press(forDuration: 5.0)
        let line = app.staticTexts["lastMessage"]
        let message = convoy ? "Колонна остановилась" : "Проезд проверен"
        let released = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label BEGINSWITH %@", message), object: line)
        guard XCTWaiter.wait(for: [released], timeout: 12) == .completed else {
            capture(route + "-stop-failure")
            return XCTFail(line.exists ? line.label : "Нет подтверждения поездки")
        }
        if boundary {
            let replaced = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value CONTAINS %@", "swap-frame="), object: scene)
            XCTAssertEqual(XCTWaiter.wait(for: [replaced], timeout: 12), .completed, "Не подменился участок карты")
        }
        let idle = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "draw=idle/"), object: scene)
        XCTAssertEqual(XCTWaiter.wait(for: [idle], timeout: 8), .completed, "Отрисовка не вернулась в экономный режим")
        if !convoy {
            let speed = app.descendants(matching: .any)["drive.speed"]
            XCTAssertTrue(speed.waitForExistence(timeout: 5))
            XCTAssertEqual(speed.label, "0 км/ч", line.label)
            XCTAssertTrue(line.label.contains("докат"), line.label)
            print("Bastion stop", route, speed.label, line.label)
        }
        let finish = scene.value as? String ?? "missing"
        let activeCount = finish.components(separatedBy: "draw=idle/").last?.split(separator: ",").first
        XCTAssertGreaterThan(Int(activeCount.map(String.init) ?? "") ?? 0, 3, finish)
        XCTAssertTrue(finish.hasPrefix(prefix), finish)
        XCTAssertTrue(finish.contains(boundary ? "swaps=1," : "swaps=0,"), finish)
        let frames = finish.components(separatedBy: "moving-frames=").last?.split(separator: ",").first
        XCTAssertGreaterThan(Int(frames.map(String.init) ?? "") ?? 0, 10, finish)
        // A stationary camera and car alone cannot demonstrate alignment.
        // Require eastward travel of the rendered map, even across a swap.
        let travel = finish.components(separatedBy: "map-travel=").last?.split(separator: ",").first
        let metres = Double(travel.map(String.init) ?? "") ?? 0
        XCTAssertGreaterThan(metres, 7, finish)
        if convoy {
            func number(_ key: String) throws -> Double {
                let field = try XCTUnwrap(finish.components(separatedBy: key + "=").dropFirst().first)
                return try XCTUnwrap(Double(String(field.prefix { $0 != "," })), finish)
            }
            XCTAssertGreaterThan(metres, 12, finish)
            XCTAssertLessThanOrEqual(metres, 24.01, finish)
            XCTAssertGreaterThanOrEqual(try number("late-steps"), 2, finish)
            XCTAssertGreaterThan(try number("convoy-frames"), 20, finish)
            XCTAssertLessThan(try number("convoy-error"), 0.20, finish)
        } else {
            XCTAssertLessThan(metres, 13.54, finish)
        }
        XCTAssertTrue(finish.contains("aligned=true,"), finish)
        XCTAssertTrue(finish.contains("car-first=\(boundary),"), finish)
        XCTAssertNotEqual(start, finish)
        XCTAssertTrue(start?.contains("shared=0/") == true, start ?? "missing first region")
        XCTAssertTrue(start?.hasSuffix("missing=0") == true, start ?? "missing first region")
        XCTAssertTrue(finish.hasSuffix("missing=0"), finish)
        if boundary {
            // Compare the loaded placements AND the missing-material count
            // against the cold load of this exact destination cell.
            let expected = coldStationAssets
            let assets = finish.components(separatedBy: "objects=").last
            XCTAssertNotNil(expected)
            XCTAssertEqual(assets, expected, finish)
            XCTAssertTrue(finish.contains("swap-frame="), finish)
            XCTAssertFalse(finish.contains("shared=0/"), finish)
            XCTAssertTrue(finish.contains("shared="), finish)
        } else {
            XCTAssertTrue(finish.contains("shared=0/"), finish)
            XCTAssertTrue(finish.contains("objects="), finish)
            coldStationAssets = finish.components(separatedBy: "objects=").last
        }
        XCTAssertTrue(finish.contains(crowd ? "probed=4/4" : "probed=1/1"), finish)
        XCTAssertTrue(finish.contains("grid=off"), finish)
        func checkVisibleNames(_ status: String) {
            let tags = status.components(separatedBy: "tags=").last?.split(separator: ",").first
            let visible = tags?.split(separator: "/").compactMap { entry -> Double? in
                guard let value = entry.split(separator: "=").last else { return nil }
                return Double(value)
            } ?? []
            XCTAssertEqual(visible.count, 4, status)
            XCTAssertTrue(visible.allSatisfy { (0...1.05).contains($0) }, status)
            XCTAssertTrue(tags?.split(separator: "/").contains(where: { $0.hasPrefix("4=") }) == true, status)
        }
        if crowd { checkVisibleNames(finish) }
        XCTAssertTrue(finish.contains("floors=ok 24/24"), finish)
        XCTAssertTrue(finish.contains("sight=ok 24/24"), finish)
        print("Bastion road test", route, finish, line.label)
        capture(route + "-stop")
        if crowd && !boundary {
            // No new drive packet. The release itself must recheck the wall
            // and the reset must restore the exact original player offsets.
            let before = finish.components(separatedBy: "tags=").last?.split(separator: ",").first
            let from = scene.coordinate(withNormalizedOffset: CGVector(dx: 0.41, dy: 0.47))
            let to = scene.coordinate(withNormalizedOffset: CGVector(dx: 0.47, dy: 0.47))
            from.press(forDuration: 0.1, thenDragTo: to)
            let reset = app.buttons["resetFollowCamera"]
            let manual = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value BEGINSWITH %@", "manual view settled, checks=2,"), object: scene)
            guard waitForTap(reset), XCTWaiter.wait(for: [manual], timeout: 12) == .completed else {
                capture("crowd-pan-failure")
                return XCTFail(scene.value as? String ?? "После свайпа не проверены подписи")
            }
            let panned = scene.value as? String ?? "missing"
            print("Bastion crowd pan", panned)
            capture("crowd-pan")
            checkVisibleNames(panned)
            reset.tap()
            let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", prefix), object: scene)
            XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 12), .completed)
            let restored = scene.value as? String ?? "missing"
            XCTAssertEqual(before, restored.components(separatedBy: "tags=").last?.split(separator: ",").first, restored)
            capture("crowd-reset")
        }
        XCUIDevice.shared.orientation = .portrait
        guard settled(app.buttons["onlineMenu"], in: app, landscape: false) else {
            return XCTFail("Меню недоступно после поездки")
        }
        checkCompanions()
        capture(route + "-portrait")
        checkDriveReport(app, captureName: route + "-report")
    }
    #endif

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
        let stick = app.descendants(matching: .any)["portStick"]
        guard stick.waitForExistence(timeout: 8) else { return XCTFail("Нет джойстика порта") }
        XCTAssertEqual(stick.frame.width, 112, accuracy: 1)
        let center = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.1, thenDragTo: stick.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3)))
        XCTAssertEqual(stick.value as? String, "По центру")
        XCUIDevice.shared.press(.home)
        app.activate()
        guard stick.waitForExistence(timeout: 10) else { return XCTFail("Нет управления после возврата") }
        XCTAssertTrue(stick.isHittable)
        XCTAssertEqual(stick.value as? String, "По центру")
        capture("port-resumed")
        let board = app.buttons["enterVehicle"]
        let towardsCar = stick.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.76))
        for _ in 0..<4 where !board.isEnabled { towardsCar.press(forDuration: 0.45) }
        guard board.isEnabled else { return XCTFail("Не удалось подойти к машине") }
        board.tap()
        let gas = app.descendants(matching: .any)["port.drive.gas"]
        XCTAssertTrue(gas.waitForExistence(timeout: 6))
        XCTAssertFalse(stick.exists)
        for key in ["left", "right", "brake", "gas"] {
            XCTAssertTrue(app.descendants(matching: .any)["port.drive." + key].isHittable)
        }
        capture("port-driving")
        defer { XCUIDevice.shared.orientation = .portrait }
        let steer = app.descendants(matching: .any)["port.drive.left"]
        XCUIDevice.shared.orientation = .landscapeLeft
        guard settledFrames(app, ["port.drive.left", "port.drive.gas"], .landscapeLeft) != nil else { return }
        XCTAssertTrue(steer.isHittable)
        XCTAssertTrue(gas.isHittable)
        capture("port-driving-landscape")
        gas.press(forDuration: 0.5)
        XCUIDevice.shared.orientation = .portrait
        guard settledFrames(app, ["port.drive.left", "port.drive.gas"], .portrait) != nil else { return }
        let exit = app.buttons["exitVehicle"]
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: exit)
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 8), .completed)
        exit.tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 6))
        XCTAssertFalse(gas.exists)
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

    func testCustomServerRejectsMissingPortAndSplitsAddress() {
        let app = openLauncherWithNickname()
        app.buttons["openSettings"].tap()
        let custom = app.buttons["chooseServer"]
        for _ in 0..<5 where !custom.exists || !custom.isHittable { app.swipeUp() }
        XCTAssertTrue(custom.isHittable)
        custom.tap()
        let host = app.textFields["custom.host"]
        let port = app.textFields["custom.port"]
        let check = app.buttons["custom.check"]
        XCTAssertTrue(host.waitForExistence(timeout: 8))
        XCTAssertTrue(port.exists)
        host.tap()
        host.typeText("192.168.1.10:")
        XCTAssertTrue(app.staticTexts["custom.invalid"].waitForExistence(timeout: 5))
        XCTAssertFalse(port.exists)
        XCTAssertFalse(check.isEnabled)
        host.typeText("25015\n")
        XCTAssertTrue(port.waitForExistence(timeout: 5))
        XCTAssertEqual(host.value as? String, "192.168.1.10")
        XCTAssertEqual(port.value as? String, "25015")
        XCTAssertFalse(app.staticTexts["custom.invalid"].exists)
        XCTAssertTrue(check.isEnabled)
        // Leave without contacting the example address or saving it as a server.
        app.buttons["Закрыть"].tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 5))
    }

    func testCustomServerSurvivesRelaunchWithoutBorrowingPeaceLoginOrCache() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname()
        app.buttons["openSettings"].tap()
        let custom = app.buttons["chooseServer"]
        for _ in 0..<5 where !custom.isHittable { app.swipeUp() }
        XCTAssertTrue(custom.isHittable)
        custom.tap()
        let host = app.textFields["custom.host"]
        XCTAssertTrue(host.waitForExistence(timeout: 6))
        host.tap()
        let address = "local-test.invalid:25015"
        host.typeText(address + "\n")
        let check = app.buttons["custom.check"]
        XCTAssertTrue(check.isEnabled)
        check.tap()
        let done = app.buttons["closeSettings"]
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        done.tap()
        let card = app.buttons["server." + address]
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        XCTAssertTrue(card.isSelected)
        XCTAssertTrue(card.label.contains(address))
        XCUIDevice.shared.orientation = .landscapeLeft
        let peace = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@",
                                                     "server.", "server." + address)).firstMatch
        XCTAssertTrue(peace.waitForExistence(timeout: 6))
        XCTAssertTrue(peace.isHittable)
        XCTAssertTrue(card.isHittable)
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)
        XCTAssertLessThanOrEqual(peace.frame.maxY, card.frame.minY)
        XCTAssertLessThanOrEqual(card.frame.maxY, app.buttons["enterOnline"].frame.minY)
        XCTAssertEqual(app.buttons["enterOnline"].value as? String, address)
        capture("landscape-two-servers")
        peace.tap()
        XCTAssertTrue(app.buttons["launcher.downloadGameCache"].waitForExistence(timeout: 6))
        XCTAssertTrue(peace.isSelected)
        XCTAssertEqual(app.buttons["launcher.downloadGameCache"].value as? String, "Bastion Peace")
        card.tap()
        XCTAssertTrue(app.buttons["enterOnline"].waitForExistence(timeout: 6))
        XCTAssertTrue(card.isSelected)
        XCUIDevice.shared.orientation = .portrait
        // Keep the run UUID for this restart. UDP probes and catalog refresh
        // are disabled for the bundled fixture, including the custom address.
        app.terminate()
        app.launch()
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        XCTAssertTrue(card.isSelected)
        XCTAssertEqual(app.textFields["nickname"].value as? String, "Ivan_Petrov")
        let enter = app.buttons["enterOnline"]
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
        XCTAssertEqual(enter.label, "ВОЙТИ")
        XCTAssertFalse(app.buttons["launcher.downloadGameCache"].exists)
        guard settled(enter, in: app, landscape: false) else {
            capture("custom-entry-layout")
            return XCTFail("Вход недоступен после перезапуска")
        }
        enter.tap()
        let api = app.textFields["onlineAddress"]
        XCTAssertTrue(api.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["onlineGameAddress"].label.contains(address))
        XCTAssertFalse(app.buttons["connectOnline"].isEnabled)
        XCTAssertFalse(app.buttons["downloadGameCache"].exists)
        api.tap()
        api.typeText("https://local-test.invalid:25016\n")
        XCTAssertTrue(app.buttons["connectOnline"].isEnabled)
        capture("custom-relaunch")
        app.buttons["Выйти"].tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
        enter.tap()
        XCTAssertTrue(api.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["connectOnline"].isEnabled)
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
        XCTAssertTrue(confirmation.buttons["Установить и играть"].isEnabled)
        let details = confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS %@",
                                                                    "Peace", "Ivan_Petrov"))
        XCTAssertTrue(details.firstMatch.exists)
        capture("cache-confirmation")
        confirmation.buttons["Отменить"].tap()
        XCTAssertTrue(download.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["launcher.cancelGameInstall"].exists)
        let online = app.buttons["enterOnline"]
        XCTAssertEqual(online.label, "Ручной вход")
        if !online.isHittable { app.swipeUp() }
        online.tap()
        let address = app.textFields["onlineAddress"]
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        let original = address.value as? String
        XCTAssertTrue(app.staticTexts["onlineGameAddress"].exists)
        XCTAssertTrue(app.buttons["connectOnline"].isEnabled)
        address.tap()
        address.typeText("/invalid\n")
        XCTAssertTrue(app.staticTexts["onlineAddressError"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connectOnline"].isEnabled)
        app.buttons["restoreOnlineAddress"].tap()
        XCTAssertEqual(address.value as? String, original)
        XCTAssertFalse(app.staticTexts["onlineAddressError"].exists)
        XCTAssertTrue(app.buttons["connectOnline"].isEnabled)
        XCTAssertTrue(app.buttons["downloadGameCache"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["downloadGameCache"].isEnabled)
        XCTAssertTrue(app.buttons["selectGameMap"].exists)
        XCTAssertTrue(app.buttons["installGameZip"].exists)
        capture("connection")
        app.buttons["Выйти"].tap()
        XCTAssertTrue(online.waitForExistence(timeout: 6))
    }

    func testNativeRegistrationUsesServerLimitsAndClearsOnCancel() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":0,"y":0,"z":0,"spawned":false,"sequence":5,"messages":[],"nearby":[],
         "dialog":{"id":8,"revision":4,"style":3,"title":"[ui:register]",
         "body":"{\"name\":\"Ivan_Petrov\",\"min\":6,\"max\":16,\"error\":\"Попробуй ещё раз\"}",
         "first":"Далее","second":"Назад"}}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let enter = app.buttons["enterOnline"]
        XCTAssertTrue(enter.waitForExistence(timeout: 8))
        enter.tap()
        let field = app.secureTextFields["dialogPassword"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["accountName"].label, "Ivan_Petrov")
        XCTAssertTrue(app.staticTexts["accountPrompt"].label.contains("6 до 16"))
        XCTAssertEqual(app.staticTexts["accountError"].label, "Попробуй ещё раз")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let accept = app.buttons["dialogAccept"]
        XCTAssertFalse(accept.isEnabled)
        let empty = field.value as? String
        capture("registration")
        field.tap()
        field.typeText("abc")
        XCTAssertFalse(accept.isEnabled)
        field.typeText("123")
        XCTAssertTrue(accept.isEnabled)
        app.buttons["Назад"].tap()
        XCTAssertEqual(field.value as? String, empty)
        XCTAssertFalse(accept.isEnabled)
    }

    func testLongInventoryKeepsActionsVisibleAndUsesServerRow() throws {
        let rows = (0..<40).map { "Item\($0)\t1\tОписание" }
        let body = (["Вещь\tКол-во\tОписание"] + rows).joined(separator: "\n")
        let encoded = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,"sequence":5,
         "virtualWorld":0,"interior":0,"messages":[],"nearby":[],
         "dialog":{"id":17,"revision":7,"style":5,"title":"Сумка",
         "body":\#(encoded),"first":"Выбрать","second":"Закрыть"}}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let enter = app.buttons["enterOnline"]
        XCTAssertTrue(enter.waitForExistence(timeout: 8))
        enter.tap()
        let search = app.textFields["dialogSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        let accept = app.buttons["dialogAccept"]
        XCTAssertTrue(accept.isHittable)
        XCTAssertTrue(app.buttons["Закрыть"].isHittable)
        XCTAssertEqual(app.staticTexts["dialogResultCount"].label, "40 из 40")
        search.tap()
        search.typeText("Item39")
        let last = app.buttons["inventoryRow_39"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(last.isSelected)
        XCTAssertTrue(accept.isEnabled && accept.isHittable)
        XCTAssertEqual(app.staticTexts["dialogResultCount"].label, "1 из 40")
        capture("inventory-filter")
        search.typeText("x")
        XCTAssertTrue(app.staticTexts["dialogNoResults"].waitForExistence(timeout: 5))
        XCTAssertFalse(accept.isEnabled)
        XCTAssertTrue(app.buttons["Закрыть"].isHittable)
        app.buttons["dialogClearSearch"].tap()
        XCTAssertTrue(accept.isEnabled)
        XCTAssertEqual(app.staticTexts["dialogResultCount"].label, "40 из 40")
        XCTAssertTrue(app.buttons["inventoryRow_0"].isSelected)
    }

    func testQuestSkipAndQuitCanBothBeCancelled() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,"sequence":5,
         "virtualWorld":0,"interior":0,"messages":[],"nearby":[],
         "dialog":{"id":13,"revision":5,"style":2,"title":"Первые шаги",
         "body":"Пропустить это задание (без награды)\nОтказаться от всех заданий","first":"Выбрать","second":"Назад"}}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let enter = app.buttons["enterOnline"]
        XCTAssertTrue(enter.waitForExistence(timeout: 8))
        enter.tap()
        let accept = app.buttons["dialogAccept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 8))
        for (index, prompt) in ["Пропустить задание без награды?", "Отказаться от всей цепочки заданий?"].enumerated() {
            let option = app.buttons["dialogRow_\(index)"]
            option.tap()
            accept.tap()
            let alert = app.alerts["Подтверди выбор"]
            XCTAssertTrue(alert.waitForExistence(timeout: 4))
            XCTAssertTrue(alert.staticTexts[prompt].exists)
            capture("quest-confirm-\(index)")
            alert.buttons["Отмена"].tap()
            XCTAssertTrue(option.isSelected)
            XCTAssertTrue(accept.isHittable)
        }
    }

    func testServerPasswordRemainsNativeAndCanBeCancelled() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":0,"y":0,"z":0,"spawned":false,"sequence":5,"messages":[],"nearby":[],
         "dialog":{"id":7,"revision":3,"style":3,"title":"Вход","body":"Введи пароль","first":"Войти","second":"Назад"}}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        app.buttons["enterOnline"].tap()
        let password = app.secureTextFields["dialogPassword"]
        XCTAssertTrue(password.waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let emptyValue = password.value as? String
        password.tap()
        password.typeText("sample")
        XCTAssertNotEqual(password.value as? String, emptyValue)
        XCTAssertTrue(app.buttons["dialogAccept"].isEnabled)
        app.buttons["Назад"].tap()
        // The simulator fixture has no session token and keeps the same dialog.
        XCTAssertEqual(password.value as? String, emptyValue)
    }

    func testPhoneKeyboardDefaultAllowsTemporaryBastionAndRestoresDraft() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"canMove":true,"messages":[],"nearby":[]}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        app.buttons["openSettings"].tap()
        let phone = app.buttons["Клавиатура в чате, Телефона"]
        guard phone.waitForExistence(timeout: 8) else { return XCTFail("Нет выбора клавиатуры") }
        for _ in 0..<3 where !phone.isHittable { app.swipeUp() }
        phone.tap()
        XCTAssertTrue(phone.isSelected)
        app.buttons["closeSettings"].tap()
        let online = app.buttons["enterOnline"]
        guard online.waitForExistence(timeout: 8) else { return XCTFail("Нет входа") }
        online.tap()
        let chat = app.buttons["onlineChat"]
        guard chat.waitForExistence(timeout: 10) else { return XCTFail("Нет чата") }
        chat.tap()
        let input = app.textFields["chatInput"]
        let toggle = app.buttons["switchChatKeyboard"]
        let key = app.buttons["chatKey_й"]
        guard app.keyboards.firstMatch.waitForExistence(timeout: 10), toggle.isHittable else {
            return XCTFail("Нет клавиатуры телефона или переключателя")
        }
        XCTAssertFalse(key.exists)
        input.typeText("ab")
        toggle.tap()
        guard key.waitForExistence(timeout: 6) else { return XCTFail("Не открылась клавиатура Bastion") }
        app.buttons["chatKey_←"].tap()
        key.tap()
        XCTAssertEqual(input.value as? String, "aйb")
        capture("chat-phone-to-bastion")
        toggle.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        input.typeText("c")
        XCTAssertEqual(input.value as? String, "aйcb")
        toggle.tap()
        XCTAssertTrue(key.waitForExistence(timeout: 6))
        app.buttons["resumeOnline"].tap()
        guard chat.waitForExistence(timeout: 8) else { return XCTFail("Нет возврата в игру") }
        chat.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(key.exists)
        XCTAssertEqual(input.value as? String, "aйcb")
        capture("chat-phone-restored")
    }

    func testChatCanScrollBackAndReturnToNewestLine() throws {
        let lines = (1...23).map { index in
            "Строка \(index) " + String(repeating: "Сообщение игрока ", count: 6)
        } + ["Последняя строка"]
        let data = try JSONSerialization.data(withJSONObject: lines)
        let snapshot = """
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"canMove":true,
         "messages":\(String(decoding: data, as: UTF8.self)),"nearby":[]}
        """
        let app = openLauncherWithNickname(world: snapshot, recall: true)
        let online = app.buttons["enterOnline"]
        if !online.isHittable { app.swipeUp() }
        online.tap()
        let chat = app.buttons["onlineChat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 10))
        chat.tap()
        let history = app.scrollViews["chatTranscript"]
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        let newest = history.staticTexts["Последняя строка"]
        XCTAssertTrue(newest.isHittable)
        history.swipeDown()
        let jump = app.buttons["chatJumpToLatest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 4))
        XCTAssertEqual(jump.label, "Вниз")
        XCTAssertTrue(jump.isHittable)
        // The scroll view extends underneath the navigation bar. Check
        // the first message itself after scrolling the ten rows to the top.
        let first = history.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Строка 15 ")).firstMatch
        guard first.waitForExistence(timeout: 5) else { return XCTFail("Не видна первая строка истории") }
        if !first.isHittable { history.swipeDown() }
        XCTAssertTrue(first.isHittable)
        let resume = app.buttons["resumeOnline"].frame
        XCTAssertTrue((resume.minY...resume.maxY).contains(jump.frame.midY))
        XCTAssertLessThanOrEqual(jump.frame.maxY, first.frame.minY)
        XCTAssertFalse(jump.frame.intersects(resume))
        XCTAssertFalse(jump.frame.intersects(app.buttons["chatOlder"].frame))
        capture("chat-history")
        jump.tap()
        XCTAssertTrue(newest.isHittable)
        XCTAssertFalse(jump.exists)
        let input = app.textFields["chatInput"]
        app.buttons["chatKey_я"].tap()
        let older = app.buttons["chatOlder"]
        let newer = app.buttons["chatNewer"]
        XCTAssertFalse(newer.isEnabled)
        older.tap()
        XCTAssertEqual(input.value as? String, "/gps")
        older.tap()
        XCTAssertEqual(input.value as? String, "На вокзале")
        XCTAssertFalse(older.isEnabled)
        newer.tap()
        app.buttons["switchChatKeyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        newer.tap()
        XCTAssertEqual(input.value as? String, "я")
        XCTAssertFalse(newer.isEnabled)
    }

    // One accessibility snapshot per sample. Reading eight separate XCUIElement
    // frames during rotation can mix different layouts and take over 7 s.
    // Keep two independent, complete, equal samples and all live hit tests.
    private func settledFrames(_ app: XCUIApplication, _ controls: [String],
                               _ orientation: UIDeviceOrientation) -> [CGRect]? {
        let wanted = Set(controls)
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var last: [CGRect] = []
        repeat {
            if let root = try? app.snapshot() {
                let screen = root.frame
                var boxes: [String: CGRect] = [:]
                func collect(_ item: any XCUIElementSnapshot) {
                    if wanted.contains(item.identifier) {
                        boxes[item.identifier] = item.frame
                    } else if item.elementType == .button, wanted.contains(item.label) {
                        boxes[item.label] = item.frame
                    }
                    for child in item.children { collect(child) }
                }
                collect(root)
                let sample = [screen] + controls.map { boxes[$0] ?? .null }
                if (orientation == .portrait ? screen.height > screen.width : screen.width > screen.height),
                   sample == last, sample.allSatisfy({ !$0.isEmpty && !$0.isInfinite && !$0.isNull }) {
                    return sample
                }
                last = sample
            } else {
                last = []
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while ProcessInfo.processInfo.systemUptime < deadline
        capture("rotation-timeout")
        XCTFail("Не завершён поворот \(orientation.rawValue), размеры \(last)")
        return nil
    }

    func testLargeTextLandscapeKeepsServerAndInstallReachable() {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchEnvironment["BASTION_UI_CATALOG"] = "bundled"
        app.launchEnvironment["BASTION_UI_RUN"] = UUID().uuidString
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        let page = app.scrollViews["launcher.largeText"]
        guard page.waitForExistence(timeout: 12) else { return XCTFail("Не включён крупный шрифт") }
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "server.")).firstMatch
        guard card.waitForExistence(timeout: 8) else { return XCTFail("Нет карточки сервера") }
        // After a rotation the accessibility hit-point query can return (-1,-1)
        // for every element. Exercise real taps and assert their effects.
        func tapVisible(_ element: XCUIElement) {
            let frame = element.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            XCTAssertTrue(app.frame.contains(center))
            XCTAssertTrue(element.isEnabled)
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(page.frame.contains(CGPoint(x: card.frame.midX, y: card.frame.midY)))
        tapVisible(card)
        XCTAssertTrue(card.isSelected)
        capture("large-server")
        let download = app.buttons["launcher.downloadGameCache"]
        // XCUITest cannot calculate a hit point for fully clipped elements.
        // Scroll in small increments before asking for a tappable coordinate.
        func reveal(_ element: XCUIElement) -> Bool {
            for _ in 0..<7 {
                let box = element.frame
                let visible = page.frame.intersection(app.frame).insetBy(dx: 0, dy: 8)
                if !box.isEmpty && visible.contains(CGPoint(x: box.midX, y: box.midY)) { return true }
                let up = box.isEmpty || box.midY > visible.midY
                let from = page.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.78 : 0.22))
                let to = page.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: up ? 0.22 : 0.78))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
            }
            capture("large-scroll-failure")
            return false
        }
        guard reveal(download) else { return XCTFail("Не видна кнопка установки") }
        XCTAssertGreaterThanOrEqual(download.frame.height, 68)
        capture("large-install")
        tapVisible(download)
        let cancel = app.alerts.firstMatch.buttons["Отменить"]
        guard cancel.waitForExistence(timeout: 6) else { return XCTFail("Нет подтверждения установки") }
        cancel.tap()
        tapVisible(app.buttons["openSettings"])
        let quality = app.buttons["Качество графики, Среднее"]
        guard quality.waitForExistence(timeout: 6) else { return XCTFail("Нет настроек качества") }
        guard reveal(quality) else { return XCTFail("Не видны настройки графики") }
        let low = app.buttons["Качество графики, Низкое"]
        tapVisible(low)
        XCTAssertTrue(low.isSelected)
        tapVisible(quality)
        XCTAssertTrue(quality.isSelected)
        capture("large-settings")
        tapVisible(app.buttons["closeSettings"])
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        XCTAssertTrue(page.frame.contains(CGPoint(x: card.frame.midX, y: card.frame.midY)))
        tapVisible(card)
        XCTAssertTrue(card.isSelected)
    }

    func testEntryWithEmptyNicknameFocusesFieldAndWaitsForConfirmation() {
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchEnvironment["BASTION_UI_CATALOG"] = "bundled"
        app.launchEnvironment["BASTION_UI_RUN"] = UUID().uuidString
        app.launch()
        let manual = app.buttons["enterOnline"]
        guard manual.waitForExistence(timeout: 12) else { return XCTFail("Нет ручного входа") }
        manual.tap()
        let hint = app.staticTexts["nickname.hint"]
        guard app.keyboards.firstMatch.waitForExistence(timeout: 10),
              hint.waitForExistence(timeout: 5) else { return XCTFail("Нет клавиатуры или примера ника") }
        XCTAssertTrue(hint.label.contains("Ivan_Petrov"))
        capture("nickname-required")
        let nick = app.textFields["nickname"]
        nick.typeText("ivan petrov")
        acceptNickname(app, landscape: true, typed: "ivan petrov", expected: "Ivan_Petrov")
        XCTAssertTrue(manual.waitForExistence(timeout: 6))
        XCTAssertEqual(nick.value as? String, "Ivan_Petrov")
        XCTAssertFalse(hint.exists)
        XCTAssertTrue(app.buttons["openSettings"].isHittable)
        app.terminate()
        app.launch()
        XCTAssertTrue(nick.waitForExistence(timeout: 12))
        XCTAssertEqual(nick.value as? String, "Ivan_Petrov")
    }

    func testNicknameCorrectionSurvivesRotationAndAnotherEdit() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname()
        let field = app.textFields["nickname"]
        field.tap()
        guard app.keyboards.firstMatch.waitForExistence(timeout: 10) else {
            return XCTFail("После исправления клавиатура не открылась повторно")
        }
        // Append at the end even if the tap placed the caret inside the name.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        field.typeText("A")
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Ivan_PetrovA"), object: field)
        guard XCTWaiter.wait(for: [changed], timeout: 8) == .completed else {
            return XCTFail("После исправления поле не принимает ввод")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        acceptNickname(app, landscape: true, typed: "Ivan_PetrovA", expected: "Ivan_Petrova")
        capture("nickname-confirmed")
        app.terminate()
        app.launch()
        XCTAssertTrue(settled(field, in: app, landscape: true, timeout: 35))
        XCTAssertEqual(field.value as? String, "Ivan_Petrova")
        XCTAssertFalse(app.buttons["nickname.correct"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["onlineWorld3D"].exists)
    }

    func testMovedPeaceRemainsSelectedAfterRelaunch() {
        let app = openLauncherWithNickname()
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "server.", "Peace")).firstMatch
        guard selected.waitForExistence(timeout: 8) else { return XCTFail("Не выбран Peace") }
        XCTAssertTrue(selected.isSelected)
        let previousID = selected.identifier
        XCTAssertTrue(app.buttons["launcher.downloadGameCache"].waitForExistence(timeout: 8))
        app.terminate()
        let run = app.launchEnvironment["BASTION_UI_RUN"]
        app.launchEnvironment["BASTION_UI_MOVED"] = run
        app.launch()
        let peace = app.buttons["server.192.0.2.27:25015"]
        let war = app.buttons[previousID]
        guard peace.waitForExistence(timeout: 12) else { return XCTFail("Не обновился каталог") }
        XCTAssertTrue(peace.isSelected)
        XCTAssertTrue(war.exists)
        XCTAssertTrue(war.label.uppercased().contains("WAR"))
        XCTAssertFalse(war.isSelected)
        XCTAssertEqual(app.textFields["nickname"].value as? String, "Ivan_Petrov")
        XCTAssertTrue(app.buttons["launcher.downloadGameCache"].waitForExistence(timeout: 6))
        capture("moved-peace")
        war.tap()
        XCTAssertTrue(war.isSelected)
        XCTAssertFalse(app.buttons["launcher.downloadGameCache"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(war.waitForExistence(timeout: 12))
        XCTAssertTrue(war.isSelected)
        XCTAssertFalse(peace.isSelected)
    }

    func testDiagnosticPreviewOmitsPlayerAndServerDetails() {
        let app = openLauncherWithNickname()
        app.buttons["openSettings"].tap()
        let diagnostics = app.buttons["openDiagnostics"]
        guard diagnostics.waitForExistence(timeout: 8) else { return XCTFail("Нет диагностики") }
        for _ in 0..<3 where !diagnostics.isHittable { app.swipeUp() }
        diagnostics.tap()
        let prepare = app.buttons["diagnostics.prepare"]
        guard prepare.waitForExistence(timeout: 8) else { return XCTFail("Нет кнопки отчёта") }
        XCTAssertFalse(app.buttons["diagnostics.copy"].exists)
        prepare.tap()
        let preview = app.staticTexts["diagnostics.preview"]
        guard preview.waitForExistence(timeout: 8) else { return XCTFail("Нет текста отчёта") }
        for item in ["Bastion iOS", "Сборка —", "Лимит FPS", "ОЗУ устройства", "Кэш —"] {
            XCTAssertTrue(preview.label.contains(item), item)
        }
        for item in ["Ivan_Petrov", "https://", "Bastion Peace", "/var/"] {
            XCTAssertFalse(preview.label.contains(item), item)
        }
        XCTAssertTrue(app.buttons["diagnostics.share"].exists)
        let copy = app.buttons["diagnostics.copy"]
        copy.tap()
        XCTAssertEqual(copy.label, "Скопировано")
        capture("diagnostics-report")
        prepare.tap()
        XCTAssertEqual(copy.label, "Копировать")
        app.buttons["closeDiagnostics"].tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 8))
    }

    func testGraphicsChoicesFitAfterRotation() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname()
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.buttons["closeSettings"].waitForExistence(timeout: 8))
        let labels = ["Низкое", "Среднее", "Высокое"].map { "Качество графики, " + $0 }
        let choices = labels.map { app.buttons[$0] }
        XCTAssertTrue(choices[0].waitForExistence(timeout: 5))
        let original = choices.first { $0.isSelected }
        XCTAssertNotNil(original)
        let target = choices[0].isSelected ? choices[1] : choices[0]
        XCTAssertTrue(target.isHittable)
        target.tap()
        XCTAssertTrue(target.isSelected)
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            guard let frames = settledFrames(app, labels, orientation),
                  let screen = frames.first else { return }
            var previous = screen.minX
            for (choice, frame) in zip(choices, frames.dropFirst()) {
                XCTAssertTrue(choice.isHittable)
                XCTAssertGreaterThanOrEqual(frame.minX, previous - 1)
                XCTAssertLessThanOrEqual(frame.maxX, screen.maxX + 1)
                XCTAssertGreaterThanOrEqual(frame.width, 43)
                XCTAssertGreaterThanOrEqual(frame.height, 43)
                previous = frame.maxX
            }
            XCTAssertTrue(target.isSelected)
            if orientation == .landscapeLeft && screen.width >= 850 {
                let title = app.staticTexts["Качество графики"]
                let hint = app.staticTexts["graphicsHint"]
                XCTAssertTrue(title.exists)
                XCTAssertLessThanOrEqual(title.frame.maxX, choices[0].frame.minX + 1)
                XCTAssertTrue(choices[0].frame.contains(CGPoint(x: choices[0].frame.midX, y: title.frame.midY)))
                XCTAssertTrue(hint.isHittable)
                XCTAssertLessThanOrEqual(hint.frame.maxY, app.textFields["nickname"].frame.minY)
            }
            capture(orientation == .portrait ? "graphics-portrait" : "graphics-landscape")
        }
        XCUIDevice.shared.orientation = .portrait
        guard settledFrames(app, labels, .portrait) != nil else { return }
        original?.tap()
        XCTAssertTrue(original?.isSelected == true)
    }

    private let busWorld = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"canMove":true,
         "drive":{"canEnter":false,"canEnterPassenger":true,"passengerTarget":46,"canControl":false},
         "vehicles":[{"id":46,"model":431,"x":1744.5,"y":-1862,"z":13.58,"angle":0,"occupied":true},
                     {"id":47,"model":431,"x":1740.2,"y":-1862,"z":13.58,"angle":0,"occupied":true}],
         "messages":[],"nearby":[]}
        """#

    func testPassengerButtonChangesWhileHeld() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname(world: busWorld, landscape: true, buses: true, holdBus: true)
        let enter = app.buttons["enterOnline"]
        guard enter.waitForExistence(timeout: 8) else { return XCTFail("Нет входа") }
        enter.tap()
        let oldBus = app.buttons["Пассажиром · G · №46"]
        let newBus = app.buttons["Пассажиром · G · №47"]
        let exit = app.buttons["Выйти из машины"]
        guard settled(oldBus, in: app, landscape: true, timeout: 60) else { return XCTFail("Нет первого автобуса") }
        XCTAssertEqual(oldBus.frame.height, 48, accuracy: 1)
        oldBus.press(forDuration: 1.2)
        XCTAssertFalse(exit.waitForExistence(timeout: 2), "Нажатие перешло на другой автобус")
        XCTAssertFalse(oldBus.exists)
        guard settled(newBus, in: app, landscape: true, timeout: 45) else { return XCTFail("Нет второго автобуса") }
        capture("bus-after-hold")
        newBus.tap()
        guard exit.waitForExistence(timeout: 6) else { return XCTFail("Новый выбор не принят") }
        XCTAssertEqual(exit.frame.height, 48, accuracy: 1)
    }

    func testChangedBusNeedsNewTapAndExitRestoresWalking() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = openLauncherWithNickname(world: busWorld, landscape: true, buses: true)
        let enter = app.buttons["enterOnline"]
        guard enter.waitForExistence(timeout: 8) else { return XCTFail("Нет входа") }
        enter.tap()
        let first = app.buttons["Пассажиром · G · №46"]
        let second = app.buttons["Пассажиром · G · №47"]
        let leave = app.buttons["Выйти из машины"]
        let stick = app.descendants(matching: .any)["onlineStick"]
        guard settled(stick, in: app, landscape: true, timeout: 60) else {
            capture("bus-stick-unavailable")
            return XCTFail("Нет джойстика у первого автобуса")
        }
        guard settled(first, in: app, landscape: true, timeout: 60) else {
            capture("bus-controls-unavailable")
            return XCTFail("Нет управления у первого автобуса")
        }
        first.tap()
        guard settled(second, in: app, landscape: true, timeout: 45) else {
            capture("bus-reselect-failure")
            return XCTFail("Нет нового выбора после отказа")
        }
        XCTAssertFalse(first.exists)
        XCTAssertFalse(leave.exists)
        XCTAssertTrue(stick.isHittable)
        capture("bus-reselect")
        XCTAssertTrue(second.isEnabled)
        second.tap()
        guard settled(leave, in: app, landscape: true, timeout: 45) else { return XCTFail("Посадка не подтверждена") }
        XCTAssertTrue(app.staticTexts["Место 1"].exists)
        XCTAssertFalse(stick.exists)
        XCTAssertFalse(app.descendants(matching: .any)["drive.gas"].exists)
        capture("bus-passenger")
        leave.tap()
        XCTAssertTrue(settled(stick, in: app, landscape: true, timeout: 45))
        XCTAssertFalse(leave.exists)
        XCTAssertTrue(second.isEnabled)
        capture("bus-exit")
    }

    private var crossingWorld: String {
        #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"canKey":true,
         "drive":{"canEnter":false,"canControl":true,"vehicleID":12,"seat":0},
         "vehicles":[{"id":12,"model":420,"x":1743,"y":-1862,"z":13.58,"angle":0,"occupied":true},
                     {"id":25,"model":420,"x":1755.4,"y":-1852.9,"z":13.58,"angle":90,"occupied":true}],
         "messages":[],"nearby":[]}
        """#
    }

    func testDriverFollowsReverseTurnThroughNorthAndResetsAfterSwipe() {
        let world = crossingWorld.replacingOccurrences(of: #""angle":0"#, with: #""angle":348"#)
        let app = openLauncherWithNickname(world: world, turn: true)
        let enter = app.buttons["enterOnline"]
        guard waitForTap(enter) else { return XCTFail("Не открыт лаунчер") }
        enter.tap()
        let brake = app.descendants(matching: .any)["drive.brake"]
        let scene = app.descendants(matching: .any)["onlineWorld3D"]
        guard waitForTap(brake), scene.waitForExistence(timeout: 10) else { return XCTFail("Нет тормоза или сцены") }
        brake.press(forDuration: 5)
        let stopped = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "Поворот завершён"),
            object: app.staticTexts["lastMessage"])
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 12), .completed)
        func check(_ prefix: String) -> Bool {
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value BEGINSWITH %@", prefix), object: scene)
            let result = XCTWaiter.wait(for: [expectation], timeout: 10)
            print("Bastion turn \(scene.value as? String ?? "нет измерений")")
            return result == .completed
        }
        guard check("turn aligned") else {
            capture("driver-turn-failure")
            return XCTFail("Камера не совпала с машиной во время поворота через север")
        }
        capture("driver-turn")
        let start = scene.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: scene.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        let reset = app.buttons["resetFollowCamera"]
        guard waitForTap(reset), check("turn-manual") else { return XCTFail("Не включился ручной обзор") }
        reset.tap()
        XCTAssertTrue(check("turn aligned"))
    }

    func testDriverReleasesThrottleWhenVehicleLeavesStream() {
        let app = openLauncherWithNickname(world: crossingWorld, lostCar: true)
        let enter = app.buttons["enterOnline"]
        guard waitForTap(enter) else { return XCTFail("Не открыт лаунчер") }
        enter.tap()
        let gas = app.descendants(matching: .any)["drive.gas"]
        guard waitForTap(gas) else { return XCTFail("Нет педали газа") }
        gas.press(forDuration: 2.5)
        let line = app.staticTexts["lastMessage"]
        func received(_ message: String) -> Bool {
            let expected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND label == %@", message), object: line)
            return XCTWaiter.wait(for: [expected], timeout: 10) == .completed
        }
        guard received("Управление восстановлено") else {
            capture("driver-recovery-failure")
            return XCTFail("Ожидалась одна нейтральная команда без повтора газа")
        }
        XCTAssertTrue(waitForTap(app.buttons["Выйти из машины"]))
        guard waitForTap(gas) else { return XCTFail("Газ не вернулся") }
        capture("driver-recovered")
        gas.press(forDuration: 0.8)
        XCTAssertTrue(received("Повторное нажатие"))
    }

    func testDriverYieldsToCrossingVehicleAndMeasuresMotion() {
        let app = openLauncherWithNickname(world: crossingWorld, crossing: true)
        let enter = app.buttons["enterOnline"]
        guard waitForTap(enter) else { return XCTFail("Не открыт лаунчер") }
        enter.tap()
        let gas = app.descendants(matching: .any)["drive.gas"]
        guard waitForTap(gas) else { return XCTFail("Нет педали газа") }
        gas.press(forDuration: 4.5)
        let line = app.staticTexts["lastMessage"]
        let released = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "Газ отпущен"), object: line)
        guard XCTWaiter.wait(for: [released], timeout: 12) == .completed else {
            capture("driver-crossing-failure")
            return XCTFail("Не подтверждена последовательность снижения, возврата тяги и отпускания газа")
        }
        capture("driver-crossing")
        checkDriveReport(app, captureName: "driver-motion-report")
    }

    private func checkDriveReport(_ app: XCUIApplication, captureName: String) {
        // The first accessibility query after a drive can take several
        // seconds per property. Wait for the alert and dismissal as separate
        // transitions. Never tap by coordinates or skip the confirmation.
        func tapAfterTransition(_ button: XCUIElement, _ step: String) -> Bool {
            guard settled(button, in: app, landscape: false, timeout: 45) else {
                capture(captureName + "-" + step + "-failure")
                return false
            }
            button.tap()
            return true
        }
        guard tapAfterTransition(app.buttons["onlineMenu"], "menu") else {
            return XCTFail("Не открывается меню после поездки")
        }
        let leave = app.buttons["disconnectOnline"]
        guard tapAfterTransition(leave, "leave") else { return XCTFail("Нет выхода в лаунчер") }
        let confirm = app.alerts["Выйти в лаунчер?"].buttons["Отключиться"]
        guard tapAfterTransition(confirm, "confirm") else { return XCTFail("Нет подтверждения выхода") }
        let settings = app.buttons["openSettings"]
        guard tapAfterTransition(settings, "launcher") else { return XCTFail("Не вернулись в лаунчер") }
        let diagnostics = app.buttons["openDiagnostics"]
        guard diagnostics.waitForExistence(timeout: 10) else { return XCTFail("Нет диагностики") }
        for _ in 0..<4 where !diagnostics.isHittable { app.swipeUp() }
        diagnostics.tap()
        let prepare = app.buttons["diagnostics.prepare"]
        guard waitForTap(prepare) else { return XCTFail("Нет кнопки отчёта") }
        prepare.tap()
        let report = app.staticTexts["diagnostics.preview"]
        guard report.waitForExistence(timeout: 10) else { return XCTFail("Нет отчёта") }
        capture(captureName)
        let row = report.label.components(separatedBy: "\n").first { $0.hasPrefix("Транспорт — ") && $0.contains(" FPS") }
        XCTAssertNotNil(row, report.label)
        XCTAssertTrue(row?.contains("макс. интервал") == true, report.label)
        XCTAssertTrue(row?.contains("до отрисовки") == true && row?.contains("отрисовка") == true, report.label)
        XCTAssertFalse(report.label.contains("Ivan_Petrov"))
        XCTAssertTrue(row?.contains("До начала кадра") == true && row?.contains("обновление сцены") == true, report.label)
        XCTAssertTrue(row?.contains("на интерполяции") == true && row?.contains("Средний интервал позиций") == true, report.label)
        XCTAssertTrue(row?.contains("применение изменений сцены") == true, report.label)
        XCTAssertTrue(row?.contains("Интервалы кадров свыше 100 мс") == true, report.label)
        print("Bastion simulator render sample", captureName, row ?? "missing")
    }

    func testDriverControlsResizeWithoutLeavingVehicle() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"canKey":true,
         "drive":{"canEnter":false,"canControl":true,"vehicleID":12,"seat":0},
         "vehicles":[{"id":12,"model":420,"x":1743,"y":-1862,"z":13.58,"angle":0,"occupied":true}],
         "messages":[],"nearby":[
           {"id":1,"name":"Rider","x":1743,"y":-1862,"z":13.58,"vehicleID":12,"seat":1},
           {"id":2,"name":"Other","x":1743,"y":-1862,"z":13.58,"vehicleID":12,"seat":2}]}
        """#
        let app = openLauncherWithNickname(world: snapshot)
        let online = app.buttons["enterOnline"]
        if !online.isHittable { app.swipeUp() }
        online.tap()
        let menu = app.buttons["onlineMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        for (size, side) in [("S", 44), ("L", 56), ("M", 48)] {
            menu.tap()
            let settings = app.buttons["onlineSettings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            settings.tap()
            let choice = app.buttons["Размер кнопок, \(size)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            if !choice.isHittable { app.swipeUp() }
            choice.tap()
            XCTAssertTrue(choice.isSelected)
            app.buttons["resumeOnline"].tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 6))
            XCTAssertEqual(app.buttons["Выйти из машины"].frame.height, CGFloat(side), accuracy: 1)
            for name in ["left", "right", "brake", "gas"] {
                let key = app.descendants(matching: .any)["drive." + name]
                XCTAssertTrue(key.waitForExistence(timeout: 3))
                XCTAssertTrue(key.isHittable)
                XCTAssertEqual(key.frame.height, CGFloat(side), accuracy: 1)
            }
            let names = app.staticTexts["ride.companions"]
            XCTAssertTrue(names.waitForExistence(timeout: 5))
            XCTAssertEqual(names.label, "С вами · Rider [1]  +1")
            XCTAssertLessThan(names.frame.maxY, app.buttons["Выйти из машины"].frame.minY)
            if size == "L" {
                XCUIDevice.shared.orientation = .landscapeLeft
                let keys = app.descendants(matching: .any)
                let controls = ["onlineMenu", "drive.left", "drive.right", "drive.brake", "drive.gas",
                                "ride.companions", "Выйти из машины", "drive.speed"]
                func checkRows(_ frames: [CGRect]) {
                    let names = frames[6], exit = frames[7], speed = frames[8]
                    XCTAssertTrue(frames[0].contains(names))
                    XCTAssertGreaterThan(names.minY, frames[1].maxY)
                    XCTAssertLessThan(names.maxY, min(exit.minY, speed.minY))
                    XCTAssertTrue(app.buttons["Выйти из машины"].isHittable)
                }
                guard let wide = settledFrames(app, controls, .landscapeLeft) else { return }
                checkRows(wide)
                XCTAssertTrue(keys["drive.left"].isHittable)
                XCTAssertTrue(keys["drive.gas"].isHittable)
                XCTAssertFalse(keys["drive.right"].frame.intersects(keys["drive.brake"].frame))
                capture("driver-large")
                XCUIDevice.shared.orientation = .portrait
                guard let frames = settledFrames(app, controls + ["quickKey.N"], .portrait) else { return }
                checkRows(frames)
                let screen = frames[0].insetBy(dx: -1, dy: -1)
                for frame in frames.dropFirst() {
                    XCTAssertTrue(screen.contains(frame), "Кнопка выходит за границы экрана")
                }
                XCTAssertFalse(keys["drive.right"].frame.intersects(keys["drive.brake"].frame))
                XCTAssertTrue(menu.isHittable)
                XCTAssertTrue(keys["drive.gas"].isHittable)
                capture("driver-portrait-return")
            }
        }
    }

    func testSpawnedWorldKeepsControlsAfterOpeningMenu() {
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":0,"sequence":5,"health":92,"armour":50,"money":150,
         "gps":{"x":2000,"y":-1680,"z":15},
         "checkpoint":{"x":743,"y":-1862,"z":13.58,"radius":4,"inside":false},
         "raceCheckpoint":{"x":1743,"y":-1862,"z":13.58,"radius":6,"inside":true},
         "drive":{"canEnter":true,"canControl":false,"canEnterPassenger":true,"driverTarget":12,"passengerTarget":14},
         "vehicles":[{"id":12,"model":420,"x":1741,"y":-1860,"z":13.58,"angle":0,"occupied":false},
                     {"id":14,"model":411,"x":1745,"y":-1860,"z":13.58,"angle":0,"occupied":true}],
         "messages":["{ff8000}При{FFFFFF}вет","{00FF00}"],"canMove":true,"canKey":true,"nearby":[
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
        XCTAssertTrue(app.buttons["За руль · №12"].exists)
        XCTAssertTrue(app.buttons["Пассажиром · G · №14"].exists)
        let interaction = app.buttons["quickKey.Alt"]
        XCTAssertTrue(interaction.isHittable)
        XCTAssertFalse(app.buttons["quickKey.H"].exists)
        XCTAssertFalse(app.buttons["worldActions"].exists)
        for key in ["F", "Y", "N"] {
            XCTAssertTrue(app.buttons["quickKey." + key].isHittable)
        }
        let line = app.staticTexts["lastMessage"]
        guard line.waitForExistence(timeout: 10) else {
            return XCTFail("Сообщение из тестового мира не появилось на экране")
        }
        XCTAssertEqual(line.label, "Привет")
        capture("world-controls")
        let resetCamera = app.buttons["resetFollowCamera"]
        XCTAssertFalse(resetCamera.exists)
        app.pinch(withScale: 1.5, velocity: 1)
        XCTAssertTrue(resetCamera.waitForExistence(timeout: 5))
        XCTAssertNotEqual(resetCamera.value as? String, "100%")
        capture("world-zoom")
        resetCamera.tap()
        XCTAssertFalse(resetCamera.exists)
        XCTAssertTrue(stick.isHittable)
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
        XCTAssertFalse(app.buttons["Выйти"].exists)
        XCTAssertFalse(app.buttons["disconnectOnline"].exists)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        app.buttons["onlineChat"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        XCTAssertEqual(input.value as? String, "Ёж")
        capture("chat-russian")
        app.buttons["chatKey_123"].tap()
        for symbol in ["<", "$", "5", ">"] { app.buttons["chatKey_" + symbol].tap() }
        XCTAssertEqual(input.value as? String, "Ёж<$5>")
        capture("chat-symbols")
        app.buttons["chatKey_абв"].tap()
        XCTAssertTrue(app.buttons["chatKey_ё"].exists)
        XCTAssertEqual(input.value as? String, "Ёж<$5>")
        let erase = app.buttons["chatKey_⌫"]
        for _ in 0..<4 { erase.tap() }
        XCTAssertEqual(input.value as? String, "Ёж")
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
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        app.buttons["chatKey_←"].tap()
        erase.tap()
        XCTAssertEqual(input.value as? String, "/gs")
        app.buttons["chatKey_p"].tap()
        XCTAssertEqual(input.value as? String, "/gps")
        app.buttons["chatKey_→"].tap()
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
        let canvas = app.descendants(matching: .any)["mapCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        // The race checkpoint is centred on the player in this snapshot.
        let race = app.buttons["Показать гоночную точку"]
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(race.isSelected)
        XCTAssertEqual(span.label, "80 м")
        capture("map-tapped-marker")
        app.buttons["К персонажу"].tap()
        XCTAssertFalse(race.isSelected)
        let origin = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        XCTAssertFalse(race.isSelected)
        XCTAssertEqual(span.label, "400 м")
        app.buttons["К персонажу"].tap()
        canvas.pinch(withScale: 1.6, velocity: 1)
        XCTAssertFalse(race.isSelected)
        XCTAssertNotEqual(span.label, "400 м")
        let pinchedSpan = span.label
        let middle = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.6)))
        XCTAssertEqual(span.label, pinchedSpan)
        XCTAssertFalse(race.isSelected)
        capture("map-pinch-drag")
        app.buttons["К персонажу"].tap()
        XCTAssertEqual(span.label, "400 м")
        overview.tap()
        XCTAssertEqual(span.label, "6 км")
        app.buttons["Показать цель GPS"].tap()
        XCTAssertNotEqual(span.label, "6 км")
        capture("gps")
        let info = app.descendants(matching: .any)["mapTargetInfo"]
        app.buttons["Показать контрольную точку"].tap()
        XCTAssertTrue(info.waitForExistence(timeout: 6))
        XCTAssertTrue(info.label.contains("1000 м"))
        app.buttons["Показать гоночную точку"].tap()
        XCTAssertTrue(info.label.contains("В зоне"))
        XCTAssertEqual(span.label, "80 м")
        app.buttons["Отдалить"].tap()
        XCTAssertEqual(span.label, "160 м")
        XCTAssertTrue(app.buttons["Показать гоночную точку"].isSelected)
        let closeMap = app.buttons["resumeOnline"]
        XCTAssertGreaterThanOrEqual(closeMap.frame.height, 44)
        closeMap.tap()
        guard menu.waitForExistence(timeout: 6) else {
            capture("map-return-missed")
            return XCTFail("Карта не закрылась с первого нажатия")
        }
        XCTAssertFalse(canvas.exists)
        let destination = app.descendants(matching: .any)["radarDestination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 6))
        XCTAssertEqual(destination.label, "Гоночная точка · В зоне")
        app.buttons["openWorldMap"].tap()
        XCTAssertTrue(info.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Показать гоночную точку"].isSelected)
        app.buttons["К персонажу"].tap()
        XCTAssertEqual(span.label, "400 м")
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(destination.waitForExistence(timeout: 6))
        XCTAssertTrue(destination.label.contains("Цель GPS"))
        let route = app.buttons["radarDestination"]
        XCTAssertTrue(route.isHittable)
        route.tap()
        XCTAssertTrue(info.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Показать цель GPS"].isSelected)
        XCTAssertTrue(info.label.contains("Цель GPS"))
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
        XCTAssertTrue(menu.isHittable)
        menu.tap()
        guard app.buttons["resumeOnline"].waitForExistence(timeout: 10) else {
            capture("menu-missed")
            return XCTFail("Меню после возврата с карты не открылось")
        }
        XCTAssertTrue(app.buttons["rpShortcut_gps"].exists)
        app.buttons["disconnectOnline"].tap()
        let leavePrompt = app.alerts["Выйти в лаунчер?"]
        XCTAssertTrue(leavePrompt.waitForExistence(timeout: 4))
        XCTAssertTrue(leavePrompt.buttons["Отключиться"].exists)
        leavePrompt.buttons["Остаться"].tap()
        XCTAssertTrue(app.buttons["resumeOnline"].waitForExistence(timeout: 5))
        capture("world-menu")
        let settings = app.buttons["onlineSettings"]
        guard settings.waitForExistence(timeout: 5), settings.isHittable else {
            return XCTFail("Настройки недоступны в меню игры")
        }
        settings.tap()
        let small = app.buttons["Размер кнопок, S"]
        guard small.waitForExistence(timeout: 5) else { return XCTFail("Нет выбора размера кнопок") }
        if !small.isHittable { app.swipeUp() }
        small.tap()
        XCTAssertTrue(small.isSelected)
        capture("online-settings")
        app.buttons["settingsToMenu"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(small.waitForExistence(timeout: 5))
        XCTAssertTrue(small.isSelected)
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 6))
        XCTAssertEqual(stick.frame.width, 96, accuracy: 1)
        menu.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let medium = app.buttons["Размер кнопок, M"]
        XCTAssertTrue(medium.waitForExistence(timeout: 5))
        if !medium.isHittable { app.swipeUp() }
        medium.tap()
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(stick.waitForExistence(timeout: 6))
        XCTAssertEqual(stick.frame.width, 112, accuracy: 1)
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(stick.isHittable)
        XCTAssertTrue(interaction.isHittable)
        for (rowID, title) in [("onlineCheckpoint", "Контрольная точка"),
                               ("onlineRaceCheckpoint", "Гоночная точка"),
                               ("onlineGPS", "Цель GPS")] {
            menu.tap()
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            let row = app.buttons[rowID]
            for _ in 0..<4 {
                if row.exists && row.isHittable { break }
                app.swipeUp()
            }
            guard row.isHittable else { return XCTFail("Не удалось выбрать " + title) }
            row.tap()
            XCTAssertTrue(info.waitForExistence(timeout: 6))
            XCTAssertTrue(info.label.contains(title))
            app.buttons["resumeOnline"].tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 6))
            XCTAssertTrue(destination.label.contains(title))
        }
    }

    func testLandscapeLauncherAndInteriorOverview() {
        defer { XCUIDevice.shared.orientation = .portrait }
        let snapshot = #"""
        {"nick":"Ivan_Petrov","x":2549,"y":-1287,"z":1060,"spawned":true,
         "virtualWorld":51,"interior":2,"sequence":5,"messages":[],"nearby":[],
         "gps":{"x":2549,"y":-1284,"z":1060}}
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
        XCTAssertFalse(app.descendants(matching: .any)["radarDestination"].exists)
        capture("interior-no-gps")
        map.tap()
        XCTAssertTrue(app.buttons["Весь мир"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["К персонажу"].exists)
        XCTAssertFalse(app.buttons["Показать цель GPS"].exists)
        XCTAssertFalse(app.buttons["Показать контрольную точку"].exists)
        XCTAssertFalse(app.buttons["Показать гоночную точку"].exists)
        XCTAssertEqual(app.staticTexts["mapSpan"].label, "6 км")
        capture("interior-overview")
        app.buttons["resumeOnline"].tap()
        XCTAssertTrue(map.waitForExistence(timeout: 6))
    }
}
