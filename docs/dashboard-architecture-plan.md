# Launcher + Game + Dashboard 统一认证与 Token 复用架构设计及落地计划

> 适用仓库：`/Users/chase/src/erotichase/bd2`  
> 相关调研：[GameKee《棕色尘埃2》账号数据同步调研报告](gamekee-account-sync-research.md)

---

## 一、设计目标

在现有的 `BD2Launcher.app` 与 `BD2Game.app` 基础上，新增独立的 **Dashboard 应用（`BD2Dashboard.app`，`local.bd2.dashboard`）**，建立统一的「**登录一次 → 持久化与复用 Token → 用户自由选择进入 Dashboard 或 Game**」工作流，解决以下核心问题：

1. **单次登录，多端复用**：在 Launcher 完成登录后，进入独立的 `BD2Dashboard.app` 或启动 `BD2Game.app` 均直接复用同一个 `neon_access_token`，不再重复弹出登录界面。
2. **双向无感同步**：用户在游戏内首次登录或切换账号后，回到 Launcher / Dashboard 可自动识别并纳管该账号；在 Launcher 或 Dashboard 切换账号后，启动游戏自动以新账号免密进入。
3. **防误顶号保护**：严格识别 `BD2Game.app`（`local.bd2.game`）运行状态，避免 Dashboard 在游戏运行时静默发起 `LoginUser` 导致游戏断线。
4. **安全与原生体验**：凭证统一保存在受保护的本机共享凭证库（`0o600` + `flock` 锁，避免 ad-hoc 签名跨应用频繁弹窗），本地离线分析依赖快照与永久抽卡归档，全部计算在本机完成，不依赖任何第三方中转服务器。

---

## 二、总体架构

将现有的轻量 `BD2Launcher.app` 升级为 **统一认证与双入口枢纽（Hub）**，拆出独立原生应用 **`BD2Dashboard.app`**，与 `BD2Game.app` 三者共享一套认证桥与本地数据目录：

```mermaid
flowchart TB
    subgraph LApp["BD2Launcher.app (local.bd2.starter)"]
        Login["1. 统一登录页\nGoogle / Apple / 邮箱 / 识别本机已有登录"]
        Hub["2. 启动器主入口 (Hub)\n账号名片 · 切换账号 · 版本状态 · 双入口按钮"]
    end

    subgraph DApp["BD2Dashboard.app (local.bd2.dashboard)"]
        Dash["3. 独立 Dashboard 窗口\n总览 · 抽卡分析 · 角色与服装 · 装备库 · 进度 · CDK"]
    end

    subgraph Core["BD2Core / BD2Account 共享核心库"]
        Auth["BD2Auth\nNeon OAuth (ASWebAuthenticationSession)\nEmail OTP · AutoLogin 校验"]
        Bridge["SharedTokenStore + GamePreferenceBridge\naccounts.vault.json (0600+flock) ↔ local.bd2.game"]
        API["BD2GameAPI (严格只读)\nMaintenanceInfo / ServerInfo → LoginUser → 只读 RPC"]
        Snap["SnapshotStore + GachaArchive\nlatest.json 快照 · gacha_history.sqlite 归档"]
        CDK["CouponClient\n直连官方 redeem AWS API"]
    end

    subgraph Game["BD2Game.app (local.bd2.game)"]
        Unity["UnityPlayer + Neon SDK\n读取 local.bd2.game 偏好域自动登录"]
    end

    Login --> Auth --> Bridge
    Hub -->|"拉起/激活独立窗口"| DApp
    Hub -->|"确认同步 Token 后拉起"| Unity
    Unity -.->|"游戏内登录/切号回流同步"| Bridge
    Dash --> API
    Dash --> Snap
    Dash --> CDK
    API -->|"复用 neon_access_token"| Bridge
    API --> Snap
```

---

## 三、核心机制：Token 生命周期、双向同步桥与防顶号规则

### 1. 为什么 Token 可以安全复用

经静态分析 `Neo.Unity.Neon.dll`、`Neo.Unity.Neon.Auth.Email.dll`、`Neo.Unity.Neon.Auth.Firebase.dll` 与 `gamfs.Platform.PlatformManager`，得到两个关键契约：

