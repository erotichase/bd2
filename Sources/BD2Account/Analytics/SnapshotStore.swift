import BD2Core
import Darwin
import Foundation

public final class SnapshotStore: Sendable {
    public let root: URL

    public init(root: URL = GameLibrary().root) {
        self.root = root
    }

    public func accountDirectory(ownerIndex: Int64) -> URL {
        root.appendingPathComponent("Snapshots/\(ownerIndex)", isDirectory: true)
    }

    public func saveSnapshot(_ snapshot: AccountSnapshot) throws {
        let dir = accountDirectory(ownerIndex: snapshot.profile.ownerIndex)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        let target = dir.appendingPathComponent("latest.json")
        try data.write(to: target, options: .atomic)
        _ = chmod(target.path, 0o600)
    }

    public func loadSnapshot(ownerIndex: Int64) throws -> AccountSnapshot? {
        let target = accountDirectory(ownerIndex: ownerIndex).appendingPathComponent("latest.json")
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        let data = try Data(contentsOf: target)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AccountSnapshot.self, from: data)
    }

    public func loadRedeemedCDKs(ownerIndex: Int64) throws -> [CouponRedeemResult] {
        let target = accountDirectory(ownerIndex: ownerIndex).appendingPathComponent("redeemed_cdks.json")
        guard FileManager.default.fileExists(atPath: target.path) else { return [] }
        let data = try Data(contentsOf: target)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([CouponRedeemResult].self, from: data)
    }

    public func appendRedeemedCDK(_ result: CouponRedeemResult, ownerIndex: Int64) throws -> [CouponRedeemResult] {
        let dir = accountDirectory(ownerIndex: ownerIndex)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var existing = (try? loadRedeemedCDKs(ownerIndex: ownerIndex)) ?? []
        existing.removeAll { $0.code.caseInsensitiveCompare(result.code) == .orderedSame }
        existing.insert(result, at: 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(existing)
        let target = dir.appendingPathComponent("redeemed_cdks.json")
        try data.write(to: target, options: .atomic)
        _ = chmod(target.path, 0o600)
        return existing
    }
}
