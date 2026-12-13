#!/bin/bash
# 生成「手机LED总控.app」和「关闭手机LED总控.app」两个可双击的 macOS 应用包。
# 应用包放在项目根目录里，靠相对位置找到 启动服务端.command；
# 桌面上的图标指向这里，所以整个文件夹搬走也不会失效。
#
# 用法：./tools/make_desktop_apps.sh

set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(dirname "$HERE")"
WORK="$PROJ/tools/app-builder"

if [ ! -f "$WORK/start_1024.png" ] || [ ! -f "$WORK/stop_1024.png" ]; then
    echo "缺少图标源文件，先生成图标：cd $WORK && python3 make_icons.py"
    exit 1
fi

cd "$WORK"
bash ./build_icns.sh

mkapp() {
    local name="$1" icon="$2" script="$3" bundle_id="$4"
    local app="$PROJ/$name.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$WORK/$icon" "$app/Contents/Resources/appicon.icns"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleExecutable</key><string>launch</string>
    <key>CFBundleIconFile</key><string>appicon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleSignature</key><string>????</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
PLIST
    cp "$WORK/$script" "$app/Contents/MacOS/launch"
    chmod 755 "$app/Contents/MacOS/launch"
    printf 'APPL????' > "$app/Contents/PkgInfo"
    echo "已生成：$app"
}

mkapp "手机LED总控" "appicon.icns" "launch_start.sh" "com.ledsync.master"
mkapp "关闭手机LED总控" "stopicon.icns" "launch_stop.sh" "com.ledsync.master.stop"

# 让 Finder 立刻刷新图标
touch "$PROJ/手机LED总控.app" "$PROJ/关闭手机LED总控.app"
echo
echo "桌面图标：把这两个 .app 拖到桌面即可；或者直接双击项目文件夹里的它们。"
