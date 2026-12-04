import BD2Core
import Foundation

public struct PublicCDKItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let title: String
    public let rewardName: String
    public let deadline: String
    public let rewardCount: Int?
    public let rewardType: Int
    public let createdAt: Int64?

    public init(
        code: String,
        title: String,
        rewardName: String,
        deadline: String,
        rewardCount: Int? = nil,
        rewardType: Int = 0,
        createdAt: Int64? = nil
    ) {
        self.code = code
        self.title = title
        self.rewardName = rewardName
        self.deadline = deadline
        self.rewardCount = rewardCount
        self.rewardType = rewardType
        self.createdAt = createdAt
    }
}

public struct CouponRedeemResult: Codable, Sendable, Equatable {
    public let code: String
    public let success: Bool
    public let errorName: String?
    public let message: String
    public let redeemedAt: Date

    public init(code: String, success: Bool, errorName: String?, message: String, redeemedAt: Date) {
        self.code = code
        self.success = success
        self.errorName = errorName
        self.message = message
        self.redeemedAt = redeemedAt
    }
}

private struct CouponResponse: Decodable {
    let success: Bool?
    let error: String?
    let errorCode: String?
    let message: String?
}

public final class CouponClient: Sendable {
    private static let redeemEndpoint = URL(string: "https://loj2urwaua.execute-api.ap-northeast-1.amazonaws.com/prod/coupon")!
    private static let gamekeeCDKListURL = URL(string: "https://www.gamekee.com/v1/game/cdk2/queryByServerIdPageList")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func decodeRedeemResponse(data: Data, code: String) throws -> CouponRedeemResult {
        let decoded = try JSONDecoder().decode(CouponResponse.self, from: data)
        let isSuccess = decoded.success == true
        let errKey = decoded.error ?? decoded.errorCode
        let msg: String
        if isSuccess {
            msg = "兑换成功，请前往游戏内邮箱领取"
        } else if let errKey, !errKey.isEmpty {
            msg = translateError(errKey, fallbackMessage: decoded.message)
        } else if let rawMsg = decoded.message, !rawMsg.isEmpty {
            msg = rawMsg
        } else {
            msg = "兑换失败"
        }
        return CouponRedeemResult(
            code: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            success: isSuccess,
            errorName: errKey,
            message: msg,
            redeemedAt: Date()
        )
    }

    /// 调用官方公开 CDK 兑换接口，仅需游戏昵称，无需账号 Token 且不会导致游戏下线。
    public func redeem(nickname: String, code: String) async throws -> CouponRedeemResult {
        let trimmedUser = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmedUser.isEmpty else {
            throw LauncherError("缺少游戏昵称，请先同步一次账号数据或手动填写昵称。")
        }
        guard !trimmedCode.isEmpty else {
            throw LauncherError("请输入 CDK 兑换码。")
        }
        var req = URLRequest(url: Self.redeemEndpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://redeem.bd2.pmang.cloud", forHTTPHeaderField: "Origin")
        req.setValue("https://redeem.bd2.pmang.cloud/", forHTTPHeaderField: "Referer")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "appId": "bd2-live",
            "userId": trimmedUser,
            "code": trimmedCode
        ])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw LauncherError("官方兑换接口返回了无效响应。")
        }
        if let result = try? Self.decodeRedeemResponse(data: data, code: trimmedCode),
           (200..<500).contains(http.statusCode) {
            return result
        }
        throw LauncherError("官方兑换接口请求失败（HTTP \(http.statusCode)）。")
    }

    public func fetchPublicCDKList() async throws -> [PublicCDKItem] {
        var req = URLRequest(url: Self.gamekeeCDKListURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("zsca2", forHTTPHeaderField: "game-alias")
        req.setValue("50118", forHTTPHeaderField: "game-id")
        req.setValue("https://www.gamekee.com/zsca2", forHTTPHeaderField: "Referer")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "limit": 50,
            "page_no": 1,
            "server_id": 12,
            "state": 2
        ])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["code"] as? Int) == 0,
              let list = root["data"] as? [[String: Any]] else {
            throw LauncherError("暂时无法获取公开 CDK 列表，可手动输入兑换码。")
        }
        return list.compactMap { item in
            guard let code = (item["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !code.isEmpty else { return nil }
            let content = (item["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let legacyName = (item["name"] as? String) ?? (item["title"] as? String) ?? ""
            let legacyReward = (item["reward"] as? String) ?? (item["desc"] as? String) ?? ""
            let rewardName = !content.isEmpty ? content : legacyReward
            let title = !legacyName.isEmpty ? legacyName : (!rewardName.isEmpty ? rewardName : "活动兑换码")

            let endTs = (item["end_at"] as? NSNumber)?.int64Value ?? 0
            let deadline: String
            if endTs > 0 {
                deadline = "截止 " + Self.deadlineFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(endTs)))
            } else if let str = item["end_time_str"] as? String, !str.isEmpty {
                deadline = str
            } else {
                deadline = "长期有效"
            }

            let numVal = (item["num"] as? NSNumber)?.intValue
            let typeVal = (item["type"] as? NSNumber)?.intValue ?? 0
            let createdTs = (item["created_at"] as? NSNumber)?.int64Value

            return PublicCDKItem(
                code: code,
                title: title,
                rewardName: rewardName,
                deadline: deadline,
                rewardCount: numVal,
                rewardType: typeVal,
                createdAt: (createdTs ?? 0) > 0 ? createdTs : nil
            )
        }
    }

    private static let deadlineFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func translateError(_ err: String?, fallbackMessage: String?) -> String {
        switch err {
        case "ValidationFailed", "InvalidCode": return "无效的兑换码"
        case "ExpiredCode": return "兑换码已过期"
        case "AlreadyUsed": return "该账号已兑换过此兑换码"
        case "ExceededUses": return "兑换次数已达上限"
        case "UnavailableCode": return "当前不可使用此兑换码"
        case "IncorrectUser": return "游戏昵称不正确"
        case "ClaimRewardsFailed": return "发放奖励失败，请稍后重试"
        default:
            if let fallbackMessage, !fallbackMessage.isEmpty {
                return "\(err ?? "兑换失败")：\(fallbackMessage)"
            }
            return err ?? "兑换失败"
        }
    }
}
