import Foundation

struct ServerEndpoint: Hashable {
    let host: String
    let port: UInt16

    init?(host: String, port: String) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !host.isEmpty, host.utf8.count <= 253,
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                      && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }),
              let port = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 else { return nil }
        if labels.count == 4 && labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            guard labels.allSatisfy({ UInt8($0) != nil && ($0 == "0" || $0.first != "0") }) else { return nil }
        }
        self.host = host
        self.port = port
    }

    // Launcher input only. A pasted port takes precedence over the previous
    // field, and an incomplete pair must never fall back to that old port.
    init?(input: String, separatePort: String) {
        if let colon = input.firstIndex(of: ":") {
            self.init(host: String(input[..<colon]), port: String(input[input.index(after: colon)...]))
        } else {
            self.init(host: input, port: separatePort)
        }
    }

    var address: String { "\(host):\(port)" }
}

struct GameServer: Identifiable, Hashable {
    let name: String
    let endpoint: ServerEndpoint
    let detail: String
    var id: String { endpoint.address }
    // A catalog endpoint can be reassigned. Descriptions can change freely.
    var overrideKey: String { id + "|" + name }
}

// Keep the catalog id for selection and cache ownership. Only UDP and the
// manual connection screen use the local address.
struct ServerOverrides {
    // Check the whole draft together so swapping two local endpoints is valid.
    static func addressIssues(_ entries: [String: ServerEndpoint], servers: [GameServer]) -> [String: String] {
        var issues = [String: String]()
        var owners = [ServerEndpoint: GameServer]()
        for server in servers { owners[server.endpoint] = server }
        var assigned = [ServerEndpoint: GameServer]()
        for server in servers {
            guard let endpoint = entries[server.id] else {
                issues[server.id] = "Укажи IP или хост и порт от 1 до 65535, например 192.168.1.10:7777."
                continue
            }
            if let owner = owners[endpoint], owner.id != server.id {
                issues[server.id] = "Адрес \(endpoint.address) закреплён за \(owner.name). Выбери другой адрес или порт."
            } else if let other = assigned[endpoint] {
                issues[server.id] = "Адрес и порт совпадают с \(other.name). Измени адрес или порт."
                issues[other.id] = "Адрес и порт совпадают с \(server.name). Измени адрес или порт."
            } else {
                assigned[endpoint] = server
            }
        }
        return issues
    }

    private(set) var entries: [String: ServerEndpoint] = [:]
    var saved: [String: String] { entries.mapValues(\.address) }

    func scopedAddresses(for servers: [GameServer]) -> [String: String] {
        var scoped = [String: String]()
        for server in servers {
            scoped[server.overrideKey] = entries[server.id]?.address
        }
        return scoped
    }

    init(scoped: [String: String], servers: [GameServer]) {
        var addresses = [String: String]()
        for server in servers {
            addresses[server.id] = scoped[server.overrideKey]
        }
        self.init(saved: addresses, servers: servers)
    }

    init(saved: [String: String] = [:], servers: [GameServer] = []) {
        let originals = Set(servers.map(\.id))
        var seen = Set<ServerEndpoint>()
        var duplicates = Set<ServerEndpoint>()
        for (id, value) in saved where originals.contains(id) {
            guard let split = value.lastIndex(of: ":"),
                  let endpoint = ServerEndpoint(host: String(value[..<split]),
                                                port: String(value[value.index(after: split)...])),
                  !originals.contains(endpoint.address) else { continue }
            if !seen.insert(endpoint).inserted { duplicates.insert(endpoint) }
            entries[id] = endpoint
        }
        entries = entries.filter { !duplicates.contains($0.value) }
    }

    mutating func apply(_ changes: [String: ServerEndpoint], servers: [GameServer]) -> Bool {
        let originals = Set(servers.map(\.id))
        var next = entries
        for (id, endpoint) in changes {
            guard originals.contains(id) else { return false }
            if endpoint.address == id {
                next.removeValue(forKey: id)
            } else {
                // Reserve all original ids, even if a different row is also edited.
                guard !originals.contains(endpoint.address) else { return false }
                next[id] = endpoint
            }
        }
        guard Set(next.values).count == next.count else { return false }
        entries = next
        return true
    }

    func endpoint(for server: GameServer) -> ServerEndpoint {
        entries[server.id] ?? server.endpoint
    }

