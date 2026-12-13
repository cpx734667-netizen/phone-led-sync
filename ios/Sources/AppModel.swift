import Foundation
import UIKit
import AVFoundation

/// 界面状态 + 连接生命周期（对应 Android 的 Bus + SlaveService）。
///
/// 所有 `@Published` 的写入都在主线程完成；网络与心跳跑在自己的队列上，
/// 时序（时钟 / 排程 / 手电筒）在各自的后台线程里，互不干扰。
final class AppModel: ObservableObject {

    // MARK: - 界面状态
    @Published var connected = false
    @Published var active = false
    @Published var address = ""

    @Published var clockReady = false
    @Published var rtt: Double = 0
    @Published var clockQuality = "未校准"

    @Published var torchAvailable = true
    @Published var brightness = false
    @Published var maxLevel = 0
    @Published var torchNote = ""

    @Published var running = false
    @Published var effectName = ""
    @Published var bpm: Double = 0
    @Published var preview = false
    @Published var screenBlack = false        // 主控下发的熄屏（防烧屏）
    @Published var peeking = false            // 临时点亮查看

    @Published var pending = 0
    @Published var fired = 0
    @Published var muted = 0
    @Published var dropped = 0
    @Published var avgErrMs = 0
    @Published var compMs = 0

    @Published var logs: [String] = []

    // MARK: - 配置（表单绑定）
    @Published var host: String = ""
    @Published var portText: String = "8765"
    @Published var deviceId: String = "A01"
    @Published var deviceName: String = ""

    static let version = "1.1.1"

    private let torch = Torch()
    private var scheduler: FlashScheduler?
    private var ws: WsClient?
    private var ticker: DispatchSourceTimer?
    private let netQueue = DispatchQueue(label: "ledsync.net", qos: .userInitiated)
    private let hbQueue = DispatchQueue(label: "ledsync.heartbeat", qos: .userInitiated)

    private var currentSession = ""
    private var performanceRunning = false
    private var previewMode = false
    private var tick = 0
    private var pingSeq = 0
    private var lastRecv = Date()
    private var generation = 0
    private var helloCache: [String: Any] = [:]
    private var savedBrightness: CGFloat?

