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
    public let elementIconSpriteName: String?
    public let portraitSpriteName: String?
    public let iconSpriteName: String?
    public let potentialCount: Int
    public let isMaxPlus: Bool

    public var plusLabel: String { "+\(record.level)" }
}

public struct EnrichedEquipment: Identifiable, Sendable, Equatable {
    public var id: Int64 { record.invenIndex }
    public let record: EquipRecord
    public let name: String
    public let iconSpriteName: String?
    public let grade: Int
    public let gradeLabel: String
    public let qualityType: Int
    public let qualityLabel: String
    public let slotType: Int
    public let slotLabel: String
    public let exclusiveCharName: String?
    public let equippedByCharName: String?
    public let equippedByPortraitSpriteName: String?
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
    public let elementIconSpriteName: String?
    public let portraitSpriteName: String?
    public let grade: Int
    public let currentCostumeName: String
    public let ownedCostumes: [EnrichedCostume]
    public let maxCostumePlus: Int
    public let totalPotentialNodes: Int
    public let equippedItems: [EnrichedEquipment]
    public let isAwakened: Bool
    public let imprintLevels: [Int]
    public let averageEquipScore: Int?

    public let computedHP: Int
    public let computedAtk: Int
    public let computedMatk: Int
    public let computedCritRate: Double
    public let computedCritDmg: Double
    public let primaryStatLabel: String
    public let primaryStatValue: Int

    public var critDmgFormatted: String {
        String(format: "%.2f%%", computedCritDmg)
    }

    public var critRateFormatted: String {
        String(format: "%.1f%%", computedCritRate)
    }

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
        // 1. 先构建角色基础索引与当前穿戴立绘索引
        var charNameByInven: [Int64: String] = [:]
        var uniqueCharByInven: [Int64: Int] = [:]
        var costumesByInven: [Int64: CostumeRecord] = [:]
        for cos in snapshot.costumes {
            costumesByInven[cos.invenIndex] = cos
        }
        var charPortraitByInven: [Int64: String] = [:]

        for ch in snapshot.chars {
            let design = catalog?.charsById[ch.charId]
            let resolvedName = (design?.name.isEmpty == false ? design?.name : nil) ?? "角色 #\(ch.charId)"
            charNameByInven[ch.invenIndex] = resolvedName
            uniqueCharByInven[ch.invenIndex] = design?.uniqueCharId ?? 0
            let activeCostumeId = costumesByInven[ch.useCostume]?.costumeId ?? ch.costumeId
            if let spr = catalog?.charPortraitSprite(forCharId: ch.charId, activeCostumeId: activeCostumeId) {
                charPortraitByInven[ch.invenIndex] = spr
            }
        }

        // 2. 解析全部服装
        var costumesByUniqueChar: [Int: [EnrichedCostume]] = [:]
        var enrichedCostumes: [EnrichedCostume] = []
        enrichedCostumes.reserveCapacity(snapshot.costumes.count)