1. **认证凭证与游戏会话分离**：游戏服 `LoginUser` 只签发短期游戏会话（`Set-Cookie: s=<token>|<shard>` + `userKey`），**不会吊销或作废 Neowiz Neon 的 `neon_access_token`**，因此同一 `neon_access_token` 可在 Dashboard 拉取数据与 `BD2Game.app` 登录之间反复复用。
2. **Game 自动登录契约**：`BD2Game.app` 启动时通过 `NeonAuthService.LoginPostProcessorAsync` 落盘的偏好键（位于 `~/Library/Preferences/local.bd2.game.plist`）判断是否自动登录：
   - `neon_access_token`
   - `neon_auth_provider`（如 `WEB`、`EMAIL`）
   - `neon_auth_member`（包含 `member_id`、`reg_path`、`reg_nation`、`is_guest_login` 等）
   - `neon_udid`
   - `IsAutoLogin`（`1`）
   - `StandaloneAutoLogin`（`1`）

### 2. 端到端登录与复用时序

```mermaid
sequenceDiagram
    actor User as 用户
    participant L as BD2Launcher (Auth)
    participant S as SharedTokenStore + local.bd2.game
    participant N as global.neonapi.com
    participant D as Dashboard (BD2GameAPI)
    participant G as BD2Game.app

    Note over L,S: 启动阶段：检查本地可用会话
    L->>S: 1. 读取 Keychain，若为空则导入 local.bd2.game 现有会话
    alt 无可用 Token 或校验失效
        User->>L: 选择 Google / Apple / 邮箱登录
        alt Google / Apple
            L->>N: POST /api/accounts/v3/firebase/web/login/start (PKCE)
            L->>User: 拉起 macOS 原生 ASWebAuthenticationSession (回调 neo://)
            L->>N: POST /api/accounts/v3/firebase/web/login/code
        else 邮箱
            L->>N: POST /api/accounts/v3/weblogin/sendAuthEmail + login/emailpincode
        end
        N-->>L: 返回 neon_access_token + member 信息
        L->>S: 存入 Keychain，并原子写入 local.bd2.game 偏好域
    else 已有 Token
        L->>N: 静默校验/续期 (autologin / members/@self)
    end

    Note over User,L: 登录完成 → 进入主入口，用户二选一
    alt 用户选择「打开 Dashboard」
        D->>S: 读取当前账号的 neon_access_token
        alt BD2Game.app 未运行
            D->>D: 后台短时 LoginUser → 拉取只读 RPC → 写入本地快照
        else BD2Game.app 运行中
            D->>D: 默认只展示本地快照（禁止静默 LoginUser 防止顶号）
        end
    else 用户选择「启动游戏」
        L->>S: 持 .game-operation.lock 校验目标账号已写入 local.bd2.game
        L->>G: 启动 BD2Game.app（Launcher 保持运行不退出）
        G->>S: 读取 neon_access_token + IsAutoLogin=1
        G->>G: 自动登录直进游戏，无须二次登录
    end
```

### 3. 全场景协同与防冲突规则

| 场景 | 协同策略 |
|---|---|
| **Launcher 统一登录（Google / Apple）** | 使用 macOS 原生 `ASWebAuthenticationSession(url:, callbackURLScheme: "neo")` 承接 Neon Web OAuth + PKCE，无需用户安装额外工具或复制粘贴绑定码。 |
| **先打开 Dashboard 同步，再启动游戏** | Dashboard 同步为短时 HTTP 拉取，完成后立即释放；点击「启动游戏」时若同步正在进行，先等待同步结束，再拉起 `BD2Game.app` 自动登录进游戏。 |
| **先启动游戏，再打开/刷新 Dashboard** | 复用 `LauncherModel` 现有的进程检测（`gameRunning` / `gameProfileInUse`）。游戏运行中打开 Dashboard **默认只加载本地快照**；点击手动「同步」时弹出二次确认：*「游戏正在运行，立即同步会使游戏客户端断线，是否继续？」*，支持「仅看缓存」或「强制同步」。 |
| **游戏运行中自动兑换 CDK** | 官方 CDK 接口（`POST .../prod/coupon`）只需 `userId`（昵称）+ `code`，不触发 `LoginUser`，**游戏运行中也可安全兑换，零顶号风险**。 |
| **游戏内切换或登出账号** | Launcher 在 `applicationDidBecomeActive` 及游戏退出监听时，比对 `local.bd2.game` 的 `neon_access_token` 指纹；若检测到账号变化或被清空，自动回流同步 `SharedTokenStore` 选中态。 |
| **Launcher 生命周期调整** | 移除现有 `LauncherModel.swift` 中启动游戏后立即 `NSApp.terminate(nil)` 的逻辑，改为保持 Launcher 常驻（可最小化或停留在 Dashboard 窗口），关闭最后一个窗口时再退出。 |
| **并发锁与缓存重置** | `GamePreferenceBridge` 写偏好域前复用现有的 `.game-operation.lock` 文件锁，与 `BD2Game.app` 启停及 `BD2ResetLogin`（`native/BD2ResetLogin.mm`）互斥串行。 |

