#!/bin/bash
# 用法：bash scripts/check-native-performance.sh 游戏.app 新目录 [foreground|states|minimized|fullscreen|rates|thermal|thermal-visible] [启动宽x高]
# 原包不变；采样结果为输出目录内的 summary.json、frames.tsv 与 camera.txt。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source_app=${1:?请传入原生游戏 .app 路径}
output=${2:?请传入新的采样目录}
mkdir "$output"
output=$(cd "$output" && pwd)
app="$output/TitleBench.app"
cp -cR "$source_app" "$app" || ditto "$source_app" "$app"
plutil -replace CFBundleIdentifier -string local.bd2.offline-performance-probe "$app/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "BD2 离线性能测试" "$app/Contents/Info.plist"
data="$app/Contents/Resources/Data"
managed="$data/Managed"
"$root/scripts/compile-managed.sh" "$managed" "$managed/TitleFrameProbe.dll" \
    UnityEngine.UIModule UnityEngine.UI Unity.RenderPipelines.Universal.Runtime Unity.RenderPipelines.Core.Runtime -- \
    "$root/Tests/NativePerformance/TitleFrameProbe.cs" "$root/Tests/NativePerformance/GameRateChecks.cs"
python3 "$root/native/assembly_manifest.py" "$data" TitleFrameProbe Install
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun clang -fobjc-arc -framework AppKit -framework CoreGraphics -framework ApplicationServices "$root/Tests/NativePerformance/WindowState.m" -o "$output/window-state"
exec python3 "$root/Tests/NativePerformance/measure.py" "$output" "${3:-foreground}" "${4:-}"
