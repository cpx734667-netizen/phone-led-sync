#!/bin/bash
# 手机 LED 同步控制 · macOS 关闭器
# 找到占着 8765 的进程，确认是本服务端（main.py）才结束它。

PORT=${LEDSYNC_PORT:-8765}
say() { printf '%s\n' "$*"; }

clear 2>/dev/null || true
say "=============================================================="
say "  手机 LED 同步控制 · 关闭服务端"
say "=============================================================="
say ""

PID=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)
if [ -z "${PID:-}" ]; then
    say "  端口 $PORT 上没有服务在跑，不需要关。"
    say ""
    sleep 2
    exit 0
fi

CMD=$(ps -o command= -p "$PID" 2>/dev/null | head -n 1)
say "  端口 $PORT 被 PID $PID 占用："
say "      $CMD"
say ""

case "$CMD" in
    *main.py*) ;;
    *)
        say "  这不是本服务端，脚本不会动它。"
        say "  确认要结束的话自己执行：kill $PID"
        say ""
        read -n 1 -s -r -p "  按任意键关闭…"
        exit 1
        ;;
esac

say "  正在关闭…"
kill "$PID" 2>/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$PID" 2>/dev/null || break
    sleep 0.3
done
if kill -0 "$PID" 2>/dev/null; then
    say "  没有正常退出，强制结束。"
    kill -9 "$PID" 2>/dev/null
    sleep 0.5
fi

LEFT=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)
if [ -n "${LEFT:-}" ]; then
    say "  端口还是被 PID $LEFT 占着，可能不是刚才那个进程，再双击一次本文件试试。"
else
    say "  已关闭，端口 $PORT 已释放。"
fi
say ""
sleep 2
exit 0
