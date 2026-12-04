import BD2Account
import SwiftUI

struct RosterView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if model.snapshot != nil {
            VStack(spacing: 0) {
                HStack {
                    Picker("视图", selection: $model.rosterTab) {
                        Text("角色 (\(model.enrichedChars.count))").tag(0)
                        Text("服装 (\(model.enrichedCostumes.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    Spacer()
                    TextField("按名称或 ID 搜索…", text: $model.rosterSearchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 8) {
                        if model.rosterTab == 0 {
                            ForEach(filteredChars()) { ch in
                                characterRow(ch)
                            }
                        } else {
                            ForEach(filteredCostumes()) { cos in
                                costumeRow(cos)
                            }
                        }
                    }
                    .padding(24)
                }
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步角色与服装数据",
                message: "点击同步即可读取角色等级、服装突破、潜力与爆发等级。",
                onSync: model.requestSync
            )
        }
    }

    private func characterRow(_ ch: EnrichedCharacter) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(ch.name)
                        .font(.headline)
                    elementBadge(ch.element, label: ch.elementName)
                    if ch.grade > 0 {
                        Text("\(ch.grade)★")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                    }
                    if ch.isAwakened {
                        Text("已觉醒")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.purple.opacity(0.15)))
                            .foregroundStyle(.purple)
                    }
                    Text("#\(ch.record.charId)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("当前服装：\(ch.currentCostumeName) · 天赋 Lv.\(ch.record.talentLevel) · 潜力节点 \(ch.totalPotentialNodes) 个")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !ch.ownedCostumes.isEmpty {
                    let summary = ch.ownedCostumes
                        .map { "\($0.name) +\($0.record.level)" }
                        .joined(separator: " · ")
                    Text("持有服装（\(ch.ownedCostumes.count)）：\(summary)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("Lv.\(ch.record.level)")
                    .font(.callout.bold())
                    .monospacedDigit()
                Text("HP \(ch.record.hp)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let avg = ch.averageEquipScore {
                    Text("装备 \(ch.equippedItems.count) 件 · 均分 \(avg)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func costumeRow(_ cos: EnrichedCostume) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(cos.name)
                        .font(.headline)
                    Text(cos.charName)
                        .font(.caption)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    if cos.element >= 0 {
                        elementBadge(cos.element, label: cos.elementName)
                    }
                    Text("#\(cos.record.costumeId)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text("已解锁潜力节点 \(cos.potentialCount) 个 · 爆发 Lv.\(cos.record.burstLevel)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(cos.plusLabel)
                .font(.title3.bold())
                .monospacedDigit()
                .foregroundStyle(cos.isMaxPlus ? Color.orange : Color.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private func elementBadge(_ element: Int, label: String) -> some View {
        let tint: Color = switch element {
        case 0: .blue
        case 1: .red
        case 2: .green
        case 3: .yellow
        case 4: .purple
        default: .secondary
        }
        return Text(label)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.16)))
            .foregroundStyle(tint == .yellow ? Color.orange : tint)
    }

    private func filteredChars() -> [EnrichedCharacter] {
        let q = model.rosterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return model.enrichedChars }
        return model.enrichedChars.filter { ch in
            ch.name.lowercased().contains(q)
                || ch.currentCostumeName.lowercased().contains(q)
                || ch.elementName.contains(q)
                || ch.ownedCostumes.contains(where: { $0.name.lowercased().contains(q) })
                || String(ch.record.charId).contains(q)
        }
    }

    private func filteredCostumes() -> [EnrichedCostume] {
        let q = model.rosterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return model.enrichedCostumes }
        return model.enrichedCostumes.filter { cos in
            cos.name.lowercased().contains(q)
                || cos.charName.lowercased().contains(q)
                || cos.elementName.contains(q)
                || String(cos.record.costumeId).contains(q)
        }
    }
}
