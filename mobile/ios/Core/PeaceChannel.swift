import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Only the first-party listener has this fixed HTTP/1.1 contract. Every reply
// from server/ios/transport.cpp is a JSON object with an explicit length.
struct PeaceHTTP {
    static let host = "46.174.52.245"
    static let port = 25016
    static let origin = "https://\(host):\(port)"
    private static let operations = ["join", "state", "dialog", "chat", "key", "move", "drive", "leave"]
    private static let separator = Data("\r\n\r\n".utf8)
    private static let maxHeader = 16 * 1024
    private static let maxBody = 1024 * 1024

    static func encode(_ request: URLRequest) throws -> Data {
        guard let url = request.url, request.httpMethod == "POST",
              operations.contains(url.lastPathComponent),
              url.absoluteString == origin + "/bastion/v1/" + url.lastPathComponent,
              let body = request.httpBody, body.count <= 4096 else { throw URLError(.badURL) }
        var lines = ["POST \(url.path) HTTP/1.1", "Host: \(host):\(port)",
                     "Content-Type: application/json", "Content-Length: \(body.count)",
                     "Connection: keep-alive"]
        for key in ["Authorization", "X-Bastion-Proof"] {
            if let value = request.value(forHTTPHeaderField: key) {
                guard value.utf8.count <= 100, value.utf8.allSatisfy({ (32...126).contains($0) })
                else { throw URLError(.badURL) }
                lines.append("\(key): \(value)")
            }
        }
        var bytes = Data(lines.joined(separator: "\r\n").utf8)
        bytes.append(separator)
        bytes.append(body)
        return bytes
    }

    struct Reply {
        let status: Int
        let body: Data
        let close: Bool
    }

    private var bytes = Data()
    private var length: Int?
    private var status = 0
    private var close = false

    mutating func receive(_ data: Data) throws -> Reply? {
        bytes.append(data)
        if length == nil {
            guard let end = bytes.range(of: Self.separator) else {
                if bytes.count > Self.maxHeader { throw URLError(.badServerResponse) }
                return nil
            }
            guard end.lowerBound <= Self.maxHeader,
                  let header = String(data: bytes[..<end.lowerBound], encoding: .utf8) else {
                throw URLError(.badServerResponse)
            }
            let lines = header.components(separatedBy: "\r\n")
            let line = lines[0].split(separator: " ", maxSplits: 2)
            guard line.count >= 2, line[0] == "HTTP/1.1", let code = Int(line[1]),
                  (200...599).contains(code), !(300...399).contains(code) else {
                throw URLError(.badServerResponse)
            }
            status = code
            for field in lines.dropFirst() {
                guard let colon = field.firstIndex(of: ":") else { throw URLError(.badServerResponse) }
                let name = field[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                switch name {
                case "content-length":
                    guard length == nil, let size = Int(value), (2...Self.maxBody).contains(size) else {
                        throw URLError(.badServerResponse)
                    }
                    length = size
                case "connection": close = close || value.lowercased().contains("close")
                case "transfer-encoding", "content-encoding": throw URLError(.badServerResponse)
                default: break
                }
            }
            bytes = Data(bytes[end.upperBound...])
        }
        guard let length, bytes.count <= length else { throw URLError(.badServerResponse) }
        guard bytes.count == length else { return nil }
        return Reply(status: status, body: bytes, close: close)
    }
}

#if canImport(Network) && canImport(Security)
import Network
import Security
import CryptoKit

enum PeaceTrust {
    static let fingerprint = "494b2e12073e04f27d75efc5c8901baa875470f8401d28ca4bcc1534a0229d09"
    // A custom trust anchor may not get its own expiry checked by the OS.
    // These are the exact bounds of the pinned DER certificate in UTC.
    static let validity: ClosedRange<TimeInterval> = 1_796_368_630...1_804_144_630

    static func evaluate(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return false }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        guard digest.map({ String(format: "%02x", $0) }).joined() == fingerprint,
              validity.contains(SecTrustGetVerifyTime(trust) + Date.timeIntervalBetween1970AndReferenceDate),
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    static func parameters(queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { _, peer, complete in
            let trust = sec_trust_copy_ref(peer).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, PeaceHTTP.host as CFString)
            complete(SecTrustSetPolicies(trust, policy) == errSecSuccess && evaluate(trust))
        }, queue)
        return NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
    }
}

