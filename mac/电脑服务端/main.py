"""服务端入口：python main.py [--host 0.0.0.0] [--port 8765]"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import platform
import socket
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from ledsync.app import VERSION, LedServer                     # noqa: E402
from ledsync.model import Store                               # noqa: E402

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(BASE_DIR, "data")
STATIC_DIR = os.path.join(BASE_DIR, "static")


VIRTUAL_IFACE = ("utun", "awdl", "llw", "bridge", "gif", "stf", "anpi", "ipsec", "tun", "tap", "docker", "veth")


def _is_virtual_name(name: str) -> bool:
    return any(name.startswith(p) for p in VIRTUAL_IFACE)


def _is_private(ip: str) -> bool:
    return ip.startswith(("10.", "192.168.", "172.16.", "172.17.", "172.18.", "172.19.",
                          "172.2", "172.30.", "172.31."))


def _iface_ips() -> list[tuple[str, str]]:
    """从网络接口列表里挑出 IPv4，物理网卡（en0/eth0/wlan0）排前面。

    macOS 上有 VPN（Clash 的 utun、Tailscale 等）时，靠"连个地址看出口"拿到的
    往往是 VPN 的假 IP，手机会连不上——所以这里直接读接口表，按网卡名排序。
    Windows 上没有 ifconfig，直接返回空，走原来的默认路由结果。
    """
    if sys.platform == "win32":
        return []
    try:
        import subprocess
        out = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=4).stdout
    except Exception:
        return []
    items: list[tuple[str, str]] = []
    name = ""
    for line in out.splitlines():
        if line and not line[0].isspace() and ":" in line:
            name = line.split(":", 1)[0]
            continue
        parts = line.split()
        if len(parts) >= 2 and parts[0] == "inet":
            ip = parts[1].split("/")[0]
            if ip.startswith("127.") or _is_virtual_name(name):
                continue
            items.append((name, ip))

    def score(item: tuple[str, str]) -> tuple[int, int, str]:
        nm, ip = item
        rank = 5
        if nm.startswith(("en", "eth", "wlan")):
            rank = 0
        if nm == "en0":
            rank = -1
        return (rank, 0 if _is_private(ip) else 1, nm)

    items.sort(key=score)
    return items


def lan_ips() -> list[str]:
    """本机所有可用的局域网 IPv4，第一个是最可能让手机连上的那个。"""
    scan = _iface_ips()
    names = {ip: nm for nm, ip in scan}
    ordered: list[str] = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))
        via_route = s.getsockname()[0]
        s.close()
    except Exception:
        via_route = ""
    # 默认路由的出口地址可信的前提：它不在 VPN/TUN 网卡上
    if via_route and not via_route.startswith("127.") and not _is_virtual_name(names.get(via_route, "")):
        ordered.append(via_route)
    for _, ip in scan:
        if ip not in ordered:
            ordered.append(ip)
    if not ordered:
        try:
            ip = socket.gethostbyname(socket.gethostname())
            if not ip.startswith("127."):
                ordered.append(ip)
        except Exception:
            pass
    return ordered


def os_label() -> str:
    """给人看的系统名，而不是 Darwin/Windows 这种内核名。"""
    if sys.platform == "darwin":
        return "macOS " + (platform.mac_ver()[0] or platform.release())
    if sys.platform == "win32":
        return "Windows " + platform.release()
    return f"{platform.system()} {platform.release()}"


def lan_ip() -> str:
    ips = lan_ips()
    return ips[0] if ips else "127.0.0.1"


DISCOVERY_PORT = 8766


class Discovery(asyncio.DatagramProtocol):
    """UDP 自动发现：手机广播 LEDSYNC?，这里回自己的地址。

    扫码解决"知道地址"的问题，自动发现解决"连地址都不用知道"——现场多台手机
    时，点一下按钮就能填好，比扫码更快。
    """

    def __init__(self, ip: str, port: int) -> None:
        self.ip = ip
        self.port = port
        self.transport: asyncio.DatagramTransport | None = None

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data: bytes, addr) -> None:
        if data.strip().upper() not in (b"LEDSYNC?", b"LEDSYNC"):
            return
        payload = json.dumps({
            "type": "ledsync", "host": self.ip, "port": self.port, "name": socket.gethostname()
        }).encode("utf-8")
        if self.transport:
            self.transport.sendto(payload, addr)


def _looks_like_ours(port: int) -> bool:
    """端口被占时，探一下占着它的是不是本服务端的面板。"""
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1.0) as s:
            s.settimeout(1.0)
            s.sendall(b"GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n")
            head = s.recv(4096)
        status = head.split(b"\r\n", 1)[0]
        return b"200" in status
    except Exception:
        return False


def _report_bind_error(port: int, err: OSError) -> None:
    """端口绑不上时给人话，而不是甩一段 traceback。"""
    bar = "=" * 62
    print(bar)
    if _looks_like_ours(port):
        print(f"  服务端已经在运行了，端口 {port} 上就是它。")
        print(f"  直接用浏览器打开：http://127.0.0.1:{port}/")
        print("  不用再启动一次；要重启就先把那个终端窗口关掉。")
        print(bar)
        return
    if getattr(err, "errno", None) in (10013, 13, 1):
        print(f"  端口 {port} 没有权限绑定。")
        print("  1024 以下的端口需要管理员权限，换一个端口试试：")
        print("      python3 main.py --port 8775")
    else:
        print(f"  端口 {port} 已经被别的程序占用，服务端没能启动。")
        print("-" * 62)
        if sys.platform == "win32":
            print("  查是谁占着：")
            print(f"      netstat -ano | findstr :{port}")
            print("  结束它（把 <PID> 换成上一步最后一列的数字）：")
            print("      taskkill /F /PID <PID>")
            print("  或者直接换端口：python main.py --port 8775")
        else:
            print("  查是谁占着：")
            print(f"      lsof -nP -iTCP:{port} -sTCP:LISTEN")
            print("  结束它（把 <PID> 换成上一步第二列的数字）：")
            print("      kill <PID>")
            print("  或者直接换端口：python3 main.py --port 8775")
    print(bar)


async def amain(host: str, port: int) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    store = Store(os.path.join(DATA_DIR, "state.json"))
    cfg = store.load()
    server = LedServer(cfg, store, STATIC_DIR)
    server.port = port
    ips = lan_ips()
    ip = ips[0] if ips else "127.0.0.1"

    try:
        srv = await asyncio.start_server(server.handle, host, port, backlog=256, limit=1 << 16)
    except OSError as e:
        _report_bind_error(port, e)
        return
    tasks = [
        asyncio.create_task(server.planner.loop()),
        asyncio.create_task(server.housekeeping()),
    ]

    # UDP 发现服务（可选，失败不影响主服务）
    sock = None
    try:
        loop = asyncio.get_running_loop()
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.bind(("0.0.0.0", DISCOVERY_PORT))
        sock.setblocking(False)
        transport, _ = await loop.create_datagram_endpoint(lambda: Discovery(ip, port), sock=sock)
    except Exception as e:                      # 端口被占也不该挡住开演
        print(f"  （自动发现未启动：{e}）")

    print("=" * 62)
    print(f"  手机 LED 同步控制 · 服务端 v{VERSION}")
    print("=" * 62)
    print(f"  主控面板   http://{ip}:{port}/")
    print(f"  本机面板   http://127.0.0.1:{port}/")
    if len(ips) > 1:
        print(f"  其它网卡   {', '.join(ips[1:])}（有多块网卡时，手机填和它同网段的那个）")
    print(f"  设备接入   ws://{ip}:{port}/ws")
    print(f"  自动发现   UDP {DISCOVERY_PORT}")
    print(f"  运行环境   {os_label()} · Python {platform.python_version()}")
    print(f"  配置目录   {DATA_DIR}")
    print("=" * 62)
    print("  手机端 App 里填上面这个 IP 和端口即可接入，也可以直接扫码。Ctrl+C 退出。")
    if sys.platform == "darwin":
        print("  macOS 第一次启动若弹出「是否允许接受传入网络连接」，必须选「允许」。")
    stop = {
        "win32": "直接关掉这个窗口，或双击「关闭服务端.bat」",
        "darwin": "按 Ctrl+C，或双击「关闭服务端.command」",
    }.get(sys.platform, "按 Ctrl+C")
    print(f"  停止服务：{stop}（本进程 PID {os.getpid()}）。")
    print()

    try:
        async with srv:
            await srv.serve_forever()
    finally:
        for t in tasks:
            t.cancel()
        if sock is not None:
            try:
                sock.close()
            except Exception:
                pass
        store.save(cfg)


def main() -> None:
    ap = argparse.ArgumentParser(description="手机 LED 同步控制服务端")
    ap.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    ap.add_argument("--port", type=int, default=8765, help="监听端口，默认 8765")
    args = ap.parse_args()
    try:
        asyncio.run(amain(args.host, args.port))
    except KeyboardInterrupt:
        print("\n已退出。")


if __name__ == "__main__":
    main()