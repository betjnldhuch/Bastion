import Foundation
import SwiftUI
import SceneKit

struct MapRegionKey: Hashable {
    let x, y, z: Int

    init?(_ world: WorldSnapshot?) {
        guard let world, world.spawned, world.usesOutdoorMap,
              [world.x, world.y, world.z].allSatisfy({ $0.isFinite && abs($0) <= 100_000 }) else { return nil }
        x = Int(floor(world.x / 64))
        y = Int(floor(world.y / 64))
        z = Int(floor(world.z / 32))
    }
}

enum StreamedModel: Hashable {
    case vehicle(Int)
    case pedestrian(Int)
}

// File reads and mesh construction run serially off the UI thread.
private actor LocalMapReader {
    private let files: BastionMapFiles

    init(_ url: URL) throws { files = try BastionMapFiles(directory: url) }

    var count: Int { Int(files.placementCount) }

    func load(_ model: StreamedModel) -> SCNNode? {
        switch model {
        case .vehicle(let id):
            guard let id = Int32(exactly: id) else { return nil }
            return files.vehicle(modelID: id)
        case .pedestrian(let id):
            guard let id = Int32(exactly: id) else { return nil }
            return files.pedestrian(modelID: id)
        }
    }

    func region(_ key: MapRegionKey) throws -> BastionMapRegion {
        try Task.checkCancellation()
        return files.region(x: Float(key.x * 64 + 32), y: Float(key.y * 64 + 32), z: Float(key.z * 32 + 16))
    }
}

@MainActor
final class LocalMapSession: ObservableObject {
    @Published private(set) var version = 0
    @Published private(set) var region: BastionMapRegion?
    @Published private(set) var regionKey: MapRegionKey?
    @Published private(set) var message = ""
    @Published private(set) var opening = false
    @Published private(set) var installedDigest: String?
    @Published private(set) var models: [StreamedModel: SCNNode] = [:]
    private var reader: LocalMapReader?
    private var selection = UUID()
    private var restored = false
    private let bookmarkKey: String

    init(server: String) { bookmarkKey = "bastion.map.folder." + server }

    func restore() async {
        guard !restored else { return }
        restored = true
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            do {
                let url = try URL(resolvingBookmarkData: data, options: [],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                await open(url, save: stale)
            } catch { message = "Выбери папку карты повторно." }
        }
        guard reader == nil, !opening, !Task.isCancelled,
              let folder = Bundle.main.url(forResource: "BastionGameCache", withExtension: nil),
              let digest = try? String(contentsOf: folder.appendingPathComponent("archive.sha256"), encoding: .utf8)
        else { return }
        await open(folder, save: false, bundledDigest: digest)
    }

    func open(_ url: URL, save: Bool = true, bundledDigest: String? = nil) async {
        restored = true
        let request = UUID()
        selection = request
        opening = true
        message = "Читаю каталог карты…"
        do {
            let candidate = try await Task.detached(priority: .userInitiated) { try LocalMapReader(url) }.value
            let count = await candidate.count
            guard request == selection else { return }
            guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
            if save {
                let bookmark = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil,
                                                    relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            }
            let defaults = UserDefaults.standard
            let managed = defaults.string(forKey: bookmarkKey + ".managed")
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            let expected = managed.flatMap { support?.appendingPathComponent("GameCaches").appendingPathComponent($0) }
            installedDigest = url.standardizedFileURL.path == expected?.standardizedFileURL.path
                ? defaults.string(forKey: bookmarkKey + ".sha256") : bundledDigest
            models = [:]
            reader = candidate
            region = nil
            regionKey = nil
            version += 1
            message = "Карта подключена. Размещено объектов: \(count)."
        } catch {
            guard request == selection else { return }
            message = error.localizedDescription
        }
        opening = false
    }