---

## 四、代码模块与本地存储结构

### 1. SwiftPM 模块拆分与构建产物（贴合现有 `Package.swift`）

在保留 `BD2Core`、`BD2BuildSource`、`BD2Launcher`、`BD2Checks` 基础上，新增非 UI 核心库 `BD2Account` 与独立可执行产品 `BD2Dashboard`：

```text
Sources/
├── BD2Core/                      # 现有：Catalog, GameLibrary, NativeGame, PackageInstaller
├── BD2Account/                   # 【新增】纯业务逻辑库（Launcher 与 Dashboard 共用，可独立单元测试）
│   ├── Auth/
│   │   ├── NeonConfig.swift          # 从已安装的 BD2Game.app (resources.assets) 动态提取 Neon 配置
│   │   ├── NeonAuthClient.swift      # Google/Apple WebLogin (PKCE)、Email OTP、AutoLogin 校验
│   │   ├── SharedTokenStore.swift    # 共享凭证仓库 accounts.vault.json (0o600 + flock)
│   │   └── GamePreferenceBridge.swift# CFPreferences 双向同步 local.bd2.game（持 .game-operation.lock）
│   ├── Protocol/
│   │   ├── BD2Crypto.swift           # CommonCrypto AES-256-CBC / PKCS7 / 全零 IV + 动态提取包密钥
│   │   ├── BD2WireProto.swift        # 轻量 Protobuf 编解码与只读响应结构体
│   │   ├── BD2GameClient.swift       # MaintenanceInfo / ServerInfo / LoginUser + 只读 RPC 白名单
│   │   └── CouponClient.swift        # 官方 CDK 兑换接口 + 公开 CDK 列表拉取
│   ├── GameData/
│   │   ├── GameDataCrypto.swift      # 从 Assembly-CSharp.dll 动态提取密钥 + common_v1 页级 AES-256-CBC 解密缓存
│   │   └── GameDataStore.swift       # 解析 NameText/LocalText/Char/Costume/Equip/Pack/Gacha/Pass 等静态设计表
│   └── Analytics/
│       ├── SnapshotStore.swift       # latest.json 快照 + redeemed_cdks.json 兑换记录
│       ├── GachaArchive.swift        # gacha_history.sqlite 增量去重归档
│       ├── AccountAnalytics.swift    # 账号总览与抽卡统计聚合
│       ├── DiagnosisEngine.swift     # 账号诊断引擎（卡带/恶魔城/图鉴/通行证可挖资源与缺口测算）
│       └── RosterAnalyzer.swift      # 角色练度、服装潜力、装备精炼等级/数值与评分聚合
├── BD2Dashboard/                 # 【新增】独立应用 Target (dist/BD2Dashboard.app, local.bd2.dashboard)
│   ├── DashboardApp.swift            # 独立应用入口、主窗口、进程监控与焦点回流刷新
│   ├── DashboardModel.swift          # 会话加载、防顶号同步、账号切换与 CDK 状态管理
│   └── Views/
│       ├── DashboardRootView.swift   # NavigationSplitView 框架与顶部工具栏
│       ├── OverviewView.swift        # 账号名片、资源网格、规模指标
│       ├── GachaView.swift           # 抽卡统计、当前卡池保底、SQLite 永久流水
│       ├── RosterView.swift          # 角色与服装练度列表
│       ├── EquipmentView.swift       # 装备库与词条明细
│       ├── ProgressDiagnosisView.swift# 卡带、图鉴收藏、成就与通行证、关键道具
│       └── CouponView.swift          # CDK 自动检测与一键兑换
└── BD2Launcher/                  # 现有 App Target (dist/BD2Launcher.app, local.bd2.starter)
    ├── Launcher.swift                # 主窗口与 URL 调度
    ├── LauncherModel.swift           # 整合 AuthSessionState、Game 状态、唤起独立 BD2Dashboard.app
    └── LauncherView.swift            # 登录卡片 + 已登录 Hub（打开 Dashboard / 启动游戏）
```

