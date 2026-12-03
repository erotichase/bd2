# macOS 原生游戏

Mac 游戏从独立 PC 渠道的 Unity 数据构建，自带 ARM64 播放器、Mono 和运行时插件。初版以 `20261113000` 在 Apple M4 上验证，Unity 版本为 `2022.3.62f2 (7670c08855a9)`。2026 年 12 月 3 日发布的 `2.40.16` 使用同版 Unity，对应 PC 构建 `20261203001`。新版通过断网标题与资源目录切换验证，启动前核验了 11,894 个远程资源包。

## 启动场景的移植

| 部分 | 实现 |
| --- | --- |
| 游戏逻辑 | 保留游戏的托管程序集、原版场景排列、预制体和素材。从发行包的 `Splash.unity` 进入原版 `IntroUI`。 |
| Metal | 将 Player 图形 API 改为 Metal。从 DXBC 提取输入、输出语义及资源寄存器，离线转换为 SPIR-V 和 MSL，再按 Unity 的顶点通道、变体、参数块和渲染目标约定写入资源。启动后由 Unity 和系统 Metal 驱动编译运行。 |
| 本地资源 | 对内置资源与发行包自带的 UnityFS 进行转换。重新计算六个变更资源包的 CRC32、大小及缓存标识，转换本地 Addressables 路径分隔符，保留线上内容的原始定位信息。 |
| macOS 接口 | 使用同版本 Unity 的 macOS Mono 基础库处理文件、随机数及时区。AppKit 接管原先的 Win32 窗口初始化、窗口几何和内容区域。默认以横屏窗口启动。 |
| 音频与 SDK | FMOD 原生 Core 与 Studio 库连接原有游戏音频代码和音库。Windows 包使用 2.03.12，此次使用同一 API 系列的 macOS 2.03.06，实测标题音库加载完成。Firebase App 使用与客户端匹配的 Google macOS 13.2.0 插件。 |
| 网页 | 为游戏使用的屏幕 Canvas 接入 WKWebView。原版 SDK 为当前登录视图注册 `neo` 后，WebKit 将回调交还该视图。SDK 原有的状态校验和换码流程继续执行，网页组件的登录回调日志会省略参数。 |

本地共转换 294 条 Shader 记录，包括启动所需的字体距离场、UI、粒子和 URP 着色器。第 21 章开场的修订 2 从 11 个已下载的资源包转换了 105 条着色器记录，覆盖剧情特效、场景及界面预制体中的局部着色器。曲面细分水体、VR 几何阶段和 VR 数组切片属于后续场景的移植范围。

## 本轮修复与验证

| 问题 | Apple M4 上的验证结果 |
| --- | --- |
| 首次登录的系统弹窗 | 使用真实 WKWebView、无效测试参数和断网沙盒。注册的父窗口与子视图均将回调原样交给对应会话一次。测得自定义导航被取消，系统无需为 `neo` 选择应用。 |
| Google 登录页偏到右下角 | Mac 修订 4 在 907×680 的游戏窗口中把 720 像素宽的登录网页放大到约 2,399 像素。修订 5 让 WebKit 使用当前游戏窗口的坐标。实测用游戏 SDK 打开本地页面，缩放窗口、关闭并再次打开后，网页四角均与登录框对齐。 |
| 天空出现色块 | 原版 URP 后处理颜色查找表要求线性采样。转换器现在读取每个变体的采样设置，并为共用同一 DXBC、采样方式不同的变体分别生成 Metal 程序。在 1814×1020、High、HDR、渲染比例 1 的条件下，同一片 453×174 像素的天空从 34 种颜色增加至 295 种。标题角色原画和周期性的景深动画均保留。[相同区域实拍对照](metal-sky-comparison.png) |
| 窗口最大化 | 修正了 Windows 每帧比例检查在 AppKit 动画中复位分辨率的行为。绿色按钮、系统全屏和前台「窗口 → 填充」均在 3.2 秒后保持占满可用工作区，恢复时位置和尺寸均与操作前一致。 |
| 更新后退出 | 旧版使用随包目录和更新目录分别计算了同一内置着色器包的缓存键，导致第二次加载失败。修复版在创建资源位置时统一本地路径与随包校验值。使用同一原始更新目录和 31 项依赖离线复测，前后两次返回同一个资源包实例，`UI/Meterial/UIBlur.mat` 成功加载，`UI/TranslucentImage` 在 Metal 上受支持。 |

