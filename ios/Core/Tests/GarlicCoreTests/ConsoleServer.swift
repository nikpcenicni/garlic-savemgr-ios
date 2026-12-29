import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Minimal HTTP server standing in for SaveMgr. Closes each connection, like the console does.
final class ConsoleServer: @unchecked Sendable {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }
    struct Reply {
        var status = 200
        var type = "application/json"
        var body = Data()
        var length: Int?
        static func json(_ text: String, status: Int = 200) -> Reply { Reply(status: status, body: Data(text.utf8)) }
        static func file(_ data: Data) -> Reply { Reply(type: "application/octet-stream", body: data) }
    }

    let origin: String
    private let descriptor: Int32
    private let lock = NSLock()
    private var log: [Request] = []
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return log }
    var paths: [String] { requests.map(\.path) }

    init(_ handler: @escaping @Sendable (Request) -> Reply) {
        #if canImport(Darwin)
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = address
        withUnsafePointer(to: bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, length) }
        }
        listen(listener, 16)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(listener, $0, &length) }
        }
        origin = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))"
        descriptor = listener
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 { return }
                self?.serve(client, handler)
                close(client)
            }
        }
    }

    func stop() {
        #if canImport(Darwin)
        shutdown(descriptor, SHUT_RDWR)
        #else
        shutdown(descriptor, Int32(SHUT_RDWR))
        #endif
        close(descriptor)
    }

    private func serve(_ client: Int32, _ handler: (Request) -> Reply) {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        let end = Data("\r\n\r\n".utf8)
        func read() -> Bool {
            let count = recv(client, &buffer, buffer.count, 0)
            if count > 0 { data.append(contentsOf: buffer[..<count]) }
            return count > 0
        }
        while data.range(of: end) == nil { if !read() { return } }
        let split = data.range(of: end)!
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        let expected = Int(headers["content-length"] ?? "") ?? 0
        while data.count - split.upperBound < expected { if !read() { break } }
        let start = lines[0].components(separatedBy: " ")
        let request = Request(method: start[0], path: start[1], headers: headers, body: Data(data[split.upperBound...]))
        lock.lock(); log.append(request); lock.unlock()
        let reply = handler(request)
        var output = Data(("HTTP/1.1 \(reply.status) Reply\r\nContent-Type: \(reply.type)\r\n" +
            "Content-Length: \(reply.length ?? reply.body.count)\r\nConnection: close\r\n\r\n").utf8)
        output.append(reply.body)
        output.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(client, bytes.baseAddress! + sent, bytes.count - sent, 0)
                if count <= 0 { return }
                sent += count
            }
        }
    }
}
