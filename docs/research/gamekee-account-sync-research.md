# GameKee《棕色尘埃2》账号数据同步调研报告

> 调研对象：`https://www.gamekee.com/zsca2`（GameKee 棕色尘埃2 Wiki 账号绑定、账号诊断、练度与抽卡工具）  
> 调研方式：前端 JS Bundle 与绑定工具（`token-binder-v2.1.apk`）静态分析、BD2 macOS 客户端程序集（`Assembly-CSharp.dll`、`Neo.Unity.Neon*.dll`）静态分析，以及基于授权本地测试账号（`Guest_9982885` / `ownerIndex=9982885`）的只读协议实测。

---

## 背景与调研目标

围绕参考站点 `https://www.gamekee.com/zsca2` 提供的「绑定账号 → 账号诊断 / 毕业面板 / 抽卡数据 / CDK 自动兑换」功能，聚焦以下三个问题：

1. **为什么第三方工具可以获取到游戏账户中的游戏数据？**
2. **具体能获取到哪些数据？**
3. **能否从参考网站抓取，或独立复刻一套安全可控的实现？**

---

## 一、技术原理（端到端机制）

**核心结论**：GameKee 并非通过官方开放给第三方的查询 API 获取数据，而是通过引导用户提供或生成 **Neowiz Neon 账号登录令牌（`neon_access_token`）**，随后在后端模拟 BD2 游戏客户端登录官方游戏服，调用游戏自身的 Protobuf RPC 接口拉取账号状态。

### 1. 获取 Neowiz Neon `access_token` 的 3 条路径

| 登录方式 | 实现机制 | 关键接口与细节 |
|---|---|---|
| **Google / Apple 登录** | GameKee 提供 Windows（`wikiBind.exe`）和 Android（`token-binder-v2.1.apk`）专用绑定工具并注册 `neo://` 自定义协议。用户在工具内发起 OAuth 登录，完成后浏览器重定向至 `neo://success?authorization_code=...&state=...`，工具拦截回调并 AES 加密为「Token 绑定码」，用户粘贴回网页后由 GameKee 后端换取令牌。 | - `POST https://global.neonapi.com/api/accounts/v3/firebase/web/login/start`（PKCE `code_challenge`）<br>- `POST https://global.neonapi.com/api/accounts/v3/firebase/web/login/code`（`authorization_code` + PKCE `code_verifier` 换取 `neon_access_token`） |
| **邮箱登录** | GameKee 网页直接代调 Neon 邮箱验证码登录流程，无需外部小工具即可完成绑定。 | - `POST /api/accounts/v3/weblogin/sendAuthEmail`<br>- `POST /api/accounts/v3/weblogin/login/emailpincode` |
| **本机 Mac 客户端直接读取** | 当前仓库的 Mac 原生版（`BD2Game.app`，偏好域 `local.bd2.game`，见 `native/BD2ResetLogin.mm`）在登录后已将 Neon 会话写入本机偏好设置，自建工具可直接读取复用。 | `~/Library/Preferences/local.bd2.game.plist` 包含：<br>`neon_access_token`、`neon_auth_provider`、`neon_auth_member`、`neon_udid`、`IsAutoLogin`、`StandaloneAutoLogin` |

> **为什么 GameKee 页面提示「苹果设备暂不支持」？**  
> 经分析其前端组件 `BindTokenModal`（`bindAppPlatform === "mac"`）与 `gameToolApp/detail` 返回结果，GameKee 仅发布了 Windows 与 Android 版绑定工具，并未提供 macOS 版的 `neo://` 回调拦截工具，**并非苹果系统或登录协议本身存在限制**。

### 2. 模拟官方游戏客户端登录游戏服（与顶号原因）

1. **查询版本与服务地址（登录前公开接口）**：
   - `PUT https://mt.bd2.pmang.cloud/MaintenanceInfo`：获取客户端版本与资源目录版本号（对应本仓库 `native/resource_catalog.py`）。
   - `PUT https://mt.bd2.pmang.cloud/ServerInfo`：动态获取游戏服网关与静态资源地址，实测返回：
     - 游戏主 API：`https://api.bd2.pmang.cloud/`
     - 静态表 CDN：`https://dl.bd2.pmang.cloud/GameData`
     - 资源 CDN：`https://dl.bd2.pmang.cloud/ServerData`
     - 官方兑换页：`https://redeem.bd2.pmang.cloud/bd2/index.html`
2. **传输协议与加密格式**：
   - 请求方式：`PUT https://api.bd2.pmang.cloud/<PacketName>`
   - 请求头：`Content-Type: multipart/form-datas`，携带 `market_type`（独立 PC 渠道为 `6`）、`b2_app_version`、`b2_bundle_version`，登录后附带 `cookie`。
   - 包体编码：`Protobuf 序列化 → Base64 → AES-256-CBC（PKCS7 填充，16 字节全零 IV）→ Base64`。
