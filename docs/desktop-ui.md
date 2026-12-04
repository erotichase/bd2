# 桌面应用界面与素材

本文档索引 `BD2Launcher.app` 与 `BD2Dashboard.app` 的 SwiftUI 界面入口、视觉样式组件、图标解包流程及界面核对方法。

## 组件入口

### 1. 启动器（`Sources/BD2Launcher/`）

| 文件 | 职责 |
| --- | --- |
| `Launcher.swift` | 应用入口、`NSApplicationDelegate`、主菜单、主窗口（`560×280`）与 `browndust2:` URL Scheme 调度 |
| `LauncherModel.swift` | `@MainActor` 状态模型：整合 `NeonAuthClient`、`SharedTokenStore`、`GamePreferenceBridge`、`GameLibrary`、Metal 着色器预处理进度及独立 `BD2Dashboard.app` 唤起 |
| `LauncherView.swift` | 登录卡片（Google / Apple / 邮箱 / 本机登录导入）、已登录 Hub、版本与预处理进度条、游戏位置选择、显示 FPS 开关与重置缓存入口 |

关键行为约束：启动 `BD2Game.app` 后启动器保持运行（不在拉起游戏后立即退出），并在 `applicationDidBecomeActive` 等时机感知 `local.bd2.game` 登录态变化并回流同步。

### 2. 独立账号面板（`Sources/BD2Dashboard/`）

| 文件 | 职责 |
| --- | --- |
| `DashboardApp.swift` | 应用入口、`NSApplicationDelegate`、主窗口（`1120×740`）、游戏进程状态监听与激活回流刷新 |
| `DashboardModel.swift` | `@MainActor` 状态模型：管理 `DashboardSection`、账号切换、防顶号检查、只读同步流程、静态表加载、图标缓存就绪状态与 CDK 兑换 |
| `Views/DashboardRootView.swift` | `NavigationSplitView` 主框架、左侧 6 大板块导航、顶部工具栏账号选择器与同步按钮、通用 `MetricCard` / `EmptySnapshotPrompt` |
| `Views/OverviewView.swift` | 账号名片、资源与货币网格、规模指标概览 |
| `Views/GachaView.swift` | 抽卡统计汇总、卡池保底进度、SQLite 永久流水检索 |
| `Views/RosterView.swift` | 角色与服装突破／潜力／觉醒练度列表 |
| `Views/EquipmentView.swift` | 装备库列表、主副词条明细与 `C/B/A/S` 精炼评分 |
| `Views/ProgressDiagnosisView.swift` | 卡带未领资源差集、恶魔城四塔进度、图鉴完成度与通行证诊断 |
| `Views/CouponView.swift` | 官方有效 CDK 自动检测、已兑换记录与一键兑换 |
| `Views/GameAssetViews.swift` | 共享主题色板与图标组件库 |

## 主题与交互约束

- **样式复用**：面板视觉组件集中定义于 `Sources/BD2Dashboard/Views/GameAssetViews.swift`（`GameKeeTheme`、`GameSpriteImage`、`TitleRibbonBadge`、`CharacterPortraitBox`、`EquipmentIconBox`、`ItemTileCard`、`CDKRewardCard`），新增或调整卡片时优先复用现有样式与组件。
- **防顶号交互**：当 `DashboardModel.gameRunning` 为真时，打开面板仅加载本地快照并显示状态提示；用户点击手动同步时必须经 `confirmingForceSync` 二次确认，禁止静默顶号。
- **UI 修改门控**：任何桌面 UI 新增或修改（含文案、间距与图标样式）均须遵守 [AGENTS.md](../AGENTS.md#ui-修改确认) 的三步预览确认流程，设计预览归档至 [design/README.md](design/README.md)。

## 素材与图标

- **解包引擎**：`native/extract_assets.py` 使用 `UnityPy` 与 `Pillow` 从本机 Unity Addressables 缓存提取官方立绘头像、服装图标、装备图标、资源／道具图标、属性图标与卡带封面。
- **应用集成**：`./scripts/bd2.py build-dashboard` 会通过 PyInstaller 将 `native/extract_assets.py` 打包为 `BD2Dashboard.app` 内置助手；运行时由 `Sources/BD2Account/GameData/GameAssetStore.swift` 按需触发解包并缓存至本地缓存目录，无须用户手动配置 Python 环境。

## 验证入口

```sh
./scripts/bd2.py build-launcher    # 编译、打包并签名 dist/BD2Launcher.app
./scripts/bd2.py build-dashboard   # 编译、打包并签名 dist/BD2Dashboard.app（含图标解包助手）
./scripts/install.sh launcher      # 可选：安装到 /Applications
./scripts/install.sh dashboard     # 可选：安装到 /Applications
```

启动验证要点：
1. 运行 `open dist/BD2Launcher.app`，核对登录态切换、双入口按钮、游戏位置菜单与预处理状态文案。
2. 运行 `open dist/BD2Dashboard.app`，核对六大板块切换、官方图标渲染、空快照引导、账号切换及游戏运行时的强制同步确认弹窗。
