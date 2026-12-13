"""主控指令自测：把网页面板会发的每条指令都跑一遍，校验服务端行为。

用法：python tools/selftest.py [--port 8765]
"""

from __future__ import annotations

import argparse
import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from sim_slave import Master, Slave  # noqa: E402

PASS, FAIL = [], []


def check(name, cond, detail=""):
    (PASS if cond else FAIL).append(name)
    print(f"  {'✓' if cond else '✗'} {name} {detail if not cond else ''}")


async def main(port: int):
    host = "127.0.0.1"
    slave = Slave(1, host, port)
    st = asyncio.create_task(slave.run())
    await asyncio.sleep(0.8)

    m = Master(host, port)
    await m.run()
    await asyncio.sleep(0.3)

    print("\n[矩阵]")
    s = await m.cmd("matrix.set", {"rows": 4, "cols": 6, "layout": {}})
    check("设置 4×6", s["matrix"]["rows"] == 4 and s["matrix"]["cols"] == 6)

    s = await m.cmd("matrix.bind", {"deviceId": "P01", "row": 0, "col": 0})
    check("绑定 P01 → 1-1", s["matrix"]["layout"].get("0-0") == "P01")

    s = await m.cmd("matrix.bind", {"deviceId": "P99", "row": 0, "col": 0})
    check("顶掉落位设备", s["matrix"]["layout"].get("0-0") == "P99" and "P01" not in s["matrix"]["layout"].values())

    s = await m.cmd("matrix.bind", {"deviceId": "P01", "row": 1, "col": 2})
    s = await m.cmd("matrix.bind", {"deviceId": "P02", "row": 3, "col": 5})
    s = await m.cmd("matrix.swap", {"a": "P01", "b": "P02"})
    check("调换位置", s["matrix"]["layout"].get("1-2") == "P02" and s["matrix"]["layout"].get("3-5") == "P01")

    s = await m.cmd("matrix.resize", {"rows": 2, "cols": 2})
    check("缩小矩阵丢弃越界绑定", "3-5" not in s["matrix"]["layout"] and s["matrix"]["rows"] == 2, str(s["matrix"]))

    s = await m.cmd("matrix.set", {"rows": 2, "cols": 3, "layout": {}})
    s = await m.cmd("matrix.autofill")
    check("自动填充在线设备", s["matrix"]["layout"].get("0-0") == "P01", str(s["matrix"]["layout"]))

    s = await m.cmd("matrix.unbind", {"deviceId": "P01"})
    check("解绑单台", "0-0" not in s["matrix"]["layout"])

    s = await m.cmd("matrix.set", {"rows": 4, "cols": 4, "layout": {"0-0": "P01", "1-1": "P02"}})
    s = await m.cmd("matrix.clear")
    check("清空矩阵", s["matrix"]["layout"] == {})

    print("\n[节拍]")
    s = await m.cmd("tempo.set", {"bpm": 300, "beatsPerBar": 3})
    check("BPM 上界夹紧", s["tempo"]["bpm"] == 240, str(s["tempo"]))
    s = await m.cmd("tempo.set", {"bpm": 128, "beatsPerBar": 4, "offsetMs": -35})
    check("设置 BPM/拍号/偏移", s["tempo"]["bpm"] == 128 and s["tempo"]["beatsPerBar"] == 4 and s["tempo"]["offsetMs"] == -35)

    print("\n[闪光]")
    s = await m.cmd("flash.set", {"level": 150, "durationMs": 9999})
    check("亮度/时长夹紧", s["flash"]["level"] == 100 and s["flash"]["durationMs"] == 1000, str(s["flash"]))
    s = await m.cmd("flash.set", {"durationMs": 90, "level": 80,
                                  "downbeat": {"enabled": True, "level": 100, "durationMs": 150}})
    check("重拍独立参数", s["flash"]["downbeat"]["enabled"] and s["flash"]["downbeat"]["durationMs"] == 150)

    print("\n[效果]")
    s = await m.cmd("effect.set", {"type": "wave"})
    check("切到波浪并给默认参数", s["effect"]["type"] == "wave" and "speed" in s["effect"]["params"], str(s["effect"]))
    s = await m.cmd("effect.set", {"params": {"speed": 999, "direction": "up"}})
    check("参数越界夹紧/非法回落", s["effect"]["params"]["speed"] == 20 and s["effect"]["params"]["direction"] == "lr",
          str(s["effect"]["params"]))
    s = await m.cmd("effect.set", {"type": "random", "params": {"seed": 42}})
    check("随机效果设种子", s["effect"]["params"]["seed"] == 42)
    s = await m.cmd("seed.set", {"seed": 1234})
    check("全局种子", s["seed"] == 1234)

    print("\n[矩阵门禁]")
    from ledsync import effects as fx                       # noqa: E402
    g = fx.build_geo(2, 2, {"0-0": "A"}, ["B", "C"])
    ev = fx.compute("sync", {"everyBeats": 1}, g, 0, 500.0, 4)
    check("没绑进矩阵的设备不参与效果", set(ev) == {"A"}, str(sorted(ev)))
    g2 = fx.build_geo(2, 2, {}, ["A", "B"])
    check("矩阵空着时谁都不亮", fx.compute("sync", {}, g2, 0, 500.0, 4) == {})

    print("\n[预设]")
    s = await m.cmd("preset.save", {"name": "测试预设"})
    check("保存预设", any(p["name"] == "测试预设" for p in s["presets"]))
    await m.cmd("tempo.set", {"bpm": 90})
    await m.cmd("matrix.resize", {"rows": 4, "cols": 6})     # 现场临时改了矩阵
    s = await m.cmd("preset.load", {"name": "测试预设"})
    check("加载预设还原 BPM", s["tempo"]["bpm"] == 128, str(s["tempo"]["bpm"]))
    check("加载预设不动矩阵", s["matrix"]["cols"] == 6, str(s["matrix"]))
    s = await m.cmd("preset.delete", {"name": "测试预设"})
    check("删除预设", not any(p["name"] == "测试预设" for p in s["presets"]))

    print("\n[传输]")
    s = await m.cmd("transport.start")
    check("开始节拍", s["transport"]["running"])
    await asyncio.sleep(1.4)
    s = await m.cmd("flash.set", {"preview": True})
    check("预演模式开关", s["flash"]["preview"] is True)
    s = await m.cmd("transport.stop")
    check("停止节拍", not s["transport"]["running"])

    print("\n[设备]")
    err = None
    try:
        await m.cmd("device.test", {"deviceId": "NOT-EXIST"})
    except RuntimeError as e:
        err = str(e)
    check("离线设备测试报错", err is not None and "不在线" in err, str(err))
    await asyncio.sleep(0.2)

    print("\n[掉线检测]")
    st.cancel()
    await slave.close()
    await asyncio.sleep(9.5)
    s = m.state
    dev = next((d for d in s["devices"] if d["id"] == "P01"), None)
    check("超时后标记离线", dev is not None and not dev["online"], str(dev))

    for t in (st,):
        t.cancel()
    await m.client.close()

    print(f"\n通过 {len(PASS)} 项，失败 {len(FAIL)} 项")
    if FAIL:
        print("失败项：" + "、".join(FAIL))
        sys.exit(1)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8765)
    args = ap.parse_args()
    asyncio.run(main(args.port))