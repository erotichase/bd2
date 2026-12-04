import BD2Core
import Foundation
import SQLite3

public struct CharDesign: Sendable, Equatable {
    public let id: Int
    public let uniqueCharId: Int
    public let name: String
    public let element: Int
    public let grade: Int
    public let baseHP: Double
    public let baseAtk: Double
    public let baseMatk: Double
    public let baseCritRate: Double
    public let baseCritDmg: Double

    public var elementName: String {
        switch element {
        case 0: return "水"
        case 1: return "火"
        case 2: return "风"
        case 3: return "光"
        case 4: return "暗"
        default: return "未知"
        }
    }
}

public struct CostumeDesign: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let useUniqueCharId: Int
    public let maxLevel: Int
}

public struct EquipDesign: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let grade: Int
    public let qualityType: Int
    public let slotType: Int
    public let privateUniqueCharId: Int
    public let rankGroupId: Int
    public let maxLevel: Int

    public var gradeLabel: String {
        switch grade {
        case 1: return "N"
        case 2: return "R"
        case 3: return "SR"
        case 4: return "UR"
        default: return "G\(grade)"
        }
    }

    public var qualityLabel: String {
        switch qualityType {
        case 0: return "I"
        case 1: return "II"
        case 2: return "III"
        case 3: return "IV"
        default: return ""
        }
    }

    public var slotLabel: String {
        switch slotType {
        case 0: return "武器"
        case 1: return "防具"
        case 2: return "头盔"
        case 3: return "饰品"
        case 4: return "手套"
        default: return "装备"
        }
    }
}

public struct EquipOptionDesign: Sendable, Equatable {
    public let groupId: Int
    public let optionId: Int
    public let defaultValue: Double
    public let growthValue: Double
    public let levelValues: [Float]
    public let rankValues1: [Float]
    public let rankValues2: [Float]
    public let rankValues3: [Float]

    public func computeValue(level: Int, ranks: [Int]) -> Double {
        let base: Double
        if !levelValues.isEmpty {
            let idx = max(0, min(level, levelValues.count - 1))
            base = Double(levelValues[idx])
        } else {
            base = defaultValue + growthValue * Double(max(0, level))
        }
        var bonus = 0.0
        if !ranks.isEmpty, ranks[0] > 0, !rankValues1.isEmpty {
            let idx = min(ranks[0] - 1, rankValues1.count - 1)
            bonus += Double(rankValues1[idx])
        }
        if ranks.count > 1, ranks[1] > 0, !rankValues2.isEmpty {
            let idx = min(ranks[1] - 1, rankValues2.count - 1)
            bonus += Double(rankValues2[idx])
        }
        if ranks.count > 2, ranks[2] > 0, !rankValues3.isEmpty {
            let idx = min(ranks[2] - 1, rankValues3.count - 1)
            bonus += Double(rankValues3[idx])
        }
        return base + bonus
    }
}

public struct EquipRankDesign: Sendable, Equatable {
    public let groupId: Int
    public let slotIndex: Int
    public let growthPoints: [Int]
    public let rankValues: [Int]
}

public struct GachaGroupDesign: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let gachaType: Int
    public let pickupItemId: Int
}

public struct PackRewardItem: Sendable, Equatable {
    public let type: Int
    public let id: Int
    public let count: Int
}

public struct PackDesign: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let packType: Int
    public let isHidden: Bool
    public let tierRewards: [[PackRewardItem]]

    public var isDiagnosableStoryOrChar: Bool {
        !isHidden && (packType == 0 || packType == 1 || packType == 1000) && !tierRewards.isEmpty
    }

    public var packTypeLabel: String {
        switch packType {
        case 0: return "主线卡带"
        case 1000: return "故事外传"
        case 1: return "角色卡带"
        case 2: return "教学"
        case 3: return "镜中之战"
        case 4: return "恶魔城"
        case 6: return "活动卡带"
        default: return "特殊卡带"
        }
    }
}

public struct PassDesign: Sendable, Equatable {
    public let id: Int
    public let name: String
    public let levelGroupId: Int
    public let passType: Int
}

public struct PassLevelDesign: Sendable, Equatable {
    public let groupId: Int
    public let level: Int
    public let nextNeedExp: Int
    public let basicType: Int
    public let basicId: Int
    public let basicCount: Int
    public let premiumType: Int
    public let premiumId: Int
    public let premiumCount: Int
}

