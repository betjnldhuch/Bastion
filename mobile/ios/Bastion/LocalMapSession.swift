import Foundation
import CryptoKit
import SwiftUI
import SceneKit
import UIKit

// File reads and mesh construction run serially off the UI thread.
private actor LocalMapReader {
    private let files: BastionMapFiles

    init(_ url: URL) throws { files = try BastionMapFiles(directory: url) }

    var assets: GameAssets {
        GameAssets(placements: Int(files.placementCount), skins: Int(files.pedestrianCount),
                   vehicles: Int(files.vehicleCount), textureDatabase: files.hasTextureDatabase,
                   interiorTextures: files.hasInteriorTextures, vehicleTextures: files.hasVehicleTextures)
    }

    func load(_ model: StreamedModel) -> (node: SCNNode, footprint: RoadFootprint?)? {
        switch model {
        case .vehicle(let id):
            guard let number = Int32(exactly: id), let node = files.vehicle(modelID: number) else { return nil }
            let road = VehicleSilhouette(model: id).roadHalfSize != nil
            return (node, road ? RoadFootprint(prototype: node) : nil)
        case .pedestrian(let id):
            guard let id = Int32(exactly: id), let node = files.pedestrian(modelID: id) else { return nil }
            return (node, nil)
        }
    }

    func region(_ key: MapRegionKey) throws -> (BastionMapRegion, MapFloors) {
        try Task.checkCancellation()
        let map = files.region(x: Float(key.x * 64 + 32), y: Float(key.y * 64 + 32),
                               z: Float(key.z * 32 + 16), interior: key.interior)
        try Task.checkCancellation()
        return (map, MapFloors(map.node))
    }
}

@MainActor
final class CacheInstallations: ObservableObject {
    static let shared = CacheInstallations()
    @Published private(set) var running: [LocalMapSession] = []
    private var previousIdleSetting = false
    var selectedServerID = ""
    @Published private(set) var notices = CacheNotices()

    func dismiss(_ server: String) {
        guard notices.items.contains(where: { $0.id == server }) else { return }
        notices.clear(server)
    }

    func start(_ map: LocalMapSession) {
        dismiss(map.serverID)
        if running.isEmpty {
            previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        running.append(map)
    }

    func finish(_ map: LocalMapSession, outcome: CacheNotices.Outcome?) {
        if let outcome {
            notices.record(outcome, server: map.serverID, selected: selectedServerID)
        }
        running.removeAll { $0 === map }
        if running.isEmpty { UIApplication.shared.isIdleTimerDisabled = previousIdleSetting }
    }
}

@MainActor
final class LocalMapSession: ObservableObject {
    let serverID: String
    private(set) var installedDigest: String?
    @Published private(set) var version = 0
    @Published private(set) var assets: GameAssets?
    @Published private(set) var region: BastionMapRegion?
    private(set) var floors: MapFloors?
    @Published private(set) var regionKey: MapRegionKey?
    @Published private(set) var message = ""
    @Published private(set) var opening = false
    @Published private(set) var hasError = false
    @Published private(set) var damaged = false
    @Published private(set) var models: [StreamedModel: SCNNode] = [:]
    private(set) var roadFootprints: [Int: RoadFootprint] = [:]
    private var reader: LocalMapReader?
    private var selection = UUID()
    private var restored = false
    private let bookmarkKey: String

    private let storage: GameCacheStorage
    private(set) var installControl = CacheInstallControl()
    @Published private(set) var installation: Progress?

    func stopInstallation(_ id: UUID, pause: Bool = false) {
        installControl.stop(id, current: installation, pause: pause && installation?.isPausable == true)
    }

    @Published var package: GameCachePackage?
    @Published private(set) var downloading = false

