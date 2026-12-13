# 手机 LED 同步控制 · iPhone 从机（iOS 版）

安卓那边是 `手机端app`（Kotlin），这里是同一套协议、同样职责的 **iPhone 版**：
连主控 → 校时 → 到点开手电筒。**不含任何效果算法**，所有时序仍由电脑端计算。

```
电脑（Python 服务端 + 网页主控）
   ├── WebSocket 8765 ── 安卓机（闪灯从机 APK）
   ├── WebSocket 8765 ── iPhone（闪灯从机 iOS）← 这个
   └── UDP 8766 ─────── 手机点「自动发现」时应答
```

## 交付物

| 文件 | 说明 |
| --- | --- |
| `dist/闪灯从机-iOS-v1.1.1.ipa` | **未签名的 ipa**，用 Sideloadly / AltStore 之类工具用自己的 Apple ID 重签安装 |
| `build/闪灯从机-iOS-v1.1.1.ipa` | 同上（构建产物） |
| `Sources/` | 全部 Swift 源码（约 1400 行，无第三方依赖） |
| `Resources/Info.plist` | 权限、后台音频、ATS 等配置 |
| `build.sh` | 一条命令编译模拟器版 / 真机版并打包 ipa |
| `Tests/main.swift` | macOS 命令行测试替身，验证「握手 → 校时 → 收计划 → 开灯」 |

## 怎么装到 iPhone 上

ipa 没有苹果开发者签名（这台机器没有开发者证书），需要你用**自己的 Apple ID** 重签。三种常见做法：

### A. Sideloadly（Windows / macOS 都有，最省事）

1. 下载 <https://sideloadly.io>，iPhone 插数据线连电脑；
2. 把 `闪灯从机-iOS-v1.1.1.ipa` 拖进窗口，填自己的 Apple ID；
3. 点 Start，等它重签并安装；
4. iPhone 上：设置 → 通用 → VPN与设备管理 → 信任你的开发者证书；
5. 免费 Apple ID 签的 App **7 天过期**，过期后重新点一次 Start 即可（不用卸载）。

### B. AltStore / SideStore（在手机上续签）

装好 AltStore 后，把 ipa 用「文件」App 打开 → 分享 → AltStore 安装；之后可自动续签。

### C. 有开发者证书 / 企业证书

```bash
# 例：用本机钥匙串里的证书重签（把名字换成你的证书）
codesign -f -s "Apple Development: 你的名字 (TEAMID)" \
  --entitlements /dev/null build/device/LedSlave.app
# 重新打包
cd build && rm -f Payload && mkdir Payload && cp -R device/LedSlave.app Payload/ \
  && zip -qry 闪灯从机-signed.ipa Payload
```

> 免费账号的 7 天限制是苹果的规则，跟这个 App 无关。**演出当天记得确认证书没过期。**

## 第一次用

1. iPhone 和电脑连**同一个 Wi-Fi**；
2. 打开 App，填服务端 IP 和端口（或点「扫码填入」扫面板右上二维码，或点「自动发现」）；
3. 填**设备编号**（如 `A01`）——必须和主控矩阵里绑定的编号一致，否则不进矩阵、永远不会闪；
4. 点「连接并运行」；第一次会弹两个授权：
   - **本地网络**：必须允许，否则连不上主控；
   - **相机**：扫码和手电筒都要用。
5. 主控面板上把这台设备拖进矩阵格子，点「开始」。

## iPhone 特有的注意事项

| 事项 | 说明 |
| --- | --- |
| 屏幕常亮 | App 运行时会关掉自动锁屏，屏幕一直亮着最稳（一排手机摆着本来也要亮） |
| 锁屏后 | 用「后台音频」播静音保活，锁屏后定时器仍会走；但**别开低电量模式**，那个会掐后台 |
| 手电筒 | 手电筒和相机互斥，别同时开相机 App；亮度和安卓一样按 0–100 下发 |
| 亮度档位 | iOS 的 torch 是连续亮度，App 对服务端上报「100 档」，主控上的亮度滑块照常可用 |
| 发热 | 长时间高频闪（>4 拍/秒）手机会热，和安卓一样，属于硬件限制 |
| 型号上报 | 形如 `Apple iPhone15,2`，只用于面板显示，不影响功能 |

## 熄屏防烧屏

主控面板「全局控制 → 全部熄屏（防烧屏）」一键下发后，iPhone 会：铺纯黑遮罩 + 屏幕亮度归零，
**连接、校时、手电筒全部照常**。点一下屏幕可临时点亮 8 秒，之后自动熄回。
模式存在服务端，重连或新接入的设备会自动跟上。

iPhone 上这个功能的实际意义：OLED 长时间显示同一界面会留残影，熄屏后像素基本不发光。

## 和安卓版的行为对应

