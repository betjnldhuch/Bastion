import Foundation
import SwiftUI
import SceneKit

// File reads and mesh construction run serially off the UI thread.
private actor LocalMapReader {
    private let files: BastionMapFiles

    init(_ url: URL) throws { files = try BastionMapFiles(directory: url) }

    var assets: GameAssets {
        GameAssets(placements: Int(files.placementCount), skins: Int(files.pedestrianCount),
                   vehicles: Int(files.vehicleCount), textureDatabase: files.hasTextureDatabase,
                   interiorTextures: files.hasInteriorTextures, vehicleTextures: files.hasVehicleTextures)
    }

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
        return files.region(x: Float(key.x * 64 + 32), y: Float(key.y * 64 + 32),
                            z: Float(key.z * 32 + 16), interior: key.interior)
    }
}

@MainActor
final class LocalMapSession: ObservableObject {
    @Published private(set) var version = 0
    @Published private(set) var assets: GameAssets?
    @Published private(set) var region: BastionMapRegion?
    @Published private(set) var regionKey: MapRegionKey?
    @Published private(set) var message = ""
    @Published private(set) var opening = false
    @Published private(set) var hasError = false
    @Published private(set) var models: [StreamedModel: SCNNode] = [:]
    private var reader: LocalMapReader?
    private var selection = UUID()
    private var restored = false
    private let bookmarkKey: String

    init(server: String) { bookmarkKey = "bastion.map.folder." + server }

    func restore(recheck: Bool = false) async {
        guard !opening, !restored || recheck else { return }
        restored = true
        if recheck {
            selection = UUID()
            releaseScene()
            reader = nil
            assets = nil
        }
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            do {
                let url = try URL(resolvingBookmarkData: data, options: [],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
                await open(url, save: stale)
            } catch {
                hasError = true
                message = "Выбери папку карты повторно."
            }
        }
        guard reader == nil, !opening,
              let folder = Bundle.main.url(forResource: "BastionGameCache", withExtension: nil) else { return }
        await open(folder, save: false)
    }

    func open(_ url: URL, save: Bool = true) async {
        restored = true
        let request = UUID()
        selection = request
        opening = true
        hasError = false
        message = "Читаю каталог карты…"
        do {
            let candidate = try await Task.detached(priority: .userInitiated) { try LocalMapReader(url) }.value
            let index = await candidate.assets
            guard request == selection else { return }
            guard index.placements > 0 else { throw CocoaError(.fileReadCorruptFile) }
            if save {
                let bookmark = try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil,
                                                    relativeTo: nil)
                UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            }
            models.removeAll()
            reader = candidate
            assets = index
            region = nil
            regionKey = nil
            version += 1
            let source = url == Bundle.main.url(forResource: "BastionGameCache", withExtension: nil)
                ? "Встроенная карта" : "Карта из папки"
            message = "\(source) · объектов \(index.placements), скинов \(index.skins), машин \(index.vehicles)"
        } catch {
            guard request == selection else { return }
            hasError = true
            message = error.localizedDescription
            if reader != nil { message += " Осталась прежняя карта." }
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

    // The launcher retains the index between sessions, but not the last scene.
    func releaseScene() {
        models.removeAll()
        region = nil
        regionKey = nil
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
        guard let key = MapRegionKey(world), let loaded = regionKey, key.overlaps(loaded) else { return nil }
        // Adjacent cells share the installed region's 240 m search radius.
        return region
    }
}