配套构建与安装入口：
- `scripts/bd2.py build-dashboard`：编译 release arm64 `BD2Dashboard`，打包并 ad-hoc 签名 `dist/BD2Dashboard.app`。
- `scripts/install.sh [all|launcher|dashboard|game]`：支持单独或一键安装 `BD2Launcher.app`、`BD2Dashboard.app`、`BD2Game.app`。

### 2. 本地数据落点与跨进程共享设计

由于 `BD2Launcher.app`、`BD2Dashboard.app` 与 `BD2Game.app` 均使用 ad-hoc 签名（`codesign --sign -`），不同 bundle identifier 之间无法无感共享 macOS Keychain 条目（会弹出系统密码授权框）。因此采用与 `BD2Game.app` 偏好域相同安全边界的私有共享凭证库：

- **共享凭证库**：`~/Library/Application Support/BD2Starter/accounts.vault.json`（目录权限 `0o700`、文件权限 `0o600`、写时临时文件原子替换 + `.account-store.lock` 文件锁保护），存储已纳管账号的 `neon_access_token`、`provider`、`memberJSON`、`udid`、`ownerIndex`、`nickname` 与同步时间。
- **账号快照与抽卡历史**：
  - `~/Library/Application Support/BD2Starter/Snapshots/<ownerIndex>/latest.json`
  - `~/Library/Application Support/BD2Starter/Snapshots/<ownerIndex>/redeemed_cdks.json`
  - `~/Library/Application Support/BD2Starter/Snapshots/<ownerIndex>/gacha_history.sqlite`（按 `logTime + gachaGroupId + gachaId` 主键去重永久保存，突破服务端历史窗口限制）。

---

## 五、关键技术细节与边界约束

1. **Google / Apple 登录写回 Game 的自动登录兼容性（P0 必测项）**：
   - 邮箱登录写回 `neon_auth_provider = "EMAIL"` 会直接走 `NeonAuthEmail.AutoLoginAsync`。
   - Standalone PC 客户端的 `WEB` 登录态（`neon_auth_provider = "WEB"`）可直接走 `NeonAuth.AutoLoginAsync`（`/api/accounts/neo/autologin`）。
   - 需在 Phase 1 实测验证：Google / Apple 通过 WebLogin 获取 Token 并写回 `local.bd2.game` 后，`BD2Game.app` 是否 100% 自动登录；若某些账号因缺少 Firebase 本地状态仍弹登录框，可在 `native/Retarget/Program.cs` 中补充轻量策略，使独立版在检测到有效 `neon_access_token` 时优先走 Neon AutoLogin。
2. **禁止硬编码外部密钥与固定版本号**：
   - Neon 的 `app_id`、`app_key`、`app_secret`、`web_client_id` 从已安装 `BD2Game.app` 资源动态读取。
   - `b2_app_version`、`b2_bundle_version` 与服务器地址由 `MaintenanceInfo` / `ServerInfo` 动态获取。
3. **只读协议安全红线**：
   - `BD2GameClient` 仅开放只读查询 RPC 白名单（`LoginUser`、`CharInfo`、`CostumeInfo`、`EquipInfo`、`ItemInfo`、`PackInfo`、`GachaLog`、`GachaInfo`、`PictorialBookInfo`、`EvilCastleInfo`、`EvilCastleTowerInfo`、`DeckInfo`、`PresetInfo`、`AchievementInfo`、`PassInfo`、`PrestigeSkinInfo`、`CharAwakeInfo`、`MissionInfo`、`QuestMaxClearInfo`、`MailInfo`、`PvpBattleUserInfo`、`DatingInfo`、`FishingInfo` 等），绝不发送写操作包，并对手动同步增加冷却间隔（建议 60 秒）。
