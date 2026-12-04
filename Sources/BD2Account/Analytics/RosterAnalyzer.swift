import Foundation

public struct StatLine: Identifiable, Sendable, Equatable {
    public var id: String { "\(optionId)-\(groupId)-\(formattedValue)" }
    public let groupId: Int
    public let optionId: Int
    public let name: String
    public let rawValue: Double
    public let formattedValue: String
}

public struct EnrichedCostume: Identifiable, Sendable, Equatable {
    public var id: Int64 { record.invenIndex }
    public let record: CostumeRecord
    public let name: String
    public let charName: String
    public let uniqueCharId: Int
    public let grade: Int
    public let element: Int
    public let elementName: String
    public let potentialCount: Int
    public let isMaxPlus: Bool

    public var plusLabel: String { "+\(record.level)" }
}

public struct EnrichedEquipment: Identifiable, Sendable, Equatable {
    public var id: Int64 { record.invenIndex }
    public let record: EquipRecord
    public let name: String
    public let grade: Int
    public let gradeLabel: String
    public let qualityType: Int
    public let qualityLabel: String
    public let slotType: Int
    public let slotLabel: String
    public let exclusiveCharName: String?
    public let equippedByCharName: String?
    public let rankLetters: String
    public let mainStats: [StatLine]
    public let subStats: [StatLine]
    public let privateStat: StatLine?
    public let refinePoints: Int
    public let maxRefinePoints: Int
    public let score: Int

    public var fullGradeTag: String {
        qualityLabel.isEmpty ? gradeLabel : "\(gradeLabel) \(qualityLabel)"
    }
}

public struct EnrichedCharacter: Identifiable, Sendable, Equatable {
    public var id: Int64 { record.invenIndex }
    public let record: CharRecord
    public let name: String
    public let uniqueCharId: Int
    public let element: Int
    public let elementName: String
    public let grade: Int
    public let currentCostumeName: String
    public let ownedCostumes: [EnrichedCostume]
    public let maxCostumePlus: Int
    public let totalPotentialNodes: Int
    public let equippedItems: [EnrichedEquipment]
    public let isAwakened: Bool
    public let imprintLevels: [Int]
    public let averageEquipScore: Int?

    public var buildPowerRank: Int {
        record.level * 100
            + maxCostumePlus * 40
            + (averageEquipScore ?? 0) * 5
            + (isAwakened ? 200 : 0)
            + totalPotentialNodes * 10
    }
}

public struct EnrichedAccountData: Sendable, Equatable {
    public let characters: [EnrichedCharacter]
    public let costumes: [EnrichedCostume]
    public let equipments: [EnrichedEquipment]
}

