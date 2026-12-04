import BD2Core
import Foundation

enum NativeGameTests {
    private static let files = FileManager.default

    static func run() async throws {
        let root = files.temporaryDirectory.appendingPathComponent("BD2原生更新-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let code = root.appendingPathComponent("main.c")
        let binary = root.appendingPathComponent("player")
        try Data("int main(void) { return 0; }\n".utf8).write(to: code)
        try command("/usr/bin/clang", ["-arch", "arm64", "-arch", "x86_64", "-mmacosx-version-min=13.0",
                                      code.path, "-o", binary.path])
        let old = try release(in: root.appendingPathComponent("旧版"), binary: binary, build: "9")
        let new = try release(in: root.appendingPathComponent("新版"), binary: binary, build: "10", version: "2.40.16")
        let patch = try release(in: root.appendingPathComponent("修订"), binary: binary, build: "10",
                                version: "2.40.16", revision: 2, nested: true)
        let target = root.appendingPathComponent("Applications/BD2Game.app")
        try launchStatus(old: old, new: new, patch: patch)
        try await installAndUpgrade(at: target, old: old, new: new, patch: patch)
        try await cancelledUpdateKeepsOldGame(in: root, old: old, new: new)
        try await protectExistingFiles(in: root, target: target, release: new)
        try await missingOrMalformedManifest(in: root, release: old)
        try await changedReleaseKeepsOldGame(in: root, old: old, new: new, patch: patch)
        try await rejectNonNativeGame(in: root, binary: binary)
    }

    private static func launchStatus(old: Fixture, new: Fixture, patch: Fixture) throws {
        try require(old.package.game.revision == 1, "已签名的旧移植默认是修订 1")
        try require(new.package.game.version == "2.40.16")
        let checks: [(NativeGame?, NativeRelease?, String?, NativeLaunchStatus)] = [
            (nil, nil, "10", .missing), (nil, new.package, "10", .install),
            (nil, new.package, nil, .install), (nil, old.package, "10", .waiting),
            (old.package.game, nil, nil, .ready), (old.package.game, nil, "10", .waiting),
            (old.package.game, old.package, "10", .waiting), (old.package.game, new.package, "11", .waiting),
            (old.package.game, new.package, "10", .update), (old.package.game, new.package, nil, .update),
            (new.package.game, new.package, "10", .ready), (new.package.game, patch.package, "10", .update),
            (patch.package.game, new.package, nil, .ready), (new.package.game, old.package, "9", .ready),
            (new.package.game, nil, "00010", .ready),
            (new.package.game, patch.package, "12345678901234567890123456789012", .waiting)
        ]
        for (installed, available, official, expected) in checks {
            try require(NativeLaunchStatus.resolve(installed: installed, available: available,
                                                   official: official) == expected, "原生版本状态应为 \(expected)")
        }
        let marketChecks: [(NativeGame?, NativeRelease?, String, String, NativeLaunchStatus)] = [
            (old.package.game, old.package, "9", "2.40.16", .waiting),
            (nil, old.package, "9", "2.40.16", .waiting),
            (old.package.game, new.package, "10", "2.40.16", .update),
            (nil, new.package, "10", "2.40.16", .install),
            (new.package.game, patch.package, "10", "2.40.17", .waiting),
            (new.package.game, nil, "10", "2.40.9", .ready),
            (new.package.game, nil, "11", "2.40.16", .waiting)
        ]
        for (installed, available, build, version, expected) in marketChecks {
            let status = NativeLaunchStatus.resolve(installed: installed, available: available, official: build,
                                                    requiredVersion: version)
            try require(status == expected, "官方客户端 \(version)、PC 构建 \(build) 时应为 \(expected)，实际为 \(status)")
        }
    }

    private static func installAndUpgrade(at target: URL, old: Fixture, new: Fixture, patch: Fixture) async throws {
        let installed = try await old.store.install(old.package, at: target) { _ in false }
        try require(installed.url == target)
        let upgraded = try await new.store.install(new.package, at: target) { _ in false }
        try require(upgraded.pcBuild == "10")
        try await rejects("不能把新版替换成旧版") { try await old.store.install(old.package, at: target) { _ in false } }
        try await rejects("游戏运行中不能替换应用") { try await patch.store.install(patch.package, at: target) { _ in true } }
        var queries = 0
        try await rejects("复制期间启动游戏也必须保留旧版") {
            try await patch.store.install(patch.package, at: target) { _ in
                queries += 1
                return queries > 1
            }
        }
        try require(try NativeGame.read(at: target).revision == 1)
        var concurrentRejected = false
        let updated = try await patch.store.install(patch.package, at: target) { _ in
            if !concurrentRejected {
                do { _ = try await patch.store.install(patch.package, at: target) { _ in false } }
                catch { concurrentRejected = true }
            }
            return false
        }
        try require(concurrentRejected && updated.revision == 2, "同一目标不能并发换版")
    }

    private static func cancelledUpdateKeepsOldGame(in root: URL, old: Fixture, new: Fixture) async throws {
        let folder = root.appendingPathComponent("取消换版")
        let target = folder.appendingPathComponent("BD2Game.app")
        let installed = try await old.store.install(old.package, at: target) { _ in false }
        let (staged, signal) = AsyncStream<Void>.makeStream()
        let (resume, release) = AsyncStream<Void>.makeStream()
        let update = Task {
            defer { signal.finish() }
            var queries = 0
            return try await new.store.install(new.package, at: target) { _ in
                queries += 1
                if queries == 2 {
                    // 第二次查询发生在暂存包完成复制和验签后、原子换包前。
                    signal.yield(())
                    for await _ in resume { break }
                }
                return false
            }
        }
        for await _ in staged { break }
        update.cancel()
        release.finish()
        do {
            _ = try await update.value
            throw CheckFailure("取消的更新仍发布了新版本")
        } catch is CancellationError {}
        try require(try NativeGame.read(at: target) == installed, "取消后应保留原签名版本")
        try require(try files.contentsOfDirectory(atPath: folder.path) == ["BD2Game.app"], "取消后应回收暂存目录")
    }

    private static func protectExistingFiles(in root: URL, target: URL, release: Fixture) async throws {
        let foreign = root.appendingPathComponent("其他.app")
        try files.createDirectory(at: foreign, withIntermediateDirectories: false)
        let marker = foreign.appendingPathComponent("保留此文件")
        try Data([42]).write(to: marker)
        try await rejects("已有的外来目录必须原样保留") { try await release.store.install(release.package, at: foreign) { _ in false } }
        try require(try Data(contentsOf: marker) == Data([42]))
        let link = root.appendingPathComponent("链接.app")
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        try await rejects("不能跟随游戏包符号链接") { try NativeGame.read(at: link) }
        try await rejects("不能替换游戏包符号链接") { try await release.store.install(release.package, at: link) { _ in false } }
        try files.removeItem(at: link)
        try files.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("缺失"))
        try await rejects("不能覆盖悬空的符号链接") { try await release.store.install(release.package, at: link) { _ in false } }
        try require(try files.destinationOfSymbolicLink(atPath: link.path).hasSuffix("缺失"))
        do {
            _ = try await release.store.install(release.package, at: marker.appendingPathComponent("BD2Game.app")) { _ in false }
            throw CheckFailure("父路径为普通文件时不能安装")
        } catch is LauncherError {}
    }

