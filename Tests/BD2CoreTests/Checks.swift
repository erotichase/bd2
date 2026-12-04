import BD2Core
import Darwin
import Foundation

struct CheckFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func require(_ condition: @autoclosure () throws -> Bool, _ message: String = #function) throws {
    if try !condition() { throw CheckFailure(message) }
}

@main
enum Checks {
    static func main() async {
        do {
            try await CatalogTests().run()
            print("通过：清单继承、协议路由、渠道设置、升级发布及失败回滚")
            try await PackageInstallerTests.run()
            print("通过：游戏包校验、解包与失败处理")
            try await NativeGameTests.run()
            print("通过：Mac 发布清单、离线安装、取消换版和签名校验")
            try await AccountTests.run()
            print("通过：AES 加解密、Protobuf 编解码、共享 Token 仓库与抽卡 SQLite 归档")
            if CommandLine.arguments.contains("--live-sync") { try await AccountTests.checkLiveSync() }
            if CommandLine.arguments.contains("--official") { try await checkOfficialInstall() }
        } catch {
            FileHandle.standardError.write(Data(("验证失败：" + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func checkOfficialInstall() async throws {
        let release = try await GameCatalog.latest()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BD2Checks-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = GameLibrary(root: folder)
        print("正在从官方 CDN 下载并安装 \(release.version)…")
        try await library.install(release) { _ in }
        guard let game = library.installed else { throw CheckFailure("游戏未成功安装") }
        try require(game.version == release.version)
        let files = try FileManager.default.contentsOfDirectory(at: game.executableURL.deletingLastPathComponent(),
                                                               includingPropertiesForKeys: nil)
        try require(files.contains { $0.lastPathComponent == "UnityPlayer.dll" })
        let config = try Data(contentsOf: game.executableURL.deletingLastPathComponent().appendingPathComponent("launcher.settings"))
        try require(config == release.settings)
        print("通过：真实官方全量包、解压 CRC32、游戏入口和 launcher.settings（版本 \(release.version)）")
    }
}
