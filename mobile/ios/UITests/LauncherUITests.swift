import XCTest
import UIKit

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

    private func saveStationFrame(_ name: String, app: XCUIApplication) throws {
        let viewport = app.descendants(matching: .any)["onlineWorld3D"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        let ready = NSPredicate { _, _ in
            let frame = XCUIScreen.main.screenshot()
            let bounds = viewport.frame
            guard let image = frame.image.cgImage, !bounds.isEmpty else { return false }
            let scale = frame.image.scale
            let center = bounds.insetBy(dx: bounds.width * 0.2, dy: bounds.height * 0.2)
            guard let crop = image.cropping(to: center.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return false }
            var pixels = [UInt8](repeating: 0, count: 32 * 32)
            let visible = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32,
                    bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                else { return false }
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 32, height: 32))
                return Set(buffer).count >= 12
            }
            guard visible else { return false }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-preview-\(name).png")
            return (try? frame.pngRepresentation.write(to: url, options: .atomic)) != nil
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)],
                                      timeout: 45), .completed, "Не появился кадр с геометрией вокзала")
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
        try saveStationFrame("station", app: app)
        app.buttons["Осмотреться"].tap()
        XCTAssertTrue(app.buttons["За персонажем"].waitForExistence(timeout: 10))
        try saveStationFrame("station-overview", app: app)
    }
}
