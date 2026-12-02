#!/bin/bash
# 用法：bash scripts/check-native-performance.sh 游戏.app 新目录 [foreground|states|minimized|fullscreen|rates|thermal|thermal-visible]
# 原包不变；采样结果为输出目录内的 summary.json、frames.tsv 与 camera.txt。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source_app=${1:?请传入原生游戏 .app 路径}
output=${2:?请传入新的采样目录}
mkdir "$output"
output=$(cd "$output" && pwd)
app="$output/TitleBench.app"
cp -cR "$source_app" "$app" || ditto "$source_app" "$app"
data="$app/Contents/Resources/Data"
managed="$data/Managed"
version=$(dotnet --version)
sdk=$(dotnet --list-sdks | awk -v v="$version" '$1 == v {sub(/^.*\[/, ""); sub(/\]$/, ""); print}')
refs=()
for n in mscorlib System System.Core netstandard UnityEngine.CoreModule UnityEngine.UIModule UnityEngine.UI Unity.RenderPipelines.Universal.Runtime Unity.RenderPipelines.Core.Runtime; do refs+=("-reference:$managed/$n.dll"); done
dotnet "$sdk/$version/Roslyn/bincore/csc.dll" -nologo -noconfig -nostdlib+ -target:library -optimize+ -deterministic+ "${refs[@]}" "-out:$managed/TitleFrameProbe.dll" "$root/Tests/NativePerformance/TitleFrameProbe.cs" "$root/Tests/NativePerformance/GameRateChecks.cs"
python3 - "$data" <<'PY'
import json,sys
from pathlib import Path
data = Path(sys.argv[1])
manifest = data / 'ScriptingAssemblies.json'
entries = json.loads(manifest.read_bytes())
base = entries['names'].index('Assembly-CSharp.dll')
entries['types'].append(entries['types'][base])
entries['names'].append('TitleFrameProbe.dll')
manifest.write_text(json.dumps(entries))
hooks = data / 'RuntimeInitializeOnLoads.json'
entries = json.loads(hooks.read_bytes())
entries['root'].append(dict(assemblyName='TitleFrameProbe', nameSpace='', className='TitleFrameProbe',
                            methodName='Install', loadTypes=0, isUnityClass=False))
hooks.write_text(json.dumps(entries))
PY
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun clang -fobjc-arc -framework AppKit -framework CoreGraphics -framework ApplicationServices "$root/Tests/NativePerformance/WindowState.m" -o "$output/window-state"
exec python3 "$root/Tests/NativePerformance/measure.py" "$output" "${3:-foreground}"
