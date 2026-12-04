import BD2Core
import Foundation

// MARK: - Lightweight Protobuf Wire Codec

public struct ProtoWriter {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeVarint(_ fieldNumber: Int, value: UInt64) {
        appendRawVarint(UInt64((fieldNumber << 3) | 0))
        appendRawVarint(value)
    }

    public mutating func writeInt32(_ fieldNumber: Int, value: Int32) {
        writeVarint(fieldNumber, value: UInt64(bitPattern: Int64(value)))
    }

    public mutating func writeSInt32(_ fieldNumber: Int, value: Int32) {
        let zigzag = UInt32(bitPattern: (value << 1) ^ (value >> 31))
        writeVarint(fieldNumber, value: UInt64(zigzag))
    }

    public mutating func writeBool(_ fieldNumber: Int, value: Bool) {
        writeVarint(fieldNumber, value: value ? 1 : 0)
    }

    public mutating func writeBytes(_ fieldNumber: Int, bytes: Data) {
        appendRawVarint(UInt64((fieldNumber << 3) | 2))
        appendRawVarint(UInt64(bytes.count))
        data.append(bytes)
    }

    public mutating func writeString(_ fieldNumber: Int, value: String) {
        writeBytes(fieldNumber, bytes: Data(value.utf8))
    }

    private mutating func appendRawVarint(_ value: UInt64) {
        var v = value
        while true {
            let byte = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 {
                data.append(byte | 0x80)
            } else {
                data.append(byte)
                break
            }
        }
    }
}

public struct ProtoField {
    public let number: Int
    public let wireType: Int
    public let varint: UInt64
    public let bytes: Data
}

public enum ProtoReader {
    public static func readFields(_ data: Data) throws -> [ProtoField] {
        var fields: [ProtoField] = []
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let tag = try readVarint(bytes, offset: &offset)
            let fieldNumber = Int(tag >> 3)
            let wireType = Int(tag & 0x7)
            switch wireType {
            case 0:
                let v = try readVarint(bytes, offset: &offset)
                fields.append(ProtoField(number: fieldNumber, wireType: 0, varint: v, bytes: Data()))
            case 1:
                guard offset + 8 <= bytes.count else { throw LauncherError("Protobuf fixed64 越界。") }
                let slice = Data(bytes[offset..<(offset + 8)])
                offset += 8
                fields.append(ProtoField(number: fieldNumber, wireType: 1, varint: 0, bytes: slice))
            case 2:
                let len = Int(try readVarint(bytes, offset: &offset))
                guard len >= 0, offset + len <= bytes.count else { throw LauncherError("Protobuf length-delimited 越界。") }
                let slice = Data(bytes[offset..<(offset + len)])
                offset += len
                fields.append(ProtoField(number: fieldNumber, wireType: 2, varint: 0, bytes: slice))
            case 5:
                guard offset + 4 <= bytes.count else { throw LauncherError("Protobuf fixed32 越界。") }
                let slice = Data(bytes[offset..<(offset + 4)])
                offset += 4
                fields.append(ProtoField(number: fieldNumber, wireType: 5, varint: 0, bytes: slice))
            default:
                throw LauncherError("不支持的 Protobuf wireType: \(wireType)")
            }
        }
        return fields
    }

    public static func readPackedVarints(_ data: Data) throws -> [Int] {
        var result: [Int] = []
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let v = try readVarint(bytes, offset: &offset)
            result.append(Int(Int64(bitPattern: v)))
        }
        return result
    }

    public static func readDouble(_ data: Data) -> Double {
        guard data.count >= 8 else { return 0 }
        let bytes = [UInt8](data.prefix(8))
        var raw: UInt64 = 0
        for i in 0..<8 {
            raw |= UInt64(bytes[i]) << (i * 8)
        }
        return Double(bitPattern: raw)
    }

    public static func readPackedFloats(_ data: Data) -> [Float] {
        let bytes = [UInt8](data)
        var result: [Float] = []
        var offset = 0
        while offset + 4 <= bytes.count {
            let raw = UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
            result.append(Float(bitPattern: raw))
            offset += 4
        }
        return result
    }

    private static func readVarint(_ bytes: [UInt8], offset: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        var shift = 0
        while offset < bytes.count {
            let b = bytes[offset]
            offset += 1
            result |= UInt64(b & 0x7f) << shift
            if (b & 0x80) == 0 {
                return result
            }
            shift += 7
            if shift > 63 { throw LauncherError("Protobuf varint 溢出。") }
        }
        throw LauncherError("Protobuf varint 截断。")
    }
}

