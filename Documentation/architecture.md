# 总体架构

本项目由 SwiftPM 多目标桌面套件（`BD2Launcher.app`、`BD2Dashboard.app` 及共享库 `BD2Core`／`BD2Account`）与 `Native/` 下的 macOS 原生游戏移植层共同组成。

## 总体组件

```mermaid
flowchart TB
    subgraph LApp["BD2Launcher.app (local.bd2.starter)"]
        Login["统一登录页\nGoogle / Apple / 邮箱 / 本机登录导入"]
        Hub["启动器主入口 (Hub)\n账号切换 · 版本与着色器预处理 · 双入口"]
    end

    subgraph DApp["BD2Dashboard.app (local.bd2.dashboard)"]
        Dash["独立账号面板\n总览 · 抽卡 · 角色与服装 · 装备 · 诊断 · CDK"]
    end

    subgraph Core["BD2Core / BD2Account 共享核心库"]
        LauncherCore["BD2Core\n官方清单 · 安装/更新 · 原生游戏管理"]
        Auth["BD2Account/Auth\nNeonAuthClient · SharedTokenStore · GamePreferenceBridge"]
        API["BD2Account/Protocol (严格只读)\nBD2GameClient · BD2Crypto · BD2WireProto · CouponClient"]
        Analytics["BD2Account/GameData & Analytics\ncommon_v1 解密 · 图标解包 · 快照/SQLite 归档 · 诊断引擎"]
    end

    subgraph Game["BD2Game.app (local.bd2.game)"]
        Unity["Unity ARM64 播放器 + Native/ 移植桥\nAppKit 窗口/帧率 · WKWebView · Metal 着色器 · 自动登录"]
    end

    Login --> Auth
    Hub --> LauncherCore
    Hub -->|"拉起/激活独立窗口"| DApp
    Hub -->|"同步偏好并拉起"| Unity
    Unity -.->|"游戏内登录/切号回流"| Auth
    Dash --> API
    Dash --> Analytics
    API -->|"复用 neon_access_token"| Auth
    API --> Analytics
```

`Package.swift` 定义的 SwiftPM Target 与产品分工：

| Target | 类型 | 职责 |
| --- | --- | --- |
| `CArchive` | 系统库桥接 | 封装原生归档／压缩能力供 `BD2Core` 调用 |
| `BD2Core` | 核心库 | 官方清单解析（`Catalog`）、本地游戏库与文件锁（`GameLibrary`）、包校验解包（`PackageInstaller`）、原生游戏与热更辅助（`NativeGame`） |
| `BD2Account` | 核心业务库 | 统一认证与共享凭证库（`Auth`）、只读游戏协议与 CDK（`Protocol`）、静态表解密与图标解包（`GameData`）、快照／归档／诊断（`Analytics`） |
| `BD2BuildSource` | 辅助可执行工具 | 辅助准备构建期所需 PC 游戏源数据 |
| `BD2Launcher` | App Target | 启动器桌面应用（`dist/BD2Launcher.app`） |
| `BD2Dashboard` | App Target | 独立账号面板桌面应用（`dist/BD2Dashboard.app`） |
| `BD2Checks` | 校验可执行 Target | 面向 `BD2Core` 与 `BD2Account` 的离线回归与按需实测入口 |

## Swift 模块拆分

```text
Sources/
├── CArchive/
├── BD2Core/
│   ├── Catalog.swift
│   ├── GameLibrary.swift
│   ├── NativeGame.swift
│   └── PackageInstaller.swift
├── BD2Account/
│   ├── Auth/        # NeonConfig, NeonAuthClient, SharedTokenStore, GamePreferenceBridge
│   ├── Protocol/    # BD2Crypto, BD2WireProto, BD2GameClient, CouponClient
│   ├── GameData/    # GameDataCrypto, GameDataStore, GameAssetStore
│   └── Analytics/   # SnapshotStore, GachaArchive, AccountAnalytics, DiagnosisEngine, RosterAnalyzer
├── BD2BuildSource/
│   └── BuildSource.swift
├── BD2Launcher/
│   ├── Launcher.swift
│   ├── LauncherModel.swift
│   └── LauncherView.swift
└── BD2Dashboard/
    ├── DashboardApp.swift
    ├── DashboardModel.swift
    └── Views/
```

UI 层严格保持单向依赖：SwiftUI 视图仅通过各自的 `@MainActor` Model（`LauncherModel`／`DashboardModel`）访问 `BD2Core` 与 `BD2Account`，不在视图层直接发起网络请求、磁盘读写或偏好域写入。

## 原生游戏移植层

`Native/` 与 `Native/Retarget/` 负责将官方独立 PC 渠道游戏数据重定位到 macOS ARM64 Unity 播放器：

- **窗口与按需帧率**：`BD2Platform.m`、`BD2Presentation.m`、`BD2Window.h` 与 `BD2FramePacing.cs` 接入 AppKit 窗口几何同步与基于焦点、遮挡、低电量、温控及显示器刷新率的按需帧率控制。
- **网页登录与缓存重置**：`BD2WebKit.m`／`BD2WebKit.cs` 为游戏内登录框接入 `WKWebView` 与 `neo://` 回调；`BD2ResetLogin.mm` 清理登录偏好、Keychain 与 WebKit Cookie。
- **资源与托管重定向**：`BD2LocalBundles.cs` 统一本地随包资源、外部 Metal 缓存与热更新目录；`Native/Retarget/` 使用 `Mono.Cecil` 对原版托管程序集做最小 IL 绑定改写。
- **着色器与图标预处理**：`metal_shaders.py`、`preprocess_shaders.py`、`shader_inventory.py` 与 `resource_catalog.py`／`resource_download.py` 负责资源目录解析与离线 DXBC → Metal 转换；`extract_assets.py` 为面板提取官方 UI 图标。

详细实现与实测数据见 [技术细节](technical-details.md) 与 [macOS 原生移植与实测记录](../Analysis/macOS/README.md)。

## 本地数据边界

由于 `BD2Launcher.app`、`BD2Dashboard.app` 与 `BD2Game.app` 均采用 ad-hoc 签名（`codesign --sign -`），三端不依赖跨进程共享 macOS Keychain（避免系统反复弹出授权框），而是以 `~/Library/Application Support/BD2Starter/` 作为受保护的统一本地存储根目录，并通过偏好域 `~/Library/Preferences/local.bd2.game.plist` 与游戏本体双向同步登录态，所有写操作均由文件锁串行互斥。具体目录结构、权限与锁文件名见 [本地存储与并发锁](technical-details.md#本地存储与并发锁)。