    private static func missingOrMalformedManifest(in root: URL, release: Fixture) async throws {
        let updates = root.appendingPathComponent("空发布")
        let empty = NativeGameStore(updates: updates)
        try require(try empty.available() == nil)
        try files.createDirectory(at: updates, withIntermediateDirectories: false)
        try Data(#"{"version":"100","executable":"Game.exe"}"#.utf8)
            .write(to: updates.appendingPathComponent(".bd2-receipt.json"))
        try require(try empty.available() == nil, "PC 安装收据不能作为 Mac 发布")
        try files.createDirectory(at: updates.appendingPathComponent("current"), withIntermediateDirectories: false)
        try await rejects("已存在却不完整的发布必须报错") { try empty.available() }

        let manifest = release.package.game.url.deletingLastPathComponent().appendingPathComponent("release.json")
        let original = try Data(contentsOf: manifest)
        let fields = try JSONSerialization.jsonObject(with: original) as? [String: Any]
        guard let hash = fields?["cdHash"] as? String else { throw CheckFailure("测试清单没有签名摘要") }
        for revision in ["true", "1.0", "\"1\"", "0", "-1", "2"] {
            let json = #"{"pcBuild":"9","gameVersion":"2.39.10","portRevision":\#(revision),"cdHash":"\#(hash)"}"#
            try Data(json.utf8).write(to: manifest)
            try await rejects("清单的移植修订号 \(revision) 无效或与游戏不符") { try release.store.available() }
        }
        try original.write(to: manifest)
    }

    private static func changedReleaseKeepsOldGame(in root: URL, old: Fixture, new: Fixture, patch: Fixture) async throws {
        let rollback = root.appendingPathComponent("回滚/BD2Game.app")
        _ = try await old.store.install(old.package, at: rollback) { _ in false }
        let nestedData = patch.package.game.url.appendingPathComponent("Contents/Helpers/Check.app/Contents/Resources/data")
        try Data("已修改".utf8).write(to: nestedData)
        try await rejects("嵌套程序签名损坏时不能发布到目标") {
            try await patch.store.install(patch.package, at: rollback) { _ in false }
        }
        try require(try NativeGame.read(at: rollback).pcBuild == "9")
        let app = new.package.game.url
        let resource = app.appendingPathComponent("Contents/Resources/data")
        try Data("另一份有效签名包".utf8).write(to: resource)
        try sign(app)
        try await rejects("清单的签名摘要必须匹配应用") { try new.store.available() }
        try await rejects("检查后被替换成另一份有效签名包也不能安装") {
            try await new.store.install(new.package, at: rollback) { _ in false }
        }
        try require(try NativeGame.read(at: rollback).pcBuild == "9")
    }

    private static func rejectNonNativeGame(in root: URL, binary: URL) async throws {
        let intel = root.appendingPathComponent("intel")
        try command("/usr/bin/lipo", [binary.path, "-thin", "x86_64", "-output", intel.path])
        let intelApp = root.appendingPathComponent("Intel.app")
        try makeApp(at: intelApp, binary: intel, build: "10", revision: 1)
        try await rejects("Intel 专用入口不能当作 Apple 芯片版") { try NativeGame.read(at: intelApp) }
        let other = root.appendingPathComponent("其他签名应用.app")
        try makeApp(at: other, binary: binary, build: "10", revision: 1, id: "local.other.game")
        try await rejects("不能打开标识不符的已签名应用") { try NativeGame.read(at: other) }
    }

    private struct Fixture {
        let store: NativeGameStore
        let package: NativeRelease
    }

    private static func release(in updates: URL, binary: URL, build: String, version: String = "2.39.10",
                                revision: Int? = nil, nested: Bool = false) throws -> Fixture {
        let current = updates.appendingPathComponent("current")
        let app = current.appendingPathComponent("BD2Game.app")
        try makeApp(at: app, binary: binary, build: build, revision: revision, version: version, nested: nested)
        let info = try command("/usr/bin/codesign", ["-d", "--verbose=4", "--arch", "arm64", app.path])
        guard let hash = info.components(separatedBy: .newlines).first(where: { $0.hasPrefix("CDHash=") }) else {
            throw CheckFailure("测试应用没有 arm64 签名摘要")
        }
        let manifest: [String: Any] = ["pcBuild": build, "gameVersion": version, "portRevision": revision ?? 1,
                                       "cdHash": String(hash.dropFirst("CDHash=".count))]
        try JSONSerialization.data(withJSONObject: manifest).write(to: current.appendingPathComponent("release.json"))
        let store = NativeGameStore(updates: updates)
        guard let package = try store.available() else { throw CheckFailure("未发现测试发布") }
        return Fixture(store: store, package: package)
    }

    private static func makeApp(at app: URL, binary: URL, build: String, revision: Int?,
                                version: String = "2.39.10", id: String = "local.bd2.game", nested: Bool = false) throws {
        let contents = app.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/UnityPlayer")
        let data = contents.appendingPathComponent("Resources/data")
        for folder in [executable, data].map({ $0.deletingLastPathComponent() }) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try files.copyItem(at: binary, to: executable)
        try Data("游戏资源".utf8).write(to: data)
        var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
                                   "CFBundleExecutable": "UnityPlayer", "CFBundleVersion": build,
                                   "CFBundleShortVersionString": version]
        info["BD2PortRevision"] = revision
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        if nested {
            try makeApp(at: contents.appendingPathComponent("Helpers/Check.app"), binary: binary,
                        build: build, revision: revision, id: "local.bd2.fixture")
        }
        try sign(app)
    }

    private static func sign(_ app: URL) throws {
        try command("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
    }

    @discardableResult
    private static func command(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let message = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "生成本地签名测试应用失败。\(message)")
        return message
    }

    private static func rejects<T>(_ message: String, _ action: () async throws -> T) async throws {
        do { _ = try await action() } catch { return }
        throw CheckFailure(message)
    }
}
