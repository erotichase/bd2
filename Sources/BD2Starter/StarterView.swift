import AppKit
import SwiftUI

struct StarterView: View {
    @ObservedObject var model: StarterModel

    private var installedVersion: String {
        guard let game = model.game else { return "Mac 版未安装" }
        return "Mac 版 \(game.version) · \(game.pcBuild) · Rev. \(game.revision)"
    }

    private var statusText: String? {
        if !model.supportsGame { return "Mac 游戏需要 Apple 芯片。" }
        if model.checking || model.workingOnGame || model.catalogError != nil { return nil }
        if model.status == .waiting, let build = model.officialBuild {
            let latest = model.officialVersion.map { "\($0)（PC 构建 \(build)）" } ?? "PC 构建 \(build)"
            return "官方最新版本为 \(latest)，等待对应的 Mac 版发布。"
        }
        if model.status == .update || model.status == .install, let next = model.nativeRelease?.game {
            let build = "Mac 版 \(next.version) · Rev. \(next.revision)"
            return model.gameRunning ? "\(build) 已就绪，退出游戏后可更新。" : "\(build) 已就绪。"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 13) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("棕色尘埃2").font(.title.bold())
                    Text(installedVersion).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            if model.operation == .preparingGame {
                let progress = model.preparationProgress
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(progress?.stage.title ?? "正在读取资源清单…")
                        Spacer()
                        if let progress, progress.total > 0 {
                            Text("\(progress.completed) / \(progress.total)").monospacedDigit()
                        }
                    }
                    .font(.callout)
                    ProgressView(value: progress?.fraction).progressViewStyle(.linear).controlSize(.small)
                        .accessibilityLabel(progress?.stage.title ?? "正在读取资源清单")
                        .accessibilityValue(progress.flatMap { $0.total > 0 ? "\($0.completed) / \($0.total)" : nil } ?? "正在统计")
                }
            } else if model.operation?.changesPackage == true {
                ProgressView().progressViewStyle(.linear).controlSize(.small)
                    .accessibilityLabel("正在安装 Mac 游戏")
            } else {
                Divider()
            }
            if let statusText {
                Text(statusText).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.launchError ?? model.nativeError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else if let error = model.catalogError {
                Text("暂时无法检查官方版本。").font(.callout).foregroundStyle(.secondary).help(error)
            }
            if let notice = model.resetNotice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Menu {
                    Button("选择已安装的游戏…", action: model.chooseGame)
                    if model.game == nil { Button("选择安装位置…", action: model.chooseInstallFolder) }
                    if model.game != nil { Button("在访达中显示游戏", action: model.revealGame) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("游戏位置").help("游戏位置")
                .disabled(model.workingOnGame)
                Button("重置缓存") { model.confirmingReset = true }
                    .disabled(model.resetBlocker != nil)
                    .help(model.resetBlocker ?? "清除本机登录状态，保留已下载的游戏资源。")
                Toggle("显示 FPS", isOn: $model.showFPS)
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(model.workingOnGame)
                    .help("下次从启动器启动游戏时生效。")
                Spacer()
                Button(model.primaryAction.rawValue, action: model.performPrimaryAction)
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                    .disabled(model.workingOnGame || model.primaryAction == .checking || !model.supportsGame)
            }
        }
        .padding(24).frame(minWidth: 510, idealWidth: 550, maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .alert("重置本机登录缓存？", isPresented: $model.confirmingReset) {
            Button("取消", role: .cancel) {}
            Button("重置缓存", role: .destructive, action: model.resetLoginCache)
        } message: {
            Text("下次启动将像首次打开一样重新登录。已下载的游戏资源和语音包会保留。若使用未绑定的游客账号，请先绑定账号。")
        }
    }
}
