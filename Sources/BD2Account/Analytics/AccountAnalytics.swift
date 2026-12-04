import Foundation

public struct DashboardSummary: Sendable, Equatable {
    public let totalCostumeDraws: Int
    public let fiveStarCostumeDraws: Int
    public let fiveStarPickupCostumeDraws: Int
    public let fourStarCostumeDraws: Int
    public let threeStarCostumeDraws: Int

    public let totalEquipDraws: Int
    public let fiveStarEquip4Draws: Int
    public let fiveStarPickupEquip4Draws: Int

    public let maxUpgradeCostumes: Int
    public let completedPacks: Int
    public let totalPacks: Int
    public let unlockedPictorials: Int
    public let equippedCount: Int
    public let lockedEquipCount: Int

    public var costumeFiveStarRate: Double {
        guard totalCostumeDraws > 0 else { return 0 }
        return Double(fiveStarCostumeDraws) / Double(totalCostumeDraws) * 100
    }

    public var costumePickupRate: Double {
        guard fiveStarCostumeDraws > 0 else { return 0 }
        return Double(fiveStarPickupCostumeDraws) / Double(fiveStarCostumeDraws) * 100
    }
}

public enum AccountAnalytics {
    public static func summarize(snapshot: AccountSnapshot) -> DashboardSummary {
        var c5p = 0, c5 = 0, c4 = 0, c3 = 0
        var e5p = 0, e54 = 0, eTotal = 0
        for row in snapshot.gachaTotals {
            c5p += row.char5PickUpCostume
            c5 += row.char5Costume
            c4 += row.char4Costume
            c3 += row.char3Costume
            e5p += row.char5PickUpEquip4
            e54 += row.char5Equip4
            eTotal += row.char5Equip4 + row.char5Equip3 + row.char4Equip4 + row.char4Equip3 + row.char4Equip2 + row.char3Equip4 + row.char3Equip3 + row.char3Equip2
        }
        let costumeTotal = c5 + c4 + c3
        let maxUpgradeCostumes = snapshot.costumes.filter { $0.level >= 5 }.count
        let completedPacks = snapshot.packs.filter { $0.isPackComplete }.count
        let equippedCount = snapshot.equips.filter { $0.useChar > 0 }.count
        let lockedEquipCount = snapshot.equips.filter { $0.lockFlag != 0 }.count

        return DashboardSummary(
            totalCostumeDraws: costumeTotal,
            fiveStarCostumeDraws: c5,
            fiveStarPickupCostumeDraws: c5p,
            fourStarCostumeDraws: c4,
            threeStarCostumeDraws: c3,
            totalEquipDraws: eTotal,
            fiveStarEquip4Draws: e54,
            fiveStarPickupEquip4Draws: e5p,
            maxUpgradeCostumes: maxUpgradeCostumes,
            completedPacks: completedPacks,
            totalPacks: snapshot.packs.count,
            unlockedPictorials: snapshot.pictorials.count,
            equippedCount: equippedCount,
            lockedEquipCount: lockedEquipCount
        )
    }
}