3. **两阶段密钥与会话建立**：
   - `LoginUser` / `JoinUser` 请求与响应使用客户端固定 32 字节密钥（符号 `BDNetwork.NetworkManager.ENCRYPT_FIX_KEY`）。
   - `LoginUser` 校验 `neon_access_token` 成功后，响应头下发 `Set-Cookie: s=<token>|<shard>`，响应体 `LoginUserResponse.userInfo.userKey`（`Proto.Net.UserDBInfo`）下发 **32 字节会话 AES 密钥**。
   - 后续所有游戏接口均携带 `cookie: s=...` 并使用 `userKey` 进行 AES-256-CBC 加解密。
4. **为什么拉取数据会导致游戏客户端下线？**
   - 官方游戏服采用单会话机制。外部发起 `LoginUser` 建立新会话后，TCP 长连接服会向当前在线的游戏客户端推送 `DUPLICATE_LOGIN`，导致客户端强制下线。这与 GameKee 弹窗提示「获取成功后，游戏客户端将自动下线」完全一致。

### 3. CDK 自动兑换原理（无需 Token）

官方兑换页 `https://redeem.bd2.pmang.cloud/bd2/index.html` 的前端脚本直接请求无鉴权兑换接口：

- `POST https://loj2urwaua.execute-api.ap-northeast-1.amazonaws.com/prod/coupon`
- 请求体：`{"appId": "bd2-live", "userId": "<游戏昵称>", "code": "<CDK>"}`

因此 **CDK 自动兑换不需要 `neon_access_token`，也不会触发 `LoginUser` 顶号**。

---

## 二、可获取数据清单

### 1. GameKee 前端展示的数据模块

通过分析 GameKee 前端路由与异步 Chunk，其站内展示模块如下：

| 页面/功能模块 | 主要后端接口 | 展示的数据内容 |
|---|---|---|
| **账号名片与进度** | `/v1/protected/userBindGameUser/info`、`/myTitle` | 昵称、头像、称号、上次同步时间 |
| **英雄练度与毕业面板** | `/v1/protected/userBindGameUser/myRoleList`、`/roleInfo` | 已拥有角色与等级、服装突破、潜力解锁、觉醒/刻印、面板数值、基于 Box 的自动配队 |
| **装备练度** | `/v1/protected/userBindGameUser/myEquipment` | 装备品质、强化/精炼、主副词条、专属标识、穿戴角色、评分 |
| **抽卡数据与皮肤抽卡** | `/v1/userBindGameUser/getGachaUserInfo`、`/getGachaPoolList`、`/getSkinCardDrawInfo` | 历史抽卡记录、总抽数、五星率、UP 率、抽歪率、皮肤抽卡统计 |
| **账号诊断** | `/v1/protected/userBindGameUserAsset/queryAsset`、`/queryAssetMoreInfo` | 4 大类（`限时奖励`、`永久奖励`、`未兑换商品`、`未获取收藏集`），细分 7 类来源（主线卡带、角色卡带、恶魔塔、活动卡带、通行证、兑换商店、魔兽 BOSS）的剩余可获取抽数与钻石 |
| **CDK 自动兑换** | `/v1/game/cdk2/queryByServerIdPageList`、`/v1/protected/game/cdk2/convert` | 有效 CDK 列表与各账号兑换记录 |

### 2. BD2 官方游戏服实测可获取的只读数据

以下结果已在授权测试账号（`Guest_9982885` / `ownerIndex=9982885`）上通过只读 RPC 实测验证：