public struct EvilCastleFloorDesign: Sendable, Equatable {
    public let id: Int
    public let rewards: [PackRewardItem]
}

public struct PictorialTotals: Sendable, Equatable {
    public let collections: Int
    public let characters: Int
    public let costumes: Int
    public let equipments: Int

    public var totalCount: Int {
        collections + characters + costumes + equipments
    }
}

public struct TowerTotals: Sendable, Equatable {
    public let prideFloors: Int
    public let greedFloors: Int
    public let rageFloors: Int
    public let envyFloors: Int
}

public struct EquipOptionKey: Hashable, Sendable {
    public let groupId: Int
    public let optionId: Int

    public init(groupId: Int, optionId: Int) {
        self.groupId = groupId
        self.optionId = optionId
    }
}

public struct GameDataCatalog: Sendable {
    public let charsById: [Int: CharDesign]
    public let uniqueCharsById: [Int: CharDesign]
    public let costumesById: [Int: CostumeDesign]
    public let equipsById: [Int: EquipDesign]
    public let equipOptionsByKey: [EquipOptionKey: EquipOptionDesign]
    public let equipRanksByGroup: [Int: [EquipRankDesign]]
    public let gachaGroupsById: [Int: GachaGroupDesign]
    public let packsById: [Int: PackDesign]
    public let passesById: [Int: PassDesign]
    public let passLevelsByGroup: [Int: [PassLevelDesign]]
    public let evilCastleFloorsById: [Int: EvilCastleFloorDesign]
    public let resourceNamesById: [Int: String]
    public let useItemNamesById: [Int: String]
    public let foodNamesById: [Int: String]
    public let questItemNamesById: [Int: String]
    public let titleNamesById: [Int: String]
    public let pictorialTotals: PictorialTotals
    public let towerTotals: TowerTotals

    public init(
        charsById: [Int: CharDesign],
        uniqueCharsById: [Int: CharDesign],
        costumesById: [Int: CostumeDesign],
        equipsById: [Int: EquipDesign],
        equipOptionsByKey: [EquipOptionKey: EquipOptionDesign],
        equipRanksByGroup: [Int: [EquipRankDesign]],
        gachaGroupsById: [Int: GachaGroupDesign],
        packsById: [Int: PackDesign],
        passesById: [Int: PassDesign],
        passLevelsByGroup: [Int: [PassLevelDesign]],
        evilCastleFloorsById: [Int: EvilCastleFloorDesign],
        resourceNamesById: [Int: String],
        useItemNamesById: [Int: String],
        foodNamesById: [Int: String],
        questItemNamesById: [Int: String],
        titleNamesById: [Int: String],
        pictorialTotals: PictorialTotals,
        towerTotals: TowerTotals
    ) {
        self.charsById = charsById
        self.uniqueCharsById = uniqueCharsById
        self.costumesById = costumesById
        self.equipsById = equipsById
        self.equipOptionsByKey = equipOptionsByKey
        self.equipRanksByGroup = equipRanksByGroup
        self.gachaGroupsById = gachaGroupsById
        self.packsById = packsById
        self.passesById = passesById
        self.passLevelsByGroup = passLevelsByGroup
        self.evilCastleFloorsById = evilCastleFloorsById
        self.resourceNamesById = resourceNamesById
        self.useItemNamesById = useItemNamesById
        self.foodNamesById = foodNamesById
        self.questItemNamesById = questItemNamesById
        self.titleNamesById = titleNamesById
        self.pictorialTotals = pictorialTotals
        self.towerTotals = towerTotals
    }

    public func charName(forCharId charId: Int) -> String {
        if let name = charsById[charId]?.name, !name.isEmpty { return name }
        return "角色 #\(charId)"
    }

    public func charName(forUniqueCharId uniqueCharId: Int) -> String {
        if let name = uniqueCharsById[uniqueCharId]?.name, !name.isEmpty { return name }
        return "角色 #\(uniqueCharId)"
    }

    public func costumeName(for costumeId: Int) -> String {
        if let name = costumesById[costumeId]?.name, !name.isEmpty { return name }
        return "服装 #\(costumeId)"
    }

