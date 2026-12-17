import Foundation

/// One private directory per server. Only a committed source may be used on startup.
struct GameCacheStorage {
    enum Source: Codable, Equatable, Sendable {
        case archive(UUID)
        case folder(Data)
    }

    let root: URL
    private var record: URL { root.appendingPathComponent("source.json") }

    func directory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    // Only a transfer of the exact same content may resume a partial file.
    func partial(_ digest: String) -> URL {
        root.appendingPathComponent(digest + ".part")
    }

    func removeOldDownloads(except digest: String? = nil) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasSuffix(".part") {
            let key = String(name.dropLast(5))
            guard key.count == 64, key.allSatisfy(\.isHexDigit), key != digest else { continue }
            try? FileManager.default.removeItem(at: partial(key))
        }
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        var folder = root
        try folder.setResourceValues(attributes)
        #endif
    }

    func restore() throws -> Source? {
        let source: Source?
        do {
            source = try JSONDecoder().decode(Source.self, from: Data(contentsOf: record))
        } catch CocoaError.fileReadNoSuchFile {
            source = nil
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain &&
            error.code == Int(POSIXErrorCode.ENOENT.rawValue) {
            // swift-corelibs-foundation reports ENOENT directly on a fresh install.
            source = nil
        }
        prune(keeping: source)
        return source
    }

    func commit(_ source: Source) throws {
        try prepare()
        if case .archive(let id) = source {
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory(id).path, isDirectory: &folder),
                  folder.boolValue else { throw CocoaError(.fileReadNoSuchFile) }
        }
        try JSONEncoder().encode(source).write(to: record, options: .atomic)
        prune(keeping: source)
        removeOldDownloads()
    }

    func discard(_ id: UUID) {
        try? FileManager.default.removeItem(at: directory(id))
    }

    // A kill during extraction leaves the previous record intact. Never follow a
    // user bookmark here or remove anything outside our UUID-named installations.
    private func prune(keeping source: Source?) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in names {
            guard let id = UUID(uuidString: name), id.uuidString == name,
                  source != .archive(id) else { continue }
            discard(id)
        }
    }
}
