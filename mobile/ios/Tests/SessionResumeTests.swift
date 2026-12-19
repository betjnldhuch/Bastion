import Foundation
import XCTest
@testable import BastionCore

final class SessionResumeTests: XCTestCase {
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
        XCTAssertEqual(input.packet(playing: true, stopping: false)?.pedal, 1)
        XCTAssertNil(input.packet(playing: false, stopping: false))
        let stop = try XCTUnwrap(input.packet(playing: false, stopping: true))
        XCTAssertEqual(stop.steer, 0)
        XCTAssertEqual(stop.pedal, 0)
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
