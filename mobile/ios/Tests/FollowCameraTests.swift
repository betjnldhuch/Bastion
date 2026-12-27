import Foundation
import XCTest
@testable import BastionCore

final class FollowCameraTests: XCTestCase {
    private let desired = FollowCameraOffset(back: 4.5, up: 1.3)

    func testPinchKeepsSeparateFootAndVehicleDistancesAndRespectsWalls() {
        let start = FollowZoom()
        XCTAssertEqual(start.radius(driving: false), 3.8, accuracy: 0.001)
        XCTAssertEqual(start.pinched(2).radius(driving: false), 4.7 / 1.75, accuracy: 0.001)
        XCTAssertEqual(start.pinched(0.5).radius(driving: false), 4.7 / 0.6, accuracy: 0.001)
        XCTAssertEqual(start.radius(driving: true), 10.5, accuracy: 0.001)
        XCTAssertEqual(start.pinched(1.5).pinched(1 / 1.5).factor, 1, accuracy: 0.0001)
        XCTAssertEqual(start.pinched(.nan), start)
        XCTAssertEqual(start.pinched(0), start)
        XCTAssertEqual(start.pinched(.infinity), start)
        for driving in [false, true] {
            let close = start.pinched(100).radius(driving: driving)
            let far = start.pinched(0.01).radius(driving: driving)
            XCTAssertGreaterThan(close, driving ? 3.8 : 2.15)
            XCTAssertLessThan(close, start.radius(driving: driving))
            let arm = FollowCameraOffset(back: far, up: 0)
            XCTAssertEqual(arm.resolved(driving: driving) { _ in .init(5) }.distance, 4.75, accuracy: 0.001)
            XCTAssertEqual(arm.resolved(driving: driving) { _ in nil }.distance, far, accuracy: 0.001)
        }
    }

    #if DEBUG
    func testRenderedHeadingAndDistanceIgnoreHeightAndReturnToZeroYaw() {
        var sample = CameraRollSamples()
        sample.recordPose(right: SIMD4(0, 0, 1, 0), up: SIMD4(0, 1, 0, 0), position: SIMD4(-3.8, 1, 0, 1))
        XCTAssertEqual(sample.yawDegrees, -90, accuracy: 0.001)
        XCTAssertEqual(sample.horizontalDistance, 3.8, accuracy: 0.001)
        sample.recordPose(right: SIMD4(1, 0, 0, 0), up: SIMD4(0, 1, 0, 0), position: SIMD4(0, 2, 2.58, 1))
        XCTAssertEqual(sample.yawDegrees, 0, accuracy: 0.001)
        XCTAssertEqual(sample.horizontalDistance, 2.58, accuracy: 0.001)
        XCTAssertEqual(sample.count, 2)
        XCTAssertNil(sample.firstFailure)
    }

    func testSingleRolledFrameStaysVisibleAfterCameraReturnsToLevel() {
        var trace = CameraRollSamples()
        for _ in 0..<20 { trace.record(rightY: 0, upY: 1) }
        XCTAssertNil(trace.firstFailure)
        let angle = -Float.pi / 180
        trace.record(rightY: sin(angle), upY: cos(angle))
        for _ in 0..<60 { trace.record(rightY: 0, upY: 1) }
        XCTAssertEqual(trace.count, 81)
        XCTAssertEqual(trace.firstFailure, 21)
        XCTAssertEqual(trace.peak, 1, accuracy: 0.0001)
        trace.record(rightY: 0, upY: 0)
        XCTAssertEqual(trace.undefinedCount, 1)
        XCTAssertEqual(trace.firstFailure, 21)
    }

    func testStationIgnoresPlaceholdersAndRetainsOneFramePeerTilt() {
        let up = SIMD3<Float>(0, 1, 0)
        var trace = CameraRollSamples()
        trace.record(rightY: 0, upY: 1)
        trace.recordSkins([up, up])
        XCTAssertEqual(trace.skinFrames, 0)
        trace.recordSkins([up, up * 2, up])
        XCTAssertNil(trace.firstSkinFailure)
        trace.record(rightY: 0, upY: 1)
        trace.recordSkins([up, SIMD3(1, 0, 0), up])
        trace.record(rightY: 0, upY: 1)
        trace.recordSkins([up, up, up])
        XCTAssertEqual(trace.skinFrames, 3)
        XCTAssertEqual(trace.firstSkinFailure, 2)
        XCTAssertNil(trace.firstFailure)
    }

    func testUndefinedHorizonCannotPassAsLevel() {
        var trace = CameraRollSamples()
        trace.record(rightY: 0, upY: 0)
        trace.record(rightY: 0, upY: 1)
        XCTAssertEqual(trace.firstFailure, 1)
        XCTAssertEqual(trace.undefinedCount, 1)
        XCTAssertEqual(trace.peak, 0)
    }
    #endif

