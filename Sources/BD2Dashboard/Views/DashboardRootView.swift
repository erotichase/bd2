import BD2Account
import SwiftUI

struct DashboardRootView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        NavigationSplitView {
            List(DashboardSection.allCases, selection: $model.selectedSection) { section in
                Label(section.rawValue, systemImage: section.systemImage)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 205, max: 240)
        } detail: {
            VStack(spacing: 0) {
                statusBanner
                if model.activeAccount == nil {
                    unauthenticatedView
                } else {
                    detailContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.allAccounts.count > 1 {
                    Menu {
                        ForEach(model.allAccounts) { acc in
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
                    } label: {
                        Label(model.activeAccount?.displayName ?? "切换账号", systemImage: "person.crop.circle")
                    }
                    .disabled(model.syncing)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(model.gameRunning ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 8, height: 8)
                    Text(model.gameRunning ? "游戏运行中" : "游戏未运行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)

                Button {
                    model.requestSync()
                } label: {
                    if model.syncing {
                        Label(model.syncStage.isEmpty ? "同步中…" : model.syncStage, systemImage: "arrow.triangle.2.circlepath")
                    } else {
                        Label("同步数据", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.syncing || model.activeAccount == nil)

                Button {
                    model.launchGame()
                } label: {
                    Label(model.gameRunning ? "返回游戏" : "启动游戏", systemImage: "play.fill")
                }

                Button {
                    model.openLauncher()
                } label: {
                    Label("启动器", systemImage: "rectangle.stack")
                }
            }
        }
        .alert("游戏正在运行", isPresented: $model.confirmingForceSync) {
            Button("仅看缓存", role: .cancel) {}
            Button("仍要同步（会顶号下线）", role: .destructive) {
                model.performSync(force: true)
            }
        } message: {
            Text("当前检测到 BD2Game.app 正在运行。继续同步会重新登录游戏服并使在线游戏客户端下线，建议先退出游戏再同步。")
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if model.syncing {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(model.syncStage.isEmpty ? "正在同步只读数据…" : model.syncStage)
                    .font(.callout)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.1))
        } else if let error = model.syncError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.callout)
                    .textSelection(.enabled)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.12))
        } else if let notice = model.syncNotice {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(notice)
                    .font(.callout)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.green.opacity(0.1))
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .overview:
            OverviewView(model: model)
        case .gacha:
            GachaView(model: model)
        case .roster:
            RosterView(model: model)
        case .equipment:
            EquipmentView(model: model)
        case .progress:
            ProgressDiagnosisView(model: model)
        case .coupon:
            CouponView(model: model)
        }
    }

    private var unauthenticatedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("尚未检测到已登录的游戏账号")
                .font(.title2.bold())
            Text("请先在 BD2 Launcher 中登录一次（Google / Apple / 邮箱），或在游戏内登录后返回此页面，凭证将自动共享复用。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            HStack(spacing: 12) {
                Button("刷新检测") {
                    model.reloadSession()
                }
                Button("打开 BD2 Launcher 登录") {
                    model.openLauncher()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    var subtitle: String? = nil
    var assetStore: GameAssetStore? = nil
    var iconSpriteName: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            if let assetStore, let iconSpriteName, !iconSpriteName.isEmpty {
                GameSpriteImage(store: assetStore, spriteName: iconSpriteName, contentMode: .fit)
                    .frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.title3.bold())
                    .monospacedDigit()
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

struct EmptySnapshotPrompt: View {
    let title: String
    let message: String
    let onSync: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray")
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("立即同步只读数据", action: onSync)
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