    public func costumeDisplayName(for costumeId: Int) -> String {
        guard let cos = costumesById[costumeId], !cos.name.isEmpty else {
            return "服装 #\(costumeId)"
        }
        if cos.useUniqueCharId > 0, let ch = uniqueCharsById[cos.useUniqueCharId], !ch.name.isEmpty {
            return "\(ch.name) · \(cos.name)"
        }
        return cos.name
    }

    public func equipName(for equipId: Int) -> String {
        if let eq = equipsById[equipId], !eq.name.isEmpty {
            return eq.qualityLabel.isEmpty ? eq.name : "\(eq.name) (\(eq.gradeLabel) \(eq.qualityLabel))"
        }
        return "装备 #\(equipId)"
    }

    public func gachaGroupName(for groupId: Int) -> String {
        if let name = gachaGroupsById[groupId]?.name, !name.isEmpty { return name }
        return "卡池 #\(groupId)"
    }

    public func packName(for packId: Int) -> String {
        if let name = packsById[packId]?.name, !name.isEmpty { return name }
        return "卡带 #\(packId)"
    }

    public func titleName(for titleId: Int) -> String {
        if let name = titleNamesById[titleId], !name.isEmpty { return name }
        return "称号 #\(titleId)"
    }

    public func itemName(type: Int, id: Int) -> String {
        switch type {
        case 2: return "付费钻石"
        case 3: return "免费钻石"
        case 4: return "金币"
        case 5: return foodNamesById[id] ?? "料理 #\(id)"
        case 8: return resourceNamesById[id] ?? "资源 #\(id)"
        case 13: return questItemNamesById[id] ?? "任务道具 #\(id)"
        case 14: return useItemNamesById[id] ?? "消耗道具 #\(id)"
        case 16: return "镜中之战勋章"
        case 18: return "恶魔城币"
        case 20: return "抽卡点数"
        case 22: return "希望粉末"
        default:
            return resourceNamesById[id]
                ?? useItemNamesById[id]
                ?? foodNamesById[id]
                ?? questItemNamesById[id]
                ?? "道具 #\(id)"
        }
    }

    public func statName(forOptionId optionId: Int) -> String {
        switch optionId {
        case 1: return "生命值"
        case 2: return "生命%"
        case 3: return "攻击力"
        case 4: return "攻击力%"
        case 5: return "魔法力"
        case 6: return "魔法力%"
        case 7: return "防御%"
        case 8: return "魔抗%"
        case 9: return "暴击率%"
        case 10: return "暴击伤害%"
        case 11: return "水属性伤害%"
        case 12: return "火属性伤害%"
        case 13: return "风属性伤害%"
        case 14: return "光属性伤害%"
        case 15: return "暗属性伤害%"
        case 16: return "水抗性%"
        case 17: return "火抗性%"
        case 18: return "风抗性%"
        case 19: return "全属性伤害%"
        case 20: return "全属性抗性%"
        default: return "属性 #\(optionId)"
        }
    }

    public func isPercentStat(_ optionId: Int) -> Bool {
        switch optionId {
        case 1, 3, 5: return false
        default: return true
        }
    }

    public func formatStatValue(optionId: Int, value: Double) -> String {
        if isPercentStat(optionId) {
            return String(format: "%.2f%%", value * 100.0)
        }
        return "\(Int(value.rounded()))"
    }
}

public enum GameDataLoader {
    public static func loadCatalog(
        gameURL: URL,
        sourceURL: URL? = GameDataCrypto.findCommonV1URL(),
        cacheDir: URL = GameDataCrypto.defaultCacheDirectory()
    ) throws -> GameDataCatalog {
        guard let sourceURL else {
            throw LauncherError("未找到本机 common_v1 游戏静态数据库，请先启动一次游戏完成资源初始化。")
        }
        let dbURL = try GameDataCrypto.ensureDecryptedCommonV1(
            gameURL: gameURL,
            sourceURL: sourceURL,
            cacheDir: cacheDir
        )
        return try loadCatalog(fromDecryptedSQLite: dbURL)
    }

    public static func loadCatalog(fromDecryptedSQLite dbURL: URL) throws -> GameDataCatalog {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let db { sqlite3_close(db) }
            throw LauncherError("打开解密后的 common_v1 失败：\(msg)")
        }
        defer { sqlite3_close(db) }

        let nameText = try loadTextTable(db, table: "NameTextTable")
        let localText = try loadTextTable(db, table: "LocalTextTable")

