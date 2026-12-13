import Foundation

/// 极简 WebSocket 客户端（用 URLSessionWebSocketTask，无第三方依赖）。
///
/// 与 Android 版行为一致：文本帧收发、断线回调、发送失败返回 false。
final class WsClient {
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private let lock = NSLock()
    private var closedNotified = false

    private(set) var isOpen = false
    private var onMessage: (([String: Any]) -> Void)?
    private var onClosed: ((String) -> Void)?

    func connect(host: String,
                 port: Int,
                 path: String = "/ws",
                 timeoutMs: Int = 4000,
                 onMessage: @escaping ([String: Any]) -> Void,
                 onClosed: @escaping (String) -> Void) throws {
        self.onMessage = onMessage
        self.onClosed = onClosed
        closedNotified = false

        let hostPart = host.contains(":") ? "[\(host)]" : host
        guard let url = URL(string: "ws://\(hostPart):\(port)\(path)") else {
            throw NSError(domain: "ledsync", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "地址不合法"])
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = Double(timeoutMs) / 1000.0
        cfg.waitsForConnectivity = false
        cfg.httpShouldUsePipelining = true

        let s = URLSession(configuration: cfg)
        let t = s.webSocketTask(with: url)
        session = s
        task = t
        t.resume()
        isOpen = true
        receiveLoop()
    }

    func send(_ obj: [String: Any]) -> Bool {
        guard isOpen, let t = task else { return false }
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return false }
        t.send(.string(text)) { _ in
            // 发送失败不在这里判死：接收侧会收到真实错误
        }
        return true
    }

    func close(code: Int = 1000) {
        isOpen = false
        task?.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func receiveLoop() {
        guard let t = task else { return }
        t.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.dispatch(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) { self.dispatch(text) }
                @unknown default:
                    break
                }
                self.receiveLoop()
            case .failure(let error):
                let ns = error as NSError
                self.notifyClosed("\(ns.domain) \(ns.code) · \(ns.localizedDescription)")
            }
        }
    }

    private func dispatch(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        onMessage?(obj)
    }

    private func notifyClosed(_ reason: String) {
        lock.lock()
        if closedNotified { lock.unlock(); return }
        closedNotified = true
        isOpen = false
        lock.unlock()
        task?.cancel(with: .normalClosure, reason: nil)
        onClosed?(reason)
    }
}
