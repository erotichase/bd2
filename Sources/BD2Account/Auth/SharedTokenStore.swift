import BD2Core
import Darwin
import Foundation

public struct SavedAccount: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public var accessToken: String
    public var provider: String
    public var memberJSON: String
    public var udid: String
    public var ownerIndex: Int64?
    public var nickname: String?
    public var titleId: Int?
    public var lastLoginAt: Date
    public var lastSyncAt: Date?

    public init(
        id: String,
        accessToken: String,
        provider: String,
        memberJSON: String,
        udid: String,
        ownerIndex: Int64? = nil,
        nickname: String? = nil,
        titleId: Int? = nil,
        lastLoginAt: Date = Date(),
        lastSyncAt: Date? = nil
    ) {
        self.id = id
        self.accessToken = accessToken
        self.provider = provider
        self.memberJSON = memberJSON
        self.udid = udid
        self.ownerIndex = ownerIndex
        self.nickname = nickname
        self.titleId = titleId
        self.lastLoginAt = lastLoginAt
        self.lastSyncAt = lastSyncAt
    }

    public var displayName: String {
        if let nickname, !nickname.isEmpty { return nickname }
        return "账号 \(id)"
    }

    public var providerLabel: String {
        switch provider.uppercased() {
        case "EMAIL": return "邮箱登录"
        case "WEB": return "网页授权"
        case "FIREBASE": return "第三方授权"
        default: return provider
        }
    }
}

public struct AccountVault: Codable, Sendable, Equatable {
    public var activeAccountId: String?
    public var accounts: [SavedAccount]

    public init(activeAccountId: String? = nil, accounts: [SavedAccount] = []) {
        self.activeAccountId = activeAccountId
        self.accounts = accounts
    }

    public var activeAccount: SavedAccount? {
        guard let activeAccountId else { return nil }
        return accounts.first { $0.id == activeAccountId }
    }
}

public final class SharedTokenStore: Sendable {
    public let root: URL
    private let gameDomain: String

    public init(
        root: URL = GameLibrary().root,
        gameDomain: String = GamePreferenceBridge.gameBundleId
    ) {
        self.root = root
        self.gameDomain = gameDomain
    }

    private var vaultURL: URL { root.appendingPathComponent("accounts.vault.json") }
    private var lockURL: URL { root.appendingPathComponent(".account-store.lock") }

    public func load() throws -> AccountVault {
        try withLock { try loadUnlocked() }
    }

    /// 若游戏偏好域已有有效的 `neon_access_token`，将其导入或同步为当前活动账号（不触发重新登录）。
    @discardableResult
    public func importFromGameIfNeeded() throws -> SavedAccount? {
        guard let gameSession = GamePreferenceBridge.readGameSession(domain: gameDomain) else {
            return try load().activeAccount
        }
        return try withLock {
            var vault = try loadUnlocked()
            let memberId = NeonAuthClient.extractMemberId(
                from: gameSession.memberJSON,
                fallbackToken: gameSession.accessToken
            )
            if let idx = vault.accounts.firstIndex(where: { $0.id == memberId }) {
                var existing = vault.accounts[idx]
                if existing.accessToken != gameSession.accessToken
                    || existing.provider != gameSession.provider
                    || existing.memberJSON != gameSession.memberJSON {
                    existing.accessToken = gameSession.accessToken
                    existing.provider = gameSession.provider
                    existing.memberJSON = gameSession.memberJSON
                    existing.udid = gameSession.udid
                    existing.lastLoginAt = Date()
                    vault.accounts[idx] = existing
                }
                vault.activeAccountId = existing.id
                try saveUnlocked(vault)
                return existing
            }
            let imported = SavedAccount(
                id: memberId,
                accessToken: gameSession.accessToken,
                provider: gameSession.provider,
                memberJSON: gameSession.memberJSON,
                udid: gameSession.udid,
                lastLoginAt: Date()
            )
            vault.accounts.append(imported)
            vault.activeAccountId = imported.id
            try saveUnlocked(vault)
            return imported
        }
    }

