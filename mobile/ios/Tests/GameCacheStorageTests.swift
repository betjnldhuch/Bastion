import Foundation
import XCTest
@testable import BastionCore

final class GameCacheStorageTests: XCTestCase {
    private func store() throws -> GameCacheStorage {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let cache = GameCacheStorage(root: root)
        XCTAssertNil(try cache.restore())
        try cache.prepare()
        return cache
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
