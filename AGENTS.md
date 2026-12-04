# 项目约定

- 沟通、注释、文档使用简体中文，标识符及第三方 API 保持原名。
- 按用户确认的范围和顺序推进。已知文件或符号直接查源码，涉及下表事项只读对应章节。结构和门控看当前实现，协议和真实行为看脱敏证据。上下文已包含且未变更的内容无需重读。
- SwiftUI 视图通过各自的 `@MainActor` Model 访问 `BD2Core` 与 `BD2Account`，协议、偏好同步与持久化放在现有 Client／Bridge／Store，映射与诊断放在 `GameData`／`Analytics`。复用现有模块、样式和工具链，保持异步任务归属、取消与回写安全。

## 按任务查阅

| 任务 | 先查 | 定向验证入口 |
| --- | --- | --- |
| 判断范围、职责或交付状态 | [产品范围](Documentation/product.md#产品范围)、[模块职责](Documentation/architecture.md#总体组件)、[文档与调研索引](Documentation/Research/README.md) | 只核涉及的应用目标、能力状态和已有记录 |
| 启动器与账号面板界面、图标素材 | [组件入口](Documentation/desktop-ui.md#组件入口)、[素材与图标](Documentation/desktop-ui.md#素材与图标)、[界面验证](Documentation/desktop-ui.md#验证入口) | 按受影响应用构建并启动核对界面 |
| 统一认证、Token 复用与登录重置 | [认证与防顶号](Documentation/technical-details.md#认证与防顶号)、[本地存储与并发锁](Documentation/technical-details.md#本地存储与并发锁) | [核心与认证验证](Documentation/technical-details.md#核心与认证验证) |
| 只读游戏协议、静态表、诊断与 CDK | [只读协议与静态表](Documentation/technical-details.md#只读协议与静态表)、[协议调研](Documentation/Research/gamekee-account-sync-research.md)、[风控守则](Documentation/Research/account-ban-risk-notice.md#四使用与开发风控守则checklist) | [核心与认证验证](Documentation/technical-details.md#核心与认证验证) |
| macOS 原生移植、窗口、帧率与 WebKit | [原生移植概览](Documentation/architecture.md#原生游戏移植层)、[移植实现](Documentation/technical-details.md#原生移植窗口与帧率)、[实测记录](Analysis/macOS/README.md) | [原生移植与热更新验证](Documentation/technical-details.md#原生移植与热更新验证) |
| 热更新目录、Metal 着色器与构建发布 | [热更新与着色器](Documentation/technical-details.md#热更新目录与着色器预处理)、[构建与发布](Documentation/technical-details.md#构建与发布) | [原生移植与热更新验证](Documentation/technical-details.md#原生移植与热更新验证) |

## UI 修改确认

1. 所有 UI 新增或修改（含文案和间距）先只读检查当前界面、主题与组件，制作独立 SVG／PNG。注明版本、范围、关键交互状态和“设计预览，尚未实现”。
2. 等用户明确确认当前预览后再改项目代码、样式、配置、依赖或正式资源。等待期间限只读、截图和独立预览。需求、参考图和继续讨论不算确认。预览调整期间只更新预览。
3. 按已确认范围实现并用 Mock 实际截图对照。实质改变视觉、布局、交互或范围时重新确认预览。同时涉及后端时，先验收实际 UI，再按已确认批次接入并验证，分别说明 Mock、UI 和功能交付状态。

## 开发与验证

- 遵循所在语言和文件既有风格（Swift、Objective-C／Objective-C++、C#、Python、Bash），具体工具链与编译约定见 [技术细节](Documentation/technical-details.md#语言与构建工具链)。
- 日常开发与回归优先走离线校验和断网沙盒，避免无必要触发真实登录。协议、凭据、静态表、资源目录与着色器改动须补对应离线回归；涉及应用打包、签名、窗口或 WebKit 的改动须构建并实机启动验证。
- 仅因跨模块影响、定位失败或发布门禁扩大验证，通过后无需重复执行。纯文案和样式改动按影响核对界面与构建，避免机械式全量跑测。
- 架构、能力边界、协议契约或风控结论变化时，同步更新 `Documentation/` 与 `README.md`。提交前核对 `git diff` 排除凭据与缓存产物，提交聚焦，UI 改动附对照截图。

## 真实服务与凭据

- 真实游戏服严格只读，禁止发送写操作包、后台定时轮询或批量请求；联调仅用测试账号，同步前须防顶号并动态对齐版本头。CDK 兑换直连官方公开接口，不触发游戏服登录。
- 禁止在源码、输出、日志、测试夹具或提交中写入或硬编码真实令牌、游戏会话 Cookie、通信／解包密钥、账号标识或个人快照数据；运行时密钥与版本均动态获取。
- 本机凭证库与快照文件保持私有权限并通过文件锁互斥写入；`.build/`、`dist/` 等构建产物保持 Git 忽略，严禁将本机账号数据纳入仓库。