账号认证核心程序集及渠道设置与 Windows 输入逐字节一致。macOS 的操作系统、图形设备和浏览器标识与 Windows 有差异，未进行真实账号的双端网络流量对比。游戏团队在公开问答中把客户端修改列入原则上可处罚的范围。完整在线登录、战斗和账号处罚结果不在本轮离线验证范围。[官方问答第 41 问](https://www.browndust2.com/zh-cn/news/view?id=01KS1AVSN6RP7BMGR5F48BWGG5)

## 开场剧情的紫色方块

截图中的台词「终于醒了。赶紧起来吧。」对应第 21 章开场的 `Novel_Pack21_00` 和插画 `SpecialIllust26`。在 M4 上分别用原预制体绑定的材质绘制 128×128 像素。旧版的三份云雾与闪光材质、三份插画粒子均绘出 16,384 个品红像素。修订 2 转换这些资源后，六份材质均降至零，插画中的尘埃对照材质在两版均绘出 204 种颜色。[实际材质离线渲染对照](p21-metal-effects.png)

## 启动前预处理着色器

修订 3 以官方目录中的资源标识与版本哈希为单位，检查全部已下载的远程资源。修订 3 构建时的目录有 11,296 个远程资源包，当时本机已有 11,103 个。551 个包具有 GPU 对象，共 717 份着色器记录，另外 10,552 个包没有着色器。启动器 1.3 会在启动前主动补齐缺失资源。上述统计仅覆盖远程资源，发行包自带的曲面细分水体、VR 几何和 VR 数组切片仍有未移植阶段。

构建游戏时将已转换的资源随应用发布。启动器会在启动游戏之前读取当时的资源目录，对新增或变更的下载文件离线处理。带有着色器的原始包在转换前先核验 Unity CRC32。转换结果有独立的 CRC、大小和哈希，存入用户资料目录，按版本发布。游戏优先使用随包副本，再按资源标识和源版本选择外部副本。游戏运行期间沿用启动时选定的资源副本。诊断报告位于 `~/Library/Application Support/BD2Starter/MetalCache/<PC构建号>/report.json`，逐包列出缺失资源、未支持的阶段和转换错误。直接打开游戏只加载现有结果；运行期间下载的资源会在下次通过启动器打开时处理。

启动器 1.2 的历史测量中，551 个包在本机 M4 上的首次全量转换耗时约 165 秒，结果已包含在修订 3 中。用启动器内置工具对相同资源再次检查，完整进程耗时 1.42 秒，实际转换数量为零。另在隔离环境点击「启动游戏」，观察到按钮进入「准备着色器…」，报告写入后才打开原生游戏并进入标题画面。

启动器 1.3 每次准备时使用游戏的显示资源档位、应用版本和独立发行渠道编号查询官方资源版本，再读取 CDN 的目录标识。目录未变时复用已验证的目录与文件校验清单。资源按官方大小及 MD5 校验，未列入文件校验清单的空图集按 CDN 的对象 MD5 校验。补齐的数据直接写入 Unity 的版本缓存。已生成的 Metal 包按 SHA-256 摘要、Unity 解压 CRC、Metal 阶段、入口及程序载荷核验。后续准备按资源版本及文件状态复用两类校验记录。任一阶段失败时停留在启动器，下一次「重试」继续处理。两阶段通过后打开游戏并自动退出启动器。

本机首次补齐 193 个远程包，共 2,924,444,403 字节，原有 11,103 个包通过完整性校验。补齐后，当前 11,296 个远程资源包均已具备，其中 551 个包包含着色器。使用打包后的启动器辅助工具连续运行，相同资源的第二次准备耗时 3.44 秒，复用了 11,296 条资源校验记录和 557 条 Metal 包校验记录，下载和转换数量均为零。另实测了启动、返回已运行游戏以及通过协议打开这三个入口，macOS 确认打开后启动器进程均已退出。

从两个不同章节抽验了角色资源的 `InventoryBattle/CooldownOverlay` 和场景资源的 `Shader Graphs/Eff_HouseSmoke`。转换前两者均只有 D3D11 程序，转换后的顶点、片元程序共四段，均通过 Apple M4 的 Metal 编译。

## M4 的帧率与功耗

实测设备是配备基础款 M4 的 MacBook Pro，CPU 有 4 个性能核和 6 个能效核，GPU 有 10 核，统一内存为 24 GB。采样时接入电源，内屏以 120 Hz 工作，另接两台显示器。

原版的性能显示组件会在启动时写入 `vSyncCount = 1`。在本机 120 Hz 的 ProMotion 屏上，即使游戏请求 60 帧，旧移植版仍每秒渲染约 119 帧，窗口隐藏后也继续提交三个相机的渲染工作。新版读取游戏窗口所在显示器的刷新率，在 AppKit 通知窗口、显示器、电源或温控状态发生变化时更新帧率。窗口循环中也移除了只供 Windows 自动复位使用的尺寸查询和比例计算。[Unity 桌面目标帧率](https://docs.unity3d.com/2022.3/Documentation/ScriptReference/Application-targetFrameRate.html) · [Apple 游戏图形性能与能耗指南](https://developer.apple.com/documentation/metal/improving-your-games-graphics-performance-and-settings)

| 窗口与系统状态 | 每秒渲染的目标上限 |
| --- | --- |
| 前台游玩 | 采用游戏的 30、60 或 120 帧选择，并以当前显示器刷新率为上限 |
| 前台标题与首次进入的界面 | 30 帧 |
| 窗口可见，焦点在其他应用 | 15 帧 |
| 窗口隐藏、最小化或被完全遮挡 | 5 帧 |
| macOS 低电量模式或温控达到严重级别 | 30 帧，温控达到危急级别时为 15 帧 |

各上限叠加后取较低值。在标题或后台，游戏仍按所选档位运行每秒最多 60 次的主循环，Metal 只在需要显示新画面时接收渲染工作。原版设置继续控制固定物理时间步。测试画面采用 High、1814×1020、HDR 和 1.0 渲染比例。[Unity 按需渲染](https://docs.unity3d.com/cn/2022.3/ScriptReference/Rendering.OnDemandRendering.html)

旧版和新版在同一原版标题画面各取 88 秒。可见窗口的尺寸、控件和显示器相同，AppKit 和 Unity 均确认游戏没有焦点。CPU 百分比以一个核心为 100%，GPU 时间是驱动归属该游戏进程的每秒累计时间。

| 实测项目 | 旧版 | 新版 |
| --- | ---: | ---: |
| 每秒实际渲染帧数 | 109.01 | 14.80 |
| 游戏进程 CPU | 56.85% | 22.67% |
| 游戏进程 CPU 功率估计 | 0.881 W | 0.140 W |
| 游戏进程 GPU 时间 | 197.78 ms/s | 42.30 ms/s |
| 整台 Mac 的平均功率估计 | 36.48 W | 28.34 W |
| 实测风扇转速中位数 | 3955 转/分 | 2559 转/分 |

这台 M4 的风扇在两个采样窗口末段都还在调速，其他程序的 GPU 负载也有变化。上述整机功率和转速只代表这次工况。实验测量了转速，未测量声压级或在线战斗。[采样口径和分项数据](m4-performance.json)

绿色按钮全屏后，游戏实际渲染为 3024×1898。取进入全屏稳定后的相同 8 秒，旧版前台标题为 116.13 帧/秒，游戏 CPU 为单核的 59.93%，GPU 累计用时为 514.50 ms/s。新版分别为 29.75 帧/秒、30.86% 和 296.28 ms/s。新版全屏持续约 23 秒的平均值为 28.36 帧/秒，退出全屏后窗口回到原位置和尺寸。

单独测试黄色按钮最小化时，每秒实际渲染次数从 29.83 降至 4.95，恢复前台后为 29.75。使用游戏公开的帧率设置入口切换 30、60、120 三档和再次选择 60 档，均观察到对应的实测帧率。模拟 100 Hz 显示器及系统热状态也验证了相应上限。相同帧率下试验性复用 HDR 调色表时，获取 Metal 纹理引入了主线程等待，游戏进程的 GPU 时间也上升。正式版本沿用原版的调色、深度与景深渲染路径。

下面的命令在独立用户目录和断网沙盒中运行原版标题场景，并短暂切换测试窗口的状态。每个采样目录的 `summary.json` 分别记录游戏主循环、实际渲染次数、窗口状态和游戏进程 CPU 时间。

```sh
measure_dir=$(mktemp -d)
./scripts/check-native-performance.sh dist/BD2Game.app "$measure_dir/window" states
./scripts/check-native-performance.sh dist/BD2Game.app "$measure_dir/minimize" minimized
./scripts/check-native-performance.sh dist/BD2Game.app "$measure_dir/rates" rates
```

复测相同负载时，可在 `rates` 后追加渲染尺寸，例如 `1814x1360`。每档从游戏公开设置入口切换，临时使用游玩帧率策略，在原版标题场景中连续采样 12 秒。探针按主显示输出的游戏相机渲染完成事件计帧，同一帧的多台相机只计一次。窗口失焦后从当前档位重新预热，验收同时核对 macOS 前台记录、Unity 逐帧焦点标记和单调时钟。

30、60、120 档和回切的 60 档必须具有相同的标题阶段、活动控件签名、渲染尺寸、物理显示器和刷新率。跨构建复测时，可将 `BD2_BENCH_MENU_SCREEN` 设为基线的 `stage/ui_signature`，探针会重采偏离该画面的区间。多屏 Mac 可用 `BD2_BENCH_MONITOR=1` 指定 Unity 的第一台显示器。逐档结果在 `summary.json` 的 `rates` 中，原始帧数、时钟区间和 P95 帧时在 `rates.tsv` 中。

Rev. 4 较早的两轮实测使用 M4 内置 120 Hz 屏和 1814×1360 窗口。每档连续采样约 3 秒，计入的帧全部有焦点。首轮三档均显示标题页的协议层。独立复测的 30 档显示协议层，随后两档显示标题主界面，每个采样区间内的界面均保持稳定。

| 游戏档位 | 首轮实际 FPS | 独立复测 FPS |
| --- | ---: | ---: |
| 30 | 29.46 | 29.67 |
| 60 | 59.35 | 58.57 |
| 120 | 118.93 | 119.02 |

桥接层和构建脚本清理前后的对照使用相同设备、渲染尺寸和标题主界面（`title/6-a8bf2dbe69d03de2`）。每个构建每档测两次，每次连续 12 秒。按总渲染帧数除以总时长，30、60、120 档清理前分别为 29.61、58.96、118.54 FPS，清理后为 29.74、59.30、118.34 FPS。清理后的首次 3 秒短测曾记录到 71.81 FPS，两次 12 秒的 120 档复测分别为 118.09 和 118.59 FPS。

## 本机重建

当前工作区已在 `.build/native-tools` 和 `.build/native-python` 缓存所需工具。构建优先使用 `~/Library/Application Support/BD2Starter/Game`。缺少素材或安装收据对应旧版时，构建脚本会把本次适配的官方完整包校验并解包到 `.build/pc-source/<PC构建号>/Game`。也可以显式传入匹配的已解包目录。游戏在暂存目录完成本地签名和验证后才发布到 `dist`。

构建脚本还会从已有的公共下载缓存提取当前版本的材质与着色器，按源内容版本生成应用内的 Metal 副本。可用 `BD2_DOWNLOAD_CACHE` 和 `BD2_UPDATE_CATALOG` 分别指定公共资源缓存与更新目录。只有缓存里存在对应版本时，构建才会包含该副本。资源提供器仍按发行方目录执行下载，读取匹配版本时使用已转换副本及其独立 CRC32。后续发行包更新需按新资源版本核验。

```sh
./scripts/build-native-game.sh
open dist/BD2Game.app
codesign --verify --deep --strict dist/BD2Game.app
lipo -archs dist/BD2Game.app/Contents/MacOS/UnityPlayer
```

资源已下载的本机可以直接复跑以下断网回归。

```sh
./Tests/NativeWebKit/run.sh
./scripts/check-native-update.sh
```

在其他 Apple 芯片 Mac 上重建时，安装 Xcode 命令行工具和 .NET 10 SDK，并准备下列输入。

| 构建输入 | 提供方式 |
| --- | --- |
| Unity 2022.3.62f2 | `UNITY_CONTENTS` 指向同版本 ARM64 编辑器的 `Unity.app/Contents`，其中须有 `MonoBleedingEdge/lib/mono/unityjit-macos` 和 `PlaybackEngines/MacStandaloneSupport`。单独展开 Mac Mono 支持包时，可用 `MAC_STANDALONE_SUPPORT` 指定目录。[Unity 官方编辑器包](https://download.unity3d.com/download_unity/7670c08855a9/MacEditorInstallerArm64/Unity-2022.3.62f2.pkg) · [Unity 官方 Mac Mono 支持包](https://download.unity3d.com/download_unity/7670c08855a9/MacEditorTargetInstaller/UnitySetup-Mac-Mono-Support-for-Editor-2022.3.62f2.pkg) |
| 离线编译器 | `VKD3D_COMPILER` 指向 `vkd3d-compiler` 2.1，`SPIRV_CROSS` 指向 SPIRV-Cross。本次使用 1.4.363.0。启动器也内置这两个 ARM64 工具，用于离线处理新增资源。[vkd3d 上游](https://gitlab.winehq.org/wine/vkd3d) · [SPIRV-Cross 上游](https://github.com/KhronosGroup/SPIRV-Cross) |
| Python | `PYTHON` 指向安装了 `UnityPy==1.25.4` 和 `lz4==4.4.5` 的 Python 3.12。打包启动器的预处理工具还需要 PyInstaller 6.20.0 和 protobuf 6.33.6。 |
| macOS 插件 | `NATIVE_PLUGINS_DIR` 内放入 `libfmod.dylib`、`libfmodstudio.dylib` 和 `FirebaseCppApp-13_2_0.bundle`。这次的两份 FMOD 通用库位于公开发布包 `addons.zip` 的 `fmod/libs/macos/`，原始签名为 Firelight Technologies。Firebase 通用库位于 Google 包的 `package/Firebase/Plugins/x86_64/`，其中包含 ARM64 切片。[FMOD 2.03.06 库所在发布包](https://github.com/utopia-rise/fmod-gdextension/releases/tag/6.1.0-4.5.0) · [Google 官方 Firebase App 13.2.0 包](https://dl.google.com/games/registry/unity/com.google.firebase.app/com.google.firebase.app-13.2.0.tgz) |

## 初版启动记录

2026 年 12 月 2 日，在 Apple M4 上通过 LaunchServices 无参数打开正式包。第 12.60 秒采到完整的 `v2.39.10` 标题、角色和设置按钮。连续观察 63.01 秒，客户端进入登录入口后仍在运行。游戏日志记录了原版 `IntroUI` 和 Metal 设备初始化。测试没有提交账号。日志仍有地区码读取警告与服务器信息请求超时。[标题窗口实拍](title-metal.png) · [游戏日志摘录](title-run.log)

初版在另一目录启动时也显示了“正在确认下载容量”，该次额外实例约 37 秒后结束，首次启动的窗口继续运行。[异地启动实拍](title-download-check.png)

已核对六个原版场景文件的内容与 Windows 输入逐字节相同，首场景为 `Splash.unity`。三份启动字体材质引用的着色器均含 Metal 程序。六个变更的本地 Addressables 资源包通过大小、内容哈希和解压数据 CRC32 核验。主程序、Unity 引擎、Mono 和五个插件均为 ARM64，应用通过本地代码签名验证。

Windows 原包直接交给 macOS 播放器时会出现空图形设备，强制 Metal 则在初始化时退出。这次移植的对照日志仍保留在项目内。[初始黑屏摘录](player-excerpts.log) · [初始 Metal 失败日志](metal.log)