public extension ProtoField {
    var int64Value: Int64 { Int64(bitPattern: varint) }
    var intValue: Int { Int(truncatingIfNeeded: int64Value) }
    var boolValue: Bool { varint != 0 }
    var stringValue: String { String(data: bytes, encoding: .utf8) ?? "" }
    var doubleValue: Double { ProtoReader.readDouble(bytes) }
}

// MARK: - Domain Models (Read-Only)

public struct MaintenanceInfoResult: Sendable, Equatable {
    public let version: String
    public let bundleVersion: String
}

public struct ServerEndpoints: Sendable, Equatable {
    public let appVersion: String
    public let bundleVersion: String
    public let apiBaseURL: URL
    public let gameDataURL: URL?
    public let serverDataURL: URL?
    public let redeemURL: URL?
}

public struct UserProfile: Codable, Sendable, Equatable {
    public let ownerIndex: Int64
    public let nickname: String
    public let gold: Int64
    public let freeJewelry: Int64
    public let jewelry: Int64
    public let exp: Int
    public let portraitCostumeId: Int
    public let pvpTicket: Int
    public let medal: Int
    public let evilCastleCoin: Int
    public let mileage: Int
    public let hopePowder: Int
    public let joinTime: Int64
    public let loginDate: Int64
    public let guildCoin: Int64
    public let cafeteriaCoin: Int64
    public let miniGameCoin: Int64
    public let colosseumCoin: Int
    public let fishingCoin: Int
    public let titleId: Int
    public let equipMileage: Int64

    public var totalJewelry: Int64 { freeJewelry + jewelry }
}

public struct CharRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64 { invenIndex }
    public let invenIndex: Int64
    public let charId: Int
    public let hp: Int64
    public let level: Int
    public let costumeId: Int
    public let exp: Int
    public let useCostume: Int64
    public let talentLevel: Int
    public let connectPotentialCostume: Int
}

public struct CostumeRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64 { invenIndex }
    public let invenIndex: Int64
    public let costumeId: Int
    public let level: Int
    public let useChar: Int64
    public let potentialIds: [Int]
    public let designId: Int
    public let burstLevel: Int
}

public struct EquipOptionRecord: Codable, Sendable, Equatable {
    public let groupId: Int
    public let optionId: Int
}

public struct EquipRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64 { invenIndex }
    public let invenIndex: Int64
    public let useChar: Int64
    public let lockFlag: Int
    public let equipId: Int
    public let level: Int
    public let mainOptions: [EquipOptionRecord]
    public let subOptions: [EquipOptionRecord]
    public let privateOption: EquipOptionRecord?
    public let ranks: [Int]
    public let mark: String
}

public struct ItemRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64 { invenIndex }
    public let invenIndex: Int64
    public let itemId: Int
    public let type: Int
    public let count: Int
}

public struct PackRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let clearQuestCount: Int
    public let isPackComplete: Bool
    public let questLevel: Int
    public let subQuestCount: Int
    public let isBuy: Bool
}

public struct PictorialRecord: Codable, Sendable, Equatable {
    public let id: Int
    public let groupId: Int
}

public struct AchievementRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { groupId }
    public let groupId: Int
    public let value: Int64
    public let maxClearId: Int
    public let contentsGroup: Int
}

public struct PassRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let exp: Int
    public let activePremium1: Bool
}

public struct GachaRewardSummary: Codable, Sendable, Equatable {
    public let itemIds: [Int]
    public let charIds: [Int]
    public let costumeIds: [Int]
    public let equipIds: [Int]

    public init(itemIds: [Int], charIds: [Int], costumeIds: [Int], equipIds: [Int]) {
        self.itemIds = itemIds
        self.charIds = charIds
        self.costumeIds = costumeIds
        self.equipIds = equipIds
    }

    public var totalCount: Int {
        itemIds.count + charIds.count + costumeIds.count + equipIds.count
    }
}

public struct GachaLogRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: String { "\(logTime)-\(gachaGroupId)-\(gachaId)" }
    public let gachaGroupId: Int
    public let gachaId: Int
    public let buyType: Int
    public let gachaCount: Int
    public let getPoint: Int
    public let gachaType: Int
    public let pickupItemId: Int
    public let rewards: GachaRewardSummary
    public let logTime: Int64

    public init(
        gachaGroupId: Int,
        gachaId: Int,
        buyType: Int,
        gachaCount: Int,
        getPoint: Int,
        gachaType: Int,
        pickupItemId: Int,
        rewards: GachaRewardSummary,
        logTime: Int64
    ) {
        self.gachaGroupId = gachaGroupId
        self.gachaId = gachaId
        self.buyType = buyType
        self.gachaCount = gachaCount
        self.getPoint = getPoint
        self.gachaType = gachaType
        self.pickupItemId = pickupItemId
        self.rewards = rewards
        self.logTime = logTime
    }
}