    public func saveAndActivate(_ session: NeonLoginSession, syncToGame: Bool) throws -> SavedAccount {
        if syncToGame {
            try GamePreferenceBridge.writeGameSession(
                GameSessionSnapshot(
                    accessToken: session.accessToken,
                    provider: session.provider,
                    memberJSON: session.memberJSON,
                    udid: session.udid
                ),
                domain: gameDomain,
                libraryRoot: root
            )
        }
        return try withLock {
            var vault = try loadUnlocked()
            let account: SavedAccount
            if let idx = vault.accounts.firstIndex(where: { $0.id == session.memberId }) {
                var updated = vault.accounts[idx]
                updated.accessToken = session.accessToken
                updated.provider = session.provider
                updated.memberJSON = session.memberJSON
                updated.udid = session.udid
                updated.lastLoginAt = Date()
                vault.accounts[idx] = updated
                account = updated
            } else {
                account = SavedAccount(
                    id: session.memberId,
                    accessToken: session.accessToken,
                    provider: session.provider,
                    memberJSON: session.memberJSON,
                    udid: session.udid,
                    lastLoginAt: Date()
                )
                vault.accounts.append(account)
            }
            vault.activeAccountId = account.id
            try saveUnlocked(vault)
            return account
        }
    }

    @discardableResult
    public func switchActiveAccount(id: String, syncToGame: Bool) throws -> SavedAccount {
        let target: SavedAccount = try withLock {
            var vault = try loadUnlocked()
            guard let found = vault.accounts.first(where: { $0.id == id }) else {
                throw LauncherError("找不到指定的已保存账号。")
            }
            vault.activeAccountId = found.id
            try saveUnlocked(vault)
            return found
        }
        if syncToGame {
            try GamePreferenceBridge.writeGameSession(
                GameSessionSnapshot(
                    accessToken: target.accessToken,
                    provider: target.provider,
                    memberJSON: target.memberJSON,
                    udid: target.udid
                ),
                domain: gameDomain,
                libraryRoot: root
            )
        }
        return target
    }

    public func ensureGameSyncedWithActiveAccount() throws {
        guard let active = try load().activeAccount else { return }
        if let current = GamePreferenceBridge.readGameSession(domain: gameDomain),
           current.accessToken == active.accessToken,
           current.isAutoLogin,
           current.standaloneAutoLogin {
            return
        }
        try GamePreferenceBridge.writeGameSession(
            GameSessionSnapshot(
                accessToken: active.accessToken,
                provider: active.provider,
                memberJSON: active.memberJSON,
                udid: active.udid
            ),
            domain: gameDomain,
            libraryRoot: root
        )
    }

    public func updateAccountProfile(
        id: String,
        ownerIndex: Int64,
        nickname: String,
        titleId: Int?,
        syncedAt: Date
    ) throws {
        try withLock {
            var vault = try loadUnlocked()
            guard let idx = vault.accounts.firstIndex(where: { $0.id == id }) else { return }
            vault.accounts[idx].ownerIndex = ownerIndex
            vault.accounts[idx].nickname = nickname
            vault.accounts[idx].titleId = titleId
            vault.accounts[idx].lastSyncAt = syncedAt
            try saveUnlocked(vault)
        }
    }

    public func signOutActiveAccount(removeFromVault: Bool, clearGame: Bool) throws {
        if clearGame {
            try GamePreferenceBridge.clearGameSession(domain: gameDomain, libraryRoot: root)
        }
        try withLock {
            var vault = try loadUnlocked()
            if removeFromVault, let activeId = vault.activeAccountId {
                vault.accounts.removeAll { $0.id == activeId }
            }
            vault.activeAccountId = nil
            try saveUnlocked(vault)
        }
    }

    // MARK: - Private

    private func loadUnlocked() throws -> AccountVault {
        guard FileManager.default.fileExists(atPath: vaultURL.path) else {
            return AccountVault()
        }
        let data = try Data(contentsOf: vaultURL)
        return try JSONDecoder().decode(AccountVault.self, from: data)
    }

    private func saveUnlocked(_ vault: AccountVault) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(vault)
        let tempURL = root.appendingPathComponent(".accounts.vault.\(UUID().uuidString).tmp")
        try data.write(to: tempURL)
        _ = chmod(tempURL.path, 0o600)
        guard rename(tempURL.path, vaultURL.path) == 0 else {
            try? fm.removeItem(at: tempURL)
            throw LauncherError("保存共享凭证库失败（系统错误 \(errno)）。")
        }
        _ = chmod(vaultURL.path, 0o600)
    }

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LauncherError("无法创建凭证库锁文件。") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw LauncherError("锁定凭证库失败。") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
