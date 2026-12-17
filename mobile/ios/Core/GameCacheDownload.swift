import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

enum CacheTransferError: LocalizedError {
    case response, digest, space(Int64), interrupted

    var errorDescription: String? {
        switch self {
        case .response: return "Сервер не отдал нужный файл кэша. Попробуй ещё раз или выбери ZIP."
        case .digest: return "Контрольная сумма кэша не совпала. Скачай файл заново."
        case .space(let bytes): return "Для загрузки и установки нужно \(Int(ceil(Double(bytes) / 1_000_000))) МБ свободного места."
        case .interrupted: return "Загрузка прервана. Нажми «Скачать и установить» для продолжения."
        }
    }
}

struct GameCachePackage: Sendable, Equatable {
    let url: URL
    let offset, bytes, sourceBytes, unpackedBytes: Int64
    let sha256: String

    // This immutable release stores Bastion-Map.zip without outer compression.
    // Request only that entry. Never import or execute the old IPA in the same release.
    static let peace = GameCachePackage(
        url: URL(string: "https://github.com/betjnldhuch/Bastion/releases/download/ios-peace-test-55efd01f/Bastion-Peace-iPhone-Test.zip")!,
        offset: 81_151_520, bytes: 371_286_462, sourceBytes: 452_438_185, unpackedBytes: 612_666_049,
        sha256: "29974f9a6b3c295b0cee11975c00736e3e23c37408285f5226343ad6e3dd3271")

    static func trustedURL(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else { return false }
        return true
    }