| 游戏服 RPC | 实测响应体量 | 包含的核心数据 |
|---|---|---|
| `LoginUser` | 成功（`UserDBInfo` 42 个已填充字段） | UID（`ownerIndex`）、昵称、金币、免费/付费钻、希望粉末、抽卡点数、各类商店代币（PVP/恶魔城/公会/餐厅/钓鱼/斗技场等）、各类 AP 体力、头像、称号 ID、公会基础信息等 |
| `CharInfo` | 成功（807B / 20 个角色） | 角色 ID、等级、经验、HP、当前穿戴服装、天赋等级、绑定潜力服装 |
| `CostumeInfo` | 成功（520B / 21 件服装） | 服装 ID、突破等级（`level`）、潜力解锁节点（`potentialId`）、设计 ID、爆发等级 |
| `EquipInfo` | 成功（664B / 15 件装备） | 装备基础信息、强化/精炼等级、主副词条、穿戴角色、锁定与标记 |
| `ItemInfo` | 成功（1171B / 61 种道具） | 背包内全部抽卡券、强化素材、消耗品与成长材料数量 |
| `GachaLog` | 成功（2970B / 20 条流水 + 2 组汇总） | 抽卡时间（`logTime`）、卡池 ID、抽卡类型、消耗道具、获得物品明细、保底信息、总抽数统计 |
| `GachaInfo` | 成功（769B / 26 卡池 + 20 用户状态） | 各卡池排期、保底计数、已抽次数、免费抽次数、自选池配置 |
| `PackInfo` | 成功（154B / 29 个卡带） | 主线/角色/活动卡带的解锁与进度状态 |
| `PictorialBookInfo` | 成功（478B / 76 条图鉴） | 图鉴与收藏集解锁情况（「账号诊断 → 收藏集」的核心数据源） |
| `AchievementInfo` / `MissionInfo` / `PassInfo` / `QuestMaxClearInfo` | 均成功（339B / 97B / 128B / 6B） | 成就（44 条）、任务、通行证（16 条）、卡带任务最高通关记录（剩余资源统计依据） |
| `EvilCastleInfo` / `EvilCastleTowerInfo` | 均成功（6B / 0B） | 恶魔城各塔层数与挑战进度 |
| `DeckInfo` / `PresetInfo` | 均成功（67B / 0B） | 当前出战编队（5 人）与预设编队 |
| `PrestigeSkinInfo` / `CharAwakeInfo` | 均成功（30B / 0B） | 尊享皮肤（2 条）、角色觉醒/刻印状态 |
| `MailInfo` / `PvpBattleUserInfo` / `DatingInfo` / `FishingInfo` | 均成功（2B / 9B / 0B / 25B） | 邮箱、镜中之战、有缘之客好感、钓鱼进度 |

> 注：`UserContentsInfo`、`MyRoomUserInfo` 在未传特定参数时返回 `errorType=-3`（`selectUserInfoData length zero`）；`TitleInfo` 并非有效 HTTP 路径（404），当前佩戴称号由 `UserDBInfo.titleId` 提供；此外还有 `MonsterHunt*`、`Guild*` 等模块按需传入参数查询。

### 3. 静态配置数据来源

- 官方静态数据 CDN：`https://dl.bd2.pmang.cloud/GameData`
- 本机缓存目录：`~/Library/Application Support/local.bd2.game/Data/`
- 包含角色、服装、技能、装备词条、卡池、卡带与收藏集奖励表及多语言文本，无需从第三方百科爬取。

---

## 三、抓取与复刻可行性评估

### 1. 各模块评估矩阵

| 模块 | 复刻可行性 | 推荐实现方式 | 说明 |
|---|---|---|---|
| **账号数据拉取** | **100% 可独立复刻** | 直连 BD2 官方只读协议 | 自主可控，不依赖 GameKee 服务或登录态，原生支持 macOS 本机 Token 复用与 OAuth 登录。 |
| **静态游戏数据** | **100% 可独立复刻** | 读取官方 `GameData` / 本机缓存 | 数据权威且与游戏版本严格同步，无需爬取第三方站点。 |
| **CDK 自动兑换** | **100% 可独立复刻** | 兑换直连官方 AWS API；CDK 列表可参考公开来源 | 公开只读接口如 GameKee `POST /v1/game/cdk2/queryByServerIdPageList`（`server_id: 12`）或官方公告，兑换仅需昵称与 CDK。 |
| **账号诊断 / 抽卡分析 / 装备评分** | **可复刻（需自建计算规则）** | 基于官方 RPC 原始数据 + `GameData` 奖励/词条表本地计算 | 原始数据已完整具备，本地持久化 `GachaLog` 还能突破官方/第三方历史窗口限制。 |
| **社区特有 UGC（全服抽卡榜、节奏榜、玩家阵容广场）** | 不建议 / 无法从官方获取 | 仅保留个人本地分析；若需参考公开百科图鉴可调用公开接口 | GameKee 的 `/v1/protected/*` 个人接口需要其站内登录态，不应抓取；公开只读接口如 `/v1/bdRoster/query-role-list` 仅含基础图鉴信息。 |

### 2. 推荐技术路线

**最佳方案：以「直连 BD2 官方只读协议 + 官方静态表 + 本机持久化快照」为主线，完全自主复刻，不抓取 GameKee 受保护账号接口。**

### 3. 风险与边界

1. **单会话顶号风险**：调用 `LoginUser` 会将同一账号下在线的游戏客户端踢下线，复刻工具必须感知游戏进程状态并设置明确提示与确认机制。
2. **版本头同步**：官方热更或大版本更新后需同步更新 `b2_app_version`、`b2_bundle_version`，应通过 `MaintenanceInfo` 动态获取避免硬编码失效。
3. **合规与风控边界**：如项目 [README.md](../../README.md) 所述，非官方客户端连接游戏服存在运营方处罚风险；复刻实现应**严格限制为低频只读 RPC**（加入请求白名单与刷新冷却），禁止任何写操作请求，并优先使用测试账号验证。
4. **凭证安全**：`neon_access_token` 等价于完整账号登录态，应使用系统 Keychain 本地加密保存，避免上传至第三方服务器。
