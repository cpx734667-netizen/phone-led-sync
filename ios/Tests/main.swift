import Foundation

/// macOS 上的协议/时序测试替身：
/// 拿 iOS App 里同一份 WsClient / Clock / FlashScheduler 连真服务端，
/// 验证「握手 → 校时 → 收计划 → 按时开灯」这条链路。
final class FakeTorch: TorchDriver {
    private let lock = NSLock()
    private(set) var fires: [(at: Double, level: Int)] = []
    private(set) var on = false

    func turnOn(level: Int) {
        lock.lock(); fires.append((Clock.localMs(), level)); on = true; lock.unlock()
    }

    func turnOff() {
        lock.lock(); on = false; lock.unlock()
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return fires.count
    }
}

let torch = FakeTorch()
var lastStats = FlashScheduler.Stats()
var plannedTargets: [Double] = []

let scheduler = FlashScheduler(torch: torch) { s in lastStats = s }

var devices: [String: Any] = [:]
var plans = 0
var welcomeConfig = ""

let client = WsClient()
let closed = DispatchSemaphore(value: 0)
let deviceId = ProcessInfo.processInfo.environment["DEVICE_ID"] ?? "IOS1"

do {
    try client.connect(host: "127.0.0.1", port: 8765, onMessage: { msg in
        switch msg["type"] as? String ?? "" {
        case "pong":
            guard let t0 = (msg["t0"] as? NSNumber)?.doubleValue,
                  let t1 = (msg["t1"] as? NSNumber)?.doubleValue else { return }
            let t2 = Clock.localMs()
            Clock.shared.onPong(t0: t0, t1: Int64(t1), t2: t2)

        case "welcome":
            if let cfg = msg["config"] as? [String: Any],
               let tempo = cfg["tempo"] as? [String: Any],
               let bpm = tempo["bpm"] as? NSNumber {
                welcomeConfig = "bpm=\(bpm.doubleValue)"
            }

        case "plan":
            plans += 1
            let mute = msg["mute"] as? Bool ?? false
            guard let arr = msg["events"] as? [[Any]] else { return }
            var list: [FlashScheduler.Incoming] = []
            for e in arr {
                guard e.count >= 2,
                      let at = (e[1] as? NSNumber)?.doubleValue else { continue }
                let id = (e[0] as? String) ?? "\(e[0])"
                let dur = e.count > 2 ? ((e[2] as? NSNumber)?.intValue ?? 8) : 8
                let level = e.count > 3 ? ((e[3] as? NSNumber)?.intValue ?? 100) : 100
                list.append(.init(id: id, atServer: Int64(at), durMs: dur, level: level))
                plannedTargets.append(Clock.shared.serverToLocal(Int64(at)))
            }
            if !list.isEmpty { scheduler.submit(list, muted: mute) }

        case "test":
            let id = msg["id"] as? String ?? "t"
            let at = Int64((msg["at"] as? NSNumber)?.doubleValue ?? 0)
            let dur = (msg["dur"] as? NSNumber)?.intValue ?? 120
            let level = (msg["level"] as? NSNumber)?.intValue ?? 100
            scheduler.submitOnce(id: id, atServer: at, durMs: dur, level: level)
            print("收到单机测试 id=\(id) level=\(level) dur=\(dur)")

        case "stop":
            scheduler.clear()

        default:
            break
        }
    }, onClosed: { reason in
        print("连接关闭：\(reason)")
        closed.signal()
    })
} catch {
    print("连接失败：\(error)")
    exit(1)
}

let hello: [String: Any] = [
    "type": "hello",
    "role": "slave",
    "deviceId": deviceId,
    "name": deviceId,
    "model": "Apple arm64 (harness)",
    "version": "1.0.0",
    "torch": ["available": true, "brightness": true, "maxLevel": 100],
]
_ = client.send(hello)

// 500ms 心跳，和 App 里一致
let heartbeat = Thread {
    var seq = 0
    while true {
        Thread.sleep(forTimeInterval: 0.5)
        seq += 1
        _ = client.send(["type": "ping", "id": "p\(seq)", "t0": Clock.localMs()])
        if seq % 2 == 0 {
            _ = client.send([
                "type": "status", "fired": torch.count, "pending": lastStats.pending,
                "avgErrorMs": lastStats.avgErrorMs, "lastErrorMs": lastStats.lastErrorMs,
                "dropped": lastStats.dropped, "torchOk": true, "running": true,
                "rtt": Clock.shared.rtt, "clockReady": Clock.shared.ready,
                "version": "1.0.0", "battery": -1,
                "torch": ["brightness": true, "maxLevel": 100],
            ])
        }
    }
}
heartbeat.start()

let seconds = Double(ProcessInfo.processInfo.environment["SECONDS"] ?? "12") ?? 12
Thread.sleep(forTimeInterval: seconds)

print("\n===== 测试结果 =====")
print("设备编号      \(deviceId)")
print("欢迎配置      \(welcomeConfig)")
print("收到计划      \(plans) 条 plan")
print("时钟          ready=\(Clock.shared.ready) rtt=\(String(format: "%.1f", Clock.shared.rtt))ms 质量=\(Clock.shared.quality())")
print("开灯次数      \(torch.count)（scheduler fired=\(lastStats.fired) muted=\(lastStats.muted) dropped=\(lastStats.dropped)）")
print("平均误差      \(lastStats.avgErrorMs)ms  补偿 \(lastStats.compensationMs)ms")

let fires = torch.fires.map { $0.at }.sorted()
if fires.count > 1 {
    let gaps = zip(fires.dropFirst(), fires).map { $0 - $1 }
    let median = gaps.sorted()[gaps.count / 2]
    print(String(format: "相邻开灯间隔中位 %.1fms（120BPM 应为 500ms）", median))
}
if let first = plannedTargets.min(), let firstFire = fires.first {
    print(String(format: "首个事件：计划 %.0f → 实际 %.0f，偏差 %.1fms",
                 first, firstFire, firstFire - first))
}

client.close()
exit(0)
