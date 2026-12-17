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

    var address: String { "\(host):\(port)" }
}

struct GameServer: Identifiable, Hashable {
    let name: String
    let endpoint: ServerEndpoint
    let detail: String
    var id: String { endpoint.address }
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

    static func validNickname(_ name: String) -> Bool {
        (6...24).contains(name.utf8.count)
            && name.range(of: #"\A[A-Z][a-z]+_[A-Z][a-z]+\z"#, options: .regularExpression) != nil
    }
}
