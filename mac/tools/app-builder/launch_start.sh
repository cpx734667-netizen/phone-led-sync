#!/bin/bash
# 「手机LED总控」图标 → 用终端打开启动脚本。
# 这个脚本在 .app/Contents/MacOS/launch，靠相对位置找到项目根目录：
#   launch → MacOS → Contents → 手机LED总控.app → 项目根目录
set -u

BUNDLE="$(cd "$(dirname "$0")/.." && pwd)"     # …/手机LED总控.app/Contents
APP="$(dirname "$BUNDLE")"                      # …/手机LED总控.app
PROJ="$(dirname "$APP")"                        # 项目根目录
LAUNCHER="$PROJ/启动服务端.command"

if [ "${LEDSYNC_DRY_RUN:-0}" = "1" ]; then
    exec > >(tee "${LEDSYNC_DRY_LOG:-/dev/null}")
    echo "PROJ=$PROJ"
    echo "LAUNCHER=$LAUNCHER"
    [ -f "$LAUNCHER" ] && echo "found=1" || echo "found=0"
    exit 0
fi

if [ ! -f "$LAUNCHER" ]; then
    # 也有可能是 macOS 隐私保护不让本 App stat「文档/桌面」里的文件，
    # 这种情况终端能跑，先让终端试一次，真没有才报错。
    if open -a Terminal "$LAUNCHER" >/dev/null 2>&1; then
        exit 0
    fi
    osascript -e 'display alert "找不到「启动服务端.command」" message "请把「手机LED总控」图标和「手机LED同步控制-Mac版」文件夹放在一起（图标本来就在文件夹里），不要单独把图标拖走。" as critical' >/dev/null 2>&1
    exit 1
fi

# 权限丢了（用微信/网盘传过）自己补上
[ -x "$LAUNCHER" ] || chmod +x "$LAUNCHER" 2>/dev/null

open -a Terminal "$LAUNCHER"
