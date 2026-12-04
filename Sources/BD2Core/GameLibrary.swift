import Darwin
import Foundation

public struct InstalledGame {
    public let version: String
    public let executableURL: URL
}

private struct Receipt: Codable {
    let version: String
    let executable: String
}

public struct GameLibrary {
    public let root: URL

    public init(root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BD2Starter", isDirectory: true)) {
        self.root = root
    }

    private var game: URL { root.appendingPathComponent("Game", isDirectory: true) }

    public var installed: InstalledGame? {
        guard let data = try? Data(contentsOf: game.appendingPathComponent(".bd2-receipt.json")),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              GameCatalog.validExecutable(receipt.executable) else { return nil }
        let executable = game.appendingPathComponent(receipt.executable)
        guard let values = try? executable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return InstalledGame(version: receipt.version, executableURL: executable)
    }

    public func install(_ release: GameRelease,
                        progress: @escaping @Sendable (PackageInstaller.Progress) -> Void) async throws {
        try await install(release) { stage in
            try await PackageInstaller.install(from: release.packageURL, version: release.version,
                                               tiedSize: release.tiedSize, tiedCRC32: release.tiedCRC32,
                                               executable: release.executable, into: stage, progress: progress)
        }
    }

    package func install(_ release: GameRelease, extract: (URL) async throws -> Void) async throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        // 同一个游戏库可由多个启动器进程访问，发布目录前持有进程级锁。
        let lockFD = open(root.appendingPathComponent(".install.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw LauncherError("游戏目录不可写。") }
        defer { close(lockFD) }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { throw LauncherError("另一个启动器正在安装游戏。") }
        // 进程被强制结束时 defer 无法回收暂存目录。拿到库锁后只回收带本程序 UUID 名称的目录。
        for item in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            let name = item.lastPathComponent
            guard let prefix = [".install-", ".bd2-install-"].first(where: { name.hasPrefix($0) }),
                  UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { continue }
            let attrs = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if attrs.isDirectory == true, attrs.isSymbolicLink != true { try files.removeItem(at: item) }
        }
        if files.fileExists(atPath: game.path), installed == nil {
            throw LauncherError("安装位置已有无法识别的 Game 目录。请在访达中移开该目录后再试。")
        }
        let stage = root.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: stage) }
        try await extract(stage)
        // settings 是游戏读取的渠道信息，须与对应版本一起发布。
        try release.settings.write(to: stage.appendingPathComponent("launcher.settings"), options: .atomic)
        let receipt = Receipt(version: release.version, executable: release.executable)
        try JSONEncoder().encode(receipt).write(to: stage.appendingPathComponent(".bd2-receipt.json"), options: .atomic)
        try Task.checkCancellation()
        if files.fileExists(atPath: game.path) {
            // 同卷目录原子交换。stage 此后指向旧版，由 defer 回收。
            guard renamex_np(stage.path, game.path, UInt32(RENAME_SWAP)) == 0 else {
                throw LauncherError("无法切换到新版本。\(String(cString: strerror(errno)))")
            }
        } else {
            try files.moveItem(at: stage, to: game)
        }
    }
}
