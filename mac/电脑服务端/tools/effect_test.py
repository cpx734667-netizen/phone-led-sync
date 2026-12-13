"""效果引擎自检：把 20 种效果在 5×5 矩阵上各跑 16 拍。

检查四件事：
1. 偏移都落在本拍（或本小节）之内，不能跨到下一个触发点；
2. 覆盖时长、亮度都在手机端合法区间（8–2000ms / 0–100）；
3. 同参数同拍号结果完全一致（可复现）；
4. 扫动类效果确实“在动”：要么一拍之内先后拉开，要么逐拍换位置。

    python tools/effect_test.py
"""

from __future__ import annotations

import os
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BASE)

from ledsync import effects as fx                       # noqa: E402

ROWS, COLS = 5, 5
PERIOD = 60_000.0 / 146.2
ok = 0
bad = 0


def check(cond: bool, text: str) -> None:
    global ok, bad
    if cond:
        ok += 1
    else:
        bad += 1
        print(f"  ✗ {text}")


def make_geo() -> fx.Geo:
    layout = {f"{r}-{c}": f"D{r}{c}" for r in range(ROWS) for c in range(COLS)}
    return fx.build_geo(ROWS, COLS, layout)


def sig(res: dict) -> str:
    return "|".join(f"{d}:{round(e.offset)}:{round(e.dur or 0)}:{e.level}" for d, e in sorted(res.items()))


def main() -> None:
    geo = make_geo()
    print(f"矩阵 {ROWS}×{COLS} · {len(geo.pos)} 台设备 · 一拍 {PERIOD:.1f}ms\n")
    # within：一拍之内靠偏移先后拉开的（同一拍画面固定，重复也没问题）
    # across：逐拍换位置的（每拍亮哪几台不同）
    within = {"sequential", "snake", "center", "wave", "ripple",
              "collide", "converge", "curtain", "stair"}
    across = {"alternate", "random", "hbar", "vbar", "fence",
              "checker", "zones", "comet", "burst", "shot"}
    for spec in fx.EFFECTS:
        eid = spec["id"]
        params = fx.default_params(eid)
        win = PERIOD * (4 if str(params.get("trigger")) == "bar" else 1)
        sigs = set()
        emits = 0
        worst_off = 0.0
        bad_dur = 0
        bad_lvl = 0
        for beat in range(16):
            res = fx.compute(eid, params, geo, beat, PERIOD, 4)
            res2 = fx.compute(eid, params, geo, beat, PERIOD, 4)
            if sig(res) != sig(res2):
                check(False, f"{eid} 同一拍两次结果不一致")
            if res:
                emits += 1
            sigs.add(sig(res))
            for d, ev in res.items():
                worst_off = max(worst_off, ev.offset)
                if ev.dur is not None and not (8.0 <= ev.dur <= 2000.0):
                    bad_dur += 1
                if ev.level is not None and not (0 <= ev.level <= 100):
                    bad_lvl += 1
        check(worst_off <= win * 0.96, f"{eid} 偏移越界：{worst_off:.0f}ms > {win:.0f}ms")
        check(bad_dur == 0, f"{eid} 有非法时长 {bad_dur} 个")
        check(bad_lvl == 0, f"{eid} 有非法亮度 {bad_lvl} 个")
        check(emits > 0, f"{eid} 16 拍里一次都没亮")
        first = fx.compute(eid, params, geo, 0, PERIOD, 4)
        spread = len({round(e.offset, 1) for e in first.values()})
        if eid in within:
            check(spread >= 3, f"{eid} 同一拍内的先后层次不够（{spread} 档）")
        if eid in across:
            check(len(sigs) >= 2, f"{eid} 每拍画面都一样，等于没扫")
        if eid in ("hbar", "vbar"):
            check(len(sigs) >= 4, f"{eid} 走了 {len(sigs)} 个位置，像是没走完")
        print(f"  {spec['name']:<6} 亮 {emits:>2}/16 拍 · 逐拍画面 {len(sigs):>2} 种 · "
              f"拍内层次 {spread:>2} 档 · 最大偏移 {worst_off:>5.0f}ms")

    print(f"\n结果：{ok} 项通过，{bad} 项失败")
    print(f"效果总数：{len(fx.EFFECTS)}")
    sys.exit(0 if bad == 0 else 1)


if __name__ == "__main__":
    main()