import CryptoKit
import XCTest
import ZIPFoundation

final class CacheInstallerTests: XCTestCase {
    func testDownloadedAndImportedArchivesUseTheSameDigest() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("game")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let data = Data("Bastion model fixture".utf8)
        try data.write(to: source.appendingPathComponent("model.dff"))
        let zip = root.appendingPathComponent("game.zip")
        try fm.zipItem(at: source, to: zip, shouldKeepParent: false, compressionMethod: .deflate)
        let expected = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        for digest in [nil, Optional(expected)] {
            let folder = root.appendingPathComponent(UUID().uuidString)
            let actual = try CacheInstaller.unpack(zip, into: folder, digest: digest) { _ in }
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.dff")), data)
        }
        let rejected = root.appendingPathComponent("rejected")
        XCTAssertThrowsError(try CacheInstaller.unpack(zip, into: rejected, digest: String(repeating: "0", count: 64)) { _ in })
        XCTAssertFalse(fm.fileExists(atPath: rejected.path))
    }

    func testCorruptedFileIsRejectedDuringManualImport() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("model.dff")
        let payload = Data("unique uncompressed model fixture bytes".utf8)
        try payload.write(to: file)
        let zip = root.appendingPathComponent("local.zip")
        try fm.zipItem(at: file, to: zip, compressionMethod: .none)
        var bytes = try Data(contentsOf: zip)
        let range = try XCTUnwrap(bytes.range(of: payload))
        bytes[range.lowerBound] ^= 0xff
        try bytes.write(to: zip)
        XCTAssertThrowsError(try CacheInstaller.unpack(zip, into: root.appendingPathComponent("staging"), digest: nil) { _ in })
    }
}
