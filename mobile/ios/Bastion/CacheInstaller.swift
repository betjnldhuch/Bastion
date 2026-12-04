import Foundation
import CryptoKit
import ZIPFoundation

enum CacheInstaller {
    static let formats: Set<String> = ["ide", "ipl", "img", "dir", "dff", "png", "btx", "txd", "toc", "dat", "txt"]

    enum Progress {
        case verifying(UInt64), extracting(UInt64)
    }

    private static func checksum(_ source: URL, progress: (Progress) -> Void) throws -> String {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var hash = SHA256()
        var checked: UInt64 = 0
        progress(.verifying(0))
        while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
            checked += UInt64(bytes.count)
            if checked.isMultiple(of: 8 * 1024 * 1024) { progress(.verifying(checked)) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func unpack(_ source: URL, into root: URL, digest: String?,
                       progress: @escaping (Progress) -> Void) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let actualDigest = try checksum(source, progress: progress)
        if let digest, digest != actualDigest {
            throw CocoaError(.fileReadCorruptFile)
        }
        let archive = try Archive(url: source, accessMode: .read)
        let fm = FileManager.default
        var written: UInt64 = 0
        var reported: UInt64 = 0
        progress(.extracting(0))
        let budget: UInt64 = 12 * 1024 * 1024 * 1024
        for entry in archive where entry.type == .file {
            try Task.checkCancellation()
            let parts = entry.path.components(separatedBy: "/")
            guard !entry.path.contains("\\"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains(":") }),
                  formats.contains((entry.path as NSString).pathExtension.lowercased()) else { continue }
            let ext = (entry.path as NSString).pathExtension.lowercased()
            if ["toc","dat","txt"].contains(ext) && !parts.contains(where: { $0.lowercased() == "texdb" }) { continue }
            guard entry.uncompressedSize <= budget - written else { throw CocoaError(.fileReadTooLarge) }
            let file = root.appendingPathComponent(entry.path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: file.path), fm.createFile(atPath: file.path, contents: nil) else { throw CocoaError(.fileWriteFileExists) }
            let output = try FileHandle(forWritingTo: file)
            defer { try? output.close() }
            var count: UInt64 = 0
            let crc = try archive.extract(entry) { chunk in
                try Task.checkCancellation()
                guard UInt64(chunk.count) <= entry.uncompressedSize - count else { throw CocoaError(.fileReadCorruptFile) }
                try output.write(contentsOf: chunk)
                count += UInt64(chunk.count)
                if written + count - reported >= 8 * 1024 * 1024 {
                    reported = written + count
                    progress(.extracting(reported))
                }
            }
            guard crc == entry.checksum, count == entry.uncompressedSize else { throw CocoaError(.fileReadCorruptFile) }
            written += count
        }
        return actualDigest
    }
}
