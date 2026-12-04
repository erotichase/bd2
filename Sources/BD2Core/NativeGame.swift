import Darwin
import Foundation
import MachO.dyld.utils
import Security

public struct NativeGame: Equatable, Sendable {
    public let url: URL
    public let pcBuild: String
    public let version: String
    public let revision: Int
    fileprivate let cdHash: String

    public static func read(at url: URL) throws -> NativeGame {
        try read(at: url, verifyResources: false)
    }

    private var resetTool: URL { url.appendingPathComponent("Contents/MacOS/BD2ResetLogin") }

    public var supportsLoginReset: Bool {
        FileManager.default.isExecutableFile(atPath: resetTool.path)
    }

    public func resetLogin() throws {
        guard supportsLoginReset, try fileType(at: resetTool) == S_IFREG,
              try Self.read(at: url, verifyResources: true) == self else {
            throw LauncherError("游戏的重置工具缺失或签名已改变，请更新游戏后重试。")
        }
        let process = Process()
        process.executableURL = resetTool
        process.arguments = ["--reset-login"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationReason != .exit || process.terminationStatus != 0 {
            let prefix = "BD2ERROR\t"
            let message = String(decoding: data, as: UTF8.self).split(separator: "\n").first { $0.hasPrefix(prefix) }
            throw LauncherError(message.map { String($0.dropFirst(prefix.count)) } ?? "重置未完成，请退出游戏后重试。")
        }
    }

    fileprivate static func read(at url: URL, verifyResources: Bool) throws -> NativeGame {
        let contents = url.appendingPathComponent("Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        let player = macOS.appendingPathComponent("UnityPlayer")
        guard try fileType(at: url) == S_IFDIR, try fileType(at: contents) == S_IFDIR,
              try fileType(at: contents.appendingPathComponent("Info.plist")) == S_IFREG,
              try fileType(at: macOS) == S_IFDIR, try fileType(at: player) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: player.path) else {
            throw LauncherError("找不到完整的 Mac 游戏应用或可执行的 UnityPlayer。")
        }
        var nativeExecutable = false
        let status = macho_best_slice(player.path) { slice, _, _ in
            let header = slice.pointee
            nativeExecutable = header.magic == MH_MAGIC_64 && header.cputype == CPU_TYPE_ARM64
                && header.filetype == MH_EXECUTE
        }
        guard status == 0, nativeExecutable else { throw LauncherError("UnityPlayer 无法在 Apple 芯片上原生运行。") }

        // 日常检查只验签名与应用标识。发布到安装位置前另外校验全部架构、资源和嵌套代码。
        let flags = verifyResources ? kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
                                    : kSecCSBasicValidateOnly
        var code: SecStaticCode?
        var information: CFDictionary?
        let architecture = [kSecCodeAttributeArchitecture: "arm64"] as CFDictionary
        guard SecStaticCodeCreateWithPathAndAttributes(url as CFURL, [], architecture, &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let signature = information as NSDictionary?,
              signature[kSecCodeInfoIdentifier] as? String == "local.bd2.game",
              let hash = signature[kSecCodeInfoUnique] as? Data, hash.count == 20 else {
            throw LauncherError("Mac 游戏签名校验失败。请重新获取已签名的游戏应用。")
        }
        guard let info = signature[kSecCodeInfoPList] as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.bd2.game",
              info["CFBundlePackageType"] as? String == "APPL", info["CFBundleExecutable"] as? String == "UnityPlayer",
              let build = info["CFBundleVersion"] as? String, validBuild(build),
              let version = info["CFBundleShortVersionString"] as? String, validVersion(version) else {
            throw LauncherError("Mac 游戏应用标识、入口或版本信息无效。")
        }
        var revision = 1
        if let value = info["BD2PortRevision"] {
            guard let integer = positiveInteger(value) else {
                throw LauncherError("Mac 游戏的 Rev. 编号必须是正整数。")
            }
            revision = integer
        }
        return NativeGame(url: url, pcBuild: build, version: version, revision: revision,
                          cdHash: hash.map { String(format: "%02x", $0) }.joined())
    }

    private static func digits(_ text: Substring) -> Bool {
        !text.isEmpty && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    public static func validVersion(_ version: String) -> Bool {
        !version.isEmpty && version.split(separator: ".", omittingEmptySubsequences: false).allSatisfy(digits)
    }

    fileprivate static func validBuild(_ build: String) -> Bool {
        build.utf8.count <= 32 && digits(build[...]) && build.utf8.contains { $0 != 48 }
    }

    // 和 PC 清单解析器一样支持最长 32 位的构建号，按有效位数和数字比较。
    fileprivate static func compareBuilds(_ a: String, _ b: String) -> ComparisonResult {
        let left = a.utf8.drop(while: { $0 == 48 })
        let right = b.utf8.drop(while: { $0 == 48 })
        if left.count != right.count { return left.count < right.count ? .orderedAscending : .orderedDescending }
        if left.elementsEqual(right) { return .orderedSame }
        return left.lexicographicallyPrecedes(right) ? .orderedAscending : .orderedDescending
    }

    fileprivate func compare(to other: NativeGame) -> ComparisonResult {
        let build = Self.compareBuilds(pcBuild, other.pcBuild)
        if build != .orderedSame || revision == other.revision { return build }
        return revision < other.revision ? .orderedAscending : .orderedDescending
    }

    fileprivate func meets(build: String?, version minimum: String?) -> Bool {
        if let build, Self.validBuild(build), Self.compareBuilds(pcBuild, build) == .orderedAscending { return false }
        guard let minimum else { return true }
        let actual = version.split(separator: ".")
        let required = minimum.split(separator: ".")
        for (a, b) in zip(actual, required) {
            let order = Self.compareBuilds(String(a), String(b))
            if order != .orderedSame { return order == .orderedDescending }
        }
        return required.dropFirst(actual.count).allSatisfy { $0.utf8.allSatisfy { $0 == 48 } }
    }
}

public struct NativeRelease: Sendable {
    public let game: NativeGame
}

public enum NativeLaunchStatus: Equatable, Sendable {
    case missing, ready, waiting, install, update

    public static func resolve(installed: NativeGame?, available: NativeRelease?, official: String?,
                               requiredVersion: String? = nil) -> Self {
        let candidate = available?.game
        if let candidate, candidate.meets(build: official, version: requiredVersion) {
            guard let installed else { return .install }
            if candidate.compare(to: installed) == .orderedDescending { return .update }
        }
        if let installed, installed.meets(build: official, version: requiredVersion) { return .ready }
        return installed == nil && candidate == nil ? .missing : .waiting
    }
}

public struct NativeGameStore: Sendable {
    private let updates: URL

    public init(updates: URL) { self.updates = updates }

    public func available() throws -> NativeRelease? {
        let current = updates.appendingPathComponent("current")
        for folder in [updates, current] {
            guard let type = try fileType(at: folder) else { return nil }
            guard type == S_IFDIR else { throw LauncherError("Mac 游戏发布位置必须是本地目录。") }
        }
        let file = current.appendingPathComponent("release.json")
        guard try fileType(at: file) == S_IFREG,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count <= 64 * 1024,
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hash = manifest["cdHash"] as? String else {
            throw LauncherError("Mac 游戏发布目录中的 release.json 缺失或无效。")
        }
        let game = try NativeGame.read(at: current.appendingPathComponent("BD2Game.app"))
        guard manifest["pcBuild"] as? String == game.pcBuild, manifest["gameVersion"] as? String == game.version,
              positiveInteger(manifest["portRevision"]) == game.revision,
              hash.utf8.count == 40, hash.lowercased() == game.cdHash else {
            throw LauncherError("Mac 游戏的版本信息或签名摘要与发布清单不符。")
        }
        return NativeRelease(game: game)
    }

    public func install(_ release: NativeRelease, at destination: URL,
                        isRunning: (URL) async -> Bool) async throws -> NativeGame {
        try Task.checkCancellation()
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        guard destination.isFileURL, destination.pathExtension.lowercased() == "app" else {
            throw LauncherError("Mac 游戏安装位置必须是本地 .app 路径。")
        }
        let sourcePath = release.game.url.resolvingSymlinksInPath().path
        let targetPath = destination.resolvingSymlinksInPath().path
        guard sourcePath != targetPath, !targetPath.hasPrefix(sourcePath + "/"),
              !sourcePath.hasPrefix(targetPath + "/") else {
            throw LauncherError("Mac 游戏发布位置与安装位置相互重叠。")
        }
        do {
            try files.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            throw LauncherError("无法创建 Mac 游戏安装目录（系统错误 \((error as NSError).code)）。")
        }
        // 对父目录独立打开的文件描述符加锁，覆盖首装以及同进程、跨进程的并发安装。
        let lock = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw LauncherError("无法打开 Mac 游戏安装目录。") }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw LauncherError("另一个启动器正在安装 Mac 游戏。") }
        let existing = try installedGame(at: destination)
        if let existing {
            switch release.game.compare(to: existing) {
            case .orderedAscending: throw LauncherError("已安装的 Mac 游戏版本更高。")
            case .orderedSame: return existing
            default: break
            }
        }
        guard await !isRunning(destination) else { throw LauncherError("请先退出游戏，再安装新版本。") }
        try Task.checkCancellation()

        let stage = parent.appendingPathComponent(".bd2-native-" + UUID().uuidString, isDirectory: true)
        do {
            try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            throw LauncherError("无法在安装位置创建 Mac 游戏暂存目录（系统错误 \((error as NSError).code)）。")
        }
        defer { try? files.removeItem(at: stage) }
        let copy = stage.appendingPathComponent("BD2Game.app", isDirectory: true)
        do {
            try files.copyItem(at: release.game.url, to: copy)
        } catch {
            throw LauncherError("无法将 Mac 游戏复制到暂存目录（系统错误 \((error as NSError).code)）。")
        }
        try Task.checkCancellation()
        let checked = try NativeGame.read(at: copy, verifyResources: true)
        guard checked.cdHash == release.game.cdHash else {
            throw LauncherError("复制后的 Mac 游戏与已检查的发布清单不符，请重新检查更新。")
        }
        try Task.checkCancellation()
        guard try installedGame(at: destination) == existing else {
            throw LauncherError("安装位置已改变，请重新检查更新。")
        }
        guard await !isRunning(destination) else { throw LauncherError("游戏已在安装期间启动，请退出游戏后重试。") }
        try Task.checkCancellation()
        // 首装只接受空位置。换版时旧包原子交换到私有暂存目录，随后统一回收。
        let mode = existing == nil ? RENAME_EXCL : RENAME_SWAP
        guard renamex_np(copy.path, destination.path, UInt32(mode)) == 0 else {
            throw LauncherError("无法将已校验的 Mac 游戏发布到安装位置（系统错误 \(errno)）。")
        }
        return NativeGame(url: destination, pcBuild: checked.pcBuild, version: checked.version,
                          revision: checked.revision, cdHash: checked.cdHash)
    }

    private func installedGame(at destination: URL) throws -> NativeGame? {
        guard try fileType(at: destination) != nil else { return nil }
        guard let game = try? NativeGame.read(at: destination) else {
            throw LauncherError("安装位置已有无法识别的游戏应用或链接。请先在访达中移开该项目。")
        }
        return game
    }
}

private func positiveInteger(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
          !CFNumberIsFloatType(number), let integer = number as? Int, integer > 0 else { return nil }
    return integer
}

private func fileType(at url: URL) throws -> mode_t? {
    guard url.isFileURL else { throw LauncherError("Mac 游戏路径必须是本地文件。") }
    var entry = stat()
    if lstat(url.path, &entry) == 0 { return entry.st_mode & S_IFMT }
    if errno == ENOENT { return nil }
    throw LauncherError("无法读取「\(url.lastPathComponent)」的文件信息（系统错误 \(errno)）。")
}
