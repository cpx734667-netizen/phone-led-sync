import Foundation

/// 把界面上的日志同时写一份到沙盒 Documents/ledsync.log。
/// 现场排查时可以用「文件」App 或 Xcode 的设备容器直接看。
enum DebugLog {
    private static let queue = DispatchQueue(label: "ledsync.log")
    private static let maxBytes = 512 * 1024

    static func write(_ line: String) {
        queue.async {
            guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
            let url = dir.appendingPathComponent("ledsync.log")
            let stamped = "\(Date())  \(line)\n"
            guard let data = stamped.data(using: .utf8) else { return }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int, size > maxBytes {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
