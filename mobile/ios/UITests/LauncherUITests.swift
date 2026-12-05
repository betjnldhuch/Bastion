import XCTest

final class LauncherUITests: XCTestCase {
    private func savePreview(_ name: String) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-preview-\(name).png")
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: url, options: .atomic)
    }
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

    func testOpensBuiltInPortAndReturnsToLauncher() throws {
        let app = openLauncherWithNickname()
        app.swipeDown()
        try savePreview("launcher")
        let enter = app.buttons["enterPort"]
        if !enter.isHittable { app.swipeUp() }
        XCTAssertTrue(enter.isEnabled)
        enter.tap()
        XCTAssertTrue(app.staticTexts["portTitle"].waitForExistence(timeout: 8))
        let reset = app.buttons["resetPortCamera"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.tap()
        XCTAssertTrue(app.staticTexts["portTitle"].exists)
        try savePreview("port")
        app.buttons["exitPort"].tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 6))
    }

    func testOpensFirstPartyGameConnection() throws {
        let app = openLauncherWithNickname()
        let online = app.buttons["enterOnline"]
        if !online.isHittable { app.swipeUp() }
        online.tap()
        XCTAssertTrue(app.textFields["onlineAddress"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["selectGameMap"].exists)
        try savePreview("connection")
        app.buttons["Выйти"].tap()
        XCTAssertTrue(online.waitForExistence(timeout: 6))
    }

    func testStationFromGameCache() throws {
        let app = XCUIApplication()
        app.launch()
        let station = app.buttons["Осмотреть вокзал в 3D"]
        XCTAssertTrue(station.waitForExistence(timeout: 15))
        if !station.isHittable { app.swipeUp() }
        station.tap()
        // This control appears only once SceneKit has a region with actual map geometry.
        XCTAssertTrue(app.buttons["Осмотреться"].waitForExistence(timeout: 120))
        try savePreview("station")
        app.buttons["Осмотреться"].tap()
        XCTAssertTrue(app.buttons["За персонажем"].waitForExistence(timeout: 10))
        try savePreview("station-overview")
    }
}
