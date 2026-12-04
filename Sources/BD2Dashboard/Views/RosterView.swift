import BD2Account
import SwiftUI

struct RosterView: View {
    @ObservedObject var model: DashboardModel

    private let costumeGridColumns = [
        GridItem(.adaptive(minimum: 150, maximum: 185), spacing: 12)
    ]

    var body: some View {
        if model.snapshot != nil {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Picker("视图", selection: $model.rosterTab) {
                        Text("角色练度 (\(model.enrichedChars.count))").tag(0)
                        Text("服装图鉴 (\(model.enrichedCostumes.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 250)

                    elementFilterBar

                    Spacer()

                    TextField("按角色/服装名称或 ID 搜索…", text: $model.rosterSearchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

                Divider()

                ScrollView {
                    if model.rosterTab == 0 {
                        LazyVStack(spacing: 10) {
                            ForEach(filteredChars()) { ch in
                                characterCard(ch)
                            }
                        }
                        .padding(22)
                    } else {
                        LazyVGrid(columns: costumeGridColumns, spacing: 14) {
                            ForEach(filteredCostumes()) { cos in
                                costumeCard(cos)
                            }
                        }
                        .padding(22)
                    }
                }
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步角色与服装数据",
                message: "点击同步即可读取角色等级、服装突破、潜力、装备搭配与面板属性。",
                onSync: model.requestSync
            )
        }
    }

    private var elementFilterBar: some View {
        HStack(spacing: 4) {
            filterChip(label: "全部", element: -1, sprite: nil)
            filterChip(label: "水", element: 0, sprite: "elementicon1_1")
            filterChip(label: "火", element: 1, sprite: "elementicon2_2")
            filterChip(label: "风", element: 2, sprite: "elementicon3_3")
            filterChip(label: "光", element: 3, sprite: "elementicon4_4")
            filterChip(label: "暗", element: 4, sprite: "elementicon5_5")
        }
    }

    private func filterChip(label: String, element: Int, sprite: String?) -> some View {
        let active = model.rosterElementFilter == element
        return Button {
            model.rosterElementFilter = element
        } label: {
            HStack(spacing: 3) {
                if let sprite, model.assetStore.loadNSImage(named: sprite) != nil {
                    GameSpriteImage(store: model.assetStore, spriteName: sprite, contentMode: .fit)
                        .frame(width: 14, height: 14)
                }
                Text(label).font(.caption)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(active ? GameKeeTheme.brandBlue.opacity(0.22) : Color.secondary.opacity(0.12)))
            .foregroundStyle(active ? GameKeeTheme.brandBlue : .primary)
        }
        .buttonStyle(.plain)
    }

    private func characterCard(_ ch: EnrichedCharacter) -> some View {
        HStack(alignment: .top, spacing: 14) {
            CharacterPortraitBox(
                store: model.assetStore,
                spriteName: ch.portraitSpriteName,
                grade: max(3, ch.grade),
                elementSpriteName: ch.elementIconSpriteName,
                plusLevel: ch.maxCostumePlus,
                charLevel: ch.record.level,
                size: 84,
                cornerRadius: 8
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(ch.name)
                        .font(.headline)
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
                            .background(Capsule().fill(Color.purple.opacity(0.16)))
                            .foregroundStyle(.purple)
                    }
                    Text("当前：\(ch.currentCostumeName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("#\(ch.record.charId)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                // 面板核心数值条（GameKee风格）
                HStack(spacing: 14) {
                    statChip(label: ch.primaryStatLabel, value: "\(ch.primaryStatValue)")
                    statChip(label: "生命", value: "\(ch.computedHP)")
                    statChip(label: "暴率", value: ch.critRateFormatted)
                    statChip(label: "暴伤", value: ch.critDmgFormatted)
                    statChip(label: "潜力", value: "\(ch.totalPotentialNodes)")
                }

                HStack(spacing: 12) {
                    if !ch.ownedCostumes.isEmpty {
                        HStack(spacing: 4) {
                            Text("服装")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(ch.ownedCostumes.prefix(6)) { cos in
                                ZStack(alignment: .bottomTrailing) {
                                    GameSpriteImage(
                                        store: model.assetStore,
                                        spriteName: cos.iconSpriteName ?? cos.portraitSpriteName,
                                        fallbackSymbol: "person.fill",
                                        contentMode: .fill
                                    )
                                    .frame(width: 28, height: 28)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    Text("+\(cos.record.level)")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 2)
                                        .background(Color.black.opacity(0.7))
                                }
                                .help("\(cos.name) +\(cos.record.level)")
                            }
                        }
                    }

                    if !ch.equippedItems.isEmpty {
                        HStack(spacing: 4) {
                            Text("穿戴")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            ForEach(ch.equippedItems) { eq in
                                ZStack(alignment: .bottomTrailing) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(GameKeeTheme.rarityGradient(grade: eq.grade, maxGrade: 4))
                                    GameSpriteImage(store: model.assetStore, spriteName: eq.iconSpriteName, contentMode: .fit)
                                        .padding(2)
                                }
                                .frame(width: 28, height: 28)
                                .help("\(eq.name) +\(eq.record.level) (\(eq.rankLetters)) 评分 \(eq.score)")
                            }
                            if let avg = ch.averageEquipScore {
                                Text("均分 \(avg)")
                                    .font(.caption2.bold())
                                    .foregroundStyle(GameKeeTheme.brandBlue)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func costumeCard(_ cos: EnrichedCostume) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CharacterPortraitBox(
                store: model.assetStore,
                spriteName: cos.portraitSpriteName ?? cos.iconSpriteName,
                grade: max(3, cos.grade),
                elementSpriteName: cos.elementIconSpriteName,
                plusLevel: cos.record.level,
                size: 132,
                cornerRadius: 8
            )
            Text(cos.name)
                .font(.callout.bold())
                .lineLimit(1)
            HStack {
                Text(cos.charName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("潜力 \(cos.potentialCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    private func statChip(label: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.bold())
                .monospacedDigit()
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.1)))
    }

    private func filteredChars() -> [EnrichedCharacter] {
        let q = model.rosterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.enrichedChars.filter { ch in
            if model.rosterElementFilter >= 0 && ch.element != model.rosterElementFilter {
                return false
            }
            guard !q.isEmpty else { return true }
            return ch.name.lowercased().contains(q)
                || ch.currentCostumeName.lowercased().contains(q)
                || ch.elementName.contains(q)
                || ch.ownedCostumes.contains(where: { $0.name.lowercased().contains(q) })
                || String(ch.record.charId).contains(q)
        }
    }

    private func filteredCostumes() -> [EnrichedCostume] {
        let q = model.rosterSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.enrichedCostumes.filter { cos in
            if model.rosterElementFilter >= 0 && cos.element != model.rosterElementFilter {
                return false
            }
            guard !q.isEmpty else { return true }
            return cos.name.lowercased().contains(q)
                || cos.charName.lowercased().contains(q)
                || cos.elementName.contains(q)
                || String(cos.record.costumeId).contains(q)
        }
    }
}