        for cos in snapshot.costumes {
            let design = catalog?.costumesById[cos.costumeId]
            let uniqueId = design?.useUniqueCharId ?? uniqueCharByInven[cos.useChar] ?? 0
            let charDesign = uniqueId > 0 ? catalog?.uniqueCharsById[uniqueId] : nil
            let cosName = (design?.name.isEmpty == false ? design?.name : nil) ?? "服装 #\(cos.costumeId)"
            let ownerName = (charDesign?.name.isEmpty == false ? charDesign?.name : nil)
                ?? charNameByInven[cos.useChar]
                ?? "未知角色"
            let elem = charDesign?.element ?? -1
            let enriched = EnrichedCostume(
                record: cos,
                name: cosName,
                charName: ownerName,
                uniqueCharId: uniqueId,
                grade: charDesign?.grade ?? 0,
                element: elem,
                elementName: charDesign?.elementName ?? "-",
                elementIconSpriteName: elem >= 0 ? catalog?.elementIconSprite(for: elem) : nil,
                portraitSpriteName: catalog?.costumePortraitSprite(for: cos.costumeId),
                iconSpriteName: catalog?.costumeIconSprite(for: cos.costumeId),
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
            let wearerPortrait = eq.useChar > 0 ? charPortraitByInven[eq.useChar] : nil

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
                iconSpriteName: catalog?.equipIconSprite(for: eq.equipId),
                grade: grade,
                gradeLabel: design?.gradeLabel ?? "?",
                qualityType: quality,
                qualityLabel: design?.qualityLabel ?? "",
                slotType: design?.slotType ?? -1,
                slotLabel: design?.slotLabel ?? "装备",
                exclusiveCharName: exclusiveName,
                equippedByCharName: wearerName,
                equippedByPortraitSpriteName: wearerPortrait,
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

            let elem = design?.element ?? -1
            let portrait = catalog?.charPortraitSprite(forCharId: ch.charId, activeCostumeId: activeCostumeId)
                ?? ownedCostumes.first?.portraitSpriteName

            let growth = design.flatMap { catalog?.charLevelGrowthByKey[CharLevelKey(groupId: $0.charGrowthId, level: ch.level)] }
            let rawHP = (design?.baseHP ?? Double(ch.hp)) * (1.0 + (growth?.hpGrowth ?? 0))
            let rawAtk = (design?.baseAtk ?? 0) * (1.0 + (growth?.atkGrowth ?? 0))
            let rawMatk = (design?.baseMatk ?? 0) * (1.0 + (growth?.matkGrowth ?? 0))
            let baseCritRate = (design?.baseCritRate ?? 0.1) + (growth?.critRate ?? 0)
            let baseCritDmg = (design?.baseCritDmg ?? 0.5) + (growth?.critDmg ?? 0)

            var flatHP = 0.0, pctHP = 0.0
            var flatAtk = 0.0, pctAtk = 0.0
            var flatMatk = 0.0, pctMatk = 0.0
            var addCritRate = 0.0, addCritDmg = 0.0

            for eq in equipped {
                let allLines = eq.mainStats + eq.subStats + (eq.privateStat.map { [$0] } ?? [])
                for st in allLines {
                    switch st.optionId {
                    case 1: flatHP += st.rawValue
                    case 2: pctHP += st.rawValue
                    case 3: flatAtk += st.rawValue
                    case 4: pctAtk += st.rawValue
                    case 5: flatMatk += st.rawValue
                    case 6: pctMatk += st.rawValue
                    case 9: addCritRate += st.rawValue
                    case 10: addCritDmg += st.rawValue
                    default: break
                    }
                }
            }

            let computedHP = max(Int(ch.hp), Int(((rawHP + flatHP) * (1.0 + pctHP)).rounded()))
            let computedAtk = Int(((rawAtk + flatAtk) * (1.0 + pctAtk)).rounded())
            let computedMatk = Int(((rawMatk + flatMatk) * (1.0 + pctMatk)).rounded())
            let computedCritRate = (baseCritRate + addCritRate) * 100.0
            let computedCritDmg = (baseCritDmg + addCritDmg) * 100.0

            let (primLabel, primValue): (String, Int) = {
                if computedMatk > computedAtk && (design?.baseMatk ?? 0) > 0 {
                    return ("魔法力", computedMatk)
                }
                if (design?.baseAtk ?? 0) == 0 && (design?.baseMatk ?? 0) == 0 {
                    return ("生命", computedHP)
                }
                if computedAtk == 0 && computedMatk == 0 {
                    return ("生命", computedHP)
                }
                return ("攻击力", computedAtk)
            }()

            enrichedChars.append(EnrichedCharacter(
                record: ch,
                name: name,
                uniqueCharId: uniqueId,
                element: elem,
                elementName: design?.elementName ?? "-",
                elementIconSpriteName: elem >= 0 ? catalog?.elementIconSprite(for: elem) : nil,
                portraitSpriteName: portrait,
                grade: design?.grade ?? 0,
                currentCostumeName: currentCostumeName,
                ownedCostumes: ownedCostumes,
                maxCostumePlus: ownedCostumes.map(\.record.level).max() ?? 0,
                totalPotentialNodes: ownedCostumes.reduce(0) { $0 + $1.potentialCount },
                equippedItems: equipped,
                isAwakened: awake?.isAwake ?? false,
                imprintLevels: imprints,
                averageEquipScore: avgScore,
                computedHP: computedHP,
                computedAtk: computedAtk,
                computedMatk: computedMatk,
                computedCritRate: computedCritRate,
                computedCritDmg: computedCritDmg,
                primaryStatLabel: primLabel,
                primaryStatValue: primValue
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
