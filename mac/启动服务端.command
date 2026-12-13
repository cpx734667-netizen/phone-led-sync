#!/bin/bash
# 手机 LED 同步控制 · macOS 启动器
# 双击运行：检查环境 → 起 Python 服务端 → 自动打开主控面板。
# 关掉这个终端窗口（或按 Ctrl+C）就是停服务。

set -u
PORT=${LEDSYNC_PORT:-8765}
APP_DIR="$(cd "$(dirname "$0")" && pwd)"
SERVER_DIR="$APP_DIR/电脑服务端"

say() { printf '%s\n' "$*"; }
bar() { say "=============================================================="; }

cd "$SERVER_DIR" 2>/dev/null || {
    say ""
    say "  找不到「电脑服务端」目录。"
    say "  请把本脚本和「电脑服务端」文件夹放在同一层，一起整个移动。"
    say ""
    read -n 1 -s -r -p "  按任意键关闭…"
    exit 1
}

clear 2>/dev/null || true
bar
say "  手机 LED 同步控制 · 服务端（macOS 版）"
bar
say ""

# ---------------- 1. 找 Python 3.10+ ----------------
pick_python() {
    local c
    for c in "$@"; do
        [ -n "$c" ] || continue
        case "$c" in
            */*) [ -x "$c" ] || continue ;;
            *) command -v "$c" >/dev/null 2>&1 || continue ;;
        esac
        if "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
            printf '%s' "$c"
            return 0
        fi
    done
    return 1
}

PY=$(pick_python python3.13 python3.12 python3.11 python3.10 python3 \
    /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3)

if [ -z "${PY:-}" ]; then
    say "  没找到 Python 3.10 或更新的版本。"
    say ""
    say "  macOS 自带的 /usr/bin/python3 只有 3.9，跑不了这个服务端。"
    say "  去官网装一个就行（装完再双击本文件）："
    say "      https://www.python.org/downloads/macos/"
    say ""
    osascript -e 'display dialog "需要先安装 Python 3.10 或更新版本。\n\n点「打开下载页」去官网下载安装包，装完再双击启动脚本。" buttons {"取消","打开下载页"} default button "打开下载页" with title "手机 LED 同步控制"' >/dev/null 2>&1 \
        && open "https://www.python.org/downloads/macos/" >/dev/null 2>&1
    say "  按任意键关闭…"
    read -n 1 -s -r
    exit 1
fi

PY_VER=$("$PY" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])')
say "  Python     $PY ($PY_VER)"

# ---------------- 2. 端口已被占用？ ----------------
OLD_PID=$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t 2>/dev/null | head -n 1)

if [ -n "${OLD_PID:-}" ]; then
    OLD_CMD=$(ps -o command= -p "$OLD_PID" 2>/dev/null | head -n 1)
    say ""
    say "  端口 $PORT 已经有程序在监听（PID $OLD_PID）："
    say "      $OLD_CMD"
    say ""
    say "  [Y] 关掉它，重新起一份（刚改过代码、想看到新行为时用）"
    say "  [N] 不动它，只打开主控面板（默认）"
    say ""
    ANS=""
    read -t 10 -r -p "  请选择（10 秒不选按 N）：" ANS
    echo
    case "$ANS" in
        [Yy]*)
            case "$OLD_CMD" in
                *main.py*)
                    say "  正在关闭旧服务端（PID $OLD_PID）…"
                    kill "$OLD_PID" 2>/dev/null
                    for _ in 1 2 3 4 5 6 7 8 9 10; do
                        kill -0 "$OLD_PID" 2>/dev/null || break
                        sleep 0.3
                    done
                    if kill -0 "$OLD_PID" 2>/dev/null; then
                        say "  它没退出，强制结束。"
                        kill -9 "$OLD_PID" 2>/dev/null
                        sleep 0.5
                    fi
                    if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN -t >/dev/null 2>&1; then
                        say ""
                        say "  端口 $PORT 还被占着，服务端没能启动。"
                        say "  看看是谁：lsof -nP -iTCP:$PORT -sTCP:LISTEN"
                        say ""
                        read -n 1 -s -r -p "  按任意键关闭…"
                        exit 1
                    fi
                    ;;
                *)
                    say ""
                    say "  占着 $PORT 的不是本服务端，脚本不会动它。"
                    say "  确认要结束后台程序的话，自己执行：kill $OLD_PID"
                    say "  或者换个端口启动：LEDSYNC_PORT=8775 再双击本脚本"
                    say ""
                    read -n 1 -s -r -p "  按任意键关闭…"
                    exit 1
                    ;;
            esac
            ;;
        *)
            say "  只打开面板：http://127.0.0.1:$PORT/"
            if [ "${LEDSYNC_NO_BROWSER:-0}" != "1" ]; then
                open "http://127.0.0.1:$PORT/" >/dev/null 2>&1
            fi
            sleep 1
            exit 0
            ;;
    esac
fi

# ---------------- 3. 起服务 ----------------
say ""
say "  正在启动服务端，2 秒后自动打开主控面板…"
say "  演出期间请保持这个窗口开着；关掉窗口 = 停服务。"
say ""

if [ "${LEDSYNC_NO_BROWSER:-0}" != "1" ]; then
    ( sleep 2; open "http://127.0.0.1:$PORT/" >/dev/null 2>&1 ) &
fi

# caffeinate 阻止 Mac 休眠：它一睡，手机全掉线。Ctrl+C 结束时会一起退出。
if command -v caffeinate >/dev/null 2>&1; then
    CAFF="caffeinate -is"
else
    CAFF=""
fi

trap 'say ""; say "  收到中断，正在停止服务端…"' INT TERM
# shellcheck disable=SC2086
$CAFF "$PY" main.py --port "$PORT"
RC=$?
trap - INT TERM

say ""
if [ "$RC" -eq 0 ] || [ "$RC" -eq 130 ] || [ "$RC" -eq 143 ]; then
    say "  服务端已停止。要重新开演，再双击本文件即可。"
else
    say "  服务端异常退出（退出码 $RC）。上面若有红字或报错，照着提示处理；"
    say "  也可以把窗口里的内容截图发出来。"
fi
say "  停止不干净时（端口还占着），双击「关闭服务端.command」。"
say ""
read -n 1 -s -r -p "  按任意键关闭这个窗口…"
exit 0
