# 棕色尘埃2 macOS 原生游戏与启动器

日常使用可打开 `dist/BD2Starter.app`，点「启动游戏」。启动器默认打开同一文件夹的 `BD2Game.app`。游戏移到其他位置后，可从「游戏位置」菜单选择已安装的游戏。也可以直接打开游戏本体。

```sh
open dist/BD2Game.app
```

当前 Mac 发布版为 `2.40.16`，基于独立 PC 渠道构建 `20261203001`，使用 Unity 的 ARM64 播放器和 Metal 渲染。已在 Apple M4 上验证这版的标题画面和更新后 UI 材质加载。此前版本的 macOS 全屏、窗口填充和登录网页回调验证记录见下文。运营方将客户端修改列入可能处罚的范围，账号联机使用存在风险。[构建与验证记录](anylize/macos/README.md) · [游戏团队公开问答第 41 问](https://www.browndust2.com/zh-cn/news/view?id=01KS1AVSN6RP7BMGR5F48BWGG5)

M4 上的原生版会按当前显示器和窗口状态调整渲染帧率。前台游玩可选 30、60 或 120 帧，标题上限为 30 帧，最小化后为 5 帧。在本机后台可见的标题画面中，游戏的 GPU 累计用时从每秒 198 毫秒降到 42 毫秒。[M4 实测与复测方法](anylize/macos/README.md#m4-的帧率与功耗)

## 启动与版本更新

启动器打开后核对官方 PC 构建号和游戏服务要求的客户端版本。比如已安装 `2.39.10`、官方要求 `2.40.16` 时，对应的 Mac 包就绪后主按钮显示「更新」。如果 Mac 包还未发布，窗口会显示官方版本和「重新检查」。从游戏链接启动也会等待检查完成。首次安装显示「安装」，检查失败显示「重试」。安装和更新期间，分隔线变为进度条，完成后点「启动游戏」进入游戏。游戏运行时主按钮显示「返回游戏」。[启动器界面](anylize/macos/starter.png)

点击「启动游戏」后，启动器先向官方查询当前资源版本，下载缺失或损坏的资源并校验，再转换新增着色器并校验 Metal 产物。两个阶段共用窗口中间的进度条。已通过校验且未变化的文件会直接复用。macOS 确认游戏已打开后，启动器自动退出；准备失败时留在原窗口，点「重试」可接着处理。[着色器预处理及验证](anylize/macos/README.md#启动前预处理着色器)

要像首次打开一样重新登录，先退出游戏，在启动器点「重置缓存」并确认。它会清除本机账号登录记录、游戏内网页 Cookie 和首次启动设置。已下载的游戏资源、语音包和 Metal 缓存会保留。未绑定的游客账号应先在游戏里绑定，再执行重置。

Mac 更新使用本机已验证的发布目录 `~/Library/Application Support/BD2Starter/MacUpdates/current/`。项目维护者适配新版本后，在项目根目录运行下列命令，准备候选、验证并发布。若同一 PC 版本只修改了移植实现，递增 `native/Info.plist` 中的 `BD2PortRevision`。启动器也会识别这类更新。游戏内的普通内容热更新继续由游戏处理。

```sh
./scripts/publish-native-update.sh
```

## 构建与验证启动器

需要 macOS、提供 Swift 5.9 或以上版本的 Xcode Command Line Tools，以及 macOS 13 或以上版本的 SDK。在项目根目录运行以下命令。

```sh
./scripts/build-app.sh
open dist/BD2Starter.app
```

构建脚本生成双架构应用并使用本机临时签名。构建产物位于 `dist/BD2Starter.app`。仓库中的 EXE 仅作为静态分析样本，构建与运行均无需执行它。

```sh
swift run BD2Checks
swift run BD2Checks --official
```

第一条命令离线验证原生游戏的版本判断与安装换版，以及 PC 清单继承、协议路由、包校验和取消安装。第二条还会从官方服务器下载当前完整游戏包，安装到临时游戏库，核对游戏入口、UnityPlayer 和渠道文件后回收目录。首次打开应用后，检验系统 URL 注册可使用 `open 'browndust2:games/10000002?usn=0'`。

## 移植依据

| 项目 | 样本或官方清单中的证据 | macOS 实现 |
| --- | --- | --- |
| 安装包 | `BD2StarterSetup.exe`，4,195,880 字节，PE32 x86。Inno Setup 数据版本 6.1.0，产品版本 1.13.2.1036 | 原生通用 Mach-O 应用，复用样本的程序图标 |
| 安装载荷 | `Browndust2Starter.exe`、`QRLauncher.exe`、`QRU.dll`、`progressback_browndust2.bmp` | 原生界面展示真实下载、校验及解包进度 |
| 协议 | 安装脚本注册 `browndust2:`，安装后传入 `browndust2:games/10000002?usn=0` | 注册同一协议。识别本样本的启动入口。接收链接后检查素材版本 |
| 版本 | `launcher_g.json` 给出渠道清单。独立 PC 渠道 10000002 通过 `extends` 引用公共游戏清单，覆盖服务为 `bd2` | 运行时解析继承关系，从 `last_file` 获取当前版本、文件地址和 CRC32 |
| 游戏包 | 外层 `.tied.dat` 为 ZIP，唯一成员 `版本号.tied` 本身也是 ZIP。清单 `tied_crc` 与 `unziped_size` 对应整个内层 ZIP | 流式解包并校验内层 ZIP 字节，使用同卷暂存目录发布完整版本 |
| 启动 | 游戏从程序同级的 `launcher.settings` 读取渠道。默认启动命令行为 `"BrownDust II.exe" usn=0` | 在素材目录记录原清单的 settings 对象，供原生移植分析 |

样本 SHA-256 为 `8a0ac9af872df9e69ad4741aa7aadc06ed613edf3d222b13b173e0ff10081ddb`。通过 REA 检查 PE 叠加数据和证书表，用 Inno 数据记录核对载荷，静态分析 Windows 启动调用与游戏的渠道读取逻辑。原始样本与官网当次分发的安装包哈希一致。[官方启动器清单](https://pc.bd2.pmang.cloud/browndust2starter/starter/config/launcher_g.json) · [独立 PC 渠道清单](https://pc.bd2.pmang.cloud/browndust2starter/games/10000002.json) · [继承的游戏清单](https://pc.bd2.pmang.cloud/browndust2starter/games/10000001/game.json)

2026 年 12 月 2 日验证的游戏版本为 `20261113000`，外层包 395,116,748 字节，内层 ZIP 为 860,106,420 字节，CRC32 为 `8B6BE7D0`。12 月 3 日验证的 `20261203001` 对应客户端 `2.40.16`，外层包 396,355,218 字节，内层 ZIP 为 865,038,322 字节，CRC32 为 `0E2D4A3E`。游戏入口是 Windows x86-64 PE。原版支持 VCDIFF 差分补丁，Mac 构建工具取用官方完整包。Windows 启动器自更新和崩溃上报组件未移植。

启动器支持 macOS 13 及以上，采用 SwiftUI 和 AppKit 构建并包含 Intel 与 Apple 芯片架构。原生游戏需要 Apple 芯片。素材下载器已在 Apple 芯片 Mac 实测官方完整包、校验及解包。
