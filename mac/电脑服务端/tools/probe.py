"""看一眼服务端当前快照：设备状态 + 关键配置。用法：python tools/probe.py [设备编号]"""

import asyncio
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from sim_slave import Master          # noqa: E402


async def main() -> None:
    dev = sys.argv[1] if len(sys.argv) > 1 else "P9FB0"
    m = Master("127.0.0.1", 8765)
    await m.run()
    await asyncio.sleep(0.5)
    st = await m.cmd("preset.list", {}) if False else m.state
    st = m.state or {}
    d = next((x for x in st.get("devices", []) if x.get("id") == dev), {})
    keys = ("online", "fired", "pending", "muted", "dropped", "avgErrorMs", "rtt",
            "clockReady", "running", "brightness", "position")
    print("设备：" + str({k: d.get(k) for k in keys}))
    tr = st.get("transport", {})
    print(f"节拍：running={tr.get('running')} beat={tr.get('beat')} 拍长={tr.get('beatPeriodMs')}")
    print(f"预演：{st.get('flash', {}).get('preview')}  效果：{st.get('effect', {}).get('type')}")


if __name__ == "__main__":
    asyncio.run(main())