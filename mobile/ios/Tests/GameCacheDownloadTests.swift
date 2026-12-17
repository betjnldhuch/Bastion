import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import BastionCore

final class GameCacheDownloadTests: XCTestCase {
    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private let address = URL(string: "https://cache.example.org/files/test.zip")!
    private var package: GameCachePackage {
        GameCachePackage(url: address, offset: 4, bytes: 3, sourceBytes: 9, unpackedBytes: 128, sha256: digest)
    }

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: address, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func testOnlyMapBytesRequestedFromBundledRelease() {
        let item = GameCachePackage.peace
        XCTAssertEqual(item.request(received: 0).value(forHTTPHeaderField: "Range"), "bytes=81151520-452437981")
        let redirect = item.request(received: 1_048_576, redirect: address)
        XCTAssertEqual(redirect.url, address)
        XCTAssertEqual(redirect.value(forHTTPHeaderField: "Range"), "bytes=82200096-452437981")
        XCTAssertEqual(redirect.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
        XCTAssertEqual(item.requiredSpace(received: 0), 371_286_462 + 612_666_049 + (64 << 20))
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
                         response(206, ["Content-Range": "bytes 4-6/9"]),
                         response(206, ["Content-Range": "bytes 5-6/10"]),
                         response(200, ["Content-Encoding": "gzip"])] {
            XCTAssertThrowsError(try package.window(response, received: 1))
        }
        var part = try package.window(response(206, ["Content-Range": "bytes 5-6/9"]), received: 1)
        XCTAssertThrowsError(try part.take(Data("oops".utf8)))
        XCTAssertEqual(try part.take(Data("bc".utf8)), Data("bc".utf8))
        XCTAssertEqual(part.remaining, 0)
    }

    func testMirrorIgnoringRangeSkipsWrapperAndPartial() throws {
        var part = try package.window(response(200), received: 1)
        var out = Data("a".utf8)
        for chunk in ["012", "3ab", "c!!"] {
            out.append(try part.take(Data(chunk.utf8)))
        }
        XCTAssertEqual(out, Data("abc".utf8))
        XCTAssertEqual(part.body, 0)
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
    func testDownloadPersistsOnlyVerifiedInnerPayload() async throws {
        let storage = GameCacheStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try storage.prepare()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let part = storage.partial(digest)
        try Data("a".utf8).write(to: part)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CacheFixtureProtocol.self]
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
        guard request.value(forHTTPHeaderField: "Range") == "bytes=5-6" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 206, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Range": "bytes 5-6/9", "Content-Length": "2"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("bc".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
