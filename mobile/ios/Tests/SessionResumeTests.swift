import Foundation
import XCTest
@testable import BastionCore

final class SessionResumeTests: XCTestCase {
    func testNewViewRejectsOldGestureWithoutResettingFastDriving() throws {
        func sample(x: Int = 0, z: Int = 0, dimension: Int = 0, interior: Int = 0,
                    driving: Bool = false, spawned: Bool = true) throws -> WorldSnapshot {
            let drive = driving ? #"{"vehicleID":3,"seat":0,"canEnter":false,"canControl":true}"# : "null"
            let data = """
            {"nick":"Ivan_Petrov","x":\(x),"y":0,"z":\(z),"spawned":\(spawned),
             "virtualWorld":\(dimension),"interior":\(interior),"canMove":true,"drive":\(drive),
             "sequence":8,"messages":[],"nearby":[]}
            """
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(data.utf8))
        }
        let start = try sample()
        XCTAssertFalse(try sample(x: 10).startsNewView(after: start))
        XCTAssertTrue(try sample(x: 11).startsNewView(after: start))
        XCTAssertTrue(try sample(z: 11).startsNewView(after: start))
        XCTAssertTrue(try sample(dimension: 1).startsNewView(after: start))
        XCTAssertTrue(try sample(interior: 2).startsNewView(after: start))
        XCTAssertTrue(try sample(spawned: false).startsNewView(after: start))
        let driver = try sample(driving: true)
        XCTAssertFalse(try sample(x: 45, driving: true).startsNewView(after: driver))
        XCTAssertTrue(try sample(dimension: 1, driving: true).startsNewView(after: driver))
        var cycle = ControlCycle()
        let old = cycle.id
        let moved = try sample(z: 12)
        if moved.startsNewView(after: start) { cycle.invalidate() }
        var release = MovementRelease()
        release.schedule(MovementContext(start))
        XCTAssertEqual(release.take(in: moved, busy: false, needsRefresh: false), .walk)
        XCTAssertNil(release.take(in: moved, busy: false, needsRefresh: false))
        release.schedule(MovementContext(start))
        XCTAssertNil(release.take(in: try sample(interior: 1), busy: false, needsRefresh: false))
        XCTAssertFalse(release.pending)
        XCTAssertFalse(cycle.accepts(old))
        cycle.finishReset()
        XCTAssertFalse(cycle.accepts(old))
        XCTAssertTrue(cycle.accepts(cycle.id))
    }

    func testRotationDuringDriveWaitsForNeutralAndRejectsOldPedal() throws {
        let driver = try world(driving: true)
        var cycle = ControlCycle()
        let held = cycle.id
        var release = MovementRelease()
        cycle.invalidate()
        release.schedule(MovementContext(driver))
        XCTAssertFalse(cycle.accepts(held))
        XCTAssertNil(release.take(in: driver, busy: true, needsRefresh: false))
        cycle.finishReset()
        XCTAssertFalse(cycle.accepts(held))
        XCTAssertTrue(cycle.accepts(cycle.id))
        XCTAssertEqual(release.take(in: driver, busy: false, needsRefresh: false), .drive)
        XCTAssertNil(release.take(in: driver, busy: false, needsRefresh: false))
    }

    func testFastRefreshCannotResumeHeldControlsOrAcceptOldRelease() {
        var input = ControlCycle()
        let oldTouch = input.id
        XCTAssertTrue(input.accepts(oldTouch))
        input.invalidate()
        XCTAssertFalse(input.accepts(oldTouch))
        input.invalidate()
        XCTAssertTrue(input.pendingReset)
        input.finishReset()
        XCTAssertFalse(input.accepts(oldTouch))
        let newTouch = input.id
        XCTAssertTrue(input.accepts(newTouch))
        input.finishReset()
        XCTAssertTrue(input.accepts(newTouch))
    }

    func testNetworkRefreshAcceptsOnlyCurrentStateInActiveSession() {
        var session = SessionResume.playing
        XCTAssertFalse(session.confirm(sequence: 7, previous: 8))
        XCTAssertTrue(session.confirm(sequence: 8, previous: 8))
        session = .paused(.walk)
        XCTAssertFalse(session.confirm(sequence: 9, previous: 8))
        XCTAssertEqual(session, .paused(.walk))
        session.activate()
        XCTAssertFalse(session.confirm(sequence: 7, previous: 8))
        XCTAssertEqual(session, .checking)
        XCTAssertTrue(session.confirm(sequence: 9, previous: 8))
        XCTAssertEqual(session, .playing)
        session = .disconnected
        XCTAssertFalse(session.confirm(sequence: 10, previous: 9))
    }

    private func world(walking: Bool = false, driving: Bool = false) throws -> WorldSnapshot {
        let json = """
        {"nick":"Ivan_Petrov","x":1743,"y":-1862,"z":13.58,"spawned":true,
         "sequence":8,"messages":[],"nearby":[],"canMove":\(walking),
         "drive":{"canEnter":false,"canControl":\(driving)}}
        """
        return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
    }

    func testHeldTouchesAreScopedToSeatSceneAndAuthority() throws {
        func sample(_ seat: Int, _ interior: Int, _ canControl: Bool, _ x: Int) throws -> WorldSnapshot {
            let json = """
            {"nick":"Ivan_Petrov","x":\(x),"y":0,"z":1,"spawned":true,
             "sequence":8,"messages":[],"nearby":[],"interior":\(interior),
             "drive":{"vehicleID":3,"seat":\(seat),"canEnter":false,"canControl":\(canControl)}}
            """
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        }
        let driver = MovementContext(try sample(0, 0, true, 0))
        XCTAssertEqual(driver.mode, .buttons)
        XCTAssertTrue(driver.accepts(try sample(0, 0, true, 6), playing: true))
        XCTAssertFalse(driver.accepts(try sample(0, 0, true, 6), playing: false))
        XCTAssertFalse(driver.accepts(try sample(0, 1, true, 6), playing: true))
        XCTAssertFalse(driver.accepts(try sample(0, 0, false, 6), playing: true))
        let passenger = try sample(1, 0, true, 6)
        XCTAssertFalse(driver.accepts(passenger, playing: true))
        XCTAssertEqual(MovementContext(passenger).mode, .none)
        XCTAssertEqual(MovementContext(try world(walking: true)).mode, .walk)
    }

    func testMenuSuppressesHeldDriveButtonsButAllowsNeutralPacket() throws {
        var input = DriveInput()
        input.set(.gas, pressed: true)
        input.set(.left, pressed: true)
        XCTAssertEqual(input.packet(playing: true)?.pedal, 1)
        XCTAssertNil(input.packet(playing: false))
        let driver = try world(driving: true)
        var release = MovementRelease()
        release.schedule(MovementContext(driver))
        XCTAssertNil(release.take(in: driver, busy: true, needsRefresh: false))
        XCTAssertNil(release.take(in: driver, busy: false, needsRefresh: true))
        XCTAssertTrue(release.pending)
        XCTAssertEqual(release.take(in: driver, busy: false, needsRefresh: false), .drive)
        XCTAssertNil(release.take(in: driver, busy: false, needsRefresh: false))
    }

    func testReleaseWaitsForFreshStateAndNeverTransfersToAnotherScene() throws {
        func sample(_ vehicle: Int, seat: Int = 0, interior: Int = 0, scene: Int = 0,
                    sequence: Int = 8, legacy: Bool = false) throws -> WorldSnapshot {
            let field = legacy ? "testDrive" : "drive"
            let json = """
            {"nick":"Ivan_Petrov","x":1,"y":0,"z":1,"spawned":true,
             "sequence":\(sequence),"messages":[],"nearby":[],"interior":\(interior),"virtualWorld":\(scene),
             "\(field)":{"vehicleID":\(vehicle),"seat":\(seat),"canEnter":false,"canControl":true}}
            """
            return try JSONDecoder().decode(WorldSnapshot.self, from: Data(json.utf8))
        }
        let driver = MovementContext(try sample(3))
        var release = MovementRelease()
        let changed = try [sample(4), sample(3, seat: 1), sample(3, interior: 2),
                           sample(3, scene: 1), sample(3, legacy: true), world(walking: true)]
        for snapshot in changed {
            release.schedule(driver)
            XCTAssertNil(release.take(in: snapshot, busy: false, needsRefresh: false))
            XCTAssertFalse(release.pending)
        }
        release.schedule(driver)
        XCTAssertEqual(release.take(in: try sample(3, sequence: 10), busy: false, needsRefresh: false), .drive)
        let stick = try sample(3, legacy: true)
        release.schedule(MovementContext(stick))
        XCTAssertEqual(release.take(in: stick, busy: false, needsRefresh: false), .drive)
        let player = try world(walking: true)
        release.schedule(MovementContext(player))
        XCTAssertNil(release.take(in: player, busy: false, needsRefresh: true))
        XCTAssertEqual(release.take(in: player, busy: false, needsRefresh: false), .walk)
        release.schedule(MovementContext(player))
        release.cancel()
        XCTAssertNil(release.take(in: player, busy: false, needsRefresh: false))
    }

    func testStickReversalDropsOnlyUnsentStopAndKeepsFinalRelease() throws {
        let player = try world(walking: true)
        let car = try JSONDecoder().decode(WorldSnapshot.self, from: Data("""
        {"nick":"Ivan_Petrov","x":1,"y":0,"z":1,"spawned":true,
         "sequence":8,"messages":[],"nearby":[],"interior":0,"virtualWorld":0,
         "testDrive":{"vehicleID":3,"seat":0,"canEnter":false,"canControl":true}}
        """.utf8))
        let forward = try XCTUnwrap(WalkIntent(x: 0, down: -1))
        let reverse = try XCTUnwrap(WalkIntent(x: 0, down: 1))
        let center = WalkIntent(x: 0.02, down: 0.01)
        XCTAssertNil(center)
        for snapshot in [player, car] {
            let context = MovementContext(snapshot)
            var release = MovementRelease()
            release.updateStick(context, from: forward, to: center)
            XCTAssertTrue(release.pending)
            XCTAssertNil(release.take(in: snapshot, busy: true, needsRefresh: false))
            release.updateStick(context, from: center, to: reverse)
            XCTAssertFalse(release.pending)
            XCTAssertNil(release.take(in: snapshot, busy: false, needsRefresh: false))
            release.updateStick(context, from: reverse, to: nil)
            release.updateStick(context, from: nil, to: nil)
            XCTAssertNil(release.take(in: snapshot, busy: false, needsRefresh: true))
            XCTAssertEqual(release.take(in: snapshot, busy: false, needsRefresh: false),
                           context.mode == .walk ? .walk : .drive)
            XCTAssertNil(release.take(in: snapshot, busy: false, needsRefresh: false))
        }
        var release = MovementRelease()
        release.schedule(MovementContext(player))
        release.updateStick(MovementContext(car), from: nil, to: forward)
        XCTAssertEqual(release.take(in: player, busy: false, needsRefresh: false), .walk)
    }

    func testInterruptionStopsOnceAndRequiresFreshStateEvenWithoutBackground() throws {
        let player = try world(walking: true)
        var session = SessionResume.playing
        session.pause(world: player, moving: true)
        XCTAssertEqual(session.takeStop(), .walk)
        XCTAssertNil(session.takeStop())
        session.activate()
        XCTAssertEqual(session, .checking)
        session.confirm(sequence: 7, previous: player.sequence)
        XCTAssertEqual(session, .checking)
        session.confirm(sequence: 8, previous: player.sequence)
        XCTAssertEqual(session, .playing)
        XCTAssertNil(session.takeStop())
    }

    func testBackgroundPreservesPendingStopButNeverReplaysDrivingInput() throws {
        let driver = try world(driving: true)
        var session = SessionResume.playing
        session.pause(world: driver, moving: true)
        session.pause(world: driver, moving: false)
        XCTAssertEqual(session.takeStop(), .drive)
        session.pause(world: driver, moving: true)
        XCTAssertNil(session.takeStop())
        session.activate()
        session.confirm(sequence: 9, previous: driver.sequence)
        XCTAssertEqual(session, .playing)
        XCTAssertNil(session.takeStop())
    }

    func testSecondInterruptionRejectsPreviousWakeAndDiscardsUnsentStop() throws {
        let player = try world(walking: true)
        var session = SessionResume.playing
        session.pause(world: player, moving: true)
        session.activate()
        XCTAssertNil(session.takeStop())
        session.pause(world: player, moving: false)
        session.confirm(sequence: 9, previous: player.sequence)
        XCTAssertEqual(session, .paused(nil))
        session.activate()
        XCTAssertEqual(session, .checking)
    }

    func testNoInputForPassengerOrIdlePlayer() throws {
        var session = SessionResume.playing
        session.pause(world: try world(), moving: true)
        XCTAssertNil(session.takeStop())
        session.activate()
        session.confirm(sequence: 8, previous: 8)
        session.pause(world: try world(walking: true), moving: false)
        XCTAssertNil(session.takeStop())
    }

    func testExpiredOrExplicitlyClosedSessionCannotBeResumedByALateSnapshot() throws {
        let player = try world(walking: true)
        var session = SessionResume.playing
        session.pause(world: player, moving: true)
        session.activate()
        XCTAssertTrue(session.pending)
        session = .disconnected
        session.confirm(sequence: 10, previous: 8)
        session.pause(world: player, moving: true)
        session.activate()
        XCTAssertFalse(session.pending)
        XCTAssertEqual(session, .disconnected)
        XCTAssertNil(session.takeStop())
    }
}
