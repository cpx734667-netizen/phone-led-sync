import Foundation
import UIKit

/// 崩溃兜底：把现场写进沙盒 Documents/ledsync-crash.log。
///
/// 用户装到手机上闪退时拿不到 Xcode，这份文件就是唯一线索：
/// 「文件」App → 我的 iPhone → 闪灯从机 → ledsync-crash.log
///
/// 两个来源：
///   1. NSException 未捕获异常（Swift 层）——拿到 name/reason/调用栈；
///   2. 启动心跳——启动写一行「launch」，界面跑起来 2 秒后写「running」。
///      日志里只有 launch 没有 running，说明是启动阶段被系统干掉（dyld / 签名 / 权限）。
func ledsyncCrashWrite(_ text: String) {
    guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
    let url = dir.appendingPathComponent("ledsync-crash.log")
    let data = (text + "\n\n").data(using: .utf8) ?? Data()
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: url)
    }
}

/// 顶层函数才能作为 C 函数指针传给 NSSetUncaughtExceptionHandler。
func ledsyncUncaughtHandler(_ ex: NSException) {
    let detail = """
    === NSException \(Date()) ===
    name: \(ex.name.rawValue)
    reason: \(ex.reason ?? "-")
    \(ex.callStackSymbols.joined(separator: "\n"))
    """
    ledsyncCrashWrite(detail)
}

enum CrashGuard {
    static func install() {
        NSSetUncaughtExceptionHandler(ledsyncUncaughtHandler)
        ledsyncCrashWrite("=== launch \(Date()) · iOS \(DeviceInfo.iosVersion) · \(DeviceInfo.model) · v\(AppModel.version) ===")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            ledsyncCrashWrite("=== running OK \(Date()) ===")
        }
    }
}

enum DeviceInfo {
    static var iosVersion: String {
        UIDevice.current.systemVersion
    }

    static var model: String {
        var sys = utsname()
        uname(&sys)
        return withUnsafePointer(to: &sys.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
        }
    }
}
