import SwiftUI

// A simulator test may relaunch its app without changing the normal player profile.
enum LauncherProfile {
    static let run: UUID? = {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if environment["BASTION_UI_CATALOG"] == "bundled",
           let value = environment["BASTION_UI_RUN"], let id = UUID(uuidString: value) {
            return id
        }
        #endif
        return nil
    }()

    static let defaults: UserDefaults = {
        guard let run else { return .standard }
        guard let suite = UserDefaults(suiteName: "bastion.ui." + run.uuidString) else {
            preconditionFailure("Cannot isolate simulator preferences")
        }
        return suite
    }()
}

@MainActor
final class LauncherStore: ObservableObject {
    @Published private var catalog: ServerCatalog?
    var servers: [GameServer] { catalog?.servers ?? [] }
    @Published private(set) var news: [NewsItem] = []
    @Published private(set) var custom: GameServer?
    @Published private(set) var selection = ""
    @Published private(set) var map = LocalMapSession(server: "")
    @Published private var overrides = ServerOverrides()
    @Published private var results: [ServerEndpoint: ServerQueryStatus] = [:]
    @Published private var activeProbe: Task<Void, Never>?
    @Published private(set) var updating = false
    @Published private(set) var catalogNotice: String?
    private let overridesKey = "launcher.udpOverrides.v2"
    private let legacyOverridesKey = "launcher.udpOverrides"
    // Rejoining a server during an import must reuse its single in-flight installer.
    private let mapSessions = NSMapTable<NSString, LocalMapSession>.strongToWeakObjects()
    private let defaults = LauncherProfile.defaults
    private let base = URL(string: "https://raw.githubusercontent.com/betjnldhuch/Bastion/main/launcher/remote/")!
    private let catalogSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    init() {
        catalog = cached("servers.ini", parser: ServerCatalog.init)
        #if DEBUG && targetEnvironment(simulator)
        if let run = LauncherProfile.run,
           ProcessInfo.processInfo.environment["BASTION_UI_MOVED"] == run.uuidString,
           let previous = servers.first(where: { $0.name == "Bastion Peace" })?.endpoint {
            catalog = ServerCatalog("""
                server = Bastion War | \(previous.host) | \(previous.port) | Другой сервер
                server = Bastion Peace | 192.0.2.27 | 25015 | Новый адрес
                """)
        }
        #endif
        restoreAddresses()
        news = cached("news.txt", parser: Self.readNews) ?? []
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
        defaults.set(next.scopedAddresses(for: servers), forKey: overridesKey)
        reconcileSelection()
        return true
    }

    private func restoreAddresses() {
        guard !servers.isEmpty else { return }
        if let scoped = defaults.dictionary(forKey: overridesKey) as? [String: String] {
            overrides = ServerOverrides(scoped: scoped, servers: servers)
        } else {
            // Bind legacy entries once, against the first available catalog.
            let legacy = defaults.dictionary(forKey: legacyOverridesKey) as? [String: String] ?? [:]
            overrides = ServerOverrides(saved: legacy, servers: servers)
        }
        defaults.set(overrides.scopedAddresses(for: servers), forKey: overridesKey)
        defaults.removeObject(forKey: legacyOverridesKey)
    }

    func resetEndpoints() {
        overrides = ServerOverrides()
        defaults.removeObject(forKey: overridesKey)
        defaults.removeObject(forKey: legacyOverridesKey)
        reconcileSelection()
    }

    private static func readNews(_ text: String) -> [NewsItem]? {
        let items = Catalog.news(text)
        return items.isEmpty ? nil : items
    }

    private func updateDownload() {
        guard let server = servers.first(where: { $0.id == selection }) else {
            map.package = nil
            return
        }
        map.package = catalog?.packages[server.id] ?? (server.name == "Bastion Peace" ? GameCachePackage.peace : nil)
    }

    func select(_ server: GameServer) {
        if selection != server.id {
            let key = server.id as NSString
            map = mapSessions.object(forKey: key) ?? LocalMapSession(server: server.id)
            mapSessions.setObject(map, forKey: key)
        }
        selection = server.id
        CacheInstallations.shared.selectedServerID = selection
        updateDownload()
        defaults.set(selection, forKey: "serverID")
        if let name = overrides.publishedName(for: server, in: servers) {
            defaults.set([selection: name], forKey: "launcher.publishedSelection")
        } else {
            defaults.removeObject(forKey: "launcher.publishedSelection")
        }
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
        let previous = saved ?? selection
        let name = defaults.dictionary(forKey: "launcher.publishedSelection")?[previous] as? String
        let desired = overrides.restoredID(previous, publishedName: name, servers: servers)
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
        return catalog?.endpoints[server.id]
    }

    private func cached<T>(_ name: String, parser: (String) -> T?) -> T? {
        let bundled = Bundle.main.url(forResource: name, withExtension: nil)
        let candidates: [URL?] = useTestCatalog ? [bundled] : [cacheURL(name), bundled]
        for url in candidates.compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                if let result = parser(text) { return result }
            }
        }
        return nil
    }

    private func fetch<T>(_ name: String, parser: (String) -> T?) async throws -> (T, Data) {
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
        guard let items = parser(text) else { throw URLError(.cannotParseResponse) }
        return (items, data)
    }

    private func refreshServers() async -> Bool {
        guard let (snapshot, data) = try? await fetch("servers.ini", parser: ServerCatalog.init),
              !Task.isCancelled else { return false }
        // No suspension between accepting this response and reconciling its selection.
        catalog = snapshot
        try? data.write(to: cacheURL("servers.ini"), options: .atomic)
        restoreAddresses()
        reconcileSelection()
        return true
    }

    private func refreshNews() async -> Bool {
        guard let (items, data) = try? await fetch("news.txt", parser: Self.readNews),
              !Task.isCancelled else { return false }
        news = items
        try? data.write(to: cacheURL("news.txt"), options: .atomic)
        return true
    }

    private var useTestCatalog: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["BASTION_UI_CATALOG"] == "bundled"
        #else
        return false
        #endif
    }

    func refreshAndProbe() async {
        guard !useTestCatalog else { return }
        results = results.mapValues { sample in
            var current = sample
            current.expireSample()
            return current
        }
        guard !updating else { await probe(); return }
        updating = true
        defer { updating = false }
        async let newsResult = refreshNews()
        let fetchedServers = await refreshServers()
        guard !Task.isCancelled else { return }
        // Probe the reconciled addresses without waiting for the news feed.
        await probe()
        let fetchedNews = await newsResult
        guard !Task.isCancelled else { return }
        catalogNotice = fetchedServers && fetchedNews ? nil : "Часть данных показана из сохранённой копии."
    }

    func probe() async {
        guard !useTestCatalog else { return }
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
                for endpoint in pending { next[endpoint, default: ServerQueryStatus()].begin() }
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