    init(server: String) {
        serverID = server
        let key = SHA256.hash(data: Data(server.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GameCaches", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
        #if DEBUG && targetEnvironment(simulator)
        if let run = LauncherProfile.run {
            bookmarkKey = "bastion.test.folder." + run.uuidString + "." + server
            storage = GameCacheStorage(root: FileManager.default.temporaryDirectory
                .appendingPathComponent(run.uuidString).appendingPathComponent(key))
            return
        }
        #endif
        bookmarkKey = "bastion.map.folder." + server
        storage = GameCacheStorage(root: root)
    }

    func restore(recheck: Bool = false) async {
        guard !opening, !restored || recheck else { return }
        await load(.saved(LauncherProfile.defaults.data(forKey: bookmarkKey), recheck))
        if reader == nil, let folder = Bundle.main.url(forResource: "BastionGameCache", withExtension: nil) {
            await load(.bundled(folder))
        }
    }

    func open(_ url: URL, archive: Bool) async {
        guard !opening else { return }
        await load(archive ? .zip(url) : .folder(url))
    }

    var offeredDownload: GameCachePackage? {
        guard let package, damaged || package.shouldOffer(assets: assets, installedDigest: installedDigest) else { return nil }
        return package
    }

    func downloadedBytes(_ package: GameCachePackage) -> Int64 {
        let part = storage.partial(package.sha256)
        guard let size = try? part.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, Int64(size) <= package.bytes else { return 0 }
        return Int64(size)
    }

    func discardDownload(_ package: GameCachePackage) {
        guard !opening, self.package == package, downloadedBytes(package) > 0 else { return }
        do {
            try storage.discardDownload(package.sha256)
            CacheInstallations.shared.dismiss(serverID)
            hasError = false
            message = "Загрузка удалена. Установленная игра не изменена."
        } catch {
            hasError = true
            message = "Не удалось удалить загруженный архив."
        }
    }

    func downloadAndInstall(_ package: GameCachePackage, reinstall: Bool = false) async {
        guard !opening, self.package == package, reinstall || offeredDownload == package else { return }
        await load(.remote(package))
    }

    private enum Input: Sendable {
        case saved(Data?, Bool), bundled(URL), folder(URL), zip(URL), remote(GameCachePackage)
    }

    private struct Opened {
        let reader: LocalMapReader
        let assets: GameAssets
        let label: String
        let record: GameCacheStorage.Source?
        let digest: String?
    }

    private func load(_ input: Input) async {
        restored = true
        installControl = CacheInstallControl()
        opening = true
        hasError = false
        message = ""
        let installing: Bool
        switch input {
        case .remote, .zip: installing = true
        default: installing = false
        }
        var outcome: CacheNotices.Outcome?
        if installing { CacheInstallations.shared.start(self) }
        if case .folder = input { CacheInstallations.shared.dismiss(serverID) }
        defer {
            if installing { CacheInstallations.shared.finish(self, outcome: outcome) }
            installation = nil
            downloading = false
            opening = false
        }
        let progress = Progress(totalUnitCount: -1)
        // Only a catalog archive has a persistent, resumable source.
        progress.isPausable = false
        if case .zip = input { installation = progress }
        let storage = self.storage
        let request = selection
        let preserveCompleteMap = assets?.ready == true
        let preserveTextures = assets?.readyWithTextures == true
        let reusePeace = reader == nil && package == .peace
        do {
            let opened: Opened?
            if case .remote(let package) = input {
                downloading = true
                let transfer = Progress(totalUnitCount: package.bytes)
                transfer.isPausable = true
                installation = transfer
                let file = try await package.download(in: storage, progress: transfer)
                try storage.checkVerifiedTransfer(package.sha256, progress: transfer)
                downloading = false
                progress.isPausable = true
                installation = progress
                opened = try await Task.detached(priority: .userInitiated) {
                    do {
                        if progress.isCancelled { throw CancellationError() }
                        return try await Self.index(.zip(file), storage: storage, progress: progress,
                                                    preserveCompleteMap: preserveCompleteMap,
                                                    requireTextures: preserveTextures || package.sha256 == GameCachePackage.peace.sha256,
                                                    verifiedDigest: package.sha256)
                    } catch {
                        storage.failedInstall(package.sha256, error: error, paused: progress.isPaused)
                        throw error
                    }
                }.value
            } else {
                opened = try await Task.detached(priority: .userInitiated) {
                    try await Self.index(input, storage: storage, progress: progress,
                                         preserveCompleteMap: preserveCompleteMap, reusePeace: reusePeace)
                }.value
            }
            guard let opened, selection == request else { return }
            if let record = opened.record {
                installation = nil
                try await Task.detached(priority: .userInitiated) {
                    do {
                        if progress.isCancelled { throw CancellationError() }
                        try storage.commit(record)
                    } catch {
                        if case .archive(let id, let digest) = record {
                            storage.discard(id)
                            if let digest { storage.failedInstall(digest, error: error, paused: progress.isPaused) }
                        }
                        throw error
                    }
                }.value
                LauncherProfile.defaults.removeObject(forKey: bookmarkKey)
            }
            selection = UUID()
            releaseScene()
            reader = opened.reader
            outcome = .installed
            damaged = false
            installedDigest = opened.digest
            assets = opened.assets
            version += 1
            let index = opened.assets
            message = "\(opened.label) · объектов \(index.placements), скинов \(index.skins), машин \(index.vehicles)"
        } catch {
            guard selection == request else { return }
            // The native unzipper can report cancellation as NSError. During
            // the handoff to commit, installation is nil but progress survives.
            if case .remote(let package) = input,
               installation?.isPaused == true || progress.isPaused,
               !(error is CacheTransferError) {
                outcome = .paused
                message = downloadedBytes(package) == package.bytes
                    ? "Установка на паузе. ZIP сохранён. При продолжении проверка и распаковка начнутся заново."
                    : "Загрузка приостановлена. Можно продолжить позже."
                return
            }
            hasError = true
            message = installControl.stopped || progress.isCancelled || error is CancellationError ? "Установка отменена." : error.localizedDescription
            if case .remote(let package) = input, downloadedBytes(package) == package.bytes {
                message += " ZIP сохранён. Повтори установку без скачивания."
            }
            if error is CacheIntegrity.Damage { damaged = true }
            else if reader != nil { message += " Осталась прежняя карта." }
            outcome = installControl.stopped || progress.isCancelled || error is CancellationError ? .cancelled : .failed(message)
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    // Only the isolated upgrade test reads this stored ZIP member. No other
    // entry (in particular the historical application) is ever extracted.
    private nonisolated static func legacyPeace(in storage: GameCacheStorage, progress: Progress) async throws -> Opened? {
        let map = GameCachePackage(
            url: URL(string: "https://github.com/betjnldhuch/Bastion/releases/download/ios-peace-test-55efd01f/Bastion-Peace-iPhone-Test.zip")!,
            bytes: 371_286_462, unpackedBytes: 612_666_049,
            sha256: "29974f9a6b3c295b0cee11975c00736e3e23c37408285f5226343ad6e3dd3271")
        let start: Int64 = 81_151_520
        var request = URLRequest(url: map.url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(start)-\(start + map.bytes - 1)", forHTTPHeaderField: "Range")
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw CacheTransferError.response }
        let zip: URL
        if http.statusCode == 206 {
            zip = file
        } else if http.statusCode == 200 {
            // A redirect may drop Range. Map the response from disk, never into RAM as a whole.
            let outer = try Data(contentsOf: file, options: .alwaysMapped)
            guard outer.count == 452_438_185 else { throw CacheTransferError.response }
            zip = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try outer[Int(start)..<Int(start + map.bytes)].write(to: zip, options: .withoutOverwriting)
        } else {
            throw CacheTransferError.response
        }
        defer { if zip != file { try? FileManager.default.removeItem(at: zip) } }
        try map.verify(zip, progress: progress)
        return try await index(.zip(zip), storage: storage, progress: progress,
                               preserveCompleteMap: false)
    }
    #endif

    private nonisolated static func index(_ input: Input, storage: GameCacheStorage, progress: Progress,
                                          preserveCompleteMap: Bool, reusePeace: Bool = false, requireTextures: Bool = false,
                                          verifiedDigest: String? = nil) async throws -> Opened? {
        var digest = verifiedDigest
        var record: GameCacheStorage.Source?
        var staged: UUID?
        var saveBookmark = false
        let url: URL
        let label: String
        defer {
            if let staged { storage.discard(staged) }
        }
        switch input {
        case .remote:
            throw CacheTransferError.response
        case .saved(let legacy, let recheck):
            let existing = try storage.restore() ?? legacy.map(GameCacheStorage.Source.folder)
            guard let source = existing else {
                #if DEBUG && targetEnvironment(simulator)
                if reusePeace, let run = ProcessInfo.processInfo.environment["BASTION_UI_LEGACY_PEACE"],
                   UUID(uuidString: run) != nil,
                   run == ProcessInfo.processInfo.environment["BASTION_UI_RUN"],
                   run == storage.root.deletingLastPathComponent().lastPathComponent {
                    return try await legacyPeace(in: storage, progress: progress)
                }
                #endif
                guard reusePeace else { return nil }
                return try await storage.stageInstalledPeace { (id: UUID, folder: URL) -> Opened? in
                    if progress.isCancelled { throw CancellationError() }
                    do { _ = try CacheIntegrity.check(in: folder, progress: progress) }
                    catch is CancellationError { throw CancellationError() }
                    catch { return nil }
                    guard let reader = try? LocalMapReader(folder) else { return nil }
                    let assets = await reader.assets
                    if progress.isCancelled { throw CancellationError() }
                    guard assets.readyWithTextures else { return nil }
                    let hash = GameCachePackage.peace.sha256
                    return Opened(reader: reader, assets: assets, label: "Кэш Peace восстановлен",
                                  record: .archive(id, digest: hash), digest: hash)
                }
            }
            switch source {
            case .archive(let id, let savedDigest):
                digest = savedDigest
                url = storage.directory(id)
                if recheck {
                    if let count = try CacheIntegrity.check(in: url, progress: progress) {
                        label = "Сверка SHA-256 пройдена · файлов: \(count)"
                    } else {
                        label = "Проверена структура карты. Для сверки содержимого установи кэш заново из ZIP или каталога"
                    }
                } else {
                    label = "Установленная карта"
                }
            case .folder(let bookmark):
                var stale = false
                url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil,
                              bookmarkDataIsStale: &stale)
                saveBookmark = stale || legacy != nil
                label = recheck ? "Проверена только структура карты из папки" : "Карта из папки"
            }
        case .bundled(let folder):
            url = folder
            label = "Встроенная карта"
        case .folder(let folder):
            url = folder
            saveBookmark = true
            label = "Карта из папки"
        case .zip(let file):
            let id = UUID()
            try storage.prepare()
            url = storage.directory(id)
            staged = id
            try unpack(file, to: url, progress: progress)
            record = .archive(id, digest: digest)
            label = "Установленная карта"
        }
        if progress.isCancelled { throw CancellationError() }
        let candidate = try LocalMapReader(url)
        let index = await candidate.assets
        if progress.isCancelled { throw CancellationError() }
        if !index.ready && (index.placements == 0 || staged != nil || preserveCompleteMap) {
            throw NSError(domain: "Bastion.Cache", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "В кэше не найдены \(index.missing.joined(separator: ", "))."
            ])
        }
        if requireTextures && !index.readyWithTextures {
            throw NSError(domain: "Bastion.Cache", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Не удалось подключить текстуры интерьеров и транспорта."
            ])
        }
        if staged != nil {
            try CacheIntegrity.record(in: url, progress: progress)
            if progress.isCancelled { throw CancellationError() }
        }
        if saveBookmark {
            record = .folder(try url.bookmarkData(options: [.minimalBookmark],
                                                  includingResourceValuesForKeys: nil, relativeTo: nil))
        }
        staged = nil
        return Opened(reader: candidate, assets: index, label: label, record: record, digest: digest)
    }

    private nonisolated static func unpack(_ file: URL, to folder: URL, progress: Progress) throws {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) { url in
            result = Result { try BastionMapFiles.unpack(url, to: folder, progress: progress) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        try result.get()
    }

    func showModels(_ ids: [StreamedModel]) async {
        guard let reader else { return }
        let current = selection
        var visible = models.filter { ids.contains($0.key) }
        var sizes = roadFootprints
        for id in ids where visible[id] == nil {
            guard !Task.isCancelled, current == selection else { return }
            let loaded = await reader.load(id)
            visible[id] = loaded?.node
            if case .vehicle(let number) = id, let footprint = loaded?.footprint {
                sizes[number] = footprint
            }
        }
        guard !Task.isCancelled, current == selection else { return }
        // Retain dimensions after eviction without holding the vehicle meshes.
        roadFootprints = sizes
        models = visible
    }

    // The launcher retains the index between sessions, but not the last scene.
    func releaseScene() {
        roadFootprints.removeAll()
        models.removeAll()
        floors = nil
        region = nil
        regionKey = nil
    }

    func show(_ key: MapRegionKey?, prepare: @MainActor (SCNNode) async -> Void) async {
        guard let key, let reader else { floors = nil; region = nil; regionKey = nil; return }
        if regionKey == key { return }
        let current = selection
        do {
            #if DEBUG && targetEnvironment(simulator)
            let started = ProcessInfo.processInfo.systemUptime
            #endif
            let (built, index) = try await reader.region(key)
            #if DEBUG && targetEnvironment(simulator)
            let decoded = ProcessInfo.processInfo.systemUptime
            #endif
            try Task.checkCancellation()
            guard current == selection else { return }
            // Keep the previous overlapping cell interactive while streaming.
            // Adjacent cells also contain newly decoded meshes. Prepare them
            // before publishing, while the old region still handles contacts.
            if built.drawn > 0 {
                await prepare(built.node)
                try Task.checkCancellation()
                guard current == selection else { return }
            }
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["BASTION_UI_STATION_DRIVE"] != nil {
                let ready = ProcessInfo.processInfo.systemUptime
                print(String(format: "Bastion station region shared=%d/%d, objects=%d, build=%.1f ms, prepare=%.1f ms",
                             Int(built.reusedModels), Int(built.uniqueModels), Int(built.drawn),
                             (decoded - started) * 1000, (ready - decoded) * 1000))
            }
            #endif
            floors = index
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
