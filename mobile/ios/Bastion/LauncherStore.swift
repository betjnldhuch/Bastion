import SwiftUI

enum QueryState {
    case idle, checking, noReply, received(ServerInfo)
}

@MainActor
final class LauncherStore: ObservableObject {
    @Published private(set) var servers: [GameServer] = []
    @Published private(set) var news: [NewsItem] = []
    @Published private(set) var custom: GameServer?
    @Published private(set) var selection = ""
    @Published private(set) var status = QueryState.idle
    @Published private(set) var updating = false
    @Published private(set) var catalogNotice: String?
    private var queryID = UUID()
    private let defaults = UserDefaults.standard
    private let base = URL(string: "https://raw.githubusercontent.com/betjnldhuch/Bastion/main/launcher/remote/")!
    private let catalogSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    init() {
        servers = cached("servers.ini", parser: Catalog.servers)
        news = cached("news.txt", parser: Catalog.news)
        if let host = defaults.string(forKey: "localHost"), let port = defaults.string(forKey: "localPort"),
           let endpoint = ServerEndpoint(host: host, port: port) {
            custom = GameServer(name: "Свой адрес", endpoint: endpoint, detail: "")
        }
        selection = defaults.string(forKey: "serverID") ?? ""
        reconcileSelection()
    }

    var choices: [GameServer] {
        guard let custom, !servers.contains(where: { $0.id == custom.id }) else { return servers }
        return servers + [custom]
    }

    var current: GameServer? { choices.first { $0.id == selection } }

    func select(_ server: GameServer) {
        if selection != server.id {
            queryID = UUID()
            status = .idle
        }
        selection = server.id
        defaults.set(selection, forKey: "serverID")
    }

    func setCustom(_ endpoint: ServerEndpoint) {
        let server = GameServer(name: "Свой адрес", endpoint: endpoint, detail: "")
        custom = server
        defaults.set(endpoint.host, forKey: "localHost")
        defaults.set(String(endpoint.port), forKey: "localPort")
        select(server)
    }

    private func reconcileSelection() {
        if current == nil, let first = choices.first { select(first) }
    }

    private func cacheURL(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bastion-" + name)
    }

    func cachePackage(for server: GameServer) -> CachePackage? {
        serverCatalog().flatMap { CachePackage.lookup($0, server: server.id) }
    }

    func roleplayEndpoint(for server: GameServer) -> RoleplayEndpoint? {
        serverCatalog().flatMap { RoleplayEndpoint.catalog($0)[server.id] }
    }

    private func serverCatalog() -> String? {
        let urls = [cacheURL("servers.ini"), Bundle.main.url(forResource: "servers.ini", withExtension: nil)]
        for url in urls.compactMap({ $0 }) {
            if let text = try? String(contentsOf: url, encoding: .utf8), !Catalog.servers(text).isEmpty {
                return text
            }
        }
        return nil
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
        let items = parser(text)
        guard !items.isEmpty else { throw URLError(.cannotParseResponse) }
        try Task.checkCancellation()
        try? data.write(to: cacheURL(name), options: .atomic)
        return items
    }

    private func refreshServers() async -> Bool {
        guard let items = try? await fetch("servers.ini", parser: Catalog.servers),
              !Task.isCancelled else { return false }
        servers = items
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
        guard let server = current else { status = .idle; return }
        let id = UUID()
        queryID = id
        status = .checking
        let info = await Task.detached(priority: .utility) { try? ServerQuery.read(server.endpoint) }.value
        guard queryID == id, current?.endpoint == server.endpoint else { return }
        status = info.map(QueryState.received) ?? .noReply
    }
}
