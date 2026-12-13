#!/bin/bash
# 由 1024 源图生成 .icns（appicon.icns / stopicon.icns）
set -eu
cd "$(dirname "$0")"
build() {
    local name="$1" src="$2"
    rm -rf "$name.iconset"
    mkdir -p "$name.iconset"
    for s in 16 32 128 256 512; do
        sips -z "$s" "$s" "$src" --out "$name.iconset/icon_${s}x${s}.png" >/dev/null
        sips -z $((s * 2)) $((s * 2)) "$src" --out "$name.iconset/icon_${s}x${s}@2x.png" >/dev/null
    done
    cp "$src" "$name.iconset/icon_512x512@2x.png"
    iconutil -c icns "$name.iconset" -o "$name.icns"
}
build appicon start_1024.png
build stopicon stop_1024.png
