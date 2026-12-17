import XCTest
@testable import BastionCore

final class ServerOverridesTests: XCTestCase {
    private let servers = Catalog.servers("""
        server = One | one.example | 7777 | First
        server = Two | two.example | 7778 | Second
        """)
    private let local = ServerEndpoint(host: "GAME.local", port: "7777")!

    func testOverrideKeepsCatalogIdentityAndRequiresManualAPI() {
        let server = servers[1]
        var overrides = ServerOverrides()
        XCTAssertTrue(overrides.apply([server.id: local], servers: servers))
        XCTAssertEqual(overrides.saved, ["two.example:7778": "game.local:7777"])

        var restored = ServerOverrides(saved: overrides.saved, servers: servers)
        let rows = restored.choices(servers, custom: nil)
        XCTAssertEqual(rows, servers)
        XCTAssertEqual(restored.selection(server.id, in: rows)?.id, "two.example:7778")
        XCTAssertEqual(restored.endpoint(for: server), local)
        XCTAssertEqual(restored.connectionServer(for: server).id, "game.local:7777")
        XCTAssertFalse(restored.allowsPublishedEndpoint(for: server, servers: servers))
        XCTAssertTrue(restored.allowsPublishedEndpoint(for: servers[0], servers: servers))

        XCTAssertTrue(restored.apply([server.id: server.endpoint], servers: servers))
        XCTAssertTrue(restored.saved.isEmpty)
        XCTAssertEqual(restored.connectionServer(for: server), server)
        XCTAssertTrue(restored.allowsPublishedEndpoint(for: server, servers: servers))
    }

    func testConflictsRejectTheEntireEdit() {
        let first = servers[0], second = servers[1]
        var overrides = ServerOverrides()
        XCTAssertTrue(overrides.apply([first.id: local], servers: servers))
        XCTAssertFalse(overrides.apply([second.id: local], servers: servers))
        XCTAssertFalse(overrides.apply([first.id: second.endpoint, second.id: first.endpoint], servers: servers))
        XCTAssertFalse(overrides.apply([first.id: first.endpoint, "obsolete": local], servers: servers))
        XCTAssertEqual(overrides.entries, [first.id: local])
    }

    func testCustomAddressIsSelectedOnceAndCanBeRestored() {
        let custom = GameServer(name: "Custom", endpoint: local, detail: "")
        var overrides = ServerOverrides()
        XCTAssertFalse(overrides.allowsPublishedEndpoint(for: custom, servers: servers))
        XCTAssertTrue(overrides.apply([servers[1].id: local], servers: servers))
        let rows = overrides.choices(servers, custom: custom)
        XCTAssertEqual(rows, servers)
        XCTAssertEqual(overrides.selection(custom.id, in: rows), servers[1])
        XCTAssertTrue(overrides.apply([servers[1].id: servers[1].endpoint], servers: servers))
        XCTAssertEqual(overrides.choices(servers, custom: custom), servers + [custom])
    }

    func testRestoreRejectsStaleMalformedAndAmbiguousAddresses() {
        let first = servers[0], second = servers[1]
        let saved = [first.id: local.address, second.id: "bad.host:0", "removed": "removed.local:7777"]
        XCTAssertEqual(ServerOverrides(saved: saved, servers: servers).entries, [first.id: local])
        let conflict = [first.id: local.address, second.id: "GAME.LOCAL:7777"]
        XCTAssertTrue(ServerOverrides(saved: conflict, servers: servers).entries.isEmpty)
        let updated = servers + [GameServer(name: "New", endpoint: local, detail: "")]
        XCTAssertTrue(ServerOverrides(saved: saved, servers: updated).entries.isEmpty)
    }

    func testPasswordRequirementSurvivesOnlyForTheLockedAddress() {
        var locked = ServerQueryStatus()
        locked.receive(ServerInfo(players: 2, capacity: 7, name: "One", latencyMS: 5, hasPassword: true))
        locked.state = .checking
        XCTAssertTrue(locked.requiresPassword)
        locked.receive(nil)
        XCTAssertEqual(locked.state, .noReply)
        XCTAssertTrue(locked.requiresPassword)
        XCTAssertFalse(ServerQueryStatus().requiresPassword)
        locked.receive(ServerInfo(players: 2, capacity: 7, name: "One", latencyMS: 5, hasPassword: false))
        XCTAssertFalse(locked.requiresPassword)
    }

    @MainActor func testProbesDeduplicateAddressesAndBoundBlockingWork() async {
        let endpoints = (1...12).map { ServerEndpoint(host: "test.local", port: String($0))! }
        let reader = ProbeReader()
        var completed: [ServerEndpoint] = []
        await ServerProbe.run(endpoints + endpoints, read: { reader.read($0) }) { endpoint, info in
            XCTAssertEqual(info?.name, endpoint.address)
            completed.append(endpoint)
        }
        XCTAssertEqual(Set(completed), Set(endpoints))
        XCTAssertEqual(completed.count, endpoints.count)
        XCTAssertLessThanOrEqual(reader.peak, ServerProbe.concurrency)
    }
}

private final class ProbeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private(set) var peak = 0

    func read(_ endpoint: ServerEndpoint) -> ServerInfo {
        lock.lock()
        running += 1
        peak = max(peak, running)
        lock.unlock()
        Thread.sleep(forTimeInterval: 0.005)
        lock.lock()
        running -= 1
        lock.unlock()
        return ServerInfo(players: 1, capacity: 7, name: endpoint.address, latencyMS: 5, hasPassword: false)
    }
}
