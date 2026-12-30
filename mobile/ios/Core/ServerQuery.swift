import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct ServerInfo: Equatable {
    let players: Int
    let capacity: Int
    let name: String
    let latencyMS: Int
    let hasPassword: Bool
}

enum QueryError: Error { case address, timeout, connection, response }

enum ServerQuery {
    static func request(address: [UInt8], port: UInt16) -> [UInt8] {
        Array("SAMP".utf8) + address + [UInt8(truncatingIfNeeded: port), UInt8(port >> 8), 105]
    }

    static func parse(_ bytes: [UInt8], request: [UInt8], latencyMS: Int) throws -> ServerInfo {
        guard request.count == 11, bytes.count >= 16, bytes.starts(with: request), bytes[11] <= 1 else {
            throw QueryError.response
        }
        let players = Int(bytes[12]) + Int(bytes[13]) * 256
        let capacity = Int(bytes[14]) + Int(bytes[15]) * 256
        guard players <= capacity else { throw QueryError.response }
        var offset = 16
        func string() throws -> String {
            guard offset <= bytes.count - 4 else { throw QueryError.response }
            let n = Int(bytes[offset]) | Int(bytes[offset+1]) << 8 | Int(bytes[offset+2]) << 16 | Int(bytes[offset+3]) << 24
            offset += 4
            guard n <= bytes.count - offset else { throw QueryError.response }
            let data = Data(bytes[offset..<offset+n])
            offset += n
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) ?? ""
        }
        let name = try string()
        _ = try string() // Game mode
        _ = try string() // Language
        return ServerInfo(players: players, capacity: capacity, name: name, latencyMS: latencyMS,
                          hasPassword: bytes[11] == 1)
    }

    /// Blocking and bounded after DNS resolution. Call from a background task.
    static func read(_ endpoint: ServerEndpoint, timeoutMS: Int32 = 1800) throws -> ServerInfo {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_DGRAM
        #else
        hints.ai_socktype = Int32(SOCK_DGRAM.rawValue)
        #endif
        hints.ai_protocol = Int32(IPPROTO_UDP)
        var first: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(endpoint.host, String(endpoint.port), &hints, &first) == 0, let result = first else {
            throw QueryError.address
        }
        defer { freeaddrinfo(result) }
        let addr = result.pointee
        let socketFD = socket(AF_INET, hints.ai_socktype, hints.ai_protocol)
        guard socketFD >= 0 else { throw QueryError.connection }
        defer { _ = close(socketFD) }
        guard connect(socketFD, addr.ai_addr, addr.ai_addrlen) == 0 else { throw QueryError.connection }
        let ipv4 = UnsafeRawPointer(addr.ai_addr!).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
        let octets = withUnsafeBytes(of: ipv4.s_addr) { Array($0) }
        let packet = request(address: octets, port: endpoint.port)
        let start = DispatchTime.now().uptimeNanoseconds
        let sent = packet.withUnsafeBytes { send(socketFD, $0.baseAddress, $0.count, 0) }
        guard sent == packet.count else { throw QueryError.connection }
        var watch = pollfd(fd: socketFD, events: Int16(POLLIN), revents: 0)
        let ready = poll(&watch, 1, timeoutMS)
        guard ready != 0 else { throw QueryError.timeout }
        guard ready > 0, watch.revents & Int16(POLLIN) != 0 else { throw QueryError.connection }
        var data = [UInt8](repeating: 0, count: 65536)
        let count = data.withUnsafeMutableBytes { recv(socketFD, $0.baseAddress, $0.count, 0) }
        guard count > 0 else { throw QueryError.connection }
        let latency = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        return try parse(Array(data.prefix(count)), request: packet, latencyMS: latency)
    }
}
