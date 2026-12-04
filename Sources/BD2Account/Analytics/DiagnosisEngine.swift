import Foundation

public struct PackDiagnosisItem: Identifiable, Sendable, Equatable {
    public let id: Int
    public let name: String
    public let packTypeLabel: String
    public let coverSpriteName: String?
    public let completedTiers: Int
    public let totalTiers: Int
    public let remainingDiamonds: Int
    public let remainingTickets: Int
    public let isComplete: Bool
}

public struct TowerDiagnosisItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let clearedFloors: Int
    public let totalFloors: Int
    public let note: String

    public var completionRatio: Double {
        guard totalFloors > 0 else { return 0 }
        return min(1.0, Double(clearedFloors) / Double(totalFloors))
    }
}

public struct PassDiagnosisItem: Identifiable, Sendable, Equatable {
    public let id: Int
    public let name: String
    public let currentLevel: Int
    public let maxLevel: Int
    public let activePremium: Bool
    public let remainingFreeDiamonds: Int
    public let remainingFreeTickets: Int
}

public enum ItemCategory: Int, Sendable, Equatable {
    case resource = 1
    case food = 2
    case consumable = 3
    case quest = 4
    case other = 5

    public var label: String {
        switch self {
        case .resource: return "资源材料"
        case .food: return "料理食材"
        case .consumable: return "消耗道具"
        case .quest: return "任务道具"
        case .other: return "其他"
        }
    }
}

public struct NamedItemSummary: Identifiable, Sendable, Equatable {
    public var id: Int64 { invenIndex }
    public let invenIndex: Int64
    public let itemId: Int
    public let type: Int
    public let name: String
    public let iconSpriteName: String?
    public let category: ItemCategory
    public let count: Int
}

public struct AccountDiagnosis: Sendable, Equatable {
    public let remainingFreeDiamonds: Int
    public let remainingDrawTickets: Int
    public let equivalentTotalDraws: Int

    public let storyRemainingDiamonds: Int
    public let storyRemainingTickets: Int
    public let charPackRemainingDiamonds: Int
    public let charPackRemainingTickets: Int

    public let packItems: [PackDiagnosisItem]
    public let completedPackCount: Int
    public let totalDiagnosablePackCount: Int

    public let towers: [TowerDiagnosisItem]
    public let passes: [PassDiagnosisItem]

    public let unlockedPictorials: Int
    public let totalPictorials: Int
    public let ownedDrawTickets: Int
    public let namedItems: [NamedItemSummary]

    public var pictorialCompletionPercent: Double {
        guard totalPictorials > 0 else { return 0 }
        return min(100.0, Double(unlockedPictorials) / Double(totalPictorials) * 100.0)
    }
}

public enum DiagnosisEngine {
    /// 单抽等值免费钻石（200 钻 / 抽）
    public static let diamondsPerDraw = 200
    /// 抽抽乐券在 ResourceTable 中的通用 ID
    public static let drawTicketItemId = 1000
    public static let resourceItemType = 8
    public static let freeDiamondRewardType = 3

