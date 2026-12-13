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
    @Published private(set) var models: [StreamedModel: SCNNode] = [:]
    private var reader: LocalMapReader?
    private var selection = UUID()
    private var restored = false
    private let bookmarkKey: String

    init(server: String) { bookmarkKey = "bastion.map.folder." + server }

    func restore() async {
        guard !restored else { return }
        restored = true
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: [],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            await open(url, save: stale)
        } catch { message = "Выбери папку карты повторно." }
    }

    func open(_ url: URL, save: Bool = true) async {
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
            models.removeAll()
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
