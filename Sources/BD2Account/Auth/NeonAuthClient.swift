import BD2Core
import CryptoKit
import Foundation

public enum NeonOAuthProvider: String, CaseIterable, Sendable {
    case google
    case apple

    public var displayName: String {
        switch self {
        case .google: return "Google"
        case .apple: return "Apple"
        }
    }
}

public struct NeonWebLoginChallenge: Sendable {
    public let provider: NeonOAuthProvider
    public let authorizeURL: URL
    public let state: String
    public let codeVerifier: String
}

public struct NeonLoginSession: Sendable {
    public let accessToken: String
    public let provider: String
    public let memberJSON: String
    public let memberId: String
    public let udid: String

    public init(accessToken: String, provider: String, memberJSON: String, memberId: String, udid: String) {
        self.accessToken = accessToken
        self.provider = provider
        self.memberJSON = memberJSON
        self.memberId = memberId
        self.udid = udid
    }
}

public final class NeonAuthClient: Sendable {
    private static let hosts = [
        URL(string: "https://global.neonapi.com")!,
        URL(string: "https://global.neowizplay.com")!
    ]
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Email OTP Login

    public func sendEmailCode(email: String, config: NeonConfig) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), trimmed.contains(".") else {
            throw LauncherError("请输入有效的邮箱地址。")
        }
        let body = [
            "email": trimmed,
            "lang": "zh",
            "app_id": config.appId
        ]
        _ = try await postForm(path: "/api/accounts/v3/weblogin/sendAuthEmail", params: body, config: config)
    }

    public func loginWithEmailCode(
        email: String,
        code: String,
        udid: String,
        config: NeonConfig
    ) async throws -> NeonLoginSession {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCode.isEmpty else {
            throw LauncherError("请输入邮箱验证码。")
        }
        var params = commonLoginParams(udid: udid, config: config)
        params["email"] = trimmedEmail
        params["pin_number"] = trimmedCode
        let json = try await postForm(path: "/api/accounts/v3/weblogin/login/emailpincode", params: params, config: config)
        return try parseLoginSession(from: json, fallbackProvider: "EMAIL", udid: udid)
    }

    // MARK: - Google / Apple OAuth Web Login

    public func startWebLogin(provider: NeonOAuthProvider, config: NeonConfig) async throws -> NeonWebLoginChallenge {
        let codeVerifier = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let key = SymmetricKey(data: Data(config.appSecret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(codeVerifier.utf8), using: key)
        let codeChallenge = Data(mac).base64EncodedString()

        let webClientId = provider == .google ? config.googleWebClientId : config.appleWebClientId
        let params: [String: String] = [
            "app_id": config.appId,
            "app_key": config.appKey,
            "app_secret": config.appSecret,
            "provider": provider.rawValue,
            "code_challenge": codeChallenge,
            "web_client_id": webClientId
        ]
        let json = try await postForm(path: "/api/accounts/v3/firebase/web/login/start", params: params, config: config)
        let payload = (json["value"] as? [String: Any]) ?? json
        guard let urlStr = payload["authorize_url"] as? String,
              let url = URL(string: urlStr) else {
            throw LauncherError("未获取到有效的 \(provider.displayName) 授权地址。")
        }
        let state = (payload["state"] as? String)
            ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "state" })?.value
            ?? ""
        return NeonWebLoginChallenge(
            provider: provider,
            authorizeURL: url,
            state: state,
            codeVerifier: codeVerifier
        )
    }

    public func completeWebLogin(
        callbackURL: URL,
        challenge: NeonWebLoginChallenge,
        udid: String,
        config: NeonConfig
    ) async throws -> NeonLoginSession {
        guard let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw LauncherError("无效的登录回调地址。")
        }
        let items = components.queryItems ?? []
        let query = Dictionary(items.compactMap { item in
            item.value.map { (item.name, $0) }
        }, uniquingKeysWith: { first, _ in first })

        if let error = query["error"], !error.isEmpty {
            throw LauncherError("\(challenge.provider.displayName) 登录取消或失败（\(error)）。")
        }
        if !challenge.state.isEmpty, query["state"] != challenge.state {
            throw LauncherError("登录状态校验失败（state 不匹配），请重试。")
        }
        guard let authCode = query["authorization_code"], !authCode.isEmpty else {
            throw LauncherError("登录回调缺少 authorization_code。")
        }
        var params = commonLoginParams(udid: udid, config: config)
        params["authorization_code"] = authCode
        params["code_verifier"] = challenge.codeVerifier
        let json = try await postForm(path: "/api/accounts/v3/firebase/web/login/code", params: params, config: config)
        return try parseLoginSession(from: json, fallbackProvider: "WEB", udid: udid)
    }

    // MARK: - Session Validation

    public func validateSession(accessToken: String, udid: String, config: NeonConfig) async -> Bool {
        for host in Self.hosts {
            var req = URLRequest(url: host.appendingPathComponent("/api/members/@self"))
            req.httpMethod = "GET"
            req.timeoutInterval = 8
            applyDefaultHeaders(&req, config: config, accessToken: accessToken)
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                if let code = obj["result_code"] as? String {
                    return code == "000"
                }
                return true
            } catch {
                continue
            }
        }
        return false
    }

    // MARK: - Helpers

    private func commonLoginParams(udid: String, config: NeonConfig) -> [String: String] {
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let today = Self.ymdFormatter.string(from: Date())
        return [
            "app_id": config.appId,
            "app_key": config.appKey,
            "app_secret": config.appSecret,
            "app_signature": "",
            "platform_cd": "WINDOWS",
            "device_cd": "WINDOWS",
            "os_ver": osVer,
            "udid": udid,
            "jailbreak_yn": "N",
            "ad_yn": "N",
            "ad_night_yn": "N",
            "mob_svc_yn": "Y",
            "privacy_yn": "Y",
            "release_ymd": today
        ]
    }

    private func postForm(path: String, params: [String: String], config: NeonConfig) async throws -> [String: Any] {
        let encoded = Self.formEncode(params)
        var lastError: Error?
        for host in Self.hosts {
            var req = URLRequest(url: host.appendingPathComponent(path))
            req.httpMethod = "POST"
            req.timeoutInterval = 15
            req.httpBody = encoded
            req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            applyDefaultHeaders(&req, config: config, accessToken: nil)
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw LauncherError("无效的 Neon 服务响应。")
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw LauncherError("Neon 接口返回非 JSON 数据（HTTP \(http.statusCode)）。")
                }
                let resultCode = (obj["result_code"] as? String) ?? ""
                if !resultCode.isEmpty, resultCode != "000" {
                    let msg = (obj["result_msg"] as? String)
                        ?? (obj["message"] as? String)
                        ?? "错误码 \(resultCode)"
                    throw LauncherError("Neon 登录失败：\(msg)（\(resultCode)）")
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw LauncherError("Neon 请求失败（HTTP \(http.statusCode)）。")
                }
                return obj
            } catch let err as LauncherError {
                throw err
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? LauncherError("无法连接 Neon 登录服务。")
    }

    private func applyDefaultHeaders(_ req: inout URLRequest, config: NeonConfig, accessToken: String?) {
        req.setValue("com.neowizgames.game.browndust2", forHTTPHeaderField: "x-neo-package-name")
        req.setValue("2.40.16", forHTTPHeaderField: "x-neo-package-version")
        req.setValue("GOOGLEPLAY", forHTTPHeaderField: "x-neo-app-store")
        req.setValue(UUID().uuidString, forHTTPHeaderField: "x-neo-request-id")
        req.setValue(UUID().uuidString, forHTTPHeaderField: "x-neo-trace-id")
        req.setValue("zh-CN", forHTTPHeaderField: "accept-language")
        req.setValue("MacOS/13.0 (BD2Launcher/\(config.neonVersion))", forHTTPHeaderField: "User-Agent")
        if let accessToken, !accessToken.isEmpty {
            req.setValue(accessToken, forHTTPHeaderField: "access_token")
        }
    }

    private func parseLoginSession(
        from json: [String: Any],
        fallbackProvider: String,
        udid: String
    ) throws -> NeonLoginSession {
        let payload = (json["value"] as? [String: Any]) ?? json
        guard let accessToken = payload["access_token"] as? String, !accessToken.isEmpty else {
            throw LauncherError("登录成功但未返回 access_token。")
        }
        let memberObj = payload["member"] as? [String: Any] ?? [:]
        let memberData = try JSONSerialization.data(withJSONObject: memberObj, options: [])
        let memberJSON = String(data: memberData, encoding: .utf8) ?? "{}"
        let memberId = Self.extractMemberId(from: memberObj, fallbackToken: accessToken)
        return NeonLoginSession(
            accessToken: accessToken,
            provider: fallbackProvider,
            memberJSON: memberJSON,
            memberId: memberId,
            udid: udid
        )
    }

    public static func extractMemberId(from memberJSON: String, fallbackToken: String) -> String {
        if let data = memberJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return extractMemberId(from: obj, fallbackToken: fallbackToken)
        }
        return extractMemberId(from: [:], fallbackToken: fallbackToken)
    }

    private static func extractMemberId(from memberObj: [String: Any], fallbackToken: String) -> String {
        if let num = memberObj["member_id"] as? Int64 { return String(num) }
        if let num = memberObj["member_id"] as? Int { return String(num) }
        if let str = memberObj["member_id"] as? String, !str.isEmpty { return str }
        let parts = fallbackToken.split(separator: "|")
        if let first = parts.first, !first.isEmpty { return String(first) }
        let digest = SHA256.hash(data: Data(fallbackToken.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func formEncode(_ params: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let query = params
            .sorted(by: { $0.key < $1.key })
            .map { key, value -> String in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
        return Data(query.utf8)
    }

    private static let ymdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyMMdd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}