    func connectionServer(for server: GameServer) -> GameServer {
        GameServer(name: server.name, endpoint: endpoint(for: server), detail: server.detail)
    }

    func allowsPublishedEndpoint(for server: GameServer, servers: [GameServer]) -> Bool {
        entries[server.id] == nil && servers.contains(server)
    }

    func choices(_ servers: [GameServer], custom: GameServer?) -> [GameServer] {
        guard let custom, !servers.contains(where: {
            $0.id == custom.id || endpoint(for: $0) == custom.endpoint
        }) else { return servers }
        return servers + [custom]
    }

    // Only a unique, published selection may follow a catalog address change.
    // The returned row owns its own API, package and address overrides.
    func publishedName(for server: GameServer, in servers: [GameServer]) -> String? {
        guard allowsPublishedEndpoint(for: server, servers: servers),
              servers.filter({ $0.name == server.name }).count == 1 else { return nil }
        return server.name
    }

    func restoredID(_ id: String, publishedName: String?, servers: [GameServer]) -> String {
        // An address can be reassigned to another published server.
        guard let publishedName, !id.isEmpty, entries[id] == nil else { return id }
        let matches = servers.filter { $0.name == publishedName }
        guard matches.count == 1, let moved = matches.first,
              allowsPublishedEndpoint(for: moved, servers: servers) else { return id }
        return moved.id
    }

    func selection(_ id: String, in choices: [GameServer]) -> GameServer? {
        choices.first { $0.id == id }
            ?? choices.first { endpoint(for: $0).address == id }
            ?? choices.first
    }
}

enum QueryState: Equatable {
    case idle, checking, noReply, received(ServerInfo), previous(ServerInfo)
}

struct ServerQueryStatus {
    var state = QueryState.idle
    private(set) var requiresPassword = false

    private var lastSuccess: TimeInterval?

    private func recent(_ now: TimeInterval) -> Bool {
        guard let lastSuccess else { return false }
        return (0...25).contains(now - lastSuccess)
    }

    mutating func expireSample(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !recent(now) else { return }
        switch state {
        case .received, .previous: state = .checking
        default: break
        }
    }

    mutating func begin(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        expireSample(now: now)
        if state == .idle || state == .noReply { state = .checking }
    }

    mutating func receive(_ info: ServerInfo?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // A timeout must not make a known locked server eligible for auto-join.
        if let info {
            requiresPassword = info.hasPassword
            lastSuccess = now
            state = .received(info)
        } else if case let .received(old) = state, recent(now) {
            state = .previous(old)
        } else {
            state = .noReply
        }
    }
}

enum ServerProbe {
    static let concurrency = 4
    static let interval: UInt64 = 10_000_000_000

    // Retry a lost datagram once. Never retry malformed replies or invalid addresses.
    static func readStatus(_ endpoint: ServerEndpoint,
                           read: (ServerEndpoint, Int32) throws -> ServerInfo = ServerQuery.read) -> ServerInfo? {
        do { return try read(endpoint, 1500) }
        catch QueryError.timeout { return try? read(endpoint, 1800) }
        catch { return nil }
    }

    @MainActor static func run(
        _ endpoints: [ServerEndpoint],
        read: @escaping @Sendable (ServerEndpoint) -> ServerInfo? = { ServerProbe.readStatus($0) },
        receive: (ServerEndpoint, ServerInfo?) -> Void
    ) async {
        await withTaskGroup(of: (ServerEndpoint, ServerInfo?).self) { group in
            var seen = Set<ServerEndpoint>()
            for endpoint in endpoints where seen.insert(endpoint).inserted {
                if seen.count > concurrency, let result = await group.next() {
                    receive(result.0, result.1)
                }
                group.addTask(priority: .utility) {
                    // getaddrinfo and poll are blocking. Leave the cooperative pool available.
                    await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .utility).async {
                            continuation.resume(returning: (endpoint, read(endpoint)))
                        }
                    }
                }
            }
            for await (endpoint, info) in group { receive(endpoint, info) }
        }
    }
}

struct NewsItem: Equatable {
    let date: String
    let title: String
    let body: String
}

// Counts describe the index, not the integrity of every texture or model.
struct GameAssets: Equatable {
    let placements, skins, vehicles: Int
    let textureDatabase: Bool
    var interiorTextures = false
    var vehicleTextures = false

