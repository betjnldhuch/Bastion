import XCTest
@testable import BastionCore

final class FollowCameraTests: XCTestCase {
    private let desired = FollowCameraOffset(back: 4.5, up: 1.3)

    func testOpenSpaceAndDistantWallNeedOneRay() {
        var calls = 0
        XCTAssertEqual(desired.resolved(driving: false) { _ in calls += 1; return nil }, desired)
        let wall = desired.resolved(driving: false) { _ in calls += 1; return 3.5 }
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
                    return ray.back > wall ? ray.distance * wall / ray.back : nil
                }
                XCTAssertEqual(calls, 2)
                XCTAssertLessThan(result.back, wall)
                XCTAssertGreaterThan(result.back, 0)
                XCTAssertEqual(result.distance, driving ? 3.8 : 2.15, accuracy: 0.001)
            }
        }
    }

    func testLowRoofAndWallConstrainBothSegments() {
        let result = desired.resolved(driving: false) { ray in
            let ratio = min(Float(0.4) / ray.back, Float(0.9) / ray.up)
            return ratio < 1 ? ratio * ray.distance : nil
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
                return ray.focusHeight == 0 ? 1.8 : 0.4
            }
            XCTAssertEqual(heights, [0.5, 0.5, 0])
            XCTAssertEqual(result.focusHeight, 0)
            XCTAssertEqual(result.back, 1.55, accuracy: 0.001)
            XCTAssertEqual(result.up, 0)
        }
    }

    func testLowerObstacleDoesNotForceCameraCloser() {
        let result = desired.resolved(driving: false) { $0.focusHeight == 0 ? 0.1 : 0.4 }
        XCTAssertEqual(result.focusHeight, 0.5)
        XCTAssertEqual(result.distance, 0.2, accuracy: 0.001)
    }

    func testLowerBeamCannotMakeOriginalViewWorse() {
        var calls = 0
        let result = desired.resolved(driving: false) { _ in
            calls += 1
            return calls == 1 ? 1.8 : 0.5
        }
        XCTAssertEqual(result.distance, 1.55, accuracy: 0.001)
    }
}
