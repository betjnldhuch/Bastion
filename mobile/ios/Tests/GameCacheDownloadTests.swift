import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import BastionCore

final class GameCacheDownloadTests: XCTestCase {
    func testStopFollowsUnpackingButNeverTargetsTheNextInstall() {
        var control = CacheInstallControl()
        let buttonID = control.id
        let unpacking = Progress(totalUnitCount: 100)
        control.stop(buttonID, current: unpacking, pause: false)
        XCTAssertTrue(unpacking.isCancelled)
        XCTAssertTrue(control.stopped)
        control = CacheInstallControl()
        let next = Progress(totalUnitCount: 100)
        control.stop(buttonID, current: next, pause: true)
        XCTAssertFalse(next.isPaused)
        XCTAssertFalse(next.isCancelled)
        XCTAssertFalse(control.stopped)
        let nextID = control.id
        control.stop(nextID, current: next, pause: true)
        XCTAssertTrue(next.isPaused)
        XCTAssertTrue(next.isCancelled)
        XCTAssertTrue(control.stopped)
    }

    func testStopDuringCommitSuppressesPlayWithoutInterruptingCommit() {
        var control = CacheInstallControl()
        let buttonID = control.id
        control.stop(buttonID, current: nil, pause: false)
        XCTAssertTrue(control.stopped)
    }

    func testCacheResultsStayWithTheirServerAfterSelectionChanges() {
        var notices = CacheNotices()
        notices.record(.installed, server: "peace", selected: "peace")
        XCTAssertTrue(notices.items.isEmpty)
        notices.record(.paused, server: "peace", selected: "war")
        notices.record(.failed("Нет места"), server: "war", selected: "peace")
        XCTAssertEqual(notices.items.map(\.id), ["war", "peace"])
        notices.record(.installed, server: "peace", selected: "war")
        XCTAssertEqual(notices.items.map(\.outcome), [.installed, .failed("Нет места")])
        notices.clear("peace")
        XCTAssertEqual(notices.items.map(\.id), ["war"])
        notices.record(.cancelled, server: "war", selected: "war")
        XCTAssertTrue(notices.items.isEmpty)
        for id in 0...5 { notices.record(.cancelled, server: String(id), selected: "peace") }
        XCTAssertEqual(notices.items.map(\.id), ["5", "4", "3", "2"])
    }

    func testRetriesAreLimitedToTemporaryFailures() {
        var retry = CacheRetry()
        for error in [CacheTransferError.digest, .response, .space(CacheSpace(required: 1024, available: 0))] {
            XCTAssertNil(retry.next(after: error))
        }
        for code in [URLError.Code.cancelled, .serverCertificateUntrusted, .secureConnectionFailed, .badURL] {
            XCTAssertNil(retry.next(after: URLError(code)))
        }
        XCTAssertNil(retry.next(after: CancellationError()))
        XCTAssertEqual(retry.attempts, 0)
        XCTAssertEqual(retry.next(after: URLError(.networkConnectionLost)), 1)
        XCTAssertEqual(retry.next(after: CacheTransferError.interrupted), 2)
        XCTAssertEqual(retry.next(after: URLError(.timedOut)), 4)
        XCTAssertNil(retry.next(after: URLError(.notConnectedToInternet)))
        XCTAssertEqual(retry.attempts, 3)
    }

    func testPauseDuringRetryClearsCountdown() async throws {
        let progress = Progress(totalUnitCount: 3)
        var retry = CacheRetry()
        let delay = try XCTUnwrap(retry.next(after: URLError(.networkConnectionLost)))
        progress.pause()
        progress.cancel()
        do {
            try await retry.wait(seconds: delay, progress: progress)
            XCTFail("Retry must stop on pause")
        } catch is CancellationError {}
        XCTAssertNil(progress.userInfo[CacheRetry.statusKey])
    }

