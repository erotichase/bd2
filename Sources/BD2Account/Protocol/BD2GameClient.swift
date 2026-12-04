import BD2Core
import Foundation

public enum ReadOnlyEndpoint: String, CaseIterable, Sendable {
    case charInfo = "CharInfo"
    case costumeInfo = "CostumeInfo"
    case equipInfo = "EquipInfo"
    case itemInfo = "ItemInfo"
    case packInfo = "PackInfo"
    case gachaLog = "GachaLog"
    case gachaInfo = "GachaInfo"
    case pictorialBookInfo = "PictorialBookInfo"
    case evilCastleInfo = "EvilCastleInfo"
    case evilCastleTowerInfo = "EvilCastleTowerInfo"
    case deckInfo = "DeckInfo"
    case presetInfo = "PresetInfo"
    case achievementInfo = "AchievementInfo"
    case passInfo = "PassInfo"
    case prestigeSkinInfo = "PrestigeSkinInfo"
    case charAwakeInfo = "CharAwakeInfo"
    case missionInfo = "MissionInfo"
    case questMaxClearInfo = "QuestMaxClearInfo"
    case mailInfo = "MailInfo"
    case pvpBattleUserInfo = "PvpBattleUserInfo"
    case datingInfo = "DatingInfo"
    case fishingInfo = "FishingInfo"
}

private struct BD2RPCEnvelope: Decodable {
    let errorType: Int
    let errorMessage: String?
    let data: String?
}

public final class BD2GameClient: Sendable {
    private static let maintenanceURL = URL(string: "https://mt.bd2.pmang.cloud/MaintenanceInfo")!
    private static let serverInfoURL = URL(string: "https://mt.bd2.pmang.cloud/ServerInfo")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchEndpoints(reportedVersion: String = "2.40.16") async throws -> ServerEndpoints {
        let maintReq = BD2ProtoCodec.encodeMaintenanceRequest(seq: 1, marketType: 6, version: reportedVersion)
        let (maintData, _) = try await sendPlainRPC(
            url: Self.maintenanceURL,
            body: maintReq.base64EncodedData(),
            appVersion: reportedVersion,
            bundleVersion: nil
        )
        let maint = try BD2ProtoCodec.decodeMaintenanceReply(maintData)

        let srvReq = BD2ProtoCodec.encodeSeqRequest(seq: 1)
        let (srvData, _) = try await sendPlainRPC(
            url: Self.serverInfoURL,
            body: srvReq.base64EncodedData(),
            appVersion: maint.version,
            bundleVersion: maint.bundleVersion
        )
        return try BD2ProtoCodec.decodeServerEndpoints(srvData, appVersion: maint.version, bundleVersion: maint.bundleVersion)
    }

