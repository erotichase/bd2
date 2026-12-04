import AppKit
import BD2Account
import BD2Core
import Foundation
import SwiftUI

enum DashboardSection: String, CaseIterable, Identifiable {
    case overview = "总览"
    case gacha = "抽卡分析"
    case roster = "角色与服装"
    case equipment = "装备库"
    case progress = "进度与诊断"
    case coupon = "CDK 兑换"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .gacha: return "sparkles"
        case .roster: return "person.3"
        case .equipment: return "shield.lefthalf.filled"
        case .progress: return "chart.bar.doc.horizontal"
        case .coupon: return "gift"
        }
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var selectedSection: DashboardSection = .overview
    @Published private(set) var activeAccount: SavedAccount?
    @Published private(set) var allAccounts: [SavedAccount] = []
    @Published private(set) var snapshot: AccountSnapshot?
    @Published private(set) var summary: DashboardSummary?
    @Published private(set) var catalog: GameDataCatalog?
    @Published private(set) var catalogStatus = "尚未加载游戏词典"
    @Published private(set) var diagnosis: AccountDiagnosis?
    @Published private(set) var enrichedChars: [EnrichedCharacter] = []
    @Published private(set) var enrichedCostumes: [EnrichedCostume] = []
    @Published private(set) var enrichedEquips: [EnrichedEquipment] = []
    @Published private(set) var archivedGachaLogs: [GachaLogRecord] = []
    @Published private(set) var totalArchivedGachaBatches = 0

    @Published private(set) var gameRunning = false
    @Published private(set) var syncing = false
    @Published private(set) var syncStage = ""
    @Published private(set) var syncError: String?
    @Published private(set) var syncNotice: String?
    @Published var confirmingForceSync = false

    @Published private(set) var publicCDKs: [PublicCDKItem] = []
    @Published private(set) var loadingCDKs = false
    @Published private(set) var redeemedCDKs: [CouponRedeemResult] = []
    @Published var manualCDK = ""
    @Published var manualNickname = ""
    @Published private(set) var redeeming = false
    @Published private(set) var redeemNotice: String?

    @Published var gachaSearchText = ""
    @Published var rosterTab = 0
    @Published var rosterSearchText = ""
    @Published var equipFilter = 0
    @Published var equipSortMode = 0
    @Published var equipSearchText = ""
    @Published var diagnosisPackFilter = 0

    private let tokenStore = SharedTokenStore()
    private let snapshotStore = SnapshotStore()
    private let gameClient = BD2GameClient()
    private let couponClient = CouponClient()
    private var lastSyncStartedAt: Date?
    private var loadingCatalog = false

    func updateGameStatus() {
        gameRunning = GamePreferenceBridge.isGameRunning()
    }

    func reloadSession() {
        updateGameStatus()
        loadCatalogIfNeeded()
        do {
            _ = try tokenStore.importFromGameIfNeeded()
            let vault = try tokenStore.load()
            allAccounts = vault.accounts
            activeAccount = vault.activeAccount
        } catch {
            syncError = error.localizedDescription
        }
        loadLocalAccountData()
    }

    func loadCatalogIfNeeded() {
        guard catalog == nil, !loadingCatalog else { return }
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL() else {
            catalogStatus = "未检测到 BD2Game.app，显示原始 ID"
            return
        }
        loadingCatalog = true
        catalogStatus = "正在解析本地游戏词典…"
        Task { [weak self] in
            let loaded: Result<GameDataCatalog, Error> = await Task.detached(priority: .userInitiated) {
                Result { try GameDataLoader.loadCatalog(gameURL: gameURL) }
            }.value
            guard let self else { return }
            self.loadingCatalog = false
            switch loaded {
            case .success(let cat):
                self.catalog = cat
                self.catalogStatus = "已加载本地游戏词典（角色 \(cat.charsById.count) · 服装 \(cat.costumesById.count) · 装备 \(cat.equipsById.count)）"
                self.recomputeAnalytics()
            case .failure(let err):
                self.catalogStatus = "词典未就绪（\(err.localizedDescription)）"
            }
        }
    }

    private func recomputeAnalytics() {
        guard let snapshot else {
            diagnosis = nil
            enrichedChars = []
            enrichedCostumes = []
            enrichedEquips = []
            return
        }
        diagnosis = DiagnosisEngine.analyze(snapshot: snapshot, catalog: catalog)
        let roster = RosterAnalyzer.analyze(snapshot: snapshot, catalog: catalog)
        enrichedChars = roster.characters
        enrichedCostumes = roster.costumes
        enrichedEquips = roster.equipments
    }

    func loadLocalAccountData() {
        guard let account = activeAccount else {
            snapshot = nil
            summary = nil
            archivedGachaLogs = []
            totalArchivedGachaBatches = 0
            redeemedCDKs = []
            recomputeAnalytics()
            return
        }
        if let nick = account.nickname, !nick.isEmpty, manualNickname.isEmpty {
            manualNickname = nick
        }
        guard let ownerIndex = account.ownerIndex else {
            snapshot = nil
            summary = nil
            archivedGachaLogs = []
            totalArchivedGachaBatches = 0
            redeemedCDKs = []
            recomputeAnalytics()
            return
        }
        do {
            if let loaded = try snapshotStore.loadSnapshot(ownerIndex: ownerIndex) {
                snapshot = loaded
                summary = AccountAnalytics.summarize(snapshot: loaded)
                if manualNickname.isEmpty || manualNickname != loaded.profile.nickname {
                    manualNickname = loaded.profile.nickname
                }
            } else {
                snapshot = nil
                summary = nil
            }
            let archive = GachaArchive(ownerIndex: ownerIndex, store: snapshotStore)
            archivedGachaLogs = try archive.loadAll(limit: 500)
            totalArchivedGachaBatches = try archive.count()
            redeemedCDKs = try snapshotStore.loadRedeemedCDKs(ownerIndex: ownerIndex)
        } catch {
            syncError = error.localizedDescription
        }
        recomputeAnalytics()
    }

    func requestSync() {
        updateGameStatus()
        guard !syncing else { return }
        if gameRunning {
            confirmingForceSync = true
            return
        }
        performSync(force: false)
    }

    func performSync(force: Bool) {
        guard !syncing else { return }
        guard let account = activeAccount else {
            syncError = "当前未登录账号，请先在 BD2 Launcher 中登录。"
            return
        }
        if !force, let last = lastSyncStartedAt, Date().timeIntervalSince(last) < 60 {
            let remain = Int(60 - Date().timeIntervalSince(last))
            syncError = "为保护账号安全，请等待 \(max(1, remain)) 秒后再同步。"
            return
        }
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL() else {
            syncError = "未找到已安装的 BD2Game.app，无法读取官方客户端协议参数。"
            return
        }

        syncing = true
        syncError = nil
        syncNotice = nil
        syncStage = "准备同步…"
        lastSyncStartedAt = Date()

        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.gameClient.syncSnapshot(
                    accessToken: account.accessToken,
                    gameURL: gameURL
                ) { [weak self] stage in
                    Task { @MainActor in self?.syncStage = stage }
                }
                try snapshotStore.saveSnapshot(result)
                let archive = GachaArchive(ownerIndex: result.profile.ownerIndex, store: snapshotStore)
                let newBatches = try archive.merge(result.gachaLogs)
                try tokenStore.updateAccountProfile(
                    id: account.id,
                    ownerIndex: result.profile.ownerIndex,
                    nickname: result.profile.nickname,
                    titleId: result.profile.titleId,
                    syncedAt: result.syncedAt
                )
                reloadSession()
                syncNotice = "同步完成（\(result.profile.nickname)），新增抽卡批次 \(newBatches) 条。"
            } catch {
                syncError = error.localizedDescription
            }
            syncing = false
            syncStage = ""
        }
    }

    func switchAccount(id: String) {
        updateGameStatus()
        guard !gameRunning else {
            syncError = "游戏正在运行中，请先退出游戏再切换账号。"
            return
        }
        do {
            let next = try tokenStore.switchActiveAccount(id: id, syncToGame: true)
            activeAccount = next
            manualNickname = next.nickname ?? ""
            syncError = nil
            syncNotice = "已切换到 \(next.displayName)，启动游戏将自动使用该账号。"
            reloadSession()
        } catch {
            syncError = error.localizedDescription
        }
    }

    func openLauncher() {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: "local.bd2.starter").first(where: { !$0.isTerminated }) {
            running.activate(options: [.activateAllWindows])
            return
        }
        guard let url = GamePreferenceBridge.findAppURL(named: "BD2Launcher") else {
            syncError = "未找到 BD2Launcher.app。"
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, err in
            if let err {
                Task { @MainActor in self?.syncError = "无法打开 BD2Launcher：\(err.localizedDescription)" }
            }
        }
    }

    func launchGame() {
        updateGameStatus()
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: GamePreferenceBridge.gameBundleId)
            .first(where: { !$0.isTerminated && $0.executableURL?.lastPathComponent != "BD2ResetLogin" }) {
            running.activate(options: [.activateAllWindows])
            return
        }
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL() else {
            syncError = "未找到 BD2Game.app，请先通过 BD2Launcher 安装或选择游戏。"
            return
        }
        do {
            try tokenStore.ensureGameSyncedWithActiveAccount()
        } catch {
            syncError = error.localizedDescription
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: gameURL, configuration: config) { [weak self] _, err in
            Task { @MainActor in
                if let err {
                    self?.syncError = "启动游戏失败：\(err.localizedDescription)"
                } else {
                    self?.updateGameStatus()
                }
            }
        }
    }

    // MARK: - CDK

    func loadPublicCDKs() {
        guard !loadingCDKs else { return }
        loadingCDKs = true
        Task {
            do {
                publicCDKs = try await couponClient.fetchPublicCDKList()
            } catch {
                redeemNotice = error.localizedDescription
            }
            loadingCDKs = false
        }
    }

    func redeemCDK(_ code: String) {
        let targetCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = !manualNickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? manualNickname
            : (snapshot?.profile.nickname ?? activeAccount?.nickname ?? "")
        guard !targetCode.isEmpty else {
            redeemNotice = "请输入要兑换的 CDK。"
            return
        }
        guard !redeeming else { return }
        redeeming = true
        redeemNotice = nil
        Task {
            do {
                let res = try await couponClient.redeem(nickname: nickname, code: targetCode)
                if let ownerIndex = snapshot?.profile.ownerIndex ?? activeAccount?.ownerIndex {
                    redeemedCDKs = try snapshotStore.appendRedeemedCDK(res, ownerIndex: ownerIndex)
                } else {
                    redeemedCDKs.insert(res, at: 0)
                }
                redeemNotice = "\(res.code)：\(res.message)"
                if targetCode.caseInsensitiveCompare(manualCDK.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame {
                    manualCDK = ""
                }
            } catch {
                redeemNotice = error.localizedDescription
            }
            redeeming = false
        }
    }
}
