import XCTest
@testable import BastionCore

final class CachePackageTests: XCTestCase {
    let digest = String(repeating: "a", count: 64)
    func testSelectsPackageForTheRequestedServer() {
        let catalog = "ios_cache = a:1 | https://example.test/a.zip | \(digest)\nios_cache = b:2 | https://example.test/b.zip | \(digest.uppercased())"
        let package = CachePackage.lookup(catalog, server: "b:2")
        XCTAssertEqual(package?.url.lastPathComponent, "b.zip")
        XCTAssertEqual(package?.sha256, digest)
        XCTAssertNil(CachePackage.lookup(catalog, server: "c:3"))
    }

    func testRejectsUnverifiedArchives() {
        XCTAssertNil(CachePackage.lookup("ios_cache = s | http://example.test/cache.zip | \(digest)", server: "s"))
        XCTAssertNil(CachePackage.lookup("ios_cache = s | https://example.test/cache.zip | missing", server: "s"))
    }
}
