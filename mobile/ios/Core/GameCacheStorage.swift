import Foundation

/// One private directory per server. Only a committed source may be used on startup.
struct GameCacheStorage {
    enum Source: Codable, Equatable, Sendable {
        case archive(UUID, digest: String? = nil)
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

    // A tap can reach the main actor after verification returns but before
    // the extraction progress replaces the transfer. Only pause keeps the ZIP.
    func checkVerifiedTransfer(_ digest: String, progress: Progress) throws {
        guard progress.isPaused || progress.isCancelled else { return }
        if !progress.isPaused { try discardDownload(digest) }
        throw CancellationError()
    }

    // A local write failure does not invalidate the verified download.
    // Keep it for another attempt. commit() removes it after the atomic swap.
    func failedInstall(_ digest: String, error: Error, paused: Bool = false) {
        // Only used after SHA-256 verification. Discard the staging folder
        // separately, keeping the original archive for a fresh extraction.
        if paused { return }
        let failure = error as NSError
        let retryable: [CocoaError.Code] = [.fileWriteOutOfSpace, .fileWriteUnknown, .fileWriteNoPermission]
        if failure.domain == NSCocoaErrorDomain && retryable.contains(where: { $0.rawValue == failure.code }) { return }
        try? discardDownload(digest)
    }

    func discardDownload(_ digest: String) throws {
        guard digest.utf8.count == 64, digest.allSatisfy(\.isHexDigit) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let file = partial(digest)
        try validateDownload(file)
        try FileManager.default.removeItem(at: file)
    }

    func validateDownload(_ file: URL) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func removeOldDownloads(except digest: String? = nil) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasSuffix(".part") {
            let key = String(name.dropLast(5))
            guard key.count == 64, key.allSatisfy(\.isHexDigit), key != digest else { continue }
            try? discardDownload(key)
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

    // Reading another server's record must never prune its in-flight install.
    private func recordedSource() throws -> Source? {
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
        return source
    }

    func restore() throws -> Source? {
        let source = try recordedSource()
        prune(keeping: source)
        return source
    }

    // Called only on an empty installation. Keep the original usable if the
    // server address changes back or the candidate fails native indexing.
    func stageInstalledPeace<T>(validate: (UUID, URL) async throws -> T?) async rethrows -> T? {
        let files = FileManager.default
        let digest = GameCachePackage.peace.sha256
        let parent = root.deletingLastPathComponent()
        guard !files.fileExists(atPath: record.path),
              !files.fileExists(atPath: partial(digest).path),
              let names = try? files.contentsOfDirectory(atPath: parent.path) else { return nil }

        func directoryWithoutLink(_ url: URL) -> Bool {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink == false
        }
        for name in names.sorted() where name != root.lastPathComponent && name.utf8.count == 64 &&
            name.allSatisfy(\.isHexDigit) {
            let other = Self(root: parent.appendingPathComponent(name, isDirectory: true))
            guard directoryWithoutLink(other.root),
                  (try? other.validateDownload(other.record)) != nil,
                  let source = try? other.recordedSource(),
                  case .archive(let id, let saved) = source, saved == digest,
                  directoryWithoutLink(other.directory(id)) else { continue }

            let staged = UUID()
            do {
                try prepare()
                try files.copyItem(at: other.directory(id), to: directory(staged))
                guard try other.recordedSource() == source else {
                    discard(staged)
                    continue
                }
            } catch {
                discard(staged)
                if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return nil }
                continue
            }
            do {
                if let result = try await validate(staged, directory(staged)) { return result }
                discard(staged)
            } catch {
                discard(staged)
                throw error
            }
        }
        return nil
    }

    func commit(_ source: Source) throws {
        try prepare()
        if case .archive(let id, _) = source {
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
            guard let id = UUID(uuidString: name), id.uuidString == name else { continue }
            if case .archive(let current, _)? = source, current == id { continue }
            discard(id)
        }
    }
}
