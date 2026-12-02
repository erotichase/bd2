#!/bin/bash
# 维护者在本机发布原生游戏。无参数时构建新候选，也可传入已有的签名 .app。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
if [[ $# -gt 1 || ${1:-} == --help || ${1:-} == -h ]]; then
    echo "用法：$0 [已构建的游戏.app]"
    echo "默认发布到 ~/Library/Application Support/BD2Starter/MacUpdates，可用 BD2_MAC_UPDATES_DIR 指定目录。"
    [[ $# -le 1 ]] && exit 0 || exit 2
fi
python=${PYTHON:-"$root/.build/native-python/bin/python"}
if [[ ! -x $python ]]; then echo "缺少构建环境的 Python，请用 PYTHON 指定已安装 UnityPy 的解释器。" >&2; exit 1; fi
exec "$python" -u - "$root" "$@" <<'PY'
import base64
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
import time

root = Path(sys.argv[1])
sys.path.insert(0, str(root / "native"))
from prepare_data import BundleChecksum, EndianBinaryReader, LOCAL, ROW, UnityPy

library = Path.home() / "Library"
updates = Path(os.environ.get("BD2_MAC_UPDATES_DIR", library / "Application Support/BD2Starter/MacUpdates")).resolve()
current = updates / "current"


def release_info(app):
    if subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures", app]).returncode:
        raise ValueError(f"应用签名校验失败：{app}")
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier"), info.get("CFBundleExecutable"), info.get("CFBundlePackageType")) != (
            "local.bd2.game", "UnityPlayer", "APPL"):
        raise ValueError("应用标识、入口或包类型与原生游戏不符")
    for binary in [contents / "MacOS/UnityPlayer", contents / "Frameworks/UnityPlayer.dylib",
                   *contents.glob("Plugins/*.dylib"), *contents.glob("Frameworks/lib*.dylib")]:
        subprocess.run(["/usr/bin/lipo", "-verify_arch", "arm64", binary], check=True)
    result = subprocess.run(["/usr/bin/codesign", "-d", "--arch", "arm64", "-vvv", app],
                            capture_output=True, text=True, check=True)
    signature = dict(line.split("=", 1) for line in result.stderr.splitlines() if "=" in line)
    digest = signature.get("CDHash", "").lower()
    if signature.get("Identifier") != "local.bd2.game" or not re.fullmatch(r"[0-9a-f]{40}", digest):
        raise ValueError("未取得原生游戏外层 arm64 签名的 CDHash")
    build, version = info.get("CFBundleVersion"), info.get("CFBundleShortVersionString")
    revision = info.get("BD2PortRevision", 1)
    if not isinstance(build, str) or not re.fullmatch(r"[0-9]{1,32}", build) or int(build) == 0:
        raise ValueError("CFBundleVersion 必须为 1 至 32 位数字组成的正整数")
    if not isinstance(version, str) or not re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", version):
        raise ValueError("CFBundleShortVersionString 必须为数字版本号")
    if type(revision) is not int or not 1 <= revision <= sys.maxsize:
        raise ValueError("BD2PortRevision 必须为正整数")
    return dict(pcBuild=build, gameVersion=version, portRevision=revision, cdHash=digest)


def check_resources(app, release):
    data = app / "Contents/Resources/Data"
    settings = next(obj for obj in UnityPy.load(str(data / "globalgamemanagers")).objects if obj.type.name == "PlayerSettings")
    player = settings.read_typetree()
    if player["productName"] != "BrownDust II" or player["bundleVersion"] != release["gameVersion"]:
        raise ValueError("Unity 游戏名称或游戏版本与候选应用不符")
    for probe in ("TitleFrameProbe.dll", "AddressablesUpdateProbe.dll", "EffectMaterialProbe.dll"):
        if (data / "Managed" / probe).exists():
            raise ValueError(f"候选应用含有测试程序集 {probe}")

    assets = data / "StreamingAssets"
    local, cached = {}, set()
    for line in (assets / "bd2-metal/bundles.tsv").read_text(encoding="utf-8").splitlines():
        kind, name, source_hash, native_hash, crc, size = line.split("\t")
        if kind == "local" and Path(name).name == name:
            path = assets / "aa" / name
            local[name] = (source_hash, native_hash)
        elif kind == "cached" and re.fullmatch(r"[0-9a-f]{32}", name) and re.fullmatch(r"[0-9a-f]{32}", source_hash):
            path = assets / "bd2-metal" / f"{name}-{source_hash}.bundle"
            cached.add((name, source_hash))
        else:
            raise ValueError("无法识别应用内 Metal 资源索引的条目")
        raw = path.read_bytes()
        if (len(raw) != int(size) or hashlib.sha256(raw).hexdigest()[:32] != native_hash
                or BundleChecksum(EndianBinaryReader(raw), None).crc != int(crc)):
            raise ValueError(f"资源大小、内容哈希或解压 CRC32 不符：{path.name}")
    if not any(name.endswith("_unitybuiltinshaders.bundle") for name in local):
        raise ValueError("随包 Metal 资源缺少内置着色器条目")
    print(f"已验证 {len(local)} 个随包资源和 {len(cached)} 个热更新 Metal 副本。")
    return local, cached


def has_update_fixture(catalog_file, cache, local, cached):
    # 只检查 UIBlur 所需的依赖，目录里其他游戏版本或尚未下载的无关包不参与发布判断。
    if not catalog_file.is_file() or not cache.is_dir():
        return False
    catalog = json.loads(catalog_file.read_bytes())
    ids = catalog["m_InternalIds"]
    if "UIBlur.mat" not in ids:
        return False
    entries = base64.b64decode(catalog["m_EntryDataString"])
    buckets = base64.b64decode(catalog["m_BucketDataString"])
    options = base64.b64decode(catalog["m_ExtraDataString"])
    material = ids.index("UIBlur.mat")
    dep = next(row[2] for row in ROW.iter_unpack(entries[4:]) if row[0] == material)
    offset = 4
    for index in range(struct.unpack_from("<i", buckets)[0]):
        _, count = struct.unpack_from("<2i", buckets, offset)
        offset += 8
        if index == dep:
            break
        offset += count * 4
    else:
        return False
    for row in struct.unpack_from(f"<{count}i", buckets, offset):
        location, _, _, _, start, _, _ = ROW.unpack_from(entries, 4 + row * ROW.size)
        name = ids[location].replace("\\", "/")
        at = start + 1
        for _ in range(2):
            at += 1 + options[at]
        length, = struct.unpack_from("<I", options, at)
        item = json.loads(options[at + 4:at + 4 + length].decode("utf-16-le"))
        key, version = item["m_BundleName"], item["m_Hash"]
        if name.startswith(LOCAL + "/"):
            versions = local.get(name.removeprefix(LOCAL + "/"))
            if versions and version not in versions:
                return False
        else:
            if not all(re.fullmatch(r"[0-9a-f]{32}", v) for v in (key, version)) or not (cache / key / version / "__data").is_file():
                return False
            if any(name == key for name, _ in cached) and (key, version) not in cached:
                return False
    return True


def check_title(app):
    # 用原签名启动候选，所有日志和临时用户数据都在独立目录。
    with tempfile.TemporaryDirectory(prefix="bd2-release-title-", dir="/private/tmp") as tmp:
        work = Path(tmp)
        home, scratch, log = work / "home", work / "tmp", work / "Player.log"
        home.mkdir()
        scratch.mkdir()
        profile = """(version 1)
(allow default)
(deny network-outbound network-inbound network-bind)
(deny file-read* (subpath (param "REAL_LIBRARY")))
(allow file-read* (subpath (param "APP")))
(deny file-write* (subpath (param "REAL_LIBRARY")) (subpath (param "APP")))
"""
        cmd = ["/usr/bin/sandbox-exec", "-D", f"REAL_LIBRARY={library.resolve()}", "-D", f"APP={app}",
               "-p", profile, str(app / "Contents/MacOS/UnityPlayer"), "-batchmode", "-force-metal", "-logFile", str(log)]
        env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(scratch) + "/")
        markers = ("Graphics API: Metal", "IntroUI::OnEnable", "IntroUI::SetVersionText", "LoadLocalBGMBank , Wait end")
        sandbox = ctypes.CDLL("/usr/lib/libsandbox.1.dylib")
        with (work / "console.log").open("wb") as console:
            game = subprocess.Popen(cmd, cwd=app / "Contents/MacOS", env=env, stdin=subprocess.DEVNULL,
                                    stdout=console, stderr=console)
            try:
                deadline = time.monotonic() + 90
                while game.poll() is None and time.monotonic() < deadline:
                    output = log.read_text(errors="replace") if log.is_file() else ""
                    if all(marker in output for marker in markers):
                        for operation in (b"network-outbound", b"network-inbound", b"network-bind"):
                            if sandbox.sandbox_check(game.pid, operation, 0) != 1:
                                raise ValueError("系统未确认标题进程处于断网沙盒")
                        print("断网标题已加载 Metal、原版 IntroUI、版本文本与本地标题音库。")
                        return
                    time.sleep(0.25)
                missing = [marker for marker in markers if not log.exists() or marker not in log.read_text(errors="replace")]
                console.flush()
                detail = (work / "console.log").read_text(errors="replace")[-500:]
                raise ValueError(f"断网标题未通过。缺少 {'、'.join(missing)}。{detail}")
            finally:
                if game.poll() is None:
                    game.terminate()
                    try:
                        game.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        game.kill()
                        game.wait()


def publish():
    source = Path(sys.argv[2]).resolve(strict=True) if len(sys.argv) == 3 else None
    if source and (source.suffix != ".app" or not source.is_dir() or updates.is_relative_to(source)):
        raise ValueError("请传入 .app 目录，并将发布目录设在候选应用之外")
    updates.mkdir(parents=True, exist_ok=True)
    lock = os.open(updates, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(prefix=".publish-", dir=updates) as temp:
            stage = Path(temp) / "release"
            stage.mkdir()
            app = stage / "BD2Game.app"
            if source:
                subprocess.run(["/usr/bin/ditto", source, app], check=True)
            else:
                subprocess.run([root / "scripts/build-native-game.sh"], check=True,
                               env=dict(os.environ, BD2_OUTPUT_DIR=str(stage)))
            release = release_info(app)
            if os.path.lexists(current):
                previous = release_info(current / "BD2Game.app")
                saved = json.loads((current / "release.json").read_bytes())
                if saved != previous or type(saved["portRevision"]) is not int:
                    raise ValueError("当前发布清单与签名包不符，请核对本机发布目录")
                old_order = int(previous["pcBuild"]), previous["portRevision"]
                new_order = int(release["pcBuild"]), release["portRevision"]
                if new_order < old_order:
                    raise ValueError("候选的 PC 构建或移植修订号低于当前发布")
                if new_order == old_order:
                    if release != previous:
                        raise ValueError("相同 PC 构建及移植修订号已有不同内容，请递增 BD2PortRevision 后重新构建")
                    print(f"此原生构建已发布：{current}")
                    return
            local, cached = check_resources(app, release)
            check_title(app)
            catalog = Path(os.environ.get("BD2_UPDATE_CATALOG", library / "Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json"))
            cache = Path(os.environ.get("BD2_DOWNLOAD_CACHE", library / "Caches/local.bd2.game"))
            try:
                matched = has_update_fixture(catalog, cache, local, cached)
            except (OSError, ValueError, TypeError, IndexError, KeyError, StopIteration, struct.error):
                matched = False
            if matched:
                subprocess.run([root / "scripts/check-native-update.sh", app, catalog, cache], check=True)
            else:
                print("本机缺少完整匹配的公共热更新样本，本次资源验证覆盖应用内已列出的资源。")
            if release_info(app) != release:
                raise ValueError("验证期间候选内容发生变化，请重新发布")
            (stage / "release.json").write_text(json.dumps(release, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            if current.exists():
                # 与构建脚本相同，RENAME_SWAP 在一次系统调用中交换整个目录。
                libc = ctypes.CDLL(None, use_errno=True)
                if libc.renamex_np(os.fsencode(stage), os.fsencode(current), 2) != 0:
                    error = ctypes.get_errno()
                    raise OSError(error, os.strerror(error), str(current))
            else:
                stage.rename(current)
            print(f"已发布到 {current}，PC 构建 {release['pcBuild']}，游戏 {release['gameVersion']}，移植修订 {release['portRevision']}，CDHash {release['cdHash']}。")
    finally:
        os.close(lock)


try:
    publish()
except subprocess.CalledProcessError as error:
    sys.exit(f"发布失败：{Path(error.cmd[0]).name} 返回退出码 {error.returncode}。")
except (OSError, ValueError, KeyError, StopIteration, struct.error) as error:
    sys.exit(f"发布失败：{error}")
PY
