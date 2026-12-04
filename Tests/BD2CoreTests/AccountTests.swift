import BD2Account
import BD2Core
import Darwin
import Foundation

enum AccountTests {
    static func run() async throws {
        try testAESRoundTrip()
        try testProtobufRoundTrips()
        try testSharedTokenStoreAndPermissions()
        try testGachaArchiveDeduplication()
        try testInstalledGameDynamicExtraction()
        try testSnapshotBackwardCompatibilityAndAnalytics()
        try testLocalCommonV1DecryptionAndCatalog()
    }

    private static func testAESRoundTrip() throws {
        let testKey = "0123456789abcdef0123456789abcdef"
        let plain = "SGVsbG8tQkQyLVByb3RvYnVmLVBheWxvYWQ="
        let encrypted = try BD2Crypto.aes256CBCEncrypt(plainString: plain, keyString: testKey)
        let decrypted = try BD2Crypto.aes256CBCDecrypt(cipherBase64: encrypted, keyString: testKey)
        try require(decrypted == plain, "AES-256-CBC 加解密往返不一致")
    }

    private static func testProtobufRoundTrips() throws {
        // 1. MaintenanceReply
        var market = ProtoWriter()
        market.writeString(2, value: "2.40.16")
        market.writeString(3, value: "20261202213817")
        var maint = ProtoWriter()
        maint.writeBytes(1, bytes: market.data)
        let maintDecoded = try BD2ProtoCodec.decodeMaintenanceReply(maint.data)
        try require(maintDecoded.version == "2.40.16" && maintDecoded.bundleVersion == "20261202213817")

        // 2. LoginUserRequest encoding check
        let reqData = BD2ProtoCodec.encodeLoginUserRequest(seq: 1, accessToken: "tok-123", marketType: 6, version: "2.40.16")
        let reqFields = try ProtoReader.readFields(reqData)
        try require(reqFields.contains { $0.number == 1 && $0.varint == 1 })
        try require(reqFields.contains { $0.number == 2 && String(data: $0.bytes, encoding: .utf8) == "tok-123" })
        try require(reqFields.contains { $0.number == 6 && $0.wireType == 2 })

        // 3. LoginUserResponse decoding
        var user = ProtoWriter()
        user.writeInt32(1, value: 9982885)
        user.writeString(2, value: "Tester")
        user.writeString(3, value: "0123456789abcdef0123456789abcdef")
        user.writeInt32(8, value: 7830)
        var loginResp = ProtoWriter()
        loginResp.writeBytes(1, bytes: user.data)
        let (profile, userKey) = try BD2ProtoCodec.decodeLoginUserResponse(loginResp.data)
        try require(profile.ownerIndex == 9982885 && profile.nickname == "Tester" && profile.freeJewelry == 7830)
        try require(userKey == "0123456789abcdef0123456789abcdef")

        // 4. Char / Costume / Equip / GachaLog decoding
        var charItem = ProtoWriter()
        charItem.writeVarint(1, value: 101)
        charItem.writeInt32(2, value: 1)
        charItem.writeVarint(3, value: 1200)
        charItem.writeInt32(4, value: 80)
        var charResp = ProtoWriter()
        charResp.writeBytes(1, bytes: charItem.data)
        let chars = try BD2ProtoCodec.decodeCharInfoResponse(charResp.data)
        try require(chars.count == 1 && chars[0].level == 80 && chars[0].hp == 1200)

        var gachaRewardItem = ProtoWriter()
        gachaRewardItem.writeInt32(2, value: 5001)
        var rewardBundle = ProtoWriter()
        rewardBundle.writeBytes(3, bytes: gachaRewardItem.data)
        var gachaLog = ProtoWriter()
        gachaLog.writeInt32(1, value: 10)
        gachaLog.writeInt32(2, value: 20)
        gachaLog.writeInt32(4, value: 10)
        gachaLog.writeBytes(9, bytes: rewardBundle.data)
        gachaLog.writeVarint(13, value: 1796000000000)
        var gachaTotal = ProtoWriter()
        gachaTotal.writeInt32(1, value: 1)
        gachaTotal.writeInt32(2, value: 3)
        gachaTotal.writeInt32(3, value: 5)
        gachaTotal.writeInt32(4, value: 20)
        gachaTotal.writeInt32(5, value: 75)
        var gachaResp = ProtoWriter()
        gachaResp.writeBytes(1, bytes: gachaLog.data)
        gachaResp.writeBytes(2, bytes: gachaTotal.data)
        let (logs, totals) = try BD2ProtoCodec.decodeGachaLogResponse(gachaResp.data)
        try require(logs.count == 1 && logs[0].rewards.costumeIds == [5001])
        try require(totals.count == 1 && totals[0].char5Costume == 5 && totals[0].char5PickUpCostume == 3)
    }

    private static func testSharedTokenStoreAndPermissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BD2AccountTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SharedTokenStore(root: dir, gameDomain: "local.bd2.test.unused.\(UUID().uuidString)")
        let s1 = NeonLoginSession(accessToken: "tok-a", provider: "EMAIL", memberJSON: "{\"member_id\":101}", memberId: "101", udid: "u1")
        let s2 = NeonLoginSession(accessToken: "tok-b", provider: "WEB", memberJSON: "{\"member_id\":202}", memberId: "202", udid: "u2")

        _ = try store.saveAndActivate(s1, syncToGame: false)
        _ = try store.saveAndActivate(s2, syncToGame: false)

        let vaultURL = dir.appendingPathComponent("accounts.vault.json")
        var st = stat()
        try require(stat(vaultURL.path, &st) == 0, "vault 文件应存在")
        try require((st.st_mode & 0o777) == 0o600, "vault 文件权限必须为 0600")

        var vault = try store.load()
        try require(vault.accounts.count == 2 && vault.activeAccountId == "202")

        _ = try store.switchActiveAccount(id: "101", syncToGame: false)
        vault = try store.load()
        try require(vault.activeAccountId == "101")

        try store.updateAccountProfile(id: "101", ownerIndex: 999, nickname: "Nick101", titleId: 7, syncedAt: Date())
        vault = try store.load()
        try require(vault.activeAccount?.nickname == "Nick101" && vault.activeAccount?.ownerIndex == 999)

