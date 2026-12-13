"""真机验证「矩阵门禁」：绑进格子的手机跟着闪，解绑后一拍都不闪。

用法：python tools/gate_test.py [设备编号]
"""
import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sim_slave import Master  # noqa: E402


def fired(st, dev):
    for d in st.get("devices", []):
        if d.get("id") == dev:
            return d.get("fired") or 0
    return 0


async def run(m, secs):
    await m.cmd("transport.start", {})
    await asyncio.sleep(secs)
    st = await m.cmd("transport.stop", {})
    await asyncio.sleep(0.6)
    st = await m.cmd("transport.stop", {})
    return st


async def main() -> None:
    dev = sys.argv[1] if len(sys.argv) > 1 else "P9FB0"
    m = Master("127.0.0.1", 8765)
    await m.run()
    await asyncio.sleep(0.5)

    await m.cmd("effect.set", {"type": "sync", "params": {"everyBeats": 1}})
    await m.cmd("flash.set", {"durationMs": 80, "level": 100, "preview": False})

    # 1) 绑定在格子里
    await m.cmd("matrix.set", {"rows": 4, "cols": 4, "layout": {"0-0": dev}})
    st = await m.cmd("matrix.set", {"rows": 4, "cols": 4, "layout": {"0-0": dev}})
    a0 = fired(st, dev)
    st = await run(m, 4.0)
    a1 = fired(st, dev)
    print(f"绑定后 4 秒：fired {a0} -> {a1}（+{a1 - a0}）")

    # 2) 解绑
    st = await m.cmd("matrix.set", {"rows": 4, "cols": 4, "layout": {}})
    b0 = fired(st, dev)
    st = await run(m, 4.0)
    b1 = fired(st, dev)
    print(f"解绑后 4 秒：fired {b0} -> {b1}（+{b1 - b0}）")

    # 3) 复原到用户的 4×4 布局
    await m.cmd("matrix.set", {"rows": 4, "cols": 4,
                               "layout": {"1-1": "P0000", "1-2": dev}})
    print("结论：" + ("通过（绑定时闪，解绑后不闪）" if (a1 - a0) >= 3 and (b1 - b0) == 0 else "未达预期"))
    await m.client.close()


if __name__ == "__main__":
    asyncio.run(main())
