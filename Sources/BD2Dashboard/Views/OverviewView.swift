import BD2Account
import SwiftUI

struct OverviewView: View {
    @ObservedObject var model: DashboardModel

    private let gridColumns = [
        GridItem(.adaptive(minimum: 170), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                accountHeaderCard

                if let snapshot = model.snapshot, let summary = model.summary {
                    if let diag = model.diagnosis {
                        diagnosisHighlightCard(diag)
                    }

                    sectionTitle("核心资源")
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        MetricCard(
                            title: "总钻石",
                            value: "\(snapshot.profile.totalJewelry)",
                            subtitle: "免费 \(snapshot.profile.freeJewelry) · 付费 \(snapshot.profile.jewelry)"
                        )
                        MetricCard(
                            title: "持有抽抽乐券",
                            value: "\(model.diagnosis?.ownedDrawTickets ?? 0)",
                            subtitle: "资源背包当前数量"
                        )
                        MetricCard(title: "金币", value: "\(snapshot.profile.gold)")
                        MetricCard(title: "希望粉末", value: "\(snapshot.profile.hopePowder)")
                        MetricCard(title: "抽卡点数", value: "\(snapshot.profile.mileage)", subtitle: "装备抽卡点数 \(snapshot.profile.equipMileage)")
                        MetricCard(title: "恶魔城币", value: "\(snapshot.profile.evilCastleCoin)")
                        MetricCard(title: "公会币", value: "\(snapshot.profile.guildCoin)")
                        MetricCard(title: "镜中之战勋章", value: "\(snapshot.profile.medal)", subtitle: "入场券 \(snapshot.profile.pvpTicket)")
                    }

                    if !model.enrichedChars.isEmpty {
                        HStack {
                            sectionTitle("主力练度 Top 5")
                            Spacer()
                            Button("查看全部角色 →") { model.selectedSection = .roster }
                                .buttonStyle(.link)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                            ForEach(model.enrichedChars.prefix(5)) { ch in
                                characterMiniCard(ch)
                            }
                        }
                    }

                    sectionTitle("练度与进度概览")
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        MetricCard(title: "拥有角色", value: "\(snapshot.chars.count)")
                        MetricCard(
                            title: "拥有服装",
                            value: "\(snapshot.costumes.count)",
                            subtitle: "满破(+5) \(summary.maxUpgradeCostumes) 件"
                        )
                        MetricCard(
                            title: "持有装备",
                            value: "\(snapshot.equips.count)",
                            subtitle: "已穿戴 \(summary.equippedCount) · 已锁定 \(summary.lockedEquipCount)"
                        )
                        MetricCard(
                            title: "卡带进度",
                            value: "\(summary.completedPacks) / \(summary.totalPacks)",
                            subtitle: "图鉴解锁 \(summary.unlockedPictorials) 条"
                        )
                        MetricCard(
                            title: "累计服装抽卡",
                            value: "\(summary.totalCostumeDraws)",
                            subtitle: String(format: "5★ %.2f%% · UP %.1f%%", summary.costumeFiveStarRate, summary.costumePickupRate)
                        )
                        MetricCard(
                            title: "本地归档流水",
                            value: "\(model.totalArchivedGachaBatches) 批",
                            subtitle: "客户端版本 \(snapshot.appVersion)"
                        )
                    }

                    sectionTitle("只读接口覆盖情况")
                    endpointCoverageGrid(snapshot.endpointBytes)
                } else {
                    EmptySnapshotPrompt(
                        title: "暂无该账号的本地数据快照",
                        message: "已绑定并复用本机 Token。点击下方按钮拉取一次只读账号数据（游戏运行中建议退出游戏后再同步）。",
                        onSync: model.requestSync
                    )
                    .frame(minHeight: 280)
                }
            }
            .padding(24)
        }
    }

    private var accountHeaderCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 56, height: 56)
                Text(String((model.snapshot?.profile.nickname ?? model.activeAccount?.displayName ?? "B").prefix(1)))
                    .font(.title.bold())
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(model.snapshot?.profile.nickname ?? model.activeAccount?.displayName ?? "未知账号")
                        .font(.title2.bold())
                    if let acc = model.activeAccount {
                        Text(acc.providerLabel)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    }
                    if let titleId = model.snapshot?.profile.titleId ?? model.activeAccount?.titleId, titleId > 0 {
                        Text(model.catalog?.titleName(for: titleId) ?? "称号 #\(titleId)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                            .foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 14) {
                    if let ownerIndex = model.snapshot?.profile.ownerIndex ?? model.activeAccount?.ownerIndex {
                        Text("UID: \(ownerIndex)").monospacedDigit()
                    }
                    if let syncedAt = model.snapshot?.syncedAt ?? model.activeAccount?.lastSyncAt {
                        Text("上次同步：\(Self.dateFormatter.string(from: syncedAt))")
                    } else {
                        Text("尚未同步游戏服数据")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                if !model.catalogStatus.isEmpty {
                    Text(model.catalogStatus)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                Button("立即同步") { model.requestSync() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.syncing)
                Button("前往 CDK 兑换") { model.selectedSection = .coupon }
                    .buttonStyle(.link)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func diagnosisHighlightCard(_ diag: AccountDiagnosis) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label("账号可挖常驻资源诊断", systemImage: "sparkles.rectangle.stack")
                    .font(.headline)
                Text("基于主线/故事/角色卡带未领取首通奖励测算（含 200 钻/抽折算）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 20) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("剩余免费钻").font(.caption2).foregroundStyle(.secondary)
                    Text("\(diag.remainingFreeDiamonds)").font(.headline.bold()).monospacedDigit()
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("剩余抽卡券").font(.caption2).foregroundStyle(.secondary)
                    Text("\(diag.remainingDrawTickets)").font(.headline.bold()).monospacedDigit()
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text("折合可挖总抽数").font(.caption2).foregroundStyle(.secondary)
                    Text("\(diag.equivalentTotalDraws) 抽")
                        .font(.title3.bold())
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                }
            }
            Button("账号诊断详情") {
                model.selectedSection = .progress
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor.opacity(0.25), lineWidth: 1))
    }

    private func characterMiniCard(_ ch: EnrichedCharacter) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ch.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text("Lv.\(ch.record.level)")
                    .font(.caption.bold())
                    .monospacedDigit()
            }
            HStack(spacing: 6) {
                Text(ch.elementName)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                if ch.grade > 0 {
                    Text("\(ch.grade)★")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("服装 \(ch.ownedCostumes.count) · +\(ch.maxCostumePlus)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(ch.currentCostumeName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let avg = ch.averageEquipScore {
                Text("穿戴 \(ch.equippedItems.count) 件 · 均分 \(avg)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                Text("暂未穿戴装备")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func endpointCoverageGrid(_ bytesMap: [String: Int]) -> some View {
        let sorted = bytesMap.sorted { $0.key < $1.key }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 8)], spacing: 8) {
            ForEach(sorted, id: \.key) { name, size in
                HStack {
                    Image(systemName: size >= 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(size >= 0 ? .green : .orange)
                        .font(.caption)
                    Text(name)
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Text(size >= 0 ? "\(size)B" : "跳过")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f
    }()
}
