import Foundation
import XCTest
@testable import BastionCore

final class InteractionTests: XCTestCase {
    func testUnconfirmedChatRequiresExplicitRetryForSameDraft() {
        var delivery = ChatDelivery()
        let sent = UUID(), changed = UUID()
        XCTAssertTrue(delivery.permits(sent, confirmation: nil))
        delivery.lostReply(for: sent)
        XCTAssertFalse(delivery.permits(sent, confirmation: nil))
        XCTAssertTrue(delivery.permits(sent, confirmation: sent))
        XCTAssertFalse(delivery.permits(changed, confirmation: sent))
        XCTAssertTrue(delivery.permits(changed, confirmation: nil))
        delivery.accepted(changed)
        XCTAssertTrue(delivery.needsConfirmation(for: sent))
        delivery.accepted(sent)
        XCTAssertFalse(delivery.permits(sent, confirmation: sent))
        XCTAssertFalse(delivery.needsConfirmation(for: sent))
    }

    func testChatDistinguishesMissingReplyFromRejection() {
        XCTAssertTrue(ChatDelivery.ambiguous(URLError(.networkConnectionLost)))
        XCTAssertTrue(ChatDelivery.ambiguous(URLError(.timedOut)))
        for code in [400, 401, 403, 409, 429, 408, 500, 502, 504] {
            let error = GameFailure(code: code, text: "", reason: nil)
            XCTAssertEqual(ChatDelivery.ambiguous(error), code == 408 || code >= 500)
        }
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
        for stale in try [snapshot(world: 2), snapshot(interior: 4), snapshot(spawned: false),
                          snapshot(canKey: false), snapshot(car: 44)] {
            actions.enqueue(.key(.secondary), in: world, now: 3)
            XCTAssertNil(actions.take(in: stale, now: 3.1))
            XCTAssertFalse(actions.pending)
        }
    }

    func testDriverAndPassengerHaveDifferentActions() throws {
        let walking = try snapshot(), driver = try snapshot(car: 5), rider = try snapshot(car: 5, seat: 1)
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
