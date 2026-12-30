import Foundation
import XCTest
@testable import BastionCore

final class GameCacheStorageTests: XCTestCase {
    #if canImport(CryptoKit)
    func testIntegrityChecksContentsMissingFilesAndCancellation() throws {
        let root = try store().root
        let folder = root.appendingPathComponent("texdb")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = folder.appendingPathComponent("body.txd")
        let second = root.appendingPathComponent("city.img")
        try Data([1, 2]).write(to: first)
        try Data([3]).write(to: second)
        let progress = Progress(totalUnitCount: -1)
        XCTAssertNil(try CacheIntegrity.check(in: root, progress: progress))
        try CacheIntegrity.record(in: root, progress: progress)
        XCTAssertEqual(try CacheIntegrity.check(in: root, progress: progress), 2)
        try Data([2, 1]).write(to: first)
        try FileManager.default.removeItem(at: second)
        XCTAssertThrowsError(try CacheIntegrity.check(in: root, progress: progress)) { error in
            XCTAssertEqual((error as? CacheIntegrity.Damage)?.names, ["city.img", "texdb/body.txd"])
        }
        XCTAssertThrowsError(try CacheIntegrity.record(in: root, progress: progress))
        progress.cancel()
        XCTAssertThrowsError(try CacheIntegrity.check(in: root, progress: progress)) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testIntegrityRejectsLinkedContent() throws {
        let root = try store().root
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        XCTAssertThrowsError(try CacheIntegrity.record(in: root, progress: Progress(totalUnitCount: -1)))
    }
    #endif

    private func store() throws -> GameCacheStorage {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let cache = GameCacheStorage(root: root)
        XCTAssertNil(try cache.restore())
        try cache.prepare()
        return cache
    }

    func testPeaceAddressChangeReusesOnlyCommittedFullPackage() async throws {
        let parent = try store().root
        let old = GameCacheStorage(root: parent.appendingPathComponent(String(repeating: "a", count: 64)))
        let new = GameCacheStorage(root: parent.appendingPathComponent(String(repeating: "b", count: 64)))
        let digest = GameCachePackage.peace.sha256
        let id = UUID()
        let files = FileManager.default
        try files.createDirectory(at: old.directory(id), withIntermediateDirectories: true)
        let marker = old.directory(id).appendingPathComponent("model")
        try Data([1]).write(to: marker)
        func checkUnavailable() async {
            let item: UUID? = await new.stageInstalledPeace { key, _ in key }
            XCTAssertNil(item)
        }
        try old.commit(.archive(id))
        await checkUnavailable()
        try old.commit(.archive(id, digest: String(repeating: "f", count: 64)))
        await checkUnavailable()
        try old.commit(.archive(id, digest: digest))
        let pending = old.directory(UUID())
        try files.createDirectory(at: pending, withIntermediateDirectories: true)
        try new.prepare()
        try Data([2]).write(to: new.partial(digest))
        await checkUnavailable()
        try new.discardDownload(digest)
        let rejected: UUID? = await new.stageInstalledPeace { _, _ in nil }
        XCTAssertNil(rejected)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: new.root.path), [])
        XCTAssertNil(try new.restore())
        let broken = GameCacheStorage(root: parent.appendingPathComponent(String(repeating: "0", count: 64)))
        let badID = UUID()
        try files.createDirectory(at: broken.directory(badID), withIntermediateDirectories: true)
        try broken.commit(.archive(badID, digest: digest))
        var checked = 0
        let valid: UUID? = await new.stageInstalledPeace { key, url in
            checked += 1
            return files.fileExists(atPath: url.appendingPathComponent("model").path) ? key : nil
        }
        XCTAssertEqual(checked, 2)
        let copy = try XCTUnwrap(valid)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: new.root.path), [copy.uuidString])
        XCTAssertTrue(files.fileExists(atPath: broken.directory(badID).path))
        XCTAssertTrue(files.fileExists(atPath: pending.path))
        try new.commit(.archive(copy, digest: digest))
        await checkUnavailable()
        XCTAssertEqual(try old.restore(), .archive(id, digest: digest))
        try files.removeItem(at: marker)
        XCTAssertEqual(try Data(contentsOf: new.directory(copy).appendingPathComponent("model")), Data([1]))
        XCTAssertEqual(try new.restore(), .archive(copy, digest: digest))
    }

    func testVerifiedTransferHandoffKeepsZipOnlyOnPauseAndPreservesInstalledMap() throws {
        let cache = try store()
        let old = UUID()
        let digest = GameCachePackage.peace.sha256
        let file = cache.partial(digest)
        let bytes = Data([1, 2, 3])
        try FileManager.default.createDirectory(at: cache.directory(old), withIntermediateDirectories: false)
        try cache.commit(.archive(old))
        try bytes.write(to: file)
        let finished = Progress(totalUnitCount: 3)
        finished.completedUnitCount = 3
        try cache.checkVerifiedTransfer(digest, progress: finished)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        for pause in [true, false] {
            var control = CacheInstallControl()
            let transfer = Progress(totalUnitCount: 3)
            transfer.isPausable = true
            transfer.completedUnitCount = 3
            let id = control.id
            control.stop(id, current: transfer, pause: pause)
            XCTAssertThrowsError(try cache.checkVerifiedTransfer(digest, progress: transfer)) {
                XCTAssertTrue($0 is CancellationError)
            }
            XCTAssertEqual(try cache.restore(), .archive(old))
            XCTAssertTrue(FileManager.default.fileExists(atPath: cache.directory(old).path))
            XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), pause)
            if pause { XCTAssertEqual(try Data(contentsOf: file), bytes) }
        }
    }

    func testPausedExtractionRestoresOldMapAndKeepsDownloadUntilCommit() throws {
        let cache = try store()
        let old = UUID(), incomplete = UUID(), next = UUID()
        let manager = FileManager.default
        let digest = GameCachePackage.peace.sha256
        let saved = Data([1, 2, 3])
        try manager.createDirectory(at: cache.directory(old), withIntermediateDirectories: false)
        try cache.commit(.archive(old))
        try saved.write(to: cache.partial(digest))
        try manager.createDirectory(at: cache.directory(incomplete), withIntermediateDirectories: false)
        cache.failedInstall(digest, error: CancellationError(), paused: true)

        let restarted = GameCacheStorage(root: cache.root)
        XCTAssertEqual(try restarted.restore(), .archive(old))
        XCTAssertTrue(manager.fileExists(atPath: restarted.directory(old).path))
        XCTAssertFalse(manager.fileExists(atPath: restarted.directory(incomplete).path))
        XCTAssertEqual(try Data(contentsOf: restarted.partial(digest)), saved)
        try manager.createDirectory(at: restarted.directory(next), withIntermediateDirectories: false)
        try restarted.commit(.archive(next, digest: digest))
        XCTAssertEqual(try restarted.restore(), .archive(next, digest: digest))
        XCTAssertFalse(manager.fileExists(atPath: restarted.partial(digest).path))
        XCTAssertFalse(manager.fileExists(atPath: restarted.directory(old).path))
    }

    func testLegacyArchiveAndVerifiedReplacementSurviveRestart() throws {
        enum LegacySource: Codable, Equatable { case archive(UUID), folder(Data) }
        let cache = try store()
        let old = UUID(), next = UUID()
        let manager = FileManager.default
        let file = cache.root.appendingPathComponent("source.json")
        try manager.createDirectory(at: cache.directory(old), withIntermediateDirectories: false)
        try JSONEncoder().encode(LegacySource.archive(old)).write(to: file)
        XCTAssertEqual(try cache.restore(), .archive(old))
        XCTAssertTrue(manager.fileExists(atPath: cache.directory(old).path))

        let updated = GameCacheStorage.Source.archive(next, digest: GameCachePackage.peace.sha256)
        XCTAssertThrowsError(try cache.commit(updated))
        XCTAssertEqual(try cache.restore(), .archive(old))
        try manager.createDirectory(at: cache.directory(next), withIntermediateDirectories: false)
        try cache.commit(updated)
        XCTAssertEqual(try GameCacheStorage(root: cache.root).restore(), updated)
        XCTAssertTrue(manager.fileExists(atPath: cache.directory(next).path))
        XCTAssertFalse(manager.fileExists(atPath: cache.directory(old).path))
        XCTAssertEqual(try JSONDecoder().decode(LegacySource.self, from: Data(contentsOf: file)), .archive(next))
        XCTAssertThrowsError(try cache.commit(.archive(UUID(), digest: "different")))
        XCTAssertEqual(try cache.restore(), updated)
    }

    func testCleanupSkipsDirectoriesAndLinks() throws {
        let cache = try store()
        let manager = FileManager.default
        let folder = cache.partial(String(repeating: "a", count: 64))
        let link = cache.partial(String(repeating: "b", count: 64))
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let target = folder.appendingPathComponent("map")
        try Data([42]).write(to: target)
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try cache.validateDownload(link))
        XCTAssertThrowsError(try cache.validateDownload(folder))
        cache.removeOldDownloads()
        XCTAssertEqual(try Data(contentsOf: link), Data([42]))
    }

    func testWriteFailureKeepsVerifiedZipAndDiscardPreservesInstalledGame() throws {
        let cache = try store()
        let id = UUID()
        let manager = FileManager.default
        try manager.createDirectory(at: cache.directory(id), withIntermediateDirectories: false)
        try cache.commit(.archive(id))
        let digest = GameCachePackage.peace.sha256
        let zip = cache.partial(digest)
        let bytes = Data([1, 2, 3])
        try bytes.write(to: zip)
        for code in [CocoaError.Code.fileWriteOutOfSpace, .fileWriteUnknown, .fileWriteNoPermission] {
            cache.failedInstall(digest, error: NSError(domain: NSCocoaErrorDomain, code: code.rawValue))
            XCTAssertEqual(try Data(contentsOf: zip), bytes)
            XCTAssertEqual(try cache.restore(), .archive(id))
        }
        XCTAssertThrowsError(try cache.discardDownload("../source.json"))
        try cache.discardDownload(digest)
        XCTAssertFalse(manager.fileExists(atPath: zip.path))
        XCTAssertEqual(try cache.restore(), .archive(id))
        XCTAssertTrue(manager.fileExists(atPath: cache.directory(id).path))
        let failures: [Error] = [CancellationError(), CacheTransferError.digest]
        for error in failures {
            try bytes.write(to: zip)
            cache.failedInstall(digest, error: error)
            XCTAssertFalse(manager.fileExists(atPath: zip.path))
        }
        try manager.createDirectory(at: zip, withIntermediateDirectories: false)
        XCTAssertThrowsError(try cache.discardDownload(digest))
        XCTAssertTrue(manager.fileExists(atPath: zip.path))
    }

    func testInterruptedInstallKeepsOldSource() throws {
        let cache = try store()
        let active = UUID(), incomplete = UUID()
        try FileManager.default.createDirectory(at: cache.directory(active), withIntermediateDirectories: false)
        try cache.commit(.archive(active))
        try FileManager.default.createDirectory(at: cache.directory(incomplete), withIntermediateDirectories: false)
        let otherFile = cache.root.appendingPathComponent("keep")
        try Data([1]).write(to: otherFile)
        XCTAssertEqual(try GameCacheStorage(root: cache.root).restore(), .archive(active))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.directory(active).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.directory(incomplete).path))
        XCTAssertEqual(try Data(contentsOf: otherFile), Data([1]))
    }

    func testInterruptedFirstInstallLeavesNoSource() throws {
        let cache = try store()
        let partial = cache.directory(UUID())
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: false)
        XCTAssertNil(try cache.restore())
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
    }

    func testUnreadableRecordPreservesInstalledFiles() throws {
        let cache = try store()
        let active = UUID()
        try FileManager.default.createDirectory(at: cache.directory(active), withIntermediateDirectories: false)
        try cache.commit(.archive(active))
        try Data([0]).write(to: cache.root.appendingPathComponent("source.json"))
        XCTAssertThrowsError(try cache.restore())
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.directory(active).path))
    }

    func testMissingCandidateDoesNotReplaceBookmark() throws {
        let cache = try store()
        let saved = GameCacheStorage.Source.folder(Data([1, 2, 3]))
        try cache.commit(saved)
        XCTAssertThrowsError(try cache.commit(.archive(UUID())))
        XCTAssertEqual(try cache.restore(), saved)
    }

    func testReplaceAndReturnToExternalFolder() throws {
        let cache = try store()
        let a = UUID(), b = UUID()
        for id in [a, b] {
            try FileManager.default.createDirectory(at: cache.directory(id), withIntermediateDirectories: false)
            try cache.commit(.archive(id))
            XCTAssertEqual(try cache.restore(), .archive(id))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.directory(a).path))
        let bookmark = GameCacheStorage.Source.folder(Data([9]))
        try cache.commit(bookmark)
        XCTAssertEqual(try cache.restore(), bookmark)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.directory(b).path))
    }
}
