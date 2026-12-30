import XCTest
@testable import BastionCore

final class ServerOverridesTests: XCTestCase {
    private let servers = Catalog.servers("""
        server = One | one.example | 7777 | First
        server = Two | two.example | 7778 | Second
        """)
    private let local = ServerEndpoint(host: "GAME.local", port: "7777")!

    func testMovedSelectionRequiresUniquePublishedNamesAndNoManualRoutes() throws {
        var overrides = ServerOverrides()
        let old = servers[1]
        let moved = GameServer(name: old.name, endpoint: local, detail: "New")
        let name = try XCTUnwrap(overrides.publishedName(for: old, in: servers))
        let rows = [servers[0], moved]
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: name, servers: rows), moved.id)
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: nil, servers: rows), old.id)
        let duplicate = GameServer(name: name, endpoint: servers[0].endpoint, detail: "")
        XCTAssertNil(overrides.publishedName(for: old, in: [duplicate, old]))
        XCTAssertNil(overrides.publishedName(for: moved, in: servers))
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: name, servers: [duplicate, moved]), old.id)
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: name, servers: servers), old.id)
        XCTAssertTrue(overrides.apply([old.id: local], servers: servers))
        XCTAssertNil(overrides.publishedName(for: old, in: servers))
        var manual = ServerOverrides()
        XCTAssertTrue(manual.apply([moved.id: old.endpoint], servers: rows))
        XCTAssertEqual(manual.restoredID(old.id, publishedName: name, servers: rows), old.id)
    }

    func testMovedServerKeepsSelectionWhenOldAddressIsReassigned() throws {
        let old = servers[1]
        let replacement = GameServer(name: "Replacement", endpoint: old.endpoint, detail: "")
        let moved = GameServer(name: old.name, endpoint: local, detail: "Moved")
        let rows = [replacement, moved]
        var overrides = ServerOverrides()
        let name = try XCTUnwrap(overrides.publishedName(for: old, in: servers))
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: name, servers: rows), moved.id)
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: replacement.name, servers: rows), old.id)
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: nil, servers: rows), old.id)
        XCTAssertTrue(overrides.apply([old.id: servers[0].endpoint], servers: rows))
        XCTAssertEqual(overrides.restoredID(old.id, publishedName: name, servers: rows), old.id)
    }

    func testAddressOverrideAndDraftFollowOnlyTheOriginalCatalogRow() throws {
        let first = servers[0], second = servers[1]
        let legacy = ServerOverrides(saved: [first.id: local.address], servers: servers)
        let saved = legacy.scopedAddresses(for: servers)
        let edited = GameServer(name: first.name, endpoint: first.endpoint, detail: "Updated")
        let same = ServerOverrides(scoped: saved, servers: [second, edited])
        XCTAssertEqual(first.overrideKey, edited.overrideKey)
        XCTAssertEqual(same.endpoint(for: edited), local)
        XCTAssertFalse(same.allowsPublishedEndpoint(for: edited, servers: [edited, second]))

        let replacement = GameServer(name: second.name, endpoint: first.endpoint, detail: "")
        let moved = GameServer(name: first.name, endpoint: second.endpoint, detail: "")
        let rows = [replacement, moved]
        let restored = ServerOverrides(scoped: saved, servers: rows)
        XCTAssertNotEqual(first.overrideKey, replacement.overrideKey)
        XCTAssertNotEqual(first.overrideKey, moved.overrideKey)
        XCTAssertTrue(restored.entries.isEmpty)
        XCTAssertEqual(restored.endpoint(for: replacement), first.endpoint)
        XCTAssertEqual(restored.endpoint(for: moved), second.endpoint)

        let conflict = GameServer(name: "New", endpoint: local, detail: "")
        XCTAssertTrue(ServerOverrides(scoped: saved, servers: [first, conflict]).entries.isEmpty)
    }

    func testAddressIssuesPreserveOtherServerDuringSingleReset() throws {
        let one = servers[0], two = servers[1]
        var draft = [one.id: local, two.id: try XCTUnwrap(ServerEndpoint(input: "game.LOCAL:7777", separatePort: "7778"))]
        let duplicate = ServerOverrides.addressIssues(draft, servers: servers)
        XCTAssertTrue(try XCTUnwrap(duplicate[one.id]).contains(two.name))
        XCTAssertTrue(try XCTUnwrap(duplicate[two.id]).contains(one.name))
        draft[one.id] = one.endpoint
        XCTAssertTrue(ServerOverrides.addressIssues(draft, servers: servers).isEmpty)
        var saved = ServerOverrides()
        XCTAssertTrue(saved.apply(draft, servers: servers))
        XCTAssertEqual(saved.saved, [two.id: local.address])
        XCTAssertTrue(saved.allowsPublishedEndpoint(for: one, servers: servers))
        XCTAssertFalse(saved.allowsPublishedEndpoint(for: two, servers: servers))
    }

    func testAddressIssuesIdentifyReservedInvalidAndDistinctPorts() throws {
        let one = servers[0], two = servers[1]
        var draft = [one.id: two.endpoint, two.id: local]
        let reserved = ServerOverrides.addressIssues(draft, servers: servers)
        XCTAssertTrue(try XCTUnwrap(reserved[one.id]).contains(two.name))
        XCTAssertNil(reserved[two.id])
        draft[one.id] = ServerEndpoint(input: "game.local:", separatePort: "7778")
        XCTAssertEqual(Set(ServerOverrides.addressIssues(draft, servers: servers).keys), [one.id])
        draft[one.id] = ServerEndpoint(input: "game.local:7778", separatePort: "7777")
        XCTAssertTrue(ServerOverrides.addressIssues(draft, servers: servers).isEmpty)
        var saved = ServerOverrides()
        XCTAssertTrue(saved.apply(draft, servers: servers))
        XCTAssertTrue(saved.apply([one.id: local, two.id: draft[one.id]!], servers: servers))
    }

    func testCatalogCandidateDoesNotChangeActiveLoginOrCacheUntilAccepted() throws {
        let row = "server = One | one.example | 7777 | First"
        let digest = String(repeating: "a", count: 64)
        let active = try XCTUnwrap(ServerCatalog("""
            \(row)
            ios = one.example:7777 | https://first.example
            ios_cache = one.example:7777 | https://cache.example.org/files/test.zip | 300 | 600 | \(digest)
            ios = missing.example:7778 | https://other.example
            ios_cache = missing.example:7778 | https://cache.example.org/files/test.zip | 300 | 600 | \(digest)
            """))
        let id = try XCTUnwrap(active.servers.first?.id)
        XCTAssertEqual(Array(active.endpoints.keys), [id])
        XCTAssertEqual(Array(active.packages.keys), [id])
        XCTAssertNil(ServerCatalog("ios = one.example:7777 | https://other.example"))
        let pending = try XCTUnwrap(ServerCatalog(row + "\nios = one.example:7777 | https://second.example"))
        XCTAssertEqual(pending.endpoints[id]?.url.host, "second.example")
        XCTAssertTrue(pending.packages.isEmpty)
        XCTAssertEqual(active.endpoints[id]?.url.host, "first.example")
        XCTAssertEqual(active.packages[id]?.sha256, digest)
        let withdrawn = try XCTUnwrap(ServerCatalog(row))
        XCTAssertTrue(withdrawn.endpoints.isEmpty)
        XCTAssertTrue(withdrawn.packages.isEmpty)
    }

    func testManualLoginRemembersOnlyConfirmedAddressForEffectiveServer() throws {
        let suite = "RoleplayLoginTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var overrides = ServerOverrides()
        let original = servers[0]
        XCTAssertTrue(overrides.apply([original.id: local], servers: servers))
        let home = overrides.connectionServer(for: original)
        func form(_ server: GameServer) -> RoleplayLogin {
            RoleplayLogin(server: server, published: nil, requiresPassword: false, defaults: defaults)
        }

        var login = form(home)
        XCTAssertTrue(login.address.isEmpty)
        login.address = "https://game.local:8443/"
        login.password = "sample"
        let endpoint = try XCTUnwrap(login.manualEndpoint)
        XCTAssertTrue(form(home).address.isEmpty)
        login.rememberSuccessfulJoin(endpoint)
        XCTAssertEqual(form(home).address, "https://game.local:8443")
        XCTAssertTrue(form(home).password.isEmpty)
        XCTAssertNil(form(home).automaticEndpoint)
        XCTAssertTrue(form(original).address.isEmpty)
        XCTAssertTrue(form(servers[1]).address.isEmpty)

        login.address = "https://other.local"
        XCTAssertTrue(login.password.isEmpty)
        XCTAssertEqual(form(home).manualEndpoint, endpoint)
        let published = try XCTUnwrap(RoleplayEndpoint("https://rp.example"))
        let publicForm = RoleplayLogin(server: original, published: published, requiresPassword: false, defaults: defaults)
        XCTAssertEqual(publicForm.automaticEndpoint, published)
        publicForm.rememberSuccessfulJoin(published)
        XCTAssertTrue(form(original).address.isEmpty)
    }

    func testChangingModuleClearsPasswordAndPreventsAutomaticLogin() throws {
        let published = try XCTUnwrap(RoleplayEndpoint("https://rp.example"))
        var login = RoleplayLogin(server: servers[0], published: published, requiresPassword: true)
        XCTAssertNil(login.automaticEndpoint)
        XCTAssertNil(login.manualEndpoint)
        login.password = "sample"
        XCTAssertEqual(login.manualEndpoint, published)
        login.address = "https://other.example"
        XCTAssertTrue(login.password.isEmpty)
        XCTAssertNil(login.manualEndpoint)
        login.password = "new"
        login.address = login.initialAddress
        XCTAssertTrue(login.password.isEmpty)
        XCTAssertNil(login.manualEndpoint)

        var open = RoleplayLogin(server: servers[0], published: published, requiresPassword: false)
        open.password = "sample"
        XCTAssertNil(open.automaticEndpoint)
        open.address = "https://rp.example/path"
        XCTAssertNil(open.automaticEndpoint)
        XCTAssertNil(open.manualEndpoint)
        open.address = "https://other.example"
        XCTAssertNil(open.automaticEndpoint)
        XCTAssertNotNil(open.manualEndpoint)
    }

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
