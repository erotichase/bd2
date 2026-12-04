import BD2Account
import SwiftUI

struct EquipmentView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let snapshot = model.snapshot {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Picker("筛选", selection: $model.equipFilter) {
                        Text("全部 (\(snapshot.equips.count))").tag(0)
                        Text("已穿戴").tag(1)
                        Text("已锁定").tag(2)
                        Text("专武").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 280)

                    Picker("排序", selection: $model.equipSortMode) {
                        Text("评分").tag(0)
                        Text("强化").tag(1)
                        Text("品质").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 185)

                    Spacer()

                    TextField("搜索装备 / 穿戴角色 / 部位…", text: $model.equipSearchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(filteredEquips()) { eq in
                            equipRow(eq)
                        }
                    }
                    .padding(22)
                }
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步装备数据",
                message: "点击同步即可读取持有装备的强化等级、精炼评级、图标与主副词条数值。",
                onSync: model.requestSync
            )
        }
    }

    private func equipRow(_ eq: EnrichedEquipment) -> some View {
        HStack(alignment: .center, spacing: 14) {
            EquipmentIconBox(store: model.assetStore, equip: eq, size: 68)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(eq.name)
                        .font(.headline)
                    Text(eq.slotLabel)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    if let exc = eq.exclusiveCharName {
                        Text("专武·\(exc)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.15)))
                            .foregroundStyle(.purple)
                    }
                    if let wearer = eq.equippedByCharName {
                        Text("穿戴：\(wearer)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.green.opacity(0.15)))
                            .foregroundStyle(.green)
                    }
                }

                let mainText = eq.mainStats.map { "\($0.name) \($0.formattedValue)" }.joined(separator: "  ·  ")
                let subText = eq.subStats.map { "\($0.name) \($0.formattedValue)" }.joined(separator: "  ·  ")
                if !mainText.isEmpty {
                    Text("主词条：\(mainText)")
                        .font(.caption)
                }
                if !subText.isEmpty {
                    Text("副词条：\(subText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let priv = eq.privateStat {
                    Text("专属词条：\(priv.name) \(priv.formattedValue)")
                        .font(.caption)
                        .foregroundStyle(.purple)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 5) {
                Text("评分 \(eq.score)")
                    .font(.callout.bold())
                    .monospacedDigit()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(scoreColor(eq.score).opacity(0.16)))
                    .foregroundStyle(scoreColor(eq.score))
                Text("精炼 \(eq.rankLetters)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text("#\(eq.record.equipId)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 85 { return .orange }
        if score >= 70 { return .green }
        if score >= 50 { return .blue }
        return .secondary
    }

    private func filteredEquips() -> [EnrichedEquipment] {
        var list = model.enrichedEquips
        if model.equipFilter == 1 { list = list.filter { $0.record.useChar > 0 } }
        if model.equipFilter == 2 { list = list.filter { $0.record.lockFlag != 0 } }
        if model.equipFilter == 3 { list = list.filter { $0.exclusiveCharName != nil } }

        switch model.equipSortMode {
        case 1:
            list.sort { ($0.record.level, $0.score, $0.record.equipId) > ($1.record.level, $1.score, $1.record.equipId) }
        case 2:
            list.sort { ($0.grade, $0.qualityType, $0.score) > ($1.grade, $1.qualityType, $1.score) }
        default:
            list.sort { ($0.score, $0.record.level, $0.record.equipId) > ($1.score, $1.record.level, $1.record.equipId) }
        }

        let q = model.equipSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter { eq in
            eq.name.lowercased().contains(q)
                || eq.slotLabel.contains(q)
                || eq.fullGradeTag.lowercased().contains(q)
                || (eq.equippedByCharName?.lowercased().contains(q) ?? false)
                || (eq.exclusiveCharName?.lowercased().contains(q) ?? false)
                || String(eq.record.equipId).contains(q)
        }
    }
}
