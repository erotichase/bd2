#!/usr/bin/env python3
"""BD2 macOS 原生移植与启动器的构建、发布与离线验证统一入口。"""

import argparse
import base64
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(line_buffering=True)

ROOT = Path(__file__).resolve().parent.parent
EXPECTED_SETTINGS_SHA256 = "059ada3001aaabdd985541be380fb27db4c081c428e6d5724b3f56f212e804b3"


def native_python() -> Path:
    return Path(os.environ.get("PYTHON") or (ROOT / ".build/native-python/bin/python"))


def ensure_native_python() -> None:
    try:
        import UnityPy  # noqa: F401
        return
    except ImportError:
        pass
    python = native_python()
    if not os.access(python, os.X_OK):
        sys.exit("缺少构建环境的 Python，请用 PYTHON 指定已安装 UnityPy 的解释器。")
    if Path(sys.executable).resolve() == python.resolve():
        sys.exit(f"构建环境 Python 缺少 UnityPy：{python}")
    os.execv(str(python), [str(python), "-u", str(Path(__file__).resolve()), *sys.argv[1:]])


def run(cmd, **kwargs):
    return subprocess.run([str(arg) for arg in cmd], check=True, **kwargs)


def clone_app(source: Path, destination: Path) -> None:
    if subprocess.run(["/bin/cp", "-cR", str(source), str(destination)]).returncode != 0:
        if destination.exists():
            shutil.rmtree(destination, ignore_errors=True)
        run(["/usr/bin/ditto", source, destination])


def publish_directory(source: Path, destination: Path) -> None:
    """将同卷的暂存目录原子发布到目标位置。交换后的旧目录由调用方随暂存目录回收。"""
    RENAME_SWAP, RENAME_EXCL = 0x2, 0x4
    mode = RENAME_SWAP if destination.exists() else RENAME_EXCL
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(os.fsencode(source), os.fsencode(destination), mode) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(destination))


def compile_managed(managed: Path, output: Path, extra_assemblies, sources) -> None:
    version = subprocess.check_output(["dotnet", "--version"], text=True).strip()
    sdks = subprocess.check_output(["dotnet", "--list-sdks"], text=True)
    sdk_dir = None
    for line in sdks.splitlines():
        match = re.match(r"^(\S+)\s+\[(.+)\]$", line.strip())
        if match and match.group(1) == version:
            sdk_dir = Path(match.group(2))
            break
    if sdk_dir is None:
        raise FileNotFoundError(f"未找到 .NET SDK {version} 安装目录")
    csc = sdk_dir / version / "Roslyn/bincore/csc.dll"
    assemblies = ["mscorlib", "System", "System.Core", "netstandard", "UnityEngine.CoreModule", *extra_assemblies]
    references = [f"-reference:{managed / (name + '.dll')}" for name in assemblies]
    run([
        "dotnet", csc, "-nologo", "-noconfig", "-nostdlib+", "-target:library",
        "-optimize+", "-deterministic+", *references, f"-out:{output}", *sources,
    ])


