import SwiftUI

@MainActor
final class LauncherStore: ObservableObject {
    @Published private(set) var servers: [GameServer] = []
    @Published private(set) var news: [NewsItem] = []
    @Published private(set) var custom: GameServer?
    @Published private(set) var selection = ""
    @Published private(set) var map = LocalMapSession(server: "")
    @Published private var overrides = ServerOverrides()
    @Published private var results: [ServerEndpoint: ServerQueryStatus] = [:]
    @Published private var activeProbe: Task<Void, Never>?
    @Published private(set) var updating = false
    @Published private(set) var catalogNotice: String?
    private let overridesKey = "launcher.udpOverrides"
    private var packages: [String: GameCachePackage] = [:]
    private var endpoints: [String: RoleplayEndpoint] = [:]
    // Rejoining a server during an import must reuse its single in-flight installer.
    private let mapSessions = NSMapTable<NSString, LocalMapSession>.strongToWeakObjects()
    private let defaults = UserDefaults.standard
    private let base = URL(string: "https://raw.githubusercontent.com/betjnldhuch/Bastion/main/launcher/remote/")!
    private let catalogSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    init() {
        servers = cached("servers.ini", parser: readServers)
        overrides = ServerOverrides(saved: defaults.dictionary(forKey: overridesKey) as? [String: String] ?? [:],
                                    servers: servers)
        news = cached("news.txt", parser: Catalog.news)
        if let host = defaults.string(forKey: "localHost"), let port = defaults.string(forKey: "localPort"),
           let endpoint = ServerEndpoint(host: host, port: port) {
            custom = GameServer(name: "Свой адрес", endpoint: endpoint, detail: "")
        }
        reconcileSelection(saved: defaults.string(forKey: "serverID"))
    }

    var choices: [GameServer] {
        overrides.choices(servers, custom: custom)
    }

    var current: GameServer? { choices.first { $0.id == selection } }
    var hasEndpointOverrides: Bool { !overrides.entries.isEmpty }
    var isProbing: Bool { activeProbe != nil }
    var requiresPassword: Bool {
        guard let current else { return false }
        return results[effectiveEndpoint(for: current)]?.requiresPassword ?? false
    }

    func status(for server: GameServer) -> QueryState {
        results[effectiveEndpoint(for: server)]?.state ?? .idle
    }

    func effectiveEndpoint(for server: GameServer) -> ServerEndpoint {
        overrides.endpoint(for: server)
    }

    func connectionServer(for server: GameServer) -> GameServer {
        overrides.connectionServer(for: server)
    }

    func applyEndpoints(_ entries: [String: ServerEndpoint]) -> Bool {
        var next = overrides
        guard next.apply(entries, servers: servers) else { return false }
        overrides = next
        defaults.set(next.saved, forKey: overridesKey)
        reconcileSelection()
        return true
    }

    func resetEndpoints() {
        overrides = ServerOverrides()
        defaults.removeObject(forKey: overridesKey)
        reconcileSelection()
    }

    private func readServers(_ text: String) -> [GameServer] {
        let parsed = Catalog.servers(text)
        if !parsed.isEmpty {
            packages = GameCachePackage.catalog(text)
            endpoints = RoleplayEndpoint.catalog(text)
        }
        return parsed
    }

    private func updateDownload() {
        guard let server = servers.first(where: { $0.id == selection }) else {
            map.package = nil
            return
        }
        map.package = packages[server.id] ?? (server.name == "Bastion Peace" ? GameCachePackage.peace : nil)
    }

    func select(_ server: GameServer) {
        if selection != server.id {
            let key = server.id as NSString
            map = mapSessions.object(forKey: key) ?? LocalMapSession(server: server.id)
            mapSessions.setObject(map, forKey: key)
        }
        selection = server.id
        updateDownload()
        defaults.set(selection, forKey: "serverID")
    }

    @discardableResult
    func setCustom(_ endpoint: ServerEndpoint) -> Bool {
        if let existing = servers.first(where: { effectiveEndpoint(for: $0) == endpoint }) {
            select(existing)
            return true
        }
        guard !servers.contains(where: { $0.id == endpoint.address }) else { return false }
        let server = GameServer(name: "Свой адрес", endpoint: endpoint, detail: "")
        custom = server
        defaults.set(endpoint.host, forKey: "localHost")
        defaults.set(String(endpoint.port), forKey: "localPort")
        reconcileSelection(saved: server.id)
        return true
    }

    private func reconcileSelection(saved: String? = nil) {
        let rows = choices
        let desired = saved ?? selection
        let available = Set(rows.map { effectiveEndpoint(for: $0) })
        results = results.filter { available.contains($0.key) }
        if let server = overrides.selection(desired, in: rows) {
            select(server)
        }
    }

    private func cacheURL(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bastion-" + name)
    }

    func roleplayEndpoint(for server: GameServer) -> RoleplayEndpoint? {
        // A UDP override is never permission to redirect an HTTPS login or
        // to use the original server's published API for a different host.
        guard overrides.allowsPublishedEndpoint(for: server, servers: servers) else { return nil }
        return endpoints[server.id]
    }

    private func cached<T>(_ name: String, parser: (String) -> [T]) -> [T] {
        let bundled = Bundle.main.url(forResource: name, withExtension: nil)
        for url in [cacheURL(name), bundled].compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let result = parser(text)
                if !result.isEmpty { return result }
            }
        }
        return []
    }

    private func fetch<T>(_ name: String, parser: (String) -> [T]) async throws -> [T] {
        var request = URLRequest(url: base.appendingPathComponent(name))
        request.cachePolicy = .reloadRevalidatingCacheData
        let (bytes, response) = try await catalogSession.bytes(for: request)
        let limit = 256 * 1024
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.expectedContentLength <= Int64(limit) else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
        let items = parser(text)
        guard !items.isEmpty else { throw URLError(.cannotParseResponse) }
        try? data.write(to: cacheURL(name), options: .atomic)
        return items
    }

    private func refreshServers() async -> Bool {
        guard let items = try? await fetch("servers.ini", parser: readServers),
              !Task.isCancelled else { return false }
        servers = items
        overrides = ServerOverrides(saved: defaults.dictionary(forKey: overridesKey) as? [String: String] ?? [:],
                                    servers: items)
        defaults.set(overrides.saved, forKey: overridesKey)
        reconcileSelection()
        return true
    }

    private func refreshNews() async -> Bool {
        guard let items = try? await fetch("news.txt", parser: Catalog.news),
              !Task.isCancelled else { return false }
        news = items
        return true
    }

    func refresh() async {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        async let serverResult = refreshServers()
        async let newsResult = refreshNews()
        let (fetchedServers, fetchedNews) = await (serverResult, newsResult)
        guard !Task.isCancelled else { return }
        catalogNotice = fetchedServers && fetchedNews ? nil : "Часть данных показана из сохранённой копии."
    }

    func probe() async {
        if let activeProbe { await activeProbe.value; return }
        let task = Task {
            defer { activeProbe = nil }
            var queried = Set<ServerEndpoint>()
            while true {
                // Edits can arrive while a probe is running. Recheck only new
                // targets, and ignore replies for addresses removed meanwhile.
                let pending = choices.map { effectiveEndpoint(for: $0) }
                    .filter { queried.insert($0).inserted || results[$0] == nil }
                guard !pending.isEmpty else { return }
                var next = results
                for endpoint in pending { next[endpoint, default: ServerQueryStatus()].state = .checking }
                results = next
                await ServerProbe.run(pending) { endpoint, info in
                    self.results[endpoint]?.receive(info)
                }
            }
        }
        activeProbe = task
        await task.value
    }
}
