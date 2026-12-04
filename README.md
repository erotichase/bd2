# 棕色尘埃2 macOS 原生游戏与启动器

当前 Mac 原生版对应官方客户端 `2.40.16`（独立 PC 构建 `20261203001`），基于 Unity ARM64 播放器与 Metal 渲染。启动器与游戏本体均仅支持 Apple 芯片 Mac（macOS 13+）。运营方将客户端修改列入可能处罚的范围，账号联机使用存在风险（[官方问答第 41 问](https://www.browndust2.com/zh-cn/news/view?id=01KS1AVSN6RP7BMGR5F48BWGG5)）。

## 使用

- 打开 `dist/BD2Launcher.app` 点击「启动游戏」，或直接运行 `open dist/BD2Game.app`（游戏移到其他位置后可通过「游戏位置」菜单重选）。
- 启动器会自动核对官方构建与版本、补齐缺失或损坏的远程资源，并将新增着色器离线转换为 Metal 后存入 `~/Library/Application Support/BD2Starter/MetalCache/`，确认游戏启动后自动退出。[启动器界面](Analysis/macOS/starter.png)
- 若需重新登录，先退出游戏，在启动器点击「重置缓存」并确认；该操作仅清除登录记录、网页 Cookie 与首次启动设置，已下载资源与 Metal 缓存会保留（游客账号请先绑定）。

## 构建、发布与验证

需要 macOS 13 及以上 SDK、Xcode Command Line Tools（Swift 5.9+）；重建原生游戏本体另需 Unity 与离线着色器编译器，详见 [移植技术记录](Analysis/macOS/README.md#本机重建与回归)。

```sh
./Scripts/bd2.py build-launcher # 构建 Apple 芯片版 dist/BD2Launcher.app
./Scripts/bd2.py build-game     # 构建 Apple 芯片版 dist/BD2Game.app
./Scripts/install.sh            # 构建并安装启动器与游戏到 /Applications（可指定 launcher 或 game，支持 --no-build）
./Scripts/bd2.py publish        # 校验并原子发布到 ~/Library/Application Support/BD2Starter/MacUpdates/current/
./Scripts/bd2.py check-update   # 断网沙盒验证热更新目录切换与着色器资源
swift run BD2Checks             # 离线核心校验（加 --official 可拉取官方包实测）
```

同一 PC 构建仅修改 Mac 移植实现时，递增 `Native/Info.plist` 中的 `BD2PortRevision` 后重新运行 `./Scripts/bd2.py publish`。首次打开应用后可用 `open 'browndust2:games/10000002?usn=0'` 验证系统 URL 注册。

## 参考

- [macOS 原生移植与实测记录](Analysis/macOS/README.md)
- 官方清单：[启动器清单](https://pc.bd2.pmang.cloud/browndust2starter/starter/config/launcher_g.json) · [独立 PC 渠道清单](https://pc.bd2.pmang.cloud/browndust2starter/games/10000002.json) · [公共游戏清单](https://pc.bd2.pmang.cloud/browndust2starter/games/10000001/game.json)