public enum RosterAnalyzer {
    public static func analyze(snapshot: AccountSnapshot, catalog: GameDataCatalog?) -> EnrichedAccountData {
        // 1. 先构建角色基础索引（含 invenIndex -> 角色名称映射，用于关联装备穿戴者与服装归属）
        var charNameByInven: [Int64: String] = [:]
        var uniqueCharByInven: [Int64: Int] = [:]
        for ch in snapshot.chars {
            let design = catalog?.charsById[ch.charId]
            let resolvedName = (design?.name.isEmpty == false ? design?.name : nil) ?? "角色 #\(ch.charId)"
            charNameByInven[ch.invenIndex] = resolvedName
            uniqueCharByInven[ch.invenIndex] = design?.uniqueCharId ?? 0
        }

        // 2. 解析全部服装
        var costumesByInven: [Int64: CostumeRecord] = [:]
        var costumesByUniqueChar: [Int: [EnrichedCostume]] = [:]
        var enrichedCostumes: [EnrichedCostume] = []
        enrichedCostumes.reserveCapacity(snapshot.costumes.count)

        for cos in snapshot.costumes {
            costumesByInven[cos.invenIndex] = cos
            let design = catalog?.costumesById[cos.costumeId]
            let uniqueId = design?.useUniqueCharId ?? uniqueCharByInven[cos.useChar] ?? 0
            let charDesign = uniqueId > 0 ? catalog?.uniqueCharsById[uniqueId] : nil
            let cosName = (design?.name.isEmpty == false ? design?.name : nil) ?? "服装 #\(cos.costumeId)"
            let ownerName = (charDesign?.name.isEmpty == false ? charDesign?.name : nil)
                ?? charNameByInven[cos.useChar]
                ?? "未知角色"
            let enriched = EnrichedCostume(
                record: cos,
                name: cosName,
                charName: ownerName,
                uniqueCharId: uniqueId,
                grade: charDesign?.grade ?? 0,
                element: charDesign?.element ?? -1,
                elementName: charDesign?.elementName ?? "-",
                potentialCount: cos.potentialIds.count,
                isMaxPlus: cos.level >= 5
            )
            enrichedCostumes.append(enriched)
            if uniqueId > 0 {
                costumesByUniqueChar[uniqueId, default: []].append(enriched)
            }
        }
        enrichedCostumes.sort {
            ($0.record.level, $0.grade, $0.potentialCount, $0.record.costumeId)
                > ($1.record.level, $1.grade, $1.potentialCount, $1.record.costumeId)
        }

        // 3. 解析全部装备、计算词条数值与精炼评分
        var equipsByCharInven: [Int64: [EnrichedEquipment]] = [:]
        var enrichedEquips: [EnrichedEquipment] = []
        enrichedEquips.reserveCapacity(snapshot.equips.count)

        for eq in snapshot.equips {
            let design = catalog?.equipsById[eq.equipId]
            let eqName = (design?.name.isEmpty == false ? design?.name : nil) ?? "装备 #\(eq.equipId)"
            let grade = design?.grade ?? 0
            let quality = design?.qualityType ?? 0
            let exclusiveName: String? = {
                guard let uId = design?.privateUniqueCharId, uId > 0 else { return nil }
                return catalog?.charName(forUniqueCharId: uId)
            }()
            let wearerName = eq.useChar > 0 ? charNameByInven[eq.useChar] : nil

            let mainStats = eq.mainOptions.map { resolveStat($0, equip: eq, catalog: catalog) }
            let subStats = eq.subOptions.map { resolveStat($0, equip: eq, catalog: catalog) }
            let privateStat: StatLine? = {
                guard let priv = eq.privateOption, priv.optionId > 0, priv.groupId > 0 else { return nil }
                return resolveStat(priv, equip: eq, catalog: catalog)
            }()

            let rankLetters = formatRankLetters(eq.ranks)
            let refinePoints = eq.ranks.filter { $0 > 0 }.reduce(0) { $0 + min(4, $1) }
            let maxRefinePoints = max(3, eq.ranks.count) * 4
            let score = computeEquipScore(
                grade: grade,
                quality: quality,
                level: eq.level,
                ranks: eq.ranks
            )

            let enriched = EnrichedEquipment(
                record: eq,
                name: eqName,
                grade: grade,
                gradeLabel: design?.gradeLabel ?? "?",
                qualityType: quality,
                qualityLabel: design?.qualityLabel ?? "",
                slotType: design?.slotType ?? -1,
                slotLabel: design?.slotLabel ?? "装备",
                exclusiveCharName: exclusiveName,
                equippedByCharName: wearerName,
                rankLetters: rankLetters,
                mainStats: mainStats,
                subStats: subStats,
                privateStat: privateStat,
                refinePoints: refinePoints,
                maxRefinePoints: maxRefinePoints,
                score: score
            )
            enrichedEquips.append(enriched)
            if eq.useChar > 0 {
                equipsByCharInven[eq.useChar, default: []].append(enriched)
            }
        }
        enrichedEquips.sort {
            ($0.score, $0.record.level, $0.grade, $0.record.equipId)
                > ($1.score, $1.record.level, $1.grade, $1.record.equipId)
        }

        // 4. 聚合角色、服装、装备与觉醒信息
        let awakesByUnique = Dictionary(uniqueKeysWithValues: snapshot.charAwakes.map { ($0.uniqueCharId, $0) })
        var enrichedChars: [EnrichedCharacter] = []
        enrichedChars.reserveCapacity(snapshot.chars.count)

        for ch in snapshot.chars {
            let design = catalog?.charsById[ch.charId]
            let uniqueId = design?.uniqueCharId ?? 0
            let name = (design?.name.isEmpty == false ? design?.name : nil) ?? "角色 #\(ch.charId)"
            let ownedCostumes: [EnrichedCostume]
            if uniqueId > 0, let list = costumesByUniqueChar[uniqueId], !list.isEmpty {
                ownedCostumes = list.sorted { ($0.record.level, $0.record.costumeId) > ($1.record.level, $1.record.costumeId) }
            } else {
                ownedCostumes = enrichedCostumes.filter { $0.record.useChar == ch.invenIndex }
            }

            let activeCostumeId = costumesByInven[ch.useCostume]?.costumeId ?? ch.costumeId
            let currentCostumeName: String = {
                if activeCostumeId > 0, let cosName = catalog?.costumeName(for: activeCostumeId) {
                    return cosName
                }
                return ownedCostumes.first?.name ?? "默认服装"
            }()

            let equipped = (equipsByCharInven[ch.invenIndex] ?? []).sorted { $0.slotType < $1.slotType }
            let avgScore: Int? = equipped.isEmpty
                ? nil
                : Int((Double(equipped.reduce(0) { $0 + $1.score }) / Double(equipped.count)).rounded())

            let awake = uniqueId > 0 ? awakesByUnique[uniqueId] : nil
            let imprints = awake.map { [$0.imprintSlot1Level, $0.imprintSlot2Level, $0.imprintSlot3Level] } ?? []

            enrichedChars.append(EnrichedCharacter(
                record: ch,
                name: name,
                uniqueCharId: uniqueId,
                element: design?.element ?? -1,
                elementName: design?.elementName ?? "-",
                grade: design?.grade ?? 0,
                currentCostumeName: currentCostumeName,
                ownedCostumes: ownedCostumes,
                maxCostumePlus: ownedCostumes.map(\.record.level).max() ?? 0,
                totalPotentialNodes: ownedCostumes.reduce(0) { $0 + $1.potentialCount },
                equippedItems: equipped,
                isAwakened: awake?.isAwake ?? false,
                imprintLevels: imprints,
                averageEquipScore: avgScore
            ))
        }
        enrichedChars.sort { ($0.buildPowerRank, $0.record.charId) > ($1.buildPowerRank, $1.record.charId) }

        return EnrichedAccountData(
            characters: enrichedChars,
            costumes: enrichedCostumes,
            equipments: enrichedEquips
        )
    }

