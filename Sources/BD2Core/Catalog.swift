import Foundation

public struct StarterError: LocalizedError {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

public struct GameRelease: Equatable {
    public let title: String
    public let version: String
    public let starterVersion: String
    public let packageURL: URL
    public let downloadSize: Int64
    public let tiedSize: Int64
    public let tiedCRC32: UInt32
    public let executable: String
    public let settings: Data
}

public enum StarterLink {
    // 安装程序注册的是没有双斜杠的 URL。入参只用于识别渠道。
    public static func accepts(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "browndust2", parts.host == nil,
              parts.path == "games/10000002", parts.fragment == nil else { return false }
        let items = parts.queryItems ?? []
        return items.isEmpty || items == [URLQueryItem(name: "usn", value: "0")]
    }
}

public enum GameCatalog {
    static let endpoint = URL(string: "https://pc.bd2.pmang.cloud/browndust2starter/starter/config/launcher_g.json")!

    static func officialURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host?.lowercased() == endpoint.host,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.hasPrefix("/browndust2starter/"), parts.fragment == nil else {
            throw StarterError("官方清单中的资源地址无效。")
        }
        return url
    }

    public static func latest() async throws -> GameRelease {
        try await resolve { url in
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let final = http.url, (try? officialURL(final.absoluteString)) != nil else {
                throw StarterError("官方服务器未返回版本清单，请稍后重试。")
            }
            return data
        }
    }

    package static func resolve(read: (URL) async throws -> Data) async throws -> GameRelease {
        func object(_ url: URL) async throws -> [String: Any] {
            let data = try await read(url)
            guard data.count <= 2 * 1024 * 1024,
                  let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw StarterError("无法读取官方版本清单。")
            }
            return value
        }
        let starter = try await object(endpoint)
        guard let starterVersion = starter["version"] as? String,
              let channels = starter["game_config_urls"] as? [String: String],
              let channelURL = channels["10000002"] else {
            throw StarterError("启动器清单未提供独立 PC 渠道。")
        }

        var url = try officialURL(channelURL)
        var seen = Set<URL>()
        var game: [String: Any] = [:]
        while true {
            guard seen.count < 8, seen.insert(url).inserted else {
                throw StarterError("游戏清单的继承关系无效。")
            }
            let layer = try await object(url)
            game.merge(layer) { child, _ in child }
            guard let parent = layer["extends"] as? String else { break }
            url = try officialURL(parent)
        }

        guard let version = game["last_version"] as? String,
              !version.isEmpty, version.utf8.count <= 32,
              version.utf8.allSatisfy({ (48...57).contains($0) }),
              let file = game["last_file"] as? [String: Any], file["version"] as? String == version,
              let name = file["file"] as? String, name == "/\(version).tied.dat",
              let base = game["download_url"] as? String,
              let downloadSize = file["file_size"] as? Int64, downloadSize > 0,
              let tiedSize = file["unziped_size"] as? Int64, tiedSize > 0,
              let checksum = file["tied_crc"] as? String, checksum.count == 8,
              let crc = UInt32(checksum, radix: 16),
              let exe = game["exe_file"] as? String, validExecutable(exe),
              let settings = game["settings"] as? [String: Any] else {
            throw StarterError("游戏清单缺少有效的版本、文件信息或渠道设置。")
        }
        let packageURL = try officialURL(base).appendingPathComponent(String(name.dropFirst()))
        return try GameRelease(title: game["title_zh_cn"] as? String ?? "棕色尘埃2",
                               version: version, starterVersion: starterVersion, packageURL: packageURL,
                               downloadSize: downloadSize, tiedSize: tiedSize, tiedCRC32: crc,
                               executable: exe, settings: JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys]))
    }

    static func validExecutable(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".exe") && name.utf8.count <= 255 &&
            !name.contains(where: { "/\\:".contains($0) || $0.isNewline || $0.asciiValue == 0 }) &&
            !name.hasPrefix(".")
    }
}
