import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public func privateAddress(_ value: String) -> Bool {
    let parts = value.components(separatedBy: ".")
    guard parts.count == 4, parts.allSatisfy({ matches($0, "0|[1-9][0-9]{0,2}") }) else { return false }
    let numbers = parts.compactMap { Int($0) }
    guard numbers.count == 4, numbers.allSatisfy({ $0 <= 255 }) else { return false }
    return numbers[0] == 10 || numbers[0] == 172 && (16...31).contains(numbers[1]) ||
        numbers[0] == 192 && numbers[1] == 168
}

public enum Discovery {
    // Same read-only DDP search as the Android app. Only the selected console
    // receives a SaveMgr request. Never wake consoles or enumerate subnets.
    private static let request = Array("SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00030000\n".utf8)
    // 1006 matches the Android app; 9302 is the port PS5 remote play discovery uses.
    private static let ports: [UInt16] = [1006, 9302]

    static func parse(host: String, reply: String) -> Console? {
        guard privateAddress(host), reply.hasPrefix("HTTP/1.1 200") else { return nil }
        var fields: [String: String] = [:]
        for line in reply.components(separatedBy: .newlines) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            fields[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard fields["host-type"]?.uppercased() == "PS5" else { return nil }
        let printable = (fields["host-name"] ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String(String.UnicodeScalarView(printable)).prefix(64))
        return Console(host: host, label: isBlank(name) ? "PlayStation 5" : name)
    }

    /// Blocks for about three seconds. iOS rejects the broadcast unless the app was signed with
    /// Apple's multicast entitlement, so the last console is also asked directly.
    public static func discover(lastHost: String) -> [Console] {
        #if canImport(Darwin)
        let kind = SOCK_DGRAM
        #else
        let kind = Int32(SOCK_DGRAM.rawValue)
        #endif
        let descriptor = socket(AF_INET, kind, 0)
        guard descriptor >= 0 else { return [] }
        defer { close(descriptor) }
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        for host in ["255.255.255.255"] + (privateAddress(lastHost) ? [lastHost] : []) {
            for port in ports {
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                inet_pton(AF_INET, host, &address.sin_addr)
                _ = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(descriptor, request, request.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var found: [Console] = []
        let until = Date().addingTimeInterval(3)
        var buffer = [UInt8](repeating: 0, count: 4096)
        while Date() < until {
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let capacity = buffer.count
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, capacity, 0, $0, &length)
                }
            }
            guard count > 0 else {
                // A timeout already waited. Avoid spinning on any other socket error.
                if errno != EAGAIN && errno != EWOULDBLOCK { usleep(250_000) }
                continue
            }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sender.sin_addr, &text, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let reply = String(decoding: buffer[..<count], as: UTF8.self)
            if let console = parse(host: String(cString: text), reply: reply),
               !found.contains(where: { $0.host == console.host }) {
                found.append(console)
            }
        }
        return found
    }
}
