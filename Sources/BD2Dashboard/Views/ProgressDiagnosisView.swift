import BD2Account
import SwiftUI

struct ProgressDiagnosisView: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let snapshot = model.snapshot, let diag = model.diagnosis {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("账号诊断 · 常驻资源与进度测算").font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 12)], spacing: 12) {
                        MetricCard(
                            title: "可挖折合总抽数",
                            value: "\(diag.equivalentTotalDraws) 抽",
                            subtitle: "按 200 免费钻 = 1 抽折算"
                        )
                        MetricCard(
                            title: "剩余免费钻石",
                            value: "\(diag.remainingFreeDiamonds)",
                            subtitle: "主线 \(diag.storyRemainingDiamonds) · 角色 \(diag.charPackRemainingDiamonds)"
                        )
                        MetricCard(
                            title: "剩余抽抽乐券",
                            value: "\(diag.remainingDrawTickets)",
                            subtitle: "主线 \(diag.storyRemainingTickets) · 角色 \(diag.charPackRemainingTickets)"
                        )
                        MetricCard(
                            title: "图鉴与收藏完成度",
                            value: diag.totalPictorials > 0
                                ? String(format: "%.1f%%", diag.pictorialCompletionPercent)
                                : "\(diag.unlockedPictorials) 条",
                            subtitle: diag.totalPictorials > 0
                                ? "\(diag.unlockedPictorials) / \(diag.totalPictorials) 项"
                                : "本地未加载总图鉴表"
                        )
                        MetricCard(
                            title: "卡带全难度完结",
                            value: "\(diag.completedPackCount) / \(diag.totalDiagnosablePackCount)",
                            subtitle: "成就组 \(snapshot.achievements.count)"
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
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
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

                    LazyVStack(spacing: 6) {
                        ForEach(filteredPacks(diag.packItems)) { pack in
                            HStack(spacing: 10) {
                                Image(systemName: pack.isComplete ? "checkmark.circle.fill" : "circle.dashed")
                                    .foregroundStyle(pack.isComplete ? .green : .orange)
                                Text(pack.name)
                                    .font(.callout.weight(.medium))
                                Text(pack.packTypeLabel)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                Text("#\(pack.id)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                Spacer()
                                Text("难度 \(pack.completedTiers)/\(pack.totalTiers)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                if pack.remainingDiamonds > 0 || pack.remainingTickets > 0 {
                                    Text("可挖：\(pack.remainingDiamonds) 钻\(pack.remainingTickets > 0 ? " + \(pack.remainingTickets) 券" : "")")
                                        .font(.caption.bold())
                                        .monospacedDigit()
                                        .foregroundStyle(Color.accentColor)
                                } else {
                                    Text("已领完")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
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
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }

                    if !diag.namedItems.isEmpty {
                        Text("背包道具数量排行（前 30 项）").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 8)], spacing: 8) {
                            ForEach(diag.namedItems.prefix(30)) { item in
                                HStack {
                                    Text(item.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("×\(item.count)")
                                        .font(.caption.bold())
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                            }
                        }
                    }
                }
                .padding(24)
            }
        } else {
            EmptySnapshotPrompt(
                title: "尚未同步进度数据",
                message: "点击同步即可读取卡带通关、恶魔城进度、图鉴收藏与账号可挖资源诊断。",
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
}
