# 来源与致谢

**这个仓库不是原创。** 它是在别人开源作品的基础上移植、扩展出来的，
原始创意与绝大部分实现（Windows 总控端、安卓端 App）都属于原作者。

## 原始项目

| 项目 | 内容 | 原作者 / 地址 |
| --- | --- | --- |
| 手机 LED 同步控制 | Windows 总控端：Python 服务端 + 网页面板 + 节拍/效果/帧序列 | 见下方「出处」 |
| 手机 LED 同步控制 | 安卓端 App（Kotlin）：WebSocket、校时、手电筒排程 | 同上 |

<!-- 如果你知道原项目的仓库地址与作者，请补在这一行：
原项目：https://github.com/<author>/<repo>（作者：<name>，许可：<license>）
-->

原始 Windows 版的使用说明完整保留在 [mac/README-原版.md](mac/README-原版.md)，
可以对照现在 Mac 上的差异（`.bat` → `.command`、`netstat/taskkill` → `lsof/kill`、加 `caffeinate` 防休眠）。

## 本仓库改了什么

1. **macOS 移植**（`mac/`）
   - 启动/关闭脚本：找 Python 3.10+、`lsof` 查端口、确认是 `main.py` 才结束进程
   - `main.py`：按网卡枚举局域网 IP（`en0` 优先），绕开 VPN/TUN 的假地址；端口占用提示改成本机命令
   - 两个带图标的 `.app`（一键启动 / 一键关闭），启动内置 `caffeinate` 防睡眠
2. **iPhone 端全新实现**（`ios/`）
   - SwiftUI 界面、`URLSessionWebSocketTask`、`AVCaptureDevice` 手电筒
   - 复刻原协议的校时算法（12 样本 / 最小 RTT / 0.35 斜率）与本地排程（粗睡 + 自旋、自适应补偿）
   - 后台音频保活、扫码配网、UDP 自动发现

## 许可

- 本仓库新增/修改的部分：MIT（见 [LICENSE](LICENSE)）。
- **原始项目**：版权归原作者，其许可条款优先于本仓库。若原项目采用 GPL 等传染性许可，
  那么基于它修改的部分同样受该许可约束，请以原项目声明为准。
