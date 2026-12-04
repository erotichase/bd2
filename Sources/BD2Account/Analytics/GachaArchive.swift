import BD2Core
import Darwin
import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class GachaArchive: Sendable {
    public let databaseURL: URL

    public init(databaseURL: URL) {
        self.databaseURL = databaseURL
    }

    public convenience init(ownerIndex: Int64, store: SnapshotStore = SnapshotStore()) {
        let dir = store.accountDirectory(ownerIndex: ownerIndex)
        self.init(databaseURL: dir.appendingPathComponent("gacha_history.sqlite"))
    }

    @discardableResult
    public func merge(_ logs: [GachaLogRecord]) throws -> Int {
        let db = try openDatabase()
        defer { sqlite3_close(db) }
        try createTableIfNeeded(db)

        let sql = """
        INSERT OR IGNORE INTO gacha_logs (
            log_time, gacha_group_id, gacha_id, buy_type, gacha_count,
            get_point, gacha_type, pickup_item_id, reward_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LauncherError("准备抽卡归档 SQL 失败：\(lastError(db))")
        }
        defer { sqlite3_finalize(stmt) }

        try exec(db, "BEGIN IMMEDIATE TRANSACTION;")
        var inserted = 0
        do {
            let encoder = JSONEncoder()
            for log in logs {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_int64(stmt, 1, log.logTime)
                sqlite3_bind_int(stmt, 2, Int32(log.gachaGroupId))
                sqlite3_bind_int(stmt, 3, Int32(log.gachaId))
                sqlite3_bind_int(stmt, 4, Int32(log.buyType))
                sqlite3_bind_int(stmt, 5, Int32(log.gachaCount))
                sqlite3_bind_int(stmt, 6, Int32(log.getPoint))
                sqlite3_bind_int(stmt, 7, Int32(log.gachaType))
                sqlite3_bind_int(stmt, 8, Int32(log.pickupItemId))
                let rewardJSON = String(data: try encoder.encode(log.rewards), encoding: .utf8) ?? "{}"
                sqlite3_bind_text(stmt, 9, rewardJSON, -1, sqliteTransient)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw LauncherError("写入抽卡记录失败：\(lastError(db))")
                }
                if sqlite3_changes(db) > 0 {
                    inserted += 1
                }
            }
            try exec(db, "COMMIT;")
        } catch {
            try? exec(db, "ROLLBACK;")
            throw error
        }
        return inserted
    }

    public func loadAll(limit: Int = 500) throws -> [GachaLogRecord] {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return [] }
        let db = try openDatabase()
        defer { sqlite3_close(db) }
        try createTableIfNeeded(db)

        let sql = """
        SELECT log_time, gacha_group_id, gacha_id, buy_type, gacha_count,
               get_point, gacha_type, pickup_item_id, reward_json
        FROM gacha_logs
        ORDER BY log_time DESC, gacha_id DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LauncherError("查询抽卡归档失败：\(lastError(db))")
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))

        let decoder = JSONDecoder()
        var rows: [GachaLogRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let logTime = sqlite3_column_int64(stmt, 0)
            let groupId = Int(sqlite3_column_int(stmt, 1))
            let gachaId = Int(sqlite3_column_int(stmt, 2))
            let buyType = Int(sqlite3_column_int(stmt, 3))
            let gachaCount = Int(sqlite3_column_int(stmt, 4))
            let getPoint = Int(sqlite3_column_int(stmt, 5))
            let gachaType = Int(sqlite3_column_int(stmt, 6))
            let pickupItemId = Int(sqlite3_column_int(stmt, 7))
            let rewardStr = sqlite3_column_text(stmt, 8).map { String(cString: $0) } ?? "{}"
            let reward = (try? decoder.decode(GachaRewardSummary.self, from: Data(rewardStr.utf8)))
                ?? GachaRewardSummary(itemIds: [], charIds: [], costumeIds: [], equipIds: [])
            rows.append(GachaLogRecord(
                gachaGroupId: groupId,
                gachaId: gachaId,
                buyType: buyType,
                gachaCount: gachaCount,
                getPoint: getPoint,
                gachaType: gachaType,
                pickupItemId: pickupItemId,
                rewards: reward,
                logTime: logTime
            ))
        }
        return rows
    }

    public func count() throws -> Int {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return 0 }
        let db = try openDatabase()
        defer { sqlite3_close(db) }
        try createTableIfNeeded(db)
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM gacha_logs;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return 0
        }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    // MARK: - SQLite Helpers

    private func openDatabase() throws -> OpaquePointer {
        let dir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "无法打开 SQLite"
            if let db { sqlite3_close(db) }
            throw LauncherError("打开抽卡数据库失败：\(msg)")
        }
        _ = chmod(databaseURL.path, 0o600)
        return db
    }

    private func createTableIfNeeded(_ db: OpaquePointer) throws {
        let ddl = """
        CREATE TABLE IF NOT EXISTS gacha_logs (
            log_time INTEGER NOT NULL,
            gacha_group_id INTEGER NOT NULL,
            gacha_id INTEGER NOT NULL,
            buy_type INTEGER NOT NULL,
            gacha_count INTEGER NOT NULL,
            get_point INTEGER NOT NULL,
            gacha_type INTEGER NOT NULL,
            pickup_item_id INTEGER NOT NULL,
            reward_json TEXT NOT NULL,
            PRIMARY KEY (log_time, gacha_group_id, gacha_id)
        );
        """
        try exec(db, ddl)
    }

    private func exec(_ db: OpaquePointer, _ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? lastError(db)
            sqlite3_free(errMsg)
            throw LauncherError("执行 SQL 失败：\(msg)")
        }
    }

    private func lastError(_ db: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(db))
    }
}
