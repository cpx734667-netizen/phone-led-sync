"""熄屏稳定性测试：跑 70 秒节拍，每 15 秒打印一次手机上报的已闪次数。

配合手动熄屏使用：脚本开始后把手机屏幕关掉，看已闪次数是否还在增长。
用法：python tools/doze_test.py [设备编号] [秒数]
"""

import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from sim_slave import Master          # noqa: E402


def dev_find(state, dev):
    for d in state.get("devices", []):
        if d.get("id") == dev:
            return d
    return {}


async def main() -> None:
    dev = sys.argv[1] if len(sys.argv) > 1 else "P9FB0"
    total = int(sys.argv[2]) if len(sys.argv) > 2 else 70

    m = Master("127.0.0.1", 8765)
    await m.run()
    await asyncio.sleep(0.4)
    await m.cmd("matrix.resize", {"rows": 3, "cols": 3})
    await m.cmd("matrix.clear", {})
    await m.cmd("matrix.bind", {"row": 1, "col": 1, "deviceId": dev})
    await m.cmd("tempo.set", {"bpm": 120, "beatsPerBar": 4})
    await m.cmd("flash.set", {"durationMs": 80, "level": 100, "preview": False})
    await m.cmd("effect.set", {"type": "sequential", "params": {}})
    await m.cmd("transport.start", {})

    prev = None
    for i in range(0, total + 1, 15):
        if i:
            await asyncio.sleep(15)
        st = m.state or {}
        d = dev_find(st, dev)
        fired = d.get("fired") or 0
        delta = "" if prev is None else f"  (+{fired - prev})"
        print(f"t={i:>3}s  在线={d.get('online')}  已闪={fired}{delta}")
        prev = fired

    await m.cmd("transport.stop", {})
    print("测试结束")


if __name__ == "__main__":
    asyncio.run(main())