    func testRollUsesProjectedVerticalAtDifferentPitches() throws {
        XCTAssertNil(LevelCameraFrame.rollDegrees(rightY: 0, upY: 0))
        XCTAssertNil(LevelCameraFrame.rollDegrees(rightY: .nan, upY: 1))
        XCTAssertNil(LevelCameraFrame.rollDegrees(rightY: 0, upY: .infinity))
        for scale: Float in [1, 0.7, 0.005] {
            for degrees: Float in [-90, -12, 0, 0.5, 36, 90, 179] {
                let angle = degrees * .pi / 180
                let measured = LevelCameraFrame.rollDegrees(rightY: sin(angle) * scale, upY: cos(angle) * scale)
                XCTAssertEqual(try XCTUnwrap(measured), degrees, accuracy: 0.001)
            }
        }
    }

    func testNoRollAcrossYawAndNearVerticalWallAvoidance() {
        func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
            a.x * b.x + a.y * b.y + a.z * b.z
        }
        let arms = [desired, FollowCameraOffset(back: 10, up: 3.8),
                    FollowCameraOffset(back: 0.01, up: 2.15), FollowCameraOffset(back: 0, up: 2.15),
                    FollowCameraOffset(back: 12, up: 11.75), FollowCameraOffset(back: 24, up: 18),
                    FollowCameraOffset(back: 1, up: 0)]
        for arm in arms {
            for degree in -360...360 {
                let yaw = Float(degree) * .pi / 180
                let frame = LevelCameraFrame(yaw: yaw, arm: arm)
                let offset = SIMD3(arm.back * sin(yaw), arm.up, arm.back * cos(yaw))
                XCTAssertEqual(frame.right.y, 0)
                XCTAssertGreaterThanOrEqual(frame.up.y, 0)
                XCTAssertEqual(dot(frame.right, frame.up), 0, accuracy: 0.00001)
                XCTAssertEqual(dot(frame.right, frame.right), 1, accuracy: 0.00001)
                XCTAssertEqual(dot(frame.up, frame.up), 1, accuracy: 0.00001)
                XCTAssertEqual(dot(offset, frame.up), 0, accuracy: 0.00001)
                XCTAssertEqual(dot(offset, frame.right), 0, accuracy: 0.00001)
                XCTAssertEqual(dot(offset, frame.backward), arm.distance, accuracy: 0.00001)
            }
        }
    }

    func testOpenSpaceAndDistantWallNeedOneRay() {
        var calls = 0
        XCTAssertEqual(desired.resolved(driving: false) { _ in calls += 1; return nil }, desired)
        let wall = desired.resolved(driving: false) { _ in calls += 1; return .init(3.5) }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(wall.distance, 3.25, accuracy: 0.001)
        XCTAssertEqual(wall.back / wall.up, desired.back / desired.up, accuracy: 0.001)
    }

    func testCloseWallRaisesCameraOnSameSide() {
        for driving in [true, false] {
            for wall: Float in [0.25, 0.4, 0.7, 1.2, 1.9] {
                var calls = 0
                let result = desired.resolved(driving: driving) { ray in
                    calls += 1
                    return ray.back > wall ? .init(ray.distance * wall / ray.back) : nil
                }
                XCTAssertEqual(calls, 2)
                XCTAssertLessThan(result.back, wall)
                XCTAssertGreaterThan(result.back, 0)
                XCTAssertEqual(result.distance, driving ? 3.8 : 2.15, accuracy: 0.001)
            }
        }
    }

    func testStationCanopyKeepsZoomAndYawOnFirstSwipe() {
        let orbit = CameraOrbit(heading: 0).dragged(right: 390 * 0.44, down: 844 * 0.15)
        XCTAssertEqual(orbit.heading, -48.048, accuracy: 0.001)
        let pitch = Float(orbit.elevation) * .pi / 180
        let ceiling: Float = 0.80893
        for normalY: Float in [-1, 1] {
            for driving in [false, true] {
                for scale in [0.6, 1.0, 1.75] {
                    let radius = FollowZoom().pinched(scale).radius(driving: driving)
                    let ray = FollowCameraOffset(back: radius * cos(pitch), up: radius * sin(pitch))
                    var calls = 0
                    let resolved = ray.resolved(driving: driving) { sample in
                        calls += 1
                        guard sample.up >= ceiling else { return nil }
                        return .init(ceiling * sample.distance / sample.up, normalY: normalY)
                    }
                    XCTAssertEqual(calls, 2)
                    XCTAssertEqual(resolved.focusHeight, ray.focusHeight)
                    XCTAssertEqual(resolved.distance, radius, accuracy: 0.001)
                    XCTAssertEqual(resolved.up, ceiling - 0.25, accuracy: 0.001)
                    let yaw = Float(orbit.heading) * .pi / 180
                    let frame = LevelCameraFrame(yaw: yaw, arm: resolved)
                    XCTAssertEqual(atan2(frame.backward.x, frame.backward.z), yaw, accuracy: 0.001)
                    XCTAssertEqual(frame.right.y, 0)
                    XCTAssertEqual(ray.resolved(driving: driving) { _ in nil }, ray)
                }
            }
        }
    }

    func testCanopyStillChecksWallBehindPlayerAndKeepsLongerClearView() {
        let arm = FollowCameraOffset(back: 3, up: 2)
        for wall: Float in [1.4, 2.8, 4] {
            var calls = 0
            let result = arm.resolved(driving: false) { ray in
                calls += 1
                let top = Float(0.8) / ray.up
                let side = wall / ray.back
                if min(top, side) > 1 { return nil }
                return .init(ray.distance * min(top, side), normalY: top < side ? -1 : 0)
            }
            XCTAssertEqual(calls, wall == 1.4 ? 3 : 2)
            XCTAssertLessThan(result.back, wall)
            XCTAssertLessThan(result.up, 0.8)
            XCTAssertGreaterThanOrEqual(result.distance, arm.distance * 0.4 - 0.251)
            if wall == 1.4 {
                XCTAssertEqual(result.distance, arm.distance * 0.4 - 0.25, accuracy: 0.001)
            } else if wall == 2.8 {
                XCTAssertGreaterThan(result.back, 2.5)
            } else {
                XCTAssertEqual(result.distance, arm.distance, accuracy: 0.001)
            }
        }
    }

    func testCanopyEdgeDoesNotDiscardClearLiftAboveVehicle() {
        let angle: Float = 65 * .pi / 180
        let arm = FollowCameraOffset(back: 10.5 * cos(angle), up: 10.5 * sin(angle))
        var calls = 0
        let result = arm.resolved(driving: true) { ray in
            calls += 1
            let roof = Float(0.809) / ray.up
            if roof <= 1, ray.back * roof >= 0.2 {
                return .init(roof * ray.distance, normalY: -1)
            }
            return ray.back > 2.83 ? .init(ray.distance * 2.83 / ray.back) : nil
        }
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(result.distance, 3.8, accuracy: 0.001)
        XCTAssertLessThan(result.back * 0.809 / result.up, 0.2)
    }

    func testNearCeilingLeavesLastProbeForLowerFocusInsideConfinedRoom() {
        for driving in [true, false] {
            var heights = [Float]()
            let result = desired.resolved(driving: driving) { ray in
                heights.append(ray.focusHeight)
                return ray.focusHeight == 0 ? nil : .init(0.7, normalY: 0.9)
            }
            XCTAssertEqual(heights, [0.5, 0.5, 0])
            XCTAssertEqual(result.focusHeight, 0)
            XCTAssertEqual(result.distance, driving ? 3.8 : 2.15, accuracy: 0.001)
        }
    }

    func testLowRoofAndWallConstrainBothSegments() {
        let result = desired.resolved(driving: false) { ray in
            let ratio = min(Float(0.4) / ray.back, Float(0.9) / ray.up)
            return ratio < 1 ? .init(ratio * ray.distance) : nil
        }
        XCTAssertLessThan(result.back, 0.4)
        XCTAssertLessThan(result.up, 0.9)
        XCTAssertGreaterThan(result.up, 0.5)
    }

    func testSurroundedShoulderUsesLowerSightlineAndChecksItsWall() {
        for driving in [true, false] {
            var heights = [Float]()
            let result = desired.resolved(driving: driving) { ray in
                heights.append(ray.focusHeight)
                return .init(ray.focusHeight == 0 ? 1.8 : 0.4)
            }
            XCTAssertEqual(heights, [0.5, 0.5, 0])
            XCTAssertEqual(result.focusHeight, 0)
            XCTAssertEqual(result.back, 1.55, accuracy: 0.001)
            XCTAssertEqual(result.up, 0)
        }
    }

    func testLowerObstacleDoesNotForceCameraCloser() {
        let result = desired.resolved(driving: false) { .init($0.focusHeight == 0 ? 0.1 : 0.4) }
        XCTAssertEqual(result.focusHeight, 0.5)
        XCTAssertEqual(result.distance, 0.2, accuracy: 0.001)
    }

    func testLowerBeamCannotMakeOriginalViewWorse() {
        var calls = 0
        let result = desired.resolved(driving: false) { _ in
            calls += 1
            return .init(calls == 1 ? 1.8 : 0.5)
        }
        XCTAssertEqual(result.distance, 1.55, accuracy: 0.001)
    }
}
