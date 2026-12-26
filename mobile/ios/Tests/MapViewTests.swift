import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import BastionCore

final class MapViewTests: XCTestCase {
    func testBoardingBearingUsesNorthUpRadarAxes() throws {
        XCTAssertNil(MapLabelLayout.boardingBearing(east: 0, north: 0))
        XCTAssertNil(MapLabelLayout.boardingBearing(east: .nan, north: 1))
        XCTAssertEqual(try XCTUnwrap(MapLabelLayout.boardingBearing(east: 2, north: 0)), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(MapLabelLayout.boardingBearing(east: 0, north: 2)), -.pi / 2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(MapLabelLayout.boardingBearing(east: -2, north: 2)), -3 * .pi / 4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(MapLabelLayout.boardingBearing(east: 0, north: -1)), .pi / 2, accuracy: 0.001)
    }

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

    func testDragPinchDragWithoutWaitingForViewRefresh() throws {
        var track = MapTouchTrack()
        let start = MapViewport(center: .zero, span: 300)
        func sample(_ xs: [CGFloat]) -> MapViewport? {
            track.update(xs.map { CGPoint(x: $0, y: 150) }, size: landscape, displayed: start)
        }
        XCTAssertNil(sample([200]))
        XCTAssertEqual(try XCTUnwrap(sample([220])).center.x, -20)
        XCTAssertNil(sample([220, 500]))
        let zoom = try XCTUnwrap(sample([640, 80]))
        XCTAssertEqual(zoom.span, 150)
        XCTAssertEqual(zoom.center.x, -20)
        XCTAssertNil(sample([80]))
        let drag = try XCTUnwrap(sample([100]))
        XCTAssertEqual(drag.center.x, -30)
        XCTAssertEqual(drag.span, 150)
        XCTAssertNil(sample([]))
        XCTAssertNil(sample([100]))
        XCTAssertEqual(try XCTUnwrap(sample([110])).center.x, -10)
    }