        try store.signOutActiveAccount(removeFromVault: true, clearGame: false)
        vault = try store.load()
        try require(vault.accounts.count == 1 && vault.activeAccountId == nil)
    }

    private static func testGachaArchiveDeduplication() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BD2GachaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let archive = GachaArchive(databaseURL: dir.appendingPathComponent("gacha.sqlite"))
        let r1 = GachaLogRecord(
            gachaGroupId: 1,
            gachaId: 100,
            buyType: 1,
            gachaCount: 10,
            getPoint: 10,
            gachaType: 2,
            pickupItemId: 0,
            rewards: GachaRewardSummary(itemIds: [1], charIds: [], costumeIds: [200], equipIds: []),
            logTime: 1796000001000
        )
        let r2 = GachaLogRecord(
            gachaGroupId: 1,
            gachaId: 101,
            buyType: 1,
            gachaCount: 1,
            getPoint: 1,
            gachaType: 2,
            pickupItemId: 0,
            rewards: GachaRewardSummary(itemIds: [], charIds: [], costumeIds: [], equipIds: [300]),
            logTime: 1796000002000
        )
        let firstInsert = try archive.merge([r1, r2])
        let dupInsert = try archive.merge([r1, r2])
        try require(firstInsert == 2 && dupInsert == 0, "抽卡 SQLite 归档应去重")
        let loaded = try archive.loadAll(limit: 10)
        try require(loaded.count == 2 && loaded[0].gachaId == 101 && loaded[1].rewards.costumeIds == [200])
    }

    private static func testInstalledGameDynamicExtraction() throws {
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL() else {
            return
        }
        let config = try NeonConfig.load(fromGameApp: gameURL)
        try require(!config.appId.isEmpty && !config.appKey.isEmpty && !config.appSecret.isEmpty)
        let fixKey = try BD2Crypto.extractFixKey(fromGameApp: gameURL)
        try require(fixKey.count == 32)
    }

    private static func testSnapshotBackwardCompatibilityAndAnalytics() throws {
        let legacyJSON = """
        {
          "appVersion": "2.40.16",
          "bundleVersion": "20261202213817",
          "syncedAt": "2026-12-04T08:00:00Z",
          "profile": {
            "ownerIndex": 9982885,
            "nickname": "Tester",
            "gold": 1000,
            "freeJewelry": 7830,
            "jewelry": 0,
            "exp": 0,
            "portraitCostumeId": 101,
            "pvpTicket": 10,
            "medal": 50,
            "evilCastleCoin": 200,
            "mileage": 15,
            "hopePowder": 120,
            "joinTime": 0,
            "loginDate": 0,
            "guildCoin": 0,
            "cafeteriaCoin": 0,
            "miniGameCoin": 0,
            "colosseumCoin": 0,
            "fishingCoin": 0,
            "titleId": 1,
            "equipMileage": 0
          },
          "chars": [{"invenIndex": 1, "charId": 10, "hp": 200, "level": 80, "costumeId": 101, "exp": 0, "useCostume": 2, "talentLevel": 1, "connectPotentialCostume": 0}],
          "costumes": [{"invenIndex": 2, "costumeId": 101, "level": 5, "useChar": 1, "potentialIds": [1, 2], "designId": 0, "burstLevel": 1}],
          "equips": [{"invenIndex": 3, "useChar": 1, "lockFlag": 1, "equipId": 933605, "level": 9, "mainOptions": [], "subOptions": [], "ranks": [2, 2, 4], "mark": ""}],
          "items": [{"invenIndex": 4, "itemId": 1000, "type": 8, "count": 12}],
          "packs": [],
          "pictorials": [],
          "achievements": [],
          "passes": [],
          "gachaLogs": [],
          "gachaTotals": [],
          "gachaSchedules": [],
          "gachaUsers": [],
          "endpointBytes": {}
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(AccountSnapshot.self, from: legacyJSON)
        try require(decoded.evilCastles.isEmpty && decoded.evilCastleTowers.isEmpty && decoded.charAwakes.isEmpty)

        let diag = DiagnosisEngine.analyze(snapshot: decoded, catalog: nil)
        try require(diag.ownedDrawTickets == 12)
        try require(RosterAnalyzer.formatRankLetters([2, 2, 4]) == "B/B/S")
        try require(RosterAnalyzer.computeEquipScore(grade: 4, quality: 3, level: 9, ranks: [4, 4, 4]) == 100)
        try require(RosterAnalyzer.computeEquipScore(grade: 4, quality: 3, level: 9, ranks: [2, 2, 4]) == 90)
    }

    private static func testLocalCommonV1DecryptionAndCatalog() throws {
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL(),
              let commonURL = GameDataCrypto.findCommonV1URL() else {
            return
        }
        let catalog = try GameDataLoader.loadCatalog(gameURL: gameURL, sourceURL: commonURL)
        try require(catalog.charName(forCharId: 10) == "拉德尔", "charId=10 应为 拉德尔")
        try require(catalog.packName(for: 1) == "血骑士", "packId=1 应为 血骑士")
        try require(catalog.gachaGroupName(for: 3).contains("悠丝缇亚"), "gachaGroupId=3 应包含 悠丝缇亚")
        try require(catalog.titleName(for: 1) == "恶魔审判者", "titleId=1 应为 恶魔审判者")
        try require(catalog.statName(forOptionId: 10) == "暴击伤害%", "optionId=10 应为 暴击伤害%")
        try require(!catalog.costumesById.isEmpty && !catalog.equipsById.isEmpty && catalog.pictorialTotals.totalCount > 500)
        print("通过：common_v1 解密与中文字典校验（角色 \(catalog.charsById.count) · 服装 \(catalog.costumesById.count) · 装备 \(catalog.equipsById.count) · 卡带 \(catalog.packsById.count)）")
    }

    static func checkLiveSync() async throws {
        guard !GamePreferenceBridge.isGameRunning() else {
            throw CheckFailure("检测到游戏正在运行，为避免顶号取消 --live-sync 实测")
        }
        guard let gameURL = GamePreferenceBridge.findInstalledGameURL() else {
            throw CheckFailure("未找到 BD2Game.app，无法执行 --live-sync")
        }
        guard let session = GamePreferenceBridge.readGameSession() else {
            throw CheckFailure("本机 local.bd2.game 偏好域未登录，无法执行 --live-sync")
        }
        let client = BD2GameClient()
        let snapshot = try await client.syncSnapshot(accessToken: session.accessToken, gameURL: gameURL)
        try require(snapshot.profile.ownerIndex > 0, "ownerIndex 应大于 0")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BD2LiveSync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SnapshotStore(root: dir)
        try store.saveSnapshot(snapshot)
        let reloaded = try store.loadSnapshot(ownerIndex: snapshot.profile.ownerIndex)
        try require(reloaded?.profile.ownerIndex == snapshot.profile.ownerIndex)

        let archive = GachaArchive(ownerIndex: snapshot.profile.ownerIndex, store: store)
        let inserted = try archive.merge(snapshot.gachaLogs)
        try require(inserted == snapshot.gachaLogs.count)

        let summary = AccountAnalytics.summarize(snapshot: snapshot)
        let catalog = GameDataCrypto.findCommonV1URL().flatMap { try? GameDataLoader.loadCatalog(gameURL: gameURL, sourceURL: $0) }
        let diagnosis = DiagnosisEngine.analyze(snapshot: snapshot, catalog: catalog)
        let roster = RosterAnalyzer.analyze(snapshot: snapshot, catalog: catalog)
        if let firstChar = roster.characters.first {
            try require(!firstChar.name.isEmpty, "角色名称不应为空")
        }
        try require(diagnosis.equivalentTotalDraws >= 0)
        print("通过：实测只读同步（UID \(snapshot.profile.ownerIndex), 昵称 \(snapshot.profile.nickname), 角色 \(snapshot.chars.count), 服装 \(snapshot.costumes.count), 装备 \(snapshot.equips.count), 抽卡记录 \(inserted) 批, 累计服装抽 \(summary.totalCostumeDraws), 钻石 \(snapshot.profile.totalJewelry), 可挖免费钻 \(diagnosis.remainingFreeDiamonds) + 券 \(diagnosis.remainingDrawTickets) ≈ \(diagnosis.equivalentTotalDraws) 抽）")
    }
}
