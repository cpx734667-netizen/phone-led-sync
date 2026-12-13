import Foundation
import AVFoundation
import UIKit

/// 让 App 在熄屏/锁屏后还能跑（对应 Android 的前台服务 + 唤醒锁）。
///
/// iOS 没有「常驻后台」这回事，两个办法一起用：
///   1. 前台时关掉自动锁屏 —— 手机插着电摆一排，屏幕常亮最稳；
///   2. 后台音频模式播一段静音 —— 锁屏后进程仍被系统保活，定时器继续跑。
/// 演出前把「低电量模式」关掉，那个模式会掐后台。
final class DeviceKeepAlive {
    static let shared = DeviceKeepAlive()

    private var player: AVAudioPlayer?
    private var active = false

    private init() {}

    func start() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        active = true
        startSilentAudio()
    }

    func stop() {
        active = false
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startSilentAudio() {
        guard player == nil, let data = DeviceKeepAlive.silentWav(seconds: 1) else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: data)
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            // 静音播放失败也不影响前台运行，只是锁屏后可能被挂起
            NSLog("ledsync: 静音保活启动失败 \(error.localizedDescription)")
        }
    }

    /// 生成一段全零的 16bit 单声道 WAV。
    static func silentWav(seconds: Int) -> Data? {
        let sampleRate = 8000
        let frames = sampleRate * seconds
        let dataBytes = frames * 2
        var d = Data()
        func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }

        d.append(contentsOf: Array("RIFF".utf8))
        le32(UInt32(36 + dataBytes))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8))
        le32(16)
        le16(1)
        le16(1)
        le32(UInt32(sampleRate))
        le32(UInt32(sampleRate * 2))
        le16(2)
        le16(16)
        d.append(contentsOf: Array("data".utf8))
        le32(UInt32(dataBytes))
        d.append(Data(repeating: 0, count: dataBytes))
        return d
    }
}