public struct GachaTotalCountRecord: Codable, Sendable, Equatable {
    public let gachaLogType: Int
    public let char5PickUpCostume: Int
    public let char5Costume: Int
    public let char4Costume: Int
    public let char3Costume: Int
    public let char5PickUpEquip4: Int
    public let char5Equip4: Int
    public let char5Equip3: Int
    public let char4Equip4: Int
    public let char4Equip3: Int
    public let char4Equip2: Int
    public let char3Equip4: Int
    public let char3Equip3: Int
    public let char3Equip2: Int
}

public struct GachaScheduleRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { groupId }
    public let groupId: Int
    public let startTime: Int64
    public let endTime: Int64
}

public struct GachaUserRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { groupId }
    public let groupId: Int
    public let point: Int
    public let totalBuyCount: Int
    public let oneFreePickCount: Int
    public let tenFreePickCount: Int
}

public struct EvilCastleRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { stageIndex }
    public let rank: Int
    public let stageIndex: Int
    public let point: Int
    public let seasonHighestPoint: Int
    public let isRewarded: Bool

    public init(rank: Int, stageIndex: Int, point: Int, seasonHighestPoint: Int, isRewarded: Bool) {
        self.rank = rank
        self.stageIndex = stageIndex
        self.point = point
        self.seasonHighestPoint = seasonHighestPoint
        self.isRewarded = isRewarded
    }
}

public struct EvilCastleTowerRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: Int
    public let battleChallengeIndex: Int
    public let battleMode: Int

    public init(id: Int, battleChallengeIndex: Int, battleMode: Int) {
        self.id = id
        self.battleChallengeIndex = battleChallengeIndex
        self.battleMode = battleMode
    }
}

public struct CharAwakeRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: Int { uniqueCharId }
    public let uniqueCharId: Int
    public let imprintSlot1Level: Int
    public let imprintSlot2Level: Int
    public let imprintSlot3Level: Int
    public let isAwake: Bool

    public init(
        uniqueCharId: Int,
        imprintSlot1Level: Int,
        imprintSlot2Level: Int,
        imprintSlot3Level: Int,
        isAwake: Bool
    ) {
        self.uniqueCharId = uniqueCharId
        self.imprintSlot1Level = imprintSlot1Level
        self.imprintSlot2Level = imprintSlot2Level
        self.imprintSlot3Level = imprintSlot3Level
        self.isAwake = isAwake
    }
}

public struct AccountSnapshot: Codable, Sendable, Equatable {
    public let syncedAt: Date
    public let appVersion: String
    public let bundleVersion: String
    public let profile: UserProfile
    public let chars: [CharRecord]
    public let costumes: [CostumeRecord]
    public let equips: [EquipRecord]
    public let items: [ItemRecord]
    public let packs: [PackRecord]
    public let pictorials: [PictorialRecord]
    public let achievements: [AchievementRecord]
    public let passes: [PassRecord]
    public let gachaLogs: [GachaLogRecord]
    public let gachaTotals: [GachaTotalCountRecord]
    public let gachaSchedules: [GachaScheduleRecord]
    public let gachaUsers: [GachaUserRecord]
    public let evilCastles: [EvilCastleRecord]
    public let evilCastleTowers: [EvilCastleTowerRecord]
    public let charAwakes: [CharAwakeRecord]
    public let endpointBytes: [String: Int]

