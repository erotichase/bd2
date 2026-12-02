#!/bin/bash
# 在启动器的暂存目录生成可独立移动的 Apple 芯片版转换工具。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# != 1 || ! -d "$1/Resources" || -e "$1/Helpers/MetalPrep" || -e "$1/Resources/MetalPrepRuntime" ]]; then
    echo "用法：$0 启动器暂存包的Contents目录" >&2
    exit 2
fi
contents=$1
dest="$contents/Helpers/MetalPrep"
python=${PYTHON:-"$root/.build/native-python/bin/python"}
tools="$root/.build/native-tools/bin"
vkd=${VKD3D_COMPILER:-"$tools/vkd3d-compiler"}
cross=${SPIRV_CROSS:-"$tools/spirv-cross"}
for binary in "$vkd" "$cross"; do
    xcrun lipo "$binary" -verify_arch arm64
done
if ! "$python" -c 'import PyInstaller, UnityPy, google.protobuf' >/dev/null 2>&1; then
    echo "请在项目构建环境安装 UnityPy 与 PyInstaller：uv pip install --python .build/native-python/bin/python UnityPy==1.25.4 pyinstaller==6.20.0 protobuf==6.33.6" >&2
    exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/bd2-metal-helper.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
"$python" -m PyInstaller --noconfirm --onedir --target-arch arm64 --log-level WARN \
    --name preprocess-shaders --contents-directory _runtime \
    --workpath "$work/work" --distpath "$work/dist" --specpath "$work" \
    --hidden-import google._upb._message --collect-data UnityPy --collect-data archspec --hidden-import fsspec.implementations.local \
    --add-data "$root/native/metal_shaders.py:." \
    "$root/native/preprocess_shaders.py"
payload="$work/dist/preprocess-shaders"
install -m 755 "$vkd" "$payload/vkd3d-compiler"
install -m 755 "$cross" "$payload/spirv-cross"
for name in preprocess-shaders vkd3d-compiler spirv-cross; do
    xcrun lipo "$payload/$name" -verify_arch arm64
    codesign --force --sign - --identifier "local.bd2.metalprep.$name" "$payload/$name"
    codesign --verify --strict "$payload/$name"
done
# Helpers 按嵌套代码签名。将 Python 的包元数据和共享库放入 Resources，由外层签名密封。
ditto "$payload/_runtime" "$contents/Resources/MetalPrepRuntime"
mkdir -p "$dest"
for name in preprocess-shaders vkd3d-compiler spirv-cross; do
    install -m 755 "$payload/$name" "$dest/$name"
done
ln -s ../../Resources/MetalPrepRuntime "$dest/_runtime"