    func install(file: URL? = nil, package: CachePackage? = nil) async {
        guard !opening, file != nil || package != nil else { return }
        if let package, reader != nil, installedDigest == package.sha256 { return }
        opening = true
        restored = true
        defer { opening = false }
        let fm = FileManager.default
        var temporaryDownload: URL?
        var incomplete: URL?
        defer {
            if let temporaryDownload { try? fm.removeItem(at: temporaryDownload) }
            if let incomplete { try? fm.removeItem(at: incomplete) }
        }
        do {
            let source: URL
            if let file {
                source = file
            } else if let package {
                message = "Скачиваю игровые данные…"
                let (url, response) = try await URLSession.shared.download(from: package.url)
                temporaryDownload = url
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.url?.scheme?.lowercased() == "https" else { throw URLError(.badServerResponse) }
                source = url
            } else { return }
            message = "Проверяю и распаковываю игровые данные…"
            let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: true).appendingPathComponent("GameCaches")
            var folder = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            incomplete = folder
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try folder.setResourceValues(options)
            let destination = folder
            var reporter: AsyncStream<CacheInstaller.Progress>.Continuation!
            let updates = AsyncStream<CacheInstaller.Progress>(bufferingPolicy: .bufferingNewest(1)) { reporter = $0 }
            let progress = reporter!
            let display = Task { @MainActor in
                for await update in updates {
                    switch update {
                    case .verifying(let bytes): message = "Проверяю архив · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
                    case .extracting(let bytes): message = "Распаковываю · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
                    }
                }
            }
            defer { display.cancel() }
            let work = Task.detached(priority: .utility) {
                defer { progress.finish() }
                let digest = try CacheInstaller.unpack(source, into: destination, digest: package?.sha256) { progress.yield($0) }
                try Task.checkCancellation()
                return (try LocalMapReader(destination), digest)
            }
            let (candidate, digest) = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                  onCancel: { work.cancel() })
            let count = await candidate.count
            await display.value
            try Task.checkCancellation()
            guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let bookmark = try folder.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
            let defaults = UserDefaults.standard
            let managedKey = bookmarkKey + ".managed"
            let old = defaults.string(forKey: managedKey).flatMap { UUID(uuidString: $0) }
            defaults.set(bookmark, forKey: bookmarkKey)
            defaults.set(folder.lastPathComponent, forKey: managedKey)
            defaults.set(digest, forKey: bookmarkKey + ".sha256")
            installedDigest = digest
            incomplete = nil
            selection = UUID()
            models = [:]
            reader = candidate
            region = nil
            regionKey = nil
            version += 1
            message = "Карта установлена. Размещено объектов: \(count)."
            if let old { try? fm.removeItem(at: base.appendingPathComponent(old.uuidString)) }
        } catch {
            message = Task.isCancelled ? "Установка отменена." : "Установить игровые данные не удалось. \(error.localizedDescription)"
        }
    }

    func showModels(_ ids: [StreamedModel]) async {
        guard let reader else { return }
        let current = selection
        var visible = models.filter { ids.contains($0.key) }
        for id in ids where visible[id] == nil {
            guard !Task.isCancelled, current == selection else { return }
            visible[id] = await reader.load(id)
        }
        guard !Task.isCancelled, current == selection else { return }
        models = visible
    }

    func show(_ key: MapRegionKey?) async {
        guard let key, let reader else { region = nil; regionKey = nil; return }
        if regionKey == key { return }
        let current = selection
        do {
            let built = try await reader.region(key)
            try Task.checkCancellation()
            guard current == selection else { return }
            region = built
            regionKey = key
        } catch { return }
    }

    func visibleRegion(for world: WorldSnapshot) -> BastionMapRegion? {
        guard let key = MapRegionKey(world), let loaded = regionKey,
              abs(key.x - loaded.x) <= 1, abs(key.y - loaded.y) <= 1,
              abs(key.z - loaded.z) <= 1 else { return nil }
        // Adjacent cells share the installed region's 240 m search radius.
        return region
    }
}
