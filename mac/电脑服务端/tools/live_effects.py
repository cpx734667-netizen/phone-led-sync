"""真机巡检：把全部效果各跑 4 秒，输出手机实测的闪动次数与误差；再验一次预演。

用法：python tools/live_effects.py [设备编号] [每项秒数]
"""

import asyncio
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

from sim_slave import Master          # noqa: E402
from ledsync import effects as fx     # noqa: E402

# 直接用效果目录里的默认参数，避免脚本里的参数和 schema 对不上
EFFECTS = [(e["id"], fx.default_params(e["id"])) for e in fx.EFFECTS]


def dev_find(state, dev):
    for d in state.get("devices", []):
        if d.get("id") == dev:
            return d.copy()
    return {}


async def main() -> None:
    dev = sys.argv[1] if len(sys.argv) > 1 else "P9FB0"
    hold = float(sys.argv[2]) if len(sys.argv) > 2 else 4.0
    m = Master("127.0.0.1", 8765)
    await m.run()
    await asyncio.sleep(0.4)

    st = await m.cmd("matrix.resize", {"rows": 3, "cols": 3})
    await m.cmd("matrix.clear", {})
    # 一台真机放进 3x3 中心，其余格子空着（服务端会把未绑定位置算进几何）
    await m.cmd("matrix.bind", {"row": 1, "col": 1, "deviceId": dev})
    await m.cmd("tempo.set", {"bpm": 120, "beatsPerBar": 4})
    await m.cmd("flash.set", {"durationMs": 80, "level": 100, "preview": False})
    await m.cmd("transport.start", {})

    print(f"{'效果':<14}{'闪动':>8}{'平均误差':>10}")
    for eid, params in EFFECTS:
        st = await m.cmd("effect.set", {"type": eid, "params": params})
        await asyncio.sleep(1.0)                      # 等切换生效
        before = dev_find(st, dev).get("fired", 0)
        await asyncio.sleep(hold)
        st = await m.cmd("effect.set", {"type": eid, "params": params})
        d = dev_find(st, dev)
        print(f"{eid:<14}{d.get('fired', 0) - before:>8}{str(d.get('avgErrorMs')) + 'ms':>10}")

    # 预演：节拍照跑，灯不亮，muted 计数应持续增长
    await m.cmd("flash.set", {"preview": True})
    st = await m.cmd("effect.set", {"type": "sequential", "params": {}})
    await asyncio.sleep(1.0)
    before_muted = dev_find(st, dev).get("muted", 0)
    before_fired = dev_find(st, dev).get("fired", 0)
    await asyncio.sleep(4.0)
    st = await m.cmd("flash.set", {"preview": False})
    d = dev_find(st, dev)
    print(f"预演 4 秒：跳过 {d.get('muted', 0) - before_muted} 次，实际闪 {d.get('fired', 0) - before_fired} 次")

    await m.cmd("transport.stop", {})
    print("已完成巡检")


if __name__ == "__main__":
    asyncio.run(main())