import XCTest
@testable import BastionCore

final class OnlineStatusTests: XCTestCase {
    let endpoint = ServerEndpoint(host: "example.test", port: "7777")!
    let locked = ServerInfo(players: 3, capacity: 10, name: "Test", latencyMS: 95, hasPassword: true)

    func testRetryAfterOneTimeout() {
        var limits = [Int32]()
        let result = ServerProbe.readStatus(endpoint) { _, limit in
            limits.append(limit)
            if limits.count == 1 { throw QueryError.timeout }
            return self.locked
        }
        XCTAssertEqual(limits, [1500, 1800])
        XCTAssertEqual(result, locked)
    }

    func testNoExtraRequests() {
        for error in [QueryError.timeout, .connection, .response, .address] {
            var calls = 0
            let result = ServerProbe.readStatus(endpoint) { _, _ in
                calls += 1
                throw error
            }
            XCTAssertNil(result)
            XCTAssertEqual(calls, error == .timeout ? 2 : 1)
        }
    }

    func testRefreshKeepsLastSampleForOneMissAndPreservesLock() {
        var status = ServerQueryStatus()
        status.begin()
        XCTAssertEqual(status.state, .checking)
        status.receive(locked, now: 1)
        status.begin()
        XCTAssertEqual(status.state, .received(locked))
        status.receive(nil, now: 14)
        XCTAssertEqual(status.state, .previous(locked))
        status.begin()
        status.receive(nil, now: 23)
        XCTAssertEqual(status.state, .noReply)
        XCTAssertTrue(status.requiresPassword)
        status.receive(locked, now: 30)
        XCTAssertEqual(status.state, .received(locked))
        status.receive(nil, now: 60)
        XCTAssertEqual(status.state, .noReply)
    }
}