4. **账号切换与缓存重置分离**：
   - **切换账号 / 退出登录**：在 `accounts.vault.json` 多账号库间切换活动账号，并原子覆写 `local.bd2.game` 偏好键（要求游戏未运行），无需重新走 OAuth 或收验证码。
   - **重置本机登录缓存**：保留现有 `BD2ResetLogin` 能力，用于彻底清理本地登录态与游戏内 WebKit Cookie。

---

## 六、分阶段落地计划与验收标准

### Phase 1（P0）：统一登录 + Token 复用闭环
- **交付内容**：`BD2Account/Auth`（本机现有登录导入 + 邮箱 OTP + `ASWebAuthenticationSession` OAuth）、`GamePreferenceBridge`、`BD2Launcher` 登录态与 Hub 双入口 UI（打开独立 `BD2Dashboard.app` / 启动游戏并保留 Launcher）。
- **验收标准**：
  1. 在 Launcher 登录一次后，点击「启动游戏」可直接进入游戏大厅，不重复登录；
  2. 在游戏内首次登录或切换账号后退出，Launcher 与 Dashboard 自动识别新账号；
  3. 验证 `accounts.vault.json`（`0o600`）读写与 `.game-operation.lock` 互斥正常。

### Phase 2（P1）：只读协议引擎 + 独立 `BD2Dashboard.app`
- **交付内容**：`BD2Account/Protocol`、`SnapshotStore`、`GachaArchive`、`CouponClient`，以及独立 `BD2Dashboard.app`（账号总览、抽卡分析、角色与服装、装备库、进度与诊断、CDK 一键兑换）。
- **验收标准**：
  1. 游戏未运行时点击同步，能在 Dashboard 准确展示测试账号的角色/服装/装备/资源/抽卡数据；
  2. 游戏运行时打开 Dashboard 只读快照、不触发顶号；点击同步弹出明确确认；
  3. 游戏运行中在 Dashboard 兑换 CDK 成功，且游戏不断线。

### Phase 3（P2）：深度静态表映射与诊断差集（已完成）
- **交付内容**：
  - `GameDataCrypto` + `GameDataStore`：从本地 `BD2Game.app` 动态提取 `common_v1` 解密口令（PBKDF2-HMAC-SHA1 2010 次 + AES-256-CBC 4096 字节页解密并缓存至 `BD2Starter/Cache/`），解析角色、服装、装备、词条、精炼、卡带、卡池、称号、恶魔城、通行证、图鉴总数及中文名称；
  - `DiagnosisEngine` + `RosterAnalyzer`：实现主线/故事/角色卡带分难度未领钻石与抽卡券差集测算、恶魔城四塔进度、图鉴完成度、通行证进度、装备词条数值与 `C/B/A/S` 精炼评分；
  - 扩展 `BD2WireProto` / `BD2GameClient` 解码 `EvilCastleInfo`、`EvilCastleTowerInfo`、`CharAwakeInfo`，保持旧版 `latest.json` 向后兼容；
  - 全量升级 `OverviewView` / `RosterView` / `EquipmentView` / `GachaView` / `ProgressDiagnosisView` 为中文化与评分诊断界面。
- **验收标准**：本地 `common_v1` 解密与中文字典查找、`DiagnosisEngine`/`RosterAnalyzer`、实测只读同步及 `BD2Dashboard.app` / `BD2Launcher.app` 打包签名全部验证通过。

---

## 七、已确认决策

1. **Dashboard 形态**：拆分为独立原生应用 **`BD2Dashboard.app`**（`local.bd2.dashboard`），与 `BD2Launcher.app`（`local.bd2.starter`）和 `BD2Game.app`（`local.bd2.game`）共用 `BD2Account` 业务层与 `BD2Starter/accounts.vault.json`（`0o600` + `flock`）共享凭证库。
2. **启动范围**：Phase 1（统一登录 + Token 复用）、Phase 2（独立 `BD2Dashboard.app` + 只读协议 + 抽卡归档 + CDK 兑换）与 Phase 3（`common_v1` 本地静态表解密、中文化映射、装备评分与账号资源诊断）均已交付并完成验证。