| 能力 | 安卓（Kotlin） | iOS（Swift） |
| --- | --- | --- |
| WebSocket | 自写 RFC6455 over Socket | `URLSessionWebSocketTask` |
| 校时 | `System.nanoTime()` + 12 样本最小 RTT | `CACurrentMediaTime()` + 同一套算法 |
| 排程 | 独立线程自旋命中，2ms 级误差 | 同算法，`Thread.qualityOfService = .userInteractive` |
| 手电筒 | CameraManager / torch strength | `AVCaptureDevice.setTorchModeOn(level:)` |
| 保活 | 前台服务 + WakeLock + WiFiLock | 屏幕常亮 + 后台音频 |
| 扫码 | CameraX + zxing | AVFoundation `AVCaptureMetadataOutput` |
| 自动发现 | UDP 8766 广播 `LEDSYNC?` | 同一协议（BSD socket） |
| 心跳 | 500ms ping、5s 收不到就重连 | 一致 |

## 构建

```bash
cd ledsync-ios
./build.sh          # 模拟器版 + 真机版 + ipa
./build.sh sim      # 只编模拟器版（用于本机测试）
./build.sh ipa      # 只编真机版并打 ipa
```

依赖：Xcode（这里用 27.2 / iOS 27.2 SDK）+ Python3（生成图标）。**没有第三方库**。

编译参数说明：`-target arm64-apple-ios15.0`，低至 iOS 15 的机型（iPhone 7 及以后）都能跑。

## 验证记录

`Tests/main.swift` 把 App 里同一份 `WsClient / Clock / FlashScheduler` 编成 macOS 工具，
连真实服务端跑 12 秒（120 BPM、全体同步闪、1×1 矩阵绑 `IOS1`）：

| 项目 | 结果 |
| --- | --- |
| 握手 + 注册 | 通过，服务端回 welcome，配置 `bpm=120` |
| 时钟同步 | `ready=true`，RTT **1.1ms**，质量「良好」 |
| 计划接收 | 21 条 plan |
| 开灯次数 | 19 次，`muted=0 dropped=0` |
| 相邻开灯间隔 | **500.0ms**（120 BPM 应为 500ms） |
| 平均调度误差 | **1ms**，自适应补偿 9ms |
| 首拍偏差 | −11.3ms（补偿从 12ms 起步、随后收敛） |

模拟器（iPhone 17 / iOS 27）里装的是同一份源码编出的 app：界面渲染正常（截图见上），
点「连接并运行」能进入连接流程；模拟器没有闪光灯，状态显示「闪光灯 不可用」是预期行为。

> 说明：连接循环早期版本有个 bug——心跳的超时基准还停在 App 启动时刻，一连上就被判「超时」踢掉。
> 已修（连上即重置基准，发送失败也不再当断线），修复后的代码通过了上面那组 macOS 侧协议测试
> （同一份 `WsClient / Clock / FlashScheduler`）。这台机器当时被别的程序占满，模拟器反复安装超时，
> 所以**没能在模拟器里把「点按钮 → 显示已连接」这一步完整复跑**；装到真机后如果连不上，
> 先看 App 内日志（它会写进沙盒 `Documents/ledsync.log`）。

## 装上一打开就闪退？

按顺序排查（90% 是安装方式的问题，不是 App 的问题）：

1. **必须重签**：ipa 是未签名的，直接用 AirDrop/文件 App 拖进去装不上；
   要用 Sideloadly / AltStore 用自己的 Apple ID 签一次。
2. **必须信任证书**：设置 → 通用 → VPN与设备管理 → 信任你的开发者证书，不信任就会一点开就退。
3. **证书过期**：免费账号 7 天，到期后 App 会一开就闪退，重新点一次 Sideloadly Start 覆盖安装即可。
4. 系统版本：要求 iOS 15.0 及以上。

还是闪退的话，App 会把现场写到沙盒里，取出来一看就知道：

- App 内日志：`Documents/ledsync.log`
- 崩溃日志：`Documents/ledsync-crash.log`（启动时记 iOS 版本/机型；只有 `launch` 没有 `running`
  说明是在启动阶段被系统干掉的——签名/权限问题）
- 系统崩溃报告：设置 → 隐私与安全性 → 分析与改进 → 分析数据 → 搜 `LedSlave`

取沙盒文件的方法：「文件」App → 我的 iPhone → 闪灯从机；
或 Mac 上用「访达」→ 设备 → 文件 → 闪灯从机。

## 现场排查

- **一直「连接中」**：先看 App 内「运行日志」；最常见是本地网络权限被拒（设置 → 隐私与安全性 → 本地网络 → 闪灯从机）。
- **连上了但不闪**：设备没绑进矩阵（面板上标「未上矩阵」），或者服务端开了「预演」。
- **锁屏后不闪**：确认没开低电量模式；演出期间保持屏幕常亮最保险。
- **手电筒没反应**：相册/相机 App 占用了相机；或机型温度过高被系统降频。
- **导日志**：App 会把日志同时写到沙盒 `Documents/ledsync.log`，用「文件」App 或 Xcode 的设备容器能拷出来。
