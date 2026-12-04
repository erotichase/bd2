import BD2Account
import SwiftUI

struct ProgressDiagnosisView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let snapshot = model.snapshot, let diag = model.diagnosis {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("账号诊断 · 常驻资源与进度测算").font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 12)], spacing: 12) {
                        MetricCard(
                            title: "可挖折合总抽数",
                            value: "\(diag.equivalentTotalDraws) 抽",
                            subtitle: "按 200 免费钻 = 1 抽折算",
                            assetStore: model.assetStore,
                            iconSpriteName: "icon_resource40002_79"
                        )
                        MetricCard(
                            title: "剩余免费钻石",
                            value: "\(diag.remainingFreeDiamonds)",
                            subtitle: "主线 \(diag.storyRemainingDiamonds) · 角色 \(diag.charPackRemainingDiamonds)",
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_dia1_3"
                        )
                        MetricCard(
                            title: "剩余抽抽乐券",
                            value: "\(diag.remainingDrawTickets)",
                            subtitle: "主线 \(diag.storyRemainingTickets) · 角色 \(diag.charPackRemainingTickets)",
                            assetStore: model.assetStore,
                            iconSpriteName: "icon_resource40002_79"
                        )
                        MetricCard(
                            title: "图鉴与收藏完成度",
                            value: diag.totalPictorials > 0
                                ? String(format: "%.1f%%", diag.pictorialCompletionPercent)
                                : "\(diag.unlockedPictorials) 条",
                            subtitle: diag.totalPictorials > 0
                                ? "\(diag.unlockedPictorials) / \(diag.totalPictorials) 项"
                                : "本地未加载总图鉴表",
                            assetStore: model.assetStore,
                            iconSpriteName: "currency_mileage_l_15"
                        )
                        MetricCard(
                            title: "卡带全难度完结",
                            value: "\(diag.completedPackCount) / \(diag.totalDiagnosablePackCount)",
                            subtitle: "成就组 \(snapshot.achievements.count)",
                            assetStore: model.assetStore,
                            iconSpriteName: "pack_story1_unopened_1"
                        )
                    }

                    Text("恶魔城各塔进度").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                        ForEach(diag.towers) { tower in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(tower.name).font(.callout.bold())
                                    Spacer()
                                    Text("\(tower.clearedFloors) / \(tower.totalFloors)")
                                        .font(.caption.bold())
                                        .monospacedDigit()
                                }
                                ProgressView(value: tower.completionRatio)
                                Text(tower.note)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.cardBackground))
                        }
                    }

                    HStack {
                        Text("卡带奖励诊断明细").font(.headline)
                        Spacer()
                        Picker("卡带筛选", selection: $model.diagnosisPackFilter) {
                            Text("全部 (\(diag.packItems.count))").tag(0)
                            Text("未领完").tag(1)
                            Text("已完结").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10)], spacing: 10) {
                        ForEach(filteredPacks(diag.packItems)) { pack in
                            HStack(spacing: 10) {
                                GameSpriteImage(
                                    store: model.assetStore,
                                    spriteName: pack.coverSpriteName,
                                    fallbackSymbol: "opticaldisc",
                                    contentMode: .fit
                                )
                                .frame(width: 44, height: 44)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.12)))
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(pack.name)
                                            .font(.callout.bold())
                                            .lineLimit(1)
                                        Text(pack.packTypeLabel)
                                            .font(.system(size: 10))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                    }
                                    Text("难度进度 \(pack.completedTiers) / \(pack.totalTiers)")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if pack.remainingDiamonds > 0 || pack.remainingTickets > 0 {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text("\(pack.remainingDiamonds) 钻")
                                            .font(.caption.bold())
                                            .monospacedDigit()
                                            .foregroundStyle(GameKeeTheme.brandBlue)
                                        if pack.remainingTickets > 0 {
                                            Text("+\(pack.remainingTickets) 券")
                                                .font(.caption2.bold())
                                                .monospacedDigit()
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 10).fill(GameKeeTheme.cardBackground))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                    }

                    if !diag.passes.isEmpty {
                        Text("通行证进度").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                            ForEach(diag.passes) { pass in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(pass.name)
                                            .font(.callout.weight(.medium))
                                            .lineLimit(1)
                                        Text(pass.activePremium ? "高级通行证已激活" : "免费档通行证")
                                            .font(.caption2)
                                            .foregroundStyle(pass.activePremium ? .orange : .secondary)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text(pass.maxLevel > 0 ? "Lv.\(pass.currentLevel) / \(pass.maxLevel)" : "Lv.\(pass.currentLevel)")
                                            .font(.callout.bold())
                                            .monospacedDigit()
                                        if pass.remainingFreeDiamonds > 0 || pass.remainingFreeTickets > 0 {
                                            Text("余 \(pass.remainingFreeDiamonds) 钻 / \(pass.remainingFreeTickets) 券")
                                                .font(.caption2)
                                                .monospacedDigit()
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 8).fill(GameKeeTheme.cardBackground))
                            }
                        }
                    }

                    if !diag.namedItems.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                Text("背包全部道具与材料（共 \(diag.namedItems.count) 种）")
                                    .font(.headline)
                                Spacer()
                                Picker("道具分类", selection: $model.itemCategoryFilter) {
                                    Text("全部").tag(0)
                                    Text("资源材料").tag(1)
                                    Text("料理食材").tag(2)
                                    Text("消耗与任务").tag(3)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 280)
                                TextField("搜索道具名称或 ID…", text: $model.itemSearchText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 180)
                            }

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 10)], spacing: 12) {
                                ForEach(filteredItems(diag.namedItems)) { item in
                                    ItemTileCard(
                                        store: model.assetStore,
                                        spriteName: item.iconSpriteName,
                                        name: item.name,
                                        countText: "×\(item.count)"
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(22)
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步进度数据",
                message: "点击同步即可读取卡带通关、恶魔城进度、图鉴收藏、全部背包道具与账号可挖资源诊断。",
                onSync: model.requestSync
            )
        }
    }

    private func filteredPacks(_ items: [PackDiagnosisItem]) -> [PackDiagnosisItem] {
        switch model.diagnosisPackFilter {
        case 1: return items.filter { !$0.isComplete }
        case 2: return items.filter { $0.isComplete }
        default: return items
        }
    }

    private func filteredItems(_ items: [NamedItemSummary]) -> [NamedItemSummary] {
        let q = model.itemSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            switch model.itemCategoryFilter {
            case 1: if item.category != .resource { return false }
            case 2: if item.category != .food { return false }
            case 3: if item.category != .consumable && item.category != .quest { return false }
            default: break
            }
            guard !q.isEmpty else { return true }
            return item.name.lowercased().contains(q) || String(item.itemId).contains(q)
        }
    }
}
