import BD2Core
import Foundation

public struct NeonConfig: Sendable, Equatable {
    public let appId: String
    public let appKey: String
    public let appSecret: String
    public let googleWebClientId: String
    public let appleWebClientId: String
    public let neonVersion: String
    public let firebaseAuthVersion: String
    public let emailAuthVersion: String

    public init(
        appId: String,
        appKey: String,
        appSecret: String,
        googleWebClientId: String,
        appleWebClientId: String,
        neonVersion: String = "1.9.5",
        firebaseAuthVersion: String = "1.4.4",
        emailAuthVersion: String = "1.0.1"
    ) {
        self.appId = appId
        self.appKey = appKey
        self.appSecret = appSecret
        self.googleWebClientId = googleWebClientId
        self.appleWebClientId = appleWebClientId
        self.neonVersion = neonVersion
        self.firebaseAuthVersion = firebaseAuthVersion
        self.emailAuthVersion = emailAuthVersion
    }

    public static func load(fromGameApp gameURL: URL) throws -> NeonConfig {
        let assetsURL = gameURL.appendingPathComponent("Contents/Resources/Data/resources.assets")
        guard FileManager.default.isReadableFile(atPath: assetsURL.path) else {
            throw LauncherError("找不到游戏资源文件 resources.assets，请先安装或选择 BD2Game.app。")
        }
        let data = try Data(contentsOf: assetsURL, options: .mappedIfSafe)
        let dict = try parseNeoSettings(from: data)
        guard let appId = dict["neon_app_id"], !appId.isEmpty,
              let appKey = dict["neon_app_key"], !appKey.isEmpty,
              let appSecret = dict["neon_app_secret"], !appSecret.isEmpty else {
            throw LauncherError("无法从 BD2Game.app 读取 Neon 认证配置。")
        }
        return NeonConfig(
            appId: appId,
            appKey: appKey,
            appSecret: appSecret,
            googleWebClientId: dict["neo_google_web_client_id"] ?? "",
            appleWebClientId: dict["neo_apple_web_client_id"] ?? "",
            neonVersion: dict["neon_version"] ?? "1.9.5",
            firebaseAuthVersion: dict["neon_auth_firebase_version"] ?? "1.4.4",
            emailAuthVersion: dict["neon_auth_email_version"] ?? "1.0.1"
        )
    }

    /// 从 Unity `resources.assets` 二进制中解析 `NeoSettings` 键值表（两个平行对齐的字符串数组）。
    public static func parseNeoSettings(from data: Data) throws -> [String: String] {
        let anchor = Data("neon_env".utf8)
        var searchRange = data.startIndex..<data.endIndex
        while let found = data.range(of: anchor, options: [], in: searchRange) {
            let envOffset = found.lowerBound
            if envOffset >= 8 {
                let count = Int(readUInt32LE(data, at: envOffset - 8))
                let firstLen = Int(readUInt32LE(data, at: envOffset - 4))
                if firstLen == anchor.count, (10...200).contains(count) {
                    var cursor = envOffset - 4
                    if let keys = readStringArray(data, count: count, cursor: &cursor),
                       cursor + 4 <= data.count {
                        let valCount = Int(readUInt32LE(data, at: cursor))
                        cursor += 4
                        if valCount == count, let values = readStringArray(data, count: valCount, cursor: &cursor) {
                            var result: [String: String] = [:]
                            result.reserveCapacity(count)
                            for (k, v) in zip(keys, values) {
                                result[k] = v
                            }
                            if result["neon_app_id"] != nil {
                                return result
                            }
                        }
                    }
                }
            }
            searchRange = found.upperBound..<data.endIndex
        }
        throw LauncherError("未能从游戏资源中定位 NeoSettings 配置。")
    }

    private static func readStringArray(_ data: Data, count: Int, cursor: inout Int) -> [String]? {
        var list: [String] = []
        list.reserveCapacity(count)
        for _ in 0..<count {
            guard cursor + 4 <= data.count else { return nil }
            let len = Int(readUInt32LE(data, at: cursor))
            cursor += 4
            guard len >= 0, len <= 4096, cursor + len <= data.count else { return nil }
            let slice = data.subdata(in: cursor..<(cursor + len))
            guard let str = String(data: slice, encoding: .utf8) else { return nil }
            list.append(str)
            cursor += (len + 3) & ~3
        }
        return list
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}
