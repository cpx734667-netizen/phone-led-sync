#!/bin/bash
# 「关闭手机LED总控」图标：停止 8765 上的服务端。
# 注意：这段逻辑刻意不调用项目里的 关闭服务端.command——
# macOS 会拦下「App 直接执行受保护目录(文档/桌面)里的脚本」，返回 Operation not permitted。
# 只用到 lsof / ps / kill，谁都能跑。成功弹通知，异常才弹窗。
set -u

PORT="${LEDSYNC_PORT:-8765}"
BUNDLE="$(cd "$(dirname "$0")/.." && pwd)"
APP="$(dirname "$BUNDLE")"
PROJ="$(dirname "$APP")"

notify() { osascript -e "display notification \"$1\" with title \"手机LED总控\" sound name \"Glass\"" >/dev/null 2>&1; }
alert()  { osascript -e "display alert \"关闭手机LED总控\" message \"$1\" as critical" >/dev/null 2>&1; }

if [ "${LEDSYNC_DRY_RUN:-0}" = "1" ]; then
    exec > >(tee "${LEDSYNC_DRY_LOG:-/dev/null}")
    echo "PROJ=$PROJ"
    echo "PORT=$PORT"
    PID=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)
    echo "PID=${PID:-none}"
    exit 0
fi

PID=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)
if [ -z "${PID:-}" ]; then
    notify "端口 $PORT 没有服务在跑，不用关。"
    exit 0
fi

CMD=$(ps -o command= -p "$PID" 2>/dev/null | head -n 1)
case "$CMD" in
    *main.py*) ;;
    *)
        alert "端口 $PORT 被别的程序占用（PID $PID），不是本服务端，没有动它。
$CMD"
        exit 1
        ;;
esac

kill "$PID" 2>/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$PID" 2>/dev/null || break
    sleep 0.3
done
if kill -0 "$PID" 2>/dev/null; then
    kill -9 "$PID" 2>/dev/null
    sleep 0.5
fi

LEFT=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)
if [ -n "${LEFT:-}" ]; then
    alert "端口 $PORT 还被 PID $LEFT 占着，再点一次图标，或在终端执行 关闭服务端.command。"
    exit 1
fi

notify "服务端已停止，手机上的灯不会再亮。"
exit 0