    func testReversingAtZoomLimitAndRotatingDuringPinch() throws {
        var track = MapTouchTrack()
        let start = MapViewport(center: .zero, span: 100)
        func pinch(_ half: CGFloat, size: CGSize) -> MapViewport? {
            track.update([CGPoint(x: size.width / 2 - half, y: 120),
                          CGPoint(x: size.width / 2 + half, y: 120)], size: size, displayed: start)
        }
        XCTAssertNil(pinch(40, size: landscape))
        XCTAssertEqual(try XCTUnwrap(pinch(100, size: landscape)).span, 80)
        XCTAssertEqual(try XCTUnwrap(pinch(80, size: landscape)).span, 100, accuracy: 0.001)
        XCTAssertNil(pinch(50, size: portrait))
        XCTAssertEqual(try XCTUnwrap(pinch(25, size: portrait)).span, 200, accuracy: 0.001)
        XCTAssertNil(track.update([.zero, .zero, .zero], size: portrait, displayed: start))
        XCTAssertNil(pinch(40, size: portrait))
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
        let focus = MapFocus.route(.gps)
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

    func testOutdoorGPSDoesNotLeakIntoAnInteriorOrOverrideLocalCheckpoints() throws {
        let room = try targets(interior: 2, dimension: 51)
        XCTAssertNotNil(room.gps)
        XCTAssertNil(room.visibleGPS)
        XCTAssertNil(MapTarget.gps.waypoint(in: room))
        XCTAssertNotNil(room.checkpoint?.distance(from: room))
        XCTAssertNotNil(room.raceCheckpoint?.distance(from: room))
        let street = try targets(dimension: 51)
        XCTAssertEqual(street.visibleGPS?.x, 150)
        XCTAssertEqual(MapTarget.gps.waypoint(in: street)?.x, street.visibleGPS?.x)
        XCTAssertNil(try snapshot(gps: CGPoint(x: 3001, y: 40)).visibleGPS)
        XCTAssertNil(try snapshot().visibleGPS)
    }

    func testRadarGuidanceTracksServerUpdatesOnlyInTheSameWorld() throws {
        let start = try targets()
        let route = MapGuidance(.checkpoint, in: start)
        let next = try targets(checkpointX: 450)
        XCTAssertEqual(route.active(in: next)?.waypoint(in: next)?.x, 450)
        XCTAssertNil(route.active(in: try targets(radius: 0)))
        XCTAssertNil(route.active(in: try targets(interior: 1)))
        XCTAssertNil(route.active(in: try targets(dimension: 8)))
        XCTAssertNil(route.active(in: nil))
        XCTAssertEqual(MapGuidance(.race, in: start).active(in: next), .race)
        XCTAssertEqual(MapGuidance(.gps, in: start).active(in: next), .gps)
    }

    func testExplicitGPSSelectionOverridesCheckpointOnlyAfterPlacement() throws {
        let world = try targets()
        let moved = try snapshot(gps: CGPoint(x: -1061, y: -1195))
        let places = GameDialog(id: 1, revision: 1, style: 2, title: "Другое",
                                body: "Свалка {AAAAAA}— 461 м\nАмбар фермы {AAAAAA}— 2.8 км",
                                first: "Метка", second: "Назад")
        let menu = GameDialog(id: 2, revision: 2, style: 2, title: "GPS",
                              body: "» Другое\nУбрать метку GPS\nМоя машина", first: "Выбор", second: "Закрыть")
        func selects(_ dialog: GameDialog, _ row: Int, _ result: WorldSnapshot, accepted: Bool = true) -> Bool {
            MapGuidance.selectsGPS(dialog, accepted: accepted, row: row, before: world, after: result)
        }
        XCTAssertTrue(selects(places, 1, moved))
        XCTAssertTrue(selects(places, 0, world))
        XCTAssertFalse(selects(places, 1, moved, accepted: false))
        XCTAssertFalse(selects(places, 2, moved))
        XCTAssertFalse(selects(places, 1, try targets(interior: 1)))
        XCTAssertFalse(selects(places, 1, try targets(dimension: 1)))
        XCTAssertFalse(selects(menu, 0, world))
        XCTAssertFalse(selects(menu, 1, try snapshot()))
        XCTAssertTrue(selects(menu, 2, moved))
        let quest = GameDialog(id: 3, revision: 1, style: 2, title: "[ui:quest]",
                               body: #"{"intro":0,"cur":0,"cnt":0,"need":0,"sum":100,"steps":[["passport","Паспорт","Мэрия",100]]}"#,
                               first: "Метка GPS", second: "Закрыть")
        XCTAssertTrue(selects(quest, 0, world))
        XCTAssertFalse(selects(quest, 1, world))
        let plain = GameDialog(id: 4, revision: 1, style: 0, title: "Первые шаги",
                               body: "Паспорт", first: "Метка GPS", second: "Ещё")
        XCTAssertTrue(selects(plain, -1, world))
        XCTAssertFalse(selects(plain, -1, world, accepted: false))
    }

    private func targets(interior: Int = 0, checkpointX: Int = -1800, radius: Int = 3, dimension: Int = 0) throws -> WorldSnapshot {
        let json = """
        {"nick":"Ivan_Petrov","x":100,"y":200,"z":10,"spawned":true,
         "virtualWorld":\(dimension),"interior":\(interior),"sequence":5,"messages":[],"nearby":[],
         "gps":{"x":150,"y":200,"z":10},
         "checkpoint":{"x":\(checkpointX),"y":200,"z":10,"radius":\(radius),"inside":false},
         "raceCheckpoint":{"x":100,"y":1800,"z":10,"radius":5,"inside":false}}
        """
        return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
    }

    func testTapSelectsNearestVisibleMarkerAcrossOrientationAndPan() throws {
        let world = try targets(checkpointX: 155)
        let map = MapViewport(center: CGPoint(x: 100, y: 200), span: 260)
        for size in [portrait, landscape] {
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            XCTAssertEqual(map.marker(at: CGPoint(x: mid.x + 51, y: mid.y), in: size, world: world), .gps)
            XCTAssertEqual(map.marker(at: CGPoint(x: mid.x + 54, y: mid.y), in: size, world: world), .checkpoint)
            XCTAssertNil(map.marker(at: mid, in: size, world: world))
            XCTAssertNil(map.marker(at: CGPoint(x: mid.x + 50, y: mid.y), in: size, world: try targets(interior: 1)))
            let shifted = MapViewport(center: CGPoint(x: 100, y: 1700), span: 260)
            XCTAssertEqual(shifted.marker(at: CGPoint(x: mid.x, y: mid.y - 100), in: size, world: world), .race)
        }
        let edge = MapViewport(center: CGPoint(x: 301, y: 200), span: 260)
        XCTAssertNil(edge.marker(at: CGPoint(x: 1, y: 360), in: portrait, world: try targets()))
        XCTAssertNil(map.marker(at: .zero, in: .zero, world: world))
    }

    func testCheckpointRingClearsPlayerAndRadarEdge() {
        let arrival = GameCheckpoint(x: 0, y: 0, z: 0, radius: 1, inside: true)
        let far = GameCheckpoint(x: 500, y: 250, z: 0, radius: 100, inside: false)
        XCTAssertEqual(arrival.ringRadius(pointsPerMetre: 0.1), 13)
        XCTAssertEqual(far.ringRadius(pointsPerMetre: 0.01), 4)
        let radius = far.ringRadius(pointsPerMetre: 1)
        XCTAssertEqual(radius, 18)
        let inset = radius + 2
        let offset = BastionMapProjection.radarOffset(dx: far.x, dy: far.y,
                                                     halfWidth: 70 - inset, halfHeight: 50 - inset)
        XCTAssertLessThanOrEqual(abs(offset.x) + radius + 2, 70)
        XCTAssertLessThanOrEqual(abs(offset.y) + radius + 2, 50)
        XCTAssertEqual(offset.x / offset.y, 2, accuracy: 0.0001)
    }

    func testEachMapTargetFitsIndependentlyAfterRotation() throws {
        let world = try targets()
        let normal = MapFocus.route(.checkpoint)
        let race = MapFocus.route(.race)
        XCTAssertEqual(MapTarget.checkpoint.waypoint(in: world)?.distance(from: world), 1900)
        XCTAssertEqual(MapTarget.race.waypoint(in: world)?.distance(from: world), 1600)
        XCTAssertLessThan(normal.viewport(for: world, in: landscape).span, normal.viewport(for: world, in: portrait).span)
        XCTAssertGreaterThan(race.viewport(for: world, in: landscape).span, race.viewport(for: world, in: portrait).span)
        for target in MapTarget.allCases {
            let point = try XCTUnwrap(target.waypoint(in: world))
            for size in [portrait, landscape] {
                let map = MapFocus.route(target).viewport(for: world, in: size)
                let scale = min(size.width, size.height) / CGFloat(map.span)
                for position in [CGPoint(x: world.x, y: world.y), CGPoint(x: point.x, y: point.y)] {
                    XCTAssertLessThanOrEqual(abs(position.x - map.center.x) * scale, size.width / 2)
                    XCTAssertLessThanOrEqual(abs(position.y - map.center.y) * scale, size.height / 2)
                }
            }
        }
    }

    func testRemovedTargetReturnsToPlayerWithoutFollowingANewMission() throws {
        let world = try targets()
        var focus = MapFocus.route(.checkpoint)
        let replacement = try targets(checkpointX: 100)
        focus.removeMissingTarget(in: replacement)
        XCTAssertEqual(focus.viewport(for: replacement, in: portrait).span, 80)
        focus.removeMissingTarget(in: try snapshot(gps: .zero))
        XCTAssertEqual(focus, .player())
        XCTAssertEqual(focus.viewport(for: world, in: portrait).span, 400)
        let manual = MapFocus.route(.race).zoomed(from: .overview, factor: 2, in: portrait)
        XCTAssertNil(manual.target)
        for target in MapTarget.allCases {
            XCTAssertNil(target.waypoint(in: try targets(interior: 1)))
        }
        XCTAssertNil(MapTarget.checkpoint.waypoint(in: try targets(radius: 0)))
        XCTAssertNil(MapTarget.checkpoint.waypoint(in: try targets(checkpointX: 3001)))
        XCTAssertNotNil(MapTarget.race.waypoint(in: try targets(radius: 0)))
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