    public init(
        syncedAt: Date,
        appVersion: String,
        bundleVersion: String,
        profile: UserProfile,
        chars: [CharRecord],
        costumes: [CostumeRecord],
        equips: [EquipRecord],
        items: [ItemRecord],
        packs: [PackRecord],
        pictorials: [PictorialRecord],
        achievements: [AchievementRecord],
        passes: [PassRecord],
        gachaLogs: [GachaLogRecord],
        gachaTotals: [GachaTotalCountRecord],
        gachaSchedules: [GachaScheduleRecord],
        gachaUsers: [GachaUserRecord],
        evilCastles: [EvilCastleRecord] = [],
        evilCastleTowers: [EvilCastleTowerRecord] = [],
        charAwakes: [CharAwakeRecord] = [],
        endpointBytes: [String: Int]
    ) {
        self.syncedAt = syncedAt
        self.appVersion = appVersion
        self.bundleVersion = bundleVersion
        self.profile = profile
        self.chars = chars
        self.costumes = costumes
        self.equips = equips
        self.items = items
        self.packs = packs
        self.pictorials = pictorials
        self.achievements = achievements
        self.passes = passes
        self.gachaLogs = gachaLogs
        self.gachaTotals = gachaTotals
        self.gachaSchedules = gachaSchedules
        self.gachaUsers = gachaUsers
        self.evilCastles = evilCastles
        self.evilCastleTowers = evilCastleTowers
        self.charAwakes = charAwakes
        self.endpointBytes = endpointBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        syncedAt = try c.decode(Date.self, forKey: .syncedAt)
        appVersion = try c.decode(String.self, forKey: .appVersion)
        bundleVersion = try c.decode(String.self, forKey: .bundleVersion)
        profile = try c.decode(UserProfile.self, forKey: .profile)
        chars = try c.decode([CharRecord].self, forKey: .chars)
        costumes = try c.decode([CostumeRecord].self, forKey: .costumes)
        equips = try c.decode([EquipRecord].self, forKey: .equips)
        items = try c.decode([ItemRecord].self, forKey: .items)
        packs = try c.decode([PackRecord].self, forKey: .packs)
        pictorials = try c.decode([PictorialRecord].self, forKey: .pictorials)
        achievements = try c.decode([AchievementRecord].self, forKey: .achievements)
        passes = try c.decode([PassRecord].self, forKey: .passes)
        gachaLogs = try c.decode([GachaLogRecord].self, forKey: .gachaLogs)
        gachaTotals = try c.decode([GachaTotalCountRecord].self, forKey: .gachaTotals)
        gachaSchedules = try c.decode([GachaScheduleRecord].self, forKey: .gachaSchedules)
        gachaUsers = try c.decode([GachaUserRecord].self, forKey: .gachaUsers)
        evilCastles = try c.decodeIfPresent([EvilCastleRecord].self, forKey: .evilCastles) ?? []
        evilCastleTowers = try c.decodeIfPresent([EvilCastleTowerRecord].self, forKey: .evilCastleTowers) ?? []
        charAwakes = try c.decodeIfPresent([CharAwakeRecord].self, forKey: .charAwakes) ?? []
        endpointBytes = try c.decode([String: Int].self, forKey: .endpointBytes)
    }
}

// MARK: - Protobuf Encoders & Decoders

public enum BD2ProtoCodec {
    public static func encodeMaintenanceRequest(seq: Int32 = 1, marketType: Int32 = 6, version: String) -> Data {
        var w = ProtoWriter()
        w.writeInt32(1, value: seq)
        w.writeSInt32(2, value: marketType)
        w.writeString(3, value: version)
        return w.data
    }

    public static func encodeSeqRequest(seq: Int32) -> Data {
        var w = ProtoWriter()
        w.writeInt32(1, value: seq)
        return w.data
    }

    public static func encodeLoginUserRequest(
        seq: Int32 = 1,
        accessToken: String,
        marketType: Int32 = 6,
        version: String,
        userOs: String = "Windows"
    ) -> Data {
        var env = ProtoWriter()
        env.writeBool(1, value: true)
        env.writeBool(2, value: true)

        var w = ProtoWriter()
        w.writeInt32(1, value: seq)
        w.writeString(2, value: accessToken)
        w.writeInt32(3, value: marketType)
        w.writeString(4, value: version)
        w.writeString(5, value: userOs)
        w.writeBytes(6, bytes: env.data)
        return w.data
    }

