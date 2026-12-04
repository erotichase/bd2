import BD2Account
import SwiftUI

struct GachaView: View {
    @ObservedObject var model: DashboardModel

    private var filteredLogs: [GachaLogRecord] {
        let logs = model.archivedGachaLogs
        let q = model.gachaSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return logs }
        return logs.filter { log in
            if String(log.gachaGroupId).contains(q) || String(log.gachaId).contains(q) {
                return true
            }
            if let cat = model.catalog {
                if cat.gachaGroupName(for: log.gachaGroupId).lowercased().contains(q) { return true }
                if log.rewards.costumeIds.contains(where: { cat.costumeDisplayName(for: $0).lowercased().contains(q) }) { return true }
                if log.rewards.equipIds.contains(where: { cat.equipName(for: $0).lowercased().contains(q) }) { return true }
            }
            return log.rewards.costumeIds.contains(where: { String($0).contains(q) })
                || log.rewards.equipIds.contains(where: { String($0).contains(q) })
        }
    }

    var body: some View {
        if let snapshot = model.snapshot, let summary = model.summary {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("服务端累计抽卡统计").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                        MetricCard(
                            title: "服装总抽数",
                            value: "\(summary.totalCostumeDraws)",
                            assetStore: model.assetStore,
                            iconSpriteName: "icon_resource40002_79"
                        )
                        MetricCard(
                            title: "5★ 服装",
                            value: "\(summary.fiveStarCostumeDraws)",
                            subtitle: String(format: "出金率 %.2f%%", summary.costumeFiveStarRate),
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_dia1_3"
                        )
                        MetricCard(
                            title: "UP 服装",
                            value: "\(summary.fiveStarPickupCostumeDraws)",
                            subtitle: String(format: "不歪率 %.1f%%", summary.costumePickupRate),
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_mileage_l_15"
                        )
                        MetricCard(
                            title: "4★ / 3★ 服装",
                            value: "\(summary.fourStarCostumeDraws) / \(summary.threeStarCostumeDraws)",
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_hopepowder_l_17"
                        )
                        MetricCard(
                            title: "装备总抽数",
                            value: "\(summary.totalEquipDraws)",
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_equipmileage_l_446"
                        )
                        MetricCard(
                            title: "5★ 专武 / UP",
                            value: "\(summary.fiveStarEquip4Draws) / \(summary.fiveStarPickupEquip4Draws)",
                            assetStore: model.assetStore,
                            iconSpriteName: "icon_equipment1_1"
                        )
                    }

                    if !snapshot.gachaUsers.isEmpty {
                        Text("当前卡池进度与点数").font(.headline)
                        VStack(spacing: 6) {
                            ForEach(snapshot.gachaUsers) { pool in
                                HStack {
                                    Text(model.catalog?.gachaGroupName(for: pool.groupId) ?? "卡池组 #\(pool.groupId)")
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                    Text("#\(pool.groupId)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    Spacer()
                                    Text("累计 \(pool.totalBuyCount) 抽")
                                        .font(.callout)
                                        .monospacedDigit()
                                    Text("点数 \(pool.point)")
                                        .font(.callout)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .frame(width: 90, alignment: .trailing)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.cardBackground))
                            }
                        }
                    }

                    HStack {
                        Text("本地 SQLite 永久抽卡归档（共 \(model.totalArchivedGachaBatches) 条记录）")
                            .font(.headline)
                        Spacer()
                        TextField("搜索卡池、服装或装备名称…", text: $model.gachaSearchText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                    }

                    if filteredLogs.isEmpty {
                        Text("暂无匹配的抽卡流水记录。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else {
                        LazyVStack(spacing: 8) {
                            ForEach(filteredLogs) { log in
                                gachaLogCard(log)
                            }
                        }
                    }
                }
                .padding(22)
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步抽卡数据",
                message: "首次同步后，抽卡流水会自动写入本地 SQLite 数据库永久保存，不再受服务端窗口限制。",
                onSync: model.requestSync
            )
        }
    }

    private func gachaLogCard(_ log: GachaLogRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.catalog?.gachaGroupName(for: log.gachaGroupId) ?? "卡池 #\(log.gachaGroupId)")
                    .font(.callout.bold())
                    .lineLimit(1)
                Text("\(log.gachaCount) 连")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(GameKeeTheme.brandBlue.opacity(0.16)))
                    .foregroundStyle(GameKeeTheme.brandBlue)
                Spacer()
                Text(Self.formatUnixMillis(log.logTime))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if !log.rewards.costumeIds.isEmpty || !log.rewards.equipIds.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(log.rewards.costumeIds.enumerated()), id: \.offset) { _, cid in
                            VStack(spacing: 3) {
                                GameSpriteImage(
                                    store: model.assetStore,
                                    spriteName: model.catalog?.costumeIconSprite(for: cid)
                                        ?? model.catalog?.costumePortraitSprite(for: cid),
                                    fallbackSymbol: "person.fill",
                                    contentMode: .fill
                                )
                                .frame(width: 46, height: 46)
                                .background(RoundedRectangle(cornerRadius: 6).fill(GameKeeTheme.rarityGradient(grade: 5)))
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                                Text(model.catalog?.costumeName(for: cid) ?? "#\(cid)")
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .frame(width: 56)
                            }
                        }
                        ForEach(Array(log.rewards.equipIds.enumerated()), id: \.offset) { _, eid in
                            let eqDesign = model.catalog?.equipsById[eid]
                            VStack(spacing: 3) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(GameKeeTheme.rarityGradient(grade: eqDesign?.grade ?? 3, maxGrade: 4))
                                    GameSpriteImage(
                                        store: model.assetStore,
                                        spriteName: model.catalog?.equipIconSprite(for: eid),
                                        fallbackSymbol: "shield.fill",
                                        contentMode: .fit
                                    )
                                    .padding(4)
                                }
                                .frame(width: 46, height: 46)

                                Text(eqDesign?.name ?? "#\(eid)")
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .frame(width: 56)
                            }
                        }
                    }
                }
            } else {
                Text(rewardSummaryText(log.rewards))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("批次 #\(log.gachaId) · 获得点数 +\(log.getPoint)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func rewardSummaryText(_ rewards: GachaRewardSummary) -> String {
        var parts: [String] = []
        if !rewards.costumeIds.isEmpty {
            let names = rewards.costumeIds.map { id in
                model.catalog?.costumeDisplayName(for: id) ?? "#\(id)"
            }
            parts.append("服装: \(names.joined(separator: "、"))")
        }
        if !rewards.equipIds.isEmpty {
            let names = rewards.equipIds.map { id in
                model.catalog?.equipName(for: id) ?? "#\(id)"
            }
            parts.append("装备: \(names.joined(separator: "、"))")
        }
        if !rewards.charIds.isEmpty {
            let names = rewards.charIds.map { id in
                model.catalog?.charName(forCharId: id) ?? "#\(id)"
            }
            parts.append("角色: \(names.joined(separator: "、"))")
        }
        if !rewards.itemIds.isEmpty {
            parts.append("副产物道具(\(rewards.itemIds.count))")
        }
        return parts.isEmpty ? "共获得 \(rewards.totalCount) 项" : parts.joined(separator: " | ")
    }

    private static func formatUnixMillis(_ raw: Int64) -> String {
        let seconds = raw > 10_000_000_000 ? TimeInterval(raw) / 1000.0 : TimeInterval(raw)
        return dateFormatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()
}
