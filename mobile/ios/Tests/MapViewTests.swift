import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import BastionCore

final class MapViewTests: XCTestCase {
    private let landscape = CGSize(width: 720, height: 300)
    private let portrait = CGSize(width: 300, height: 720)

    private func snapshot(interior: Int = 0, gps: CGPoint? = nil) throws -> WorldSnapshot {
        let target = gps.map { #"{"x":\#($0.x),"y":\#($0.y),"z":0}"# } ?? "null"
        let json = """
        {"nick":"Ivan_Petrov","x":100,"y":200,"z":13.58,"spawned":true,
         "virtualWorld":0,"interior":\(interior),"sequence":5,"messages":[],"nearby":[],"gps":\(target)}
        """
        return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
    }

    func testEnteringAndLeavingInteriorsUsesSeparateInitialViews() throws {
        let outside = MapViewport.initial(for: try snapshot())
        XCTAssertEqual(outside.center, CGPoint(x: 100, y: 200))
        XCTAssertEqual(outside.scaleTitle, "400 м")
        let inside = MapViewport.initial(for: try snapshot(interior: 4))
        XCTAssertEqual(inside, .overview)
        XCTAssertEqual(inside.scaleTitle, "6 км")
        XCTAssertEqual(MapViewport.initial(for: try snapshot()), outside)
    }

    func testMovingPinchKeepsTheWorldPointUnderTheFingers() {
        let map = MapViewport(center: CGPoint(x: 100, y: 200), span: 300)
        // The midpoint starts 90 pt right and 60 pt above centre at 1 m/pt.
        let result = map.moved(in: landscape, from: CGPoint(x: 450, y: 90),
                               to: CGPoint(x: 420, y: 130), zoom: 2)
        XCTAssertEqual(result.span, 150)
        XCTAssertEqual(result.center.x + 60 * 0.5, 190, accuracy: 0.001)
        XCTAssertEqual(result.center.y + 20 * 0.5, 260, accuracy: 0.001)
        let dragged = result.moved(in: landscape, from: .zero, to: CGPoint(x: 80, y: -20))
        XCTAssertEqual(dragged.center, CGPoint(x: 120, y: 240))
    }

    func testMapBoundsAndZoomLimitsRespectTheShorterSide() {
        let corner = MapViewport(center: CGPoint(x: 3000, y: -3000), span: 300)
        XCTAssertEqual(corner.bounded(in: landscape).center, CGPoint(x: 2640, y: -2850))
        XCTAssertEqual(corner.bounded(in: portrait).center, CGPoint(x: 2850, y: -2640))
        let point = CGPoint(x: 240, y: 50)
        let closest = corner.moved(in: landscape, from: point, to: point, zoom: 100)
        XCTAssertEqual(closest.span, 80)
        XCTAssertEqual(closest.moved(in: landscape, from: point, to: point, zoom: 3), closest)
        XCTAssertEqual(closest.moved(in: portrait, from: point, to: point, zoom: 0.001), .overview)
        XCTAssertEqual(corner.moved(in: .zero, from: point, to: .zero), corner)
        XCTAssertEqual(corner.moved(in: portrait, from: point, to: .zero, zoom: .nan), corner)
    }

    func testGPSFitIncludesPlayerAndDistantGoalInEachOrientation() throws {
        let target = CGPoint(x: -2020, y: 1680)
        let world = try snapshot(gps: target)
        for size in [portrait, landscape] {
            let map = try XCTUnwrap(MapViewport.route(for: world, in: size))
            let scale = min(size.width, size.height) / CGFloat(map.span)
            for point in [CGPoint(x: world.x, y: world.y), target] {
                XCTAssertLessThanOrEqual(abs(point.x - map.center.x) * scale, size.width / 2 - 23.99)
                XCTAssertLessThanOrEqual(abs(point.y - map.center.y) * scale, size.height / 2 - 23.99)
            }
        }
        let here = try snapshot(gps: CGPoint(x: 100, y: 200))
        XCTAssertEqual(MapViewport.route(for: here, in: landscape)?.span, 80)
    }

    func testRouteFocusRefitsOnRotationAndReleasesOnManualZoom() throws {
        let world = try snapshot(gps: CGPoint(x: -2020, y: 200))
        let focus = MapFocus.route
        let wide = focus.viewport(for: world, in: landscape)
        let tall = focus.viewport(for: world, in: portrait)
        XCTAssertLessThan(wide.span, tall.span)
        XCTAssertEqual(tall.span, 2120.0 * 300 / 252, accuracy: 0.001)
        XCTAssertEqual(focus.viewport(for: try snapshot(), in: portrait).span, 400)
        let changed = try snapshot(gps: CGPoint(x: 100, y: 200))
        XCTAssertEqual(focus.viewport(for: changed, in: portrait).span, 80)
        let manual = focus.zoomed(from: tall, factor: 2, in: portrait)
        XCTAssertEqual(manual.viewport(for: changed, in: portrait).span, tall.span / 2)
        let player = MapFocus.player()
        XCTAssertEqual(player.zoomed(from: player.viewport(for: world, in: landscape),
                                     factor: 2, in: landscape), .player(span: 200))
    }

    func testMapReservesVisibleSpaceForMarkersAtWorldCorners() {
        for canvas in [portrait, landscape] {
            let drawing = MapViewport.drawingSize(in: canvas)
            XCTAssertEqual(drawing.width, canvas.width - 40)
            XCTAssertEqual(drawing.height, canvas.height - 40)
            for x in [-3000.0, 3000.0] {
                for y in [-3000.0, 3000.0] {
                    let corner = CGPoint(x: x, y: y)
                    for span in [80.0, 400, 6000] {
                        let map = MapViewport(center: corner, span: span).bounded(in: drawing)
                        let scale = min(drawing.width, drawing.height) / CGFloat(map.span)
                        XCTAssertLessThanOrEqual(abs(corner.x - map.center.x) * scale, canvas.width / 2 - 19.99)
                        XCTAssertLessThanOrEqual(abs(corner.y - map.center.y) * scale, canvas.height / 2 - 19.99)
                    }
                }
            }
        }
        XCTAssertEqual(MapViewport.drawingSize(in: .zero), .zero)
    }

    func testNearbyPlayerNamesStayInsideAllFourMapCorners() throws {
        for size in [portrait, landscape] {
            for x in [CGFloat(1), size.width - 1] {
                for y in [CGFloat(1), size.height - 1] {
                    var layout = MapLabelLayout(size: size)
                    let dot = CGPoint(x: x, y: y)
                    layout.reserve(dot, radius: 4)
                    let frame = try XCTUnwrap(layout.place(at: dot, text: CGSize(width: 215, height: 14)))
                    XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8).contains(frame))
                    XCTAssertFalse(frame.contains(dot))
                }
            }
        }
    }

    func testDenseLabelsAvoidPlayerGPSAndEachOther() throws {
        var layout = MapLabelLayout(size: portrait)
        let dot = CGPoint(x: 46, y: 300)
        layout.reserve(dot, radius: 4)
        layout.reserve(CGPoint(x: 42, y: 304), radius: 11)
        layout.reserve(CGPoint(x: 90, y: 278), radius: 6)
        let text = CGSize(width: 106, height: 14)
        let first = try XCTUnwrap(layout.place(at: dot, text: text))
        XCTAssertGreaterThan(first.minY, 315)
        let second = try XCTUnwrap(layout.place(at: CGPoint(x: 60, y: 300), text: text))
        XCTAssertFalse(first.intersects(second))
        XCTAssertNil(layout.place(at: CGPoint(x: -10, y: 200), text: text))
        XCTAssertNil(layout.place(at: dot, text: CGSize(width: 300, height: 14)))
        XCTAssertNil(layout.place(at: dot, text: text))
    }

    func testGPSFitRequiresOutdoorPositionAndValidGoal() throws {
        let inside = try snapshot(interior: 1, gps: .zero)
        let invalid = try snapshot(gps: CGPoint(x: 3001, y: 40))
        XCTAssertNil(MapViewport.route(for: inside, in: landscape))
        XCTAssertNil(MapViewport.route(for: invalid, in: landscape))
        XCTAssertNil(MapViewport.route(for: try snapshot(), in: landscape))
        XCTAssertNil(MapViewport.route(for: try snapshot(gps: .zero), in: .zero))
    }
}