        let (charsById, uniqueCharsById) = try loadCharTable(db, nameText: nameText)
        let costumesById = try loadCostumeTable(db, nameText: nameText)
        let equipsById = try loadEquipmentTable(db, nameText: nameText)
        let equipOptionsByKey = try loadEquipmentOptionTable(db)
        let equipRanksByGroup = try loadEquipmentRankTable(db)
        let gachaGroupsById = try loadGachaGroupTable(db, nameText: nameText, localText: localText)
        let packsById = try loadPackTable(db, nameText: nameText)
        let passesById = try loadPassTable(db, nameText: nameText, localText: localText)
        let passLevelsByGroup = try loadPassLevelTable(db)
        let evilCastleFloorsById = try loadEvilCastleTable(db)

        let resourceNames = try loadSimpleItemNames(db, table: "ResourceTable", idField: 4, nameField: 7, nameText: nameText)
        let useItemNames = try loadSimpleItemNames(db, table: "UseItemTable", idField: 3, nameField: 6, nameText: nameText)
        let foodNames = try loadSimpleItemNames(db, table: "FoodTable", idField: 7, nameField: 10, nameText: nameText)
        let questItemNames = try loadSimpleItemNames(db, table: "QuestItemTable", idField: 2, nameField: 5, nameText: nameText)
        let titleNames = try loadTitleTable(db, nameText: nameText, localText: localText)

        let pictorialTotals = PictorialTotals(
            collections: countRows(db, table: "CollectionTable"),
            characters: countRows(db, table: "CharacterPictorialBookTable"),
            costumes: countRows(db, table: "CostumePictorialBookTable"),
            equipments: countRows(db, table: "EquipmentPictorialBookTable")
        )
        let towerTotals = TowerTotals(
            prideFloors: max(evilCastleFloorsById.count, countRows(db, table: "EvilCastleTable")),
            greedFloors: countRows(db, table: "EvilCastleGreedTowerTable"),
            rageFloors: countRows(db, table: "EvilCastleRageTowerTable"),
            envyFloors: countRows(db, table: "EvilCastleEnvyTowerTable")
        )

