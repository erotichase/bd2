import AppKit
import BD2Account
import SwiftUI

struct LauncherView: View {
    @ObservedObject var model: LauncherModel

    private var installedVersion: String {
        guard let game = model.game else { return "Mac 版未安装" }
        return "Mac 版 \(game.version) · \(game.pcBuild) · Rev. \(game.revision)"
    }

    private var statusText: String? {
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
        VStack(alignment: .leading, spacing: 14) {
            headerRow

            if model.shouldShowLoginPanel {
                loginPanel
            } else {
                accountBar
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
            if let error = model.authError ?? model.launchError ?? model.nativeError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else if let error = model.catalogError {
                Text("暂时无法检查官方版本。").font(.callout).foregroundStyle(.secondary).help(error)
            }
            if let notice = model.authNotice ?? model.resetNotice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            bottomControls
        }
        .padding(22)
        .frame(minWidth: 530, idealWidth: 560, maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .alert("重置本机登录缓存？", isPresented: $model.confirmingReset) {
            Button("取消", role: .cancel) {}
            Button("重置缓存", role: .destructive, action: model.resetLoginCache)
        } message: {
            Text("下次启动将像首次打开一样重新登录。已下载的游戏资源和语音包会保留。若使用未绑定的游客账号，请先绑定账号。")
        }
    }

    private var headerRow: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 52, height: 52).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("棕色尘埃2").font(.title2.bold())
                Text(installedVersion).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }

    private var accountBar: some View {
        HStack(spacing: 10) {
            Image(systemName: model.activeAccount == nil ? "person.crop.circle.badge.questionmark" : "person.crop.circle.fill")
                .foregroundStyle(model.activeAccount == nil ? .secondary : Color.accentColor)
                .font(.title3)

            if let acc = model.activeAccount {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(acc.displayName).font(.callout.bold())
                        Text(acc.providerLabel)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    }
                    Text(acc.ownerIndex.map { "UID \($0) · Token 已共享至 Dashboard 与游戏" } ?? "Token 已就绪，可进入 Dashboard 或直接免登录启动游戏")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("未登录统一账号").font(.callout.bold())
                    Text("可在游戏内登录，或点击右侧登录以共享 Token").font(.caption).foregroundStyle(.secondary)
                }
            }

            Spacer()

            if model.activeAccount == nil {
                Button("立即登录") {
                    model.skippedLogin = false
                    model.showingAddAccount = true
                }
                .controlSize(.small)
            } else {
                Menu {
                    if !model.savedAccounts.isEmpty {
                        Section("已保存账号") {
                            ForEach(model.savedAccounts) { acc in
                                Button {
                                    model.switchAccount(id: acc.id)
                                } label: {
                                    if acc.id == model.activeAccount?.id {
                                        Label(acc.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(acc.displayName)
                                    }
                                }
                            }
                        }
                        Divider()
                    }
                    Button("添加 / 登录新账号…") {
                        model.showingAddAccount = true
                    }
                    Button("退出当前账号") {
                        model.signOutAccount(removeFromVault: false)
                    }
                    Button("从本机移除当前账号", role: .destructive) {
                        model.signOutAccount(removeFromVault: true)
                    }
                } label: {
                    Text("账号切换")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(model.authBusy || model.workingOnGame)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var loginPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("登录账号（Dashboard 与游戏共用 Token）")
                    .font(.callout.bold())
                Spacer()
                if model.showingAddAccount {
                    Button("返回") { model.showingAddAccount = false }
                        .buttonStyle(.link)
                        .controlSize(.small)
                } else {
                    Button("暂不登录") { model.skippedLogin = true }
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Button {
                    model.signInWithOAuth(provider: .google)
                } label: {
                    Label("Google 登录", systemImage: "globe")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.authBusy)

                Button {
                    model.signInWithOAuth(provider: .apple)
                } label: {
                    Label("Apple 登录", systemImage: "apple.logo")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.authBusy)

                Button {
                    model.showEmailLogin.toggle()
                } label: {
                    Label("邮箱登录", systemImage: "envelope")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.authBusy)
            }

            if model.showEmailLogin {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("输入邮箱地址", text: $model.emailInput)
                            .textFieldStyle(.roundedBorder)
                        Button(model.emailCodeSent ? "重发验证码" : "发送验证码") {
                            model.sendEmailCode()
                        }
                        .disabled(model.authBusy || model.emailInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    HStack(spacing: 8) {
                        TextField("输入邮箱验证码", text: $model.emailCodeInput)
                            .textFieldStyle(.roundedBorder)
                        Button("验证并登录") {
                            model.verifyEmailLogin()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.authBusy || model.emailCodeInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(.top, 2)
            }

            if model.authBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在完成认证…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private var bottomControls: some View {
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

            Button("打开 Dashboard", action: model.openDashboard)
                .controlSize(.large)
                .disabled(model.workingOnGame)

            Button(model.primaryAction.rawValue, action: model.performPrimaryAction)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(model.workingOnGame || model.primaryAction == .checking)
        }
    }
}