def build_metal_helper(contents: Path) -> None:
    """在启动器的暂存目录生成可独立移动的 Apple 芯片版转换工具。"""
    python = native_python()
    tools = ROOT / ".build/native-tools/bin"
    vkd = Path(os.environ.get("VKD3D_COMPILER") or (tools / "vkd3d-compiler"))
    cross = Path(os.environ.get("SPIRV_CROSS") or (tools / "spirv-cross"))
    probe = subprocess.run(
        [str(python), "-c", "import PyInstaller, UnityPy, google.protobuf"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if probe.returncode != 0:
        sys.exit(
            "请在项目构建环境安装 UnityPy 与 PyInstaller："
            "uv pip install --python .build/native-python/bin/python "
            "UnityPy==1.25.4 pyinstaller==6.20.0 protobuf==6.33.6"
        )
    with tempfile.TemporaryDirectory(prefix="bd2-metal-helper.") as tmp:
        work = Path(tmp)
        run([
            python, "-m", "PyInstaller", "--noconfirm", "--onedir", "--target-arch", "arm64",
            "--log-level", "WARN", "--name", "preprocess-shaders", "--contents-directory", "_runtime",
            "--workpath", work / "work", "--distpath", work / "dist", "--specpath", work,
            "--hidden-import", "google._upb._message", "--collect-data", "UnityPy",
            "--collect-data", "archspec", "--hidden-import", "fsspec.implementations.local",
            "--add-data", f"{ROOT / 'native/metal_shaders.py'}:.",
            ROOT / "native/preprocess_shaders.py",
        ])
        payload = work / "dist/preprocess-shaders"
        run(["install", "-m", "755", vkd, payload / "vkd3d-compiler"])
        run(["install", "-m", "755", cross, payload / "spirv-cross"])
        binaries = [payload / "preprocess-shaders", payload / "vkd3d-compiler", payload / "spirv-cross"]
        for binary in binaries:
            run(["xcrun", "lipo", binary, "-verify_arch", "arm64"])
            run(["codesign", "--force", "--sign", "-", "--identifier", f"local.bd2.metalprep.{binary.name}", binary])
            run(["codesign", "--verify", "--strict", binary])
        # Helpers 按嵌套代码签名。将 Python 的包元数据和共享库放入 Resources，由外层签名密封。
        run(["ditto", payload / "_runtime", contents / "Resources/MetalPrepRuntime"])
        dest = contents / "Helpers/MetalPrep"
        dest.mkdir(parents=True, exist_ok=True)
        for binary in binaries:
            run(["install", "-m", "755", binary, dest / binary.name])
        (dest / "_runtime").symlink_to("../../Resources/MetalPrepRuntime")


def cmd_build_launcher(_args) -> None:
    dist_dir = ROOT / "dist"
    app_name = "BD2Launcher"
    destination = dist_dir / f"{app_name}.app"
    build_options = ["--package-path", str(ROOT), "-c", "release", "--arch", "arm64"]
    run(["xcrun", "swift", "build", *build_options, "--product", app_name])
    bin_dir = Path(subprocess.check_output(["xcrun", "swift", "build", *build_options, "--show-bin-path"], text=True).strip())
    dist_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".package.", dir=dist_dir) as tmp:
        bundle = Path(tmp) / f"{app_name}.app"
        contents = bundle / "Contents"
        (contents / "MacOS").mkdir(parents=True, exist_ok=True)
        (contents / "Resources").mkdir(parents=True, exist_ok=True)
        run(["install", "-m", "755", bin_dir / app_name, contents / "MacOS" / app_name])
        run(["install", "-m", "644", ROOT / "Resources/Info.plist", contents / "Info.plist"])
        run(["install", "-m", "644", ROOT / "Resources/AppIcon.icns", contents / "Resources/AppIcon.icns"])
        build_metal_helper(contents)
        run(["plutil", "-lint", contents / "Info.plist"])
        run(["xcrun", "lipo", contents / "MacOS" / app_name, "-verify_arch", "arm64"])
        run(["codesign", "--force", "--sign", "-", bundle])
        run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", bundle])
        publish_directory(bundle, destination)
        print(f"已构建 Apple 芯片版启动器 {destination}")


def build_asset_helper(contents: Path) -> None:
    """在账号面板暂存目录生成可独立运行的官方图标解包工具。"""
    python = native_python()
    probe = subprocess.run(
        [str(python), "-c", "import PyInstaller, UnityPy, PIL, texture2ddecoder"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if probe.returncode != 0:
        sys.exit(
            "请在项目构建环境安装 UnityPy、Pillow 与 PyInstaller："
            "uv pip install --python .build/native-python/bin/python "
            "UnityPy==1.25.4 pyinstaller==6.20.0 pillow texture2ddecoder"
        )
    with tempfile.TemporaryDirectory(prefix="bd2-asset-helper.") as tmp:
        work = Path(tmp)
        run([
            python, "-m", "PyInstaller", "--noconfirm", "--onedir", "--target-arch", "arm64",
            "--log-level", "WARN", "--name", "extract-assets", "--contents-directory", "_runtime",
            "--workpath", work / "work", "--distpath", work / "dist", "--specpath", work,
            "--collect-data", "UnityPy", "--collect-data", "archspec",
            "--hidden-import", "PIL", "--hidden-import", "texture2ddecoder",
            "--hidden-import", "fsspec.implementations.local",
            ROOT / "native/extract_assets.py",
        ])
        binary = work / "dist/extract-assets/extract-assets"
        runtime = work / "dist/extract-assets/_runtime"
        run(["xcrun", "lipo", binary, "-verify_arch", "arm64"])
        run(["codesign", "--force", "--sign", "-", "--identifier", "local.bd2.assetextract.extract-assets", binary])
        run(["codesign", "--verify", "--strict", binary])
        run(["ditto", runtime, contents / "Resources/AssetExtractRuntime"])
        dest = contents / "Helpers/AssetExtract"
        dest.mkdir(parents=True, exist_ok=True)
        run(["install", "-m", "755", binary, dest / "extract-assets"])
        (dest / "_runtime").symlink_to("../../Resources/AssetExtractRuntime")


def cmd_build_dashboard(_args) -> None:
    dist_dir = ROOT / "dist"
    app_name = "BD2Dashboard"
    destination = dist_dir / f"{app_name}.app"
    build_options = ["--package-path", str(ROOT), "-c", "release", "--arch", "arm64"]
    run(["xcrun", "swift", "build", *build_options, "--product", app_name])
    bin_dir = Path(subprocess.check_output(["xcrun", "swift", "build", *build_options, "--show-bin-path"], text=True).strip())
    dist_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".package.", dir=dist_dir) as tmp:
        bundle = Path(tmp) / f"{app_name}.app"
        contents = bundle / "Contents"
        (contents / "MacOS").mkdir(parents=True, exist_ok=True)
        (contents / "Resources").mkdir(parents=True, exist_ok=True)
        run(["install", "-m", "755", bin_dir / app_name, contents / "MacOS" / app_name])
        run(["install", "-m", "644", ROOT / "Resources/DashboardInfo.plist", contents / "Info.plist"])
        run(["install", "-m", "644", ROOT / "Resources/AppIcon.icns", contents / "Resources/AppIcon.icns"])
        build_asset_helper(contents)
        run(["plutil", "-lint", contents / "Info.plist"])
        run(["xcrun", "lipo", contents / "MacOS" / app_name, "-verify_arch", "arm64"])
        run(["codesign", "--force", "--sign", "-", bundle])
        run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", bundle])
        publish_directory(bundle, destination)
        print(f"已构建 Apple 芯片版账号面板 {destination}")


def build_game(source_game_arg=None, output_dir=None) -> Path:
    """从独立 PC 渠道的游戏数据构建 Apple 芯片版。运行时不需要构建工具。"""
    tools_dir = ROOT / ".build/native-tools"
    unity = Path(os.environ.get("UNITY_CONTENTS") or (tools_dir / "unity"))
    if not unity.is_dir():
        unity = Path("/Applications/Unity/Hub/Editor/2022.3.62f2/Unity.app/Contents")
    target_build = str(plistlib.loads((ROOT / "native/Info.plist").read_bytes())["CFBundleVersion"])
    if source_game_arg is None:
        source_game = Path.home() / "Library/Application Support/BD2Starter/Game"
        receipt = source_game / ".bd2-receipt.json"
        installed_build = str(json.loads(receipt.read_bytes()).get("version", "")) if receipt.is_file() else ""
        if not (source_game / "BrownDust II_Data/globalgamemanagers").is_file() or (
            installed_build and installed_build != target_build
        ):
            cache = ROOT / ".build/pc-source" / target_build
            run(["xcrun", "swift", "run", "--package-path", ROOT, "-c", "release", "--arch", "arm64", "BD2BuildSource", target_build, cache])
            source_game = cache / "Game"
    else:
        source_game = Path(source_game_arg)

    data = source_game / "BrownDust II_Data"
    support = Path(os.environ.get("MAC_STANDALONE_SUPPORT") or (unity / "PlaybackEngines/MacStandaloneSupport"))
    profile = unity / "MonoBleedingEdge/lib/mono/unityjit-macos"
    player = support / "Variations/macos_arm64_player_nondevelopment_mono/UnityPlayer.app"
    menu = support / "Source/Player/MacPlayer/MacPlayerEntryPoint/Resources/MainMenu.nib"
    plugins = Path(os.environ.get("NATIVE_PLUGINS_DIR") or (tools_dir / "plugins"))
    python = native_python()
    vkd = Path(os.environ.get("VKD3D_COMPILER") or (tools_dir / "bin/vkd3d-compiler"))
    cross = Path(os.environ.get("SPIRV_CROSS") or (tools_dir / "bin/spirv-cross"))

    for item in (
        player / "Contents/MacOS/UnityPlayer",
        player / "Contents/Frameworks/UnityPlayer.dylib",
        support / "MonoBleedingEdge/etc",
        menu,
        profile / "mscorlib.dll",
        plugins / "libfmod.dylib",
        plugins / "libfmodstudio.dylib",
        plugins / "FirebaseCppApp-13_2_0.bundle",
        source_game / "launcher.settings",
        data / "globalgamemanagers",
        python,
        vkd,
        cross,
    ):
        if not item.exists():
            raise FileNotFoundError(f"缺少构建输入 {item}")

    receipt = source_game / ".bd2-receipt.json"
    if receipt.is_file():
        source_build = str(json.loads(receipt.read_bytes())["version"])
        if source_build != target_build:
            raise ValueError(f"已下载的 PC 构建 {source_build} 与本次 Mac 适配的 {target_build} 不符。")
    if hashlib.sha256((data / "globalgamemanagers").read_bytes()).hexdigest() != EXPECTED_SETTINGS_SHA256:
        raise ValueError(f"此构建脚本针对独立 PC 版本 {target_build}。当前输入的游戏设置与该版本不符。")

    release_dir = Path(output_dir) if output_dir is not None else Path(os.environ.get("BD2_OUTPUT_DIR") or (ROOT / "dist"))
    release_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".bd2-game.", dir=release_dir) as tmp:
        app = Path(tmp) / "BD2Game.app"
        contents = app / "Contents"
        run(["ditto", player, app])
        (contents / "Resources/Data").mkdir(parents=True, exist_ok=True)
        (contents / "Plugins").mkdir(parents=True, exist_ok=True)
        run(["/usr/bin/rsync", "-a", "--exclude=/Plugins/", f"{data}/", f"{contents / 'Resources/Data'}/"])
        run(["ditto", support / "MonoBleedingEdge", contents / "MonoBleedingEdge"])
        run(["ditto", menu, contents / "Resources/MainMenu.nib"])
        shutil.copy2(source_game / "launcher.settings", contents / "Resources/launcher.settings")
        shutil.copy2(source_game / "launcher.settings", contents / "MacOS/launcher.settings")
        shutil.copy2(ROOT / "Resources/AppIcon.icns", contents / "Resources/AppIcon.icns")
        shutil.copy2(ROOT / "native/Info.plist", contents / "Info.plist")

        managed_dest = contents / "Resources/Data/Managed"
        for dll in managed_dest.glob("*.dll"):
            if (profile / dll.name).is_file():
                shutil.copy2(profile / dll.name, dll)
            elif (profile / "Facades" / dll.name).is_file():
                shutil.copy2(profile / "Facades" / dll.name, dll)

        for library_name in ("libfmod.dylib", "libfmodstudio.dylib"):
            run(["lipo", plugins / library_name, "-thin", "arm64", "-output", contents / "Plugins" / library_name])
        run([
            "install_name_tool", "-change", "@rpath/libfmod.dylib", "@loader_path/libfmod.dylib",
            contents / "Plugins/libfmodstudio.dylib",
        ])
        run([
            "lipo", plugins / "FirebaseCppApp-13_2_0.bundle", "-thin", "arm64",
            "-output", contents / "Plugins/libFirebaseCppApp-13_2_0.dylib",
        ])

        plugin_flags = [
            "-O2", "-arch", "arm64", "-mmacosx-version-min=13.0", "-fobjc-arc", "-dynamiclib", "-framework", "AppKit",
        ]
        run([
            "clang", *plugin_flags, "-install_name", "@rpath/libBD2Platform.dylib", "-framework", "CoreGraphics",
            ROOT / "native/BD2Platform.m", ROOT / "native/BD2Presentation.m",
            "-o", contents / "Plugins/libBD2Platform.dylib",
        ])
        run([
            "clang", *plugin_flags, "-install_name", "@rpath/libBD2WebKit.dylib", "-framework", "WebKit",
            ROOT / "native/BD2WebKit.m", "-o", contents / "Plugins/libBD2WebKit.dylib",
        ])
        run([
            "clang++", "-O2", "-std=c++17", "-arch", "arm64", "-mmacosx-version-min=13.0", "-fobjc-arc",
            "-framework", "AppKit", "-framework", "Security", "-framework", "WebKit",
            ROOT / "native/BD2ResetLogin.mm", "-o", contents / "MacOS/BD2ResetLogin",
        ])
        run(["codesign", "--force", "--sign", "-", contents / "MacOS/BD2ResetLogin"])

        compile_managed(
            data / "Managed",
            managed_dest / "BD2MacOS.dll",
            ("UnityEngine.AssetBundleModule", "Unity.ResourceManager", "Vuplex.WebView"),
            (ROOT / "native/BD2WebKit.cs", ROOT / "native/BD2LocalBundles.cs", ROOT / "native/BD2FramePacing.cs"),
        )
        run([
            "dotnet", "run", "--project", ROOT / "native/Retarget/Retarget.csproj", "-c", "Release", "--",
            data / "Managed", managed_dest,
        ])

        download_cache = os.environ.get("BD2_DOWNLOAD_CACHE") or str(Path.home() / "Library/Caches/local.bd2.game")
        update_catalog = os.environ.get("BD2_UPDATE_CATALOG") or str(
            Path.home() / "Library/Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json"
        )
        run([
            python, ROOT / "native/metal_shaders.py", data, contents / "Resources/Data",
            "--startup", "--vkd", vkd, "--cross", cross, "--cache", ROOT / ".build/bd2-metal",
        ])
        run([
            python, ROOT / "native/prepare_data.py", data, contents / "Resources/Data",
            "--vkd", vkd, "--cross", cross, "--shader-cache", ROOT / ".build/bd2-metal",
            "--download-cache", download_cache, "--update-catalog", update_catalog,
        ])

        for lib in (contents / "Plugins").glob("*.dylib"):
            run(["codesign", "--force", "--sign", "-", lib])
        run(["codesign", "--force", "--deep", "--sign", "-", app])
        run(["codesign", "--verify", "--deep", "--strict", app])
        for binary in (contents / "MacOS/UnityPlayer", contents / "Frameworks/UnityPlayer.dylib"):
            run(["lipo", "-verify_arch", "arm64", binary])

        destination = release_dir / "BD2Game.app"
        publish_directory(app, destination)
        print(destination)
        return destination


def cmd_build_game(args) -> None:
    try:
        build_game(args.source_game)
    except (OSError, ValueError, KeyError) as error:
        sys.exit(str(error))


def check_update(
    source_app: Path,
    catalog: Path,
    cache: Path,
    metal_cache: bool = False,
    effects_output=None,
    effects_expect: str = "",
) -> int:
    import UnityPy

    for item in (source_app / "Contents/MacOS/UnityPlayer", catalog, cache):
        if not item.exists():
            raise FileNotFoundError(f"缺少回归输入：{item}")
    cache = cache.resolve()

    probe = "EffectMaterialProbe" if effects_expect else "AddressablesUpdateProbe"
    dlls = ["UnityEngine.AssetBundleModule", "UnityEngine.JSONSerializeModule", "Unity.ResourceManager", "Unity.Addressables"]
    if probe == "EffectMaterialProbe":
        dlls.extend(["UnityEngine.ImageConversionModule", "UnityEngine.ParticleSystemModule"])

    with tempfile.TemporaryDirectory(prefix="bd2-update.") as tmp:
        work = Path(tmp).resolve()
        app = work / "UpdateProbe.app"
        contents = app / "Contents"
        data = contents / "Resources/Data"
        managed = data / "Managed"
        (work / "home").mkdir()
        (work / "tmp").mkdir()
        clone_app(source_app, app)
        shutil.copy2(catalog, work / "catalog_alpha.json")

        compile_managed(managed, managed / f"{probe}.dll", dlls, [ROOT / "Tests/NativePort" / f"{probe}.cs"])
        run([sys.executable, ROOT / "native/assembly_manifest.py", data, probe, "Run", "--only-hook"])

        if any(obj.type.name in {"GameObject", "MonoBehaviour"} for obj in UnityPy.load(str(data / "level1")).objects):
            raise ValueError("当前版本的 level1 不是空场景")
        for suffix in ("", ".resS"):
            shutil.copyfile(data / f"level1{suffix}", data / f"level0{suffix}")

        settings = UnityPy.load(str(data / "globalgamemanagers"))
        player, = (obj for obj in settings.objects if obj.type.name == "PlayerSettings")
        tree = player.read_typetree()
        tree["preloadedAssets"] = []
        player.save_typetree(tree)
        (data / "globalgamemanagers").write_bytes(settings.file.save())

        info = contents / "Info.plist"
        plist = plistlib.loads(info.read_bytes())
        plist["CFBundleIdentifier"] = "local.bd2.offline-update-probe"
        info.write_bytes(plistlib.dumps(plist))

        if metal_cache:
            # 将真正的 Metal 包转移到隔离主目录，检验运行时叠加索引而非应用内的副本。
            bundled = data / "StreamingAssets/bd2-metal"
            overlay_dir = work / "home/Library/Application Support/BD2Starter/MetalCache" / plist["CFBundleVersion"]
            generation = overlay_dir / "test-generation"
            generation.mkdir(parents=True)
            (overlay_dir / "current").symlink_to(generation.name)
            records = [line for line in (bundled / "bundles.tsv").read_text().splitlines() if line.startswith("cached\t")]
            if not records:
                raise ValueError("缺少随包的已转换资源，无法建立外部来源对照")
            for line in records:
                _, key, digest, *_ = line.split("\t")
                name = f"{key}-{digest}.bundle"
                (bundled / name).rename(generation / name)
            _, key, digest, native, crc, size = records[0].split("\t")
            missing, broken = "0" * 32, "1" * 32
            records += [
                "invalid",
                "\t".join(("cached", missing, digest, native, crc, size)),
                "\t".join(("cached", broken, digest, native, crc, "1")),
            ]
            (generation / f"{broken}-{digest}.bundle").write_bytes(b"!")
            (generation / "bundles.tsv").write_text("\n".join(records) + "\n")
            (work / "overlay-fixture").write_text("\n".join([str(generation), key, digest, missing, broken]))

        run(["codesign", "--force", "--deep", "--sign", "-", app])
        run(["codesign", "--verify", "--deep", "--strict", app])

        # Player 只可读公共缓存中按哈希定位的包内容，临时目录承接偏好、日志和各项写入。
        (work / "probe.sb").write_text(
            "(version 1)\n"
            "(allow default)\n"
            "(deny network-outbound network-inbound network-bind)\n"
            '(deny file-read* file-write* (subpath (param "REAL_LIBRARY")))\n'
            '(deny file-write* (subpath (param "CACHE")))\n'
            '(allow file-read* (require-all (subpath (param "CACHE")) (regex #"/[0-9a-f]+/[0-9a-f]+/__data$")))\n'
        )

        output = effects_output if effects_output is not None else work
        report, log, console = output / "result.json", work / "Player.log", work / "console.log"
        env = dict(
            os.environ,
            HOME=str(work / "home"),
            CFFIXED_USER_HOME=str(work / "home"),
            TMPDIR=str(work / "tmp") + "/",
            BD2_PUBLIC_CACHE=str(cache),
            BD2_EFFECT_OUTPUT=str(output),
            BD2_EFFECT_EXPECT=effects_expect,
            BD2_UPDATED_CATALOG=str(work / "catalog_alpha.json"),
            BD2_PROBE_RESULT=str(report),
        )
        if (work / "overlay-fixture").exists():
            env["BD2_OVERLAY_FIXTURE"] = str(work / "overlay-fixture")
        sandbox = [
            "/usr/bin/sandbox-exec",
            "-D", f"REAL_LIBRARY={(Path.home() / 'Library').resolve()}",
            "-D", f"CACHE={cache}",
            "-f", str(work / "probe.sb"),
        ]
        if effects_expect:
            # 本机回环端口同样受限。EPERM 可区别沙盒拒绝与端口无人监听。
            check = "import errno, socket, sys; sys.exit(socket.socket().connect_ex(('127.0.0.1', 9)) != errno.EPERM)"
            subprocess.run([*sandbox, "/usr/bin/python3", "-c", check], env=env, cwd=work, check=True)
        if report.exists():
            report.unlink()
        cmd = [*sandbox, str(app / "Contents/MacOS/UnityPlayer"), "-batchmode", "-force-metal", "-logFile", str(log)]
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
            raise RuntimeError("Unity 未生成验证结果")
        return player.returncode if player is not None else 1


def cmd_check_update(args) -> None:
    ensure_native_python()
    effects_output = None
    effects_expect = ""
    if args.effects:
        out_str, expect = args.effects
        if expect not in ("baseline", "fixed"):
            sys.exit(f"用法：--effects 取证目录 baseline|fixed（收到 {expect}）")
        effects_dir = Path(out_str)
        effects_dir.mkdir(parents=True, exist_ok=True)
        effects_output = effects_dir.resolve()
        effects_expect = expect
    try:
        code = check_update(
            args.app,
            args.catalog,
            args.cache,
            metal_cache=args.metal_cache,
            effects_output=effects_output,
            effects_expect=effects_expect,
        )
    except FileNotFoundError as error:
        print(error, file=sys.stderr)
        sys.exit(2)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
    sys.exit(code)


def cmd_publish(args) -> None:
    ensure_native_python()
    sys.path.insert(0, str(ROOT / "native"))
    import UnityPy
    from UnityPy.streams import EndianBinaryReader
    from preprocess_shaders import BundleChecksum, require_builtin_shader
    from resource_catalog import LOCAL, ROW, bundle_options

    library = Path.home() / "Library"
    updates = Path(os.environ.get("BD2_MAC_UPDATES_DIR", library / "Application Support/BD2Starter/MacUpdates")).resolve()
    current = updates / "current"

    def release_info(app: Path):
        if subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures", str(app)]).returncode:
            raise ValueError(f"应用签名校验失败：{app}")
        contents = app / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        if (info.get("CFBundleIdentifier"), info.get("CFBundleExecutable"), info.get("CFBundlePackageType")) != (
            "local.bd2.game", "UnityPlayer", "APPL"
        ):
            raise ValueError("应用标识、入口或包类型与原生游戏不符")
        for binary in [
            contents / "MacOS/UnityPlayer",
            contents / "Frameworks/UnityPlayer.dylib",
            *contents.glob("Plugins/*.dylib"),
            *contents.glob("Frameworks/lib*.dylib"),
        ]:
            subprocess.run(["/usr/bin/lipo", "-verify_arch", "arm64", str(binary)], check=True)
        result = subprocess.run(
            ["/usr/bin/codesign", "-d", "--arch", "arm64", "-vvv", str(app)],
            capture_output=True, text=True, check=True,
        )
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

    def check_resources(app: Path, release: dict):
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
            if (
                len(raw) != int(size)
                or hashlib.sha256(raw).hexdigest()[:32] != native_hash
                or BundleChecksum(EndianBinaryReader(raw), None).crc != int(crc)
            ):
                raise ValueError(f"资源大小、内容哈希或解压 CRC32 不符：{path.name}")
        require_builtin_shader(local)
        print(f"已验证 {len(local)} 个随包资源和 {len(cached)} 个热更新 Metal 副本。")
        return local, cached

    def has_update_fixture(catalog_file: Path, cache: Path, local: dict, cached: set) -> bool:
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
            item, _ = bundle_options(options, start)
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

    def check_title(app: Path) -> None:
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
            cmd = [
                "/usr/bin/sandbox-exec",
                "-D", f"REAL_LIBRARY={library.resolve()}",
                "-D", f"APP={app}",
                "-p", profile,
                str(app / "Contents/MacOS/UnityPlayer"),
                "-batchmode", "-force-metal", "-logFile", str(log),
            ]
            env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(scratch) + "/")
            markers = ("Graphics API: Metal", "IntroUI::OnEnable", "IntroUI::SetVersionText", "LoadLocalBGMBank , Wait end")
            sandbox = ctypes.CDLL("/usr/lib/libsandbox.1.dylib")
            with (work / "console.log").open("wb") as console:
                game = subprocess.Popen(
                    cmd, cwd=app / "Contents/MacOS", env=env, stdin=subprocess.DEVNULL, stdout=console, stderr=console,
                )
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

    def publish() -> None:
        source = Path(args.app).resolve(strict=True) if args.app is not None else None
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
                    run(["/usr/bin/ditto", source, app])
                else:
                    build_game(output_dir=stage)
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
                catalog = Path(os.environ.get(
                    "BD2_UPDATE_CATALOG",
                    library / "Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json",
                ))
                cache = Path(os.environ.get("BD2_DOWNLOAD_CACHE", library / "Caches/local.bd2.game"))
                try:
                    matched = has_update_fixture(catalog, cache, local, cached)
                except (OSError, ValueError, TypeError, IndexError, KeyError, StopIteration, struct.error):
                    matched = False
                if matched:
                    if check_update(app, catalog, cache) != 0:
                        raise ValueError("热更新资源回归验证失败")
                else:
                    print("本机缺少完整匹配的公共热更新样本，本次资源验证覆盖应用内已列出的资源。")
                if release_info(app) != release:
                    raise ValueError("验证期间候选内容发生变化，请重新发布")
                (stage / "release.json").write_text(json.dumps(release, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
                publish_directory(stage, current)
                print(
                    f"已发布到 {current}，PC 构建 {release['pcBuild']}，"
                    f"游戏 {release['gameVersion']}，移植修订 {release['portRevision']}，CDHash {release['cdHash']}。"
                )
        finally:
            os.close(lock)

    try:
        publish()
    except subprocess.CalledProcessError as error:
        sys.exit(f"发布失败：{Path(error.cmd[0]).name} 返回退出码 {error.returncode}。")
    except (OSError, ValueError, KeyError, StopIteration, struct.error, RuntimeError) as error:
        sys.exit(f"发布失败：{error}")


def cmd_check_perf(args) -> None:
    """原包不变；采样结果为输出目录内的 summary.json、frames.tsv 与 camera.txt。"""
    output = args.output
    output.mkdir()
    output = output.resolve()
    app = output / "TitleBench.app"
    clone_app(args.app, app)
    info = app / "Contents/Info.plist"
    plist = plistlib.loads(info.read_bytes())
    plist["CFBundleIdentifier"] = "local.bd2.offline-performance-probe"
    plist["CFBundleDisplayName"] = "BD2 离线性能测试"
    info.write_bytes(plistlib.dumps(plist))

    data = app / "Contents/Resources/Data"
    managed = data / "Managed"
    compile_managed(
        managed,
        managed / "TitleFrameProbe.dll",
        ("UnityEngine.UIModule", "UnityEngine.UI", "Unity.RenderPipelines.Universal.Runtime", "Unity.RenderPipelines.Core.Runtime"),
        (ROOT / "Tests/NativePerformance/TitleFrameProbe.cs", ROOT / "Tests/NativePerformance/GameRateChecks.cs"),
    )
    run([sys.executable, ROOT / "native/assembly_manifest.py", data, "TitleFrameProbe", "Install"])
    run(["codesign", "--force", "--sign", "-", app])
    run(["codesign", "--verify", "--deep", "--strict", app])
    run([
        "xcrun", "clang", "-fobjc-arc", "-framework", "AppKit", "-framework", "CoreGraphics",
        "-framework", "ApplicationServices", ROOT / "Tests/NativePerformance/WindowState.m",
        "-o", output / "window-state",
    ])
    os.execv(
        sys.executable,
        [sys.executable, str(ROOT / "Tests/NativePerformance/measure.py"), str(output), args.mode, args.resolution],
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="bd2.py", description="BD2 macOS 原生移植工具集")
    subparsers = parser.add_subparsers(dest="command", required=True)

    p_app = subparsers.add_parser("build-launcher", help="构建 Apple 芯片版 BD2Launcher.app（含 MetalPrep 助手）")
    p_app.set_defaults(func=cmd_build_launcher)

    p_dash = subparsers.add_parser("build-dashboard", help="构建 Apple 芯片版独立账号面板 BD2Dashboard.app")
    p_dash.set_defaults(func=cmd_build_dashboard)

    p_game = subparsers.add_parser("build-game", help="从独立 PC 游戏数据构建 Apple 芯片版 BD2Game.app")
    p_game.add_argument("source_game", nargs="?", type=Path, help="已解包的 PC 游戏目录（默认使用启动器库或自动下载）")
    p_game.set_defaults(func=cmd_build_game)

    p_pub = subparsers.add_parser(
        "publish",
        help="验证并发布原生游戏到 ~/Library/Application Support/BD2Starter/MacUpdates（可用 BD2_MAC_UPDATES_DIR 指定）",
    )
    p_pub.add_argument("app", nargs="?", type=Path, help="已构建并签名的候选 .app（省略时自动构建新候选）")
    p_pub.set_defaults(func=cmd_publish)

    p_upd = subparsers.add_parser("check-update", help="断网沙盒验证同进程 Addressables 目录切换与着色器资源")
    p_upd.add_argument("--metal-cache", action="store_true", help="将随包 Metal 资源移至隔离外部缓存，测试叠加索引")
    p_upd.add_argument("--effects", nargs=2, metavar=("取证目录", "baseline|fixed"), help="运行 EffectMaterialProbe 并输出对照截图")
    p_upd.add_argument("app", nargs="?", type=Path, default=ROOT / "dist/BD2Game.app", help="原生游戏 .app 路径")
    p_upd.add_argument(
        "catalog",
        nargs="?",
        type=Path,
        default=Path.home() / "Library/Application Support/local.bd2.game/com.unity.addressables/catalog_alpha.json",
        help="catalog_alpha.json 路径",
    )
    p_upd.add_argument("cache", nargs="?", type=Path, default=Path.home() / "Library/Caches/local.bd2.game", help="公共下载缓存目录")
    p_upd.set_defaults(func=cmd_check_update)

    p_perf = subparsers.add_parser("check-perf", help="在断网沙盒中采样原生游戏帧率、窗口状态及 CPU/GPU 功耗")
    p_perf.add_argument("app", type=Path, help="原生游戏 .app 路径")
    p_perf.add_argument("output", type=Path, help="新的采样输出目录（不可已存在）")
    p_perf.add_argument(
        "mode",
        nargs="?",
        default="foreground",
        choices=("foreground", "states", "minimized", "fullscreen", "rates", "thermal", "thermal-visible"),
        help="采样模式（默认 foreground）",
    )
    p_perf.add_argument("resolution", nargs="?", default="", help="启动分辨率，如 1814x1360")
    p_perf.set_defaults(func=cmd_check_perf)

    return parser


def main() -> None:
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
