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

struct CachePackage {
    let url: URL
    let sha256: String

    static func lookup(_ catalog: String, server: String) -> Self? {
        for line in Catalog.lines(catalog) {
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "ios_cache" else { continue }
            let fields = pair[1].components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 3, fields[0] == server,
                  let url = URL(string: fields[1]), url.scheme?.lowercased() == "https", url.host != nil,
                  url.user == nil, url.password == nil else { continue }
            let digest = fields[2].lowercased()
            guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { continue }
            return Self(url: url, sha256: digest)
        }
        return nil
    }
}

