import Foundation
import XCTest
#if canImport(SceneKit)
import SceneKit
import simd
#endif
@testable import BastionCore

final class InteractionTests: XCTestCase {
    private func roadCar(_ id: Int, _ x: Double, _ y: Double, z: Double = 0, angle: Double = 0,
                         model: Int = 420) -> NearbyVehicle {
        NearbyVehicle(id: id, model: model, color1: nil, color2: nil,
                      x: x, y: y, z: z, angle: angle, occupied: true, health: nil)
    }

    func testCacheBumpersIncludeTaxiNoseAndAmbulanceOverhang() throws {
        let taxi = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1.288, -2.938), maximum: SIMD2(1.288, 2.564)))
        let van = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1.515, -3.901), maximum: SIMD2(1.515, 3.105)))
        let own = roadCar(12, 1736, -1859, angle: 270)
        let parked = roadCar(25, 1756, -1859, angle: 270, model: 416)
        let path = try XCTUnwrap(RoadPath(own, pedal: 1, footprint: taxi))
        let fallback = try XCTUnwrap(RoadPath(own, pedal: 1))
        XCTAssertFalse(path.covers(fallback))
        XCTAssertEqual(path.bumper(side: 0).x, 1738.564, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(path.gap(to: parked, footprint: van)), 13.535, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(fallback.gap(to: parked)), 16.2, accuracy: 0.0001)
        let close = try XCTUnwrap(RoadPath(roadCar(12, 1751.94, -1859, angle: 270), pedal: 1, footprint: taxi))
        XCTAssertEqual(try XCTUnwrap(close.gap(to: parked, footprint: van)), 0)
        let reverse = try XCTUnwrap(RoadPath(own, pedal: -1, footprint: taxi))
        XCTAssertEqual(reverse.bumper(side: 0).x, 1733.062, accuracy: 0.0001)
    }

    func testShiftedBoxRotatesWithPivotAndReversesAroundSameOrigin() throws {
        let own = roadCar(1, 0, 0)
        let body = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1, -1.4), maximum: SIMD2(1, 2.6)))
        let other = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1, -1.6), maximum: SIMD2(1, 2.4)))
        for pedal in [1.0, -1.0] {
            let path = try XCTUnwrap(RoadPath(own, pedal: pedal, footprint: body))
            let ahead = roadCar(2, 0, 8 * pedal)
            let facing = roadCar(2, 0, 8 * pedal, angle: 180)
            XCTAssertEqual(try XCTUnwrap(path.gap(to: ahead, footprint: other)), 4 - pedal * 0.2, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(path.gap(to: facing, footprint: other)), 4 - pedal, accuracy: 0.0001)
            XCTAssertFalse(path.covers(try XCTUnwrap(RoadPath(own, pedal: pedal, footprint: other))))
            let bend = try XCTUnwrap(RoadPath(own, pedal: pedal, steer: 1, speed: 5, footprint: body))
            var noseEnd: SIMD2<Double>?
            XCTAssertNil(bend.wallGap { from, end in
                if from.x == 0, noseEnd == nil { noseEnd = end }
                return nil
            })
            let nose = try XCTUnwrap(noseEnd)
            XCTAssertEqual(nose.x, pedal > 0 ? 1.697037 : 1.208953, accuracy: 0.0001)
            XCTAssertEqual(nose.y, pedal > 0 ? 5.283932 : -4.187678, accuracy: 0.0001)
        }
    }

    func testWalkingAroundLongVehicleUsesShiftedBodyAndAllowsEscape() throws {
        let car = roadCar(1, 0, 0, model: 431)
        let bus = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1.4, -4), maximum: SIMD2(1.4, 8)))
        let towards = try XCTUnwrap(WalkIntent(x: 0, down: 1))
        let away = try XCTUnwrap(WalkIntent(x: 0, down: -1))
        let front = try XCTUnwrap(towards.vehicleContact(car, x: 0, y: 9, z: 0, footprint: bus))
        XCTAssertEqual(front.distance, 1, accuracy: 0.0001)
        XCTAssertNil(away.vehicleContact(car, x: 0, y: 8.1, z: 0, footprint: bus))
        XCTAssertNil(towards.vehicleContact(car, x: 2, y: 9, z: 0, footprint: bus))
        XCTAssertNil(towards.vehicleContact(car, x: 0, y: 9, z: 3, footprint: bus))
        XCTAssertNil(RoadFootprint(minimum: .zero, maximum: .zero))
        XCTAssertNil(RoadFootprint(minimum: SIMD2(-1, -1), maximum: SIMD2(2, .infinity)))
        XCTAssertNil(RoadFootprint(minimum: SIMD2(-1, -1), maximum: SIMD2(1, 100)))
    }

    #if canImport(SceneKit)
    func testVehiclePrototypeUsesNestedSourceFramesAndIgnoresSceneRotation() throws {
        let root = SCNNode()
        root.eulerAngles.x = -.pi / 2
        let mount = SCNNode()
        mount.simdPosition = SIMD3(0, 0.6, 0)
        root.addChildNode(mount)
        let xyz: [Float] = [-1, -2, 0, 1, -2, 0, 0, 2, 1]
        let data = xyz.withUnsafeBytes { Data($0) }
        let vertices = SCNGeometrySource(data: data, semantic: .vertex, vectorCount: 3,
                                         usesFloatComponents: true, componentsPerVector: 3,
                                         bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let triangle = SCNGeometryElement(indices: [Int32(0), 1, 2], primitiveType: .triangles)
        let part = SCNNode(geometry: SCNGeometry(sources: [vertices], elements: [triangle]))
        mount.addChildNode(part)
        let shape = try XCTUnwrap(RoadFootprint(prototype: root))
        XCTAssertEqual(shape.half.x, 1, accuracy: 0.0001)
        XCTAssertEqual(shape.half.y, 2, accuracy: 0.0001)
        XCTAssertEqual(shape.offset, 0.6, accuracy: 0.0001)
        XCTAssertNil(RoadFootprint(prototype: SCNNode()))
    }
    #endif

    func testCarSweepAccountsForCrosswiseBusAndReverse() throws {
        let car = roadCar(1, 0, 0)
        let path = try XCTUnwrap(RoadPath(car, pedal: 1))
        let back = try XCTUnwrap(RoadPath(car, pedal: -1))
        XCTAssertEqual(path.bumper(side: 0).y, 1.9, accuracy: 0.0001)
        XCTAssertNil(path.gap(to: car))
        XCTAssertNil(path.gap(to: roadCar(2, 2.1, 6)))
        XCTAssertNil(path.gap(to: roadCar(2, 0, 6, z: 5)))
        let bus = roadCar(3, 4, 7, angle: 90, model: 431)
        XCTAssertEqual(try XCTUnwrap(path.gap(to: bus)), 3.85, accuracy: 0.0001)
        XCTAssertNil(path.gap(to: roadCar(3, 4, 7, model: 431)))
        XCTAssertNil(back.gap(to: bus))
        let rear = roadCar(4, 0, -5)
        XCTAssertEqual(try XCTUnwrap(back.gap(to: rear)), 1.2, accuracy: 0.0001)
        XCTAssertNil(path.gap(to: rear))
        let west = try XCTUnwrap(RoadPath(roadCar(5, 0, 0, angle: 90), pedal: 1))
        XCTAssertEqual(try XCTUnwrap(west.gap(to: roadCar(6, -6, 0, angle: 90))), 2.2, accuracy: 0.0001)
        XCTAssertNil(RoadPath(roadCar(7, 0, 0, model: 430), pedal: 1))
    }

    func testLongVehicleCornerCanBlockEitherBumperFromBehind() throws {
        for pedal in [1.0, -1.0] {
            let path = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal, speed: 5))
            for side in [-1.0, 1.0] {
                func bus(_ x: Double) -> NearbyVehicle {
                    roadCar(2, x * side, -0.2 * pedal, angle: (pedal > 0 ? 45 : 135) * side, model: 431)
                }
                // Project the taxi's leading corner onto the short axis of the bus.
                let expected: Double = 2.2 - 1.25 * sqrt(2.0)
                let contact = try XCTUnwrap(path.gap(to: bus(5.2)))
                XCTAssertEqual(contact, expected, accuracy: 0.0001)
                XCTAssertLessThan(abs(path.limitedPedal(pedal, gap: contact)), 1)
                let closing = SIMD2(-0.1 * side, 0.0)
                XCTAssertLessThan(try XCTUnwrap(path.gap(to: bus(5.2), velocity: closing)), contact)
                XCTAssertNil(path.gap(to: bus(5.4))) // Just outside our lane.
                XCTAssertNil(path.gap(to: bus(4.5))) // Allow escape from an existing overlap.
            }
        }
    }

    func testThrottleLimitPreservesDirectionAndStoppingDistance() throws {
        for pedal in [-1.0, 1.0] {
            let path = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal))
            XCTAssertEqual(path.limitedPedal(pedal, gap: 0.15), 0)
            XCTAssertEqual(path.limitedPedal(pedal, gap: path.horizon), pedal)
            var previous = 0.0
            for i in 1...100 {
                let gap = path.horizon * Double(i) / 100
                let output = path.limitedPedal(pedal, gap: gap)
                XCTAssertGreaterThanOrEqual(output * pedal, previous)
                XCTAssertLessThanOrEqual(abs(output), 1)
                let speed = abs(output) * (pedal < 0 ? 5.0 : 20.0)
                XCTAssertLessThanOrEqual(speed * 0.43 + speed * speed / 28, max(0, gap - 0.2) + 1e-7)
                previous = abs(output)
            }
        }
    }

    func testHeldPedalWithOneCommandInFlightStopsShortOfWall() throws {
        for pedal in [1.0, -1.0] {
            let top = pedal > 0 ? 20.0 : 5.0
            for ticks in [5, 8, 10, 13, 16, 19] {
                let dt = 0.02
                let interval = Double(ticks) * dt
                let path = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal, sampleInterval: interval))
                XCTAssertEqual(path.limitedPedal(pedal, gap: path.horizon), pedal)
                for phase in [0.0, 0.5, 0.99] {
                    var gap = path.horizon + top * interval * phase
                    var speed = top, pending = top
                    for _ in 0..<120 {
                        // This command only reaches Peace on the next reply.
                        let next = abs(path.limitedPedal(pedal, gap: gap)) * top
                        for _ in 0..<ticks {
                            let limit = (pending < speed ? 14.0 : 6.0) * dt
                            speed += max(-limit, min(limit, pending - speed))
                            gap -= speed * dt
                        }
                        pending = next
                    }
                    XCTAssertEqual(gap, 0.2, accuracy: 0.01,
                                   "pedal \(pedal), interval \(interval), phase \(phase)")
                    XCTAssertLessThan(speed, 0.01)
                }
            }
        }
    }

    func testBothBumpersStopAfterConsecutiveLateReplies() throws {
        // A single command is in flight. Its reply contains the distance
        // covered under the *previous* command, including a possible timeout.
        for gear in [1.0, -1.0] {
            let top = gear > 0 ? 20.0 : 5.0
            let clearance = gear > 0 ? 46.0 : 10.0
            let parked = roadCar(2, 0, gear * (clearance + 3.8))
            let spike = gear > 0 ? 8 : 10
            for pauses in [[0.38, 0.38], [0.54, 0.54], [0.66, 0.90], [0.64, 0.90, 0.96, 0.62]] {
                for tick in [0.02, 0.05] {
                    var meter = RoadSpeed()
                    var now = 0.0, travel = 0.0
                    var speed = top, pending = top
                    var intervened = false
                    for n in 0..<140 {
                        let car = roadCar(1, 0, gear * travel)
                        meter.observe(car, at: now)
                        let input = meter.constrained(car, steer: 0, pedal: gear, movingTraffic: false,
                                                      footprint: nil) { $0.gap(to: parked) }
                        XCTAssertTrue((0...1).contains(gear * input.pedal))
                        if abs(input.pedal) < 1 { intervened = true }
                        let delay = pauses.indices.contains(n - spike) ? pauses[n - spike] : 0.13
                        var t = 0.0
                        while t < delay - 1e-9 {
                            let dt = min(tick, delay - t)
                            t += dt
                            let target = t < 0.38 - 1e-9 ? pending : 0.0
                            let limit = (target < speed ? 14.0 : 6.0) * dt
                            speed += min(limit, max(-limit, target - speed))
                            travel += speed * dt
                        }
                        now += delay
                        pending = abs(input.pedal) * top
                    }
                    XCTAssertTrue(intervened)
                    // Travel is monotone, so this is also the minimum gap.
                    XCTAssertEqual(clearance - travel, 0.20, accuracy: 0.02,
                                   "gear \(gear), pauses \(pauses), tick \(tick)")
                    XCTAssertLessThan(speed, 0.01)
                }
            }
        }
    }

    func testStaleDriveReplyDropsVelocityButKeepsBrakingReserve() throws {
        var meter = RoadSpeed()
        meter.observe(roadCar(1, 0, 0), at: 0)
        meter.observe(roadCar(1, 0, 2), at: 0.1)
        XCTAssertNotNil(meter.rollingSpeed)
        let car = roadCar(1, 0, 10)
        meter.observe(car, at: 0.95)
        XCTAssertNil(meter.rollingSpeed)
        XCTAssertEqual(meter.sampleInterval, 0.65)
        let delayed = try XCTUnwrap(RoadPath(car, pedal: 1, sampleInterval: meter.sampleInterval))
        let normal = try XCTUnwrap(RoadPath(car, pedal: 1, sampleInterval: 0.13))
        XCTAssertLessThan(delayed.limitedPedal(1, gap: 10), normal.limitedPedal(1, gap: 10))
        XCTAssertLessThan(delayed.horizon, 81)
        meter.observe(roadCar(1, 0, 11), at: 1.05)
        XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), 10, accuracy: 1e-6)
        XCTAssertEqual(meter.sampleInterval, 0.65 * 0.95, accuracy: 1e-6)
        meter.observe(roadCar(1, 0, 11, model: 431), at: 1.15)
        XCTAssertEqual(meter.sampleInterval, 0.18)
        XCTAssertNil(meter.rollingSpeed)
    }

    func testRoadIntervalExpandsImmediatelyAndResetsBetweenVehicles() throws {
        var meter = RoadSpeed()
        let car = roadCar(1, 0, 0)
        meter.observe(car, at: 1)
        let normal = try XCTUnwrap(RoadPath(car, pedal: 1, sampleInterval: meter.sampleInterval))
        meter.observe(car, at: 1.36)
        let delayed = try XCTUnwrap(RoadPath(car, pedal: 1, sampleInterval: meter.sampleInterval))
        XCTAssertGreaterThan(delayed.horizon, normal.horizon)
        XCTAssertLessThan(delayed.limitedPedal(1, gap: 9), normal.limitedPedal(1, gap: 9))
        meter.observe(car, at: 1.46)
        XCTAssertGreaterThan(meter.sampleInterval, 0.3)
        meter.observe(roadCar(2, 0, 0), at: 1.56)
        XCTAssertEqual(meter.sampleInterval, 0.18)
    }

    func testTurnIncludesOutsideCornerAndReleasesStraightLane() throws {
        for pedal in [1.0, -1.0] {
            let car = roadCar(1, 0, 0)
            let straight = try XCTUnwrap(RoadPath(car, pedal: pedal))
            let turn = try XCTUnwrap(RoadPath(car, pedal: pedal, steer: 1, speed: 5))
            let left = try XCTUnwrap(RoadPath(car, pedal: pedal, steer: -1, speed: 5))
            let obstruction = roadCar(2, 2.5, 5 * pedal)
            XCTAssertNil(straight.gap(to: obstruction))
            XCTAssertNil(left.gap(to: obstruction))
            let hit = try XCTUnwrap(turn.gap(to: obstruction))
            XCTAssertEqual(hit, 1.9, accuracy: 0.18)
            XCTAssertLessThan(abs(turn.limitedPedal(pedal, gap: hit)), 1)
            let clear = roadCar(3, -1.6, 5 * pedal)
            XCTAssertNotNil(straight.gap(to: clear))
            XCTAssertNil(turn.gap(to: clear))
            XCTAssertFalse(turn.covers(left))
            XCTAssertFalse(turn.covers(straight))
            XCTAssertTrue(turn.covers(turn))
            XCTAssertNil(turn.gap(to: roadCar(4, 2.5, 5 * pedal, z: 3)))
        }
    }

    func testTurningBumperAccountsForPedestrianAndTailSwing() throws {
        for pedal in [1.0, -1.0] {
            let car = roadCar(1, 0, 0)
            let turn = try XCTUnwrap(RoadPath(car, pedal: pedal, steer: 1, speed: 5))
            let straight = try XCTUnwrap(RoadPath(car, pedal: pedal))
            func pedestrian(_ x: Double, _ y: Double) -> NearbyPlayer {
                NearbyPlayer(id: 5, name: "Peer", markerVisible: true, rgb: nil,
                             x: x, y: y * pedal, z: 0, heading: nil, skin: 1, vehicleID: nil, seat: nil)
            }
            let front = pedestrian(1.7, 4)
            XCTAssertNil(straight.gap(to: front))
            XCTAssertEqual(try XCTUnwrap(turn.gap(to: front)), 2.3, accuracy: 0.20)
            XCTAssertNotNil(turn.gap(to: pedestrian(-1.3, -1)))
            XCTAssertNil(turn.gap(to: pedestrian(0, -3)))
            XCTAssertNil(turn.gap(to: pedestrian(-2, -1)))
        }
    }

    func testDecelerationTightensFastTurnBeforeEngagingReverse() throws {
        let taxi = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1.288477, -2.93751),
                                              maximum: SIMD2(1.288477, 2.564047)))
        for side in [-1.0, 1.0] {
            for full in [false, true] {
                let speed = full ? 11.0 : 12.0
                let body = full ? taxi : nil
                let own = roadCar(7, 0, 0)
                let peer = NearbyPlayer(id: 8, name: "Side", markerVisible: true, rgb: nil,
                                        x: side * 2.1, y: full ? 3.0 : 4.4, z: 0,
                                        heading: nil, skin: 1, vehicleID: nil, seat: nil)
                var meter = RoadSpeed()
                meter.observe(roadCar(7, 0, -0.2 * speed), at: 0)
                meter.observe(own, at: 0.2)
                let steer = RoadPath.steering(side, speed: speed)
                let turning = try XCTUnwrap(RoadPath(own, pedal: 1, steer: steer, speed: speed,
                                                     footprint: body, braking: true))
                let cruising = try XCTUnwrap(RoadPath(own, pedal: 1, steer: steer, speed: speed, footprint: body))
                XCTAssertFalse(cruising.covers(turning))
                XCTAssertNil(cruising.gap(to: peer))
                let gap = try XCTUnwrap(turning.gap(to: peer))
                // First contact in a 20 ms integration of Peace driveTick.
                XCTAssertEqual(gap, full ? 2.449 : 3.155, accuracy: 0.10)
                for pedal in [0.0, -1.0] {
                    let input = meter.constrained(own, steer: side, pedal: pedal, movingTraffic: true,
                                                  footprint: body) { $0.gap(to: peer) }
                    XCTAssertEqual(input.steer, 0)
                    XCTAssertEqual(input.pedal, pedal)
                    let away = meter.constrained(own, steer: -side, pedal: pedal, movingTraffic: false,
                                                 footprint: body) { $0.gap(to: peer) }
                    XCTAssertEqual(away.steer, -steer, accuracy: 1e-6)
                }
            }
        }
    }

    func testHeldGasChecksTighterTurnBeforeReachingReducedSpeed() throws {
        let body = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1.288477, -2.93751),
                                              maximum: SIMD2(1.288477, 2.564047)))
        let own = roadCar(7, 0, 0)
        var meter = RoadSpeed()
        meter.observe(roadCar(7, 0, -2.2), at: 0)
        meter.observe(own, at: 0.2)
        for side in [-1.0, 1.0] {
            func walker(_ id: Int, _ x: Double, _ y: Double) -> NearbyPlayer {
                NearbyPlayer(id: id, name: "Side", markerVisible: true, rgb: nil,
                             x: side * x, y: y, z: 0, heading: nil, skin: 1, vehicleID: nil, seat: nil)
            }
            let near = walker(8, 2.1, 3)
            let far = walker(9, 3, 10)
            let steer = RoadPath.steering(side, speed: 11)
            let cruise = try XCTUnwrap(RoadPath(own, pedal: 1, steer: steer, speed: 11, footprint: body))
            let brake = try XCTUnwrap(RoadPath(own, pedal: 1, steer: steer, speed: 11,
                                              footprint: body, braking: true))
            let gap = try XCTUnwrap(cruise.gap(to: far))
            XCTAssertGreaterThan(gap, brake.horizon)
            XCTAssertNil(cruise.gap(to: near))
            let reduced = cruise.limitedPedal(1, gap: gap)
            XCTAssertEqual(reduced * 20, 5.03, accuracy: 0.15)
            let reach = cruise.tighteningDistance(speed: 11, pedal: reduced)
            XCTAssertEqual(reach, 3.1692, accuracy: 0.001)
            XCTAssertLessThan(try XCTUnwrap(brake.gap(to: near)), reach)
            XCTAssertEqual(cruise.tighteningDistance(speed: 11, pedal: 0.5), 21.0 / 28, accuracy: 0.001)
            XCTAssertEqual(cruise.tighteningDistance(speed: 11, pedal: 1), 0)
            XCTAssertEqual(cruise.tighteningDistance(speed: 7.5, pedal: 0.1), 0)

            for moving in [false, true] {
                var passes = 0
                let avoid = meter.constrained(own, steer: side, pedal: 1, movingTraffic: moving,
                                             footprint: body) { path in
                    passes += 1
                    return [path.gap(to: near), path.gap(to: far)].compactMap { $0 }.min()
                }
                XCTAssertEqual(passes, 3)
                XCTAssertEqual(avoid.steer, 0)
                XCTAssertEqual(avoid.pedal, 0)
            }
            let clear = meter.constrained(own, steer: side, pedal: 1, movingTraffic: false,
                                          footprint: body) { $0.gap(to: far) }
            XCTAssertEqual(clear.steer, steer)
            XCTAssertEqual(clear.pedal, reduced, accuracy: 0.001)
            // A blocked straight path must never be selected as an escape.
            let boxed = meter.constrained(own, steer: side, pedal: 1, movingTraffic: false,
                                          footprint: body) { path in
                path.horizon > brake.horizon ? gap : 2.45
            }
            XCTAssertEqual(boxed.steer, steer)
            XCTAssertEqual(boxed.pedal, 0)
            var passes = 0
            let straight = meter.constrained(own, steer: 0, pedal: 1, movingTraffic: false,
                                             footprint: body) { _ in passes += 1; return gap }
            XCTAssertEqual(passes, 1)
            XCTAssertEqual(straight.pedal, reduced, accuracy: 0.001)
        }
    }

    func testFastTurnUsesHeadingBeforeServerTranslation() throws {
        for side in [-1.0, 1.0] {
            let car = roadCar(1, 0, 0)
            let steer = RoadPath.steering(side, speed: 20)
            let path = try XCTUnwrap(RoadPath(car, pedal: 1, steer: steer, speed: 20))
            // A 20 ms driveTick at 20 m/s touches this car just before
            // leaving its back corner. A continuous circular arc misses.
            let obstacle = roadCar(2, side * 2.25, 3)
            let contact = try XCTUnwrap(path.gap(to: obstacle))
            XCTAssertGreaterThan(contact, 3.9)
            XCTAssertLessThan(contact, 4.5)
            let slow = try XCTUnwrap(RoadPath(car, pedal: 1, steer: side, speed: 3))
            let parked = try XCTUnwrap(RoadPath(car, pedal: 1, steer: side, speed: 0))
            XCTAssertFalse(slow.covers(parked))
        }
    }

    func testCameraDragReversesAtLimitsAndRejectsLateTouch() {
        for driving in [true, false] {
            let start = CameraOrbit.start(heading: 0, driving: driving, presentedRight: nil)
            var pan = CameraOrbit.Pan(start)
            pan.update(right: 100, down: -150)
            XCTAssertEqual(pan.orbit.elevation, 2)
            pan.update(right: 110, down: -130)
            XCTAssertEqual(pan.orbit.heading, -30.8, accuracy: 1e-6)
            XCTAssertEqual(pan.orbit.elevation, 5.6, accuracy: 1e-6)
            pan.update(right: 110, down: 300)
            XCTAssertEqual(pan.orbit.elevation, 65)
            pan.update(right: 80, down: 280)
            pan.update(right: 80, down: 280) // same final sample in onEnded
            XCTAssertEqual(pan.orbit.elevation, 61.4, accuracy: 1e-6)
            XCTAssertEqual(pan.orbit.heading, -22.4, accuracy: 1e-6)
        }
        let view = UUID()
        var controls = ControlCycle()
        let touch = CameraTouch(view: view, cycle: controls.id, vehicle: 12)
        XCTAssertTrue(touch.accepts(view: view, controls: controls, vehicle: 12))
        XCTAssertFalse(touch.accepts(view: view, controls: controls, vehicle: nil))
        XCTAssertFalse(touch.accepts(view: UUID(), controls: controls, vehicle: 12))
        controls.invalidate()
        XCTAssertFalse(touch.accepts(view: view, controls: controls, vehicle: 12))
        controls.finishReset()
        XCTAssertFalse(touch.accepts(view: view, controls: controls, vehicle: 12))
    }

    func testPinchReversesImmediatelyAtBothCameraLimits() throws {
        let zoom = FollowZoom()
        for (limit, reverse, expected) in [(2.5, 2.0, 1.4), (0.4, 0.5, 0.75)] {
            var pinch = FollowZoom.Pinch()
            pinch.update(limit, from: zoom)
            let atLimit = try XCTUnwrap(pinch.preview)
            XCTAssertEqual(atLimit, zoom.pinched(limit))
            pinch.update(.nan, from: zoom)
            XCTAssertEqual(pinch.ended(reverse, from: zoom).factor, expected, accuracy: 1e-6)
            pinch.update(reverse, from: zoom)
            let result = pinch.ended(reverse, from: zoom)
            XCTAssertEqual(result.factor, expected, accuracy: 1e-6)
            for driving in [true, false] {
                XCTAssertNotEqual(result.radius(driving: driving), atLimit.radius(driving: driving))
            }
            // GestureState is discarded if the pinch is interrupted.
            pinch = FollowZoom.Pinch()
            XCTAssertNil(pinch.preview)
            XCTAssertEqual(pinch.ended(1.1, from: zoom), zoom.pinched(1.1))
        }
    }

    #if canImport(SceneKit)
    func testFirstStrideAfterVehicleExitClearsOnlySeatBend() {
        let body = SCNNode()
        body.simdPosition = SIMD3(1, 0, 0)
        body.opacity = 0.5
        var rigs = [SCNMorpher]()
        for _ in 0..<2 {
            let geometry = SCNBox(width: 0.4, height: 0.3, length: 1.8, chamferRadius: 0)
            let part = SCNNode(geometry: geometry)
            part.name = "stride"
            let rig = SCNMorpher()
            rig.targets = Array(repeating: geometry as SCNGeometry, count: 17)
            part.morpher = rig
            body.addChildNode(part)
            rig.setWeight(0.20, forTargetAt: 3)
            rigs.append(rig)
        }
        PlayerRig.bend(body, weight: 0.74)
        for rig in rigs { XCTAssertEqual(rig.weight(forTargetAt: 16), 0.74, accuracy: 0.001) }
        PlayerRig.finishSeatPose(body)
        XCTAssertEqual(body.simdPosition, SIMD3<Float>.zero)
        XCTAssertEqual(body.opacity, 1)
        for rig in rigs {
            XCTAssertEqual(rig.weight(forTargetAt: 16), 0, accuracy: 0.001)
            XCTAssertEqual(rig.weight(forTargetAt: 3), 0.20, accuracy: 0.001)
        }
    }

    func testRampDoesNotMaskWallForBumperOrWalk() throws {
        let scene = SCNScene()
        let region = SCNNode()
        let origin = SCNNode()
        scene.rootNode.addChildNode(origin)
        origin.addChildNode(region)
        region.eulerAngles.x = -.pi / 2
        origin.simdPosition = SIMD3(-17, 3, 12)
        // Build the same indexed Float mesh as the map loader. This
        // test runs without rendering a frame to prepare an SCNPlane.
        func face(_ y: Float, slope: Bool = false) -> SCNNode {
            let depth: Float = slope ? 4 : 0.001
            let points: [Float] = [-4, -depth, -2, 4, -depth, -2, 0, depth, 2]
            let length = hypot(Float(2), depth)
            let normals: [Float] = Array(repeating: [0, -2 / length, depth / length], count: 3).flatMap { $0 }
            func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
                SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic,
                                  vectorCount: 3, usesFloatComponents: true, componentsPerVector: 3,
                                  bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
            }
            let mesh = SCNGeometry(sources: [source(points, .vertex), source(normals, .normal)],
                                   elements: [SCNGeometryElement(indices: [Int32(0), 1, 2], primitiveType: .triangles)])
            let material = SCNMaterial()
            material.isDoubleSided = true
            mesh.materials = [material]
            let node = SCNNode(geometry: mesh)
            node.simdPosition = SIMD3(0, y, 0.25)
            region.addChildNode(node)
            SCNTransaction.flush()
            return node
        }
        defer { withExtendedLifetime(scene) {} }
        func contact(_ from: Double, _ to: Double) -> WalkIntent.Contact? {
            var a = SCNVector3Zero
            a.x = 0.2
            a.y = .init(from)
            a.z = 0.25
            var b = a
            b.y = .init(to)
            SCNTransaction.flush()
            return MapWall.contact(in: region, from: a, to: b)
        }
        let ramp = face(3, slope: true)
        let a = SCNVector3(0.2, 0, 0.25)
        let b = SCNVector3(0.2, 10, 0.25)
        let options = [SCNHitTestOption.backFaceCulling.rawValue: false]
        let raw = region.hitTestWithSegment(from: a, to: b, options: options)
        if raw.isEmpty {
            let p = scene.rootNode.convertPosition(a, from: region)
            let q = scene.rootNode.convertPosition(b, from: region)
            let rootHits = scene.rootNode.hitTestWithSegment(from: p, to: q, options: options)
            print("Ramp fixture", region.boundingBox, ramp.boundingBox, a, b, p, q, rootHits.count)
        }
        XCTAssertTrue(raw.first?.node === ramp)
        XCTAssertNil(contact(0, 10))
        let far = face(8)
        let wall = face(6)
        let first = try XCTUnwrap(contact(0, 10))
        XCTAssertEqual(first.distance, 6, accuracy: 0.001)
        XCTAssertEqual(abs(first.normal.y), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(contact(10, 0)).distance, 2, accuracy: 0.001)
        let path = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: 1))
        let gap = path.wallGap { a, b in
            contact(a.y, b.y).map { $0.distance / (b.y - a.y) }
        }
        XCTAssertEqual(try XCTUnwrap(gap), 4.1, accuracy: 0.001)
        far.removeFromParentNode()
        wall.simdPosition.y = 1
        ramp.simdPosition.y = 0.5
        let walk = try XCTUnwrap(WalkIntent(x: 0, down: -1))
        let step = try XCTUnwrap(walk.constrained { contact(0, $0.probeLength) })
        XCTAssertEqual(step.dy, 0.75 / 1.29, accuracy: 0.001)
        ramp.simdPosition.y = 1
        XCTAssertEqual(try XCTUnwrap(contact(0, walk.probeLength)).distance, 1, accuracy: 0.001)
        wall.removeFromParentNode()
        XCTAssertNil(contact(0, walk.probeLength))

        // The map's local Y is the label's horizontal axis in this view.
        // Check a nearby label after a world translation and rotation.
        ramp.removeFromParentNode()
        let panel = face(0.28)
        let fit = try XCTUnwrap(NameplateFit(x: 0, depth: 4, aspect: 1, verticalFOV: 90, width: 5))
        func displacement(_ eyeY: Float) -> Float {
            SCNTransaction.flush()
            return MapWall.namePlacement(fit, in: region, at: region.simdConvertPosition(SIMD3(0, 0, 0.16), to: nil),
                                         eye: region.simdConvertPosition(SIMD3(-1, eyeY, 0.25), to: nil),
                                         right: SIMD3(0, 0, -1)).x
        }
        XCTAssertEqual(displacement(0), -0.51, accuracy: 0.003)
        XCTAssertEqual(displacement(1), 0)
        panel.simdPosition.y = -0.28
        XCTAssertEqual(displacement(0), 0.51, accuracy: 0.003)
        XCTAssertEqual(displacement(-1), 0)
        panel.removeFromParentNode()

        // A sill clips the lower right corner while leaving the centre
        // segment clear. The actor is on the camera side of the wall.
        let sill = face(0)
        sill.eulerAngles.x = -.pi / 2
        sill.simdPosition = SIMD3(0, 2.15, 0.18)
        func lifted() -> SIMD2<Float> {
            SCNTransaction.flush()
            let base = region.simdConvertPosition(SIMD3(0, 0, 0.16), to: nil)
            let eye = region.simdConvertPosition(SIMD3(0, -1.2, 0.42), to: nil)
            let right = SIMD3<Float>(0, 0, -1)
            let result = MapWall.namePlacement(fit, in: region, at: base, eye: eye, right: right, floors: MapFloors(region))
            XCTAssertEqual(result, MapWall.namePlacement(fit, in: region, at: base, eye: eye, right: right))
            return result
        }
        XCTAssertEqual(lifted(), SIMD2<Float>(0, 0.30))
        let occluder = face(-0.5)
        XCTAssertEqual(lifted(), .zero)
        occluder.removeFromParentNode()
        sill.removeFromParentNode()
        XCTAssertEqual(lifted(), .zero)

        // The top edge of this taller lip is at z=0.48. The ray from
        // z=0.42 to the raised right corner is blocked at +0.30 but
        // clears the edge at +0.55. A hidden head still forbids both.
        let lip = face(0.15)
        lip.simdPosition.z = -1.52
        XCTAssertEqual(lifted(), SIMD2<Float>(0, 0.55))
        let screen = face(-0.5)
        XCTAssertEqual(lifted(), .zero)
        screen.removeFromParentNode()
        lip.removeFromParentNode()
        XCTAssertEqual(lifted(), .zero)
    }
    #endif

    func testNameFitDoesNotPullOccludedNamesThroughCornersOrOffScreen() throws {
        let fit = try XCTUnwrap(NameplateFit(x: 0, depth: 4, aspect: 1, verticalFOV: 90, width: 5))
        var probes = 0
        let open = fit.avoidingWall(contact: { _ in probes += 1; return nil },
                                   visible: { XCTFail("No obstruction"); return false },
                                   clear: { _ in XCTFail("No shift"); return false })
        XCTAssertEqual(open, 0)
        XCTAssertEqual(probes, 1)
        XCTAssertEqual(fit.avoidingWall(contact: { _ in 0.1 }, visible: { false },
                                        clear: { _ in XCTFail("Hidden head"); return true }), 0)
        XCTAssertEqual(fit.avoidingWall(contact: { _ in 0.1 }, visible: { true }, clear: { _ in false }), 0)
        XCTAssertEqual(fit.avoidingWall(contact: { _ in -0.1 }, visible: { true }, clear: { $0 < 0 }),
                       -0.89, accuracy: 0.001)
        let edge = try XCTUnwrap(NameplateFit(x: -3, depth: 4, aspect: 1, verticalFOV: 90, width: 5))
        XCTAssertEqual(edge.avoidingWall(contact: { _ in 0.3 }, visible: { true }, clear: { _ in true }), 0)
        let wide = try XCTUnwrap(NameplateFit(x: 0, depth: 4, aspect: 1, verticalFOV: 90, width: 24))
        XCTAssertEqual(wide.avoidingWall(contact: { _ in XCTFail("Wide label"); return nil },
                                        visible: { true }, clear: { _ in true }), 0)
    }

    func testOutsideBumperCatchesShortWallDuringTightTurnInBothGears() throws {
        for pedal in [1.0, -1.0] {
            for side in [1.0, -1.0] {
                let turn = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal, steer: side, speed: 5))
                func wall(endingAt x: Double) -> Double? {
                    turn.wallGap { a, b in
                        guard a.y != b.y else { return nil }
                        let t = (3.25 * pedal - a.y) / (b.y - a.y)
                        let lateral = (a.x + t * (b.x - a.x)) * side
                        return (-1.20 ... x).contains(lateral) ? t : nil
                    }
                }
                // At 3.25 m the 98% corner sweeps x = -0.429 m. The former
                // single chord crossed at -0.149 m and missed the end.
                XCTAssertEqual(try XCTUnwrap(wall(endingAt: -0.30)), 1.234, accuracy: 0.06)
                XCTAssertNil(wall(endingAt: -0.55))
                var rays = 0
                XCTAssertNil(turn.wallGap { _, _ in rays += 1; return nil })
                XCTAssertLessThanOrEqual(rays, 10)
            }
        }
    }

    func testTurningTailFindsShortSideWallInBothGears() throws {
        for pedal in [1.0, -1.0] {
            for side in [1.0, -1.0] {
                let car = roadCar(1, 0, 0)
                let turn = try XCTUnwrap(RoadPath(car, pedal: pedal, steer: side, speed: 5))
                let straight = try XCTUnwrap(RoadPath(car, pedal: pedal, speed: 5))
                func wall(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double? {
                    guard a.x != b.x else { return nil }
                    let t = (-1.01 * side - a.x) / (b.x - a.x)
                    let y = (a.y + t * (b.y - a.y)) * pedal
                    return (-1.40 ... -0.80).contains(y) ? t : nil
                }
                XCTAssertNil(straight.wallGap(hit: wall))
                let gap = try XCTUnwrap(turn.wallGap(hit: wall))
                XCTAssertEqual(gap, 0.64, accuracy: 0.06)
                XCTAssertLessThan(abs(turn.limitedPedal(pedal, gap: gap)), 0.2)
                var probes = 0
                XCTAssertNil(turn.wallGap { _, _ in probes += 1; return nil })
                XCTAssertLessThanOrEqual(probes, 10)
            }
        }
    }

    func testSightLinesVisitBoundaryPlacementsOnceAndRejectOversizedQueries() {
        var cells = FloorCells()
        cells.add(0, low: SIMD3(-9, -9, 0), high: SIMD3(9, 8, 1))
        cells.add(1, low: SIMD3(8, 8, 0), high: SIMD3(10, 10, 1))
        cells.add(2, low: SIMD3(-500, -500, 0), high: SIMD3(500, 500, 1))
        cells.add(3, low: SIMD3(16, 16, 0), high: SIMD3(18, 18, 1))
        var visited = [Int]()
        let low = SIMD3<Float>(-1, -1, 0)
        let high = SIMD3<Float>(8, 8, 1)
        XCTAssertEqual(cells.blocked(low: low, high: high) { visited.append($0); return false }, false)
        XCTAssertEqual(visited.sorted(), [0, 1, 2])
        XCTAssertEqual(cells.blocked(low: low, high: high) { $0 == 1 }, true)
        XCTAssertEqual(cells.blocked(low: low, high: low) { $0 == 2 }, true)
        XCTAssertNil(cells.blocked(low: low, high: SIMD3(200, 200, 1)) { _ in XCTFail(); return false })
        XCTAssertNil(cells.blocked(low: low, high: SIMD3(.nan, 0, 1)) { _ in XCTFail(); return false })
    }

    func testFloorCellsKeepOrderAndBoundaryHitsWithoutScanningWholeMap() {
        var grid = FloorCells()
        grid.add(0, low: .init(-9, -18, 0), high: .init(8, 0, 0))
        grid.add(1, low: .init(repeating: -.infinity), high: .init(repeating: .infinity))
        grid.add(2, low: .init(-8, -8, 0), high: .init(0, 0, 8))
        grid.add(3, low: .init(-5000, -5000, 0), high: .init(5000, 5000, 0))
        grid.add(4, low: .init(8, 0, 0), high: .init(8, 0, 1))
        for i in 5..<1005 {
            grid.add(i, low: .init(Float(i * 8), 0, 0), high: .init(Float(i * 8 + 5), 2, 1))
        }
        func list(_ x: Float, _ y: Float) -> [Int] {
            var ids: [Int] = []
            grid.visit(x: x, y: y) { ids.append($0) }
            return ids
        }
        XCTAssertEqual(list(-8.01, -8), [0,1,3])
        XCTAssertEqual(list(-8, -8), [0,1,2,3])
        XCTAssertEqual(list(-0.1, -0.01), [0,1,2,3])
        XCTAssertEqual(list(0, 0), [0,1,2,3])
        XCTAssertEqual(list(8, 0), [0,1,3,4])
        XCTAssertEqual(list(8000, 1), [1,3,1000])
        XCTAssertEqual(list(.nan, 0), [1,3])
    }

    #if canImport(SceneKit)
    func testIndexedFloorsKeepRotatedLongMeshesStackedRoadsAndEmptySpace() throws {
        let scene = SCNScene()
        let root = SCNNode()
        scene.rootNode.addChildNode(root)
        root.eulerAngles.x = -.pi / 2
        let points: [Float] = [-4,-3,-0.1, 4,-3,0.1, 0,3,0]
        let vertices = SCNGeometrySource(data: points.withUnsafeBytes { Data($0) }, semantic: .vertex,
                                         vectorCount: 3, usesFloatComponents: true, componentsPerVector: 3,
                                         bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let normals = SCNGeometrySource(normals: [SCNVector3](repeating: SCNVector3(0,0,1), count: 3))
        let triangle = SCNGeometryElement(indices: [Int32(0), 1, 2], primitiveType: .triangles)
        let mesh = SCNGeometry(sources: [vertices, normals], elements: [triangle])
        func place(_ x: Float, _ height: Float) {
            let item = SCNNode()
            item.simdPosition = SIMD3(x, 12, height)
            item.eulerAngles.z = .pi / 2
            let nested = SCNNode(geometry: mesh)
            nested.simdPosition = SIMD3(26, 0, 0)
            item.addChildNode(nested)
            root.addChildNode(item)
        }
        place(30, 2)
        place(30, 2.75)
        for i in 1...40 { place(30 + Float(i) * 8, 2) }
        SCNTransaction.flush()
        let floors = MapFloors(root)
        defer { withExtendedLifetime(scene) {} }
        for shift: Float in [0, -1800] {
            root.simdPosition = SIMD3(shift, 2, 1)
            SCNTransaction.flush()
            for center in [2.05, 2.80] {
                let a = floors.probe(x: 30.1, y: 38.5, center: center, reach: 1)
                let b = floors.probe(x: 30.1, y: 38.5, center: center, reach: 1, indexed: false)
                XCTAssertEqual(try XCTUnwrap(a.height), try XCTUnwrap(b.height), accuracy: 0.002)
                XCTAssertEqual(try XCTUnwrap(a.height), center - 0.0375, accuracy: 0.003)
                XCTAssertEqual(a.candidates, 2)
                XCTAssertLessThan(a.examined, 5)
                XCTAssertEqual(b.candidates, 42)
                XCTAssertEqual(b.examined, 42)
            }
        }
        let clear = floors.probe(x: 30, y: 12, center: 2, reach: 1)
        XCTAssertNil(clear.height)
        XCTAssertEqual(clear.candidates, 0)
        XCTAssertNil(floors.probe(x: 30, y: 38.5, center: 4, reach: 0.5).height)
    }
    #endif

    func testWallProbeUsesBumperTravelAndInvalidatesAfterSteering() throws {
        let car = roadCar(1, 0, 0)
        let straight = try XCTUnwrap(RoadPath(car, pedal: 1))
        let right = try XCTUnwrap(RoadPath(car, pedal: 1, steer: 1, speed: 5))
        let fast = try XCTUnwrap(RoadPath(car, pedal: 1, steer: 1, speed: 19))
        XCTAssertFalse(right.covers(fast))
        var probes = 0
        let wall = straight.wallGap { from, to in
            probes += 1
            return (6 - from.y) / (to.y - from.y)
        }
        XCTAssertEqual(try XCTUnwrap(wall), 4.1, accuracy: 0.001)
        XCTAssertLessThanOrEqual(probes, 3)
        let sideWall: (SIMD2<Double>, SIMD2<Double>) -> Double? = { from, to in
            guard from.x < 1.5, to.x >= 1.5 else { return nil }
            return (1.5 - from.x) / (to.x - from.x)
        }
        XCTAssertNil(straight.wallGap(hit: sideWall))
        XCTAssertLessThan(try XCTUnwrap(right.wallGap(hit: sideWall)), 3)
        probes = 0
        XCTAssertNil(fast.wallGap { _, _ in probes += 1; return nil })
        XCTAssertLessThanOrEqual(probes, 10)
    }

    func testStraightMapScanReusesOnlyCoveredRaysAndMatchesFreshContacts() throws {
        for pedal in [1.0, -1.0] {
            let initial = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal))
            let barrier = initial.horizon + (pedal > 0 ? 5.0 : 1.0)
            let stride = pedal > 0 ? 0.5 : 0.125
            var scan = RoadPath.WallScan()
            var open = RoadPath.WallScan()
            var rays = 0
            func wall(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double? {
                // Only the right corner of the bumper reaches this post.
                guard a.x > 0.8 else { return nil }
                let t = ((barrier + 1.9) * pedal - a.y) / (b.y - a.y)
                return (0...1).contains(t) ? t : nil
            }
            for index in 0..<100 {
                let distance = stride * Double(index)
                let path = try XCTUnwrap(RoadPath(roadCar(1, 0, pedal * distance), pedal: pedal))
                let expected = path.wallGap(hit: wall)
                let actual = scan.distance(path, hit: wall)
                if let expected {
                    XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 1e-7)
                } else {
                    XCTAssertNil(actual)
                }
                XCTAssertNil(open.distance(path) { _, _ in
                    rays += 1
                    return nil
                })
            }
            // The original 3 rays per step would have made 300 queries.
            XCTAssertEqual(rays, 18)
        }
    }

    func testStaticScanRefreshesOnLaneHeightHeadingSizeAndHorizonChanges() throws {
        var scan = RoadPath.WallScan()
        var rays = 0
        func probes(_ car: NearbyVehicle, _ pedal: Double = 1, interval: Double = 0.18,
                    steer: Double = 0, shape: RoadFootprint? = nil) throws -> Int {
            let path = try XCTUnwrap(RoadPath(car, pedal: pedal, sampleInterval: interval,
                                             steer: steer, footprint: shape))
            let before = rays
            XCTAssertNil(scan.distance(path) { _, _ in
                rays += 1
                return nil
            })
            return rays - before
        }
        let car = roadCar(1, 0, 0)
        XCTAssertEqual(try probes(car), 3)
        XCTAssertEqual(try probes(roadCar(1, 0, 2)), 0)
        // The original 45 m scan plus 8 m of lookahead covers 2 + 51 m
        // exactly. A second late reply needs the longer scan.
        XCTAssertEqual(try probes(roadCar(1, 0, 2), interval: 0.42), 0)
        XCTAssertEqual(try probes(roadCar(1, 0, 2), interval: 0.54), 3)
        XCTAssertEqual(try probes(roadCar(1, 0.01, 3)), 3)
        XCTAssertEqual(try probes(roadCar(1, 0.01, 3, z: 0.01)), 3)
        XCTAssertEqual(try probes(roadCar(1, 0.01, 3, z: 0.01, angle: 1)), 3)
        XCTAssertEqual(try probes(car), 3)
        XCTAssertEqual(try probes(roadCar(1, 0, -0.01)), 3)
        XCTAssertEqual(try probes(car, -1), 3)
        XCTAssertEqual(try probes(car), 3)
        let shape = try XCTUnwrap(RoadFootprint(minimum: SIMD2(-1, -2), maximum: SIMD2(1, 3)))
        XCTAssertEqual(try probes(car, shape: shape), 3)
        XCTAssertGreaterThan(try probes(car, steer: 1), 3)
        XCTAssertEqual(try probes(car, steer: 1), 0)
        XCTAssertGreaterThan(try probes(roadCar(1, 0, 0.1), steer: 1), 3)
        XCTAssertEqual(try probes(roadCar(2, 0, 0.1)), 3)
    }

    func testActorUsesTimeBetweenDistinctPositionsIndependentlyOfObserver() {
        let scene = SceneMotion(originMoved: true, reset: false, interval: 0.08)
        var track = ActorMotion()
        for t in [1.0, 1.08, 1.16] {
            track.observe(position: .zero, time: t, scene: scene, vehicle: false)
        }
        let target = SIMD3<Float>(0.72, 0, 0)
        track.observe(position: target, time: 1.24, scene: scene, vehicle: false)
        XCTAssertEqual(track.duration, 0.24, accuracy: 0.00001)
        XCTAssertEqual(scene.mapDuration, 0.08)
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: true, now: 1)
        _ = gait.update(x: 0.72, y: 0, reset: false, travelTime: track.duration, now: 1.24)
        XCTAssertEqual(gait.duration, track.duration)
        track.observe(position: SIMD3(1, 0, 0), time: 7, scene: scene, vehicle: false)
        XCTAssertEqual(track.duration, 0.08)
        track.observe(position: SIMD3(70, 0, 0), time: 7.24, scene: scene, vehicle: false)
        XCTAssertTrue(track.jumped)
        XCTAssertEqual(track.duration, 0)
    }

    func testStepHeightDoesNotRestartRemoteTravelOrChangeTheNextStride() {
        let scene = SceneMotion(originMoved: true, reset: false, interval: 0.08)
        for vehicle in [false, true] {
            var actor = ActorMotion()
            let speed: Float = vehicle ? 12 : 3
            actor.observe(position: .zero, time: 0, scene: scene, vehicle: vehicle)
            let first = SIMD3<Float>(speed * 0.30, 0, 0)
            actor.observe(position: first, time: 0.30, scene: scene, vehicle: vehicle)
            var control = actor
            let step = SIMD3<Float>(first.x, 0.12, 0)
            XCTAssertTrue(actor.observe(position: step, time: 0.35, scene: scene, vehicle: vehicle))
            XCTAssertEqual(actor.duration, 0.25, accuracy: 1e-6)
            XCTAssertEqual(actor.position, step)
            let next = SIMD3<Float>(speed * 0.40, 0.12, 0)
            actor.observe(position: next, time: 0.40, scene: scene, vehicle: vehicle)
            control.observe(position: next, time: 0.40, scene: scene, vehicle: vehicle)
            XCTAssertEqual(actor.duration, control.duration, accuracy: 1e-6)
            XCTAssertEqual(actor.duration, 0.28, accuracy: 1e-6)
            actor.observe(position: SIMD3(next.x, 0.24, 0), time: 0.72, scene: scene, vehicle: vehicle)
            XCTAssertEqual(actor.duration, 0.08, accuracy: 1e-6)
            actor.observe(position: SIMD3(next.x, 32, 0), time: 0.75, scene: scene, vehicle: vehicle)
            XCTAssertTrue(actor.jumped)
            XCTAssertEqual(actor.duration, 0)
        }
    }

    func testHeightOnlyReplyKeepsCameraAndCarOnTheSameClock() {
        var clock = SceneCadence()
        var local = ActorMotion(), remote = ActorMotion(), opposing = ActorMotion()
        var previous: SIMD3<Double>?
        func packet(_ time: Double, north: Double, height: Double, reset: Bool = false) -> SceneMotion {
            let observer = SIMD3<Double>(0, north, height)
            let motion = clock.motion(from: previous, to: observer, at: time, riding: true, reset: reset)
            let point = SceneMotion.position(x: 0, y: north, z: height)
            local.observe(position: point, time: time, scene: motion, vehicle: true, localCar: true)
            remote.observe(position: point, time: time, scene: motion, vehicle: true)
            opposing.observe(position: SceneMotion.position(x: 4, y: -north, z: height),
                             time: time, scene: motion, vehicle: true)
            previous = observer
            XCTAssertEqual(local.duration, motion.mapDuration, accuracy: 1e-6)
            return motion
        }
        _ = packet(0, north: 0, height: 0, reset: true)
        _ = packet(0.10, north: 0, height: 0)
        _ = packet(0.20, north: 0, height: 0.02)
        XCTAssertEqual(clock.travelTime(at: 0.30), 0.30, accuracy: 1e-6)
        let travel = packet(0.30, north: 14, height: 0.02)
        XCTAssertFalse(remote.jumped)
        XCTAssertEqual(opposing.duration, 0.30, accuracy: 1e-6)
        XCTAssertEqual(remote.duration, 0.28, accuracy: 1e-6)
        XCTAssertEqual(travel.mapDuration, 0.28, accuracy: 1e-6)
        let vertical = packet(0.35, north: 14, height: 0.04)
        XCTAssertTrue(vertical.originMoved)
        XCTAssertEqual(vertical.mapDuration, 0.23, accuracy: 1e-6)
        XCTAssertEqual(opposing.duration, 0.25, accuracy: 1e-6)
        XCTAssertEqual(remote.duration, 0.23, accuracy: 1e-6)
        let same = packet(0.36, north: 14, height: 0.04)
        XCTAssertFalse(same.originMoved)
        let next = packet(0.38, north: 14, height: 0.05)
        XCTAssertEqual(next.mapDuration, 0.20, accuracy: 1e-6)
        _ = packet(0.40, north: 14, height: 0, reset: true)
        let released = packet(0.43, north: 14, height: 0.1)
        XCTAssertNil(released.remainingTravel)
    }

    func testConvoyKeepsGapThroughSlowRepliesWithoutBindingCrossTraffic() {
        for seconds in [0.30, 0.32, 0.40, 0.54] {
            var clock = SceneCadence()
            var other = ActorMotion()
            let start = SIMD3<Double>(1712, -1860, 12.6)
            let first = clock.motion(from: nil, to: start, at: 0, riding: true, reset: true)
            let peer = SceneMotion.position(x: start.x + 9, y: start.y, z: start.z)
            other.observe(position: peer, time: 0, scene: first, vehicle: true)
            let travel = seconds * 20
            let moving = clock.motion(from: start, to: start + SIMD3(travel, 0, 0),
                                      at: seconds, riding: true, reset: false)
            for dx: Float in [0, 0.05, -0.05] {
                var ahead = other
                let position = peer + SIMD3(Float(travel) + dx, 0, 0)
                ahead.observe(position: position, time: seconds, scene: moving, vehicle: true)
                XCTAssertEqual(ahead.duration, moving.mapDuration, accuracy: 1e-6)
                XCTAssertEqual(ahead.position, position)
                let shownGap = 9 + Double(position.x - peer.x) * 0.28 / ahead.duration - travel
                XCTAssertEqual(shownGap, 9 + Double(dx), accuracy: 0.001)
            }
            for delta in [SIMD3(Float(travel), 0, 1), SIMD3(0, 0, Float(travel)),
                          SIMD3(-Float(travel), 0, 0), SIMD3(Float(travel) + 1, 0, 0)] {
                var independent = other
                independent.observe(position: peer + delta, time: seconds, scene: moving, vehicle: true)
                XCTAssertEqual(independent.duration, min(0.32, seconds), accuracy: 1e-6)
            }
            var missed = other
            missed.observe(position: peer + SIMD3(Float(travel), 0, 0), time: seconds - 0.1,
                           scene: moving, vehicle: true)
            XCTAssertEqual(missed.duration, min(0.32, seconds - 0.1), accuracy: 1e-6)
        }
    }

    func testConvoyKeepsNineMetresThroughBurstAndHeightCorrection() throws {
        var clock = SceneCadence()
        var ahead = ActorMotion()
        var previous: SIMD3<Double>?
        for time in [0.0, 0.40, 0.80, 0.82, 0.84] {
            let x = min(time, 0.82) * 20
            let z = time > 0.82 ? 0.05 : 0.0
            let point = SIMD3(x, 0, z)
            let motion = clock.motion(from: previous, to: point, at: time, riding: true, reset: previous == nil)
            if time == 0.82 {
                XCTAssertEqual(try XCTUnwrap(motion.vehicleStep).elapsed, 0.02, accuracy: 1e-6)
                for delta: SIMD3<Float> in [SIMD3(0, 0, 0.4), SIMD3(0.6, 0, 0), SIMD3(-0.4, 0, 0)] {
                    var independent = ahead
                    independent.observe(position: ahead.position + delta, time: time, scene: motion, vehicle: true)
                    XCTAssertEqual(independent.duration, 0.3025, accuracy: 1e-6)
                }
                var walker = ahead
                walker.observe(position: ahead.position + SIMD3(0.4, 0, 0), time: time, scene: motion, vehicle: false)
                XCTAssertEqual(walker.duration, 0.3025, accuracy: 1e-6)
            }
            ahead.observe(position: SceneMotion.position(x: x + 9, y: 0, z: z),
                          time: time, scene: motion, vehicle: true)
            XCTAssertEqual(ahead.duration, motion.mapDuration, accuracy: 1e-6)
            if time >= 0.82 {
                XCTAssertEqual(motion.mapDuration, 1.10 - time, accuracy: 1e-6)
                let unfinished = (8.4 - 8 * 0.02 / 0.28) * motion.mapDuration / 0.28
                let gap = 9 - unfinished * (1 - motion.mapDuration / ahead.duration)
                XCTAssertEqual(gap, 9, accuracy: 1e-5)
            }
            previous = point
        }
        for t in [0.82, 0.81] {
            var stale = clock
            XCTAssertNil(stale.motion(from: previous, to: SIMD3(17, 0, 0), at: t,
                                      riding: true, reset: false).vehicleStep)
        }
    }

    func testConvoyKeepsSpacingThroughLateReplyWithoutRepeats() {
        var clock = SceneCadence()
        var peer = ActorMotion()
        var previous: SIMD3<Double>?
        for time in [0.0, 0.10, 0.20, 0.30, 0.40, 0.50, 0.60, 0.70, 0.80, 1.08, 1.18, 1.28] {
            let point = SIMD3(0, time * 20, 0)
            let motion = clock.motion(from: previous, to: point, at: time, riding: true, reset: time == 0)
            peer.observe(position: SceneMotion.position(x: 0, y: point.y + 9, z: 0),
                         time: time, scene: motion, vehicle: true)
            XCTAssertEqual(motion.mapDuration, peer.duration, accuracy: 1e-6)
            if time == 1.08 {
                // Nineteen hundredths into this 5.6 m translation the old
                // smoothed clock shortened a nine-metre interval to 7.21 m.
                let gap = 9 + 5.6 * 0.19 * (1 / peer.duration - 1 / motion.mapDuration)
                XCTAssertEqual(gap, 9, accuracy: 1e-5)
                XCTAssertEqual(motion.mapDuration, 0.28, accuracy: 1e-6)
            }
            previous = point
        }
    }

    func testConvoyKeepsSpacingWhenFreshPacketsFollowTwoRepeats() {
        var clock = SceneCadence()
        var local = ActorMotion(), peer = ActorMotion()
        var previous: SIMD3<Double>?
        func packet(_ time: Double, _ y: Double, reset: Bool = false) -> Double {
            let point = SIMD3(0, y, 0)
            let scene = clock.motion(from: previous, to: point, at: time, riding: true, reset: reset)
            local.observe(position: SceneMotion.position(x: 0, y: y, z: 0), time: time,
                          scene: scene, vehicle: true, localCar: true)
            peer.observe(position: SceneMotion.position(x: 0, y: y + 9, z: 0), time: time,
                         scene: scene, vehicle: true)
            previous = point
            XCTAssertEqual(local.duration, scene.mapDuration, accuracy: 1e-6)
            return scene.mapDuration
        }
        _ = packet(0, 0, reset: true)
        _ = packet(0.10, 0)
        _ = packet(0.20, 0)
        let first = packet(0.30, 6)
        let localStart = 6 * 0.10 / first
        let peerStart = 6 * 0.10 / peer.duration
        let next = packet(0.40, 8)
        XCTAssertEqual(next, 0.262, accuracy: 1e-6)
        let localTravel = localStart + (8 - localStart) * 0.10 / next
        let peerTravel = peerStart + (8 - peerStart) * 0.10 / peer.duration
        XCTAssertEqual(localTravel, peerTravel, accuracy: 1e-6)
        for tick in 5...10 { _ = packet(Double(tick) / 10, Double(tick * 2)) }
        XCTAssertLessThan(local.duration, 0.11)
        _ = packet(1.1, 20)
        _ = packet(1.2, 20)
        _ = packet(1.3, 26)
        XCTAssertLessThan(packet(1.4, 25), 0.12) // reverse
        XCTAssertEqual(packet(1.5, 80, reset: true), 0)
        XCTAssertLessThan(packet(1.6, 82), 0.20)
    }

    func testEarlyRemotePacketSharesRemainingTravelTimeWithStride() {
        let scene = SceneMotion(originMoved: true, reset: false, interval: 0.12)
        for vehicle in [false, true] {
            let speed: Float = vehicle ? 12 : 3
            var track = ActorMotion()
            func move(_ time: Double, _ x: Float, heading: Float = 0) {
                track.observe(position: SIMD3(x, 0, 0), time: time, scene: scene,
                              vehicle: vehicle, heading: heading)
            }
            move(0, 0)
            move(0.30, speed * 0.30)
            XCTAssertEqual(track.duration, 0.30, accuracy: 0.00001)
            move(0.35, speed * 0.30, heading: 0.1)
            move(0.40, speed * 0.40)
            XCTAssertEqual(track.duration, 0.28, accuracy: 0.00001)
            XCTAssertEqual(track.position.x, speed * 0.40, accuracy: 0.00001)
            let visibleSpeed = Double(speed) * 0.30 / track.duration
            XCTAssertLessThan(visibleSpeed, Double(speed) * 1.1)
            if !vehicle {
                var gait = WalkingPhase()
                _ = gait.update(x: 0, y: 0, reset: true, now: 0)
                _ = gait.update(x: 0.9, y: 0, reset: false, travelTime: 0.3, now: 0.3)
                let shown = gait.sample(fraction: 1.0 / 3)
                _ = gait.update(x: 1.2, y: 0, reset: false, travelTime: track.duration, now: 0.4)
                XCTAssertEqual(gait.duration, 0.28, accuracy: 0.00001)
                XCTAssertEqual(gait.sample(fraction: 0).phase, shown.phase, accuracy: 0.00001)
                XCTAssertEqual(gait.sample(fraction: 0).blend, shown.blend, accuracy: 0.00001)
            }
            for tick in 5...10 { move(Double(tick) / 10, speed * Float(tick) / 10) }
            XCTAssertLessThan(track.duration, 0.11)
            move(1.3, speed * 1.3)
            move(1.4, speed * 1.2)
            XCTAssertEqual(track.duration, 0.1, accuracy: 0.00001)
            move(1.7, speed * 0.9)
            move(1.8, speed * 0.9, heading: 0.2)
            move(1.9, speed * 0.9)
            move(2.0, speed * 0.6)
            XCTAssertEqual(track.duration, 0.30, accuracy: 0.00001)
            move(2.1, 80)
            XCTAssertEqual(track.duration, 0)
            move(2.2, 81)
            XCTAssertEqual(track.duration, 0.1, accuracy: 0.00001)
        }
    }

    func testVehicleIgnoresDuplicatePositionsButTracksLocalMapInDriverSeat() {
        var track = ActorMotion()
        let scene = SceneMotion(originMoved: true, reset: false, interval: 0.1, riding: true)
        for t in [0.0, 0.1, 0.2] {
            track.observe(position: .zero, time: t, scene: scene, vehicle: true)
        }
        track.observe(position: SIMD3(14, 0, 0), time: 0.3, scene: scene, vehicle: true)
        XCTAssertFalse(track.jumped)
        XCTAssertEqual(track.duration, 0.3, accuracy: 0.00001)
        track.observe(position: SIMD3(17, 0, 0), time: 0.55, scene: scene, vehicle: true, localCar: true)
        XCTAssertEqual(track.duration, scene.mapDuration)
        track.observe(position: SIMD3(18, 0, 0), time: 0.7,
                      scene: SceneMotion(originMoved: true, reset: true), vehicle: true)
        XCTAssertEqual(track.duration, 0)
    }

    func testParkedCarsSkipUnchangedPosesButUpdateHeadingHeightAndTiming() {
        var track = ActorMotion()
        let moving = SceneMotion(originMoved: true, reset: false, interval: 0.16, riding: true)
        func update(_ time: Double, _ height: Float, _ yaw: Float, reset: Bool = false) -> Bool {
            let scene = reset ? SceneMotion(originMoved: false, reset: true) : moving
            return track.observe(position: SIMD3(0, height, 0), time: time, scene: scene,
                                 vehicle: true, localCar: true, heading: yaw)
        }
        XCTAssertTrue(update(0, 0, 0))
        XCTAssertFalse(update(0.1, 0, 0))
        XCTAssertEqual(track.duration, moving.mapDuration)
        XCTAssertTrue(update(0.2, 0, 1))
        XCTAssertTrue(update(0.3, 0.5, 1))
        XCTAssertFalse(update(0.4, 0.5, 1))
        XCTAssertTrue(update(0.5, 0.5, 1, reset: true))
        XCTAssertEqual(track.duration, 0)
        track = ActorMotion() // Despawn followed by reuse of the ID.
        XCTAssertTrue(update(0.6, 0.5, 1))
    }

    func testOnlyMovingCarNeedsRepeatedTransformsInFullStream() {
        var cars = Array(repeating: ActorMotion(), count: 48)
        let scene = SceneMotion(originMoved: true, reset: false, interval: 0.1)
        var changes = 0
        for tick in 0..<100 {
            for id in cars.indices {
                let position = SIMD3<Float>(Float(id), 0, id == 0 ? Float(tick) : 0)
                if cars[id].observe(position: position, time: Double(tick) / 10, scene: scene,
                                    vehicle: true, heading: 0) { changes += 1 }
            }
        }
        XCTAssertEqual(changes, 48 + 99)
    }

    func testVisibleWalkersHavePriorityOverHiddenPassengerSkins() throws {
        let passengers = (1...7).map {
            #"{"id":\#($0),"name":"P","x":2,"y":0,"vehicleID":9,"skin":\#($0)}"#
        }.joined(separator: ",")
        let json = #"""
        {"nick":"Me","x":0,"y":0,"z":0,"skin":10,"spawned":true,"sequence":0,"messages":[],
         "vehicles":[{"id":9,"model":431,"x":2,"y":0,"z":0,"angle":0}],
         "nearby":[\#(passengers),{"id":8,"name":"A","x":9,"y":0,"skin":8},
                   {"id":9,"name":"B","x":14,"y":0,"skin":9,"vehicleID":11}]}
        """#
        let stream = WorldStream(try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)))
        XCTAssertEqual(stream.peers.count, 9)
        XCTAssertEqual(stream.markerCount, 9)
        XCTAssertEqual(stream.models.count, 9)
        for id in [8, 9, 10] { XCTAssertTrue(stream.models.contains(.pedestrian(id))) }
        XCTAssertTrue(stream.models.contains(.vehicle(431)))
    }

    func testMeasuredFramesExcludePausesStillnessAndSeatChanges() throws {
        var meter = MotionFrames()
        func sample(_ x: Float, _ vehicle: Int?, _ t: Double, _ count: Int) {
            for _ in 0..<count { meter.rendered() }
            meter.observe(point: SIMD3(x, 0, 0), vehicle: vehicle, at: t)
        }
        sample(0, nil, 0, 0)
        sample(1, nil, 0.5, 30)
        XCTAssertNil(meter.walking.rate)
        sample(1, nil, 1, 120)
        sample(2, nil, 1.5, 28)
        XCTAssertEqual(try XCTUnwrap(meter.walking.rate), 58)
        sample(3, 5, 2, 70)
        sample(5, 5, 2.5, 15)
        sample(7, 5, 3, 15)
        sample(100, 5, 3.5, 300)
        meter.pause()
        sample(101, 5, 4, 20)
        sample(102, 5, 8, 80)
        XCTAssertEqual(try XCTUnwrap(meter.riding.rate), 30)
        XCTAssertEqual(meter.riding.seconds, 1)
    }

    private func trafficWorld(_ x: Double, walker: Double = -1.75, model: Int = 420,
                              occupied: Bool = true, seated: Bool = false,
                              world: Int = 0, observerY: Double = 0, carY: Double = 5.5) throws -> WorldSnapshot {
        let json = #"""
        {"nick":"Driver_Test","x":0,"y":\#(observerY),"z":0,"spawned":true,"sequence":5,"messages":[],
         "virtualWorld":\#(world),"interior":0,
         "drive":{"vehicleID":1,"seat":0,"canControl":true,"canEnter":false},
         "vehicles":[{"id":1,"model":420,"x":0,"y":\#(observerY),"z":0,"angle":0,"occupied":true},
                     {"id":2,"model":\#(model),"x":\#(x),"y":\#(carY),"z":0,"angle":90,"occupied":\#(occupied)}],
         "nearby":[{"id":42,"name":"Walker","x":\#(walker),"y":5,"z":0,"vehicleID":\#(seated ? "2" : "null")}]}
        """#
        return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
    }

    func testMissingDriverCarReleasesOnceAndResetsTrafficWithoutChangingSeat() throws {
        let visible = try trafficWorld(6)
        let context = MovementContext(visible)
        let fleet = (2...49).map { id in
            #"{"id":\#(id),"model":420,"x":\#(id),"y":5,"z":0,"angle":0}"#
        }.joined(separator: ",")
        let json = #"""
        {"nick":"Driver_Test","x":0,"y":0,"z":0,"spawned":true,"sequence":6,"messages":[],
         "virtualWorld":0,"interior":0,"drive":{"vehicleID":1,"seat":0,"canControl":true,"canEnter":false},
         "vehicles":[\#(fleet)],"nearby":[{"id":42,"name":"Walker","x":0,"y":5,"z":0,"vehicleID":1}]}
        """#
        let missing = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        let stream = WorldStream(missing)
        XCTAssertEqual(stream.cars.count, 48)
        XCTAssertTrue(stream.waitingForVehicle)
        XCTAssertNil(stream.currentCar)
        XCTAssertTrue(stream.companions.isEmpty)
        XCTAssertEqual(context, MovementContext(missing))
        XCTAssertTrue(WorldAction.exit.available(in: missing))
        XCTAssertEqual(missing.pollInterval, 0.25)

        var release = MovementRelease()
        var input = DriveInput()
        input.set(.gas, pressed: true)
        input.set(.right, pressed: true)
        input.stopIfMissing(WorldStream(visible), source: context, release: &release)
        XCTAssertEqual(input.steering, 1)
        input.stopIfMissing(stream, source: context, release: &release)
        XCTAssertNil(input.packet(playing: true))
        XCTAssertNil(release.take(in: missing, busy: true, needsRefresh: false))
        XCTAssertEqual(release.take(in: missing, busy: false, needsRefresh: false), .drive)
        input.stopIfMissing(stream, source: context, release: &release)
        input.stopIfMissing(WorldStream(visible), source: context, release: &release)
        XCTAssertFalse(release.pending)
        XCTAssertNil(input.packet(playing: true))
        input.set(.gas, pressed: true)
        XCTAssertEqual(input.throttle, 1)
        XCTAssertEqual(input.steering, 0)

        var traffic = RoadTraffic()
        let earlier = try trafficWorld(8)
        traffic.observe(earlier, stream: WorldStream(earlier), at: 1)
        traffic.observe(visible, stream: WorldStream(visible), at: 1.2)
        XCTAssertTrue(traffic.hasMotion(at: 1.25))
        traffic.observe(missing, stream: stream, at: 1.3)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(earlier, stream: WorldStream(earlier), at: 1.4)
        XCTAssertFalse(traffic.hasMotion)
        XCTAssertFalse(WorldStream(try snapshot(car: 1, seat: 1)).waitingForVehicle)
        let legacy = json.replacingOccurrences(of: "\"drive\"", with: "\"testDrive\"")
        let stick = try JSONDecoder().decode(WorldSnapshot.self, from: Data(legacy.utf8))
        XCTAssertEqual(MovementContext(stick).mode, .stick)
        XCTAssertFalse(WorldStream(stick).waitingForVehicle)
    }

    func testQuickReplyKeepsBothCrossingPredictionsWithoutExtendingThem() throws {
        var traffic = RoadTraffic()
        let old = try trafficWorld(8.4, walker: -2.35)
        let middle = try trafficWorld(6)
        traffic.observe(old, stream: WorldStream(old), at: 1)
        traffic.observe(middle, stream: WorldStream(middle), at: 1.2)
        let tick = try trafficWorld(5.76, walker: -1.69)
        let stream = WorldStream(tick)
        traffic.observe(tick, stream: stream, at: 1.22)
        let car = try XCTUnwrap(stream.cars.first { $0.id == 2 })
        let walker = tick.nearby[0]
        let path = try XCTUnwrap(RoadPath(try XCTUnwrap(stream.currentCar), pedal: 1, speed: 10,
                                          movingTraffic: traffic.hasMotion))
        let road = traffic.velocity(of: car, at: 1.23)
        let foot = traffic.velocity(of: walker, at: 1.23)
        XCTAssertEqual(road.x, -12, accuracy: 1e-6)
        XCTAssertEqual(foot.x, 3, accuracy: 1e-6)
        XCTAssertNil(path.gap(to: car))
        XCTAssertNil(path.gap(to: walker))
        let gap = try XCTUnwrap(path.gap(to: car, velocity: road))
        XCTAssertLessThan(path.limitedPedal(1, gap: gap), 0.5)
        XCTAssertNotNil(path.gap(to: walker, velocity: foot))
        var stopped = traffic
        stopped.observe(tick, stream: stream, at: 1.28)
        XCTAssertTrue(stopped.hasMotion(at: 1.47))
        XCTAssertFalse(stopped.hasMotion(at: 1.49))
        let next = try trafficWorld(4.8, walker: -1.45)
        traffic.observe(next, stream: WorldStream(next), at: 1.30)
        XCTAssertEqual(traffic.velocity(of: car, at: 1.31).x, -12, accuracy: 1e-6)
        XCTAssertEqual(traffic.velocity(of: walker, at: 1.31).x, 3, accuracy: 1e-6)
    }

    func testShortTrafficSamplesAccumulateButRejectTurnsAndReusedSeats() throws {
        var traffic = RoadTraffic()
        let start = try trafficWorld(6)
        let one = try trafficWorld(5.76, walker: -1.69)
        let two = try trafficWorld(5.52, walker: -1.63)
        traffic.observe(start, stream: WorldStream(start), at: 1.2)
        traffic.observe(one, stream: WorldStream(one), at: 1.22)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(two, stream: WorldStream(two), at: 1.24)
        let car = try XCTUnwrap(two.vehicles?.last)
        XCTAssertEqual(traffic.velocity(of: car, at: 1.25).x, -12, accuracy: 1e-6)
        XCTAssertEqual(traffic.velocity(of: two.nearby[0], at: 1.25).x, 3, accuracy: 1e-6)
        for invalid in [one, try trafficWorld(3, walker: -1), try trafficWorld(5.28, model: 431, seated: true),
                        try trafficWorld(5.49, seated: true, carY: 5.75)] {
            var changed = traffic
            changed.observe(invalid, stream: WorldStream(invalid), at: 1.26)
            XCTAssertFalse(changed.hasMotion)
        }
        let left = try trafficWorld(5.28, seated: true, carY: 5.73)
        let right = try trafficWorld(5.04, seated: true)
        traffic.observe(left, stream: WorldStream(left), at: 1.26)
        XCTAssertTrue(traffic.hasMotion)
        traffic.observe(right, stream: WorldStream(right), at: 1.28)
        XCTAssertFalse(traffic.hasMotion)
    }

    func testParkedFleetDoesNotKeepPredictionsFromEarlierOccupants() throws {
        let parked = (2...48).map { id in
            #"{"id":\#(id),"model":420,"x":\#(id),"y":0,"z":0,"angle":0,"occupied":false}"#
        }.joined(separator: ",")
        let json = #"""
        {"nick":"Driver_Test","x":0,"y":0,"z":0,"spawned":true,"sequence":5,"messages":[],"nearby":[],
         "virtualWorld":0,"interior":0,"drive":{"vehicleID":1,"seat":0,"canControl":true,"canEnter":false},
         "vehicles":[{"id":1,"model":420,"x":0,"y":0,"z":0,"angle":0,"occupied":true},\#(parked)]}
        """#
        let empty = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        let fleet = WorldStream(empty)
        XCTAssertEqual(fleet.cars.count, 48)
        var traffic = RoadTraffic()
        for i in 0..<100 {
            traffic.observe(empty, stream: fleet, at: Double(i) * 0.1)
            XCTAssertFalse(traffic.hasMotion)
        }
        let a = try trafficWorld(6), b = try trafficWorld(5, walker: -1.5)
        traffic.observe(a, stream: WorldStream(a), at: 10)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(b, stream: WorldStream(b), at: 10.1)
        XCTAssertTrue(traffic.hasMotion)
        traffic.observe(empty, stream: fleet, at: 10.12)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(a, stream: WorldStream(a), at: 10.2)
        XCTAssertFalse(traffic.hasMotion)
    }

    func testPredictionWindowEndsOnlyAfterLastMovingPeerExpires() throws {
        var traffic = RoadTraffic()
        for (time, x, walker) in [(0.0, 8.0, -2.0), (0.1, 7.0, -2.0), (0.2, 6.0, -1.5)] {
            let world = try trafficWorld(x, walker: walker)
            traffic.observe(world, stream: WorldStream(world), at: time)
        }
        let last = try trafficWorld(6, walker: -1.5)
        let car = try XCTUnwrap(last.vehicles?.last)
        let peer = try XCTUnwrap(last.nearby.first)
        XCTAssertTrue(traffic.hasMotion(at: 0.4))
        XCTAssertEqual(traffic.velocity(of: car, at: 0.4), .zero)
        XCTAssertEqual(traffic.velocity(of: peer, at: 0.4).x, 2.5, accuracy: 1e-6)
        XCTAssertFalse(traffic.hasMotion(at: 0.49))
        XCTAssertEqual(traffic.velocity(of: peer, at: 0.49), .zero)
    }

    func testFirstMovementAfterDuplicatePollsStillPredictsBothCrossings() throws {
        var traffic = RoadTraffic()
        let old = try trafficWorld(9, walker: -2.5)
        for t in [1.0, 1.1, 1.2] {
            traffic.observe(old, stream: WorldStream(old), at: t)
            XCTAssertFalse(traffic.hasMotion)
        }
        let current = try trafficWorld(6)
        let stream = WorldStream(current)
        traffic.observe(current, stream: stream, at: 1.25)
        let path = try XCTUnwrap(RoadPath(try XCTUnwrap(stream.currentCar), pedal: 1, speed: 10,
                                          movingTraffic: traffic.hasMotion))
        let car = try XCTUnwrap(stream.cars.first { $0.id == 2 })
        let walker = current.nearby[0]
        let road = traffic.velocity(of: car, at: 1.26)
        let foot = traffic.velocity(of: walker, at: 1.26)
        XCTAssertEqual(road.x, -12, accuracy: 1e-6)
        XCTAssertEqual(foot.x, 3, accuracy: 1e-6)
        XCTAssertNil(path.gap(to: car))
        XCTAssertNil(path.gap(to: walker))
        XCTAssertNotNil(path.gap(to: car, velocity: road))
        XCTAssertNotNil(path.gap(to: walker, velocity: foot))
        // A stopped actor must not stay tied to a stale observation.
        for t in [1.5, 1.65] {
            traffic.observe(current, stream: stream, at: t)
        }
        XCTAssertFalse(traffic.hasMotion)
        let next = try trafficWorld(5)
        traffic.observe(next, stream: WorldStream(next), at: 1.75)
        let other = try XCTUnwrap(next.vehicles?.last)
        XCTAssertEqual(traffic.velocity(of: other, at: 1.76).x, -10, accuracy: 1e-6)
    }

    func testDriveSpeedRetainsInitialAndExpiredBaselinesWithoutGhostMotion() throws {
        var meter = RoadSpeed()
        for t in [0.0, 0.1, 0.2] {
            meter.observe(roadCar(1, 0, 0), at: t)
            XCTAssertNil(meter.rollingSpeed)
        }
        meter.observe(roadCar(1, 0, 5), at: 0.25)
        XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), 20, accuracy: 1e-6)
        for t in [0.45, 0.55] {
            meter.observe(roadCar(1, 0, 5), at: t)
            XCTAssertNil(meter.rollingSpeed)
        }
        meter.observe(roadCar(1, 0, 13), at: 0.65)
        XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), 20, accuracy: 1e-6)
    }

    func testCrossingTrafficUsesWorldVelocityAndTimeOfImpact() throws {
        var traffic = RoadTraffic()
        let old = try trafficWorld(8.4, walker: -2.35, observerY: -2)
        let world = try trafficWorld(6)
        let stream = WorldStream(world)
        traffic.observe(old, stream: WorldStream(old), at: 1)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(world, stream: stream, at: 1.2)
        let car = try XCTUnwrap(stream.cars.first { $0.id == 2 })
        let speed = traffic.velocity(of: car, at: 1.28)
        XCTAssertEqual(speed.x, -12, accuracy: 0.001)
        XCTAssertEqual(speed.y, 0)
        let walker = world.nearby[0]
        let foot = traffic.velocity(of: walker, at: 1.28)
        XCTAssertEqual(foot.x, 3, accuracy: 0.001)
        XCTAssertEqual(foot.y, 0)

        let path = try XCTUnwrap(RoadPath(try XCTUnwrap(stream.currentCar), pedal: 1, speed: 10))
        XCTAssertNil(path.gap(to: car))
        let hit = try XCTUnwrap(path.gap(to: car, velocity: speed))
        XCTAssertEqual(hit, 2.92, accuracy: 0.09)
        XCTAssertLessThan(path.limitedPedal(1, gap: hit), 0.5)
        XCTAssertNil(path.gap(to: roadCar(2, 6, 14, angle: 90), velocity: speed))
        XCTAssertNil(path.gap(to: car, velocity: -speed))
        XCTAssertNil(path.gap(to: walker))
        XCTAssertNotNil(path.gap(to: walker, velocity: foot))
        XCTAssertNil(path.gap(to: walker, velocity: -foot))
        XCTAssertEqual(traffic.velocity(of: car, at: 1.60), .zero)
    }

    func testCrossingSedanClearsLaneAfterForecastBeforeEarliestArrival() throws {
        let own = roadCar(1, 0, 0)
        let path = try XCTUnwrap(RoadPath(own, pedal: 1, sampleInterval: 0.25, speed: 15))
        for sign in [-1.0, 1.0] {
            let velocity = SIMD2<Double>(-12 * sign, 0)
            let clear = roadCar(2, 7 * sign, 19, angle: 90)
            let near = roadCar(2, 7 * sign, 12, angle: 90)
            XCTAssertNil(path.gap(to: clear, velocity: velocity))
            let contact = try XCTUnwrap(path.gap(to: near, velocity: velocity))
            XCTAssertLessThan(path.limitedPedal(1, gap: contact), 1)
            // Grazing at the edge of the forecast must remain a contact.
            let grazing = roadCar(2, 7 * sign, 17.1, angle: 90)
            XCTAssertNotNil(path.gap(to: grazing, velocity: velocity))
            // A vehicle entering the lane is not an outward crossing.
            let entering = roadCar(2, 10 * sign, 19, angle: 90)
            XCTAssertNotNil(path.gap(to: entering, velocity: velocity))
        }
        let lead = roadCar(2, 0, 15)
        XCTAssertNotNil(path.gap(to: lead, velocity: SIMD2(0, 8)))
        XCTAssertNotNil(path.gap(to: lead))
    }

    func testOvertakeCanCutInFromBehindOnEitherSide() throws {
        for pedal in [1.0, -1.0] {
            let path = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: pedal, speed: 5))
            for side in [-1.0, 1.0] {
                let yaw = (pedal > 0 ? 45.0 : 135.0) * side
                let other = roadCar(2, 6 * side, -pedal, angle: yaw)
                let velocity = SIMD2(-10 * side, 10 * pedal)
                // First contact at ~0.312 s. In reverse our speed is capped
                // at 5 m/s, while forward travel includes acceleration.
                let gap = try XCTUnwrap(path.gap(to: other, velocity: velocity))
                XCTAssertEqual(gap, pedal > 0 ? 1.86 : 1.56, accuracy: 0.03)
                XCTAssertLessThan(abs(path.limitedPedal(pedal, gap: gap)), 1)
                XCTAssertNil(path.gap(to: other))
                XCTAssertNil(path.gap(to: other, velocity: -velocity))
                XCTAssertNil(path.gap(to: other, velocity: SIMD2(-10 * side, 2 * pedal)))
                XCTAssertNil(path.gap(to: roadCar(2, 6 * side, -pedal, z: 4, angle: yaw), velocity: velocity))
            }
            let closing = SIMD2(0.0, 15 * pedal)
            XCTAssertNil(path.gap(to: roadCar(2, 0, -6 * pedal), velocity: closing))
            XCTAssertNil(path.gap(to: roadCar(2, 0, -2 * pedal), velocity: closing))
            XCTAssertNil(path.gap(to: roadCar(2, 5, -pedal), velocity: closing))
        }
    }

    func testDiagonalOncomingTrafficCanReachLaneBeforeClearingSideways() throws {
        let own = roadCar(1, 0, 0)
        let forward = try XCTUnwrap(RoadPath(own, pedal: 1, sampleInterval: 0.25, speed: 20))
        let reverse = try XCTUnwrap(RoadPath(own, pedal: -1, sampleInterval: 0.25, speed: 5))
        // At 750 ms the other car is already 0.5 m past our centreline.
        // Projecting its sideways motion alone would incorrectly free the lane.
        for sign in [-1.0, 1.0] {
            let angle = atan2(6.0, 18.0) * 180 / Double.pi * sign
            let front = roadCar(2, 4 * sign, 39.5, angle: 180 - angle)
            let back = roadCar(2, 4 * sign, -23, angle: angle)
            let hit = try XCTUnwrap(forward.gap(to: front, velocity: SIMD2(-6 * sign, -18)))
            let rear = try XCTUnwrap(reverse.gap(to: back, velocity: SIMD2(-6 * sign, 18)))
            XCTAssertLessThan(forward.limitedPedal(1, gap: hit), 1)
            XCTAssertGreaterThan(reverse.limitedPedal(-1, gap: rear), -1)
        }
    }

    func testDiagonalCornersCanMissWhenAxialProjectionsAlreadyOverlap() throws {
        let own = roadCar(1, 0, 0)
        let forward = try XCTUnwrap(RoadPath(own, pedal: 1, sampleInterval: 0.25, speed: 20))
        let reverse = try XCTUnwrap(RoadPath(own, pedal: -1, sampleInterval: 0.25, speed: 5))
        for sign in [-1.0, 1.0] {
            let angle = atan2(6.0, 18.0) * 180 / Double.pi * sign
            let front = roadCar(2, 4 * sign, 41.8, angle: 180 - angle)
            let back = roadCar(2, 3.5 * sign, -23.75, angle: angle)
            XCTAssertNil(forward.gap(to: front, velocity: SIMD2(-6 * sign, -18)))
            XCTAssertNil(reverse.gap(to: back, velocity: SIMD2(-6 * sign, 18)))
        }
    }

    func testReverseAndPedestrianClearanceOnStraight() throws {
        let own = roadCar(1, 0, 0)
        let reverse = try XCTUnwrap(RoadPath(own, pedal: -1, sampleInterval: 0.25, speed: 5))
        let velocity = SIMD2<Double>(-12, 0)
        XCTAssertNil(reverse.gap(to: roadCar(2, 7, -7.5, angle: 90), velocity: velocity))
        XCTAssertNotNil(reverse.gap(to: roadCar(2, 7, -6.5, angle: 90), velocity: velocity))
        let walker = NearbyPlayer(id: 5, name: "Peer", markerVisible: true, rgb: nil,
                                  x: 1.3, y: 20, z: 0, heading: nil, skin: 1, vehicleID: nil, seat: nil)
        let path = try XCTUnwrap(RoadPath(own, pedal: 1, speed: 15))
        XCTAssertNil(path.gap(to: walker, velocity: SIMD2(-3, 0)))
        XCTAssertNotNil(path.gap(to: walker, velocity: SIMD2(-1, 0)))
    }

    func testTrafficPredictionDropsOldOccupantsAndReusedIDs() throws {
        var traffic = RoadTraffic()
        func record(_ world: WorldSnapshot, _ time: Double) {
            traffic.observe(world, stream: WorldStream(world), at: time)
        }
        let base = try trafficWorld(8.4, walker: -2.35)
        let current = try trafficWorld(6)
        let car = try XCTUnwrap(current.vehicles?.last)
        record(base, 0)
        record(current, 0.2)
        record(current, 0.28)
        XCTAssertEqual(traffic.velocity(of: car, at: 0.29).x, -12, accuracy: 0.001)
        record(try trafficWorld(5, model: 431, seated: true), 0.4)
        XCTAssertFalse(traffic.hasMotion)
        record(try trafficWorld(4, occupied: false), 0.6)
        XCTAssertFalse(traffic.hasMotion)
        record(current, 0.8)
        XCTAssertFalse(traffic.hasMotion)
        record(try trafficWorld(5, walker: -2.35, world: 1), 1)
        XCTAssertFalse(traffic.hasMotion)
        record(current, 1.2)
        record(try trafficWorld(50, walker: 10), 1.4)
        XCTAssertFalse(traffic.hasMotion)
        record(current, 2.5)
        XCTAssertFalse(traffic.hasMotion)
        record(try trafficWorld(5, walker: -1.5), 2.7)
        XCTAssertTrue(traffic.hasMotion)
        traffic.observe(nil, stream: WorldStream(), at: 2.8)
        XCTAssertFalse(traffic.hasMotion)
        record(base, 2.9)
        XCTAssertFalse(traffic.hasMotion)
    }

    func testMovingTargetsRespectReverseTurnsAndVerticalSeparation() throws {
        let reverse = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: -1, speed: 5))
        let crossing = roadCar(3, 5, -5, angle: 90)
        let velocity = SIMD2<Double>(-8, 0)
        XCTAssertNil(reverse.gap(to: crossing))
        XCTAssertNotNil(reverse.gap(to: crossing, velocity: velocity))
        XCTAssertNil(reverse.gap(to: roadCar(3, 5, -5, z: 4, angle: 90), velocity: velocity))
        XCTAssertNil(reverse.gap(to: roadCar(3, 5, 5, angle: 90), velocity: velocity))
        let turn = try XCTUnwrap(RoadPath(roadCar(1, 0, 0), pedal: 1, steer: 1, speed: 5))
        let entering = roadCar(3, 6, 5, angle: 90)
        XCTAssertNotNil(turn.gap(to: entering, velocity: velocity))
        XCTAssertNil(turn.gap(to: entering, velocity: -velocity))
    }

    func testDuplicateTrafficUpdatesExpireWithoutMultiplyingVelocity() throws {
        var traffic = RoadTraffic()
        let a = try trafficWorld(6), b = try trafficWorld(5), c = try trafficWorld(2.5)
        traffic.observe(a, stream: WorldStream(a), at: 0)
        traffic.observe(b, stream: WorldStream(b), at: 0.1)
        traffic.observe(b, stream: WorldStream(b), at: 0.3)
        XCTAssertFalse(traffic.hasMotion)
        traffic.observe(c, stream: WorldStream(c), at: 0.35)
        let car = try XCTUnwrap(c.vehicles?.last)
        XCTAssertEqual(traffic.velocity(of: car, at: 0.36).x, -10, accuracy: 0.001)
    }

    func testDuplicateDuringActiveTravelKeepsLongFrameUntilConfirmedMovement() {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 7, at: 0)
        let point = SIMD3<Float>(2, 0, 0)
        meter.observe(point: point, vehicle: 7, at: 0.10)
        meter.animate(at: 0.10, duration: 0.175)
        meter.rendered(at: 0.115)
        meter.observe(point: point, vehicle: 7, at: 0.20)
        meter.rendered(at: 0.240)
        XCTAssertEqual(meter.riding.gaps, 0)
        var stopped = meter
        stopped.observe(point: point, vehicle: 7, at: 0.30)
        stopped.observe(point: point * 2, vehicle: 7, at: 0.40)
        XCTAssertEqual(stopped.riding.gaps, 0)
        meter.observe(point: point * 2, vehicle: 7, at: 0.30)
        XCTAssertEqual(meter.riding.gaps, 1)
        XCTAssertEqual(meter.riding.longGaps, 1)
        XCTAssertEqual(meter.riding.longest, 0.125, accuracy: 1e-6)
        XCTAssertEqual(meter.riding.seconds, 0.30, accuracy: 1e-6)
    }

    func testLongFrameCountsDiscardIdleIntervalsAndSeparateSeats() {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 8, at: 0)
        for t in [0.01, 0.04, 0.23, 0.39] { meter.rendered(at: t) }
        meter.observe(point: SIMD3(1, 0, 0), vehicle: 8, at: 0.4)
        XCTAssertEqual(meter.riding.gaps, 3)
        XCTAssertEqual(meter.riding.longGaps, 2)
        meter.rendered(at: 0.56)
        meter.observe(point: SIMD3(1, 0, 0), vehicle: 8, at: 0.6)
        meter.rendered(at: 0.62)
        meter.rendered(at: 0.78)
        meter.pause()
        meter.observe(point: .zero, vehicle: nil, at: 1)
        meter.rendered(at: 1.01)
        meter.rendered(at: 1.04)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: nil, at: 1.1)
        XCTAssertEqual(meter.walking.gaps, 1)
        XCTAssertEqual(meter.walking.longGaps, 0)
        XCTAssertEqual(meter.riding.gaps, 3)
        XCTAssertEqual(meter.riding.longGaps, 2)
    }

    func testFrameMeterExcludesMenuTimeAndTracksGapsDuringMotion() throws {
        var meter = MotionFrames()
        for i in 0..<12 {
            let time = Double(i)
            meter.pause()
            meter.observe(point: .zero, vehicle: nil, at: time, observedAt: time + 0.4)
            for draw in 1...6 {
                meter.rendered(at: time + 0.4 + Double(draw) / 60)
                // A gesture or model refresh with the same packet is not a new sample.
                meter.observe(point: .zero, vehicle: nil, at: time, observedAt: time + 0.48)
            }
            meter.observe(point: SIMD3(0, 0, 0.3), vehicle: nil, at: time + 0.5, observedAt: time + 0.5)
        }
        XCTAssertEqual(try XCTUnwrap(meter.walking.rate), 60, accuracy: 0.001)
        XCTAssertEqual(meter.walking.seconds, 1.2, accuracy: 0.001)
        XCTAssertEqual(meter.walking.longest, 1.0 / 60, accuracy: 0.00001)
        meter.pause()
        meter.observe(point: .zero, vehicle: 2, at: 14)
        meter.rendered(at: 14.01)
        meter.rendered(at: 14.11)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: 2, at: 14.15)
        XCTAssertEqual(meter.riding.longest, 0.10, accuracy: 0.00001)
        meter.rendered(at: 14.58)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: 2, at: 14.6)
        XCTAssertEqual(meter.riding.longest, 0.10, accuracy: 0.00001)
    }

    func testFrameUpdateSplitUsesOnlyTheMatchingRenderAndIgnoresPauses() throws {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 7, at: 1)
        meter.rendered(at: 1.010)
        meter.willUpdate(at: 1.071)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: 7, at: 1.075)
        meter.willRender(at: 1.081)
        meter.rendered(at: 1.089)
        meter.willUpdate(at: 1.090)
        meter.willRender(at: 1.140)
        meter.rendered(at: 1.145)
        meter.observe(point: SIMD3(0, 0, 2), vehicle: 7, at: 1.180)
        let peak = meter.riding.peak
        XCTAssertEqual(peak.length, 0.079, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(peak.beforeUpdate), 0.061, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(peak.updating), 0.010, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(peak.rendering), 0.008, accuracy: 1e-6)
        meter.willUpdate(at: 1.20)
        meter.pause()
        meter.observe(point: .zero, vehicle: nil, at: 2)
        meter.rendered(at: 2.01)
        meter.willUpdate(at: 2.00)
        meter.willRender(at: 2.05)
        meter.rendered(at: 2.08)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: nil, at: 2.15)
        XCTAssertNil(meter.walking.peak.updating)
        XCTAssertNil(meter.walking.peak.beforeUpdate)
        XCTAssertEqual(try XCTUnwrap(meter.walking.peak.beforeRender), 0.04, accuracy: 1e-6)
    }

    func testDrawingWindowBridgesPacketsButStopsOnIdlePauseAndTeleport() {
        var window = MotionRenderWindow()
        let move = SceneMotion(originMoved: true, reset: false, interval: 0.20, riding: true)
        let idle = SceneMotion(originMoved: false, reset: false, interval: 0.20, riding: true)
        let step = SceneMotion(originMoved: true, reset: false, interval: 0.10)
        let reset = SceneMotion(originMoved: true, reset: true)
        XCTAssertEqual(window.remaining(at: 0), 0)
        window.update(move, active: true, now: 1)
        window.update(idle, active: true, now: 1.16)
        window.update(nil, active: true, now: 1.20)
        XCTAssertEqual(window.remaining(at: 1.21), 0.07, accuracy: 1e-6)
        window.update(move, active: true, now: 1.22)
        XCTAssertEqual(window.remaining(at: 1.28), 0.22, accuracy: 1e-6)
        window.update(idle, active: true, now: 1.49)
        XCTAssertEqual(window.remaining(at: 1.51), 0)
        window.update(step, active: true, now: 2)
        XCTAssertEqual(window.remaining(at: 2), 0.18, accuracy: 1e-6)
        window.update(nil, active: false, now: 2.01)
        XCTAssertEqual(window.remaining(at: 2.01), 0)
        window.update(move, active: true, now: 3)
        window.update(reset, active: true, now: 3.01)
        XCTAssertEqual(window.remaining(at: 3.01), 0)
        window.update(move, active: true, now: .nan)
        XCTAssertEqual(window.remaining(at: 4), 0)
    }

    func testFrameWaitCountsOnlySceneWorkBeforeUpdateAcrossDraws() throws {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 2, at: 0)
        meter.beginScene(at: 0.01)
        meter.rendered(at: 0.03)
        meter.endScene(at: 0.04)
        meter.beginScene(at: 0.07)
        meter.willUpdate(at: 0.10)
        meter.willRender(at: 0.11)
        meter.rendered(at: 0.12)
        meter.endScene(at: 0.13)
        meter.observe(point: SIMD3(1, 0, 0), vehicle: 2, at: 0.15)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.applyingScene), 0.04, accuracy: 1e-6)
        meter.willUpdate(at: 0.27)
        meter.willRender(at: 0.28)
        meter.rendered(at: 0.29)
        meter.observe(point: SIMD3(2, 0, 0), vehicle: 2, at: 0.30)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.applyingScene), 0.01, accuracy: 1e-6)
        meter.beginScene(at: 0.31)
        meter.pause()
        meter.observe(point: .zero, vehicle: nil, at: 1)
        meter.rendered(at: 1.01)
        meter.willUpdate(at: 1.12)
        meter.willRender(at: 1.13)
        meter.rendered(at: 1.14)
        meter.observe(point: SIMD3(1, 0, 0), vehicle: nil, at: 1.15)
        XCTAssertEqual(try XCTUnwrap(meter.walking.peak.applyingScene), 0)
    }

    func testFrameWaitOverlapsOnlyScheduledMotionWithoutDoubleCounting() throws {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 7, at: 1)
        meter.animate(at: 1.01, duration: 0.06)
        meter.rendered(at: 1.03)
        // 40 ms remaining, 20 ms idle, then replacement after 30 ms.
        meter.observe(point: SIMD3(1, 0, 0), vehicle: 7, at: 1.09)
        meter.animate(at: 1.09, duration: 0.10)
        meter.animate(at: 1.12, duration: 0.02)
        meter.willUpdate(at: 1.16)
        meter.willRender(at: 1.17)
        meter.animate(at: 1.175, duration: 0.28)
        meter.rendered(at: 1.18)
        meter.observe(point: SIMD3(2, 0, 0), vehicle: 7, at: 1.20)
        XCTAssertEqual(meter.riding.intervals, 2)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.beforeUpdate), 0.13, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.interpolating), 0.09, accuracy: 1e-6)
        meter.pause()
        meter.observe(point: .zero, vehicle: nil, at: 1.21)
        meter.rendered(at: 1.22)
        meter.willUpdate(at: 1.32)
        meter.willRender(at: 1.33)
        meter.rendered(at: 1.34)
        meter.observe(point: SIMD3(1, 0, 0), vehicle: nil, at: 1.35)
        XCTAssertEqual(try XCTUnwrap(meter.walking.peak.interpolating), 0)
    }

    func testRenderPhasesBelongToTheSameMovingFrameAcrossSnapshots() throws {
        var meter = MotionFrames()
        meter.observe(point: .zero, vehicle: 7, at: 1)
        meter.rendered(at: 1.010)
        meter.willRender(at: 1.020)
        meter.rendered(at: 1.043)
        meter.willRender(at: 1.147)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: 7, at: 1.150)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: 7, at: 1.150)
        meter.rendered(at: 1.160)
        meter.willRender(at: 1.165)
        meter.rendered(at: 1.210)
        meter.observe(point: SIMD3(0, 0, 2), vehicle: 7, at: 1.250)
        XCTAssertEqual(meter.riding.longest, 0.117, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.beforeRender), 0.104, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(meter.riding.peak.rendering), 0.013, accuracy: 0.00001)
        XCTAssertEqual(meter.riding.frames, 4)
        // A still snapshot, switching seats and pausing cannot replace that peak.
        meter.willRender(at: 1.480)
        meter.rendered(at: 1.510)
        meter.observe(point: SIMD3(0, 0, 2), vehicle: 7, at: 1.550)
        meter.rendered(at: 1.600)
        meter.willRender(at: 1.880)
        meter.rendered(at: 1.910)
        meter.observe(point: SIMD3(0, 0, 4), vehicle: nil, at: 1.950)
        meter.willRender(at: 1.980)
        meter.pause()
        meter.observe(point: .zero, vehicle: nil, at: 5)
        meter.rendered(at: 5.010)
        meter.rendered(at: 5.100)
        meter.observe(point: SIMD3(0, 0, 1), vehicle: nil, at: 5.200)
        XCTAssertEqual(meter.riding.longest, 0.117, accuracy: 0.00001)
        XCTAssertEqual(meter.walking.longest, 0.09, accuracy: 0.00001)
        XCTAssertNil(meter.walking.peak.beforeRender)
        XCTAssertNil(meter.walking.peak.rendering)
    }

    func testQuickServerTickPreservesSpeedSteeringAndBrakingUntilNextSample() throws {
        for sign: Double in [-1, 1] {
            var baseline = RoadSpeed()
            baseline.observe(roadCar(7, 0, 0), at: 0)
            baseline.observe(roadCar(7, 0, 5 * sign), at: 0.25)
            for tick in [roadCar(7, 0, 5.4 * sign), roadCar(7, 0, 5 * sign, z: 0.02)] {
                var speed = baseline
                speed.observe(tick, at: 0.27)
                XCTAssertEqual(speed.sampleInterval, baseline.sampleInterval)
                XCTAssertEqual(try XCTUnwrap(speed.rollingSpeed), sign * 20, accuracy: 1e-6)
                var sweeps = 0
                let input = speed.constrained(tick, steer: 1, pedal: 0, movingTraffic: false, footprint: nil) { path in
                    sweeps += 1
                    XCTAssertEqual(path.car.y, tick.y)
                    return nil
                }
                XCTAssertEqual(sweeps, 1)
                XCTAssertEqual(input.steer, 0.65, accuracy: 1e-6)
                speed.observe(roadCar(7, 0, 7 * sign), at: 0.35)
                XCTAssertEqual(try XCTUnwrap(speed.rollingSpeed), sign * 20, accuracy: 1e-6)
            }
            for jump in [roadCar(7, 0, 15 * sign), roadCar(7, 0, 5 * sign, z: 5)] {
                var speed = baseline
                speed.observe(jump, at: 0.27)
                XCTAssertNil(speed.rollingSpeed)
            }
        }
    }

    func testRapidDriveAcknowledgementDoesNotResetBrakingOrInventSpeed() throws {
        for sign: Double in [-1, 1] {
            var speed = RoadSpeed()
            speed.observe(roadCar(7, 0, 0), at: 0)
            let first = roadCar(7, 0, sign * 5)
            speed.observe(first, at: 0.25)
            var control = speed
            speed.observe(first, at: 0.25)
            speed.observe(first, at: 0.27)
            XCTAssertEqual(speed.sampleInterval, control.sampleInterval)
            XCTAssertEqual(try XCTUnwrap(speed.rollingSpeed), sign * 20, accuracy: 1e-6)
            let next = roadCar(7, 0, sign * 7)
            control.observe(next, at: 0.35)
            speed.observe(next, at: 0.35)
            XCTAssertEqual(speed.rollingSpeed, control.rollingSpeed)
            XCTAssertEqual(speed.sampleInterval, control.sampleInterval)
            speed.observe(next, at: 0.34)
            XCTAssertNil(speed.metresPerSecond)
            speed = control
            speed.observe(roadCar(7, 0, sign * 7, model: 431), at: 0.36)
            XCTAssertNil(speed.metresPerSecond)
            speed = control
            speed.observe(next, at: 0.55)
            XCTAssertEqual(speed.metresPerSecond, 0)
        }
    }

    func testRepeatedDriveRepliesPreserveSteeringAndBumperCourseUntilStop() throws {
        var meter = RoadSpeed()
        meter.observe(roadCar(7, 0, 0), at: 0)
        for (time, y) in [(0.20, 4.0), (0.28, 4.0), (0.36, 4.0), (0.44, 8.8)] {
            let car = roadCar(7, 0, y)
            meter.observe(car, at: time)
            let speed = try XCTUnwrap(meter.metresPerSecond)
            XCTAssertEqual(speed, 20, accuracy: 0.0001)
            let steer = RoadPath.steering(1, speed: speed)
            XCTAssertEqual(steer, 0.65, accuracy: 0.0001)
            let path = try XCTUnwrap(RoadPath(car, pedal: 1, steer: steer, speed: speed))
            let gap = try XCTUnwrap(path.gap(to: roadCar(8, 2.25, y + 3)))
            XCTAssertTrue((3.9...4.5).contains(gap))
        }
        XCTAssertLessThan(meter.sampleInterval, 0.20)
        meter.observe(roadCar(7, 0, 8.8), at: 0.64)
        XCTAssertEqual(meter.metresPerSecond, 0)
        meter.observe(roadCar(7, 0, 8.8, z: 5), at: 0.72)
        XCTAssertNil(meter.metresPerSecond)
        meter.observe(roadCar(7, 0, 10.4, z: 5), at: 0.80)
        XCTAssertEqual(try XCTUnwrap(meter.metresPerSecond), 20, accuracy: 0.0001)
    }

    func testHeldPedalReleasesOnlyForConfirmedTurnWithClearBrakingEscape() throws {
        for side in [-1.0, 1.0] {
            for speed in [10.0, -5.0] {
                let pedal = speed > 0 ? 1.0 : -1.0
                let own = roadCar(7, 0, 0)
                var meter = RoadSpeed()
                meter.observe(roadCar(7, 0, -0.2 * speed), at: 0)
                meter.observe(own, at: 0.2)
                let peer = NearbyPlayer(id: 8, name: "Side", markerVisible: true, rgb: nil,
                                        x: side * (speed > 0 ? 1.6 : 1.3), y: speed > 0 ? 4 : -2.5,
                                        z: 0, heading: nil, skin: 1, vehicleID: nil, seat: nil)
                var passes = 0
                let escape = meter.constrained(own, steer: side, pedal: pedal, movingTraffic: true,
                                               footprint: nil) { path in
                    passes += 1
                    return path.gap(to: peer)
                }
                XCTAssertEqual(passes, 3)
                XCTAssertEqual(escape.pedal, 0)
                XCTAssertEqual(escape.steer, 0)
                let steer = RoadPath.steering(side, speed: abs(speed))
                let boxed = meter.constrained(own, steer: side, pedal: pedal, movingTraffic: true,
                                              footprint: nil) { _ in 0.1 }
                XCTAssertEqual(boxed.steer, steer)
                XCTAssertEqual(boxed.pedal, 0)
                passes = 0
                let late = meter.constrained(own, steer: side, pedal: pedal, movingTraffic: true,
                                             footprint: nil) { _ in
                    passes += 1
                    return passes == 1 ? 0.3 : nil
                }
                XCTAssertEqual(passes, 2)
                XCTAssertEqual(late.steer, steer)
                XCTAssertGreaterThan(abs(late.pedal), 0)
                passes = 0
                let far = meter.constrained(own, steer: side, pedal: pedal, movingTraffic: false,
                                            footprint: nil) { path in
                    passes += 1
                    return path.horizon >= 5 ? 5 : nil
                }
                XCTAssertEqual(passes, speed > 7.5 ? 2 : 1)
                XCTAssertEqual(far.steer, steer)
            }
        }
    }

    func testTurnWhileBrakingSweepsOldGearBeforeReversal() throws {
        for sign in [1.0, -1.0] {
            for speed in [10.0, -5.0] {
                var meter = RoadSpeed()
                let own = roadCar(7, 0, 0)
                meter.observe(roadCar(7, 0, -0.2 * speed), at: 0)
                meter.observe(own, at: 0.2)
                meter.observe(own, at: 0.28)
                XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), speed, accuracy: 0.0001)
                let peer = NearbyPlayer(id: 8, name: "Side", markerVisible: true, rgb: nil,
                                        x: sign * (speed > 0 ? 1.6 : 1.3), y: speed > 0 ? 4 : -2.5,
                                        z: 0, heading: nil, skin: 1, vehicleID: nil, seat: nil)
                for pedal in [0.0, speed > 0 ? -1.0 : 1.0] {
                    var passes = 0
                    let input = meter.constrained(own, steer: sign, pedal: pedal,
                                                  movingTraffic: true, footprint: nil) { path in
                        passes += 1
                        if passes <= 2 {
                            XCTAssertEqual(path.reverse, speed < 0)
                            XCTAssertEqual(path.horizon, speed * speed / 28, accuracy: 0.0001)
                        } else { XCTAssertEqual(path.reverse, pedal < 0) }
                        let d = path.gap(to: peer)
                        if passes == 1 {
                            XCTAssertEqual(d ?? -1, speed > 0 ? 2.11 : 0.46, accuracy: 0.06)
                            XCTAssertNotNil(path.gap(to: peer, velocity: SIMD2(-0.2 * sign, 0)))
                        } else { XCTAssertNil(d) }
                        return d
                    }
                    XCTAssertEqual(passes, pedal == 0 ? 2 : 3)
                    XCTAssertEqual(input.steer, 0)
                    XCTAssertEqual(input.pedal, pedal)
                    let avoid = meter.constrained(own, steer: sign, pedal: pedal,
                                                  movingTraffic: false, footprint: nil) { _ in 0.1 }
                    XCTAssertEqual(avoid.steer, RoadPath.steering(sign, speed: abs(speed)))
                    XCTAssertEqual(avoid.pedal, 0)
                    let free = meter.constrained(own, steer: sign, pedal: pedal,
                                                 movingTraffic: false, footprint: nil) { _ in nil }
                    XCTAssertEqual(free.steer, avoid.steer)
                    XCTAssertEqual(free.pedal, pedal)
                }
            }
        }
    }

    func testRollingDirectionResetsForStopSidewaysCorrectionAndSeatChange() throws {
        var meter = RoadSpeed()
        meter.observe(roadCar(1, 0, 0, angle: 270), at: 0)
        meter.observe(roadCar(1, 2, 0, angle: 270), at: 0.2)
        XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), 10, accuracy: 0.0001)
        meter.observe(roadCar(1, 1.5, 0, angle: 270), at: 0.3)
        XCTAssertEqual(try XCTUnwrap(meter.rollingSpeed), -5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(meter.metresPerSecond), 5, accuracy: 0.0001)
        meter.observe(roadCar(1, 1.5, 0, angle: 270), at: 0.5)
        XCTAssertNil(meter.rollingSpeed)
        meter.observe(roadCar(1, 1.5, 1, angle: 270), at: 0.6)
        XCTAssertNil(meter.rollingSpeed)
        meter.observe(roadCar(1, 2.5, 1, angle: 270), at: 0.7)
        XCTAssertNotNil(meter.rollingSpeed)
        meter.observe(roadCar(2, 3.5, 1, angle: 270), at: 0.8)
        XCTAssertNil(meter.rollingSpeed)
        meter.observe(nil, at: 0.9)
        XCTAssertNil(meter.rollingSpeed)
    }

    func testRoadSpeedIgnoresReusePausesAndJumps() throws {
        var meter = RoadSpeed()
        meter.observe(roadCar(7, 0, 0), at: 0)
        XCTAssertNil(meter.metresPerSecond)
        meter.observe(roadCar(7, 0, 4), at: 0.2)
        XCTAssertEqual(try XCTUnwrap(meter.metresPerSecond), 20, accuracy: 0.0001)
        XCTAssertEqual(RoadPath.steering(-1, speed: meter.metresPerSecond), -0.65, accuracy: 0.0001)
        XCTAssertEqual(RoadPath.steering(1, speed: 3), 1)
        meter.observe(roadCar(7, 0, 4), at: 0.4)
        XCTAssertEqual(meter.metresPerSecond, 0)
        meter.observe(roadCar(7, 0, 5, model: 431), at: 0.6)
        XCTAssertNil(meter.metresPerSecond)
        meter.observe(roadCar(8, 0, 6, model: 431), at: 0.8)
        XCTAssertNil(meter.metresPerSecond)
        meter.observe(roadCar(8, 0, 100, model: 431), at: 1)
        XCTAssertNil(meter.metresPerSecond)
        meter.observe(roadCar(8, 0, 101, model: 431), at: 3)
        XCTAssertNil(meter.metresPerSecond)
    }

    func testStationRegionUsesVehicleUntilItLeavesVisibility() throws {
        for seat in [0, 1] {
            for x in [1729, 1793, 1810] {
                let json = #"""
                {"nick":"Me","x":1727,"y":-1859,"z":13.58,"spawned":true,"sequence":5,"messages":[],
                 "virtualWorld":8,"interior":0,"nearby":[],
                 "drive":{"vehicleID":12,"seat":\#(seat),"canControl":\#(seat == 0 ? "true" : "false"),"canEnter":false},
                 "vehicles":[{"id":12,"model":420,"x":\#(x),"y":-1859,"z":13.58,"angle":270}]}
                """#
                let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
                let stream = WorldStream(world)
                let key = try XCTUnwrap(stream.regionKey)
                let raw = try XCTUnwrap(MapRegionKey(world))
                XCTAssertEqual(raw.x, 26)
                XCTAssertEqual(key.x, x == 1810 ? 26 : x / 64)
                XCTAssertEqual(key.virtualWorld, 8)
                XCTAssertEqual(key, MapRegionKey(world.navigation(in: stream)))
                XCTAssertEqual(MapRegionKey.needsLoading(key, installed: true, loaded: raw), x == 1793)
                XCTAssertEqual(stream.currentCar == nil, x == 1810)
                XCTAssertEqual(world.x, 1727)
            }
        }
        XCTAssertNil(WorldStream().regionKey)
    }

    func testSceneMarkersSkipIdenticalTargetsButRecheckVisibilityAndRings() throws {
        func markers(_ x: Double, interior: Int = 0, inside: Bool = false, radius: Double = 3) throws -> SceneMarkers {
            let json = #"""
            {"nick":"Driver_Test","x":\#(x),"y":0,"z":0,"spawned":true,"sequence":1,"messages":[],"nearby":[],
             "virtualWorld":0,"interior":\#(interior),"gps":{"x":81,"y":0,"z":0},
             "checkpoint":{"x":81,"y":0,"z":0,"radius":\#(radius),"inside":\#(inside)},
             "raceCheckpoint":{"x":81,"y":0,"z":0,"radius":2,"inside":false}}
            """#
            return SceneMarkers(try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)))
        }
        let visible = try markers(0)
        XCTAssertEqual(visible.gps, SceneMotion.position(x: 81, y: 0, z: 0.6))
        XCTAssertEqual(visible.checkpoint?.thickness, 0.09)
        XCTAssertEqual(visible.race?.radius, 2)
        for i in 0..<100 { XCTAssertEqual(try markers(Double(i) / 2), visible) }
        XCTAssertEqual(try markers(-0.1), SceneMarkers())
        XCTAssertNil(try markers(1, interior: 1).gps)
        let arrived = try markers(81, inside: true)
        XCTAssertEqual(arrived.race, visible.race)
        XCTAssertEqual(arrived.checkpoint?.thickness, 0.18)
        XCTAssertEqual(try XCTUnwrap(markers(81, radius: 0.12).checkpoint).thickness, 0.04, accuracy: 1e-6)
        XCTAssertNil(try markers(1, radius: 163).checkpoint)
    }

    func testPassengerRadarAndRouteStayOnVehicleWithoutShiftingRemoteTargets() throws {
        let json = #"""
        {"nick":"Me","x":100,"y":150,"z":9,"heading":90,"spawned":true,"sequence":9,"messages":[],
         "virtualWorld":0,"interior":0,"gps":{"x":110,"y":185,"z":10},
         "drive":{"vehicleID":9,"seat":1,"canControl":false,"canEnter":false},
         "vehicles":[{"id":9,"model":420,"x":110,"y":155,"z":10,"angle":270},
                     {"id":8,"model":431,"x":120,"y":153,"z":11,"angle":0}],
         "nearby":[{"id":1,"name":"Driver","x":100,"y":150,"vehicleID":9,"seat":0},
                   {"id":2,"name":"Walker","x":92,"y":160,"z":9},
                   {"id":3,"name":"Other","x":121,"y":140,"vehicleID":8,"seat":1},
                   {"id":4,"name":"Excluded","x":185,"y":150}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        let stream = WorldStream(world)
        let nav = world.navigation(in: stream)
        XCTAssertEqual(stream.peers.count, 3)
        XCTAssertEqual(nav.heading, 270)
        XCTAssertEqual(nav.sequence, world.sequence)
        XCTAssertEqual(SIMD3(nav.x, nav.y, nav.z), stream.observer(in: world))
        let here = try XCTUnwrap(stream.carPoints[9])
        XCTAssertEqual(SIMD3(here.x, here.y, here.z), .zero)
        XCTAssertEqual(stream.peers.first { $0.player.id == 1 }?.point, here)
        let walker = try XCTUnwrap(stream.peers.first { $0.player.id == 2 }?.point)
        XCTAssertEqual(SIMD3(walker.x, walker.y, walker.z), SIMD3(-18, -1, -5))
        let bus = try XCTUnwrap(stream.carPoints[8])
        XCTAssertEqual(SIMD3(bus.x, bus.y, bus.z), SIMD3(10, 1, 2))
        XCTAssertEqual(stream.peers.first { $0.player.id == 3 }?.point, bus)
        let gps = try XCTUnwrap(nav.visibleGPS)
        XCTAssertEqual(try XCTUnwrap(gps.distance(from: nav)), 30, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(gps.bearing(from: nav)), 0, accuracy: 0.001)
        let size = CGSize(width: 400, height: 300)
        XCTAssertEqual(MapFocus.player().viewport(for: nav, in: size).center, CGPoint(x: 110, y: 155))
        XCTAssertEqual(MapFocus.route(.gps).viewport(for: nav, in: size).center, CGPoint(x: 110, y: 170))
        XCTAssertEqual(world.x, 100)
        XCTAssertEqual(world.heading, 90)
        let lost = world.navigation(in: WorldStream())
        XCTAssertEqual(lost.x, 100)
        XCTAssertEqual(lost.heading, 90)
    }

    func testCabinRosterOmitsHiddenNamesAndUsesSeatOrder() throws {
        let json = #"""
        {"nick":"Me","x":0,"y":0,"z":0,"spawned":true,"sequence":0,"messages":[],
         "drive":{"canEnter":false,"canControl":false,"vehicleID":9,"seat":1},
         "vehicles":[{"id":9,"model":420,"x":4,"y":1,"z":0.5,"angle":0}],
         "nearby":[{"id":1,"name":"Back","x":0,"y":0,"seat":2,"vehicleID":9},
                   {"id":2,"name":"","x":1,"y":0,"seat":3,"vehicleID":9},
                   {"id":3,"name":"Other","x":0,"y":0,"vehicleID":10},
                   {"id":4,"name":"Driver","x":0,"y":0,"seat":0,"vehicleID":9},
                   {"id":5,"name":"Far","x":140,"y":0,"seat":4,"vehicleID":9}]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        let stream = WorldStream(world)
        XCTAssertEqual(stream.companions, ["Driver [4]", "Back [1]"])
        XCTAssertEqual(stream.companionSummary, "Driver [4]  +1")
        XCTAssertEqual(stream.observer(in: world), SIMD3(4, 1, 0.5))
        XCTAssertEqual(world.x, 0)
        let missing = json.replacingOccurrences(of: #""id":9,"model""#, with: #""id":12,"model""#)
        let unloaded = try JSONDecoder().decode(WorldSnapshot.self, from: Data(missing.utf8))
        XCTAssertEqual(WorldStream(unloaded).observer(in: unloaded), .zero)
        XCTAssertNil(WorldStream(unloaded).companionSummary)
        XCTAssertTrue(WorldStream().companions.isEmpty)
    }

    func testFirstDriverPanStartsFromPresentedTurnAndPreservesPitch() {
        let axis = SIMD4<Float>(1, 0, 0, 0)
        let pan = CameraOrbit.start(heading: 5, driving: true, presentedRight: axis).dragged(right: 50, down: 0)
        XCTAssertEqual(pan.heading, -14, accuracy: 0.0001)
        XCTAssertEqual(pan.elevation, 20)
        XCTAssertEqual(CameraOrbit.start(heading: 355, driving: true, presentedRight: .zero),
                       CameraOrbit(heading: 355, elevation: 20))
        XCTAssertEqual(CameraOrbit.start(heading: 5, driving: false, presentedRight: axis),
                       CameraOrbit(heading: 5, elevation: 16))
    }

    #if canImport(SceneKit)
    func testDriverCameraTracksVehicleThroughNorthAndDetachesForPanAndExit() {
        let root = SCNNode(), car = SCNNode(), camera = SCNNode()
        root.addChildNode(car)
        let arm = FollowCameraOffset(back: 9.86, up: 3.59)
        arm.placeCamera(camera, root: root, vehicle: car, yaw: 0)
        for heading: Double in [355, 357, 359, 0, 1, 3, 5, 0, 355] {
            PlayerOrientation.turn(car, to: Float(heading * .pi / 180))
            let pose = camera.simdWorldTransform
            XCTAssertTrue(camera.parent === car)
            XCTAssertEqual(simd_length(pose.columns.0 - car.simdWorldTransform.columns.0), 0, accuracy: 0.0001)
            XCTAssertEqual(pose.columns.0.y, 0, accuracy: 0.0001)
            XCTAssertEqual(hypot(pose.columns.3.x, pose.columns.3.z), arm.back, accuracy: 0.0001)
            XCTAssertEqual(pose.columns.3.y, arm.focusHeight + arm.up, accuracy: 0.0001)
        }
        arm.placeCamera(camera, root: root, vehicle: nil, yaw: .pi / 2)
        PlayerOrientation.turn(car, to: .pi)
        XCTAssertTrue(camera.parent === root)
        XCTAssertEqual(camera.simdWorldPosition.x, arm.back, accuracy: 0.0001)
        arm.placeCamera(camera, root: root, vehicle: car, yaw: .pi)
        XCTAssertEqual(camera.simdWorldPosition.z, -arm.back, accuracy: 0.0001)
        car.removeFromParentNode()
        arm.placeCamera(camera, root: root, vehicle: nil, yaw: 0)
        XCTAssertTrue(camera.parent === root)
        XCTAssertEqual(camera.simdWorldPosition.z, arm.back, accuracy: 0.0001)
    }

    func testObserverCarKeepsRiderAtOriginThroughRegionChangeAndReturnsToWorld() {
        let root = SCNNode(), world = SCNNode(), rider = SCNNode()
        root.addChildNode(world)
        let taxi = VehicleVisual(model: 420)
        let van = VehicleVisual(model: 416)
        let first = SIMD3<Float>(1723, 13.58, 1859)
        let parked = first + SIMD3<Float>(20, 0, 0)
        var track = ActorMotion(), idle = ActorMotion()
        let motion = SceneMotion(originMoved: true, reset: false, interval: 0.2, riding: true)
        track.observe(position: first, time: 0, scene: motion, vehicle: true, heading: 0)
        idle.observe(position: parked, time: 0, scene: motion, vehicle: true, heading: 0)
        XCTAssertTrue(taxi.place(root: root, world: world, local: false, track: track, heading: 0))
        XCTAssertTrue(van.place(root: root, world: world, local: false, track: idle, heading: 0))
        XCTAssertTrue(taxi.node.parent === world)
        XCTAssertEqual(taxi.node.simdPosition, first)
        rider.simdPosition = .zero
        taxi.node.addChildNode(rider)
        world.simdPosition = -first
        XCTAssertTrue(taxi.place(root: root, world: world, local: true, track: track, heading: 0))
        XCTAssertTrue(taxi.node.parent === root)
        var region = SCNNode()
        world.addChildNode(region)
        for i in 1...26 {
            let point = first + SIMD3<Float>(Float(i) * 0.5, Float(i) * 0.01, 0)
            if i == 10 {
                region.removeFromParentNode()
                region = SCNNode()
                world.addChildNode(region)
            }
            track.observe(position: point, time: Double(i) * 0.2, scene: motion,
                          vehicle: true, localCar: true, heading: 0)
            XCTAssertTrue(track.poseChanged)
            XCTAssertFalse(taxi.place(root: root, world: world, local: true, track: track, heading: 0))
            for position in [point - SIMD3<Float>(0.25, 0, 0), point] {
                world.simdPosition = -position
                XCTAssertEqual(region.simdWorldPosition, -position)
                XCTAssertEqual(taxi.node.simdWorldPosition, .zero)
                XCTAssertEqual(rider.simdWorldPosition, .zero)
                XCTAssertEqual(van.node.simdWorldPosition, parked - position)
            }
        }
        XCTAssertTrue(taxi.place(root: root, world: world, local: true, track: track, heading: 0.5))
        XCTAssertEqual(PlayerOrientation.yaw(of: taxi.node), 0.5, accuracy: 1e-5)
        XCTAssertTrue(taxi.place(root: root, world: world, local: false, track: track, heading: 0.5))
        XCTAssertTrue(taxi.node.parent === world)
        XCTAssertEqual(taxi.node.simdPosition, track.position)
        XCTAssertTrue(rider.parent === taxi.node)
        world.simdPosition = -parked
        XCTAssertTrue(van.place(root: root, world: world, local: true, track: idle, heading: 0))
        XCTAssertEqual(van.node.simdWorldPosition, .zero)
        XCTAssertEqual(rider.simdWorldPosition, track.position - parked)
    }

    func testPassengerInheritsMotionAndDetachesWithoutLosingTheRigOrHeading() {
        let world = SCNNode(), rider = SCNNode(), body = SCNNode()
        let a = SCNNode(), b = SCNNode()
        world.addChildNode(a)
        world.addChildNode(b)
        rider.addChildNode(body)
        world.simdPosition = SIMD3(-1743, -13.58, -1862)
        a.simdPosition = SIMD3(1743, 13.58, 1862)
        b.simdPosition = SIMD3(1748, 14, 1859)
        PlayerOrientation.turn(a, to: .pi / 2)
        PlayerOrientation.turn(b, to: -.pi / 2)
        let foot = SIMD3<Float>(1744, 13.58, 1862)
        func bind(_ car: SCNNode?, heading: Float? = nil) -> (changed: Bool, yaw: Float) {
            PlayerOrientation.bindPeer(rider, world: world, vehicle: car, target: foot, heading: heading)
        }
        XCTAssertTrue(bind(nil, heading: 0).changed)
        XCTAssertEqual(rider.simdPosition, foot)
        XCTAssertTrue(bind(a).changed)
        XCTAssertTrue(rider.parent === a)
        XCTAssertEqual(rider.simdPosition, .zero)
        XCTAssertEqual(PlayerOrientation.yaw(of: rider), -.pi / 2, accuracy: 1e-5)
        for frame in 1...120 {
            a.simdPosition.x += 0.125
            a.simdPosition.y += 0.001
            world.simdPosition.x -= 0.125
            PlayerOrientation.turn(a, to: .pi / 2 + Float(frame) * .pi / 240)
            XCTAssertEqual(rider.simdWorldPosition, a.simdWorldPosition)
        }
        XCTAssertFalse(bind(a).changed)
        XCTAssertTrue(bind(b, heading: .pi / 3).changed)
        XCTAssertTrue(rider.parent === b)
        XCTAssertEqual(rider.simdWorldPosition, b.simdWorldPosition)
        let exited = bind(nil)
        XCTAssertTrue(exited.changed)
        XCTAssertTrue(rider.parent === world)
        XCTAssertEqual(rider.simdPosition, foot)
        XCTAssertEqual(exited.yaw, .pi / 3, accuracy: 1e-5)
        XCTAssertEqual(PlayerOrientation.yaw(of: rider), .pi / 3, accuracy: 1e-5)
        b.simdPosition.x += 20
        XCTAssertFalse(bind(nil).changed)
        XCTAssertEqual(rider.simdPosition, foot)
        XCTAssertTrue(body.parent === rider)
    }

    func testBoardingLabelFollowsEligibilityAndStreamedRoof() throws {
        let cars = (0..<48).map { _ in VehicleVisual(model: 420) }
        var created = 0
        func make() -> SCNNode {
            created += 1
            return SCNNode()
        }
        for _ in 0..<100 {
            for car in cars { car.updateBoardingTarget(eligible: false, make: make) }
        }
        XCTAssertEqual(created, 0)
        let car = cars[0]
        for _ in 0..<10 { car.updateBoardingTarget(eligible: true, make: make) }
        let label = try XCTUnwrap(car.boardingTarget)
        XCTAssertEqual(created, 1)
        XCTAssertTrue(label.parent === car.node)
        XCTAssertEqual(label.simdPosition.y, 1.18, accuracy: 0.01)
        let van = SCNNode(geometry: SCNBox(width: 2, height: 3.4, length: 7, chamferRadius: 0))
        car.update(prototype: van, paint: VehiclePaint(nil, nil)) { SCNNode() }
        XCTAssertTrue(car.boardingTarget === label)
        XCTAssertEqual(label.simdPosition.y, 1.88, accuracy: 0.01)
        car.updateBoardingTarget(eligible: false, make: make)
        XCTAssertNil(label.parent)
        XCTAssertNil(car.boardingTarget)
        car.updateBoardingTarget(eligible: true, make: make)
        XCTAssertEqual(created, 2)
        XCTAssertEqual(try XCTUnwrap(car.boardingTarget).simdPosition.y, 1.88, accuracy: 0.01)
    }

    func testVehicleRoofIgnoresBoardingAndPassengerLabels() throws {
        let car = VehicleVisual(model: 420)
        let paint = VehiclePaint(nil, nil)
        let name = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
        name.simdPosition = SIMD3(0, 7, 0)
        car.node.addChildNode(name)
        let body = SCNNode(geometry: SCNBox(width: 2, height: 5, length: 2, chamferRadius: 0))
        body.eulerAngles.x = -.pi / 2
        body.simdPosition = SIMD3(0, 0.25, 0)
        XCTAssertTrue(car.update(prototype: body, paint: paint) { SCNNode() })
        XCTAssertEqual(car.roof, 1.25, accuracy: 0.01)
        XCTAssertFalse(car.update(prototype: body, paint: paint) { SCNNode() })
        let van = SCNNode(geometry: SCNBox(width: 2, height: 3.4, length: 7, chamferRadius: 0))
        XCTAssertTrue(car.update(prototype: van, paint: paint) { SCNNode() })
        XCTAssertEqual(car.roof, 1.7, accuracy: 0.01)
    }
    #endif

    func testPassengerAnchorsShareCarWithoutRevealingFilteredPlayers() throws {
        let json = #"""
        {"nick":"Test_Driver","x":0,"y":0,"z":0,"spawned":true,"sequence":3,
        "drive":{"vehicleID":8,"seat":0,"canControl":true,"canEnter":false},
        "vehicles":[{"id":8,"model":420,"x":0,"y":0,"z":0,"angle":0},
                    {"id":12,"model":431,"x":3,"y":8,"z":0.5,"angle":45}],
        "nearby":[{"id":2,"name":"Two","x":0,"y":4,"seat":1,"vehicleID":12,"markerVisible":false},
                  {"id":1,"name":"One","x":1,"y":7,"seat":0,"vehicleID":12},
                  {"id":3,"name":"Far","x":200,"y":0,"vehicleID":12},
                  {"id":4,"name":"Lost","x":2,"y":0,"vehicleID":13},
                  {"id":5,"name":"Walk","x":0,"y":5}],"messages":[]}
        """#
        let world = try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        let stream = WorldStream(world)
        XCTAssertEqual(stream.currentCar?.id, 8)
        XCTAssertEqual(stream.markerCount, 3)
        let riders = stream.peers.filter { $0.player.vehicleID == 12 }
        XCTAssertEqual(riders.map { $0.labelRow }, [0, 1])
        XCTAssertTrue(riders.allSatisfy { $0.point == stream.carPoints[12] })
        XCTAssertEqual(stream.peers.first { $0.player.id == 4 }?.point.x, 2)
        let path = try XCTUnwrap(RoadPath(try XCTUnwrap(stream.currentCar), pedal: 1))
        XCTAssertNil(path.gap(to: riders[0].player))
        XCTAssertEqual(try XCTUnwrap(path.gap(to: world.nearby[4])), 2.85, accuracy: 0.0001)
    }

    func testMovingObserverDoesNotSnapRoadTraffic() {
        let shift = SIMD3<Float>(-12, 0, 0)
        XCTAssertFalse(SceneMotion.jumped(from: .zero, to: shift, originShift: shift))
        XCTAssertTrue(SceneMotion.jumped(from: .zero, to: .zero, originShift: shift))
        XCTAssertFalse(SceneMotion.jumped(from: .zero, to: shift * 2, originShift: shift,
                                          vehicle: true, elapsed: 0.25))
        XCTAssertTrue(SceneMotion.jumped(from: .zero, to: shift * 6, vehicle: true, elapsed: 0.25))
        XCTAssertTrue(SceneMotion.jumped(from: .zero, to: shift, vehicle: true, elapsed: 2))
        let ride = SceneMotion(originMoved: true, reset: false, interval: 0.25, riding: true)
        XCTAssertEqual(ride.mapDuration, 0.25)
        XCTAssertEqual(ride.actorDuration(new: false, jump: false), ride.mapDuration)
    }

    func testVehicleSweepUsesHeadingAndOneClearance() throws {
        let east = try XCTUnwrap(WalkIntent(x: 1, down: 0))
        for angle in [0.0, 90.0, -90.0, 180.0] {
            let bus = NearbyVehicle(id: 3, model: 431, color1: nil, color2: nil,
                                    x: 0, y: 0, z: 12, angle: angle, occupied: true, health: nil)
            let reach = abs(angle) == 90 ? 5.0 : 1.25
            let hit = try XCTUnwrap(east.vehicleContact(bus, x: -reach - 0.9, y: 0, z: 12))
            XCTAssertEqual(hit.distance, 0.9, accuracy: 1e-5)
            let step = try XCTUnwrap(east.constrained { _ in hit })
            XCTAssertEqual(step.probeLength, 0.9, accuracy: 1e-5)
            XCTAssertNil(east.vehicleContact(bus, x: -reach - 0.9, y: 0, z: 16))
            XCTAssertNil(east.vehicleContact(bus, x: reach + 0.1, y: 0, z: 12))
            XCTAssertNil(east.constrained { $0.vehicleContact(bus, x: -reach - 0.1, y: 0, z: 12) })
        }
    }

    func testExitBesideCarSlideAndTightCorner() throws {
        let car = NearbyVehicle(id: 1, model: 411, color1: nil, color2: nil, x: 0, y: 0, z: 1,
                                angle: 0, occupied: false, health: nil)
        let diagonal = try XCTUnwrap(WalkIntent(x: 0.6, down: -0.8))
        let along = try XCTUnwrap(diagonal.constrained { step in
            step.vehicleContact(car, x: -1.05, y: 0, z: 1)
        })
        XCTAssertEqual(along.dx, 0, accuracy: 1e-6)
        XCTAssertEqual(along.dy, 0.8, accuracy: 1e-6)
        XCTAssertNil(diagonal.constrained { step in
            if step == diagonal { return .init(distance: 0.2, normal: SIMD3(1, 0, 0)) }
            return step.vehicleContact(car, x: 0, y: -2.05, z: 1)
        })
        let away = try XCTUnwrap(WalkIntent(x: -1, down: 0))
        XCTAssertNil(away.vehicleContact(car, x: -0.8, y: 0, z: 1))
        XCTAssertNil(away.vehicleContact(car, x: 2, y: 2.2, z: 1))
        XCTAssertNotNil(away.vehicleContact(car, x: 2, y: 2.1, z: 1))
    }

    func testRestartDuringRiseAndFadeKeepsStrength() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: true, now: 0)
        _ = gait.update(x: 0.4, y: 0, reset: false, now: 0.2)
        let rise = gait.amplitude(at: 0.035)
        XCTAssertGreaterThan(rise, 0)
        XCTAssertLessThan(rise, 1)
        _ = gait.update(x: 0.5, y: 0, reset: false, now: 0.235)
        XCTAssertEqual(gait.amplitude(at: 0), rise, accuracy: 1e-7)
        let resumed = 0.235 + gait.settleDelay + WalkingPhase.fadeDuration / 2
        _ = gait.update(x: 0.6, y: 0, reset: false, now: resumed)
        XCTAssertEqual(gait.amplitude(at: 0), 0.5, accuracy: 1e-7)
        XCTAssertEqual(gait.amplitude(at: 0.1), 1)
        XCTAssertEqual(gait.amplitude(at: gait.settleDelay + 0.2), 0)
    }

    private func staircase(_ step: Int, ids: [Int], passenger: Int? = nil) throws -> WorldStream {
        let peers = ids.map { id in
            let seat = passenger == id ? ",\"vehicleID\":12" : ""
            return #"{"id":\#(id),"name":"Stairs","x":\#(id),"y":\#(Double(step)*0.28),"z":14\#(seat)}"#
        }.joined(separator: ",")
        let json = #"""
        {"nick":"Me","x":0,"y":0,"z":14,"spawned":true,"sequence":\#(step),
         "messages":[],"nearby":[\#(peers)]}
        """#
        return WorldStream(try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)))
    }

    func testFourMovingPeersShareThreeRaysOnStairsIncludingDuplicateRedraws() throws {
        var ground = PeerGround()
        var count: [Int: Int] = [:]
        for step in 0...12 {
            let stream = try staircase(step, ids: step % 2 == 0 ? [1,2,3,4] : [4,3,2,1])
            let height = 14.0 + Double(step) * 0.18
            var rays = 0
            ground.update(stream, defaultZ: 14) { player, center, reach in
                rays += 1
                count[player.id ?? -1, default: 0] += 1
                XCTAssertLessThanOrEqual(abs(height - 1 - center), reach)
                return height - 1
            }
            XCTAssertEqual(rays, 3)
            for _ in 0..<5 {
                ground.update(stream, defaultZ: 14) { _, _, _ in
                    XCTFail("A model refresh consumed a second budget")
                    return nil
                }
            }
            for peer in stream.peers {
                let z = ground.height(for: peer.key) ?? 14
                XCTAssertEqual(z, height, accuracy: 0.180001)
            }
        }
        XCTAssertEqual(count.values.reduce(0, +), 39)
        for id in 1...4 { XCTAssertGreaterThanOrEqual(count[id, default: 0], 9) }
    }

    func testRunningPeersKeepSupportBetweenProbesButDropItAfterRealMiss() throws {
        var ground = PeerGround()
        for step in Array(stride(from: 0, through: 16, by: 2)) + Array(stride(from: 14, through: 0, by: -2)) {
            let stream = try staircase(step, ids: [1,2,3,4])
            let height = 14.0 + Double(step) * 0.18
            var rays = 0
            ground.update(stream, defaultZ: 14) { _, center, reach in
                rays += 1
                return abs(height - 1 - center) <= reach ? height - 1 : nil
            }
            XCTAssertEqual(rays, 3)
            for peer in stream.peers {
                XCTAssertEqual(ground.height(for: peer.key) ?? 14, height, accuracy: 0.360001)
            }
        }
        var track = GroundTrack()
        var budget = 2
        _ = track.peerHeight(x: 0, y: 0, z: 14, budget: &budget) { _, _ in 13.4 }
        _ = track.peerHeight(x: 0, y: 0.1, z: 14, budget: &budget) { _, _ in nil }
        XCTAssertEqual(budget, 0)
        XCTAssertEqual(track.peerHeight(x: 0, y: 0.66, z: 14, budget: &budget) { _, _ in
            XCTFail("No spare probe")
            return nil
        }, 14)
    }

    func testFloorQueueReleasesSeatsAndDepartedPeersAndDoesNotReprobeIdle() throws {
        var ground = PeerGround()
        let all = try staircase(0, ids: [1,2,3,4,5,6,7,8,9])
        var served = Set<Int>()
        for step in 0..<3 {
            let stream = try staircase(step, ids: [1,2,3,4,5,6,7,8,9])
            ground.update(stream, defaultZ: 14) { p, _, _ in
                served.insert(p.id ?? -1)
                return 13.2
            }
        }
        XCTAssertEqual(served, Set(1...9))
        let first = try XCTUnwrap(all.peers.first?.key)
        let second = try XCTUnwrap(all.peers.dropFirst().first?.key)
        let seated = try staircase(3, ids: [1,3,4,22], passenger: 1)
        var rays = 0
        ground.update(seated, defaultZ: 14) { p, _, _ in
            XCTAssertTrue(p.id == 3 || p.id == 4)
            rays += 1
            return 13.2
        }
        XCTAssertEqual(rays, 2)
        XCTAssertNil(ground.height(for: first))
        XCTAssertNil(ground.height(for: second))
        let idle = try staircase(3, ids: [4,3,1], passenger: 1)
        ground.update(idle, defaultZ: 14) { _, _, _ in
            XCTFail("No one moved")
            return nil
        }
        let back = try staircase(3, ids: [1,2,3,4])
        ground.update(back, defaultZ: 14) { p, _, _ in
            XCTAssertTrue(p.id == 1 || p.id == 2)
            return 12.9
        }
        XCTAssertEqual(try XCTUnwrap(ground.height(for: first)), 13.9, accuracy: 0.001)
        ground.update(WorldStream(), defaultZ: 14) { _, _, _ in nil }
        XCTAssertNil(ground.height(for: first))
    }

    func testStationaryPeerKeepsStairHeightWithoutTakingRayBudget() {
        var track = GroundTrack()
        var budget = 1
        XCTAssertEqual(track.peerHeight(x: 1, y: 1, z: 14, budget: &budget) { _, _ in 12.8 }, 13.8)
        XCTAssertEqual(budget, 0)
        budget = 3
        for _ in 0..<20 {
            XCTAssertEqual(track.peerHeight(x: 1, y: 1, z: 14, budget: &budget) { _, _ in
                XCTFail("Stationary peer repeated a floor probe")
                return nil
            }, 13.8)
        }
        XCTAssertEqual(budget, 3)
        budget = 0
        XCTAssertEqual(track.peerHeight(x: 1.1, y: 1, z: 14, budget: &budget) { _, _ in nil }, 13.8)
        XCTAssertEqual(track.peerHeight(x: 4, y: 1, z: 14, budget: &budget) { _, _ in nil }, 14)
    }

    func testStairFlightAndCameraRedraws() {
        var track = GroundTrack()
        var probes = 0
        for i in Array(0...12) + Array((0...11).reversed()) {
            let expected = 14.0 - Double(i) * 0.18
            for _ in 0..<20 {
                let height = track.resolve(x: Double(i) * 0.28, y: 1, z: 14) { center, reach in
                    probes += 1
                    XCTAssertLessThanOrEqual(abs(expected - 1 - center), reach)
                    return expected - 1
                }
                XCTAssertEqual(height, expected, accuracy: 1e-6)
            }
        }
        XCTAssertEqual(probes, 25)
    }

    func testGroundRejectsRailsDropsAndResetsAfterTeleport() {
        var track = GroundTrack()
        XCTAssertTrue(GroundTrack.walkable(normal: SIMD3(0, 0.2, 0.9)))
        XCTAssertFalse(GroundTrack.walkable(normal: SIMD3(1, 0, 0.1)))
        XCTAssertFalse(GroundTrack.walkable(normal: .zero))
        XCTAssertEqual(track.resolve(x: 0, y: 0, z: 10) { _, _ in 9.2 }, 10.2)
        XCTAssertEqual(track.resolve(x: 0.1, y: 0, z: 10) { _, _ in 6 }, 10.2)
        XCTAssertEqual(track.resolve(x: 0.7, y: 0, z: 10) { _, _ in nil }, 10)
        XCTAssertEqual(track.resolve(x: 30, y: 0, z: 19) { _, _ in 9 }, 19)
    }

    func testStepFollowsInclineWithoutRunningOnVerticalCorrection() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: true, elevation: 3, now: 0)
        _ = gait.update(x: 0.3, y: 0, reset: false, elevation: 3.18, now: 0.2)
        XCTAssertEqual(gait.advance, hypot(0.3, 0.18) / 1.24, accuracy: 0.00001)
        XCTAssertEqual(gait.runBlend, 0)
        XCTAssertNil(gait.update(x: 0.3, y: 0, reset: false, elevation: 3, now: 0.4))
    }

    func testVehicleObserverUsesPositionCadenceAcrossDuplicatesAndKeepsLocalCarAligned() throws {
        var clock = SceneCadence()
        var car = ActorMotion()
        for i in 0...2 {
            let time = Double(i) / 10
            clock.observe(time, reset: i == 0, moved: i == 0)
            let scene = SceneMotion(originMoved: false, reset: i == 0, interval: clock.interval, riding: true)
            car.observe(position: .zero, time: time, scene: scene, vehicle: true, localCar: true)
        }
        let next = SIMD3<Float>(14,0,0)
        let elapsed = clock.travelTime(at: 0.30)
        XCTAssertEqual(elapsed, 0.30, accuracy: 1e-6)
        XCTAssertFalse(SceneMotion.jumped(from: .zero, to: next, vehicle: true, elapsed: elapsed))
        XCTAssertTrue(SceneMotion.jumped(from: .zero, to: next * 2, vehicle: true, elapsed: elapsed))
        let scene = clock.motion(from: .zero, to: SIMD3(14, 0, 0), at: 0.30, riding: true, reset: false)
        car.observe(position: next, time: 0.30, scene: scene, vehicle: true, localCar: true)
        XCTAssertEqual(scene.mapDuration, 0.28, accuracy: 1e-6)
        XCTAssertEqual(car.duration, scene.mapDuration)
        XCTAssertFalse(car.jumped)
        XCTAssertLessThan(try XCTUnwrap(scene.interval), 0.13)
        clock.observe(0.4, reset: false, moved: false)
        clock.observe(1.4, reset: false, moved: false)
        XCTAssertEqual(clock.travelTime(at: 1.5), 0.1, accuracy: 1e-6)
    }

    func testSceneCadenceIgnoresRedrawsAndRecoversAfterPause() {
        var clock = SceneCadence()
        clock.observe(1, reset: true)
        clock.observe(1.25, reset: false)
        XCTAssertEqual(clock.interval, 0.25)
        clock.observe(1.55, reset: false)
        for _ in 0..<120 { clock.observe(1.55, reset: false) }
        XCTAssertEqual(clock.interval, 0.275, accuracy: 0.00001)
        clock.observe(2.05, reset: false)
        XCTAssertLessThan(clock.interval, 0.32)
        clock.observe(4, reset: false)
        XCTAssertEqual(clock.interval, 0.25)
        clock.observe(4.1, reset: false)
        XCTAssertLessThan(clock.interval, 0.20)
        clock.observe(4.2, reset: true)
        XCTAssertEqual(clock.interval, 0.25)
    }

    func testStrideTracksTravelAndMovingOriginKeepsVehiclesAligned() {
        let idle = SceneMotion(originMoved: false, reset: false, interval: 0.28)
        let travel = idle.actorDuration(new: false, jump: false)
        XCTAssertEqual(travel, 0.28)
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: true, now: 1)
        _ = gait.update(x: 0.45, y: 0, reset: false, travelTime: travel, now: 1.25)
        XCTAssertEqual(gait.duration, travel)
        XCTAssertGreaterThan(gait.settleDelay, travel)
        let moving = SceneMotion(originMoved: true, reset: false, interval: 0.28)
        XCTAssertEqual(moving.actorDuration(new: false, jump: false), moving.mapDuration)
        XCTAssertEqual(moving.mapDuration, 0.16)
        XCTAssertEqual(idle.actorDuration(new: false, jump: true), 0)
        XCTAssertEqual(idle.actorDuration(new: false, jump: false, boarding: true), 0)
    }

    func testInputPacingCountsWaitWithoutBurstingOrSlowingLocalLinks() {
        for driving in [true, false] {
            func delay(_ rtt: Double) -> Double {
                MovementPacing.delay(start: 1, end: 1 + rtt, driving: driving)
            }
            let normal = driving ? 0.080 : 0.090
            XCTAssertEqual(delay(0.020), normal, accuracy: 1e-6)
            XCTAssertEqual(delay(0.080), 0.050, accuracy: 1e-6)
            XCTAssertEqual(delay(0.150), 0.025, accuracy: 1e-6)
            XCTAssertLessThan(0.320 + delay(0.320), 0.380)
            XCTAssertEqual(delay(5), 0.025, accuracy: 1e-6)
            XCTAssertEqual(delay(-1), normal)
            XCTAssertEqual(delay(.nan), normal)
        }
    }

    func testPeerPollingCountsLatencyAndDoesNotBurstAfterSlowReplies() {
        var clock = WorldPollClock()
        XCTAssertTrue(clock.due(interval: 0.25, now: 0))
        clock.record(start: 10, end: 10.12, accepted: true)
        XCTAssertFalse(clock.due(interval: 0.25, now: 10.24))
        XCTAssertTrue(clock.due(interval: 0.25, now: 10.25))
        clock.record(start: 11, end: 11.6, accepted: true)
        XCTAssertFalse(clock.due(interval: 0.25, now: 11.61))
        XCTAssertTrue(clock.due(interval: 0.25, now: 11.65))
        clock.record(start: 12, end: 12.2, accepted: false)
        XCTAssertFalse(clock.due(interval: 0.25, now: 12.3))
        XCTAssertTrue(clock.due(interval: 0.25, now: 12.46))
        XCTAssertFalse(clock.due(interval: 1, now: 13.1))
    }

    func testPeerPrioritySurvivesReorderAndFiltersRadarSeparately() throws {
        func sample(_ peers: [String]) throws -> WorldStream {
            let json = """
            {"nick":"Me_Player","x":0,"y":0,"z":0,"sequence":5,"spawned":true,
             "skin":99,"messages":[],"nearby":[\(peers.joined(separator: ","))]}
            """
            return WorldStream(try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8)))
        }
        let rows = (1...10).map { id in
            "{\"id\":\(id),\"name\":\"Player_\(id)\",\"x\":\(id),\"y\":0,\"skin\":\(id),\"markerVisible\":\(id != 2)}"
        }
        let far = #"{"id":11,"name":"Far","x":0,"y":0,"z":90,"skin":11}"#
        let stream = try sample(Array(rows.reversed()) + [rows[1], far])
        XCTAssertEqual(stream.peers.compactMap { $0.player.id }, Array(1...10))
        XCTAssertEqual(stream.peerKeys.count, 10)
        XCTAssertEqual(stream.markerCount, 9)
        XCTAssertEqual(stream.models, [1,2,3,4,5,6,7,99].map(StreamedModel.pedestrian))
        XCTAssertEqual(stream.models, try sample(rows).models)
        XCTAssertTrue(WorldStream().peers.isEmpty)
    }

    func testFastChatFlickWaitsForScrollButIgnoresKeyboardResize() {
        var window = ChatWindow()
        let rows = [ChatLine("Первая"), ChatLine("Последняя")]
        window.drag(vertical: 34, horizontal: 5)
        window.scrolled(gap: 9, scrollable: true, rows: rows)
        XCTAssertFalse(window.readingHistory)
        window.scrolled(gap: 70, scrollable: true, rows: rows)
        XCTAssertTrue(window.readingHistory)
        window.scrolled(gap: 1, scrollable: true, rows: rows)
        XCTAssertFalse(window.readingHistory)
        window.drag(vertical: 34, horizontal: 5)
        window.layoutChanged()
        window.scrolled(gap: 90, scrollable: true, rows: rows)
        XCTAssertFalse(window.readingHistory)
        window.drag(vertical: 5, horizontal: 34)
        window.scrolled(gap: 70, scrollable: true, rows: rows)
        XCTAssertFalse(window.readingHistory)
        window.drag(vertical: 34, horizontal: 5)
        window.scrolled(gap: 70, scrollable: false, rows: rows)
        XCTAssertFalse(window.readingHistory)
    }

    func testReadingChatSurvivesRollingHistoryAndReturnsToLatest() {
        let initial = (1...24).map { ChatLine("Строка \($0)") }
        let updated = Array(initial.dropFirst(2)) + [ChatLine("Повтор"), ChatLine("Повтор")]
        for limit in [10, 15, 20] {
            var window = ChatWindow()
            let visible = window.rows(initial, limit: limit)
            XCTAssertEqual(visible.count, limit)
            XCTAssertEqual(visible.last?.plain, "Строка 24")
            window.pin(visible)
            XCTAssertFalse(window.hasUpdates(initial, limit: limit))
            window.pin(updated)
            XCTAssertEqual(window.rows(updated, limit: limit), visible)
            XCTAssertTrue(window.hasUpdates(updated, limit: limit))
            window.follow()
            XCTAssertFalse(window.readingHistory)
            XCTAssertFalse(window.hasUpdates(updated, limit: limit))
            XCTAssertEqual(window.rows(updated, limit: limit), Array(updated.suffix(limit)))
        }
    }

    func testChatStyleCompatibilityAndNicknameBoundary() throws {
        let messages = ["Тест{00ff00}!", "Иван: Привет: мир", "Без цвета"]
        let base: [String: Any] = ["nick": "Ivan_Petrov", "spawned": true, "sequence": 1,
                                   "x": 1, "y": 2, "z": 3, "nearby": [], "messages": messages]
        func history(_ styles: [Any]?) throws -> [ChatLine] {
            var payload = base
            payload["messageStyles"] = styles
            let data = try JSONSerialization.data(withJSONObject: payload)
            return try JSONDecoder().decode(WorldSnapshot.self, from: data).chatHistory
        }
        let legacy = try history(nil)
        let orange: [String: Any] = ["rgb": 0xff8000, "nickOnly": false]
        let blue: [String: Any] = ["rgb": 0x0000ff, "nickOnly": true]
        XCTAssertEqual(try history([orange]), legacy)
        let current = try history([orange, blue, NSNull()])
        XCTAssertEqual(current.map(\.plain), legacy.map(\.plain))
        guard current.count == 3 else { return XCTFail("Пропали сообщения") }
        XCTAssertEqual(current[0].runs, [.init(text: "Тест", rgb: 0xff8000), .init(text: "!", rgb: 0x00ff00)])
        XCTAssertEqual(current[1].runs, [.init(text: "Иван", rgb: 255), .init(text: ": Привет: мир", rgb: nil)])
        XCTAssertEqual(current[2], ChatLine("Без цвета"))
    }

    func testInlineChatColorsPreserveTextAndResetBetweenMessages() {
        let line = ChatLine("Иван: {Ff8000}Привет{ffffff}{00FF00} мир!{123456}")
        XCTAssertEqual(line.plain, "Иван: Привет мир!")
        XCTAssertEqual(line.runs, [
            .init(text: "Иван: ", rgb: nil),
            .init(text: "Привет", rgb: 0xff8000),
            .init(text: " мир!", rgb: 0x00ff00)
        ])
        XCTAssertTrue(ChatLine("{ffffff}").runs.isEmpty)
        XCTAssertTrue(ChatLine("").runs.isEmpty)
        let invalid = "{+12345} {123} {AABBCCDD} {abcdeG} {00000"
        XCTAssertEqual(ChatLine(invalid).runs, [.init(text: invalid, rgb: nil)])
        XCTAssertEqual(ChatLine("ё{000000}🌍").runs.last, .init(text: "🌍", rgb: 0))
    }

    func testUnconfirmedChatRequiresExplicitRetryForSameDraft() {
        var delivery = ChatDelivery()
        let sent = ChatAttempt(UUID(), "/gps"), changed = ChatAttempt(UUID(), "/stats")
        XCTAssertTrue(delivery.permits(sent, confirmation: nil))
        delivery.lostReply(for: sent)
        XCTAssertFalse(delivery.permits(sent, confirmation: nil))
        XCTAssertTrue(delivery.permits(sent, confirmation: sent.revision))
        XCTAssertFalse(delivery.permits(changed, confirmation: sent.revision))
        XCTAssertTrue(delivery.permits(changed, confirmation: nil))
        delivery.accepted(changed)
        XCTAssertTrue(delivery.needsConfirmation(for: sent))
        delivery.accepted(sent)
        XCTAssertFalse(delivery.permits(sent, confirmation: sent.revision))
        XCTAssertFalse(delivery.needsConfirmation(for: sent))
    }

    func testBastionSymbolKeyboardCoversAndroidKeysInBothLanguages() {
        var draft = ChatComposition()
        for russian in [true, false] {
            draft.russian = russian
            let letters = draft.keyboardRows
            draft.symbols = true
            let keys = draft.keyboardRows.joined()
            // Period, comma, slash and space stay on the bottom bar.
            XCTAssertEqual(Set(keys), Set("1234567890@#$%\"*()-_:;+=<>[]?!&'"))
            XCTAssertEqual(keys.count, Set(keys).count)
            draft.symbols = false
            XCTAssertEqual(draft.keyboardRows, letters)
        }
    }

    func testRetypedMessageStillNeedsFreshConfirmationAfterLostReply() {
        var draft = ChatComposition()
        var delivery = ChatDelivery()
        draft.text = "/me Ёж"
        let first = draft.attempt
        delivery.lostReply(for: first)
        draft.text = "/gps"
        XCTAssertTrue(delivery.permits(draft.attempt, confirmation: nil))
        delivery.lostReply(for: draft.attempt)
        draft.text = "  /me Е\u{308}ж  "
        XCTAssertFalse(draft.acknowledge(first.revision))
        XCTAssertFalse(delivery.permits(draft.attempt, confirmation: nil))
        XCTAssertFalse(delivery.permits(draft.attempt, confirmation: first.revision))
        XCTAssertTrue(delivery.permits(draft.attempt, confirmation: draft.revision))
        delivery.accepted(draft.attempt)
        XCTAssertFalse(delivery.needsConfirmation(for: first))
        draft.text = "/gps"
        XCTAssertTrue(delivery.needsConfirmation(for: draft.attempt))
        draft.text = " "
        XCTAssertFalse(delivery.permits(draft.attempt, confirmation: nil))
    }

    func testChatDistinguishesMissingReplyFromRejection() {
        XCTAssertTrue(ChatDelivery.ambiguous(URLError(.networkConnectionLost)))
        XCTAssertTrue(ChatDelivery.ambiguous(URLError(.timedOut)))
        for code in [400, 401, 403, 409, 429, 408, 500, 502, 504] {
            let error = GameFailure(code: code, text: "", reason: nil)
            XCTAssertEqual(ChatDelivery.ambiguous(error), code == 408 || code >= 500)
        }
    }

    func testChatEditsAtCaretAndKeepsRevisionWhenOnlyMoving() {
        var draft = ChatComposition()
        draft.text = "/gs"
        let before = draft.revision
        draft.russian = false
        draft.moveCursor(left: true)
        XCTAssertEqual(draft.revision, before)
        XCTAssertEqual(draft.selection, NSRange(location: 2, length: 0))
        draft.replaceSelection(with: "p")
        XCTAssertEqual(draft.text, "/gps")
        XCTAssertFalse(draft.acknowledge(before))
        draft.eraseBackward()
        XCTAssertEqual(draft.text, "/gs")
        draft.moveCursor(left: false)
        draft.moveCursor(left: false)
        XCTAssertEqual(draft.selection, NSRange(location: 3, length: 0))
        draft.select(NSRange(location: 1, length: 2))
        draft.replaceSelection(with: "help")
        XCTAssertEqual(draft.text, "/help")
        XCTAssertEqual(draft.selection, NSRange(location: 5, length: 0))
        draft.select(NSRange(location: 1, length: 4))
        draft.eraseBackward()
        XCTAssertEqual(draft.text, "/")
        XCTAssertEqual(draft.suggestions, RoleplayShortcut.allCases)
        let revision = draft.revision
        draft.moveCursor(left: true)
        draft.eraseBackward()
        XCTAssertEqual(draft.revision, revision)
        XCTAssertEqual(draft.text, "/")
        XCTAssertTrue(draft.acknowledge(revision))
        XCTAssertFalse(draft.russian)
        XCTAssertEqual(draft.selection, NSRange(location: 0, length: 0))
    }

    func testChatCursorUsesWholeCharactersWithUTF16Selection() {
        var draft = ChatComposition()
        draft.text = "Ае\u{308}🚗Б"
        draft.moveCursor(left: true)
        XCTAssertEqual(draft.selection.location, 5)
        draft.select(NSRange(location: 2, length: 0))
        XCTAssertEqual(draft.selection.location, 5)
        draft.select(NSRange(location: 4, length: 0))
        XCTAssertEqual(draft.selection.location, 5)
        draft.eraseBackward()
        XCTAssertEqual(draft.text, "АёБ")
        XCTAssertEqual(draft.selection.location, 3)
        draft.eraseBackward()
        XCTAssertEqual(draft.text, "АБ")
        draft.replaceSelection(with: "ё")
        XCTAssertEqual(draft.text, "АёБ")
        draft.select(NSRange(location: 0, length: 2))
        draft.moveCursor(left: false)
        XCTAssertEqual(draft.selection, NSRange(location: 2, length: 0))
    }

    func testSentChatRecallRestoresDraftAndSelectedCyrillicText() {
        var history = SentChatHistory()
        history.record("На вокзале")
        history.record("/gps")
        var draft = ChatComposition()
        draft.text = "Привет, мир"
        draft.select(NSRange(location: 8, length: 3))
        let original = draft.revision
        draft.older(history)
        XCTAssertEqual(draft.text, "/gps")
        history.record("Ответ пришёл позднее")
        draft.older(history)
        XCTAssertEqual(draft.text, "На вокзале")
        XCTAssertFalse(draft.canRecallOlder(history))
        draft.newer()
        XCTAssertEqual(draft.text, "/gps")
        draft.newer()
        XCTAssertFalse(draft.browsing)
        XCTAssertFalse(draft.acknowledge(original))
        XCTAssertEqual(draft.selection, NSRange(location: 8, length: 3))
        draft.replaceSelection(with: "друг")
        XCTAssertEqual(draft.text, "Привет, друг")
        draft.older(history)
        draft.replaceSelection(with: "!")
        draft.newer()
        XCTAssertEqual(draft.text, "Ответ пришёл позднее!")
        XCTAssertEqual(history.messages.first, "Ответ пришёл позднее")
    }

    func testSentHistoryBoundsAndExcludesSensitiveCommands() {
        var history = SentChatHistory()
        for index in 0..<12 { history.record("Строка " + String(index)) }
        history.record("  Строка 11 ")
        for text in [" /login test", "/password", "/gps 123", "/unknown", "", "🚗"] {
            history.record(text)
        }
        XCTAssertEqual(history.messages.count, 10)
        XCTAssertEqual(history.messages.last, "Строка 2")
        XCTAssertEqual(history.messages.first, "Строка 11")
        history.record("/GPS")
        XCTAssertEqual(history.messages.first, "/GPS")
        XCTAssertEqual(history.messages.count, 10)
    }

    func testDelayedAckDoesNotOwnReopenedChat() {
        var draft = ChatComposition()
        draft.opened()
        draft.text = "У вокзала"
        let submitted = draft.revision
        let previous = draft.presentation
        draft.opened()
        XCTAssertTrue(draft.acknowledge(submitted))
        XCTAssertTrue(draft.text.isEmpty)
        XCTAssertNotEqual(previous, draft.presentation)
    }

    func testChatAcknowledgementOnlyClearsSubmittedRevision() {
        var chat = ChatComposition()
        chat.text = "Привет"
        let submitted = chat.revision
        chat.text = ""
        chat.text = "Привет"
        XCTAssertFalse(chat.acknowledge(submitted))
        XCTAssertEqual(chat.text, "Привет")
        let current = chat.revision
        XCTAssertTrue(chat.acknowledge(current))
        XCTAssertEqual(chat.text, "")
        XCTAssertFalse(chat.acknowledge(current))
    }

    func testChatCompletionPreservesArgumentsAndOrdinaryText() {
        var chat = ChatComposition()
        chat.text = "/"
        XCTAssertEqual(chat.suggestions, RoleplayShortcut.allCases)
        chat.text = "/GP"
        XCTAssertEqual(chat.suggestions, [.gps])
        for option in [RoleplayShortcut.jobs, .skills, .rules, .time] {
            chat.text = String(option.rawValue.dropLast()).uppercased()
            XCTAssertEqual(chat.suggestions, [option])
            chat.text = option.rawValue
            XCTAssertTrue(chat.suggestions.isEmpty)
        }
        for value in ["", "текст /g", "/gps", "/gps 12", "/pas ", "/неизвестно", "/help\n"] {
            chat.text = value
            XCTAssertTrue(chat.suggestions.isEmpty)
            XCTAssertEqual(chat.text, value)
        }
    }

    func testChatUsesServerAlphabetAndNormalizesRussianInput() {
        let full = String(repeating: "ё", count: 128)
        let input = ChatRequest.Draft("  " + String(repeating: "е\u{308}", count: 128) + "  ")
        XCTAssertEqual(input.count, 128)
        XCTAssertEqual(input.message?.unicodeScalars.count, 128)
        XCTAssertEqual(input.message, full)
        XCTAssertNil(input.warning)
        XCTAssertNil(ChatRequest.message(full + "я"))
        for value in ["/gps", "/me Привет, Ёж!", "№1 — «Тест» …", "Ґґ Іі Її Єє Ўў"] {
            XCTAssertEqual(ChatRequest.message(value), value)
        }
        for value in ["Привет🙂", "а\nб", "а\tб", "а\u{200B}б", "\u{fffd}", "漢"] {
            let invalid = ChatRequest.Draft(value)
            XCTAssertNil(invalid.message)
            XCTAssertNotNil(invalid.warning)
        }
        XCTAssertNil(ChatRequest.Draft("  ").warning)
        XCTAssertEqual((0...0xffff).compactMap { Unicode.Scalar($0) }.filter(ChatRequest.supports).count, 222)
    }

    func testHeldStickUsesCurrentFreeCameraBeforeWallProbe() throws {
        let stick = try XCTUnwrap(WalkIntent(x: 0, down: -0.75))
        let cases: [(Double, Double, Double, Double)] = [
            (1, 0, 0, 0.75), (0, -1, -0.75, 0), (-1, 0, 0, -0.75), (0, 2, 0.75, 0)
        ]
        for (x, z, east, north) in cases {
            let step = try XCTUnwrap(stick.projected(rightX: x, rightZ: z))
            XCTAssertEqual(step.dx, east, accuracy: 1e-8)
            XCTAssertEqual(step.dy, north, accuracy: 1e-8)
            XCTAssertEqual(step.probeLength, stick.probeLength, accuracy: 1e-8)
            XCTAssertNil(step.approachingWall(at: 0.2))
        }
        let strafe = try XCTUnwrap(WalkIntent(x: 1, down: 0)?.projected(rightX: 0, rightZ: -1))
        XCTAssertEqual(strafe.dy, 1, accuracy: 1e-8)
        XCTAssertNil(stick.projected(rightX: .nan, rightZ: 1))
        XCTAssertNil(stick.projected(rightX: 0, rightZ: 0))
    }

    func testStrideTracksTravelAndIgnoresCameraRefresh() {
        var gait = WalkingPhase()
        XCTAssertEqual(gait.update(x: 0, y: 0, reset: false, now: 0), .stand)
        XCTAssertEqual(gait.update(x: 0.62, y: 0, reset: false, now: 0.5), .step(0.5))
        XCTAssertNil(gait.update(x: 0.62, y: 0, reset: false))
        XCTAssertEqual(gait.update(x: 0.62, y: -0.62, reset: false, now: 1), .step(0))
        XCTAssertEqual(gait.update(x: 1, y: 0, reset: true), .stand)
        XCTAssertEqual(gait.update(x: 20, y: 0, reset: false), .stand)
        XCTAssertEqual(gait.update(x: .nan, y: 0, reset: false), .stand)
    }

    func testRunningUsesMotionTimeAndResetsInVehicles() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: false, now: 0)
        _ = gait.update(x: 0.2, y: 0, reset: false, now: 0.2)
        XCTAssertEqual(gait.runBlend, 0)
        XCTAssertNil(gait.update(x: 0.2, y: 0, reset: false, now: 0.39))
        _ = gait.update(x: 0.8, y: 0, reset: false, now: 0.4)
        XCTAssertEqual(gait.runBlend, 1, accuracy: 1e-8)
        XCTAssertEqual(gait.advance, 0.3, accuracy: 1e-8)
        _ = gait.update(x: 0.9, y: 0, reset: false, now: 0.5)
        XCTAssertEqual(gait.runBlend, 0.5, accuracy: 1e-8)
        XCTAssertEqual(gait.update(x: 1, y: 0, reset: true, now: 0.6), .stand)
        XCTAssertEqual(gait.runBlend, 0)
        _ = gait.update(x: 3, y: 0, reset: false, now: 1.4)
        XCTAssertEqual(gait.runBlend, 0)
    }

    func testBoardingOnlyOnConfirmedVehicleChange() throws {
        var state = BoardingState()
        XCTAssertNil(state.update(x: 2, y: 1, z: 3, vehicle: nil, visible: false, reset: false))
        let entry = try XCTUnwrap(state.update(x: 1, y: 2, z: 3.2, vehicle: 7, visible: true, reset: false))
        XCTAssertTrue(entry.entering)
        XCTAssertEqual(entry.east, 1)
        XCTAssertEqual(entry.south, 1)
        XCTAssertEqual(entry.up, -0.2, accuracy: 1e-8)
        XCTAssertNil(state.update(x: 1, y: 2, z: 3.2, vehicle: 7, visible: true, reset: false))
        let exit = try XCTUnwrap(state.update(x: 2, y: 1, z: 3, vehicle: nil, visible: false, reset: false))
        XCTAssertFalse(exit.entering)
        XCTAssertEqual(exit.east, -entry.east)
        XCTAssertEqual(exit.south, -entry.south)
        XCTAssertEqual(WalkingPhase.weight(16, phase: 0, runBlend: 1), 0)
    }

    func testBoardingSkipsStreamingTeleportAndSceneChanges() {
        var state = BoardingState()
        XCTAssertNil(state.update(x: 0, y: 0, z: 0, vehicle: nil, visible: false, reset: false))
        XCTAssertNil(state.update(x: 0, y: 0, z: 0, vehicle: 5, visible: false, reset: false))
        XCTAssertNil(state.update(x: 0, y: 0, z: 0, vehicle: 5, visible: true, reset: false))
        XCTAssertNil(state.update(x: 0, y: 0, z: 0, vehicle: 6, visible: true, reset: false))
        XCTAssertNil(state.update(x: 12, y: 0, z: 0, vehicle: nil, visible: false, reset: false))
        XCTAssertNil(state.update(x: 12, y: 0, z: 0, vehicle: 7, visible: true, reset: true))
        XCTAssertNil(state.update(x: 12, y: 0, z: 2, vehicle: nil, visible: false, reset: false))
    }

    func testPassengerTransferAndLateVehicleChangeAnchorWithoutDoorAnimation() throws {
        var state = BoardingState()
        func sample(_ id: Int?, _ x: Double, visible: Bool = true) -> BoardingState.Step? {
            state.update(x: x, y: 1, z: 2, vehicle: id, visible: visible, reset: false)
        }
        XCTAssertNil(sample(8, 1))
        XCTAssertTrue(state.anchorChanged)
        XCTAssertNil(sample(8, 4))
        XCTAssertFalse(state.anchorChanged)
        XCTAssertNil(sample(9, 30))
        XCTAssertTrue(state.anchorChanged)
        XCTAssertNil(sample(9, 30))
        XCTAssertFalse(state.anchorChanged)
        XCTAssertNil(sample(9, 29, visible: false))
        XCTAssertTrue(state.anchorChanged)
        XCTAssertNil(sample(9, 35))
        XCTAssertTrue(state.anchorChanged)
        let exit = try XCTUnwrap(sample(nil, 36, visible: false))
        XCTAssertEqual(exit.east, -1)
        XCTAssertTrue(state.anchorChanged)
        XCTAssertNil(sample(nil, 36, visible: false))
        XCTAssertFalse(state.anchorChanged)
        XCTAssertNil(sample(9, 60))
        XCTAssertTrue(state.anchorChanged)
    }

    func testStandingPedestrianKeepsPoseButCanTurnWithoutStepping() {
        var track = ActorMotion()
        let scene = SceneMotion(originMoved: false, reset: false, interval: 0.15)
        func sample(_ position: SIMD3<Float>, _ heading: Float, _ time: Double) -> Bool {
            track.observe(position: position, time: time, scene: scene, vehicle: false, heading: heading)
        }
        XCTAssertTrue(sample(.zero, 0, 0))
        XCTAssertFalse(sample(.zero, 0, 0.1))
        XCTAssertTrue(sample(.zero, 1, 0.2))
        XCTAssertFalse(sample(.zero, 1, 0.25))
        XCTAssertTrue(sample(SIMD3(1, 0, 0), 1, 0.3))
        XCTAssertEqual(track.duration, 0.3, accuracy: 0.00001)
    }

    func testPassengerExitDoesNotAnimateDoorOffset() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: false, now: 0)
        _ = gait.update(x: 0.6, y: 0, reset: false, now: 0.2)
        XCTAssertEqual(gait.update(x: 1, y: 0, reset: false, inVehicle: true, now: 0.4), .stand)
        XCTAssertNil(gait.update(x: 10, y: 0, reset: false, inVehicle: true, now: 0.6))
        XCTAssertEqual(gait.update(x: 11.5, y: 0, reset: false, now: 0.8), .stand)
        XCTAssertEqual(gait.runBlend, 0)
        XCTAssertNotNil(gait.update(x: 12.12, y: 0, reset: false, now: 1.3))
        XCTAssertEqual(gait.sample(fraction: 1).phase, 0.5, accuracy: 1e-8)
    }

    func testSparseSnapshotsTraverseWholeStepAndBlendGaits() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: false, now: 0)
        _ = gait.update(x: 1.2, y: 0, reset: false, now: 0.4)
        XCTAssertEqual(gait.sample(fraction: 0).phase, 0, accuracy: 1e-8)
        XCTAssertEqual(gait.sample(fraction: 0.5).phase, 0.3, accuracy: 1e-8)
        XCTAssertEqual(gait.sample(fraction: 0.5).blend, 0.5, accuracy: 1e-8)
        XCTAssertGreaterThan(gait.settleDelay, 0.4)
        _ = gait.update(x: 2.4, y: 0, reset: false, now: 0.8)
        XCTAssertEqual(gait.sample(fraction: 0).phase, 0.6, accuracy: 1e-8)
        XCTAssertEqual(gait.sample(fraction: 1).phase, 0.2, accuracy: 1e-8)
    }

    func testLargeCorrectionKeepsVisibleStrideWhenCappedAtOneCycle() {
        for delay in [0.10, 0.30] {
            for height in [0.0, 1.4] {
                var gait = WalkingPhase()
                _ = gait.update(x: 0, y: 0, reset: true, now: 0)
                _ = gait.update(x: 0.6, y: 0, reset: false, travelTime: 0.25, now: 0.2)
                let visible = gait.sample(fraction: delay / gait.duration)
                let strength = gait.amplitude(at: delay)
                _ = gait.update(x: 2.8, y: 0, reset: false, elevation: height,
                                travelTime: 0.28, now: 0.2 + delay)
                XCTAssertGreaterThan(gait.advance, 1)
                XCTAssertEqual(gait.sample(fraction: 0).phase, visible.phase, accuracy: 1e-6)
                XCTAssertEqual(gait.sample(fraction: 0).blend, visible.blend, accuracy: 1e-6)
                XCTAssertEqual(gait.amplitude(at: 0), strength, accuracy: 1e-6)
                XCTAssertEqual(gait.sample(fraction: 1).phase, 0.3, accuracy: 1e-6)
            }
        }
    }

    func testInterruptedRunResumesFromDisplayedPose() {
        var gait = WalkingPhase()
        _ = gait.update(x: 0, y: 0, reset: true, now: 0)
        _ = gait.update(x: 0.6, y: 0, reset: false, travelTime: 0.25, now: 0.2)
        XCTAssertEqual(gait.amplitude(at: 0), 0)
        XCTAssertEqual(gait.amplitude(at: 0.09), 1)
        let visible = gait.sample(fraction: 0.4)
        _ = gait.update(x: 0.7, y: 0, reset: false, travelTime: 0.2, now: 0.3)
        XCTAssertEqual(gait.sample(fraction: 0).phase, visible.phase, accuracy: 1e-8)
        XCTAssertEqual(gait.sample(fraction: 0).blend, visible.blend, accuracy: 1e-8)
        XCTAssertEqual(gait.amplitude(at: 0), 1)
        XCTAssertEqual(gait.sample(fraction: 1).phase, 0.3 + gait.advance, accuracy: 1e-8)
        _ = gait.update(x: 0.8, y: 0, reset: false, now: 1.4)
        XCTAssertEqual(gait.amplitude(at: 0), 0)
    }

    func testPoseMaskClearsStaleTargetsAcrossWrapAndGaitChange() {
        var old = 0xffff
        var weights = Array(repeating: 0.0, count: 16)
        for i in 0..<256 {
            let phase = Double((i * 13) % 128) / 128
            let blend = [0.0, 0.33, 1.0, 0.0][i % 4]
            let mask = WalkingPhase.poseMask(phase: phase, blend: blend)
            XCTAssertLessThanOrEqual(mask.nonzeroBitCount, 4)
            for index in 0..<16 {
                let w = WalkingPhase.weight(index, phase: phase, runBlend: blend)
                if (old | mask) & (1 << index) != 0 { weights[index] = w }
                XCTAssertEqual(weights[index], w, accuracy: 1e-8)
            }
            old = mask
        }
    }

    func testMixedGaitConservesWeight() {
        for phase in stride(from: 0.0, to: 1.0, by: 1.0 / 128) {
            for mix in [0.0, 0.25, 0.75, 1.0] {
                let w = (0..<16).map { WalkingPhase.weight($0, phase: phase, runBlend: mix) }
                XCTAssertEqual(w.prefix(8).reduce(0, +), 1 - mix, accuracy: 1e-8)
                XCTAssertEqual(w.suffix(8).reduce(0, +), mix, accuracy: 1e-8)
                XCTAssertLessThanOrEqual(w.filter { $0 > 0 }.count, 4)
            }
        }
    }

    func testStrideBlendsAcrossLastPoseWithoutDroppingWeight() {
        for i in 0..<128 {
            let phase = Double(i) / 128
            let weights = (0..<8).map { WalkingPhase.weight($0, phase: phase) }
            XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-8)
            XCTAssertLessThanOrEqual(weights.filter { $0 > 0 }.count, 2)
        }
        XCTAssertEqual(WalkingPhase.weight(0, phase: 0.9375), 0.5)
        XCTAssertEqual(WalkingPhase.weight(7, phase: 0.9375), 0.5)
    }

    func testReleasingOppositeDriveButtonsPreservesStillHeldInput() {
        var input = DriveInput()
        input.set(.gas, pressed: true)
        input.set(.left, pressed: true)
        input.set(.brake, pressed: true)
        input.set(.right, pressed: true)
        input.set(.gas, pressed: true)
        XCTAssertEqual(input.throttle, -1)
        XCTAssertEqual(input.steering, 1)
        input.set(.brake, pressed: false)
        input.set(.left, pressed: false)
        XCTAssertEqual(input.throttle, 1)
        XCTAssertEqual(input.steering, 1)
        input.set(.right, pressed: false)
        XCTAssertEqual(input.steering, 0)
        XCTAssertFalse(input.idle)
        input.set(.gas, pressed: false)
        XCTAssertTrue(input.idle)
        XCTAssertEqual(input.throttle, 0)
    }

    private func snapshot(world: Int = 0, interior: Int = 0, spawned: Bool = true, canKey: Bool = true,
                          car: Int? = nil, seat: Int = 0, canEnter: Bool = true) throws -> WorldSnapshot {
        let vehicle = car.map { String($0) } ?? "null"
        let json = """
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":\(spawned),
         "virtualWorld":\(world),"interior":\(interior),"sequence":5,"messages":[],"nearby":[],
         "canKey":\(canKey),"drive":{"canEnter":\(canEnter),"canEnterPassenger":true,
         "vehicleID":\(vehicle),"seat":\(seat),"canControl":\(car != nil && seat == 0)}}
        """
        return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
    }

    func testQuickCommandsShareChatRetryWithoutSwitchingVehicles() throws {
        let driver = try snapshot(car: 17)
        let command = QuickCommand(.engine, world: driver, cycle: UUID())
        XCTAssertTrue(command.valid(in: driver))
        XCTAssertFalse(command.valid(in: try snapshot(car: 18)))
        XCTAssertFalse(command.valid(in: try snapshot(car: 17, seat: 1)))
        XCTAssertFalse(command.valid(in: try snapshot(world: 2, car: 17)))
        XCTAssertFalse(command.valid(in: try snapshot(interior: 1, car: 17)))
        XCTAssertFalse(command.valid(in: try snapshot()))
        var delivery = ChatDelivery()
        delivery.lostReply(for: command.attempt)
        XCTAssertFalse(delivery.permits(ChatAttempt(UUID(), " /engine "), confirmation: nil))
        let retry = QuickCommand(.engine, world: driver, cycle: command.cycle)
        XCTAssertFalse(delivery.permits(retry.attempt, confirmation: command.id))
        XCTAssertTrue(delivery.permits(retry.attempt, confirmation: retry.id))
        delivery.lostReply(for: ChatAttempt(UUID(), "/gps"))
        for item in RoleplayShortcut.allCases {
            let option = QuickCommand(.shortcut(item), world: driver, cycle: command.cycle)
            XCTAssertEqual(delivery.needsConfirmation(for: option.attempt), item == .gps)
        }
    }

    func testOneTapSurvivesMovementAndIsConsumedBeforeSending() throws {
        let world = try snapshot()
        var actions = WorldActionQueue()
        actions.enqueue(.key(.alt), in: world, now: 0)
        actions.enqueue(.passenger, in: world, now: 0.1)
        XCTAssertTrue(actions.pending)
        XCTAssertEqual(actions.take(in: world, now: 0.2), .key(.alt))
        XCTAssertFalse(actions.pending)
        XCTAssertNil(actions.take(in: world, now: 0.3))
        actions.enqueue(.key(.secondary), in: world, now: 1)
        XCTAssertEqual(actions.take(in: world, now: 1), .key(.secondary))
    }

    func testNoReplayAfterDelayPauseOrChangeOfScene() throws {
        let world = try snapshot()
        var actions = WorldActionQueue()
        actions.enqueue(.key(.yes), in: world, now: 1)
        XCTAssertNil(actions.take(in: world, now: 2))
        actions.enqueue(.key(.no), in: world, now: 2)
        actions.cancel()
        XCTAssertNil(actions.take(in: world, now: 2.1))
        let changed = try [snapshot(world: 2), snapshot(interior: 4), snapshot(spawned: false),
                           snapshot(canKey: false), snapshot(car: 44)]
        for stale in changed {
            actions.enqueue(.key(.secondary), in: world, now: 3)
            XCTAssertNil(actions.take(in: stale, now: 3.1))
            XCTAssertFalse(actions.pending)
        }
    }

    func testPassengerEjectionClearsQueuedExitAndWaitsForWalkingPermission() throws {
        let seated = try snapshot(car: 12, seat: 1, canEnter: false)
        func afterExit(canMove: Bool) throws -> WorldSnapshot {
            let json = """
            {"nick":"Ivan_Petrov","x":0,"y":0,"z":1000,"spawned":true,
             "virtualWorld":0,"interior":0,"sequence":6,"messages":[],"nearby":[],
             "canMove":\(canMove),"drive":{"canEnter":false,"canControl":false,
             "vehicleID":null,"seat":null,"canEnterPassenger":true,"passengerTarget":12}}
            """
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        }
        let waiting = try afterExit(canMove: false)
        let free = try afterExit(canMove: true)
        var queue = WorldActionQueue()
        queue.enqueue(.exit, in: seated, now: 1)
        XCTAssertTrue(queue.pending)
        XCTAssertEqual(MovementContext(seated).mode, .none)
        XCTAssertEqual(MovementContext(waiting).mode, .none)
        XCTAssertNil(queue.take(in: free, now: 1.1))
        XCTAssertFalse(queue.blocksMovement(sending: nil))
        XCTAssertEqual(MovementContext(free).mode, .walk)
        XCTAssertFalse(WorldAction.exit.available(in: free))
        XCTAssertFalse(WorldAction.engine.available(in: free))
        XCTAssertTrue(WorldAction.passenger.available(in: free))
        XCTAssertFalse(MovementContext(free).accepts(seated, playing: true))
    }

    func testDriverAndPassengerHaveDifferentActions() throws {
        let walking = try snapshot(), driver = try snapshot(car: 5), rider = try snapshot(car: 5, seat: 1)
        XCTAssertEqual(InteractionKey.shortcut(in: walking), .alt)
        XCTAssertEqual(InteractionKey.shortcut(in: driver), .horn)
        XCTAssertNil(InteractionKey.shortcut(in: rider))
        XCTAssertNil(InteractionKey.shortcut(in: try snapshot(canKey: false)))
        XCTAssertNil(InteractionKey.shortcut(in: try snapshot(spawned: false)))
        XCTAssertTrue(WorldAction.key(.alt).available(in: walking))
        XCTAssertFalse(WorldAction.key(.horn).available(in: walking))
        XCTAssertFalse(WorldAction.exit.available(in: walking))
        XCTAssertFalse(WorldAction.key(.alt).available(in: driver))
        XCTAssertTrue(WorldAction.key(.horn).available(in: driver))
        XCTAssertTrue(WorldAction.engine.available(in: driver))
        XCTAssertFalse(WorldAction.engine.available(in: rider))
        XCTAssertFalse(WorldAction.key(.horn).available(in: rider))
        XCTAssertTrue(WorldAction.exit.available(in: rider))
        XCTAssertFalse(WorldAction.enter.available(in: rider))
        XCTAssertFalse(WorldAction.passenger.available(in: driver))
        XCTAssertEqual(WorldAction.enter.driveCommand, "enter")
        XCTAssertEqual(WorldAction.passenger.driveCommand, "enter_passenger")
        XCTAssertEqual(WorldAction.exit.driveCommand, "exit")
        XCTAssertNil(WorldAction.key(.secondary).driveCommand)
        XCTAssertEqual(InteractionKey.secondary.rawValue, "F")
    }

    func testSeatChangesLockMovementUntilReplyOrExpiry() throws {
        let walking = try snapshot(), driving = try snapshot(car: 5)
        for action in [WorldAction.enter, .passenger, .exit] {
            let state = action == .exit ? driving : walking
            var queue = WorldActionQueue()
            queue.enqueue(action, in: state, now: 0)
            XCTAssertTrue(queue.blocksMovement(sending: nil))
            let sending = try XCTUnwrap(queue.take(in: state, now: 0.1))
            XCTAssertTrue(queue.blocksMovement(sending: sending))
            XCTAssertFalse(queue.blocksMovement(sending: nil))
            queue.enqueue(action, in: state, now: 1)
            XCTAssertNil(queue.take(in: state, now: 2))
            XCTAssertFalse(queue.blocksMovement(sending: nil))
            queue.enqueue(action, in: state, now: 3)
            queue.cancel()
            XCTAssertFalse(queue.blocksMovement(sending: nil))
        }
        for action in [WorldAction.key(.horn), .engine] {
            var queue = WorldActionQueue()
            queue.enqueue(action, in: driving, now: 0)
            XCTAssertTrue(queue.pending)
            XCTAssertFalse(queue.blocksMovement(sending: nil))
            let sending = try XCTUnwrap(queue.take(in: driving, now: 0.1))
            XCTAssertFalse(queue.blocksMovement(sending: sending))
        }
    }

    func testBoardingTargetsSurviveMenuAndModelLimits() throws {
        let cars: [[String: Any]] = (1...10).map { id in
            ["id": id, "model": 400 + id, "x": Double(id) / 4, "y": 0, "z": 0, "angle": 0]
        }
        func snapshot(_ control: [String: Any]) throws -> WorldSnapshot {
            let data: [String: Any] = ["nick": "Ivan_Petrov", "spawned": true, "sequence": 1,
                                       "x": 0, "y": 0, "z": 0, "vehicles": cars, "messages": [],
                                       "nearby": [], "drive": control]
            return try JSONDecoder().decode(WorldSnapshot.self, from: JSONSerialization.data(withJSONObject: data))
        }
        var control: [String: Any] = ["canEnter": true, "canEnterPassenger": true, "canControl": false,
                                      "driverTarget": 10, "passengerTarget": 9]
        let world = try snapshot(control)
        XCTAssertEqual(world.nearestVehicles.first?.id, 1)
        XCTAssertEqual(world.boardingPriority.prefix(5).map(\.id), [9, 10, 1, 2, 3])
        XCTAssertEqual(world.visibleModels.count, 8)
        XCTAssertTrue(world.visibleModels.contains(.vehicle(410)))
        XCTAssertTrue(world.visibleModels.contains(.vehicle(409)))
        XCTAssertEqual(world.boardingRole(for: 9), .passenger)
        XCTAssertEqual(world.boardingRole(for: 10), .driver)
        control["passengerTarget"] = 10
        let same = try snapshot(control)
        XCTAssertEqual(same.boardingRole(for: 10), .both)
        XCTAssertEqual(same.boardingPriority.map(\.id), [10, 1, 2, 3, 4, 5, 6, 7, 8, 9])
        control["vehicleID"] = 10
        XCTAssertNil(try snapshot(control).boardingRole(for: 10))
        let legacy = try snapshot(["canEnter": true, "canControl": false])
        XCTAssertEqual(legacy.boardingPriority.map(\.id), Array(1...10))
    }

    func testBoardingTargetsAreIndependentAndOldServersNeedNoID() throws {
        func nearby(_ driver: Int, _ passenger: Int) throws -> WorldSnapshot {
            let payload = #"""
            {"nick":"Ivan_Petrov","x":0,"y":0,"z":0,"spawned":true,"sequence":5,"messages":[],"nearby":[],
             "virtualWorld":0,"interior":0,"drive":{"canEnter":true,"canEnterPassenger":true,"seat":0,
             "canControl":false,"driverTarget":\#(driver),"passengerTarget":\#(passenger)}}
            """#
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(payload.utf8))
        }
        let start = try nearby(12, 14), changed = try nearby(13, 14)
        var queue = WorldActionQueue()
        queue.enqueue(.enter, in: start, now: 0)
        XCTAssertNil(queue.take(in: changed, now: 0.1))
        queue.enqueue(.passenger, in: start, now: 1)
        XCTAssertEqual(queue.take(in: changed, now: 1.1), .passenger)
        queue.enqueue(.passenger, in: start, now: 2)
        XCTAssertNil(queue.take(in: try nearby(12, 15), now: 2.1))
        func encoded(_ world: WorldSnapshot, _ command: String) throws -> Int? {
            let request = DriveRequest(action: command, dx: 0, dy: 0, sequence: 6,
                                       expectedVehicleID: world.vehicleControl?.target(for: command))
            let data = try JSONEncoder().encode(request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertFalse(json["expectedVehicleID"] is NSNull)
            return json["expectedVehicleID"] as? Int
        }
        XCTAssertEqual(try encoded(start, "enter"), 12)
        XCTAssertEqual(try encoded(start, "enter_passenger"), 14)
        XCTAssertNil(try encoded(start, "step"))
        XCTAssertNil(try encoded(snapshot(), "enter"))
    }

    func testDeniedVehicleInputRequiresStateButNeverRetriesBoarding() {
        let denied = GameFailure(code: 403, text: "Нет доступной машины.", reason: nil)
        XCTAssertTrue(denied.invalidatesState(operation: "drive"))
        XCTAssertFalse(denied.invalidatesState(operation: "chat"))
        XCTAssertFalse(denied.invalidatesState(operation: "state"))
        XCTAssertFalse(ChatDelivery.ambiguous(denied))
        let changed = GameFailure(code: 409, text: "Машина больше недоступна.", reason: nil)
        XCTAssertTrue(changed.invalidatesState(operation: "drive"))
        XCTAssertTrue(changed.invalidatesState(operation: "dialog"))
        XCTAssertFalse(GameFailure(code: 429, text: "", reason: nil).invalidatesState(operation: "drive"))
    }

    func testVehicleChoicesRevalidateAvailabilityIdentityAndSeat() throws {
        let walking = try snapshot(), driver = try snapshot(car: 5)
        var actions = WorldActionQueue()
        actions.enqueue(.enter, in: walking, now: 0)
        XCTAssertNil(actions.take(in: try snapshot(canEnter: false), now: 0.1))
        actions.enqueue(.exit, in: driver, now: 1)
        XCTAssertNil(actions.take(in: try snapshot(car: 8), now: 1.1))
        actions.enqueue(.exit, in: driver, now: 2)
        XCTAssertNil(actions.take(in: try snapshot(car: 5, seat: 1), now: 2.1))
    }
}