    public func syncSnapshot(
        accessToken: String,
        gameURL: URL,
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> AccountSnapshot {
        progress?("读取客户端配置与加密密钥…")
        let fixKey = try BD2Crypto.extractFixKey(fromGameApp: gameURL)
        let reportedVersion = readReportedVersion(fromGameApp: gameURL) ?? "2.40.16"
        progress?("查询官方服务器版本与网关…")
        let endpoints = try await fetchEndpoints(reportedVersion: reportedVersion)

        progress?("登录游戏服务器获取只读会话…")
        let loginReq = BD2ProtoCodec.encodeLoginUserRequest(
            seq: 1,
            accessToken: accessToken,
            marketType: 6,
            version: endpoints.appVersion
        )
        let (loginBytes, cookie) = try await sendEncryptedRPC(
            url: endpoints.apiBaseURL.appendingPathComponent("LoginUser"),
            protoBytes: loginReq,
            keyString: fixKey,
            cookie: nil,
            appVersion: endpoints.appVersion,
            bundleVersion: endpoints.bundleVersion
        )
        guard let cookie, !cookie.isEmpty else {
            throw LauncherError("LoginUser 成功但未下发会话 Cookie。")
        }
        let (profile, userKey) = try BD2ProtoCodec.decodeLoginUserResponse(loginBytes)

        var seq: Int32 = 2
        var endpointBytes: [String: Int] = ["LoginUser": loginBytes.count]

        func fetch(_ endpoint: ReadOnlyEndpoint) async -> Data? {
            defer { seq += 1 }
            progress?("拉取 \(endpoint.rawValue)…")
            let reqBytes = BD2ProtoCodec.encodeSeqRequest(seq: seq)
            do {
                let (bytes, _) = try await sendEncryptedRPC(
                    url: endpoints.apiBaseURL.appendingPathComponent(endpoint.rawValue),
                    protoBytes: reqBytes,
                    keyString: userKey,
                    cookie: cookie,
                    appVersion: endpoints.appVersion,
                    bundleVersion: endpoints.bundleVersion
                )
                endpointBytes[endpoint.rawValue] = bytes.count
                return bytes
            } catch {
                endpointBytes[endpoint.rawValue] = -1
                return nil
            }
        }

        let chars = try (await fetch(.charInfo)).map(BD2ProtoCodec.decodeCharInfoResponse) ?? []
        let costumes = try (await fetch(.costumeInfo)).map(BD2ProtoCodec.decodeCostumeInfoResponse) ?? []
        let equips = try (await fetch(.equipInfo)).map(BD2ProtoCodec.decodeEquipInfoResponse) ?? []
        let items = try (await fetch(.itemInfo)).map(BD2ProtoCodec.decodeItemInfoResponse) ?? []
        let packs = try (await fetch(.packInfo)).map(BD2ProtoCodec.decodePackInfoResponse) ?? []
        let gachaTuple = try (await fetch(.gachaLog)).map(BD2ProtoCodec.decodeGachaLogResponse) ?? ([], [])
        let gachaInfoTuple = try (await fetch(.gachaInfo)).map(BD2ProtoCodec.decodeGachaInfoResponse) ?? ([], [])
        let pictorials = try (await fetch(.pictorialBookInfo)).map(BD2ProtoCodec.decodePictorialBookInfoResponse) ?? []
        let achievements = try (await fetch(.achievementInfo)).map(BD2ProtoCodec.decodeAchievementInfoResponse) ?? []
        let passes = try (await fetch(.passInfo)).map(BD2ProtoCodec.decodePassInfoResponse) ?? []
        let evilCastles = try (await fetch(.evilCastleInfo)).map(BD2ProtoCodec.decodeEvilCastleInfoResponse) ?? []
        let evilCastleTowers = try (await fetch(.evilCastleTowerInfo)).map(BD2ProtoCodec.decodeEvilCastleTowerInfoResponse) ?? []
        let charAwakes = try (await fetch(.charAwakeInfo)).map(BD2ProtoCodec.decodeCharAwakeInfoResponse) ?? []

        // 其余只读补充接口：拉取并记录返回体量，供快照审计与后续版本扩展使用
        for extra in [
            ReadOnlyEndpoint.deckInfo,
            .presetInfo,
            .prestigeSkinInfo,
            .missionInfo,
            .questMaxClearInfo,
            .mailInfo,
            .pvpBattleUserInfo,
            .datingInfo,
            .fishingInfo
        ] {
            _ = await fetch(extra)
        }

        return AccountSnapshot(
            syncedAt: Date(),
            appVersion: endpoints.appVersion,
            bundleVersion: endpoints.bundleVersion,
            profile: profile,
            chars: chars,
            costumes: costumes,
            equips: equips,
            items: items,
            packs: packs,
            pictorials: pictorials,
            achievements: achievements,
            passes: passes,
            gachaLogs: gachaTuple.0,
            gachaTotals: gachaTuple.1,
            gachaSchedules: gachaInfoTuple.0,
            gachaUsers: gachaInfoTuple.1,
            evilCastles: evilCastles,
            evilCastleTowers: evilCastleTowers,
            charAwakes: charAwakes,
            endpointBytes: endpointBytes
        )
    }

    // MARK: - HTTP Transport

    private func sendPlainRPC(
        url: URL,
        body: Data,
        appVersion: String,
        bundleVersion: String?
    ) async throws -> (Data, String?) {
        let (envelope, cookie) = try await performPut(url: url, body: body, cookie: nil, appVersion: appVersion, bundleVersion: bundleVersion)
        guard let b64 = envelope.data, !b64.isEmpty,
              let decoded = Data(base64Encoded: b64) else {
            return (Data(), cookie)
        }
        return (decoded, cookie)
    }

    private func sendEncryptedRPC(
        url: URL,
        protoBytes: Data,
        keyString: String,
        cookie: String?,
        appVersion: String,
        bundleVersion: String?
    ) async throws -> (Data, String?) {
        let b64Plain = protoBytes.base64EncodedString()
        let encString = try BD2Crypto.aes256CBCEncrypt(plainString: b64Plain, keyString: keyString)
        let (envelope, nextCookie) = try await performPut(
            url: url,
            body: Data(encString.utf8),
            cookie: cookie,
            appVersion: appVersion,
            bundleVersion: bundleVersion
        )
        guard let encResp = envelope.data, !encResp.isEmpty else {
            return (Data(), nextCookie)
        }
        let plainB64 = try BD2Crypto.aes256CBCDecrypt(cipherBase64: encResp, keyString: keyString)
        guard let decoded = Data(base64Encoded: plainB64) else {
            throw LauncherError("接口 \(url.lastPathComponent) 解密后不是有效的 Base64 数据。")
        }
        return (decoded, nextCookie)
    }

    private func performPut(
        url: URL,
        body: Data,
        cookie: String?,
        appVersion: String,
        bundleVersion: String?
    ) async throws -> (BD2RPCEnvelope, String?) {
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 15
        req.httpBody = body
        req.setValue("multipart/form-datas", forHTTPHeaderField: "Content-Type")
        req.setValue("6", forHTTPHeaderField: "market_type")
        req.setValue(appVersion, forHTTPHeaderField: "b2_app_version")
        if let bundleVersion, !bundleVersion.isEmpty {
            req.setValue(bundleVersion, forHTTPHeaderField: "b2_bundle_version")
        }
        if let cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "cookie")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw LauncherError("无效的服务器响应。")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw LauncherError("游戏服请求失败：\(url.lastPathComponent)（HTTP \(http.statusCode)）。")
        }
        let envelope = try JSONDecoder().decode(BD2RPCEnvelope.self, from: data)
        if envelope.errorType != 0 {
            throw LauncherError("游戏服返回错误（\(url.lastPathComponent)，errorType=\(envelope.errorType)：\(envelope.errorMessage ?? "未知错误")）。")
        }
        let cookieHeader = extractSessionCookie(from: http.allHeaderFields)
        return (envelope, cookieHeader)
    }

    private func extractSessionCookie(from headers: [AnyHashable: Any]) -> String? {
        for (k, v) in headers {
            if let key = k as? String, key.caseInsensitiveCompare("Set-Cookie") == .orderedSame,
               let raw = v as? String {
                for segment in raw.split(separator: ";") {
                    let trimmed = segment.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("s=") {
                        return trimmed
                    }
                }
            }
        }
        return nil
    }

    private func readReportedVersion(fromGameApp gameURL: URL) -> String? {
        let plistURL = gameURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let ver = plist["CFBundleShortVersionString"] as? String, !ver.isEmpty else {
            return nil
        }
        return ver
    }
}