    public static func analyze(snapshot: AccountSnapshot, catalog: GameDataCatalog?) -> AccountDiagnosis {
        let snapPacksById = Dictionary(uniqueKeysWithValues: snapshot.packs.map { ($0.id, $0) })

        var packItems: [PackDiagnosisItem] = []
        var storyDia = 0, storyTix = 0
        var charDia = 0, charTix = 0
        var completedPacks = 0

        if let catalog {
            let sortedPacks = catalog.packsById.values
                .filter { $0.isDiagnosableStoryOrChar }
                .sorted { $0.id < $1.id }

            for design in sortedPacks {
                // 主线与角色卡带默认按 普通 / 困难 / 超困难 三档计算固定首通奖励
                let effectiveTiers = Array(design.tierRewards.prefix(3))
                let totalTiers = effectiveTiers.count
                guard totalTiers > 0 else { continue }

                let snapPack = snapPacksById[design.id]
                let clearedTiers: Int
                if let sp = snapPack {
                    if sp.isPackComplete {
                        clearedTiers = min(totalTiers, max(1, sp.questLevel + 1))
                    } else if sp.questLevel > 0 {
                        clearedTiers = min(totalTiers, sp.questLevel)
                    } else {
                        clearedTiers = 0
                    }
                } else {
                    clearedTiers = 0
                }

                var remDia = 0
                var remTix = 0
                if clearedTiers < totalTiers {
                    for tier in effectiveTiers[clearedTiers..<totalTiers] {
                        for reward in tier {
                            if reward.type == freeDiamondRewardType {
                                remDia += reward.count
                            } else if reward.type == resourceItemType && reward.id == drawTicketItemId {
                                remTix += reward.count
                            }
                        }
                    }
                }

                let fullyDone = clearedTiers >= totalTiers
                if fullyDone { completedPacks += 1 }
                if design.packType == 1 {
                    charDia += remDia
                    charTix += remTix
                } else {
                    storyDia += remDia
                    storyTix += remTix
                }

                let displayName = design.name.isEmpty ? "卡带 #\(design.id)" : design.name
                packItems.append(PackDiagnosisItem(
                    id: design.id,
                    name: displayName,
                    packTypeLabel: design.packTypeLabel,
                    coverSpriteName: design.coverSpriteName.isEmpty ? nil : design.coverSpriteName,
                    completedTiers: clearedTiers,
                    totalTiers: totalTiers,
                    remainingDiamonds: remDia,
                    remainingTickets: remTix,
                    isComplete: fullyDone
                ))
            }
        } else {
            for sp in snapshot.packs.sorted(by: { $0.id < $1.id }) {
                if sp.isPackComplete { completedPacks += 1 }
                packItems.append(PackDiagnosisItem(
                    id: sp.id,
                    name: "卡带 #\(sp.id)",
                    packTypeLabel: "卡带",
                    coverSpriteName: nil,
                    completedTiers: sp.isPackComplete ? max(1, sp.questLevel + 1) : sp.questLevel,
                    totalTiers: 3,
                    remainingDiamonds: 0,
                    remainingTickets: 0,
                    isComplete: sp.isPackComplete
                ))
            }
        }

        // 恶魔城各塔进度
        let towerTotals = catalog?.towerTotals ?? TowerTotals(prideFloors: 6, greedFloors: 250, rageFloors: 100, envyFloors: 100)
        let prideCleared = snapshot.evilCastles.filter { $0.point > 0 || $0.isRewarded }.count
        let greedCleared = snapshot.evilCastleTowers.filter { $0.battleMode == 1 || $0.id < 20_000 }.count
        let rageCleared = snapshot.evilCastleTowers.filter { $0.battleMode == 2 || ($0.id >= 20_000 && $0.id < 30_000) }.count
        let envyCleared = snapshot.evilCastleTowers.filter { $0.battleMode == 3 || $0.id >= 30_000 }.count

        let towers: [TowerDiagnosisItem] = [
            TowerDiagnosisItem(
                id: "pride",
                name: "傲慢之塔",
                clearedFloors: prideCleared,
                totalFloors: towerTotals.prideFloors,
                note: "赛季积分层"
            ),
            TowerDiagnosisItem(
                id: "greed",
                name: "欲望之塔",
                clearedFloors: greedCleared,
                totalFloors: towerTotals.greedFloors,
                note: "常驻爬塔"
            ),
            TowerDiagnosisItem(
                id: "rage",
                name: "愤怒之塔",
                clearedFloors: rageCleared,
                totalFloors: towerTotals.rageFloors,
                note: "常驻爬塔"
            ),
            TowerDiagnosisItem(
                id: "envy",
                name: "嫉妒之塔",
                clearedFloors: envyCleared,
                totalFloors: towerTotals.envyFloors,
                note: "常驻爬塔"
            )
        ]

        // 通行证进度
        var passes: [PassDiagnosisItem] = []
        for p in snapshot.passes.sorted(by: { $0.id < $1.id }) {
            let design = catalog?.passesById[p.id]
            let levels = design.flatMap { catalog?.passLevelsByGroup[$0.levelGroupId] } ?? []
            var currentLv = 0
            var remDia = 0
            var remTix = 0
            for lv in levels {
                if p.exp >= lv.nextNeedExp {
                    currentLv = max(currentLv, lv.level)
                } else {
                    if lv.basicType == freeDiamondRewardType { remDia += lv.basicCount }
                    if lv.basicType == resourceItemType && lv.basicId == drawTicketItemId { remTix += lv.basicCount }
                }
            }
            let maxLv = levels.last?.level ?? 0
            let name = (design?.name.isEmpty == false ? design?.name : nil) ?? "通行证 #\(p.id)"
            passes.append(PassDiagnosisItem(
                id: p.id,
                name: name,
                currentLevel: currentLv,
                maxLevel: maxLv,
                activePremium: p.activePremium1,
                remainingFreeDiamonds: remDia,
                remainingFreeTickets: remTix
            ))
        }

        let ownedDrawTickets = snapshot.items
            .filter { $0.type == resourceItemType && $0.itemId == drawTicketItemId }
            .reduce(0) { $0 + $1.count }

        let namedItems = snapshot.items.map { item in
            let cat: ItemCategory = switch item.type {
            case 8: .resource
            case 5: .food
            case 14: .consumable
            case 13: .quest
            default: .other
            }
            return NamedItemSummary(
                invenIndex: item.invenIndex,
                itemId: item.itemId,
                type: item.type,
                name: catalog?.itemName(type: item.type, id: item.itemId) ?? "道具 #\(item.itemId)",
                iconSpriteName: catalog?.itemIconSprite(type: item.type, id: item.itemId),
                category: cat,
                count: item.count
            )
        }
        .sorted { ($0.count, $0.itemId) > ($1.count, $1.itemId) }

        let totalRemDia = storyDia + charDia
        let totalRemTix = storyTix + charTix
        let equivDraws = totalRemTix + totalRemDia / diamondsPerDraw

        return AccountDiagnosis(
            remainingFreeDiamonds: totalRemDia,
            remainingDrawTickets: totalRemTix,
            equivalentTotalDraws: equivDraws,
            storyRemainingDiamonds: storyDia,
            storyRemainingTickets: storyTix,
            charPackRemainingDiamonds: charDia,
            charPackRemainingTickets: charTix,
            packItems: packItems,
            completedPackCount: completedPacks,
            totalDiagnosablePackCount: packItems.count,
            towers: towers,
            passes: passes,
            unlockedPictorials: snapshot.pictorials.count,
            totalPictorials: catalog?.pictorialTotals.totalCount ?? 0,
            ownedDrawTickets: ownedDrawTickets,
            namedItems: namedItems
        )
    }
}
