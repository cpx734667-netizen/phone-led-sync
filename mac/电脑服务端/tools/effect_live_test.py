"""效果端到端巡检（不影响现场数据）。

做法：把 LedServer 起在 127.0.0.1 的临时端口上，data 目录用系统临时目录，
用 sim_slave 的 WebSocket 客户端扮演一台从机 + 一个主控，把 effects.py 里的
每一种效果依次切过去跑一小段，检查手机实际收到的事件是否合法：

    · 有事件（效果不是空的）
    · 事件时间都在未来（不是"收到就闪"）
    · 时长、亮度在合法范围
    · 同一次会话里事件 id 不重复（手机端按 id 幂等）

    python tools/effect_live_test.py [每种效果秒数]
"""

from __future__ import annotations

import asyncio
import os
import sys
import tempfile
import time

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BASE)
sys.path.insert(0, os.path.join(BASE, "tools"))

from ledsync.app import LedServer                        # noqa: E402
from ledsync.model import Store                          # noqa: E402
from ledsync import effects as fx                        # noqa: E402
from sim_slave import WsClient                           # noqa: E402

STATIC = os.path.join(BASE, "static")
PORT = 8801
ok = 0
bad = 0


def check(cond: bool, text: str) -> None:
    global ok, bad
    if cond:
        ok += 1
        print(f"  ✓ {text}", flush=True)
    else:
        bad += 1
        print(f"  ✗ {text}", flush=True)


class Sim:
    """一台模拟从机：收集 plan 事件，并像真机一样回心跳。"""

    def __init__(self, dev: str) -> None:
        self.dev = dev
        self.client: WsClient | None = None
        self.events: list[list] = []
        self.session = None
        self.mute = False

    async def open(self) -> None:
        self.client = await WsClient.open("127.0.0.1", PORT)
        await self.client.send({
            "type": "hello", "role": "slave", "deviceId": self.dev, "name": self.dev,
            "model": "sim", "torch": {"brightness": True, "maxLevel": 100},
        })
        asyncio.create_task(self._read())
        asyncio.create_task(self._beat())

    async def _beat(self) -> None:
        while True:
            try:
                await self.client.send({"type": "status", "fired": len(self.events), "pending": 0,
                                        "avgErrorMs": 0, "torchOk": True, "running": True,
                                        "rtt": 1.0, "clockReady": True})
            except Exception:
                return
            await asyncio.sleep(2.0)

    async def _read(self) -> None:
        while True:
            try:
                msg = await self.client.recv()
            except Exception:
                return
            if msg is None:
                return
            t = msg.get("type")
            if t == "plan":
                self.session = msg.get("session")
                self.mute = bool(msg.get("mute"))
                for ev in msg.get("events") or []:
                    if len(ev) >= 4:
                        self.events.append(ev)
            elif t == "ping":
                await self.client.send({"type": "pong", "id": msg.get("id"),
                                        "t0": msg.get("t0"), "t1": int(time.time() * 1000)})


async def master_cmd(m: WsClient, req: int, action: str, payload: dict | None = None) -> dict:
    await m.send({"type": "cmd", "reqId": req, "action": action, "payload": payload or {}})
    while True:
        msg = await asyncio.wait_for(m.recv(), 8.0)
        if msg is None:
            return {"ok": False, "error": "closed"}
        if msg.get("type") == "cmdResult" and msg.get("reqId") == req:
            return msg


async def main() -> None:
    hold = float(sys.argv[1]) if len(sys.argv) > 1 else 2.0
    tmp = tempfile.mkdtemp(prefix="ledsync_fx_")
    store = Store(os.path.join(tmp, "state.json"))
    cfg = store.load()
    server = LedServer(cfg, store, STATIC)
    srv = await asyncio.start_server(server.handle, "127.0.0.1", PORT, backlog=32, limit=1 << 16)
    tasks = [asyncio.create_task(server.planner.loop()),
             asyncio.create_task(server.housekeeping())]
    print(f"临时数据目录：{tmp}", flush=True)

    try:
        sim = Sim("T01")
        await sim.open()
        m = await WsClient.open("127.0.0.1", PORT)
        await m.send({"type": "hello", "role": "master", "name": "test"})
        while True:
            msg = await asyncio.wait_for(m.recv(), 8.0)
            if msg.get("type") == "welcome":
                break
        await asyncio.sleep(0.3)

        r = await master_cmd(m, 1, "matrix.set", {"rows": 5, "cols": 5, "layout": {}})
        check(r.get("ok"), "建 5×5 矩阵")
        r = await master_cmd(m, 2, "matrix.bind", {"row": 0, "col": 0, "deviceId": "T01"})
        check(r.get("ok"), "T01 绑到 (0,0)")
        r = await master_cmd(m, 3, "tempo.set", {"bpm": 146.2, "beatsPerBar": 4})
        check(r.get("ok"), "节拍 146.2 / 4 拍一小节")
        r = await master_cmd(m, 4, "flash.set", {"durationMs": 160, "level": 100, "preview": False})
        check(r.get("ok"), "闪光 160ms / 100")
        r = await master_cmd(m, 5, "transport.start")
        check(r.get("ok") and server.planner.running, "节拍跑起来了")

        print(f"\n[效果逐个跑 {hold:g} 秒]", flush=True)
        print(f"{'效果':<12}{'事件':>6}{'最小时长':>10}{'最大时长':>10}{'亮度档':>8}", flush=True)
        for i, spec in enumerate(fx.EFFECTS):
            eid = spec["id"]
            r = await master_cmd(m, 100 + i, "effect.set",
                                 {"type": eid, "params": fx.default_params(eid)})
            if not r.get("ok"):
                check(False, f"{eid} 切换失败：{r.get('error')}")
                continue
            sim.events.clear()
            await asyncio.sleep(hold)
            evs = sorted(sim.events, key=lambda e: e[1])
            now = time.time() * 1000
            durs = [e[2] for e in evs]
            levels = sorted({e[3] for e in evs})
            ids = [e[0] for e in evs]
            print(f"{eid:<12}{len(evs):>6}{min(durs) if durs else 0:>10}{max(durs) if durs else 0:>10}"
                  f"{len(levels):>8}", flush=True)
            check(bool(evs), f"{eid} 有事件")
            check(all(e[1] >= now - 1500 for e in evs), f"{eid} 事件时间在未来")
            check(all(8 <= d <= 2000 for d in durs), f"{eid} 时长在 8–2000ms")
            check(all(0 <= lv <= 100 for lv in levels), f"{eid} 亮度在 0–100")
            check(len(ids) == len(set(ids)), f"{eid} 事件 id 无重复")

        print("\n[预演]", flush=True)
        await master_cmd(m, 900, "flash.set", {"preview": True})
        await master_cmd(m, 901, "effect.set", {"type": "shot", "params": {}})
        await asyncio.sleep(0.8)
        sim.events.clear()
        await asyncio.sleep(hold)
        # 预演不是"不发事件"，而是照常排期、在计划里打 mute 标记，手机收到只走计数不点亮
        check(sim.mute is True, "计划带上 mute 标记")
        await master_cmd(m, 902, "flash.set", {"preview": False})
        await asyncio.sleep(0.8)
        check(sim.mute is False, "关掉预演后 mute 复位")

        await master_cmd(m, 999, "transport.stop")
        check(not server.planner.running, "节拍已停")
        await m.close()
        await sim.client.close()
    finally:
        for t in tasks:
            t.cancel()
        srv.close()
        await srv.wait_closed()

    print(f"\n===== {ok} 项通过 / {bad} 项失败 =====", flush=True)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    asyncio.run(main())