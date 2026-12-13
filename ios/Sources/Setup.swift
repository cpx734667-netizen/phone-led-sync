import Foundation

/// 配网相关的两件小事（对应 Android 的 Setup.kt）：
/// 解析二维码文本 / 局域网广播发现服务端。
enum Setup {
    static let discoveryPort: UInt16 = 8766

    /// 解析出 (host, port)。兼容 `ledsync://ip:port`、`http://ip:port/`、
    /// `ws://ip:port/ws`、以及裸的 `ip:port`。
    static func parseAddress(_ raw: String?) -> (host: String, port: Int)? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        s = String(s.split(separator: "\n").first ?? Substring(s))

        if let r = s.range(of: "://") {
            s = String(s[r.upperBound...])
        }
        for sep in ["/", "?", "#"] {
            if let r = s.range(of: sep) { s = String(s[..<r.lowerBound]) }
        }
        if s.isEmpty { return nil }

        var hostPart = ""
        var portPart: String?

        if s.hasPrefix("[") {                       // IPv6: [::1]:8765
            guard let end = s.firstIndex(of: "]") else { return nil }
            hostPart = String(s[s.index(after: s.startIndex)..<end])
            let rest = String(s[s.index(after: end)...])
            portPart = rest.hasPrefix(":") ? String(rest.dropFirst()) : nil
        } else {
            let colons = s.filter { $0 == ":" }.count
            if colons == 1, let idx = s.lastIndex(of: ":") {
                hostPart = String(s[..<idx])
                portPart = String(s[s.index(after: idx)...])
            } else {
                hostPart = s
            }
        }
        guard !hostPart.isEmpty else { return nil }
        let port = Int(portPart ?? "") ?? 8765
        guard (1...65535).contains(port) else { return nil }
        return (hostPart, port)
    }

    /// 局域网广播找服务端。必须放在后台线程调用。
    static func discover(timeoutMs: Int = 1800) -> (host: String, port: Int)? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 400_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Setup.discoveryPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("255.255.255.255")
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)

        let payload = Array("LEDSYNC?".utf8)
        let sent = payload.withUnsafeBytes { buf -> Int in
            withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, buf.baseAddress, buf.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent > 0 else { return nil }

        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        var buf = [UInt8](repeating: 0, count: 1024)
        while Date() < deadline {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(fd, &buf, buf.count, 0, sa, &fromLen)
                }
            }
            if n <= 0 { continue }
            let data = Data(buf[0..<n])
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "ledsync" else { continue }
            let host = obj["host"] as? String ?? ""
            let port = (obj["port"] as? NSNumber)?.intValue ?? 0
            if !host.isEmpty, (1...65535).contains(port) {
                return (host, port)
            }
        }
        return nil
    }
}
