import BD2Core
import Foundation

public struct PublicCDKItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let title: String
    public let rewardName: String
    public let deadline: String
}

public struct CouponRedeemResult: Codable, Sendable, Equatable {
    public let code: String
    public let success: Bool
    public let errorName: String?
    public let message: String
    public let redeemedAt: Date
}

private struct CouponResponse: Decodable {
    let success: Bool
    let error: String?
}

public final class CouponClient: Sendable {
    private static let redeemEndpoint = URL(string: "https://loj2urwaua.execute-api.ap-northeast-1.amazonaws.com/prod/coupon")!
    private static let gamekeeCDKListURL = URL(string: "https://www.gamekee.com/v1/game/cdk2/queryByServerIdPageList")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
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
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "appId": "bd2-live",
            "userId": trimmedUser,
            "code": trimmedCode
        ])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let codeNum = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw LauncherError("官方兑换接口请求失败（HTTP \(codeNum)）。")
        }
        let decoded = try JSONDecoder().decode(CouponResponse.self, from: data)
        let msg = decoded.success ? "兑换成功，请前往游戏内邮箱领取" : Self.translateError(decoded.error)
        return CouponRedeemResult(
            code: trimmedCode,
            success: decoded.success,
            errorName: decoded.error,
            message: msg,
            redeemedAt: Date()
        )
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
            let title = (item["name"] as? String) ?? (item["title"] as? String) ?? "活动兑换码"
            let reward = (item["reward"] as? String) ?? (item["desc"] as? String) ?? ""
            let deadline = (item["end_time_str"] as? String) ?? (item["end_at"] as? String) ?? ""
            return PublicCDKItem(code: code, title: title, rewardName: reward, deadline: deadline)
        }
    }

    private static func translateError(_ err: String?) -> String {
        switch err {
        case "ValidationFailed", "InvalidCode": return "无效的兑换码"
        case "ExpiredCode": return "兑换码已过期"
        case "AlreadyUsed": return "该账号已兑换过此兑换码"
        case "ExceededUses": return "兑换次数已达上限"
        case "UnavailableCode": return "当前不可使用此兑换码"
        case "IncorrectUser": return "游戏昵称不正确"
        case "ClaimRewardsFailed": return "发放奖励失败，请稍后重试"
        default: return err ?? "兑换失败"
        }
    }
}
