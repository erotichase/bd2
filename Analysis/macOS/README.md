# macOS 原生移植与实测记录

Mac 原生版基于独立 PC 渠道构建 `20261203001`（客户端 `2.40.16`），采用同版本 Unity `2022.3.62f2` ARM64 播放器与 Metal 渲染。

## 移植结构

| 模块 | 实现说明 |
| --- | --- |
| 游戏逻辑 | 保留原版托管程序集、场景与素材，从 `Splash.unity` 进入原版 `IntroUI`。 |
| Metal 着色器 | 离线将 DXBC 经 SPIR-V 与 MSL 转为 Metal 程序并按变体采样配置写入资源，由 Unity 与系统 Metal 驱动编译运行。 |
| 本地与热更新资源 | 转换内置及随包 UnityFS，重算变更包 CRC32、大小与缓存标识；统一本地与更新目录的 Addressables 路径并保留线上定位。 |
| macOS 窗口与帧率 | 接入同版 macOS Mono 基础库，由 AppKit 接管窗口初始化、几何同步及显示器刷新率/电源/温控驱动的按需帧率控制。 |
| 音频与 SDK | 接入 macOS FMOD 2.03.06（Core/Studio）与 Google Firebase App 13.2.0 ARM64 插件。 |
| 网页登录 | 为屏幕 Canvas 接入 `WKWebView`，将 `neo` 自定义回调原样交还对应登录视图。 |

注：发行包内少数未触及的曲面细分水体、VR 几何阶段与 VR 数组切片暂未移植。

## 启动前着色器预处理

构建时会将随包及本机缓存中已有的 Metal 转换副本打入应用；运行前通过启动器打开游戏时，启动器会对照官方清单补齐缺失或损坏的远程包，仅对新增或变更包离线生成 Metal 副本并写入 `~/Library/Application Support/BD2Starter/MetalCache/<PC构建号>/`（附 `report.json` 诊断报告）。资源提供器优先读取随包副本，再按资源标识与源哈希匹配外部缓存，并通过版本目录与校验记录复用避免重复下载和转换。

## 帧率策略与 M4 实测

基于 [Unity 按需渲染](https://docs.unity3d.com/cn/2022.3/ScriptReference/Rendering.OnDemandRendering.html)、[目标帧率](https://docs.unity3d.com/2022.3/Documentation/ScriptReference/Application-targetFrameRate.html) 与 [Apple Metal 能耗指南](https://developer.apple.com/documentation/metal/improving-your-games-graphics-performance-and-settings)，渲染帧率取各状态上限的最小值：

| 窗口与系统状态 | 目标渲染上限 |
| --- | --- |
| 前台游玩 | 游戏设置（30 / 60 / 120），以当前显示器刷新率为上限 |
| 前台标题与首次界面 | 30 帧 |
| 窗口可见但无焦点 | 15 帧 |
| 隐藏、最小化或完全遮挡 | 5 帧 |
| 低电量或严重温控 | 30 帧（危急温控为 15 帧） |

Apple M4（120 Hz 内屏、High、1814×1020、HDR）标题画面后台可见 88 秒实测对比（[采样数据](m4-performance.json)）：

| 实测指标 | 旧版 | 新版 |
| --- | ---: | ---: |
| 每秒实际渲染帧数 | 109.01 | 14.80 |
| 游戏进程 CPU（单核 100%） | 56.85% | 22.67% |
| 游戏进程 GPU 时间 | 197.78 ms/s | 42.30 ms/s |

复测窗口状态、最小化及 30/60/120 档帧率（支持 `BD2_BENCH_MENU_SCREEN` 与 `BD2_BENCH_MONITOR` 环境变量）：

```sh
measure_dir=$(mktemp -d)
./Scripts/bd2.py check-perf dist/BD2Game.app "$measure_dir/window" states
./Scripts/bd2.py check-perf dist/BD2Game.app "$measure_dir/minimize" minimized
./Scripts/bd2.py check-perf dist/BD2Game.app "$measure_dir/rates" rates
```

## 已验证问题与记录

- **网页登录与缩放**：断网沙盒验证 `WKWebView` 的 `neo` 回调投递且无系统弹窗；修复登录框按窗口坐标缩放对齐。
- **URP 天空色块与剧情粒子品红块**：按变体采样方式独立生成 Metal 程序，并补充局部粒子着色器转换（[天空对比](metal-sky-comparison.png) · [第 21 章特效对比](p21-metal-effects.png)）。
- **窗口最大化与最小化**：移除 Win32 比例复位，绿色按钮全屏与系统「填充」保持占满且可恢复原尺寸。
- **热更新后资源重载**：统一随包与更新目录缓存键，离线复测 `UIBlur.mat`（`UI/TranslucentImage`）两次加载返回同一资源包实例。
- **初版参考资料**：[标题实拍](title-metal.png) · [运行日志](title-run.log) · [早期黑屏摘录](player-excerpts.log) · [早期 Metal 失败日志](metal.log)

## 本机重建与回归

工作区 `.build/native-tools` 与 `.build/native-python` 已缓存本机构建工具。游戏数据默认取自 `~/Library/Application Support/BD2Starter/Game`，缺失或版本不符时自动拉取并解包到 `.build/pc-source/<PC构建号>/Game`；公共热更新缓存与目录可通过 `BD2_DOWNLOAD_CACHE` 与 `BD2_UPDATE_CATALOG` 指定。

```sh
./Scripts/bd2.py build-game
./Scripts/bd2.py check-update
./Tests/NativeWebKit/run.sh
./Tests/LoginReset/run.sh
./Tests/NativePort/check-publish-rollback.sh
```

在其他 Apple 芯片 Mac 上重建需安装 Xcode Command Line Tools、.NET 10 SDK，并准备下列输入：

| 构建输入 | 提供方式 |
| --- | --- |
| Unity 2022.3.62f2 | `UNITY_CONTENTS` 指向同版 ARM64 `Unity.app/Contents`，或用 `MAC_STANDALONE_SUPPORT` 指定 Mac Mono 支持目录（[编辑器包](https://download.unity3d.com/download_unity/7670c08855a9/MacEditorInstallerArm64/Unity-2022.3.62f2.pkg) · [Mac Mono 支持包](https://download.unity3d.com/download_unity/7670c08855a9/MacEditorTargetInstaller/UnitySetup-Mac-Mono-Support-for-Editor-2022.3.62f2.pkg)） |
| 离线编译器 | `VKD3D_COMPILER` 指向 `vkd3d-compiler` 2.1，`SPIRV_CROSS` 指向 SPIRV-Cross 1.4.363.0（[vkd3d](https://gitlab.winehq.org/wine/vkd3d) · [SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross)） |
| Python | `PYTHON` 指向含 `UnityPy==1.25.4` 与 `lz4==4.4.5` 的 Python 3.12（打包启动器另需 `pyinstaller==6.20.0` 与 `protobuf==6.33.6`） |
| macOS 插件 | `NATIVE_PLUGINS_DIR` 放入 `libfmod.dylib`、`libfmodstudio.dylib`（[FMOD 2.03.06](https://github.com/utopia-rise/fmod-gdextension/releases/tag/6.1.0-4.5.0)）与 `FirebaseCppApp-13_2_0.bundle`（[Firebase 13.2.0](https://dl.google.com/games/registry/unity/com.google.firebase.app/com.google.firebase.app-13.2.0.tgz)） |
