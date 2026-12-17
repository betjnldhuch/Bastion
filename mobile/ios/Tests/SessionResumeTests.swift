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
