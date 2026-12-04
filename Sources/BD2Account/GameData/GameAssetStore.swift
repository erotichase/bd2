import AppKit
import BD2Core
import Foundation

public final class GameAssetStore: @unchecked Sendable {
    public let cacheRoot: URL
    private let lock = NSLock()
    private let imageCache = NSCache<NSString, NSImage>()
    private var resolvedDirectory: URL?

    public init(libraryRoot: URL = GameLibrary().root) {
        self.cacheRoot = libraryRoot.appendingPathComponent("AssetCache", isDirectory: true)
        self.imageCache.countLimit = 800
        self.resolvedDirectory = Self.findBestVersionDirectory(in: self.cacheRoot)
    }

    public init(cacheRoot: URL) {
        self.cacheRoot = cacheRoot
        self.imageCache.countLimit = 800
        self.resolvedDirectory = Self.findBestVersionDirectory(in: self.cacheRoot)
    }

    public var isCacheReady: Bool {
        lock.lock()
        let dir = resolvedDirectory ?? Self.findBestVersionDirectory(in: cacheRoot)
        if resolvedDirectory == nil { resolvedDirectory = dir }
        lock.unlock()
        guard let dir else { return false }
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent(".complete").path)
    }

    public var activeVersionDirectory: URL? {
        lock.lock()
        defer { lock.unlock() }
        if resolvedDirectory == nil {
            resolvedDirectory = Self.findBestVersionDirectory(in: cacheRoot)
        }
        return resolvedDirectory
    }

    public func imageURL(forSpriteName spriteName: String) -> URL? {
        let trimmed = spriteName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let dir = activeVersionDirectory else { return nil }
        let stem = trimmed.hasSuffix(".png") ? String(trimmed.dropLast(4)) : trimmed
        let sanitized = stem.map { ch -> Character in
            let valid = ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "." || ch == "-")
            return valid ? ch : "_"
        }
        let candidate = dir.appendingPathComponent(String(sanitized) + ".png")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    public func loadNSImage(named spriteName: String?) -> NSImage? {
        guard let spriteName, !spriteName.isEmpty else { return nil }
        let key = spriteName as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        guard let url = imageURL(forSpriteName: spriteName),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        imageCache.setObject(image, forKey: key)
        return image
    }

    public func ensureAssetsExtracted(gameURL: URL?) throws -> URL {
        if let expectedDir = Self.expectedVersionDirectory(in: cacheRoot),
           FileManager.default.fileExists(atPath: expectedDir.appendingPathComponent(".complete").path) {
            lock.lock()
            resolvedDirectory = expectedDir
            lock.unlock()
            return expectedDir
        }

        guard let addrDir = Self.findAddressablesDir(),
              FileManager.default.fileExists(atPath: addrDir.appendingPathComponent("file.json").path) else {
            throw LauncherError("未找到本机 Addressables 索引，请先运行一次游戏下载资源。")
        }

        let unityCache = Self.findUnityCacheDir()
        guard let (executable, prefixArgs) = Self.findAssetExtractor() else {
            if let existing = Self.findBestVersionDirectory(in: cacheRoot),
               FileManager.default.fileExists(atPath: existing.appendingPathComponent(".complete").path) {
                lock.lock()
                resolvedDirectory = existing
                lock.unlock()
                return existing
            }
            throw LauncherError("未找到内置资源解包工具。")
        }

        var args = prefixArgs + [
            "--output", cacheRoot.path,
            "--addressables", addrDir.path,
            "--unity-cache", unityCache.path
        ]
        if let gameURL {
            args += ["--game-app", gameURL.path]
        }

        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw LauncherError("游戏图片资源解包失败：\(errText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        let nextDir = Self.expectedVersionDirectory(in: cacheRoot) ?? Self.findBestVersionDirectory(in: cacheRoot)
        guard let nextDir else {
            throw LauncherError("资源解包已完成但未生成缓存目录。")
        }
        lock.lock()
        resolvedDirectory = nextDir
        imageCache.removeAllObjects()
        lock.unlock()
        return nextDir
    }

    // MARK: - Path Helpers

    private static func findAddressablesDir() -> URL? {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("local.bd2.game/com.unity.addressables", isDirectory: true)
        return FileManager.default.fileExists(atPath: dir.path) ? dir : nil
    }

    private static func findUnityCacheDir() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return caches.appendingPathComponent("local.bd2.game", isDirectory: true)
    }

    private static func expectedVersionDirectory(in cacheRoot: URL) -> URL? {
        guard let addrDir = findAddressablesDir() else { return nil }
        let manifestURL = addrDir.appendingPathComponent("file.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ver = json["version"] as? String, !ver.isEmpty else {
            return nil
        }
        return cacheRoot.appendingPathComponent(ver, isDirectory: true)
    }

    private static func findBestVersionDirectory(in cacheRoot: URL) -> URL? {
        if let expected = expectedVersionDirectory(in: cacheRoot),
           FileManager.default.fileExists(atPath: expected.appendingPathComponent(".complete").path) {
            return expected
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: cacheRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return entries
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(".complete").path) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .first
    }

    private static func findAssetExtractor() -> (URL, [String])? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/AssetExtract/extract-assets"),
            URL(fileURLWithPath: "/Applications/BD2Dashboard.app/Contents/Helpers/AssetExtract/extract-assets"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/BD2Dashboard.app/Contents/Helpers/AssetExtract/extract-assets")
        ]
        for exe in candidates where FileManager.default.isExecutableFile(atPath: exe.path) {
            return (exe, [])
        }
        // 开发模式回退：工作区 .build/native-python + Native/extract_assets.py
        var dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<5 {
            let py = dir.appendingPathComponent(".build/native-python/bin/python")
            let script = dir.appendingPathComponent("Native/extract_assets.py")
            if FileManager.default.isExecutableFile(atPath: py.path),
               FileManager.default.fileExists(atPath: script.path) {
                return (py, [script.path])
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }
}
