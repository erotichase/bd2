import AppKit
import BD2Core
import CoreFoundation
import Darwin
import Foundation

public struct GameSessionSnapshot: Sendable, Equatable {
    public let accessToken: String
    public let provider: String
    public let memberJSON: String
    public let udid: String
    public let isAutoLogin: Bool
    public let standaloneAutoLogin: Bool

    public init(
        accessToken: String,
        provider: String,
        memberJSON: String,
        udid: String,
        isAutoLogin: Bool = true,
        standaloneAutoLogin: Bool = true
    ) {
        self.accessToken = accessToken
        self.provider = provider
        self.memberJSON = memberJSON
        self.udid = udid
        self.isAutoLogin = isAutoLogin
        self.standaloneAutoLogin = standaloneAutoLogin
    }
}

public enum GamePreferenceBridge {
    public static let gameBundleId = "local.bd2.game"

    private enum Keys {
        static let accessToken = "neon_access_token"
        static let authProvider = "neon_auth_provider"
        static let authMember = "neon_auth_member"
        static let udid = "neon_udid"
        static let isAutoLogin = "IsAutoLogin"
        static let standaloneAutoLogin = "StandaloneAutoLogin"
    }

    public static func isGameRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: gameBundleId).contains {
            !$0.isTerminated && $0.executableURL?.lastPathComponent != "BD2ResetLogin"
        }
    }

    public static func readGameSession(domain: String = gameBundleId) -> GameSessionSnapshot? {
        let appId = domain as CFString
        CFPreferencesSynchronize(appId, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(appId, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        guard let token = copyString(Keys.accessToken, domain: appId), !token.isEmpty else {
            return nil
        }
        let provider = copyString(Keys.authProvider, domain: appId) ?? "WEB"
        let member = copyString(Keys.authMember, domain: appId) ?? "{}"
        let udid = copyString(Keys.udid, domain: appId) ?? UUID().uuidString.lowercased()
        let autoLogin = copyInt(Keys.isAutoLogin, domain: appId) != 0
        let standaloneAuto = copyInt(Keys.standaloneAutoLogin, domain: appId) != 0
        return GameSessionSnapshot(
            accessToken: token,
            provider: provider,
            memberJSON: member,
            udid: udid,
            isAutoLogin: autoLogin,
            standaloneAutoLogin: standaloneAuto
        )
    }

    public static func writeGameSession(
        _ session: GameSessionSnapshot,
        domain: String = gameBundleId,
        libraryRoot: URL = GameLibrary().root
    ) throws {
        guard !isGameRunning() else {
            throw LauncherError("游戏正在运行中，无法切换或写入游戏登录状态。请先退出游戏。")
        }
        let lock = try lockGameOperation(root: libraryRoot)
        defer { try? lock.close() }
        guard !isGameRunning() else {
            throw LauncherError("游戏已打开，请先退出游戏后再操作。")
        }
        let appId = domain as CFString
        for host in [kCFPreferencesAnyHost, kCFPreferencesCurrentHost] {
            CFPreferencesSetValue(Keys.accessToken as CFString, session.accessToken as CFString, appId, kCFPreferencesCurrentUser, host)
            CFPreferencesSetValue(Keys.authProvider as CFString, session.provider as CFString, appId, kCFPreferencesCurrentUser, host)
            CFPreferencesSetValue(Keys.authMember as CFString, session.memberJSON as CFString, appId, kCFPreferencesCurrentUser, host)
            CFPreferencesSetValue(Keys.udid as CFString, session.udid as CFString, appId, kCFPreferencesCurrentUser, host)
            CFPreferencesSetValue(Keys.isAutoLogin as CFString, NSNumber(value: session.isAutoLogin ? 1 : 0), appId, kCFPreferencesCurrentUser, host)
            CFPreferencesSetValue(Keys.standaloneAutoLogin as CFString, NSNumber(value: session.standaloneAutoLogin ? 1 : 0), appId, kCFPreferencesCurrentUser, host)
            guard CFPreferencesSynchronize(appId, kCFPreferencesCurrentUser, host) else {
                throw LauncherError("未能同步登录状态到游戏偏好域（\(domain)）。")
            }
        }
    }

    public static func clearGameSession(
        domain: String = gameBundleId,
        libraryRoot: URL = GameLibrary().root
    ) throws {
        guard !isGameRunning() else {
            throw LauncherError("游戏正在运行中，请先退出游戏后再清除游戏登录状态。")
        }
        let lock = try lockGameOperation(root: libraryRoot)
        defer { try? lock.close() }
        let appId = domain as CFString
        let keys = [
            Keys.accessToken,
            Keys.authProvider,
            Keys.authMember,
            Keys.isAutoLogin,
            Keys.standaloneAutoLogin
        ] as [CFString]
        for host in [kCFPreferencesAnyHost, kCFPreferencesCurrentHost] {
            CFPreferencesSetMultiple(nil, keys as CFArray, appId, kCFPreferencesCurrentUser, host)
            _ = CFPreferencesSynchronize(appId, kCFPreferencesCurrentUser, host)
        }
    }

    public static func findInstalledGameURL() -> URL? {
        let fm = FileManager.default
        if let launcherDefaults = UserDefaults(suiteName: "local.bd2.starter"),
           let savedURL = launcherDefaults.url(forKey: "nativeGameLocation"),
           fm.fileExists(atPath: savedURL.path) {
            return savedURL
        }
        let bundleSibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("BD2Game.app", isDirectory: true)
        let candidates = [
            bundleSibling,
            URL(fileURLWithPath: "/Applications/BD2Game.app", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/BD2Game.app", isDirectory: true),
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("dist/BD2Game.app", isDirectory: true)
        ]
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("Contents/Info.plist").path) }
    }

    public static func findAppURL(named appName: String) -> URL? {
        let fm = FileManager.default
        let bundleSibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("\(appName).app", isDirectory: true)
        let candidates = [
            bundleSibling,
            URL(fileURLWithPath: "/Applications/\(appName).app", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(appName).app", isDirectory: true),
            URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true).appendingPathComponent("dist/\(appName).app", isDirectory: true)
        ]
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("Contents/Info.plist").path) }
    }

    private static func lockGameOperation(root: URL) throws -> FileHandle {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fd = open(root.appendingPathComponent(".game-operation.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LauncherError("无法锁定游戏资料目录。") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw LauncherError("另一个启动器或工具正在操作游戏资料，请稍后重试。")
        }
        return handle
    }

    private static func copyString(_ key: String, domain: CFString) -> String? {
        CFPreferencesCopyAppValue(key as CFString, domain) as? String
    }

    private static func copyInt(_ key: String, domain: CFString) -> Int {
        (CFPreferencesCopyAppValue(key as CFString, domain) as? NSNumber)?.intValue ?? 0
    }
}
