#!/bin/bash
# 用同版本 Unity 的 Apple 芯片播放器验证 PC 客户端数据的原生兼容性。
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "用法：$0 <Unity 2022.3.62f2 的 MacStandaloneSupport 目录> [已解包的 Game 目录]" >&2
    exit 2
fi
support_dir=$1
game_dir=${2:-"$HOME/Library/Application Support/BD2Starter/Game"}
player="$support_dir/Variations/macos_arm64_player_nondevelopment_mono/UnityPlayer.app"
menu="$support_dir/Source/Player/MacPlayer/MacPlayerEntryPoint/Resources/MainMenu.nib"
for item in "$player/Contents/Frameworks/UnityPlayer.dylib" "$menu" "$support_dir/MonoBleedingEdge/etc" \
            "$game_dir/BrownDust II_Data/globalgamemanagers" "$game_dir/launcher.settings"; do
    if [[ ! -e "$item" ]]; then
        echo "缺少 $item" >&2
        exit 1
    fi
done

run_dir=$(mktemp -d "${TMPDIR:-/tmp}/bd2-native.XXXXXXXX")
app="$run_dir/BD2NativeProbe.app"
contents="$app/Contents"
ditto "$player" "$app"
ditto "$game_dir/BrownDust II_Data" "$contents/Resources/Data"
ditto "$support_dir/MonoBleedingEdge" "$contents/MonoBleedingEdge"
ditto "$menu" "$contents/Resources/MainMenu.nib"
cp "$game_dir/launcher.settings" "$contents/MacOS/launcher.settings"
cp "$game_dir/launcher.settings" "$contents/Resources/launcher.settings"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>UnityPlayer</string>
<key>CFBundleIdentifier</key><string>local.bd2.native-scene-check</string>
<key>CFBundleName</key><string>BD2 Native Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>MacOSX</string></array>
<key>CFBundleDevelopmentRegion</key><string>English</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>PlayerApplication</string>
<key>NSMainNibFile</key><string>MainMenu</string>
</dict></plist>
PLIST
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun lipo -verify_arch arm64 "$contents/MacOS/UnityPlayer"
mkdir "$run_dir/user"
printf '%s\n' "$app"
