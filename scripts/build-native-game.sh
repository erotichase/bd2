#!/bin/bash
# 从独立 PC 渠道的游戏数据构建 Apple 芯片版。运行时不需要构建工具。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tools_dir="$root/.build/native-tools"
unity=${UNITY_CONTENTS:-"$tools_dir/unity"}
if [[ ! -d "$unity" ]]; then
    unity=/Applications/Unity/Hub/Editor/2022.3.62f2/Unity.app/Contents
fi
source_game=${1:-"$HOME/Library/Application Support/BD2Starter/Game"}
target_build=$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$root/native/Info.plist")
if [[ $# == 0 ]]; then
    receipt="$source_game/.bd2-receipt.json"
    installed_build=
    if [[ -f "$receipt" ]]; then installed_build=$(/usr/bin/plutil -extract version raw -o - "$receipt"); fi
    if [[ ! -f "$source_game/BrownDust II_Data/globalgamemanagers" || ( -n "$installed_build" && "$installed_build" != "$target_build" ) ]]; then
        cache="$root/.build/pc-source/$target_build"
        xcrun swift run --package-path "$root" BD2BuildSource "$target_build" "$cache"
        source_game="$cache/Game"
    fi
fi
data="$source_game/BrownDust II_Data"
support=${MAC_STANDALONE_SUPPORT:-"$unity/PlaybackEngines/MacStandaloneSupport"}
profile="$unity/MonoBleedingEdge/lib/mono/unityjit-macos"
player="$support/Variations/macos_arm64_player_nondevelopment_mono/UnityPlayer.app"
menu="$support/Source/Player/MacPlayer/MacPlayerEntryPoint/Resources/MainMenu.nib"
plugins=${NATIVE_PLUGINS_DIR:-"$tools_dir/plugins"}
python=${PYTHON:-"$root/.build/native-python/bin/python"}
vkd=${VKD3D_COMPILER:-"$tools_dir/bin/vkd3d-compiler"}
cross=${SPIRV_CROSS:-"$tools_dir/bin/spirv-cross"}
for item in "$player/Contents/MacOS/UnityPlayer" "$menu" "$profile/mscorlib.dll" \
        "$plugins/libfmod.dylib" "$plugins/libfmodstudio.dylib" "$plugins/FirebaseCppApp-13_2_0.bundle" \
        "$source_game/launcher.settings" "$data/globalgamemanagers" "$python" "$vkd" "$cross"; do
    if [[ ! -e "$item" ]]; then echo "缺少构建输入 $item" >&2; exit 1; fi
done
receipt="$source_game/.bd2-receipt.json"
if [[ -f "$receipt" ]]; then
    source_build=$(/usr/bin/plutil -extract version raw -o - "$receipt")
    if [[ "$source_build" != "$target_build" ]]; then
        echo "已下载的 PC 构建 $source_build 与本次 Mac 适配的 $target_build 不符。" >&2
        exit 1
    fi
fi
if [[ "$(shasum -a 256 "$data/globalgamemanagers" | cut -d' ' -f1)" != 059ada3001aaabdd985541be380fb27db4c081c428e6d5724b3f56f212e804b3 ]]; then
    echo "此构建脚本针对独立 PC 版本 $target_build。当前输入的游戏设置与该版本不符。" >&2
    exit 1
fi
release_dir=${BD2_OUTPUT_DIR:-"$root/dist"}
mkdir -p "$release_dir"
stage=$(mktemp -d "$release_dir/.bd2-game.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/BD2Game.app"
contents="$app/Contents"
ditto "$player" "$app"
mkdir -p "$contents/Resources/Data" "$contents/Plugins"
/usr/bin/rsync -a --exclude='/Plugins/' "$data/" "$contents/Resources/Data/"
ditto "$support/MonoBleedingEdge" "$contents/MonoBleedingEdge"
ditto "$menu" "$contents/Resources/MainMenu.nib"
cp "$source_game/launcher.settings" "$contents/Resources/"
cp "$source_game/launcher.settings" "$contents/MacOS/"
cp "$root/Resources/AppIcon.icns" "$contents/Resources/"
cp "$root/native/Info.plist" "$contents/Info.plist"
for dll in "$contents/Resources/Data/Managed/"*.dll; do
    name=$(basename "$dll")
    if [[ -f "$profile/$name" ]]; then cp "$profile/$name" "$dll"
    elif [[ -f "$profile/Facades/$name" ]]; then cp "$profile/Facades/$name" "$dll"; fi
done
for library in libfmod.dylib libfmodstudio.dylib; do
    lipo "$plugins/$library" -thin arm64 -output "$contents/Plugins/$library"
done
install_name_tool -change @rpath/libfmod.dylib @loader_path/libfmod.dylib "$contents/Plugins/libfmodstudio.dylib"
lipo "$plugins/FirebaseCppApp-13_2_0.bundle" -thin arm64 -output "$contents/Plugins/libFirebaseCppApp-13_2_0.dylib"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -fobjc-arc -dynamiclib -install_name @rpath/libBD2Platform.dylib -framework AppKit -framework CoreGraphics \
    "$root/native/BD2Platform.m" "$root/native/BD2Presentation.m" -o "$contents/Plugins/libBD2Platform.dylib"
clang -O2 -arch arm64 -mmacosx-version-min=13.0 -fobjc-arc -dynamiclib -install_name @rpath/libBD2WebKit.dylib -framework AppKit -framework WebKit \
    "$root/native/BD2WebKit.m" -o "$contents/Plugins/libBD2WebKit.dylib"
clang++ -O2 -std=c++17 -arch arm64 -mmacosx-version-min=13.0 -fobjc-arc -framework AppKit -framework Security -framework WebKit \
    "$root/native/BD2ResetLogin.mm" -o "$contents/MacOS/BD2ResetLogin"
codesign --force --sign - "$contents/MacOS/BD2ResetLogin"
"$root/scripts/build-managed-bindings.sh" "$data/Managed" "$contents/Resources/Data/Managed"
dotnet run --project "$root/native/Retarget/Retarget.csproj" -c Release -- \
    "$data/Managed" "$contents/Resources/Data/Managed"
"$python" "$root/native/metal_shaders.py" "$data" "$contents/Resources/Data" --startup \
    --vkd "$vkd" --cross "$cross" --cache "$root/.build/bd2-metal"
"$python" "$root/native/prepare_data.py" "$data" "$contents/Resources/Data" --vkd "$vkd" --cross "$cross" \
    --shader-cache "$root/.build/bd2-metal" --download-cache "${BD2_DOWNLOAD_CACHE:-$HOME/Library/Caches/local.bd2.game}" \
    --update-catalog "${BD2_UPDATE_CATALOG:-$HOME/Library/Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json}"
for lib in "$contents/Plugins/"*.dylib; do codesign --force --sign - "$lib"; done
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
for bin in "$contents/MacOS/UnityPlayer" "$contents/Frameworks/UnityPlayer.dylib"; do lipo -verify_arch arm64 "$bin"; done
# 同卷原子交换。构建或签名失败时，旧的可运行版本仍在原处。
"$python" - "$app" "$release_dir/BD2Game.app" <<'PY'
import ctypes, os, sys
src, dst = sys.argv[1:]
if os.path.exists(dst):
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(src), os.fsencode(dst), 2) != 0:
        err = ctypes.get_errno()
        raise OSError(err, os.strerror(err), dst)
else:
    os.rename(src, dst)
print(dst)
PY
