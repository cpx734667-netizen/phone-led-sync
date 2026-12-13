"""真机联调：让在线手机按服务端时间表跑 6 秒顺序流水，并打印其实测数据。

用法：python tools/live_test.py [设备编号] [效果] [BPM]
默认：P9FB0 sequential 120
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
    return None


async def main() -> None:
    dev = sys.argv[1] if len(sys.argv) > 1 else "P9FB0"
    effect = sys.argv[2] if len(sys.argv) > 2 else "sequential"
    bpm = float(sys.argv[3]) if len(sys.argv) > 3 else 120.0

    m = Master("127.0.0.1", 8765)
    await m.run()
    await asyncio.sleep(0.4)

    st = await m.cmd("matrix.resize", {"rows": 2, "cols": 2})
    st = await m.cmd("matrix.clear", {})
    st = await m.cmd("matrix.bind", {"row": 0, "col": 0, "deviceId": dev})
    d = dev_find(st, dev)
    print(f"设备 {dev} 在线={d and d.get('online')} 亮度分级={d and d.get('brightness')}")

    await m.cmd("tempo.set", {"bpm": bpm, "beatsPerBar": 4})
    await m.cmd("flash.set", {"durationMs": 80, "level": 100, "preview": False})
    await m.cmd("effect.set", {"type": effect, "params": {}})

    print("单机定位闪 ...")
    await m.cmd("device.test", {"deviceId": dev, "durationMs": 250, "level": 100})
    await asyncio.sleep(1.0)

    print(f"启动节拍 {bpm:.0f}BPM / {effect} ...")
    st = await m.cmd("transport.start", {})
    await asyncio.sleep(6.0)
    st = await m.cmd("transport.start", {})       # 再拉一次最新快照
    tr = st.get("transport", {})
    d = dev_find(st, dev) or {}
    print(f"服务端节拍：running={tr.get('running')} beat={tr.get('beat')} 拍长={tr.get('beatPeriodMs')}ms")
    print(f"手机上报：  已闪={d.get('fired')} 待执行={d.get('pending')} "
          f"平均误差={d.get('avgErrorMs')}ms RTT={d.get('rtt')} 时钟就绪={d.get('clockReady')}")

    await m.cmd("transport.stop", {})
    await asyncio.sleep(0.8)
    st = await m.cmd("transport.start", {})
    d = dev_find(st, dev) or {}
    print(f"停止后：    已闪={d.get('fired')} 在线={d.get('online')}")

    total = d.get("fired") or 0
    print("结论：" + ("通过" if total >= 5 else "未达到预期闪动次数"))
    m.client.close()


if __name__ == "__main__":
    asyncio.run(main())