import SwiftUI
import UIKit

@main
struct LedSlaveApp: App {
    @StateObject private var model: AppModel

    init() {
        CrashGuard.install()
        _model = StateObject(wrappedValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

// 面板配色，和 Android 版保持一致
private enum Palette {
    static let bg = Color(red: 0.043, green: 0.059, blue: 0.078)
    static let card = Color(red: 0.078, green: 0.102, blue: 0.133)
    static let stroke = Color(red: 0.133, green: 0.188, blue: 0.251)
    static let text = Color(red: 0.910, green: 0.945, blue: 0.961)
    static let sub = Color(red: 0.541, green: 0.608, blue: 0.659)
    static let accent = Color(red: 0.220, green: 0.961, blue: 0.690)
    static let warn = Color(red: 1.0, green: 0.690, blue: 0.125)
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @FocusState private var focused: Field?
    @State private var showScanner = false
    @Environment(\.scenePhase) private var scenePhase

    enum Field { case host, port, id, name }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    connectCard
                    statusCard
                    adaptCard
                    logCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            // 主控一键熄屏：纯黑遮罩，点一下临时点亮 8 秒
            if model.screenBlack && !model.peeking {
                Color.black
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { model.peekScreen() }
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerView { code in
                model.applyScanned(code)
            }
            .ignoresSafeArea()
        }
        .onTapGesture { focused = nil }
        .onChange(of: scenePhase) { phase in
            if phase == .active { model.reapplyScreenDim() }
        }
        .onAppear {
            // 调试用：模拟器里没法点按钮，用启动参数直接连
            if ProcessInfo.processInfo.arguments.contains("-autoConnect") && !model.host.isEmpty {
                model.connect()
            }
        }
    }

    // MARK: - 标题

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("闪灯从机")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Palette.accent)
            Text("只执行服务端下发的时序 · 不含任何效果算法")
                .font(.system(size: 12))
                .foregroundStyle(Palette.sub)
        }
        .padding(.top, 6)
    }

    // MARK: - 连接卡片

    private var connectCard: some View {
        card("连接主控") {
            HStack(spacing: 10) {
                field("服务端 IP（如 192.168.1.13）", text: $model.host, field: .host)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("8765", text: $model.portText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .focused($focused, equals: .port)
                    .padding(10)
                    .frame(width: 86)
                    .background(Palette.bg, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(Palette.text)
            }

            HStack(spacing: 10) {
                field("设备编号 A01", text: $model.deviceId, field: .id)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                field("备注名（可空）", text: $model.deviceName, field: .name)
                    .autocorrectionDisabled()
            }

            HStack(spacing: 10) {
                Button {
                    focused = nil
                    if model.active {
                        model.disconnect()
                    } else {
                        model.connect()
                    }
                } label: {
                    Text(model.active ? "重新连接" : "连接并运行")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(model.active ? Palette.card : Palette.accent,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(model.active ? Palette.sub : Palette.bg)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(model.active ? Palette.stroke : .clear, lineWidth: 1)
                )

                Button {
                    model.disconnect()
                } label: {
                    Text("断开")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(Palette.sub)
                }
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.stroke, lineWidth: 1))
                .opacity(model.active ? 1 : 0.45)
                .disabled(!model.active)
            }

            HStack(spacing: 10) {
                Button {
                    focused = nil
                    showScanner = true
                } label: {
                    Text("扫码填入")
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Palette.text)
                }
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.stroke, lineWidth: 1))

                Button {
                    focused = nil
                    model.discover()
                } label: {
                    Text("自动发现")
                        .font(.system(size: 15))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(Palette.text)
                }
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.stroke, lineWidth: 1))
            }

            Text("提示：编号必须与主控矩阵里的编号一致；同一编号重复接入会踢掉旧连接。")
                .font(.system(size: 11))
                .foregroundStyle(Palette.sub)
        }
    }

    // MARK: - 状态卡片

    private var statusCard: some View {
        card("运行状态") {
            row("主控连接",
                value: model.connected ? "已连接" : (model.active ? "连接中…" : "未连接"),
                color: model.connected ? Palette.accent : Palette.warn)
            row("时钟校准", value: model.clockReady ? "\(model.clockQuality) \(Int(model.rtt))ms" : "校准中…",
                color: model.clockReady ? Palette.text : Palette.sub)
            row("闪光灯",
                value: model.torchAvailable
                    ? (model.brightness ? "支持亮度 · \(model.maxLevel) 档" : "仅开关")
                    : "不可用",
                color: model.torchAvailable ? Palette.text : Palette.warn)
            row("当前节目",
                value: model.preview ? "预演 · \(model.effectName.isEmpty ? "—" : model.effectName)"
                    : (model.running ? (model.effectName.isEmpty ? "运行中" : model.effectName) : "待命"),
                color: model.preview ? Palette.warn : Palette.text)
            row("已闪 / 预演跳过", value: "\(model.fired) / \(model.muted)")
            row("待执行 / 丢弃", value: "\(model.pending) / \(model.dropped)")
            row("平均误差 / 补偿", value: "\(model.avgErrMs)ms / \(model.compMs)ms")
        }
    }

    // MARK: - 适配说明

    private var adaptCard: some View {
        card("iPhone 适配") {
            Text("· 运行期间屏幕常亮、并播放静音保持在后台运行；锁屏后定时器仍会走。\n"
                 + "· 关掉「低电量模式」，它会掐掉后台和网络。\n"
                 + "· 手电筒需要相机权限；第一次连接会弹「本地网络」授权，必须允许。\n"
                 + "· 手电筒与相机互斥：别同时开相机 App。")
                .font(.system(size: 12))
                .foregroundStyle(Palette.sub)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                SystemButton(title: "省电设置", systemImage: "battery.50") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                SystemButton(title: "保持常亮", systemImage: "sun.max") {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
            }
        }
    }

    // MARK: - 日志

    private var logCard: some View {
        card("运行日志") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.logs.prefix(24), id: \.self) { line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.logs.isEmpty {
                    Text("暂无日志")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.sub)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 小部件

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.stroke, lineWidth: 1))
    }

    private func row(_ name: String, value: String, color: Color = Palette.text) -> some View {
        HStack {
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(Palette.sub)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func field(_ placeholder: String, text: Binding<String>, field: Field) -> some View {
        TextField(placeholder, text: text)
            .focused($focused, equals: field)
            .padding(10)
            .background(Palette.bg, in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(Palette.text)
    }
}

private struct SystemButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color(red: 0.078, green: 0.102, blue: 0.133),
                            in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Color(red: 0.910, green: 0.945, blue: 0.961))
        }
    }
}
