import Foundation

/// 本地闪光排程器（对应 Android 的 FlashScheduler）。
///
/// 服务端只下发「服务端时间轴上的绝对时刻」，这里做三件事：
///   1. 把服务端时刻换算成本机单调钟，网络抖动不影响执行时刻；
///   2. 先粗睡、最后自旋，把命中误差压到毫秒级；
///   3. 提前一个「灯光响应补偿」调用手电筒，抵消设置到真正亮起的延迟。
/// 排程器只需要「开灯/关灯」两个动作，抽成协议方便在 macOS 上跑测试替身。
protocol TorchDriver: AnyObject {
    func turnOn(level: Int)
    func turnOff()
}

final class FlashScheduler {
    struct Incoming {
        let id: String
        let atServer: Int64
        let durMs: Int
        let level: Int
    }

    struct Stats {
        var fired = 0
        var muted = 0
        var dropped = 0
        var pending = 0
        var lastErrorMs = 0
        var avgErrorMs = 0
        var compensationMs = 12
    }

    private struct Event {
        let id: String
        let atServer: Int64
        let durMs: Int
        let level: Int
        let muted: Bool
        var isOff: Bool
    }

    private let torch: TorchDriver
    private let onStats: (Stats) -> Void

    private let cond = NSCondition()
    private var queue: [Event] = []
    private var seen = Set<String>()
    private var seenOrder: [String] = []

    private var compensation = 12.0
    private var running = true
    private var activeOn = 0
    private var lit = false
    private var muteAll = false

    private var firedCount = 0
    private var mutedCount = 0
    private var droppedCount = 0
    private var avgError = 0.0
    private var lastError = 0.0

    private var thread: Thread?

    init(torch: TorchDriver, onStats: @escaping (Stats) -> Void) {
        self.torch = torch
        self.onStats = onStats
        start()
    }

    // MARK: - 生命周期

    private func start() {
        let t = Thread { [weak self] in self?.loop() }
        t.name = "flash-sched"
        t.qualityOfService = .userInteractive
        t.stackSize = 512 * 1024
        thread = t
        t.start()
    }

    func shutdown() {
        running = false
        clear()
    }

    // MARK: - 投递事件

    /// 合并一批事件；同 id 只执行一次，重复下发天然幂等。
    func submit(_ events: [Incoming], muted: Bool) {
        cond.lock()
        let now = Clock.shared.serverNow()
        for e in events {
            if seen.contains(e.id) { continue }
            if Double(e.atServer) < now - 60 {     // 到场已过期：绝不补闪
                droppedCount += 1
                continue
            }
            markSeen(e.id)
            insert(Event(id: e.id, atServer: e.atServer,
                         durMs: min(2000, max(8, e.durMs)),
                         level: e.level, muted: muted, isOff: false))
        }
        trimSeen()
        cond.broadcast()
        cond.unlock()
        publish()
    }

    /// 单次测试闪：不看是否在跑，直接排一个。
    func submitOnce(id: String, atServer: Int64, durMs: Int, level: Int) {
        cond.lock()
        markSeen(id)
        insert(Event(id: id, atServer: atServer, durMs: min(2000, max(8, durMs)),
                     level: level, muted: false, isOff: false))
        trimSeen()
        cond.broadcast()
        cond.unlock()
    }

    /// 新会话生效时，清掉 cutover 之后尚未执行的旧计划。
    func dropAfter(_ cutoverServer: Int64) {
        cond.lock()
        queue = queue.filter { $0.atServer < cutoverServer }
        cond.unlock()
        publish()
    }

    func clear() {
        cond.lock()
        queue.removeAll()
        cond.broadcast()
        cond.unlock()
        activeOn = 0
        lit = false
        torch.turnOff()
        publish()
    }

    func resetStats() {
        firedCount = 0
        mutedCount = 0
        droppedCount = 0
        avgError = 0
        lastError = 0
        publish()
    }

    func setMute(_ on: Bool) {
        muteAll = on
        if on && lit {
            activeOn = 0
            lit = false
            torch.turnOff()
        }
        publish()
    }

    var stats: Stats {
        cond.lock()
        let pending = queue.count
        cond.unlock()
        return Stats(fired: firedCount, muted: mutedCount, dropped: droppedCount,
                     pending: pending,
                     lastErrorMs: Int(lastError.rounded()),
                     avgErrorMs: Int(avgError.rounded()),
                     compensationMs: Int(compensation.rounded()))
    }

    // MARK: - 内部

    private func markSeen(_ id: String) {
        if seen.insert(id).inserted {
            seenOrder.append(id)
        }
    }

    private func trimSeen() {
        guard seenOrder.count > 3000 else { return }
        let drop = seenOrder.count - 2000
        for id in seenOrder.prefix(drop) { seen.remove(id) }
        seenOrder.removeFirst(drop)
    }

    /// 按「时刻优先、关灯事件稍后」排进队列。
    private func insert(_ e: Event) {
        var lo = 0, hi = queue.count
        while lo < hi {
            let mid = (lo + hi) / 2
            let a = queue[mid]
            let before: Bool
            if a.atServer == e.atServer {
                before = (a.isOff ? 1 : 0) <= (e.isOff ? 1 : 0)
            } else {
                before = a.atServer < e.atServer
            }
            if before { lo = mid + 1 } else { hi = mid }
        }
        queue.insert(e, at: lo)
    }

    private func loop() {
        while running {
            cond.lock()
            if queue.isEmpty {
                cond.wait(until: Date(timeIntervalSinceNow: 0.02))
                cond.unlock()
                continue
            }
            let head = queue[0]
            cond.unlock()

            let target = Clock.shared.serverToLocal(head.atServer) - (head.isOff ? 0.0 : compensation)
            let delay = target - Clock.localMs()

            if delay > 2.5 {
                cond.lock()
                cond.wait(until: Date(timeIntervalSinceNow: min(delay - 2.0, 40.0) / 1000.0))
                cond.unlock()
                continue
            }
            if delay < -250 {
                // 晚了太多（休眠/切后台）：丢弃，不补闪一串
                cond.lock()
                if !queue.isEmpty { queue.removeFirst() }
                cond.unlock()
                droppedCount += 1
                publish()
                continue
            }

            // 最后几毫秒自旋，命中率 ~1ms
            while Clock.localMs() < target {
                // busy spin
            }

            cond.lock()
            guard !queue.isEmpty else { cond.unlock(); continue }
            let picked = queue.removeFirst()
            cond.unlock()
            fire(picked, target: target)
            publish()
        }
    }

    private func fire(_ e: Event, target: Double) {
        if e.isOff {
            activeOn = max(0, activeOn - 1)
            if activeOn == 0 && lit {
                lit = false
                torch.turnOff()
            }
            return
        }
        if e.muted || muteAll {
            mutedCount += 1
            return
        }

        let err = Clock.localMs() - target
        lastError = err
        avgError = firedCount == 0 ? err : avgError * 0.8 + err * 0.2
        firedCount += 1

        activeOn += 1
        lit = true
        let t0 = Clock.localMs()
        torch.turnOn(level: e.level)
        let cost = Clock.localMs() - t0
        if cost >= 0.2 && cost <= 80 {
            compensation = compensation * 0.75 + cost * 0.25   // 跟随本机实际响应
        }

        cond.lock()
        insert(Event(id: e.id + ":off",
                     atServer: e.atServer + Int64(e.durMs),
                     durMs: 0, level: 0, muted: false, isOff: true))
        cond.broadcast()
        cond.unlock()
    }

    private func publish() {
        onStats(stats)
    }
}