    public static func decodeMaintenanceReply(_ data: Data) throws -> MaintenanceInfoResult {
        var version = ""
        var bundleVersion = ""
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            for mf in try ProtoReader.readFields(f.bytes) where mf.wireType == 2 {
                if mf.number == 2 { version = mf.stringValue }
                if mf.number == 3 { bundleVersion = mf.stringValue }
            }
        }
        guard !version.isEmpty else {
            throw LauncherError("MaintenanceInfo 未返回客户端版本号。")
        }
        return MaintenanceInfoResult(version: version, bundleVersion: bundleVersion)
    }

    public static func decodeServerEndpoints(_ data: Data, appVersion: String, bundleVersion: String) throws -> ServerEndpoints {
        var strings: [String] = []
        func collectStrings(_ buf: Data) throws {
            for f in try ProtoReader.readFields(buf) where f.wireType == 2 {
                if let s = String(data: f.bytes, encoding: .utf8), s.hasPrefix("https://") {
                    strings.append(s)
                } else if let nested = try? ProtoReader.readFields(f.bytes), !nested.isEmpty {
                    try collectStrings(f.bytes)
                }
            }
        }
        try collectStrings(data)
        guard let apiStr = strings.first(where: { $0.contains("api.bd2") }),
              let apiURL = URL(string: apiStr) else {
            throw LauncherError("ServerInfo 未返回有效的游戏服网关地址。")
        }
        let gameDataURL = strings.first(where: { $0.contains("/GameData") }).flatMap(URL.init(string:))
        let serverDataURL = strings.first(where: { $0.contains("/ServerData") }).flatMap(URL.init(string:))
        let redeemURL = strings.first(where: { $0.contains("redeem.") }).flatMap(URL.init(string:))
        return ServerEndpoints(
            appVersion: appVersion,
            bundleVersion: bundleVersion,
            apiBaseURL: apiURL,
            gameDataURL: gameDataURL,
            serverDataURL: serverDataURL,
            redeemURL: redeemURL
        )
    }

    public static func decodeLoginUserResponse(_ data: Data) throws -> (profile: UserProfile, userKey: String) {
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var ownerIndex: Int64 = 0
            var nickname = ""
            var userKey = ""
            var gold: Int64 = 0
            var freeJewelry: Int64 = 0
            var jewelry: Int64 = 0
            var exp = 0
            var portraitCostumeId = 0
            var pvpTicket = 0
            var medal = 0
            var evilCastleCoin = 0
            var mileage = 0
            var hopePowder = 0
            var joinTime: Int64 = 0
            var loginDate: Int64 = 0
            var guildCoin: Int64 = 0
            var cafeteriaCoin: Int64 = 0
            var miniGameCoin: Int64 = 0
            var colosseumCoin = 0
            var fishingCoin = 0
            var titleId = 0
            var equipMileage: Int64 = 0

            for uf in try ProtoReader.readFields(f.bytes) {
                switch uf.number {
                case 1: ownerIndex = uf.int64Value
                case 2: nickname = uf.stringValue
                case 3: userKey = uf.stringValue
                case 7: gold = uf.int64Value
                case 8: freeJewelry = uf.int64Value
                case 9: jewelry = uf.int64Value
                case 12: exp = uf.intValue
                case 14: portraitCostumeId = uf.intValue
                case 16: pvpTicket = uf.intValue
                case 17: medal = uf.intValue
                case 18: evilCastleCoin = uf.intValue
                case 23: mileage = uf.intValue
                case 24: hopePowder = uf.intValue
                case 38: joinTime = uf.int64Value
                case 43: loginDate = uf.int64Value
                case 44: guildCoin = uf.int64Value
                case 45: cafeteriaCoin = uf.int64Value
                case 48: miniGameCoin = uf.int64Value
                case 60: colosseumCoin = uf.intValue
                case 61: fishingCoin = uf.intValue
                case 66: titleId = uf.intValue
                case 67: equipMileage = uf.int64Value
                default: break
                }
            }
            guard !userKey.isEmpty else {
                throw LauncherError("LoginUser 响应缺少会话密钥。")
            }
            let profile = UserProfile(
                ownerIndex: ownerIndex,
                nickname: nickname,
                gold: gold,
                freeJewelry: freeJewelry,
                jewelry: jewelry,
                exp: exp,
                portraitCostumeId: portraitCostumeId,
                pvpTicket: pvpTicket,
                medal: medal,
                evilCastleCoin: evilCastleCoin,
                mileage: mileage,
                hopePowder: hopePowder,
                joinTime: joinTime,
                loginDate: loginDate,
                guildCoin: guildCoin,
                cafeteriaCoin: cafeteriaCoin,
                miniGameCoin: miniGameCoin,
                colosseumCoin: colosseumCoin,
                fishingCoin: fishingCoin,
                titleId: titleId,
                equipMileage: equipMileage
            )
            return (profile, userKey)
        }
        throw LauncherError("LoginUser 响应未包含用户信息。")
    }

    public static func decodeCharInfoResponse(_ data: Data) throws -> [CharRecord] {
        var list: [CharRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var invenIndex: Int64 = 0, charId = 0, level = 0, costumeId = 0, exp = 0, talentLevel = 0, connectPotential = 0
            var hp: Int64 = 0, useCostume: Int64 = 0
            for cf in try ProtoReader.readFields(f.bytes) {
                switch cf.number {
                case 1: invenIndex = cf.int64Value
                case 2: charId = cf.intValue
                case 3: hp = cf.int64Value
                case 4: level = cf.intValue
                case 5: costumeId = cf.intValue
                case 6: exp = cf.intValue
                case 7: useCostume = cf.int64Value
                case 8: talentLevel = cf.intValue
                case 13: connectPotential = cf.intValue
                default: break
                }
            }
            list.append(CharRecord(
                invenIndex: invenIndex,
                charId: charId,
                hp: hp,
                level: level,
                costumeId: costumeId,
                exp: exp,
                useCostume: useCostume,
                talentLevel: talentLevel,
                connectPotentialCostume: connectPotential
            ))
        }
        return list
    }

    public static func decodeCostumeInfoResponse(_ data: Data) throws -> [CostumeRecord] {
        var list: [CostumeRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var invenIndex: Int64 = 0, costumeId = 0, level = 0, designId = 0, burstLevel = 0
            var useChar: Int64 = 0
            var potentials: [Int] = []
            for cf in try ProtoReader.readFields(f.bytes) {
                switch cf.number {
                case 1: invenIndex = cf.int64Value
                case 2: costumeId = cf.intValue
                case 3: level = cf.intValue
                case 4: useChar = cf.int64Value
                case 8:
                    if cf.wireType == 2 {
                        potentials.append(contentsOf: (try? ProtoReader.readPackedVarints(cf.bytes)) ?? [])
                    } else {
                        potentials.append(cf.intValue)
                    }
                case 9: designId = cf.intValue
                case 10: burstLevel = cf.intValue
                default: break
                }
            }
            list.append(CostumeRecord(
                invenIndex: invenIndex,
                costumeId: costumeId,
                level: level,
                useChar: useChar,
                potentialIds: potentials,
                designId: designId,
                burstLevel: burstLevel
            ))
        }
        return list
    }

    public static func decodeEquipInfoResponse(_ data: Data) throws -> [EquipRecord] {
        var list: [EquipRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var invenIndex: Int64 = 0, useChar: Int64 = 0
            var lockFlag = 0, equipId = 0, level = 0
            var mainOpts: [EquipOptionRecord] = []
            var subOpts: [EquipOptionRecord] = []
            var privOpt: EquipOptionRecord?
            var ranks: [Int] = []
            var mark = ""
            for ef in try ProtoReader.readFields(f.bytes) {
                switch ef.number {
                case 1: invenIndex = ef.int64Value
                case 2: useChar = ef.int64Value
                case 4: lockFlag = ef.intValue
                case 5:
                    for bf in try ProtoReader.readFields(ef.bytes) {
                        switch bf.number {
                        case 1: equipId = bf.intValue
                        case 2: level = bf.intValue
                        case 3: mainOpts.append(try decodeEquipOption(bf.bytes))
                        case 4: subOpts.append(try decodeEquipOption(bf.bytes))
                        case 5: privOpt = try decodeEquipOption(bf.bytes)
                        case 6:
                            if bf.wireType == 2 {
                                ranks.append(contentsOf: (try? ProtoReader.readPackedVarints(bf.bytes)) ?? [])
                            } else {
                                ranks.append(bf.intValue)
                            }
                        default: break
                        }
                    }
                case 8: mark = ef.stringValue
                default: break
                }
            }
            list.append(EquipRecord(
                invenIndex: invenIndex,
                useChar: useChar,
                lockFlag: lockFlag,
                equipId: equipId,
                level: level,
                mainOptions: mainOpts,
                subOptions: subOpts,
                privateOption: privOpt,
                ranks: ranks,
                mark: mark
            ))
        }
        return list
    }

    private static func decodeEquipOption(_ data: Data) throws -> EquipOptionRecord {
        var groupId = 0, optionId = 0
        for f in try ProtoReader.readFields(data) {
            if f.number == 1 { groupId = f.intValue }
            if f.number == 2 { optionId = f.intValue }
        }
        return EquipOptionRecord(groupId: groupId, optionId: optionId)
    }

    public static func decodeItemInfoResponse(_ data: Data) throws -> [ItemRecord] {
        var list: [ItemRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var invenIndex: Int64 = 0, itemId = 0, type = 0, count = 0
            for it in try ProtoReader.readFields(f.bytes) {
                switch it.number {
                case 1: invenIndex = it.int64Value
                case 2: itemId = it.intValue
                case 3: type = it.intValue
                case 4: count = it.intValue
                default: break
                }
            }
            list.append(ItemRecord(invenIndex: invenIndex, itemId: itemId, type: type, count: count))
        }
        return list
    }

    public static func decodePackInfoResponse(_ data: Data) throws -> [PackRecord] {
        var list: [PackRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var id = 0, clearCount = 0, questLevel = 0, subCount = 0
            var complete = false, isBuy = false
            for pf in try ProtoReader.readFields(f.bytes) {
                switch pf.number {
                case 1: id = pf.intValue
                case 2: clearCount = pf.intValue
                case 3: complete = pf.boolValue
                case 4: questLevel = pf.intValue
                case 6: subCount = pf.intValue
                case 8: isBuy = pf.boolValue
                default: break
                }
            }
            list.append(PackRecord(
                id: id,
                clearQuestCount: clearCount,
                isPackComplete: complete,
                questLevel: questLevel,
                subQuestCount: subCount,
                isBuy: isBuy
            ))
        }
        return list
    }

    public static func decodePictorialBookInfoResponse(_ data: Data) throws -> [PictorialRecord] {
        var list: [PictorialRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var id = 0, groupId = 0
            for pf in try ProtoReader.readFields(f.bytes) {
                if pf.number == 1 { id = pf.intValue }
                if pf.number == 2 { groupId = pf.intValue }
            }
            list.append(PictorialRecord(id: id, groupId: groupId))
        }
        return list
    }

    public static func decodeAchievementInfoResponse(_ data: Data) throws -> [AchievementRecord] {
        var list: [AchievementRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var groupId = 0, maxClearId = 0, contentsGroup = 0
            var value: Int64 = 0
            for af in try ProtoReader.readFields(f.bytes) {
                switch af.number {
                case 1: groupId = af.intValue
                case 2: value = af.int64Value
                case 3: maxClearId = af.intValue
                case 4: contentsGroup = af.intValue
                default: break
                }
            }
            list.append(AchievementRecord(groupId: groupId, value: value, maxClearId: maxClearId, contentsGroup: contentsGroup))
        }
        return list
    }

    public static func decodePassInfoResponse(_ data: Data) throws -> [PassRecord] {
        var list: [PassRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var id = 0, exp = 0, activePremium1 = false
            for pf in try ProtoReader.readFields(f.bytes) {
                if pf.number == 1 { id = pf.intValue }
                if pf.number == 2 { exp = pf.intValue }
                if pf.number == 3 { activePremium1 = pf.boolValue }
            }
            list.append(PassRecord(id: id, exp: exp, activePremium1: activePremium1))
        }
        return list
    }

    public static func decodeGachaLogResponse(_ data: Data) throws -> (logs: [GachaLogRecord], totals: [GachaTotalCountRecord]) {
        var logs: [GachaLogRecord] = []
        var totals: [GachaTotalCountRecord] = []
        for f in try ProtoReader.readFields(data) where f.wireType == 2 {
            if f.number == 1 {
                var groupId = 0, gachaId = 0, buyType = 0, gachaCount = 0, getPoint = 0, gachaType = 0, pickupItemId = 0
                var logTime: Int64 = 0
                var reward = GachaRewardSummary(itemIds: [], charIds: [], costumeIds: [], equipIds: [])
                for gf in try ProtoReader.readFields(f.bytes) {
                    switch gf.number {
                    case 1: groupId = gf.intValue
                    case 2: gachaId = gf.intValue
                    case 3: buyType = gf.intValue
                    case 4: gachaCount = gf.intValue
                    case 5: getPoint = gf.intValue
                    case 6: gachaType = gf.intValue
                    case 7: pickupItemId = gf.intValue
                    case 9: reward = try decodeRewardBundle(gf.bytes)
                    case 13: logTime = gf.int64Value
                    default: break
                    }
                }
                logs.append(GachaLogRecord(
                    gachaGroupId: groupId,
                    gachaId: gachaId,
                    buyType: buyType,
                    gachaCount: gachaCount,
                    getPoint: getPoint,
                    gachaType: gachaType,
                    pickupItemId: pickupItemId,
                    rewards: reward,
                    logTime: logTime
                ))
            } else if f.number == 2 {
                var logType = 0, c5p = 0, c5 = 0, c4 = 0, c3 = 0
                var e5p = 0, e54 = 0, e53 = 0, e44 = 0, e43 = 0, e42 = 0, e34 = 0, e33 = 0, e32 = 0
                for tf in try ProtoReader.readFields(f.bytes) {
                    switch tf.number {
                    case 1: logType = tf.intValue
                    case 2: c5p = tf.intValue
                    case 3: c5 = tf.intValue
                    case 4: c4 = tf.intValue
                    case 5: c3 = tf.intValue
                    case 6: e5p = tf.intValue
                    case 7: e54 = tf.intValue
                    case 8: e53 = tf.intValue
                    case 9: e44 = tf.intValue
                    case 10: e43 = tf.intValue
                    case 11: e42 = tf.intValue
                    case 12: e34 = tf.intValue
                    case 13: e33 = tf.intValue
                    case 14: e32 = tf.intValue
                    default: break
                    }
                }
                totals.append(GachaTotalCountRecord(
                    gachaLogType: logType,
                    char5PickUpCostume: c5p,
                    char5Costume: c5,
                    char4Costume: c4,
                    char3Costume: c3,
                    char5PickUpEquip4: e5p,
                    char5Equip4: e54,
                    char5Equip3: e53,
                    char4Equip4: e44,
                    char4Equip3: e43,
                    char4Equip2: e42,
                    char3Equip4: e34,
                    char3Equip3: e33,
                    char3Equip2: e32
                ))
            }
        }
        return (logs, totals)
    }

    private static func decodeRewardBundle(_ data: Data) throws -> GachaRewardSummary {
        var itemIds: [Int] = []
        var charIds: [Int] = []
        var costumeIds: [Int] = []
        var equipIds: [Int] = []
        for f in try ProtoReader.readFields(data) where f.wireType == 2 {
            switch f.number {
            case 1:
                for rf in try ProtoReader.readFields(f.bytes) where rf.number == 2 { itemIds.append(rf.intValue) }
            case 2:
                for rf in try ProtoReader.readFields(f.bytes) where rf.number == 2 { charIds.append(rf.intValue) }
            case 3:
                for rf in try ProtoReader.readFields(f.bytes) where rf.number == 2 { costumeIds.append(rf.intValue) }
            case 4:
                for rf in try ProtoReader.readFields(f.bytes) {
                    if rf.number == 5 {
                        for bf in try ProtoReader.readFields(rf.bytes) where bf.number == 1 {
                            equipIds.append(bf.intValue)
                        }
                    }
                }
            default: break
            }
        }
        return GachaRewardSummary(itemIds: itemIds, charIds: charIds, costumeIds: costumeIds, equipIds: equipIds)
    }

    public static func decodeGachaInfoResponse(_ data: Data) throws -> (schedules: [GachaScheduleRecord], users: [GachaUserRecord]) {
        var schedules: [GachaScheduleRecord] = []
        var users: [GachaUserRecord] = []
        for f in try ProtoReader.readFields(data) where f.wireType == 2 {
            if f.number == 1 {
                var groupId = 0
                var startTime: Int64 = 0, endTime: Int64 = 0
                for sf in try ProtoReader.readFields(f.bytes) {
                    if sf.number == 1 { groupId = sf.intValue }
                    if sf.number == 2 { startTime = sf.int64Value }
                    if sf.number == 3 { endTime = sf.int64Value }
                }
                schedules.append(GachaScheduleRecord(groupId: groupId, startTime: startTime, endTime: endTime))
            } else if f.number == 2 {
                var groupId = 0, point = 0, total = 0, oneFree = 0, tenFree = 0
                for uf in try ProtoReader.readFields(f.bytes) {
                    switch uf.number {
                    case 1: groupId = uf.intValue
                    case 2: point = uf.intValue
                    case 3: total = uf.intValue
                    case 4: oneFree = uf.intValue
                    case 6: tenFree = uf.intValue
                    default: break
                    }
                }
                users.append(GachaUserRecord(
                    groupId: groupId,
                    point: point,
                    totalBuyCount: total,
                    oneFreePickCount: oneFree,
                    tenFreePickCount: tenFree
                ))
            }
        }
        return (schedules, users)
    }

    public static func decodeEvilCastleInfoResponse(_ data: Data) throws -> [EvilCastleRecord] {
        var list: [EvilCastleRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var rank = 0, stageIndex = 0, point = 0, seasonHighestPoint = 0
            var isRewarded = false
            for ef in try ProtoReader.readFields(f.bytes) {
                switch ef.number {
                case 1: rank = ef.intValue
                case 2: stageIndex = ef.intValue
                case 4: point = ef.intValue
                case 5: seasonHighestPoint = ef.intValue
                case 6: isRewarded = ef.boolValue
                default: break
                }
            }
            list.append(EvilCastleRecord(
                rank: rank,
                stageIndex: stageIndex,
                point: point,
                seasonHighestPoint: seasonHighestPoint,
                isRewarded: isRewarded
            ))
        }
        return list
    }

    public static func decodeEvilCastleTowerInfoResponse(_ data: Data) throws -> [EvilCastleTowerRecord] {
        var list: [EvilCastleTowerRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var id = 0, battleChallengeIndex = 0, battleMode = 0
            for tf in try ProtoReader.readFields(f.bytes) {
                switch tf.number {
                case 1: id = tf.intValue
                case 2: battleChallengeIndex = tf.intValue
                case 3: battleMode = tf.intValue
                default: break
                }
            }
            list.append(EvilCastleTowerRecord(id: id, battleChallengeIndex: battleChallengeIndex, battleMode: battleMode))
        }
        return list
    }

    public static func decodeCharAwakeInfoResponse(_ data: Data) throws -> [CharAwakeRecord] {
        var list: [CharAwakeRecord] = []
        for f in try ProtoReader.readFields(data) where f.number == 1 && f.wireType == 2 {
            var uniqueCharId = 0, s1 = 0, s2 = 0, s3 = 0
            var isAwake = false
            for af in try ProtoReader.readFields(f.bytes) {
                switch af.number {
                case 1: uniqueCharId = af.intValue
                case 2: s1 = af.intValue
                case 3: s2 = af.intValue
                case 4: s3 = af.intValue
                case 5: isAwake = af.boolValue
                default: break
                }
            }
            list.append(CharAwakeRecord(
                uniqueCharId: uniqueCharId,
                imprintSlot1Level: s1,
                imprintSlot2Level: s2,
                imprintSlot3Level: s3,
                isAwake: isAwake
            ))
        }
        return list
    }
}