    private static func resolveStat(
        _ opt: EquipOptionRecord,
        equip: EquipRecord,
        catalog: GameDataCatalog?
    ) -> StatLine {
        let name = catalog?.statName(forOptionId: opt.optionId) ?? "属性 #\(opt.optionId)"
        guard let catalog,
              let design = catalog.equipOptionsByKey[EquipOptionKey(groupId: opt.groupId, optionId: opt.optionId)] else {
            return StatLine(groupId: opt.groupId, optionId: opt.optionId, name: name, rawValue: 0, formattedValue: "-")
        }
        let val = design.computeValue(level: equip.level, ranks: equip.ranks)
        let formatted = catalog.formatStatValue(optionId: opt.optionId, value: val)
        return StatLine(groupId: opt.groupId, optionId: opt.optionId, name: name, rawValue: val, formattedValue: formatted)
    }

    public static func formatRankLetters(_ ranks: [Int]) -> String {
        guard !ranks.isEmpty, ranks.contains(where: { $0 > 0 }) else {
            return "未精炼"
        }
        return ranks.map { rank -> String in
            switch rank {
            case 1: return "C"
            case 2: return "B"
            case 3: return "A"
            case 4: return "S"
            default: return "-"
            }
        }.joined(separator: "/")
    }

    public static func computeEquipScore(grade: Int, quality: Int, level: Int, ranks: [Int]) -> Int {
        let gradePts: Double = switch grade {
        case 4: 40
        case 3: 28
        case 2: 18
        case 1: 10
        default: 10
        }
        let qualityPts: Double = switch quality {
        case 3: 20
        case 2: 14
        case 1: 8
        default: 4
        }
        let levelPts = Double(min(9, max(0, level))) / 9.0 * 10.0
        let rankSum = ranks.prefix(3).reduce(0) { acc, r in
            acc + min(4, max(0, r))
        }
        let refinePts = Double(rankSum) / 12.0 * 30.0
        return max(0, min(100, Int((gradePts + qualityPts + levelPts + refinePts).rounded())))
    }
}
