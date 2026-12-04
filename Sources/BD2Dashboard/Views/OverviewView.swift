import BD2Account
import SwiftUI

struct OverviewView: View {
    @ObservedObject var model: DashboardModel

    private let graduationColumns = [
        GridItem(.adaptive(minimum: 122, maximum: 155), spacing: 12)
    ]

    private let currencyColumns = [
        GridItem(.adaptive(minimum: 165), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                gamekeeHeaderCard

                cdkRewardStrip

                if let snapshot = model.snapshot, let summary = model.summary {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 22) {
                            subTabButton(title: "毕业面板", tag: 0)
                            subTabButton(title: "抽卡数据", tag: 1)
                            subTabButton(title: "核心资源", tag: 2)
                            Spacer()
                            if let diag = model.diagnosis {
                                Text("可挖常驻 \(diag.equivalentTotalDraws) 抽")
                                    .font(.caption.bold())
                                    .foregroundStyle(GameKeeTheme.brandBlue)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.bottom, 2)

                        if model.overviewSubTab == 0 {
                            graduationPanel(snapshot: snapshot)
                        } else if model.overviewSubTab == 1 {
                            gachaOverviewPanel(snapshot: snapshot, summary: summary)
                        } else {
                            currencyGridPanel(snapshot: snapshot)
                        }
                    }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 12).fill(GameKeeTheme.cardBackground))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                } else {
                    EmptySnapshotPrompt(
                        title: "暂无该账号的本地数据快照",
                        message: "已绑定并复用本机 Token。点击下方按钮拉取一次只读账号数据（游戏运行中建议退出游戏后再同步）。",
                        onSync: model.requestSync
                    )
                    .frame(minHeight: 260)
                }
            }
            .padding(22)
        }
    }

    // MARK: - GameKee Top Header

    private var gamekeeHeaderCard: some View {
        let portraitSprite: String? = {
            if let pid = model.snapshot?.profile.portraitCostumeId, pid > 0,
               let spr = model.catalog?.costumePortraitSprite(for: pid) {
                return spr
            }
            return model.enrichedChars.first?.portraitSpriteName
        }()
        let titleId = model.snapshot?.profile.titleId ?? model.activeAccount?.titleId ?? 0
        let titleName = titleId > 0 ? (model.catalog?.titleName(for: titleId) ?? "称号 #\(titleId)") : nil

        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(GameKeeTheme.rarityGradient(grade: 5, maxGrade: 5))
                GameSpriteImage(store: model.assetStore, spriteName: portraitSprite, fallbackSymbol: "person.crop.square.fill", contentMode: .fill)
                    .frame(width: 78, height: 78)
                    .clipped()
            }
            .frame(width: 78, height: 78)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.28), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(model.snapshot?.profile.nickname ?? model.activeAccount?.displayName ?? "未知账号")
                        .font(.title2.bold())
                    if let acc = model.activeAccount {
                        Text(acc.providerLabel)
                            .font(.caption2)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    if let uid = model.snapshot?.profile.ownerIndex ?? model.activeAccount?.ownerIndex {
                        Text("UID \(uid)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                if let titleName {
                    TitleRibbonBadge(title: titleName, store: model.assetStore, accentSpriteName: portraitSprite)
                }

                HStack(spacing: 14) {
                    Button("账号管理") { model.openLauncher() }
                        .buttonStyle(.plain)
                        .underline()
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("CDK自动兑换") { model.selectedSection = .coupon }
                        .buttonStyle(.plain)
                        .underline()
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("立即同步") { model.requestSync() }
                        .buttonStyle(.plain)
                        .underline()
                        .font(.caption)
                        .foregroundStyle(GameKeeTheme.brandBlue)
                        .disabled(model.syncing)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                Button {
                    model.selectedSection = .progress
                } label: {
                    Text("账号诊断")
                        .font(.callout.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.brandBlue))
                }
                .buttonStyle(.plain)

                if let syncedAt = model.snapshot?.syncedAt ?? model.activeAccount?.lastSyncAt {
                    Text(relativeUpdateString(from: syncedAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("尚未同步")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 12).fill(GameKeeTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Horizontal CDK Strip (GameKee style)

    private var cdkRewardStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.publicCDKs.isEmpty {
                HStack(spacing: 10) {
                    Text("最新 CDK 兑换墙（\(model.publicCDKs.count)）")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(model.redeeming ? "兑换中…" : "全部一键兑换") {
                        model.redeemAllPendingCDKs()
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.redeeming)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.publicCDKs.prefix(12)) { item in
                            let log = model.redeemedCDKs.first { $0.code.caseInsensitiveCompare(item.code) == .orderedSame }
                            let isDone = log.map { $0.success || $0.errorName == "AlreadyUsed" } ?? false
                            CDKRewardCard(
                                store: model.assetStore,
                                item: item,
                                isRedeemed: isDone,
                                isRedeeming: model.redeeming,
                                onRedeem: { model.redeemCDK(item.code) },
                                onCopy: { model.copyCDKCode(item.code) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                HStack {
                    Image(systemName: "gift")
                        .foregroundStyle(.secondary)
                    Text(model.loadingCDKs ? "正在拉取最新 CDK 奖励墙…" : "公开 CDK 列表暂未加载")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新 CDK") { model.loadPublicCDKs() }
                        .font(.caption)
                        .buttonStyle(.link)
                        .disabled(model.loadingCDKs)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.cardBackground))
            }

            if let notice = model.redeemNotice {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(GameKeeTheme.brandBlue)
                        .font(.caption)
                    Text(notice)
                        .font(.caption)
                        .textSelection(.enabled)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(GameKeeTheme.brandBlue.opacity(0.1)))
            }
        }
    }

    // MARK: - Sub Tabs

    private func subTabButton(title: String, tag: Int) -> some View {
        let selected = model.overviewSubTab == tag
        return Button {
            model.overviewSubTab = tag
        } label: {
            Text(title)
                .font(.headline)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private func graduationPanel(snapshot: AccountSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.enrichedChars.isEmpty {
                Text("暂无角色练度数据").font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: graduationColumns, spacing: 12) {
                    ForEach(model.enrichedChars.prefix(10)) { ch in
                        VStack(spacing: 8) {
                            CharacterPortraitBox(
                                store: model.assetStore,
                                spriteName: ch.portraitSpriteName,
                                grade: max(3, ch.grade),
                                elementSpriteName: ch.elementIconSpriteName,
                                plusLevel: ch.maxCostumePlus,
                                charLevel: ch.record.level,
                                size: 112,
                                cornerRadius: 8
                            )

                            VStack(spacing: 3) {
                                Text(ch.name)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                HStack {
                                    Text(ch.primaryStatLabel)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(ch.primaryStatValue)")
                                        .bold()
                                        .monospacedDigit()
                                }
                                .font(.caption2)

                                HStack {
                                    Text("暴伤")
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(ch.critDmgFormatted)
                                        .bold()
                                        .monospacedDigit()
                                }
                                .font(.caption2)
                            }
                            .frame(width: 112)
                        }
                    }
                }

                Button {
                    model.selectedSection = .roster
                } label: {
                    Text("查看我的英雄练度（\(snapshot.chars.count) 名角色 · \(snapshot.costumes.count) 件服装）")
                        .font(.callout.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.brandBlue))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func gachaOverviewPanel(snapshot: AccountSnapshot, summary: DashboardSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: currencyColumns, spacing: 10) {
                MetricCard(
                    title: "累计服装抽卡",
                    value: "\(summary.totalCostumeDraws)",
                    subtitle: String(format: "5★ %.2f%% · UP %.1f%%", summary.costumeFiveStarRate, summary.costumePickupRate),
                    assetStore: model.assetStore,
                    iconSpriteName: "icon_resource40002_79"
                )
                MetricCard(
                    title: "累计装备抽卡",
                    value: "\(summary.totalEquipDraws)",
                    subtitle: "5★专武 \(summary.fiveStarEquip4Draws) · UP \(summary.fiveStarPickupEquip4Draws)",
                    assetStore: model.assetStore,
                    iconSpriteName: "currency_equipmileage_l_446"
                )
                MetricCard(
                    title: "持有抽抽乐券",
                    value: "\(model.diagnosis?.ownedDrawTickets ?? 0)",
                    subtitle: "总钻石 \(snapshot.profile.totalJewelry)",
                    assetStore: model.assetStore,
                    iconSpriteName: "currency_dia1_3"
                )
                MetricCard(
                    title: "抽卡点数 / 希望粉末",
                    value: "\(snapshot.profile.mileage) / \(snapshot.profile.hopePowder)",
                    subtitle: "本地归档 \(model.totalArchivedGachaBatches) 批",
                    assetStore: model.assetStore,
                    iconSpriteName: "currency_hopepowder_l_17"
                )
            }

            if !model.archivedGachaLogs.isEmpty {
                Text("最近抽卡记录").font(.subheadline.bold())
                ForEach(model.archivedGachaLogs.prefix(5)) { log in
                    HStack(spacing: 10) {
                        Text(model.catalog?.gachaGroupName(for: log.gachaGroupId) ?? "卡池 #\(log.gachaGroupId)")
                            .font(.caption.bold())
                            .lineLimit(1)
                            .frame(width: 190, alignment: .leading)
                        HStack(spacing: 4) {
                            ForEach(Array(log.rewards.costumeIds.prefix(6).enumerated()), id: \.offset) { _, cid in
                                GameSpriteImage(
                                    store: model.assetStore,
                                    spriteName: model.catalog?.costumeIconSprite(for: cid),
                                    fallbackSymbol: "person.fill",
                                    contentMode: .fill
                                )
                                .frame(width: 26, height: 26)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            ForEach(Array(log.rewards.equipIds.prefix(4).enumerated()), id: \.offset) { _, eid in
                                GameSpriteImage(
                                    store: model.assetStore,
                                    spriteName: model.catalog?.equipIconSprite(for: eid),
                                    fallbackSymbol: "shield.fill",
                                    contentMode: .fit
                                )
                                .frame(width: 26, height: 26)
                            }
                        }
                        Spacer()
                        Text("\(log.gachaCount)连")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Button {
                model.selectedSection = .gacha
            } label: {
                Text("进入完整抽卡分析")
                    .font(.callout.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.brandBlue))
            }
            .buttonStyle(.plain)
        }
    }

    private func currencyGridPanel(snapshot: AccountSnapshot) -> some View {
        let p = snapshot.profile
        let items: [(String, Int64, String)] = [
            ("总钻石", p.totalJewelry, model.catalog?.currencyIconSprite(forType: 3) ?? "currency_dia1_3"),
            ("免费钻石", p.freeJewelry, "currency_dia1_3"),
            ("付费钻石", p.jewelry, "currency_dia1_3"),
            ("抽抽乐券", Int64(model.diagnosis?.ownedDrawTickets ?? 0), "icon_resource40002_79"),
            ("金币", p.gold, model.catalog?.currencyIconSprite(forType: 4) ?? "currency_gold1_6"),
            ("希望粉末", Int64(p.hopePowder), model.catalog?.currencyIconSprite(forType: 22) ?? "currency_hopepowder_l_17"),
            ("抽卡点数(金线)", Int64(p.mileage), model.catalog?.currencyIconSprite(forType: 20) ?? "currency_mileage_l_15"),
            ("魔王币", Int64(p.evilCastleCoin), model.catalog?.currencyIconSprite(forType: 18) ?? "currency_evilcastlecoin1_12"),
            ("佣兵联盟证书", p.guildCoin, model.catalog?.currencyIconSprite(forType: 39) ?? "currency_guildcoin_l_136"),
            ("斗魂奖牌", Int64(p.medal), model.catalog?.currencyIconSprite(forType: 16) ?? "currency_pvpmedal1_12"),
            ("精炼痕迹", p.equipMileage, model.catalog?.currencyIconSprite(forType: 68) ?? "currency_equipmileage_l_446"),
            ("鎏光金币", Int64(p.colosseumCoin), model.catalog?.currencyIconSprite(forType: 60) ?? "currency_colosseumexchange_l_352"),
            ("幸运银币", Int64(p.fishingCoin), model.catalog?.currencyIconSprite(forType: 54) ?? "currency_fishingexchange_l_344"),
            ("餐厅币", p.cafeteriaCoin, "currency_decoexchage_l_272"),
            ("网络币", p.miniGameCoin, model.catalog?.currencyIconSprite(forType: 43) ?? "currency_survivalcoin_l_182")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                ItemTileCard(
                    store: model.assetStore,
                    spriteName: entry.2,
                    name: entry.0,
                    countText: compactCount(entry.1)
                )
            }
        }
    }

    private func compactCount(_ value: Int64) -> String {
        if value >= 100_000_000 { return String(format: "%.1f亿", Double(value) / 100_000_000.0) }
        if value >= 100_000 { return String(format: "%.1fw", Double(value) / 10_000.0) }
        return "\(value)"
    }

    private func relativeUpdateString(from date: Date) -> String {
        let secs = Int(Date().timeIntervalSince(date))
        if secs < 60 { return "刚刚更新" }
        if secs < 3600 { return "\(secs / 60)分钟前更新" }
        if secs < 86400 { return "\(secs / 3600)小时前更新" }
        return "\(secs / 86400)天前更新"
    }
}