    private let defaults = UserDefaults.standard

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        // 启动时不碰摄像头：真机上这一步可能触发权限流程，先让界面稳稳起来
        torchNote = "连接时探测闪光灯"
        scheduler = FlashScheduler(torch: torch) { [weak self] st in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.pending = st.pending
                self.fired = st.fired
                self.muted = st.muted
                self.dropped = st.dropped
                self.avgErrMs = st.avgErrorMs
                self.compMs = st.compensationMs
            }
        }
        loadConfig()
        log("启动完成，等待连接")
    }

    // MARK: - 配置持久化

    func loadConfig() {
        host = defaults.string(forKey: "host") ?? ""
        let p = defaults.integer(forKey: "port")
        portText = String(p == 0 ? 8765 : p)
        deviceId = defaults.string(forKey: "deviceId") ?? "A01"
        deviceName = defaults.string(forKey: "deviceName") ?? ""
        address = host.isEmpty ? "" : "\(host):\(portText)"
    }

    func saveConfig() {
        defaults.set(host, forKey: "host")
        defaults.set(Int(portText) ?? 8765, forKey: "port")
        defaults.set(deviceId, forKey: "deviceId")
        defaults.set(deviceName, forKey: "deviceName")
    }

    // MARK: - 连接 / 断开

    func connect() {
        saveConfig()
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else {
            log("请先填服务端 IP")
            return
        }
        let p = Int(portText) ?? 8765
        var dev = String(deviceId.prefix(16))
        if dev.isEmpty { dev = "A01" }
        deviceId = dev
        let name = deviceName.isEmpty ? dev : String(deviceName.prefix(24))

        if active {
            log("参数变更，重新连接")
            teardown()
        }
        probeTorchIfNeeded()
        active = true
        address = "\(h):\(p)"
        DeviceKeepAlive.shared.start()
        log("启动 → \(address)  设备 \(dev)")

        helloCache = [
            "type": "hello",
            "role": "slave",
            "deviceId": dev,
            "name": name,
            "model": torch.model,
            "version": AppModel.version,
            "torch": [
                "available": torch.available,
                "brightness": torch.brightnessSupported,
                "maxLevel": torch.maxLevel,
            ],
        ]

        generation += 1
        let gen = generation
        let hello = helloCache
        netQueue.async { [weak self] in
            self?.connectLoop(generation: gen, host: h, port: p, hello: hello)
        }
        startTicker()
    }

    func disconnect() {
        active = false
        generation += 1
        teardown()
        log("已停止")
    }

    private func teardown() {
        ticker?.cancel()
        ticker = nil
        ws?.close()
        ws = nil
        connected = false
        running = false
        pending = 0
        clockReady = false
        currentSession = ""
        performanceRunning = false
        scheduler?.clear()
        Clock.shared.reset()
        DeviceKeepAlive.shared.stop()
    }

    // MARK: - 连接循环

    private func connectLoop(generation gen: Int, host: String, port: Int, hello: [String: Any]) {
        var backoff: Double = 0.4
        while isAlive(gen) {
            let sem = DispatchSemaphore(value: 0)
            let client = WsClient()
            DispatchQueue.main.async { [weak self] in self?.ws = client }

            do {
                try client.connect(host: host, port: port, onMessage: { [weak self] msg in
                    self?.onMessage(msg)
                }, onClosed: { [weak self] reason in
                    self?.pushLog("连接断开：\(reason)")
                    DispatchQueue.main.async { [weak self] in self?.connected = false }
                    sem.signal()
                })
                backoff = 0.4
                lastRecv = Date()
                _ = client.send(hello)
                for _ in 0..<5 { sendPing(client) }
                pushLog("已向服务端注册为从机")
                sem.wait()
            } catch {
                pushLog("连接失败：\(error.localizedDescription)")
                DispatchQueue.main.async { [weak self] in self?.connected = false }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.ws = nil
                self.currentSession = ""
                self.scheduler?.clear()
                self.performanceRunning = false
                Clock.shared.reset()
            }

            if !isAlive(gen) { return }
            Thread.sleep(forTimeInterval: backoff)
            backoff = min(backoff * 2, 4.0)
        }
    }

    private func isAlive(_ gen: Int) -> Bool {
        var alive = false
        if Thread.isMainThread {
            alive = active && generation == gen
        } else {
            DispatchQueue.main.sync { [weak self] in
                guard let self = self else { return }
                alive = self.active && self.generation == gen
            }
        }
        return alive
    }

    private func sendPing(_ client: WsClient) {
        let id: Int
        let seqLock = NSLock()
        seqLock.lock(); pingSeq += 1; id = pingSeq; seqLock.unlock()
        _ = client.send(["type": "ping", "id": "p\(id)", "t0": Clock.localMs()])
    }

    // MARK: - 心跳

    private func startTicker() {
        ticker?.cancel()
        let t = DispatchSource.makeTimerSource(queue: hbQueue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler { [weak self] in self?.tickOnce() }
        ticker = t
        t.resume()
    }

    private func tickOnce() {
        guard active, let client = ws, client.isOpen else { return }
        tick += 1
        sendPing(client)
        if tick % 2 == 0 { sendStatus(client) }
        if Date().timeIntervalSince(lastRecv) > 5.0 {
            pushLog("心跳超时，主动重连")
            client.close()
        }
    }

    private func sendStatus(_ client: WsClient) {
        let st = scheduler?.stats
        let payload: [String: Any] = [
            "type": "status",
            "fired": st?.fired ?? 0,
            "pending": st?.pending ?? 0,
            "avgErrorMs": st?.avgErrorMs ?? 0,
            "lastErrorMs": st?.lastErrorMs ?? 0,
            "dropped": st?.dropped ?? 0,
            "torchOk": torch.available,
            "running": performanceRunning,
            "rtt": Clock.shared.rtt,
            "clockReady": Clock.shared.ready,
            "version": AppModel.version,
            "battery": batteryPct(),
            "torch": ["brightness": torch.brightnessSupported, "maxLevel": torch.maxLevel],
        ]
        _ = client.send(payload)
    }

    private func batteryPct() -> Int {
        let level = UIDevice.current.batteryLevel
        return level < 0 ? -1 : Int(level * 100)
    }

    // MARK: - 服务端消息

    private func onMessage(_ msg: [String: Any]) {
        lastRecv = Date()
        if (msg["type"] as? String) == "pong" {
            let t0 = (msg["t0"] as? NSNumber)?.doubleValue ?? -1
            let t1 = Int64((msg["t1"] as? NSNumber)?.doubleValue ?? 0)
            let t2 = Clock.localMs()
            if t0 > 0, t1 > 0, t2 - t0 < 8000 {
                Clock.shared.onPong(t0: t0, t1: t1, t2: t2)
            }
        }
        DispatchQueue.main.async { [weak self] in self?.handle(msg) }
    }

    private func handle(_ msg: [String: Any]) {
        switch msg["type"] as? String ?? "" {
        case "pong":
            clockReady = Clock.shared.ready
            rtt = Clock.shared.rtt
            clockQuality = Clock.shared.quality()

        case "welcome":
            connected = true
            if msg["role"] as? String == "slave" {
                if let cfg = msg["config"] as? [String: Any] { applyConfig(cfg) }
                if let tr = msg["transport"] as? [String: Any] {
                    performanceRunning = tr["running"] as? Bool ?? performanceRunning
                    running = performanceRunning
                }
                log("服务端已确认接入（\(msg["version"] as? String ?? "?")）")
            }

        case "plan":
            onPlan(msg)

        case "screen":
            setScreenBlack((msg["mode"] as? String) == "black")

        case "stop":
            scheduler?.clear()
            performanceRunning = false
            running = false
            pending = 0
            log("收到停止指令，全部熄灭")

        case "test":
            let id = msg["id"] as? String ?? "t\(Int(Date().timeIntervalSince1970))"
            let at = Int64((msg["at"] as? NSNumber)?.doubleValue ?? Clock.shared.serverNow() + 60)
            let dur = (msg["dur"] as? NSNumber)?.intValue ?? 120
            let level = (msg["level"] as? NSNumber)?.intValue ?? 100
            scheduler?.submitOnce(id: id, atServer: at, durMs: dur, level: level)
            log("收到定位测试：\(level)% / \(dur)ms")

        case "transport":
            let tr = (msg["transport"] as? [String: Any]) ?? msg
            performanceRunning = tr["running"] as? Bool ?? performanceRunning
            running = performanceRunning
            if let cfg = msg["config"] as? [String: Any] { applyConfig(cfg) }

        case "state":
            if let st = msg["state"] as? [String: Any] {
                if let tr = st["transport"] as? [String: Any] {
                    performanceRunning = tr["running"] as? Bool ?? performanceRunning
                    running = performanceRunning
                }
                if let cfg = st["config"] as? [String: Any] { applyConfig(cfg) }
            }

        case "kicked":
            log("被服务端踢下线：\(msg["reason"] as? String ?? "编号冲突")")
            ws?.close()

        case "error":
            log("服务端报错：\(msg["error"] as? String ?? "")")

        default:
            break
        }
    }

    private func onPlan(_ msg: [String: Any]) {
        let session = msg["session"] as? String ?? ""
        let cutover = Int64((msg["cutover"] as? NSNumber)?.doubleValue ?? 0)
        let mute = msg["mute"] as? Bool ?? false

        if !session.isEmpty && session != currentSession {
            let first = currentSession.isEmpty
            currentSession = session
            scheduler?.dropAfter(cutover)
            log(first ? "已接收节拍计划" : "切换到新节拍会话 \(session)")
        }
        previewMode = mute
        scheduler?.setMute(mute)

        guard let arr = msg["events"] as? [[Any]], !arr.isEmpty else { return }
        var list: [FlashScheduler.Incoming] = []
        list.reserveCapacity(arr.count)
        for e in arr {
            guard e.count >= 2 else { continue }
            let id = (e[0] as? String) ?? "\(e[0])"
            let at = Int64((e[1] as? NSNumber)?.doubleValue ?? 0)
            let dur = e.count > 2 ? ((e[2] as? NSNumber)?.intValue ?? 8) : 8
            let level = e.count > 3 ? ((e[3] as? NSNumber)?.intValue ?? 100) : 100
            list.append(FlashScheduler.Incoming(id: id, atServer: at, durMs: dur, level: level))
        }
        if !list.isEmpty { scheduler?.submit(list, muted: mute) }
    }

    private func applyConfig(_ cfg: [String: Any]) {
        if let tempo = cfg["tempo"] as? [String: Any],
           let b = (tempo["bpm"] as? NSNumber)?.doubleValue {
            bpm = b
        }
        if let fx = cfg["effect"] as? [String: Any] {
            effectName = (fx["name"] as? String) ?? (fx["type"] as? String) ?? effectName
        }
        if let flash = cfg["flash"] as? [String: Any] {
            previewMode = flash["preview"] as? Bool ?? previewMode
        }
        if let screen = cfg["screen"] as? String {
            setScreenBlack(screen == "black")
        }
        preview = previewMode
        running = performanceRunning
        scheduler?.setMute(previewMode)
    }

    // MARK: - 闪光灯能力探测

    /// 手电筒需要相机权限；第一次连接时问一次，拿到权限后再探测硬件。
    func probeTorchIfNeeded() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.finishProbe(granted: granted)
                }
            }
            return
        }
        finishProbe(granted: status == .authorized)
    }

    private func finishProbe(granted: Bool) {
        let note = torch.probe()
        torchAvailable = torch.available
        brightness = torch.brightnessSupported
        maxLevel = torch.maxLevel
        torchNote = granted ? note : "没有相机权限，手电筒不可用"
        log("闪光灯探测：\(torchNote)")
    }

    // MARK: - 熄屏防烧屏

    /// 主控一键熄屏：铺黑 + 屏幕亮度归零。手电筒和连接完全不受影响。
    func setScreenBlack(_ on: Bool) {
        guard screenBlack != on else { return }
        screenBlack = on
        peeking = false
        if on {
            if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }
            UIScreen.main.brightness = 0
            log("主控要求熄屏（防烧屏），点一下屏幕可临时查看")
        } else {
            UIScreen.main.brightness = savedBrightness ?? 0.5
            savedBrightness = nil
            log("主控要求恢复显示")
        }
    }

    /// 黑屏时点一下：临时点亮 8 秒看状态，然后自动熄回。
    func peekScreen() {
        guard screenBlack, !peeking else { return }
        peeking = true
        UIScreen.main.brightness = savedBrightness ?? 0.5
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self = self, self.screenBlack, self.peeking else { return }
            self.peeking = false
            UIScreen.main.brightness = 0
        }
    }

    /// 从后台回来时重新压亮度（系统可能已经把亮度改掉）。
    func reapplyScreenDim() {
        if screenBlack && !peeking { UIScreen.main.brightness = 0 }
    }

    // MARK: - 日志

    func log(_ msg: String) {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let line = "\(fmt.string(from: Date()))  \(msg)"
        logs.insert(line, at: 0)
        if logs.count > 60 { logs.removeLast(logs.count - 60) }
        DebugLog.write(line)
    }

    private func pushLog(_ msg: String) {
        DispatchQueue.main.async { [weak self] in self?.log(msg) }
    }

    // MARK: - 配网

    func discover() {
        log("正在广播查找服务端…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = Setup.discover()
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let f = found {
                    self.host = f.host
                    self.portText = String(f.port)
                    self.saveConfig()
                    self.log("已找到服务端 \(f.host):\(f.port)")
                } else {
                    self.log("没找到服务端（同一 Wi-Fi？广播被拦？）")
                }
            }
        }
    }

    func applyScanned(_ text: String) {
        if let addr = Setup.parseAddress(text) {
            host = addr.host
            portText = String(addr.port)
            saveConfig()
            log("已从二维码填入 \(addr.host):\(addr.port)")
        } else {
            log("二维码内容看不懂：\(text.prefix(40))")
        }
    }
}
