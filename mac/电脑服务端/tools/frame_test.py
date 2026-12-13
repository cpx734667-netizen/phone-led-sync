"""帧序列功能集成测试（不影响现场数据）。

做法：把 LedServer 起在 127.0.0.1 的临时端口上，data 目录用系统临时目录，
然后用 sim_slave 的 WebSocket 客户端扮演一台从机 + 一个主控，完整走一遍
「建包 → 画帧 → 存剧本 → 播放 → 暂停 → 恢复 → 停止」，检查下发事件。

    python tools/frame_test.py
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
import tempfile
import time

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BASE)
sys.path.insert(0, os.path.join(BASE, "tools"))

from ledsync.app import LedServer                       # noqa: E402
from ledsync.model import Store                         # noqa: E402
from sim_slave import WsClient                          # noqa: E402

STATIC = os.path.join(BASE, "static")
PORT = 8799
ok = 0
bad = 0


def check(cond: bool, text: str) -> None:
    global ok, bad
    if cond:
        ok += 1
        print(f"  ✓ {text}")
    else:
        bad += 1
        print(f"  ✗ {text}")


class Sim:
    """一台模拟从机：只收集 plan 事件。"""

    def __init__(self, dev: str) -> None:
        self.dev = dev
        self.client: WsClient | None = None
        self.events: list[list] = []
        self.plans = 0
        self.cutover = 0
        self.session = None
        self._task = None

    async def open(self) -> None:
        self.client = await WsClient.open("127.0.0.1", PORT)
        await self.client.send({
            "type": "hello", "role": "slave", "deviceId": self.dev, "name": self.dev,
            "model": "sim", "torch": {"brightness": True, "maxLevel": 100},
        })
        self._task = asyncio.create_task(self._read())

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
                self.plans += 1
                if msg.get("session") != self.session:
                    self.session = msg.get("session")
                    self.cutover = msg.get("cutover") or 0
                for ev in msg.get("events") or []:
                    if len(ev) >= 4:
                        self.events.append(ev)
            elif t == "ping":
                await self.client.send({"type": "pong", "id": msg.get("id"),
                                        "t0": msg.get("t0"), "t1": int(time.time() * 1000)})


async def master_cmd(m: WsClient, req: int, action: str, payload: dict | None = None) -> dict:
    await m.send({"type": "cmd", "reqId": req, "action": action, "payload": payload or {}})
    while True:
        msg = await m.recv()
        if msg is None:
            return {"ok": False, "error": "closed"}
        if msg.get("type") == "cmdResult" and msg.get("reqId") == req:
            return msg


def grade(cells) -> str:
    return "".join(str(min(9, (v or 0) // 12)) for v in cells)


async def main() -> None:
    tmp = tempfile.mkdtemp(prefix="ledsync_test_")
    store = Store(os.path.join(tmp, "state.json"))
    cfg = store.load()
    server = LedServer(cfg, store, STATIC)
    srv = await asyncio.start_server(server.handle, "127.0.0.1", PORT, backlog=32, limit=1 << 16)
    tasks = [asyncio.create_task(server.planner.loop()),
             asyncio.create_task(server.housekeeping())]
    print(f"测试数据目录：{tmp}")

    sim = Sim("T01")
    m = await WsClient.open("127.0.0.1", PORT)
    try:
        await sim.open()
        await m.send({"type": "hello", "role": "master", "name": "test"})
        while True:
            msg = await m.recv()
            if msg.get("type") == "welcome":
                break
        await asyncio.sleep(0.2)

        print("\n[1] 矩阵与模式")
        r = await master_cmd(m, 1, "matrix.resize", {"rows": 1, "cols": 1})
        check(r.get("ok"), "矩阵改为 1×1")
        r = await master_cmd(m, 2, "matrix.bind", {"row": 0, "col": 0, "deviceId": "T01"})
        check(r.get("ok"), "T01 绑到 (0,0)")
        st = (await master_cmd(m, 3, "mode.set", {"mode": "frame"}))
        check(st.get("ok"), "切到帧序列模式")
        check(server.cfg.mode == "frame" and server.planner.mode == "frame", "服务端模式已切换")

        print("\n[2] 图案包与帧")
        r = await master_cmd(m, 4, "pack.new", {"name": "测试包"})
        pid = (r.get("data") or {}).get("id")
        check(bool(pid), f"新建图案包 {pid}")
        dark = [0] * 30
        full = [100] * 30
        r = await master_cmd(m, 5, "frame.draw", {"name": "黑", "cells": dark})
        f1 = (r.get("data") or {}).get("id")
        r = await master_cmd(m, 6, "frame.draw", {"name": "全亮", "cells": full})
        f2 = (r.get("data") or {}).get("id")
        check(bool(f1 and f2), f"两帧保存成功 {f1}/{f2}")
        check(len(server.cfg.frames_of()) == 2, "图案包里 2 帧")
        check(os.path.exists(store.frame_path), "frames.json 已落盘")

        print("\n[3] 剧本与播放")
        steps = [{"frame": f1, "ms": 0}, {"frame": f2, "ms": 600},
                 {"frame": f2, "ms": 400}, {"frame": f1, "ms": 0}]
        r = await master_cmd(m, 7, "seq.save", {"name": "亮起再落", "steps": steps})
        sid = (r.get("data") or {}).get("id")
        check(bool(sid), f"剧本保存 {sid}")
        check(os.path.exists(store.seq_path), "sequences.json 已落盘")
        r = await master_cmd(m, 8, "seq.load", {"id": sid})
        got = (r.get("data") or {}).get("steps") or []
        check(len(got) == 4, "seq.load 回读到 4 段")

        r = await master_cmd(m, 9, "frame.play", {"id": sid})
        check(r.get("ok"), "开始播放")
        await asyncio.sleep(1.2)

        sim.events.sort(key=lambda e: e[1])
        evs = sim.events
        check(len(evs) > 3, f"收到 {len(evs)} 条事件")
        ids = [e[0] for e in evs]
        check(len(ids) == len(set(ids)), "事件 id 无重复（幂等）")
        cut = server.planner.player.cut if server.planner.player else sim.cutover
        check(all(e[1] >= sim.cutover - 5 for e in evs), "所有事件都在 cutover 之后")
        levels = [e[3] for e in evs]
        first_on = next((i for i, l in enumerate(levels) if l > 0), None)
        check(first_on is not None, "有非零亮度事件")
        if first_on is not None:
            seg = levels[first_on: first_on + 12]
            check(seg == sorted(seg), f"渐变段亮度单调上升 {seg[:6]}…")
        step_durs = [e[2] for e in evs if 0 < e[3] < 100]
        check(all(8 <= d <= 2000 for d in step_durs), "步长事件时长在手机端合法区间")
        uniq = sorted({d for d in step_durs})
        check(len(uniq) <= 3, f"步长种类不多（{uniq}），事件量可控")
        last_dark = [e for e in evs if e[3] == 0 and e[2] <= 50]
        check(bool(last_dark), "末尾有关灯事件")

        print("\n[4] 暂停 / 继续 / 停止")
        sim.events.clear()
        before_sess = server.planner.player.session_id
        r = await master_cmd(m, 10, "frame.pause")
        check(r.get("ok") and server.planner.player.paused, "已暂停")
        await asyncio.sleep(0.8)
        holds = [e for e in sim.events if ".hold." in e[0]]
        check(bool(holds), f"暂停期间续发冻结 {len(holds)} 条")
        if holds:
            lv = {e[3] for e in holds}
            check(len(lv) == 1, f"冻结亮度恒定 {lv}")
            ts = sorted(e[1] for e in holds)
            check(all(ts[i + 1] - ts[i] <= 520 for i in range(len(ts) - 1)), "冻结事件首尾相接不漏光")
        pause_sess = server.planner.player.session_id
        await asyncio.sleep(1.4)
        check(server.planner.running, "暂停超过剧本总时长也不会自动结束")
        check(server.planner.player.session_id == pause_sess
              and pause_sess != before_sess, "暂停换了会话号（手机据此清掉未来事件）")
        r = await master_cmd(m, 11, "frame.resume")
        check(r.get("ok") and not server.planner.player.paused, "已恢复")
        await asyncio.sleep(0.5)
        r = await master_cmd(m, 12, "frame.stop")
        check(r.get("ok") and not server.planner.running, "已停止")

        print("\n[5] 模式互斥")
        r = await master_cmd(m, 13, "transport.start")
        check(not r.get("ok"), "帧序列模式下拒绝「开始节拍」")
        r = await master_cmd(m, 14, "mode.set", {"mode": "beat"})
        check(r.get("ok") and server.cfg.mode == "beat", "切回节拍模式")
        r = await master_cmd(m, 15, "transport.start")
        check(r.get("ok") and server.planner.running, "节拍能正常开起来")
        await asyncio.sleep(0.6)
        r = await master_cmd(m, 16, "mode.set", {"mode": "frame"})
        check(r.get("ok") and not server.planner.running, "切回帧模式时节拍被停掉")

        print("\n[6] 窄矩阵采样与事件量")
        server.cfg.put_frame("", "对角线", [100 if (i // 5 == i % 5) else 0 for i in range(30)])
        st2 = [{"frame": "f3", "ms": 3000}]
        r = await master_cmd(m, 17, "matrix.resize", {"rows": 5, "cols": 5})
        check(r.get("ok"), "矩阵改成 5×5")
        await master_cmd(m, 21, "matrix.bind", {"row": 0, "col": 0, "deviceId": "T01"})
        r = await master_cmd(m, 18, "seq.save", {"name": "长渐变", "steps": st2})
        sid2 = (r.get("data") or {}).get("id")
        sim.events.clear()
        await master_cmd(m, 19, "frame.play", {"id": sid2})
        await asyncio.sleep(1.0)
        check(len(sim.events) < 400, f"3 秒渐变共 {len(sim.events)} 条事件（未爆炸）")
        check(len(sim.events) > 80, "3 秒渐变被细分成了连续事件")
        check(server.planner.player.level_at("T01", server.planner.player.t0 + 3000) == 100,
              "5×5 采样取到了对角帧的 100")
        await master_cmd(m, 20, "frame.stop")
    finally:
        await sim.client.close()
        await m.close()
        for t in tasks:
            t.cancel()
        srv.close()
        await srv.wait_closed()
        store.save(cfg)

    print(f"\n结果：{ok} 项通过，{bad} 项失败")
    sys.exit(0 if bad == 0 else 1)


if __name__ == "__main__":
    asyncio.run(main())