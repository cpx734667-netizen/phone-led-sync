# 手机 LED 同步控制 · macOS 总控 + iPhone 从机

用一屋子手机当舞台灯：电脑算节拍和效果，手机只负责在指定时刻亮、亮多久、多亮。

这个仓库是社区开源项目「手机 LED 同步控制」的**移植与扩展**：

- **macOS 总控端** —— 把原来的 Windows 总控（Python 服务端 + 网页主控面板）搬到 Mac 上，双击图标就能跑；
- **iPhone 从机** —— 全新写的 iOS App（SwiftUI），复刻同一套协议、同一套校时与排程算法。

> 原始作品（Windows 总控端、安卓端 App）由其他作者开源，版权归原作者。详见 [CREDITS.md](CREDITS.md)。

```
电脑（Python 服务端 + 浏览器主控面板）
   │  WebSocket 8765（局域网）
   ├── 安卓机 1 … 40（原项目的 Kotlin App）
   ├── iPhone 1 … N（本仓库的 SwiftUI App）
   └── 浏览器主控（矩阵 / 节拍 / 效果 / 预设 / 手绘帧序列）
   └── UDP 8766（手机「自动发现」时回答自己在哪）
```

## 截图

主控面板（Mac 上的 Chrome，6×5 矩阵、30 台绑定、142 BPM）：

![主控面板](docs/panel-mac.png)

iPhone 从机（iOS 27 模拟器，同一份源码编出来的包）：

<img src="docs/ios-app.png" width="320" alt="iPhone 从机">

## 下载

