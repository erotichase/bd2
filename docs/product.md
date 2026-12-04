# 产品范围与状态

本项目围绕《棕色尘埃2》（BrownDust 2）独立 PC 渠道客户端构建 macOS（Apple Silicon，macOS 13+）原生应用套件，包含三个核心可执行应用：启动器、独立账号面板与原生移植游戏本体。

> 非官方工具提示：在官方服务条款下，任何非官方客户端或协议访问均不存在零风险豁免，具体评估与开发守则见 [账号安全与封号风险提示](research/account-ban-risk-notice.md)。

## 产品范围

| 应用 | Bundle ID | 定位与核心职责 |
| --- | --- | --- |
| `BD2Launcher.app` | `local.bd2.starter` | 统一认证与双入口枢纽（Hub）：负责 Neon 登录与多账号切换、官方构建与资源目录校验、Metal 着色器离线预处理，并提供「打开 Dashboard」与「启动游戏」双入口。 |
| `BD2Dashboard.app` | `local.bd2.dashboard` | 独立账号数据面板：本机只读同步与持久化账号快照、抽卡流水 SQLite 归档、角色／服装／装备练度评分、账号可挖资源诊断及官方公开 CDK 兑换。 |
| `BD2Game.app` | `local.bd2.game` | macOS 原生游戏本体：基于独立 PC 构建与同版 Unity ARM64 播放器移植，支持 Metal 渲染、AppKit 窗口与按需帧率控制、`WKWebView` 网页登录与热更新资源加载。 |

## 核心工作流

1. **单次登录，多端复用**：在 `BD2Launcher.app` 完成 Neon OAuth（Google / Apple）或邮箱验证码登录，或导入本机已有游戏登录态后，启动 `BD2Game.app` 或打开 `BD2Dashboard.app` 均直接复用 `neon_access_token`，不再重复登录。
2. **双向无感同步**：在游戏内首次登录或切号后，回到启动器或面板可自动识别并纳管新账号；在启动器或面板切换账号后，启动游戏自动以目标账号进入。
3. **游戏在线防顶号保护**：检测到 `BD2Game.app`（`local.bd2.game`）正在运行时，`BD2Dashboard.app` 默认只展示本地快照，避免静默发起 `LoginUser` 踢掉在线游戏客户端；强制同步前必须经用户二次确认。
4. **本地离线分析与永久归档**：所有静态表解密（`common_v1`）、装备评分（`C/B/A/S`）、资源诊断与抽卡流水去重归档（突破服务端历史窗口限制）均在本机完成，不依赖第三方中转服务器。
5. **独立公开 CDK 兑换**：直连官方公开兑换接口（仅需游戏昵称与 CDK），不触发 `LoginUser`，游戏运行期间也可安全兑换。

## 能力与交付状态

| 能力域 | 当前状态 | 范围边界与约束 |
| --- | --- | --- |
| 启动器、清单校验与资源补齐（`BD2Core` / `BD2Launcher`） | 已交付 | 支持独立 PC 渠道增量校验、缺失／损坏包补齐、安装取消与启动状态管理 |
| 统一认证、多账号切换与缓存重置 | 已交付 | 支持 Neon WebLogin（`ASWebAuthenticationSession`）、Email OTP、`local.bd2.game` 双向同步与 `BD2ResetLogin` 清理 |
| 只读游戏协议、静态表解密与账号诊断 | 已交付 | 仅允许 `BD2GameClient` 白名单内的只读 RPC 与 `MaintenanceInfo`／`ServerInfo`／`LoginUser`；禁止任何写操作包与后台定时轮询 |
| 独立账号面板与官方图标解包（`BD2Dashboard`） | 已交付 | 包含总览、抽卡分析、角色与服装、装备库、进度与诊断、CDK 兑换六大视图，内置图标解包助手 |
| macOS 原生移植、Metal 着色器与按需帧率 | 已交付 | 对应当前独立 PC 构建（见 [README.md](../README.md)），支持后台／最小化／低电量／温控降帧与断网沙盒回归 |

明确非目标：不提供任何修改战斗／背包／领奖数据的写操作 RPC、不上传 `neon_access_token` 或游戏会话至外部服务器、不支持 Intel（x86_64）Mac。

## 相关文档

- [总体架构](architecture.md)
- [桌面应用界面与素材](desktop-ui.md)
- [技术细节与验证入口](technical-details.md)
- [调研与风险记录索引](research/README.md)
- [项目说明（README）](../README.md)
