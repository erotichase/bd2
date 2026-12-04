# 技术细节与验证入口

本文档汇总语言与构建工具链、统一认证与防顶号契约、本地存储与文件锁、只读游戏服协议与静态表解密、原生移植实现以及各模块定向验证入口。

## 语言与构建工具链

| 语言／领域 | 规范与依赖 |
| --- | --- |
| Swift | Swift 5.9+，目标平台 macOS 13+（`arm64`），4 空格缩进，遵守现有 `Sendable` 与 `@MainActor` 隔离约束 |
| Objective-C / Objective-C++ | `-fobjc-arc`；`.mm` 文件使用 `-std=c++17` |
| C# | .NET 10；`Native/Retarget/` 依赖 `Mono.Cecil`（`0.11.6`），游戏侧托管补丁经 Roslyn `csc.dll` 编译 |
| Python | Python 3.12+，可用 `ruff` 检查；涉及 `UnityPy`／`protobuf`／`PyInstaller` 时使用 `.build/native-python/bin/python` 或环境变量 `PYTHON` |
| Bash | 脚本统一开启 `set -euo pipefail` |

重建 `BD2Game.app` 所需的外部 Unity 2022.3.62f2、`vkd3d-compiler`、`spirv-cross` 与原生插件路径约定见 [macOS 原生移植与实测记录](../Analysis/macOS/README.md#本机重建与回归)。

## 认证与防顶号

### 1. Token 复用与自动登录契约

1. **认证凭证与游戏会话分离**：游戏服 `LoginUser` 仅签发短期游戏会话（`Set-Cookie: s=<token>|<shard>` + `userKey`），不会吊销或作废 Neowiz Neon 的 `neon_access_token`，因此同一令牌可在 `BD2Dashboard.app` 拉取只读数据与 `BD2Game.app` 自动登录之间反复复用。
2. **Game 自动登录偏好键**：`BD2Game.app` 启动时读取 `~/Library/Preferences/local.bd2.game.plist` 中的以下偏好键判断是否自动登录：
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
    participant D as Dashboard (BD2GameClient)
    participant G as BD2Game.app

    Note over L,S: 启动阶段：检查本地可用会话
    L->>S: 1. 读取 accounts.vault.json，若为空则导入 local.bd2.game 现有会话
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
        L->>S: 写入 accounts.vault.json，并原子写入 local.bd2.game 偏好域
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
        L->>G: 启动 BD2Game.app（Launcher 保持运行）
        G->>S: 读取 neon_access_token + IsAutoLogin=1
        G->>G: 自动登录直进游戏，无须二次登录
    end
```

### 3. 全场景协同与防冲突规则

| 场景 | 协同策略 |
| --- | --- |
| **Launcher 统一登录（Google / Apple）** | 使用 macOS 原生 `ASWebAuthenticationSession(url:, callbackURLScheme: "neo")` 承接 Neon Web OAuth + PKCE。 |
| **先打开 Dashboard 同步，再启动游戏** | 同步为短时 HTTP 拉取，完成后立即释放；点击「启动游戏」时若同步正在进行，先等待同步结束再拉起 `BD2Game.app`。 |
| **先启动游戏，再打开／刷新 Dashboard** | 检测到 `BD2Game.app` 在线时默认只加载本地快照；点击手动「同步」时弹出二次确认，支持仅看缓存或强制同步。 |
| **游戏运行中兑换 CDK** | 直连官方公开兑换接口（`POST .../prod/coupon`），仅需昵称与 CDK，不触发 `LoginUser`，零顶号风险。 |
| **游戏内切号或登出** | Launcher 与 Dashboard 在激活或游戏退出时比对 `local.bd2.game` 的 `neon_access_token` 指纹，检测到变化后自动回流同步 `SharedTokenStore` 选中态。 |
| **切号与重置缓存分离** | 切换账号通过 `GamePreferenceBridge` 原子覆写 `local.bd2.game`（要求游戏未运行）；彻底清理登录态、Keychain 与 WebKit Cookie 由 `Native/BD2ResetLogin.mm` 执行。 |

## 本地存储与并发锁

共享根目录：`~/Library/Application Support/BD2Starter/`

| 路径 | 权限与写入方式 | 用途 |
| --- | --- | --- |
| `accounts.vault.json` | 目录 `0700`、文件 `0600`、临时文件 `rename` 原子替换 | 已纳管账号的 `accessToken`、`provider`、`memberJSON`、`udid`、`ownerIndex`、`nickname`、`titleId` |
| `.account-store.lock` | `open(..., O_CREAT \| O_RDWR \| O_NOFOLLOW \| O_CLOEXEC, 0o600)` + `flock` | 串行保护 `accounts.vault.json` 读写 |
| `.game-operation.lock` | 同上（`0600` + `flock`） | 串行保护 `GamePreferenceBridge` 写 `local.bd2.game` 偏好域、游戏启停与 `BD2ResetLogin` |
| `.install.lock` | 同上（`0600` + `flock`） | 串行保护 `GameLibrary` 游戏安装与更新 |
| `Snapshots/<ownerIndex>/latest.json` | 目录 `0700`、文件 `0600`、原子替换 | 最近一次账号只读同步快照 |
| `Snapshots/<ownerIndex>/redeemed_cdks.json` | 目录 `0700`、文件 `0600` | 已兑换 CDK 本地记录 |
| `Snapshots/<ownerIndex>/gacha_history.sqlite` | 按 `logTime + gachaGroupId + gachaId` 主键去重 | 抽卡流水永久归档 |
| `Cache/` | 本机缓存目录 | `common_v1` 解密表缓存与 `extract_assets.py` 解包图标缓存 |
| `MetalCache/<PC构建号>/current` | 原子切换目录（附 `report.json`） | 启动前预处理生成的 Metal 着色器生成代 |
| `MacUpdates/current/` | `renamex_np` 原子发布（附 `release.json`） | `Scripts/bd2.py publish` 发布的原生游戏热更目录 |

## 只读协议与静态表

- **动态凭据与版本对齐**：
  - `NeonConfig` 从本机已安装 `BD2Game.app` 的 `resources.assets` 动态提取 Neon 应用凭据，禁止硬编码。
  - `BD2GameClient` 每次同步前先调用 `MaintenanceInfo` 与 `ServerInfo` 获取最新 `b2_app_version`、`b2_bundle_version` 与服务端网关地址。
- **通信编解码**：Protobuf 序列化 → Base64 → AES-256-CBC（PKCS7 填充，全零 IV）→ Base64；`LoginUser` 使用从客户端动态提取的 `ENCRYPT_FIX_KEY`，后续 RPC 使用登录响应下发的 `userKey` 与会话 Cookie（`s=...`）。
- **只读 RPC 白名单（`ReadOnlyEndpoint`）**：仅开放 `CharInfo`、`CostumeInfo`、`EquipInfo`、`ItemInfo`、`PackInfo`、`GachaLog`、`GachaInfo`、`PictorialBookInfo`、`EvilCastleInfo`、`EvilCastleTowerInfo`、`DeckInfo`、`PresetInfo`、`AchievementInfo`、`PassInfo`、`PrestigeSkinInfo`、`CharAwakeInfo`、`MissionInfo`、`QuestMaxClearInfo`、`MailInfo`、`PvpBattleUserInfo`、`DatingInfo`、`FishingInfo` 等只读查询。
- **静态表解密与诊断分析**：`GameDataCrypto` 从 `Assembly-CSharp.dll` 动态提取 `common_v1` 口令（PBKDF2-HMAC-SHA1 2010 次 + AES-256-CBC 4096 字节页解密），由 `GameDataStore`、`RosterAnalyzer` 与 `DiagnosisEngine` 完成中文化映射、装备评分及卡带／恶魔城／图鉴／通行证未领资源差集测算。

## 原生移植、窗口与帧率

- **窗口几何与系统集成**：`Native/Retarget/Program.cs` 定位原版 `AppManager` 窗口初始化序列并改写为调用 `Native/BD2Platform.m`；保持绿色按钮全屏与系统「填充」尺寸恢复。
- **按需帧率控制**：`Native/BD2Presentation.m` 监听焦点、可见／遮挡状态、低电量、温控与屏幕刷新率并回调 `Native/BD2FramePacing.cs` 动态调整 `Application.targetFrameRate` 与 `OnDemandRendering.renderFrameInterval`。
- **网页登录**：`Native/BD2WebKit.m` 与 `Native/BD2WebKit.cs` 按窗口坐标同步嵌入 `WKWebView`，将 `neo://` 回调原样回传登录视图。

详细实现与 M4 实测数据见 [macOS 原生移植与实测记录](../Analysis/macOS/README.md)。

## 热更新目录与着色器预处理

- **目录与资源校验**：`Native/resource_catalog.py` 与 `Native/resource_download.py` 解析官方 Addressables `catalog_alpha.json`／hash 文件，按校验结果复用或下载更新包。
- **离线 Metal 转换**：`Native/metal_shaders.py`、`Native/shader_inventory.py` 与 `Native/preprocess_shaders.py`（通过 `./Scripts/bd2.py build-launcher` 打包进 `BD2Launcher.app/Contents/Helpers/MetalPrep/`）将新增或变更 DXBC 着色器经 SPIR-V 与 MSL 转为 Metal 程序。
- **本地与更新资源桥**：`Native/BD2LocalBundles.cs` 与 `BD2Platform.m` 的 `BD2MetalGenerationPath` 统一随包资源、外部 `MetalCache` 与热更新目录的缓存键，确保重载返回同一资源包实例。

## 构建与发布

```sh
./Scripts/bd2.py build-launcher     # 构建并签名 Apple 芯片版 dist/BD2Launcher.app
./Scripts/bd2.py build-dashboard    # 构建并签名 Apple 芯片版 dist/BD2Dashboard.app
./Scripts/bd2.py build-game         # 从独立 PC 游戏数据构建并签名 dist/BD2Game.app
./Scripts/bd2.py publish            # 校验并原子发布到 ~/Library/Application Support/BD2Starter/MacUpdates/current/
./Scripts/install.sh [all|launcher|dashboard|game] [--no-build]  # 安装到 /Applications（支持 INSTALL_DIR）
```

- 打包产物须通过 `codesign --verify --deep --strict` 校验。
- 同一 PC 构建仅修改 Mac 移植实现时，递增 `Native/Info.plist` 中的 `BD2PortRevision` 后重新运行 `./Scripts/bd2.py publish`。

## 核心与认证验证

```sh
swift run BD2Checks                 # 离线核心校验（清单、安装解包、Mac 发布、AES/Protobuf、Vault 权限、SQLite 去重、common_v1 解密）
swift run BD2Checks --official      # 实测拉取并校验官方全量包
swift run BD2Checks --live-sync     # 仅测试账号：实测 Neon/游戏服只读同步
./Tests/LoginReset/run.sh           # 跨进程登录重置与钥匙串夹具验证
```

## 原生移植与热更新验证

```sh
./Tests/NativeWebKit/run.sh                                                      # 断网沙盒 WebKit 回调与缩放验证
.build/native-python/bin/python -m unittest discover -s Tests/NativePort -p 'check_*.py'        # 资源目录与下载单测
python3 -m unittest discover -s Tests/NativePerformance -p 'check_*.py'         # 帧率结果解析单测
./Scripts/bd2.py check-update                                                    # 断网沙盒验证 Addressables 目录切换与着色器资源
./Tests/NativePort/check-publish-rollback.sh                                     # 验证重复发布去重与异常包回滚保护
./Scripts/bd2.py check-perf dist/BD2Game.app <输出目录> [states|minimized|rates]  # 断网沙盒实测窗口状态、最小化及 30/60/120 档帧率
```