    func testSpeedIgnoresResumedBytesAndClearsAfterStall() {
        var meter = CacheSpeedMeter()
        meter.sample(300_000_000, at: 0)
        XCTAssertNil(meter.bytesPerSecond)
        meter.sample(302_000_000, at: 1)
        XCTAssertEqual(meter.bytesPerSecond, 2_000_000)
        XCTAssertEqual(meter.estimate(remaining: 3_000_000), "2.0 МБ/с · ≈ 2 с")
        XCTAssertNil(meter.estimate(remaining: 0))
        meter.sample(302_000_000, at: 4)
        XCTAssertNil(meter.bytesPerSecond)
        meter.sample(303_000_000, at: 5)
        meter.sample(0, at: 6)
        XCTAssertNil(meter.bytesPerSecond)
    }

    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private let address = URL(string: "https://cache.example.org/files/test.zip")!
    private var package: GameCachePackage {
        GameCachePackage(url: address, bytes: 3, unpackedBytes: 128, sha256: digest)
    }

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: address, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func testPeaceUsesFullArchiveAndResumesAfterRedirect() throws {
        let item = GameCachePackage.peace
        XCTAssertEqual(item.url.host, "github.com")
        XCTAssertEqual(item.url.lastPathComponent, "Bastion-iPhone-Full-Textures-cd648c2b.zip")
        XCTAssertNil(item.request(received: 0).value(forHTTPHeaderField: "Range"))
        let redirect = item.request(received: 1_048_576, redirect: address)
        XCTAssertEqual(redirect.url, address)
        XCTAssertEqual(redirect.value(forHTTPHeaderField: "Range"), "bytes=1048576-440147387")
        XCTAssertEqual(redirect.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
        XCTAssertEqual(item.requiredSpace(received: 0), 440_147_388 + 784_446_507 + (64 << 20))
        let window = try item.window(response(200, ["Content-Length": "440147388"]), received: 0)
        XCTAssertEqual(window.remaining, item.bytes)
        XCTAssertThrowsError(try item.window(response(200, ["Content-Length": "371286462"]), received: 0))
    }

    func testCacheActionsDistinguishPartialDownloadFromLocalInstall() {
        let full = GameCachePackage.peace
        XCTAssertEqual(full.installTitle(received: 0, updating: false), "Скачать и установить")
        XCTAssertEqual(full.installTitle(received: 0, updating: true), "Обновить кэш")
        XCTAssertEqual(full.installTitle(received: 1, updating: true), "Продолжить загрузку")
        XCTAssertEqual(full.sizeLabel(received: full.bytes - 1), "Осталось 1 МБ")
        XCTAssertEqual(full.installTitle(received: full.bytes, updating: true), "Установить из загрузки")
        XCTAssertEqual(full.sizeLabel(received: full.bytes), "ZIP загружен")
        XCTAssertEqual(full.requiredSpace(received: full.bytes), full.unpackedBytes + (64 << 20))
    }

    func testOnlyChangedVerifiedContentPromptsForFullCacheUpdate() {
        let package = GameCachePackage.peace
        var assets = GameAssets(placements: 45_107, skins: 310, vehicles: 212, textureDatabase: true)
        assets.interiorTextures = true
        assets.vehicleTextures = true
        XCTAssertTrue(assets.readyWithTextures)
        XCTAssertFalse(package.shouldOffer(assets: assets, installedDigest: nil))
        XCTAssertFalse(package.shouldOffer(assets: assets, installedDigest: package.sha256))
        XCTAssertTrue(package.shouldOffer(assets: assets, installedDigest: String(repeating: "a", count: 64)))
        XCTAssertEqual(LauncherAction.primary(assets: assets, package: package), .play)
        assets.vehicleTextures = false
        XCTAssertTrue(package.shouldOffer(assets: assets, installedDigest: package.sha256))
        XCTAssertTrue(package.shouldOffer(assets: nil, installedDigest: package.sha256))
    }

    func testInstallAndPlayRequiresSameDestinationAndNewCompleteCache() throws {
        let address = try XCTUnwrap(ServerEndpoint(host: "example.com", port: "7777"))
        func intent(_ version: Int, nick: String = "Ivan_Petrov", id: String = "peace",
                    api: RoleplayEndpoint? = nil) -> InstallPlayRequest {
            InstallPlayRequest(serverID: id, serverName: "Peace", address: address, api: api, nickname: nick,
                               package: .peace, version: version)
        }
        let request = intent(4)
        var assets = GameAssets(placements: 45_107, skins: 310, vehicles: 212, textureDatabase: true)
        XCTAssertFalse(request.completed(current: intent(5), assets: assets, installedDigest: request.package.sha256))
        assets.interiorTextures = true
        assets.vehicleTextures = true
        XCTAssertTrue(request.completed(current: intent(5), assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: nil, assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: intent(4), assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: intent(6), assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: intent(5, id: "war"), assets: assets, installedDigest: request.package.sha256))
        let reassigned = InstallPlayRequest(serverID: "peace", serverName: "War", address: address,
                                            api: nil, nickname: "Ivan_Petrov", package: .peace, version: 5)
        XCTAssertNotEqual(intent(5), reassigned)
        XCTAssertFalse(request.completed(current: reassigned, assets: assets, installedDigest: request.package.sha256))
        let alternate = try XCTUnwrap(ServerEndpoint(host: "example.com", port: "7778"))
        let redirected = InstallPlayRequest(serverID: "peace", serverName: "Peace", address: alternate, api: nil,
                                            nickname: "Ivan_Petrov", package: .peace, version: 5)
        XCTAssertFalse(request.completed(current: redirected, assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: intent(5, nick: "Other_Player"), assets: assets, installedDigest: request.package.sha256))
        XCTAssertFalse(request.completed(current: intent(5), assets: assets, installedDigest: nil))
        XCTAssertFalse(request.completed(current: intent(5), assets: assets, installedDigest: String(repeating: "0", count: 64)))
        let api = try XCTUnwrap(RoleplayEndpoint("https://example.com"))
        XCTAssertFalse(request.completed(current: intent(5, api: api), assets: assets, installedDigest: request.package.sha256))
    }

    func testUpdateLabelDistinguishesMissingTexturesFromResumeAndLocalInstall() {
        let full = GameCachePackage.peace
        XCTAssertEqual(full.updateLabel(received: 0, hasTextures: false), "Полные текстуры · 440 МБ")
        XCTAssertEqual(full.updateLabel(received: 0, hasTextures: true), "Обновить кэш · 440 МБ")
        XCTAssertEqual(full.updateLabel(received: full.bytes - 1, hasTextures: false), "Продолжить · Осталось 1 МБ")
        XCTAssertEqual(full.updateLabel(received: full.bytes, hasTextures: false), "Установить из загрузки")
    }

    func testRequiredSpaceAccountsForResumedBytesAndRoundsOnlyTheShortfall() {
        let full = GameCachePackage.peace
        let fresh = full.requiredSpace(received: 0)
        XCTAssertEqual(fresh, full.bytes + full.unpackedBytes + (64 << 20))
        let halfway = full.requiredSpace(received: full.bytes / 2)
        XCTAssertEqual(halfway, fresh - full.bytes / 2)
        XCTAssertEqual(full.requiredSpace(received: full.bytes), full.unpackedBytes + (64 << 20))
        XCTAssertNil(CacheSpace(required: fresh, available: nil).missing)
        XCTAssertEqual(CacheSpace(required: halfway, available: halfway).missing, 0)
        XCTAssertEqual(CacheSpace(required: halfway, available: fresh).missing, 0)
        let short = CacheSpace(required: halfway, available: halfway - 1_000_001)
        XCTAssertEqual(short.missing, 1_000_001)
        XCTAssertTrue(short.message.contains("ещё 2 МБ"))
        XCTAssertEqual(CacheTransferError.space(short).errorDescription, short.message)
    }

    func testBaseMapIsPlayableButStillNeedsTheFullDownload() {
        XCTAssertEqual(LauncherAction.primary(assets: nil, package: .peace), .install(.peace))
        XCTAssertEqual(LauncherAction.primary(assets: nil, package: nil), .connect)
        let incomplete = GameAssets(placements: 1, skins: 0, vehicles: 0, textureDatabase: false)
        XCTAssertEqual(LauncherAction.primary(assets: incomplete, package: .peace), .install(.peace))
        var assets = GameAssets(placements: 45_107, skins: 310, vehicles: 212, textureDatabase: true)
        XCTAssertTrue(assets.ready)
        XCTAssertEqual(LauncherAction.primary(assets: assets, package: .peace), .play)
        XCTAssertFalse(assets.readyWithTextures)
        assets.interiorTextures = true
        XCTAssertFalse(assets.readyWithTextures)
        assets.vehicleTextures = true
        XCTAssertTrue(assets.readyWithTextures)
        XCTAssertEqual(LauncherAction.primary(assets: assets, package: .peace), .play)
        assets.interiorTextures = false
        XCTAssertFalse(assets.readyWithTextures)
    }

    func testCatalogDirectArchiveResumesAtSavedSize() throws {
        let line = "ios_cache = Test.Example.org:7777 | \(address) | 300 | 600 | \(digest.uppercased())"
        let parsed = try XCTUnwrap(GameCachePackage.catalog(line)["test.example.org:7777"])
        XCTAssertEqual(parsed.sha256, digest)
        XCTAssertNil(parsed.request(received: 0).value(forHTTPHeaderField: "Range"))
        XCTAssertEqual(parsed.request(received: 28).value(forHTTPHeaderField: "Range"), "bytes=28-299")
        XCTAssertEqual(parsed.requiredSpace(received: 28), 872 + (64 << 20))
    }

    func testInvalidSourceIsNotUsed() {
        for bad in ["http://cache.example.org/a.zip", "https://user:pw@cache.example.org/a.zip",
                    "file:///private/a.zip", "../files.zip", "https://cache.example.org/a.zip#fragment"] {
            XCTAssertTrue(GameCachePackage.catalog("ios_cache = game:7777 | \(bad) | 2 | 2 | \(digest)").isEmpty)
        }
        for bad in ["-1 | 12 | \(digest)", "2 | 2147483649 | \(digest)", "2 | 4 | aabbccdd",
                    "1 | 5 | \(String(repeating: "g", count: 64))"] {
            XCTAssertTrue(GameCachePackage.catalog("ios_cache = game:7777 | \(address) | \(bad)").isEmpty)
        }
    }

    func testInvalidResponseCannotAppend() throws {
        for response in [response(404), response(403), response(206),
                         response(206, ["Content-Range": "bytes 0-2/3"]),
                         response(206, ["Content-Range": "bytes 1-2/4"]),
                         response(200, ["Content-Encoding": "gzip"])] {
            XCTAssertThrowsError(try package.window(response, received: 1))
        }
        var part = try package.window(response(206, ["Content-Range": "bytes 1-2/3"]), received: 1)
        XCTAssertThrowsError(try part.take(Data("oops".utf8)))
        XCTAssertEqual(try part.take(Data("bc".utf8)), Data("bc".utf8))
        XCTAssertEqual(part.remaining, 0)
    }

    func testReplayAndVerificationDoNotInflateSavedBytes() throws {
        let saved: Int64 = 300_000_000
        let progress = Progress(totalUnitCount: GameCachePackage.peace.bytes)
        progress.completedUnitCount = saved
        let stage = CacheStage(.replay, completed: 87_000_000, total: saved)
        progress.setUserInfoObject(stage, forKey: CacheStage.key)
        XCTAssertEqual(progress.userInfo[CacheStage.key] as? CacheStage, stage)
        XCTAssertEqual(stage.percent, 29)
        XCTAssertEqual(progress.completedUnitCount, saved)
        XCTAssertEqual(CacheStage(.verifying, completed: 0, total: 0).percent, 0)
        XCTAssertEqual(CacheStage(.verifying, completed: 1, total: 2).percent, 50)
        XCTAssertEqual(CacheStage(.verifying, completed: 4, total: 3).percent, 100)
    }

    func testMirrorIgnoringRangeSkipsSavedBytes() throws {
        var part = try package.window(response(200), received: 1)
        var out = Data("a".utf8)
        for chunk in ["ab", "c"] {
            out.append(try part.take(Data(chunk.utf8)))
        }
        XCTAssertEqual(out, Data("abc".utf8))
        XCTAssertEqual(part.remaining, 0)
        XCTAssertThrowsError(try part.take(Data([0])))
        XCTAssertEqual(part.remaining, 0)
    }

    func testInterruptedTransferSurvivesRestartButNotReplacement() throws {
        let storage = GameCacheStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try storage.prepare()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let part = storage.partial(digest)
        let old = storage.partial(GameCachePackage.peace.sha256)
        try Data([1]).write(to: part)
        try Data([2]).write(to: old)
        storage.removeOldDownloads(except: digest)
        XCTAssertNil(try storage.restore())
        XCTAssertEqual(try Data(contentsOf: part), Data([1]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        try storage.commit(.folder(Data([3])))
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    }

    #if canImport(CryptoKit)
    func testMirrorRestartClearsStageAfterVerifying() async throws {
        let storage = GameCacheStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try storage.prepare()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        try Data("a".utf8).write(to: storage.partial(digest))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CacheFixtureProtocol.self]
        let item = GameCachePackage(url: address.appendingPathComponent("mirror"), bytes: 3,
                                    unpackedBytes: 128, sha256: digest)
        let progress = Progress(totalUnitCount: 3)
        let file = try await item.download(in: storage, progress: progress, configuration: config)
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        XCTAssertEqual(progress.completedUnitCount, 3)
        XCTAssertNil(progress.userInfo[CacheStage.key])
    }

    func testTruncatedResponseAutomaticallyResumesFromActualFileLength() async throws {
        let storage = GameCacheStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CacheFixtureProtocol.self]
        let item = GameCachePackage(url: address.appendingPathComponent("short"), bytes: 3,
                                    unpackedBytes: 128, sha256: digest)
        let progress = Progress(totalUnitCount: 3)
        let file = try await item.download(in: storage, progress: progress, configuration: config)
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        XCTAssertEqual(progress.completedUnitCount, 3)
        XCTAssertNil(progress.userInfo[CacheRetry.statusKey])
    }

    func testDirectDownloadAndResumePersistOnlyVerifiedData() async throws {
        let storage = GameCacheStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try storage.prepare()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let part = storage.partial(digest)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CacheFixtureProtocol.self]
        let fresh = try await package.download(in: storage, progress: Progress(totalUnitCount: 3), configuration: config)
        XCTAssertEqual(try Data(contentsOf: fresh), Data("abc".utf8))
        try Data("a".utf8).write(to: part)
        let paused = Progress(totalUnitCount: 3)
        paused.pause()
        paused.cancel()
        do {
            _ = try await package.download(in: storage, progress: paused, configuration: config)
            XCTFail("Пауза не остановила загрузку")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: part), Data("a".utf8))
        let progress = Progress(totalUnitCount: 3)
        let file = try await package.download(in: storage, progress: progress, configuration: config)
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        XCTAssertEqual(progress.completedUnitCount, 3)
        XCTAssertNil(try storage.restore())
        storage.failedInstall(digest, error: CocoaError(.fileWriteOutOfSpace))
        let offline = URLSessionConfiguration.ephemeral
        offline.protocolClasses = [RejectCacheNetwork.self]
        let retained = try await package.download(in: storage, progress: Progress(totalUnitCount: 3), configuration: offline)
        XCTAssertEqual(try Data(contentsOf: retained), Data("abc".utf8))
        var control = CacheInstallControl()
        let unpack = Progress(totalUnitCount: 100)
        let button = control.id
        control.stop(button, current: unpack, pause: true)
        XCTAssertTrue(unpack.isPaused)
        XCTAssertTrue(unpack.isCancelled)
        let errors: [Error] = [CancellationError(), NSError(domain: "Bastion.Cache", code: 1)]
        for error in errors {
            storage.failedInstall(digest, error: error, paused: unpack.isPaused)
            let resumed = try await package.download(in: storage, progress: Progress(totalUnitCount: 3),
                                                     configuration: offline)
            XCTAssertEqual(try Data(contentsOf: resumed), Data("abc".utf8))
        }
        try Data("abd".utf8).write(to: part)
        do {
            _ = try await package.download(in: storage, progress: Progress(totalUnitCount: 3), configuration: config)
            XCTFail("Повреждённый кэш прошёл проверку")
        } catch CacheTransferError.digest {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        try Data("a".utf8).write(to: part)
        let cancelled = Progress(totalUnitCount: 3)
        cancelled.cancel()
        do {
            _ = try await package.download(in: storage, progress: cancelled, configuration: config)
            XCTFail("Отменённая загрузка не остановилась")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    }
    #endif
}

#if canImport(CryptoKit)
private final class RejectCacheNetwork: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTFail("A complete archive must be verified without making a network request")
        client?.urlProtocol(self, didFailWithError: URLError(.badURL))
    }
    override func stopLoading() {}
}

private final class CacheFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        guard range == nil || range == "bytes=1-2" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if request.url?.lastPathComponent == "mirror" {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Length": "3"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("a".utf8))
            client?.urlProtocol(self, didLoad: Data("bc".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let headers = range == nil ? ["Content-Length": "3"] : ["Content-Range": "bytes 1-2/3", "Content-Length": "2"]
        let response = HTTPURLResponse(url: request.url!, statusCode: range == nil ? 200 : 206,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // One byte is below the UI progress threshold. A restart from zero
        // would produce another truncated response until the retries run out.
        let first = request.url?.lastPathComponent == "short" ? "a" : "abc"
        client?.urlProtocol(self, didLoad: Data((range == nil ? first : "bc").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
