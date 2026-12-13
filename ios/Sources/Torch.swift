import Foundation
import AVFoundation

/// 手电筒控制（对应 Android 的 TorchController）。
///
/// iOS 没有「档位」概念，`setTorchModeOn(level:)` 收的是 0.01–1.0 的连续亮度，
/// 所以对服务端统一上报 100 档，把百分比直接映射成亮度。
/// 注意：这里只做一次 lockForConfiguration + 设置，不开 AVCaptureSession，
/// 这样延迟最低（毫秒级），也最省电。
final class Torch: TorchDriver {
    private var device: AVCaptureDevice?
    private(set) var available = false
    private(set) var brightnessSupported = false
    private(set) var maxLevel = 0
    private(set) var note = ""
    private(set) var isOn = false
    private(set) var lastError: String?

    /// iOS 的 torch level 上限，真机一般是 1.0；模拟器没有闪光灯。
    private var maxTorchLevel: Float = 1.0

    @discardableResult
    func probe() -> String {
        let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
        guard let dev = d, dev.hasTorch else {
            available = false
            note = "本机没有可用闪光灯"
            return note
        }
        device = dev
        available = true
        brightnessSupported = true
        // iOS 13+ 才有 maxAvailableTorchLevel；更老的系统按 1.0 处理
        if #available(iOS 13.0, *) {
            maxTorchLevel = AVCaptureDevice.maxAvailableTorchLevel
        }
        maxLevel = 100
        note = "支持 100 档亮度（上限 \(String(format: "%.2f", maxTorchLevel))）"
        return note
    }

    /// level: 0–100 百分比，0 视为关灯。
    func turnOn(level: Int) {
        guard let dev = device else { return }
        if level <= 0 { turnOff(); return }
        let pct = min(100, max(1, level))
        let raw = Float(pct) / 100.0 * maxTorchLevel
        let target = max(0.01, min(maxTorchLevel, raw))
        do {
            try dev.lockForConfiguration()
            defer { dev.unlockForConfiguration() }
            if dev.isTorchModeSupported(.on) {
                try dev.setTorchModeOn(level: target)
                isOn = true
                lastError = nil
            }
        } catch {
            isOn = false
            lastError = error.localizedDescription
        }
    }

    func turnOff() {
        guard let dev = device, isOn else { return }
        do {
            try dev.lockForConfiguration()
            defer { dev.unlockForConfiguration() }
            dev.torchMode = .off
            isOn = false
        } catch {
            lastError = error.localizedDescription
        }
    }

    var model: String {
        var sys = utsname()
        uname(&sys)
        let machine = withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 64) {
                String(cString: $0)
            }
        }
        return "Apple \(machine)"
    }
}
