#!/bin/bash
# 用发行版 Unity、打包目录和本机已下载的公共热更新包验证同进程资源目录切换。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
probe=AddressablesUpdateProbe
metal_cache=0
output=
expected=
if [[ ${1:-} == --metal-cache ]]; then
    metal_cache=1
    shift
fi
if [[ ${1:-} == --effects ]]; then
    if [[ $# -lt 3 || ( $3 != baseline && $3 != fixed ) ]]; then
        echo "用法：$0 --effects 取证目录 baseline|fixed [BD2Game.app [目录 JSON [公共缓存]]]" >&2
        exit 2
    fi
    probe=EffectMaterialProbe
    mkdir -p "$2"
    output=$(cd "$2" && pwd -P)
    expected=$3
    shift 3
fi
if [[ $# -gt 3 ]]; then
    echo "用法：$0 [BD2Game.app [catalog_alpha.json [公共缓存目录]]]" >&2
    exit 2
fi
source_app=${1:-"$root/dist/BD2Game.app"}
catalog=${2:-"$HOME/Library/Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json"}
cache=${3:-"$HOME/Library/Caches/local.bd2.game"}
python="$root/.build/native-python/bin/python"
for input in "$source_app/Contents/MacOS/UnityPlayer" "$catalog" "$cache" "$python"; do
    if [[ ! -e "$input" ]]; then
        echo "缺少回归输入：$input" >&2
        exit 2
    fi
done
cache=$(cd "$cache" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/bd2-update.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)
app="$work/UpdateProbe.app"
data="$app/Contents/Resources/Data"
managed="$data/Managed"
mkdir "$work/home" "$work/tmp"
cp -cR "$source_app" "$app" || ditto "$source_app" "$app"
cp "$catalog" "$work/catalog_alpha.json"

version=$(dotnet --version)
sdk=$(dotnet --list-sdks | awk -v v="$version" '$1 == v {sub(/^.*\[/, ""); sub(/\]$/, ""); print}')
references=()
dlls=(mscorlib System System.Core netstandard UnityEngine.CoreModule UnityEngine.AssetBundleModule
      UnityEngine.JSONSerializeModule Unity.ResourceManager Unity.Addressables)
if [[ $probe == EffectMaterialProbe ]]; then
    dlls+=(UnityEngine.ImageConversionModule UnityEngine.ParticleSystemModule)
fi
for dll in "${dlls[@]}"; do
    references+=("-reference:$managed/$dll.dll")
done
dotnet "$sdk/$version/Roslyn/bincore/csc.dll" -nologo -noconfig -nostdlib+ -target:library \
    -optimize+ -deterministic+ "${references[@]}" "-out:$managed/$probe.dll" \
    "$root/Tests/NativePort/$probe.cs"
"$python" - "$app" "$probe" "$metal_cache" <<'PY'
import json, plistlib, shutil, sys
from pathlib import Path
import UnityPy

contents = Path(sys.argv[1]) / "Contents"
data = contents / "Resources/Data"
if any(obj.type.name in {"GameObject", "MonoBehaviour"} for obj in UnityPy.load(str(data / "level1")).objects):
    raise ValueError("当前版本的 level1 不是空场景")
for suffix in ("", ".resS"):
    shutil.copyfile(data / ("level1" + suffix), data / ("level0" + suffix))

settings = UnityPy.load(str(data / "globalgamemanagers"))
player, = (obj for obj in settings.objects if obj.type.name == "PlayerSettings")
tree = player.read_typetree()
tree["preloadedAssets"] = []
player.save_typetree(tree)
(data / "globalgamemanagers").write_bytes(settings.file.save())

dll = sys.argv[2]
manifest = data / "ScriptingAssemblies.json"
entries = json.loads(manifest.read_bytes())
entries["types"].append(entries["types"][entries["names"].index("Assembly-CSharp.dll")])
entries["names"].append(dll + ".dll")
manifest.write_text(json.dumps(entries), encoding="utf-8")
hook = dict(assemblyName=dll, nameSpace="", className=dll, methodName="Run", loadTypes=0, isUnityClass=False)
(data / "RuntimeInitializeOnLoads.json").write_text(json.dumps({"root": [hook]}), encoding="utf-8")
info = contents / "Info.plist"
plist = plistlib.loads(info.read_bytes())
plist["CFBundleIdentifier"] = "local.bd2.offline-update-probe"
info.write_bytes(plistlib.dumps(plist))
if sys.argv[3] == "1":
    # 将真正的 Metal 包转移到隔离主目录，检验运行时叠加索引而非应用内的副本。
    bundled = data / "StreamingAssets/bd2-metal"
    work = contents.parents[1]
    cache = work / "home/Library/Application Support/BD2Starter/MetalCache" / plist["CFBundleVersion"]
    generation = cache / "test-generation"
    generation.mkdir(parents=True)
    (cache / "current").symlink_to(generation.name)
    records = [line for line in (bundled / "bundles.tsv").read_text().splitlines() if line.startswith("cached\t")]
    assert records, "缺少随包的已转换资源，无法建立外部来源对照"
    for line in records:
        _, key, digest, *_ = line.split("\t")
        name = key + "-" + digest + ".bundle"
        (bundled / name).rename(generation / name)
    _, key, digest, native, crc, size = records[0].split("\t")
    missing, broken = "0" * 32, "1" * 32
    records += ["invalid", "\t".join(("cached", missing, digest, native, crc, size)),
                "\t".join(("cached", broken, digest, native, crc, "1"))]
    (generation / (broken + "-" + digest + ".bundle")).write_bytes(b"!")
    (generation / "bundles.tsv").write_text("\n".join(records) + "\n")
    (work / "overlay-fixture").write_text("\n".join([str(generation), key, digest, missing, broken]))
PY
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"

# Player 只可读公共缓存中按哈希定位的包内容，临时目录承接偏好、日志和各项写入。
cat > "$work/probe.sb" <<'PROFILE'
(version 1)
(allow default)
(deny network-outbound network-inbound network-bind)
(deny file-read* file-write* (subpath (param "REAL_LIBRARY")))
(deny file-write* (subpath (param "CACHE")))
(allow file-read* (require-all (subpath (param "CACHE")) (regex #"/[0-9a-f]+/[0-9a-f]+/__data$")))
PROFILE
"$python" - "$work" "$cache" "$output" "$expected" <<'PY'
import json, os, subprocess, sys
from pathlib import Path

work, cache = map(Path, sys.argv[1:3])
output = Path(sys.argv[3]) if sys.argv[3] else work
report, log, console = output / "result.json", work / "Player.log", work / "console.log"
env = dict(os.environ, HOME=str(work / "home"), CFFIXED_USER_HOME=str(work / "home"),
           TMPDIR=str(work / "tmp") + "/", BD2_PUBLIC_CACHE=str(cache),
           BD2_EFFECT_OUTPUT=str(output), BD2_EFFECT_EXPECT=sys.argv[4],
           BD2_UPDATED_CATALOG=str(work / "catalog_alpha.json"), BD2_PROBE_RESULT=str(report))
if (work / "overlay-fixture").exists():
    env["BD2_OVERLAY_FIXTURE"] = str(work / "overlay-fixture")
sandbox = ["/usr/bin/sandbox-exec", "-D", f"REAL_LIBRARY={Path.home() / 'Library'}", "-D", f"CACHE={cache}",
           "-f", str(work / "probe.sb")]
if sys.argv[4]:
    # 本机回环端口同样受限。EPERM 可区别沙盒拒绝与端口无人监听。
    check = "import errno, socket, sys; sys.exit(socket.socket().connect_ex(('127.0.0.1', 9)) != errno.EPERM)"
    subprocess.run([*sandbox, "/usr/bin/python3", "-c", check], env=env, cwd=work, check=True)
report.unlink(missing_ok=True)
cmd = [*sandbox, str(work / "UpdateProbe.app/Contents/MacOS/UnityPlayer"),
       "-batchmode", "-force-metal", "-logFile", str(log)]
try:
    with console.open("wb") as stream:
        player = subprocess.run(cmd, env=env, cwd=work, timeout=150, stdout=stream, stderr=stream)
except subprocess.TimeoutExpired:
    player = None
if report.is_file():
    print(json.dumps(json.loads(report.read_bytes()), ensure_ascii=False, indent=2))
else:
    for diagnostic in (console, log):
        if diagnostic.is_file():
            print(diagnostic.read_text(errors="replace")[-3500:], file=sys.stderr)
    sys.exit("Unity 未生成验证结果")
sys.exit(player.returncode if player is not None else 1)
PY