    // Optional per-server direct ZIP in the same trusted catalog as the game addresses.
    static func catalog(_ text: String) -> [String: Self] {
        var packages = [String: Self]()
        let limit: Int64 = 2 << 30
        for line in Catalog.lines(text) {
            let pair = line.split(separator: "=", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "ios_cache" else { continue }
            let fields = pair[1].split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 5, let split = fields[0].lastIndex(of: ":"),
                  let server = ServerEndpoint(host: String(fields[0][..<split]),
                                              port: String(fields[0][fields[0].index(after: split)...])),
                  let url = URL(string: fields[1]), trustedURL(url),
                  let size = Int64(fields[2]), (1...limit).contains(size),
                  let unpacked = Int64(fields[3]), (1...limit).contains(unpacked),
                  fields[4].utf8.count == 64, fields[4].allSatisfy(\.isHexDigit) else { continue }
            packages[server.address] = Self(url: url, offset: 0, bytes: size, sourceBytes: size,
                                            unpackedBytes: unpacked, sha256: fields[4].lowercased())
        }
        return packages
    }

    func requiredSpace(received: Int64) -> Int64 {
        bytes - received + unpackedBytes + (64 << 20)
    }

    func request(received: Int64, redirect: URL? = nil) -> URLRequest {
        var request = URLRequest(url: redirect ?? url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if received > 0 || sourceBytes != bytes {
            request.setValue("bytes=\(offset + received)-\(offset + bytes - 1)", forHTTPHeaderField: "Range")
        }
        return request
    }

    // Some mirrors ignore Range. Skip the already saved prefix without buffering it.
    func window(_ response: HTTPURLResponse, received: Int64) throws -> CacheResponseWindow {
        guard Self.trustedURL(response.url), received >= 0, received < bytes,
              (response.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity" else {
            throw CacheTransferError.response
        }
        let length = response.expectedContentLength
        let remaining = bytes - received
        switch response.statusCode {
        case 206:
            let expected = "bytes \(offset + received)-\(offset + bytes - 1)/\(sourceBytes)"
            guard response.value(forHTTPHeaderField: "Content-Range") == expected,
                  length == -1 || length == remaining else { throw CacheTransferError.response }
            return CacheResponseWindow(skip: 0, remaining: remaining, body: remaining)
        case 200:
            guard length == -1 || length == sourceBytes else { throw CacheTransferError.response }
            return CacheResponseWindow(skip: offset + received, remaining: remaining, body: sourceBytes)
        default: throw CacheTransferError.response
        }
    }
}

struct CacheResponseWindow {
    var skip, remaining, body: Int64

    mutating func take(_ data: Data) throws -> Data {
        let count = Int64(data.count)
        guard count <= body else { throw CacheTransferError.response }
        body -= count
        let ignored = min(skip, count)
        skip -= ignored
        let kept = min(remaining, count - ignored)
        remaining -= kept
        return data.dropFirst(Int(ignored)).prefix(Int(kept))
    }
}

#if canImport(CryptoKit)
extension GameCachePackage {
    func download(in storage: GameCacheStorage, progress: Progress,
                  configuration: URLSessionConfiguration = .ephemeral) async throws -> URL {
        try storage.prepare()
        storage.removeOldDownloads(except: sha256)
        let file = storage.partial(sha256)
        let manager = FileManager.default
        if !manager.fileExists(atPath: file.path) {
            try Data().write(to: file, options: .withoutOverwriting)
        }
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var received = Int64(try output.seekToEnd())
        if received > bytes {
            try output.truncate(atOffset: 0)
            received = 0
        }
        let free = try manager.attributesOfFileSystem(forPath: storage.root.path)[.systemFreeSize] as? NSNumber
        let needed = requiredSpace(received: received)
        guard let free, free.int64Value >= needed else { throw CacheTransferError.space(needed) }
        progress.completedUnitCount = received
        do {
            if progress.isCancelled { throw CancellationError() }
            if received < bytes {
                let transfer = GameCacheTransfer(self, received: received, output: output, progress: progress)
                try await transfer.receive(configuration: configuration)
            }
            try output.synchronize()
            try verify(file, progress: progress)
            return file
        } catch {
            if progress.isCancelled || error is CancellationError {
                try? manager.removeItem(at: file)
                throw CancellationError()
            }
            if case CacheTransferError.digest = error { try? manager.removeItem(at: file) }
            if error is URLError { throw CacheTransferError.interrupted }
            throw error
        }
    }

    func verify(_ file: URL, progress: Progress) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        var length: Int64 = 0
        while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
            if progress.isCancelled { throw CancellationError() }
            length += Int64(data.count)
            hash.update(data: data)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard bytes == length, digest == sha256 else { throw CacheTransferError.digest }
    }
}

// URLSession uses a serial delegate queue. Only its callbacks mutate the response
// and file handle after resume(). Cancellation talks directly to the data task.
private final class GameCacheTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let package: GameCachePackage
    private let received: Int64
    private let output: FileHandle
    private let progress: Progress
    private var window: CacheResponseWindow?
    private var failure: Error?
    private var completion: CheckedContinuation<Void, Error>?

    init(_ package: GameCachePackage, received: Int64, output: FileHandle, progress: Progress) {
        self.package = package
        self.received = received
        self.output = output
        self.progress = progress
    }

    func receive(configuration: URLSessionConfiguration) async throws {
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { progress.cancellationHandler = nil; session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: package.request(received: received))
        try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            progress.cancellationHandler = { [weak task] in task?.cancel() }
            if progress.isCancelled { task.cancel() }
            task.resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard GameCachePackage.trustedURL(request.url) else { completionHandler(nil); return }
        completionHandler(package.request(received: received, redirect: request.url))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw CacheTransferError.response }
            window = try package.window(http, received: received)
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, var part = window else { return }
        do {
            let bytes = try part.take(data)
            if !bytes.isEmpty {
                try output.write(contentsOf: bytes)
                let done = package.bytes - part.remaining
                if part.remaining == 0 || done - progress.completedUnitCount >= 256 * 1024 {
                    progress.completedUnitCount = done
                }
            }
            window = part
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let completion else { return }
        self.completion = nil
        if let error = failure ?? error { completion.resume(throwing: error) }
        else if window?.remaining != 0 || window?.body != 0 { completion.resume(throwing: CacheTransferError.interrupted) }
        else { completion.resume() }
    }
}
#endif
