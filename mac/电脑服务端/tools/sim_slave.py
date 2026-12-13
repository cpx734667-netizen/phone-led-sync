"""模拟从机 / 主控，用来在没有手机时验证服务端行为。

用法：
    python tools/sim_slave.py --slaves 6 --seconds 12 --master

做的事情：
    1. 以 N 台从机的身份连上服务端（自动应答 ping、上报状态）
    2. 用主控身份建立矩阵、设置效果、开始节拍
    3. 收集每个设备收到的计划事件，检查：
       · 事件时间都在未来（不是"收到就闪"）
       · 同一设备相邻事件的间隔符合 BPM
       · 所有设备的事件集合满足效果的先后关系
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import json
import os
import statistics
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class WsClient:
    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.closed = False

    @classmethod
    async def open(cls, host: str, port: int, path: str = "/ws"):
        reader, writer = await asyncio.open_connection(host, port)
        key = base64.b64encode(os.urandom(16)).decode()
        req = (
            f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\n"
            "Upgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        )
        writer.write(req.encode())
        await writer.drain()
        head = await reader.readuntil(b"\r\n\r\n")
        if b"101" not in head.split(b"\r\n")[0]:
            raise RuntimeError("握手失败: " + head.decode(errors="replace"))
        return cls(reader, writer)

    async def send(self, obj) -> None:
        data = json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode()
        mask = os.urandom(4)
        n = len(data)
        if n < 126:
            header = struct.pack("!BB", 0x81, 0x80 | n)
        elif n < 65536:
            header = struct.pack("!BBH", 0x81, 0x80 | 126, n)
        else:
            header = struct.pack("!BBQ", 0x81, 0x80 | 127, n)
        payload = bytes(b ^ mask[i & 3] for i, b in enumerate(data))
        self.writer.write(header + mask + payload)
        await self.writer.drain()

    async def recv(self):
        b1, b2 = await self.reader.readexactly(2)
        opcode = b1 & 0x0F
        n = b2 & 0x7F
        if n == 126:
            n = struct.unpack("!H", await self.reader.readexactly(2))[0]
        elif n == 127:
            n = struct.unpack("!Q", await self.reader.readexactly(8))[0]
        masked = bool(b2 & 0x80)
        mask = await self.reader.readexactly(4) if masked else b""
        data = await self.reader.readexactly(n) if n else b""
        if masked:
            data = bytes(v ^ mask[i & 3] for i, v in enumerate(data))
        if opcode == 0x8:
            self.closed = True
            return None
        if opcode in (0x1, 0x2):
            return json.loads(data.decode())
        return {}

    async def close(self):
        self.closed = True
        try:
            self.writer.close()
        except Exception:
            pass


class Slave:
    def __init__(self, idx: int, host: str, port: int):
        self.id = f"P{idx:02d}"
        self.host, self.port = host, port
        self.client: WsClient | None = None
        self.events: list[tuple[int, int, int, int]] = []   # (id, t, dur, level)
        self.sessions: list[str] = []
        self.bad: list[str] = []
        self.mute = False
        self.offset = 0.0
        self.best_rtt = 1e9
        self.sent = set()

    async def run(self):
        self.client = await WsClient.open(self.host, self.port)
        await self.client.send({
            "type": "hello", "role": "slave", "deviceId": self.id, "name": f"测试{self.id}",
            "model": "sim", "torch": {"brightness": self.id.endswith("1"), "maxLevel": 5},
        })
        tasks = [asyncio.create_task(self._reader()), asyncio.create_task(self._ticker()),
                 asyncio.create_task(self._pinger())]
        await asyncio.gather(*tasks)

    async def _pinger(self):
        i = 0
        while not self.client.closed:
            i += 1
            await self.client.send({"type": "ping", "id": f"{self.id}-{i}", "t0": time.perf_counter() * 1000})
            await asyncio.sleep(4.0)

    async def _ticker(self):
        while not self.client.closed:
            await self.client.send({
                "type": "status", "fired": len(self.events), "pending": 0,
                "avgErrorMs": 0, "torchOk": True, "running": True,
                "rtt": round(self.best_rtt, 1), "clockReady": True,
            })
            await asyncio.sleep(1.0)

    async def _reader(self):
        while True:
            msg = await self.client.recv()
            if msg is None:
                return
            t = msg.get("type")
            if t == "pong":
                t2 = time.perf_counter() * 1000
                rtt = t2 - msg["t0"]
                self.best_rtt = min(self.best_rtt, rtt)
                self.offset = msg["t1"] - (msg["t0"] + t2) / 2
            elif t == "plan":
                sess = msg.get("session")
                if sess not in self.sessions:
                    self.sessions.append(sess)
                self.mute = bool(msg.get("mute"))
                now = time.time() * 1000
                for eid, at, dur, level in msg.get("events", []):
                    if eid in self.sent:
                        continue
                    self.sent.add(eid)
                    if at < now - 1000:
                        self.bad.append(f"{eid} 时间戳在过去 {at - now:.0f}ms")
                    self.events.append((eid, at, dur, level))

    async def close(self):
        if self.client:
            await self.client.close()


class Master:
    def __init__(self, host: str, port: int):
        self.host, self.port = host, port
        self.client: WsClient | None = None
        self.state: dict | None = None
        self.seq = 0
        self.errors: list[str] = []

    async def run(self):
        self.client = await WsClient.open(self.host, self.port)
        await self.client.send({"type": "hello", "role": "master", "name": "sim-master"})
        asyncio.create_task(self._reader())

    async def _reader(self):
        while True:
            msg = await self.client.recv()
            if msg is None:
                return
            if msg.get("type") == "state":
                self.state = msg["state"]
            elif msg.get("type") == "cmdResult" and not msg.get("ok"):
                self.errors.append(msg.get("error", "?"))

    async def cmd(self, action, payload=None):
        self.seq += 1
        self.errors.clear()
        await self.client.send({"type": "cmd", "action": action, "payload": payload or {},
                                "reqId": self.seq})
        for _ in range(60):
            await asyncio.sleep(0.02)
            if self.errors:
                raise RuntimeError(self.errors[-1])
            if self.state is not None:
                return self.state
        raise RuntimeError("等待状态超时")


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--slaves", type=int, default=6)
    ap.add_argument("--seconds", type=float, default=10)
    ap.add_argument("--bpm", type=float, default=120)
    ap.add_argument("--effect", default="sequential")
    ap.add_argument("--rows", type=int, default=2)
    ap.add_argument("--cols", type=int, default=3)
    args = ap.parse_args()

    master = Master(args.host, args.port)
    await master.run()
    slaves = [Slave(i + 1, args.host, args.port) for i in range(args.slaves)]
    tasks = [asyncio.create_task(s.run()) for s in slaves]
    await asyncio.sleep(1.2)

    st = await master.cmd("matrix.set", {"rows": args.rows, "cols": args.cols, "layout": {}})
    await master.cmd("matrix.autofill")
    await master.cmd("tempo.set", {"bpm": args.bpm, "beatsPerBar": 4})
    await master.cmd("flash.set", {"durationMs": 80, "level": 100})
    await master.cmd("effect.set", {"type": args.effect})
    await master.cmd("transport.start")
    await asyncio.sleep(args.seconds)
    await master.cmd("transport.stop")
    await asyncio.sleep(0.6)

    print("\n===== 结果 =====")
    period = 60000.0 / args.bpm
    for s in slaves:
        if s.bad:
            print(f"  {s.id}: 时间戳异常 {len(s.bad)} 条 → {s.bad[:3]}")
        if not s.events:
            print(f"  {s.id}: 没有收到任何事件！")
            continue
        ts = [e[1] for e in sorted(s.events)]
        gaps = [round(b - a, 1) for a, b in zip(ts, ts[1:])]
        durs = [e[2] for e in s.events]
        print(f"  {s.id}: {len(s.events)} 个事件 · 会话 {s.sessions} · 间隔中位 {statistics.median(gaps) if gaps else '-'}ms "
              f"(拍长 {period:.1f}ms) · 时长 {min(durs)}-{max(durs)}ms · mute={s.mute}")

    # 效果先后关系检查：第一拍里应该有序
    if args.effect in ("sequential", "snake", "center"):
        firsts = {}
        for s in slaves:
            if s.events:
                firsts[s.id] = min(e[1] for e in s.events)
        order = sorted(firsts.items(), key=lambda kv: kv[1])
        print("  首轮点亮顺序：" + " → ".join(f"{k}(+{v - order[0][1]:.0f}ms)" for k, v in order))

    for t in tasks:
        t.cancel()
    await master.client.close()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass