import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import BastionCore

final class GameCacheDownloadTests: XCTestCase {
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
private final class CacheFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        guard range == nil || range == "bytes=1-2" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let headers = range == nil ? ["Content-Length": "3"] : ["Content-Range": "bytes 1-2/3", "Content-Length": "2"]
        let response = HTTPURLResponse(url: request.url!, statusCode: range == nil ? 200 : 206,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((range == nil ? "abc" : "bc").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
