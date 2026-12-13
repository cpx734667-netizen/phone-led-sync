import Foundation
import QuartzCore

/// NTP 式时钟对齐：维护「服务端毫秒 - 本机单调毫秒」的偏移。
///
/// 与 Android 版逐行对应：
///   t0 = 发出时刻（本机单调钟）
///   t1 = 服务端回包时刻（服务端 epoch ms）
///   t2 = 收到回包时刻
///   rtt = t2 - t0，offset = t1 - (t0 + t2) / 2
///
/// 取窗口内 RTT 最小的样本作为主样本；漂移小步跟随，跳变（切网/唤醒）直接采用。
final class Clock {
    static let shared = Clock()

    private let window = 12
    private let lock = NSLock()
    private var samples: [(rtt: Double, offset: Double)] = []

    private(set) var offset: Double = 0
    private(set) var ready = false
    private(set) var rtt: Double = 0
    private(set) var jitter: Double = 0

    /// 单调钟，单位毫秒。CACurrentMediaTime 不受系统时间调整影响。
    static func localMs() -> Double {
        CACurrentMediaTime() * 1000.0
    }

    func serverToLocal(_ serverMs: Int64) -> Double {
        Double(serverMs) - offset
    }

    func serverNow() -> Double {
        Clock.localMs() + offset
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        samples.removeAll()
        offset = 0
        ready = false
        rtt = 0
        jitter = 0
    }

    func onPong(t0: Double, t1: Int64, t2: Double) {
        let sampleRtt = max(0, t2 - t0)
        let sampleOffset = Double(t1) - (t0 + t2) / 2.0

        lock.lock(); defer { lock.unlock() }
        samples.append((sampleRtt, sampleOffset))
        while samples.count > window { samples.removeFirst() }

        guard let best = samples.min(by: { $0.rtt < $1.rtt }) else { return }

        let recent = samples.suffix(8)
        let mean = recent.reduce(0) { $0 + $1.rtt } / Double(recent.count)
        jitter = (recent.reduce(0) { $0 + ($1.rtt - mean) * ($1.rtt - mean) } / Double(recent.count)).squareRoot()
        rtt = best.rtt

        if !ready {
            offset = best.offset
            ready = true
        } else {
            let delta = best.offset - offset
            offset = abs(delta) > 40 ? best.offset : offset + delta * 0.35
        }
    }

    /// 给界面显示用的同步质量。
    func quality() -> String {
        if !ready { return "校准中" }
        if rtt > 120 { return "较差" }
        if rtt > 40 || jitter > 25 { return "一般" }
        return "良好"
    }
}
