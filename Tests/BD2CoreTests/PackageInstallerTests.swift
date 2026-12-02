import Foundation
import BD2Core

enum PackageInstallerTests {
    static func run() async throws {
        try await nestedZIPAndExistingDestination()
        try await checksumAndTraversalCannotPublishPartialFiles()
        try await cancelDuringExtraction()
    }

    private struct Fixture {
        let package: URL
        let size: Int64
        let crc: UInt32

        func install(into output: URL, crc override: UInt32? = nil,
                     progress: @escaping @Sendable (PackageInstaller.Progress) -> Void = { _ in }) async throws {
            try await PackageInstaller.install(from: package, version: "123", tiedSize: size,
                                               tiedCRC32: override ?? crc, executable: "Game.exe",
                                               into: output, progress: progress)
        }
    }

    private static func command(_ path: String, _ args: [String], in directory: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = directory
        process.arguments = args
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "无法生成测试 ZIP")
        return String(decoding: data, as: UTF8.self)
    }

    private static func fixture(in root: URL, unsafePath: Bool = false) throws -> Fixture {
        let files = FileManager.default
        let folder = root.appendingPathComponent("ok")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("MZ游戏".utf8).write(to: root.appendingPathComponent("Game.exe"))
        try Data("包内数据".utf8).write(to: folder.appendingPathComponent("data"))
        _ = try command("/usr/bin/zip", ["-0", "-q", "123.tied", "Game.exe", "ok/data"], in: root)
        let tied = root.appendingPathComponent("123.tied")
        var data = try Data(contentsOf: tied)
        if unsafePath {
            let name = Data("ok/data".utf8)
            while let range = data.range(of: name) {
                data.replaceSubrange(range, with: Data("../data".utf8))
            }
            try data.write(to: tied)
        }
        let columns = try command("/usr/bin/cksum", ["-o", "3", "123.tied"], in: root).split(separator: " ")
        guard let first = columns.first, let crc = UInt32(first) else { throw CheckFailure("测试 ZIP 校验值无效") }
        _ = try command("/usr/bin/zip", ["-q", "game.dat", "123.tied"], in: root)
        return Fixture(package: root.appendingPathComponent("game.dat"), size: Int64(data.count), crc: crc)
    }

    private static func nestedZIPAndExistingDestination() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try fixture(in: root)
        let output = root.appendingPathComponent("game")
        try await package.install(into: output)
        try require(try Data(contentsOf: output.appendingPathComponent("ok/data")) == Data("包内数据".utf8))
        var rejected = false
        do { try await package.install(into: output) } catch { rejected = true }
        try require(rejected, "已有目录不能被覆盖")
        try require(try Data(contentsOf: output.appendingPathComponent("Game.exe")) == Data("MZ游戏".utf8))
    }

    private static func checksumAndTraversalCannotPublishPartialFiles() async throws {
        for unsafePath in [true, false] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let package = try fixture(in: root, unsafePath: unsafePath)
            let output = root.appendingPathComponent("game")
            var rejected = false
            do {
                try await package.install(into: output, crc: unsafePath ? package.crc : ~package.crc)
            } catch { rejected = true }
            try require(rejected, "应拒绝不完整或路径越界的包")
            try require(!FileManager.default.fileExists(atPath: output.path))
            try require(!FileManager.default.fileExists(atPath: root.appendingPathComponent("data").path))
            let items = try FileManager.default.contentsOfDirectory(atPath: root.path)
            try require(!items.contains { $0.hasPrefix(".bd2-install-") })
        }
    }

    private static func cancelDuringExtraction() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try fixture(in: root)
        let output = root.appendingPathComponent("game")
        let task = Task {
            try await package.install(into: output) { progress in
                if case .extracting = progress {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        do {
            try await task.value
            throw CheckFailure("取消操作应终止安装")
        } catch is CancellationError {}
        try require(!FileManager.default.fileExists(atPath: output.path))
    }
}