        return GameDataCatalog(
            charsById: charsById,
            uniqueCharsById: uniqueCharsById,
            costumesById: costumesById,
            equipsById: equipsById,
            equipOptionsByKey: equipOptionsByKey,
            equipRanksByGroup: equipRanksByGroup,
            gachaGroupsById: gachaGroupsById,
            packsById: packsById,
            passesById: passesById,
            passLevelsByGroup: passLevelsByGroup,
            evilCastleFloorsById: evilCastleFloorsById,
            resourceNamesById: resourceNames,
            useItemNamesById: useItemNames,
            foodNamesById: foodNames,
            questItemNamesById: questItemNames,
            titleNamesById: titleNames,
            pictorialTotals: pictorialTotals,
            towerTotals: towerTotals
        )
    }

    // MARK: - SQLite Blob Readers

    private static func forEachProtoRow(_ db: OpaquePointer, table: String, _ body: ([ProtoField]) -> Void) throws {
        let sql = "SELECT ProtoBuf FROM \(table)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LauncherError("读取表 \(table) 失败。")
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let len = Int(sqlite3_column_bytes(stmt, 0))
            if len > 0, let ptr = sqlite3_column_blob(stmt, 0) {
                let data = Data(bytes: ptr, count: len)
                if let fields = try? ProtoReader.readFields(data) {
                    body(fields)
                }
            }
        }
    }

    private static func countRows(_ db: OpaquePointer, table: String) -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table)", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return 0
        }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    private static func loadTextTable(_ db: OpaquePointer, table: String) throws -> [Int: String] {
        var map: [Int: String] = [:]
        map.reserveCapacity(25_000)
        try forEachProtoRow(db, table: table) { fields in
            var id = 0
            var fallback = ""
            var cn = ""
            var tw = ""
            for f in fields {
                switch f.number {
                case 2: id = f.intValue
                case 3: fallback = f.stringValue
                case 4: cn = f.stringValue
                case 7: tw = f.stringValue
                default: break
                }
            }
            if id > 0 {
                let resolved = !cn.isEmpty ? cn : (!tw.isEmpty ? tw : fallback)
                if !resolved.isEmpty { map[id] = resolved }
            }
        }
        return map
    }

    private static func loadCharTable(_ db: OpaquePointer, nameText: [Int: String]) throws -> ([Int: CharDesign], [Int: CharDesign]) {
        var byId: [Int: CharDesign] = [:]
        var byUnique: [Int: CharDesign] = [:]
        try forEachProtoRow(db, table: "CharTable") { fields in
            var id = 0, uniqueId = 0, nameId = 0, element = 0, grade = 0
            var hp = 0.0, atk = 0.0, matk = 0.0, critRate = 0.0, critDmg = 0.0
            for f in fields {
                switch f.number {
                case 2: nameId = f.intValue
                case 3: critRate = f.doubleValue
                case 4: critDmg = f.doubleValue
                case 6: element = f.intValue
                case 9: grade = f.intValue
                case 11: hp = f.doubleValue
                case 12: id = f.intValue
                case 14: matk = f.doubleValue
                case 17: atk = f.doubleValue
                case 20: uniqueId = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            let design = CharDesign(
                id: id,
                uniqueCharId: uniqueId,
                name: nameText[nameId] ?? "",
                element: element,
                grade: grade,
                baseHP: hp,
                baseAtk: atk,
                baseMatk: matk,
                baseCritRate: critRate,
                baseCritDmg: critDmg
            )
            byId[id] = design
            if uniqueId > 0, byUnique[uniqueId] == nil || (!design.name.isEmpty && grade > (byUnique[uniqueId]?.grade ?? 0)) {
                byUnique[uniqueId] = design
            }
        }
        return (byId, byUnique)
    }

    private static func loadCostumeTable(_ db: OpaquePointer, nameText: [Int: String]) throws -> [Int: CostumeDesign] {
        var map: [Int: CostumeDesign] = [:]
        try forEachProtoRow(db, table: "CostumeTable") { fields in
            var id = 0, nameId = 0, uniqueCharId = 0, maxLevel = 0
            for f in fields {
                switch f.number {
                case 9: nameId = f.intValue
                case 11: id = f.intValue
                case 15: maxLevel = f.intValue
                case 27: uniqueCharId = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            map[id] = CostumeDesign(
                id: id,
                name: nameText[nameId] ?? "",
                useUniqueCharId: uniqueCharId,
                maxLevel: maxLevel
            )
        }
        return map
    }

    private static func loadEquipmentTable(_ db: OpaquePointer, nameText: [Int: String]) throws -> [Int: EquipDesign] {
        var map: [Int: EquipDesign] = [:]
        try forEachProtoRow(db, table: "EquipmentTable") { fields in
            var id = 0, nameId = 0, grade = 0, quality = 0, slot = 0, privChar = 0, rankGroup = 0, maxLevel = 9
            for f in fields {
                switch f.number {
                case 3: grade = f.intValue
                case 6: id = f.intValue
                case 10: nameId = f.intValue
                case 13: maxLevel = f.intValue
                case 16: privChar = f.intValue
                case 18: quality = f.intValue
                case 19: rankGroup = f.intValue
                case 20: slot = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            map[id] = EquipDesign(
                id: id,
                name: nameText[nameId] ?? "",
                grade: grade,
                qualityType: quality,
                slotType: slot,
                privateUniqueCharId: privChar,
                rankGroupId: rankGroup,
                maxLevel: maxLevel
            )
        }
        return map
    }

    private static func loadEquipmentOptionTable(_ db: OpaquePointer) throws -> [EquipOptionKey: EquipOptionDesign] {
        var map: [EquipOptionKey: EquipOptionDesign] = [:]
        try forEachProtoRow(db, table: "EquipmentOptionTable") { fields in
            var groupId = 0, optionId = 0
            var defaultVal = 0.0, growthVal = 0.0
            var levelVals: [Float] = [], r1: [Float] = [], r2: [Float] = [], r3: [Float] = []
            for f in fields {
                switch f.number {
                case 1: defaultVal = f.doubleValue
                case 3: groupId = f.intValue
                case 4: growthVal = f.doubleValue
                case 5: optionId = f.intValue
                case 6: levelVals.append(contentsOf: decodeFloatList(f))
                case 7: r1.append(contentsOf: decodeFloatList(f))
                case 8: r2.append(contentsOf: decodeFloatList(f))
                case 9: r3.append(contentsOf: decodeFloatList(f))
                default: break
                }
            }
            guard groupId > 0, optionId > 0 else { return }
            let design = EquipOptionDesign(
                groupId: groupId,
                optionId: optionId,
                defaultValue: defaultVal,
                growthValue: growthVal,
                levelValues: levelVals,
                rankValues1: r1,
                rankValues2: r2,
                rankValues3: r3
            )
            map[EquipOptionKey(groupId: groupId, optionId: optionId)] = design
        }
        return map
    }

    private static func loadEquipmentRankTable(_ db: OpaquePointer) throws -> [Int: [EquipRankDesign]] {
        var map: [Int: [EquipRankDesign]] = [:]
        try forEachProtoRow(db, table: "EquipmentRankTable") { fields in
            var groupId = 0, slotIdx = 0
            var points: [Int] = [], values: [Int] = []
            for f in fields {
                switch f.number {
                case 1: groupId = f.intValue
                case 2: points.append(contentsOf: decodeVarintList(f))
                case 3: slotIdx = f.intValue
                case 5: values.append(contentsOf: decodeVarintList(f))
                default: break
                }
            }
            guard groupId > 0 else { return }
            map[groupId, default: []].append(EquipRankDesign(
                groupId: groupId,
                slotIndex: slotIdx,
                growthPoints: points,
                rankValues: values
            ))
        }
        return map
    }

    private static func loadGachaGroupTable(
        _ db: OpaquePointer,
        nameText: [Int: String],
        localText: [Int: String]
    ) throws -> [Int: GachaGroupDesign] {
        var map: [Int: GachaGroupDesign] = [:]
        try forEachProtoRow(db, table: "GachaGroupTable") { fields in
            var id = 0, nameId = 0, localId = 0, gachaType = 0, pickupItemId = 0
            for f in fields {
                switch f.number {
                case 13: localId = f.intValue
                case 14: nameId = f.intValue
                case 17: gachaType = f.intValue
                case 18: id = f.intValue
                case 26: pickupItemId = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            let name = nameText[nameId] ?? localText[localId] ?? ""
            map[id] = GachaGroupDesign(id: id, name: name, gachaType: gachaType, pickupItemId: pickupItemId)
        }
        return map
    }

    private static func loadPackTable(_ db: OpaquePointer, nameText: [Int: String]) throws -> [Int: PackDesign] {
        var map: [Int: PackDesign] = [:]
        try forEachProtoRow(db, table: "PackTable") { fields in
            var id = 0, nameId = 0, packType = 0, hide = 0
            var counts = [[Int]](repeating: [], count: 5)
            var ids = [[Int]](repeating: [], count: 5)
            var types = [[Int]](repeating: [], count: 5)

            for f in fields {
                switch f.number {
                case 25: id = f.intValue
                case 48: hide = f.intValue
                case 50: nameId = f.intValue
                case 55: packType = f.intValue
                case 29...33: counts[f.number - 29].append(contentsOf: decodeVarintList(f))
                case 34...38: ids[f.number - 34].append(contentsOf: decodeVarintList(f))
                case 39...43: types[f.number - 39].append(contentsOf: decodeVarintList(f))
                default: break
                }
            }
            guard id > 0 else { return }
            var tiers: [[PackRewardItem]] = []
            for idx in 0..<5 {
                let n = min(counts[idx].count, ids[idx].count, types[idx].count)
                if n > 0 {
                    var items: [PackRewardItem] = []
                    for j in 0..<n {
                        items.append(PackRewardItem(type: types[idx][j], id: ids[idx][j], count: counts[idx][j]))
                    }
                    tiers.append(items)
                }
            }
            map[id] = PackDesign(
                id: id,
                name: nameText[nameId] ?? "",
                packType: packType,
                isHidden: hide != 0,
                tierRewards: tiers
            )
        }
        return map
    }

    private static func loadPassTable(
        _ db: OpaquePointer,
        nameText: [Int: String],
        localText: [Int: String]
    ) throws -> [Int: PassDesign] {
        var map: [Int: PassDesign] = [:]
        try forEachProtoRow(db, table: "PassTable") { fields in
            var id = 0, levelGroupId = 0, nameId = 0, bannerFontId = 0, passType = 0
            for f in fields {
                switch f.number {
                case 1: bannerFontId = f.intValue
                case 6: id = f.intValue
                case 11: levelGroupId = f.intValue
                case 12: nameId = f.intValue
                case 13: passType = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            let name = nameText[nameId] ?? localText[nameId] ?? localText[bannerFontId] ?? ""
            map[id] = PassDesign(id: id, name: name, levelGroupId: levelGroupId, passType: passType)
        }
        return map
    }

    private static func loadPassLevelTable(_ db: OpaquePointer) throws -> [Int: [PassLevelDesign]] {
        var map: [Int: [PassLevelDesign]] = [:]
        try forEachProtoRow(db, table: "PassLevelTable") { fields in
            var groupId = 0, level = 0, needExp = 0
            var bCount = 0, bId = 0, bType = 0
            var pCount = 0, pId = 0, pType = 0
            for f in fields {
                switch f.number {
                case 1: bCount = f.intValue
                case 2: bId = f.intValue
                case 3: bType = f.intValue
                case 4: groupId = f.intValue
                case 5: level = f.intValue
                case 6: needExp = f.intValue
                case 7: pCount = f.intValue
                case 8: pId = f.intValue
                case 9: pType = f.intValue
                default: break
                }
            }
            guard groupId > 0 else { return }
            map[groupId, default: []].append(PassLevelDesign(
                groupId: groupId,
                level: level,
                nextNeedExp: needExp,
                basicType: bType,
                basicId: bId,
                basicCount: bCount,
                premiumType: pType,
                premiumId: pId,
                premiumCount: pCount
            ))
        }
        for (k, v) in map {
            map[k] = v.sorted { $0.level < $1.level }
        }
        return map
    }

    private static func loadEvilCastleTable(_ db: OpaquePointer) throws -> [Int: EvilCastleFloorDesign] {
        var map: [Int: EvilCastleFloorDesign] = [:]
        try forEachProtoRow(db, table: "EvilCastleTable") { fields in
            var id = 0
            var counts: [Int] = [], ids: [Int] = [], types: [Int] = []
            for f in fields {
                switch f.number {
                case 2: counts.append(contentsOf: decodeVarintList(f))
                case 3: ids.append(contentsOf: decodeVarintList(f))
                case 4: types.append(contentsOf: decodeVarintList(f))
                case 16: id = f.intValue
                default: break
                }
            }
            guard id > 0 else { return }
            let n = min(counts.count, ids.count, types.count)
            var rewards: [PackRewardItem] = []
            for idx in 0..<n {
                rewards.append(PackRewardItem(type: types[idx], id: ids[idx], count: counts[idx]))
            }
            map[id] = EvilCastleFloorDesign(id: id, rewards: rewards)
        }
        return map
    }

    private static func loadSimpleItemNames(
        _ db: OpaquePointer,
        table: String,
        idField: Int,
        nameField: Int,
        nameText: [Int: String]
    ) throws -> [Int: String] {
        var map: [Int: String] = [:]
        try forEachProtoRow(db, table: table) { fields in
            var id = 0, nameId = 0
            for f in fields {
                if f.number == idField { id = f.intValue }
                if f.number == nameField { nameId = f.intValue }
            }
            if id > 0, let nm = nameText[nameId], !nm.isEmpty {
                map[id] = nm
            }
        }
        return map
    }

    private static func loadTitleTable(
        _ db: OpaquePointer,
        nameText: [Int: String],
        localText: [Int: String]
    ) throws -> [Int: String] {
        var map: [Int: String] = [:]
        try forEachProtoRow(db, table: "TitleItemTable") { fields in
            var id = 0
            var nameTextIdStr = ""
            for f in fields {
                if f.number == 2 { id = f.intValue }
                if f.number == 5 { nameTextIdStr = f.stringValue }
            }
            if id > 0, let textKey = Int(nameTextIdStr.trimmingCharacters(in: .whitespaces)) {
                if let resolved = localText[textKey] ?? nameText[textKey], !resolved.isEmpty {
                    map[id] = resolved
                }
            }
        }
        return map
    }

    private static func decodeVarintList(_ field: ProtoField) -> [Int] {
        if field.wireType == 2 {
            return (try? ProtoReader.readPackedVarints(field.bytes)) ?? []
        }
        return [field.intValue]
    }

    private static func decodeFloatList(_ field: ProtoField) -> [Float] {
        if field.wireType == 2 {
            return ProtoReader.readPackedFloats(field.bytes)
        }
        if field.wireType == 5, field.bytes.count >= 4 {
            return ProtoReader.readPackedFloats(field.bytes)
        }
        return []
    }
}
