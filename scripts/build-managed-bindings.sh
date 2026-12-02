#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
version=$(dotnet --version)
sdk=$(dotnet --list-sdks | awk -v v="$version" '$1 == v {sub(/^.*\[/, ""); sub(/\]$/, ""); print}')
managed=$1
refs=()
for name in mscorlib System System.Core netstandard UnityEngine.CoreModule UnityEngine.AssetBundleModule Unity.ResourceManager Vuplex.WebView; do
    refs+=("-reference:$managed/$name.dll")
done
dotnet "$sdk/$version/Roslyn/bincore/csc.dll" -nologo -noconfig -nostdlib+ -target:library \
    -optimize+ -deterministic+ "${refs[@]}" "-out:$2/BD2MacOS.dll" "$root/native/BD2WebKit.cs" "$root/native/BD2LocalBundles.cs" "$root/native/BD2FramePacing.cs"