不想读源码的话，直接去 [Releases](https://github.com/cpx734667-netizen/phone-led-sync/releases)：

| 文件 | 给谁用 |
| --- | --- |
| `phone-led-sync-mac-v1.1.0.zip` | Mac 总控端，解压后双击「手机LED总控.app」或 `启动服务端.command` |
| `LedSlave-iOS-v1.1.0.ipa` | iPhone 从机，需用 Sideloadly 等工具自己的 Apple ID 重签（见下） |

## 仓库内容

| 目录 | 内容 |
| --- | --- |
| [`mac/`](mac/) | macOS 总控端：Python 服务端、网页面板、启动/关闭脚本、桌面 App 图标 |
| [`ios/`](ios/) | iPhone 从机：SwiftUI 源码、`build.sh`、未签名 ipa、macOS 侧协议测试 |
| [`docs/`](docs/) | 截图 |

## 快速开始

### 1. 电脑（Mac）

需要 **Python 3.10+**（系统自带的 3.9 不够，去 python.org 装一个），不需要任何第三方库。

```bash
cd mac/电脑服务端
python3 main.py --port 8765
```

或者下载 Release 里的 Mac 包，直接双击 `mac/手机LED总控.app`（要先把图标拖到桌面，见 [mac/README-mac.md](mac/README-mac.md)），
它会自动开面板。终端会打印本机地址，例如：

```
主控面板   http://192.168.1.13:8765/
设备接入   ws://192.168.1.13:8765/ws
自动发现   UDP 8766
```

### 2. iPhone

`LedSlave-iOS-v1.1.0.ipa`（在 [Releases](https://github.com/cpx734667-netizen/phone-led-sync/releases) 或 `ios/dist/`）是**未签名**的包，用你自己的 Apple ID 重签后安装：

1. 电脑装 [Sideloadly](https://sideloadly.io)，iPhone 插线并信任电脑；
2. 把 ipa 拖进去，填 Apple ID，点 Start；
3. iPhone：设置 → 通用 → VPN与设备管理 → 信任证书；
4. 打开 App → 填 IP（或「扫码填入」/「自动发现」）→ 填设备编号 → 点「连接并运行」。

免费 Apple ID 签的 App 7 天过期，到期重新点一次 Start 覆盖安装即可。详见 [ios/README-ios.md](ios/README-ios.md)。

### 3. 开演

在主控面板上把这台手机拖进矩阵格子，设 BPM、选效果，点「开始」。
**只有绑进矩阵的设备才闪**，连上但没绑格子的设备一拍都不亮。

长时间挂机时，点面板右侧「全局控制 → **全部熄屏（防烧屏）**」：
所有手机铺黑屏、亮度归零，**连接和手电筒照常工作**，OLED 不会留下残影；
再点一次恢复，手机端点屏幕可临时点亮 8 秒。

## 熄屏防烧屏

手机当灯挂一晚上，屏幕一直亮着同一个界面，OLED 会留残影。面板上一键「全部熄屏」：

- 从机立刻黑屏 + 亮度归零，连接、校时、手电筒全部照常；
- 状态存在服务端，断线重连或新接入的手机自动跟上；
- 手机端点屏幕可临时点亮 8 秒查看编号，随后自动熄回。

> 安卓端需要 **v1.1.0 及以上** 的 APK 才认这条指令；旧版 APK 收到后会忽略，不影响正常闪光。

## 设计上的两条硬规矩

- **手机端没有任何效果算法。** 时序、矩阵坐标、随机种子、波浪传播全在服务端算，
  手机只收「第几毫秒亮、亮多久、多亮」。加效果只改 `mac/电脑服务端/ledsync/effects.py`，App 不用重装。
- **同步靠「基准时间 + 本地预调度」。** 服务端把未来 6 秒的绝对时刻表推给手机，
  手机用单调钟在本地命中，网络抖动不影响点亮时刻。

## 协议速览

| 通道 | 用途 |
| --- | --- |
| `ws://<ip>:8765/ws` | 主控与设备共用：浏览器发指令、手机收计划 |
| `http://<ip>:8765/` | 主控面板与静态资源 |
| UDP `8766` | 手机广播 `LEDSYNC?`，服务端回 `{"type":"ledsync","host":"…","port":8765}` |

设备连上后先发 `hello`（角色、编号、机型、手电筒能力），服务端回 `welcome`；
之后 500ms 一次 `ping`/`pong` 做 NTP 式校时（取 12 个样本里 RTT 最小的那个），
`plan` 消息带 `session / cutover / mute / events[[id, at, dur, level], …]`。

## macOS 端做了什么

原项目是 Windows 的 `.bat` + `netstat/taskkill`。这里改成：

- `启动服务端.command` / `关闭服务端.command`：找 Python、`lsof` 查端口、确认是 `main.py` 才结束；
- 启动脚本内置 `caffeinate -is`，防止 Mac 睡眠把定时器掐了；
- `main.py` 新增 `lan_ips()`：按网卡枚举地址、`en0` 优先，绕开 Clash/Tailscale 这类 VPN 的假 IP；
- 两个 `.app`（一键启动 / 一键关闭）带图标，可拖到桌面或 Dock。

## iOS 端做了什么

| 能力 | 实现 |
| --- | --- |
| WebSocket | `URLSessionWebSocketTask` |
| 校时 | `CACurrentMediaTime()` + 原算法（12 样本、最小 RTT、0.35 斜率跟随） |
| 排程 | 独立 `.userInteractive` 线程，先粗睡后自旋，毫秒级命中 |
| 手电筒 | `AVCaptureDevice.setTorchModeOn(level:)`，对服务端上报 100 档 |
| 保活 | 屏幕常亮 + 后台音频静音（锁屏后定时器仍走） |
| 配网 | AVFoundation 扫码 + UDP 广播发现 |
| 日志 | 界面内 + 沙盒 `Documents/ledsync.log` |

## 验证

把 iOS 端同一份 `WsClient / Clock / FlashScheduler` 编成 macOS 命令行工具，连真实服务端跑 12 秒
（120 BPM、全体同步闪、1×1 矩阵）：

| 项目 | 结果 |
| --- | --- |
| 握手 + 注册 | 通过，收到 `welcome`，配置 `bpm=120` |
| 时钟同步 | `ready=true`，RTT **1.1 ms**，质量「良好」 |
| 计划接收 | 21 条 `plan` |
| 开灯次数 | 19 次，`muted=0 dropped=0` |
| 相邻开灯间隔 | **500.0 ms**（120 BPM 应为 500 ms） |
| 平均调度误差 | **1 ms**，自适应补偿 9 ms |

服务端自带测试：`selftest.py` 27 项、`effect_test.py` 101 项、`frame_test.py` 36 项，全部通过。

## 已知限制

- iPhone 走 Sideload 安装，免费证书 7 天过期；App Store 上架需要开发者账号并去掉后台音频等能力。
- iOS 锁屏后靠后台音频保活，**低电量模式会掐掉**；演出时建议插电、屏幕常亮。
- 手电筒与相机互斥，iPhone 与安卓一样，别同时开相机 App。
- iOS 的 torch 是连续亮度，面板上的「档位」对 iPhone 显示为 100 档。

## 来源与致谢

本仓库**不是原创**：原始项目（Windows 总控端 + 安卓端 App）由其他作者开源，
本仓库只做了 macOS 移植与 iOS 端重写。原始说明保留在 [mac/README-原版.md](mac/README-原版.md)，
版权归原作者，详见 [CREDITS.md](CREDITS.md)。

## 许可

本仓库的修改部分以 MIT 发布，见 [LICENSE](LICENSE)。若上游项目另有许可，以上游为准。
