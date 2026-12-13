#!/bin/bash
# 构建 iOS 从机 App：模拟器版（本地测试）+ 真机版（打成 ipa）。
#
#   ./build.sh            # 两个都编
#   ./build.sh sim        # 只编模拟器版
#   ./build.sh ipa        # 只编真机版并打 ipa
#
# 说明：这台机器没有开发者证书，所以 ipa 是「未签名」的，
# 用 Sideloadly / AltStore 之类工具用自己的 Apple ID 重签安装。
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
DEV_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export DEVELOPER_DIR="$DEV_DIR"
IOS_SDK="$DEV_DIR/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
SIM_SDK="$DEV_DIR/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
TARGET_IOS="15.0"
APP_NAME="LedSlave"
APP_VERSION="1.1.1"
BUNDLE="LedSlave.app"
OUT="$ROOT/build"

WHAT="${1:-all}"

if [ ! -d "$IOS_SDK" ]; then
    echo "找不到 iOS SDK：$IOS_SDK"
    exit 1
fi

mkdir -p "$OUT/icons"
python3 tools/make_icons.py

sources=(Sources/*.swift)

# ---------- 模拟器版 ----------
if [ "$WHAT" = "all" ] || [ "$WHAT" = "sim" ]; then
    echo "== 编译模拟器版 =="
    rm -rf "$OUT/sim"
    mkdir -p "$OUT/sim/$BUNDLE"
    swiftc \
        -sdk "$SIM_SDK" \
        -target "arm64-apple-ios${TARGET_IOS}-simulator" \
        -swift-version 5 \
        -O -num-threads 8 \
        -module-name "$APP_NAME" \
        -o "$OUT/sim/$BUNDLE/$APP_NAME" \
        "${sources[@]}"
    cp Resources/Info.plist "$OUT/sim/$BUNDLE/Info.plist"
    plutil -insert CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$OUT/sim/$BUNDLE/Info.plist"
    plutil -insert DTPlatformName -string iphonesimulator "$OUT/sim/$BUNDLE/Info.plist"
    cp "$OUT/icons/Icon60x60@2x.png" "$OUT/icons/Icon60x60@3x.png" "$OUT/sim/$BUNDLE/"
    printf 'APPL????' > "$OUT/sim/$BUNDLE/PkgInfo"
    codesign --force --sign - "$OUT/sim/$BUNDLE" >/dev/null 2>&1 || true
    echo "模拟器包：$OUT/sim/$BUNDLE"
fi

# ---------- 真机版 + ipa ----------
if [ "$WHAT" = "all" ] || [ "$WHAT" = "ipa" ]; then
    echo "== 编译真机版 =="
    rm -rf "$OUT/device" "$OUT/Payload"
    mkdir -p "$OUT/device/$BUNDLE" "$OUT/Payload"
    swiftc \
        -sdk "$IOS_SDK" \
        -target "arm64-apple-ios${TARGET_IOS}" \
        -swift-version 5 \
        -O -num-threads 8 \
        -module-name "$APP_NAME" \
        -Xlinker -rpath -Xlinker "@executable_path/Frameworks" \
        -o "$OUT/device/$BUNDLE/$APP_NAME" \
        "${sources[@]}"
    cp Resources/Info.plist "$OUT/device/$BUNDLE/Info.plist"
    plutil -insert CFBundleSupportedPlatforms -json '["iPhoneOS"]' "$OUT/device/$BUNDLE/Info.plist"
    plutil -insert DTPlatformName -string iphoneos "$OUT/device/$BUNDLE/Info.plist"
    plutil -insert DTSDKName -string iphoneos27.2 "$OUT/device/$BUNDLE/Info.plist"
    cp "$OUT/icons/Icon60x60@2x.png" "$OUT/icons/Icon60x60@3x.png" "$OUT/device/$BUNDLE/"
    printf 'APPL????' > "$OUT/device/$BUNDLE/PkgInfo"

    # ad-hoc 签名：本地自用 / 给重签工具用都行
    codesign --force --sign - "$OUT/device/$BUNDLE" >/dev/null 2>&1 || true

    cp -R "$OUT/device/$BUNDLE" "$OUT/Payload/"
    rm -rf "$OUT/闪灯从机-iOS-v${APP_VERSION}.ipa"
    (cd "$OUT" && zip -qry "闪灯从机-iOS-v${APP_VERSION}.ipa" Payload)
    echo "ipa：$OUT/闪灯从机-iOS-v${APP_VERSION}.ipa"
    ls -lh "$OUT/闪灯从机-iOS-v${APP_VERSION}.ipa"
fi
