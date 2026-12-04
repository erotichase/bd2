import Foundation
import BD2Core

final class CatalogTests {
    func run() async throws {
        try await testIndependentPCChannelInheritsPackageAndOverridesSettings()
        try await testRejectsInvalidPackageAndCycles()
        try testRegisteredLink()
        try await testFailedUpdateKeepsInstalledVersion()
    }

    let base = "https://pc.bd2.pmang.cloud/browndust2starter/"
    var version = "20261113000"

    func release(modify: ([String: Any]) -> [String: Any] = { $0 }) async throws -> GameRelease {
        let starter: [String: Any] = ["version": "1.13.2.1036", "game_config_urls": ["10000002": base + "games/10000002.json"]]
        let child: [String: Any] = ["extends": base + "games/10000001/game.json", "title_zh_cn": "棕色尘埃2",
                                    "settings": ["ver": 1, "service": "bd2"]]
        let parent: [String: Any] = ["last_version": version, "download_url": base + "games/10000001",
                                    "exe_file": "BrownDust II.exe", "settings": ["service": "bd2_gpg"],
                                    "last_file": ["version": version, "file": "/\(version).tied.dat", "file_size": 12,
                                                  "unziped_size": 32, "tied_crc": "8B6BE7D0"]]
        return try await GameCatalog.resolve { url in
            let value: [String: Any]
            switch url.lastPathComponent {
            case "launcher_g.json": value = starter
            case "10000002.json": value = child
            case "game.json": value = modify(parent)
            default: throw LauncherError("意外的请求地址")
            }
            return try JSONSerialization.data(withJSONObject: value)
        }
    }

    func testIndependentPCChannelInheritsPackageAndOverridesSettings() async throws {
        let item = try await release()
        try require(item.packageURL.absoluteString == base + "games/10000001/\(version).tied.dat")
        try require(item.tiedCRC32 == 0x8B6BE7D0)
        let settings = try JSONSerialization.jsonObject(with: item.settings) as? [String: Any]
        try require(settings?["service"] as? String == "bd2")
    }

    func testRejectsInvalidPackageAndCycles() async throws {
        for override in [["exe_file": "../game.exe"], ["download_url": "file:///tmp"],
                         ["last_version": "0"], ["extends": base + "games/10000002.json"]] {
            do {
                _ = try await release { $0.merging(override) { _, new in new } }
                throw CheckFailure("接受了无效清单")
            } catch is LauncherError {}
        }
    }

    func testRegisteredLink() throws {
        try require(LauncherLink.accepts(URL(string: "browndust2:games/10000002?usn=0")!))
        for invalid in ["browndust2:uninstall/", "browndust2:games/10000001?usn=0",
                        "browndust2:games/10000002?usn=0&exec=x", "https://example.org/games/10000002"] {
            try require(!LauncherLink.accepts(URL(string: invalid)!))
        }
    }

    func testFailedUpdateKeepsInstalledVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = GameLibrary(root: root)
        let item = try await release()
        func extract(_ stage: URL) throws {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
            try Data("MZ".utf8).write(to: stage.appendingPathComponent(item.executable))
        }
        try await library.install(item) { try extract($0) }
        let abandoned = root.appendingPathComponent(".bd2-install-" + UUID().uuidString)
        let unrelated = root.appendingPathComponent(".bd2-install-personal")
        for path in [abandoned, unrelated] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        }
        version = "20261201000"
        let next = try await release()
        do {
            try await library.install(next) {
                try extract($0)
                throw LauncherError("模拟下载中断")
            }
            throw CheckFailure("安装应该失败")
        } catch is LauncherError {}
        try require(library.installed?.version == item.version)
        try require(!FileManager.default.fileExists(atPath: abandoned.path))
        try require(FileManager.default.fileExists(atPath: unrelated.path))
        try await library.install(next) { try extract($0) }
        guard let game = library.installed else { throw CheckFailure("未找到本地安装记录") }
        try require(game.version == next.version)
        let config = game.executableURL.deletingLastPathComponent().appendingPathComponent("launcher.settings")
        try require(try Data(contentsOf: config) == next.settings)
    }
}