// One FIFO per login. All mutable state and all NWConnection callbacks run
// on queue. Do not retry an action when the server may already have applied it.
final class PeaceChannel: @unchecked Sendable {
    private struct Exchange {
        let id: UUID
        let bytes: Data
        let continuation: CheckedContinuation<PeaceHTTP.Reply, Error>
    }

    private let queue = DispatchQueue(label: "online.bastion.peace")
    private var pending: [Exchange] = []
    private var connection: NWConnection?
    private var response = PeaceHTTP()
    private var lastReply = DispatchTime.now()
    private var uses = 0

    deinit { connection?.cancel() }

    func send(_ request: URLRequest) async throws -> PeaceHTTP.Reply {
        let bytes = try PeaceHTTP.encode(request)
        let id = UUID()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                queue.async {
                    self.pending.append(Exchange(id: id, bytes: bytes, continuation: continuation))
                    if self.pending.count == 1 { self.startNext() }
                }
            }
        }, onCancel: {
            self.queue.async {
                guard let index = self.pending.firstIndex(where: { $0.id == id }) else { return }
                if index == 0 { self.finish(id, .failure(CancellationError())) }
                else { self.pending.remove(at: index).continuation.resume(throwing: CancellationError()) }
            }
        })
    }

    private func startNext() {
        guard let current = pending.first else { return }
        let id = current.id
        guard PeaceTrust.validity.contains(Date().timeIntervalSince1970) else {
            finish(id, .failure(URLError(.serverCertificateHasBadDate)))
            return
        }
        // The listener has a five-second idle limit and accepts 15 requests.
        if uses >= 14 || DispatchTime.now() > lastReply + .seconds(3) { disconnect() }
        if connection == nil {
            let channel = NWConnection(host: NWEndpoint.Host(PeaceHTTP.host),
                                       port: NWEndpoint.Port(rawValue: UInt16(PeaceHTTP.port))!,
                                       using: PeaceTrust.parameters(queue: queue))
            connection = channel
            channel.stateUpdateHandler = { [weak self, weak channel] state in
                guard let self, let channel, self.connection === channel else { return }
                if case .failed(let error) = state {
                    if let id = self.pending.first?.id { self.finish(id, .failure(self.failure(error))) }
                    else { self.disconnect() }
                }
            }
            channel.start(queue: queue)
        }
        uses += 1
        queue.asyncAfter(deadline: .now() + .seconds(8)) { [weak self] in
            self?.finish(id, .failure(URLError(.timedOut)))
        }
        connection?.send(content: current.bytes, completion: .contentProcessed { [weak self] error in
            guard let self, self.pending.first?.id == id else { return }
            if let error { self.finish(id, .failure(self.failure(error))) }
            else { self.read(id) }
        })
    }

    private func failure(_ error: NWError) -> URLError {
        if case .tls = error { return URLError(.secureConnectionFailed) }
        return URLError(.networkConnectionLost)
    }

    private func read(_ id: UUID) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, eof, error in
            guard let self, self.pending.first?.id == id else { return }
            do {
                if let error { throw self.failure(error) }
                guard let data, !data.isEmpty else { throw URLError(.networkConnectionLost) }
                if let reply = try self.response.receive(data) {
                    if eof || reply.close { self.disconnect() }
                    self.finish(id, .success(reply))
                } else if eof {
                    throw URLError(.networkConnectionLost)
                } else {
                    self.read(id)
                }
            } catch { self.finish(id, .failure(error)) }
        }
    }

    private func disconnect() {
        connection?.cancel()
        connection = nil
        uses = 0
    }

    private func finish(_ id: UUID, _ result: Result<PeaceHTTP.Reply, Error>) {
        guard pending.first?.id == id else { return }
        if case .failure = result { disconnect() }
        response = PeaceHTTP()
        lastReply = .now()
        pending.removeFirst().continuation.resume(with: result)
        startNext()
    }
}
#endif