    var missing: [String] {
        var result = [String]()
        if placements == 0 { result.append("карта") }
        if skins == 0 { result.append("скины") }
        if vehicles == 0 { result.append("транспорт") }
        if !textureDatabase { result.append("текстуры GTA3") }
        return result
    }

    var ready: Bool { missing.isEmpty }
    var readyWithTextures: Bool { ready && interiorTextures && vehicleTextures }
}

// One explicit tap authorizes a single launch for this installation only.
struct InstallPlayRequest: Equatable {
    let serverID: String
    let serverName: String
    let address: ServerEndpoint
    let api: RoleplayEndpoint?
    let nickname: String
    let package: GameCachePackage
    let version: Int

    func completed(current: Self?, assets: GameAssets?, installedDigest: String?) -> Bool {
        guard installedDigest == package.sha256, let current, current.version == version + 1,
              assets?.ready == true else { return false }
        if package.sha256 == GameCachePackage.peace.sha256 && assets?.readyWithTextures != true {
            return false
        }
        return current.serverID == serverID && current.serverName == serverName && current.address == address &&
            current.api == api && current.nickname == nickname && current.package == package
    }
}

enum LauncherAction: Equatable {
    case install(GameCachePackage)
    case connect
    case play

    static func primary(assets: GameAssets?, package: GameCachePackage?) -> Self {
        if assets?.ready == true { return .play }
        if let package { return .install(package) }
        return .connect
    }
}

// Rows, login destinations and cache packages always come from one servers.ini.
struct ServerCatalog {
    let servers: [GameServer]
    let endpoints: [String: RoleplayEndpoint]
    let packages: [String: GameCachePackage]

    init?(_ text: String) {
        let rows = Catalog.servers(text)
        guard !rows.isEmpty else { return nil }
        let ids = Set(rows.map(\.id))
        servers = rows
        endpoints = RoleplayEndpoint.catalog(text).filter { ids.contains($0.key) }
        packages = GameCachePackage.catalog(text).filter { ids.contains($0.key) }
    }
}

enum Catalog {
    static func lines(_ text: String) -> [String] {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") && !$0.hasPrefix("#") }
    }

    static func servers(_ text: String) -> [GameServer] {
        var seen = Set<ServerEndpoint>()
        return lines(text).compactMap { line in
            let entry = line.split(separator: "=", maxSplits: 1)
            guard entry.count == 2, entry[0].trimmingCharacters(in: .whitespaces).lowercased() == "server" else { return nil }
            let fields = entry[1].split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count >= 3, !fields[0].isEmpty,
                  let endpoint = ServerEndpoint(host: fields[1], port: fields[2]), seen.insert(endpoint).inserted else { return nil }
            return GameServer(name: fields[0], endpoint: endpoint, detail: fields.count > 3 ? fields[3] : "")
        }
    }

    static func news(_ text: String) -> [NewsItem] {
        lines(text).compactMap { line in
            let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 3, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            return NewsItem(date: fields[0], title: fields[1], body: fields[2])
        }
    }

    enum NicknameFeedback: Equatable {
        case hint(String)
        case suggestion(String)
    }

    // Only offer a correction for two unambiguous ASCII words. Never silently
    // change an account name or relax the server's validation rules.
    static func nicknameFeedback(_ name: String) -> NicknameFeedback? {
        guard !validNickname(name) else { return nil }
        if name.isEmpty { return .hint("Введи ник, например Ivan_Petrov") }
        guard name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 32 }) else {
            return .hint("Только латинские буквы и знак _")
        }
        guard (6...24).contains(name.utf8.count) else { return .hint("Длина ника от 6 до 24 символов") }
        let words = name.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "_" || $0 == " " })
        guard words.count == 2 else { return .hint("Раздели имя и фамилию одним знаком _") }
        guard words.allSatisfy({ $0.count >= 2 }) else { return .hint("В имени и фамилии нужно по две буквы или больше") }
        let corrected = words.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: "_")
        return validNickname(corrected) ? .suggestion(corrected) : .hint("Напиши ник по образцу Ivan_Petrov")
    }

    static func validNickname(_ name: String) -> Bool {
        (6...24).contains(name.utf8.count)
            && name.range(of: #"\A[A-Z][a-z]+_[A-Z][a-z]+\z"#, options: .regularExpression) != nil
    }
}
