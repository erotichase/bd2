import BD2Core
import CommonCrypto
import Darwin
import Foundation

public enum GameDataCrypto {
    /// SHA1("common_v1").uppercased()
    public static let commonV1RelativePath = "Data/t/9F251C63BC72551C681EE75D328FA090D56E444B"

    private static let sqliteHeaderSalt = Data("SQLite format 3\0".utf8)
    private static let pageSize = 4096

    private struct CacheMeta: Codable {
        let sourcePath: String
        let sourceSize: UInt64
        let sourceMtime: TimeInterval
        let schemaVersion: Int
    }

    public static func defaultCacheDirectory(libraryRoot: URL = GameLibrary().root) -> URL {
        libraryRoot.appendingPathComponent("Cache", isDirectory: true)
    }

    public static func findCommonV1URL() -> URL? {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let candidate = appSupport
            .appendingPathComponent("local.bd2.game", isDirectory: true)
            .appendingPathComponent(commonV1RelativePath)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    public static func deriveKey(fromGameApp gameURL: URL, verifyingWithEncryptedDB dbURL: URL) throws -> Data {
        let dllURL = gameURL.appendingPathComponent("Contents/Resources/Data/Managed/Assembly-CSharp.dll")
        guard FileManager.default.fileExists(atPath: dllURL.path) else {
            throw LauncherError("未找到 Assembly-CSharp.dll，无法提取 GameData 解密参数。")
        }
        let dllData = try Data(contentsOf: dllURL, options: .mappedIfSafe)
        let anchor = utf16LEBytes("Database validation failed: ")
        guard let anchorRange = dllData.range(of: anchor) else {
            throw LauncherError("未在 Assembly-CSharp.dll 中定位到 GameData 密钥锚点。")
        }

        let handle = try FileHandle(forReadingFrom: dbURL)
        defer { try? handle.close() }
        let page0 = try handle.read(upToCount: pageSize) ?? Data()
        guard page0.count == pageSize else {
            throw LauncherError("GameData 数据库文件过小或已损坏。")
        }

        let scanStart = max(0, anchorRange.lowerBound - 256)
        let scanEnd = anchorRange.lowerBound
        let bytes = [UInt8](dllData[scanStart..<scanEnd])

        var idx = 0
        while idx < bytes.count {
            let lenByte = Int(bytes[idx])
            if lenByte >= 16 && lenByte <= 96 && (lenByte % 2 == 1) && idx + 1 + lenByte <= bytes.count {
                let slice = Array(bytes[(idx + 1)..<(idx + lenByte)])
                if isPrintableASCIIUTF16LE(slice),
                   let candidate = String(bytes: slice, encoding: .utf16LittleEndian) {
                    if let key = verifyCandidatePassphrase(candidate, encryptedPage0: page0) {
                        return key
                    }
                }
            }
            idx += 1
        }
        throw LauncherError("未能从客户端验证 GameData 数据库解密密钥。")
    }

    public static func ensureDecryptedCommonV1(
        gameURL: URL,
        sourceURL: URL,
        cacheDir: URL = defaultCacheDirectory()
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: cacheDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let cachedDB = cacheDir.appendingPathComponent("common_v1.decrypted.sqlite")
        let metaURL = cacheDir.appendingPathComponent("common_v1.meta.json")

        let attrs = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let srcSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let srcMtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0

        if FileManager.default.fileExists(atPath: cachedDB.path),
           let metaData = try? Data(contentsOf: metaURL),
           let meta = try? JSONDecoder().decode(CacheMeta.self, from: metaData),
           meta.sourcePath == sourceURL.path,
           meta.sourceSize == srcSize,
           abs(meta.sourceMtime - srcMtime) < 0.001,
           meta.schemaVersion == 1,
           hasValidSQLiteHeader(cachedDB) {
            return cachedDB
        }

        let key = try deriveKey(fromGameApp: gameURL, verifyingWithEncryptedDB: sourceURL)
        let tmpURL = cacheDir.appendingPathComponent("common_v1.\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        FileManager.default.createFile(
            atPath: tmpURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o600]
        )
        let reader = try FileHandle(forReadingFrom: sourceURL)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: tmpURL)
        defer { try? writer.close() }

        let batchPages = 256 // 1 MiB per read/decrypt batch
        let batchBytes = batchPages * pageSize
        var outBuf = [UInt8](repeating: 0, count: pageSize)
        var verifiedHeader = false

        while true {
            guard let chunk = try reader.read(upToCount: batchBytes), !chunk.isEmpty else {
                break
            }
            var decodedChunk = Data(capacity: chunk.count)
            try chunk.withUnsafeBytes { rawChunk in
                guard let base = rawChunk.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                var offset = 0
                while offset + pageSize <= chunk.count {
                    try decryptPage(base + offset, length: pageSize, key: key, out: &outBuf)
                    if !verifiedHeader {
                        guard Data(outBuf.prefix(16)) == sqliteHeaderSalt else {
                            throw LauncherError("common_v1 首页解密校验失败。")
                        }
                        verifiedHeader = true
                    }
                    decodedChunk.append(contentsOf: outBuf)
                    offset += pageSize
                }
                if offset < chunk.count {
                    let rem = chunk.count - offset
                    var tailOut = [UInt8](repeating: 0, count: rem)
                    try decryptPage(base + offset, length: rem, key: key, out: &tailOut)
                    decodedChunk.append(contentsOf: tailOut)
                }
            }
            try writer.write(contentsOf: decodedChunk)
        }
        try writer.synchronize()
        try writer.close()
        _ = chmod(tmpURL.path, 0o600)

        if FileManager.default.fileExists(atPath: cachedDB.path) {
            _ = try FileManager.default.replaceItemAt(cachedDB, withItemAt: tmpURL)
        } else {
            try FileManager.default.moveItem(at: tmpURL, to: cachedDB)
        }
        _ = chmod(cachedDB.path, 0o600)

        let meta = CacheMeta(sourcePath: sourceURL.path, sourceSize: srcSize, sourceMtime: srcMtime, schemaVersion: 1)
        let metaEncoded = try JSONEncoder().encode(meta)
        try metaEncoded.write(to: metaURL, options: .atomic)
        _ = chmod(metaURL.path, 0o600)
        return cachedDB
    }

    // MARK: - Crypto Internals

    private static func verifyCandidatePassphrase(_ passphrase: String, encryptedPage0: Data) -> Data? {
        let keyHex = sha1HexUpper(Data(passphrase.utf8))
        let keyStringBytes = Array(keyHex.utf8)
        let saltBytes = Array(sqliteHeaderSalt)
        var derivedKey = [UInt8](repeating: 0, count: 32)

        let pbkdfStatus = keyStringBytes.withUnsafeBytes { pwPtr in
            saltBytes.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                    keyStringBytes.count,
                    saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    2010,
                    &derivedKey,
                    derivedKey.count
                )
            }
        }
        guard pbkdfStatus == kCCSuccess else { return nil }

        let keyData = Data(derivedKey)
        var pageOut = [UInt8](repeating: 0, count: pageSize)
        let ok = encryptedPage0.withUnsafeBytes { rawPage in
            guard let ptr = rawPage.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            return (try? decryptPage(ptr, length: pageSize, key: keyData, out: &pageOut)) != nil
        }
        guard ok, Data(pageOut.prefix(16)) == sqliteHeaderSalt else {
            return nil
        }
        return keyData
    }

    private static func decryptPage(_ input: UnsafePointer<UInt8>, length: Int, key: Data, out: inout [UInt8]) throws {
        var moved = 0
        let status = key.withUnsafeBytes { keyPtr in
            sqliteHeaderSalt.withUnsafeBytes { ivPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(0),
                    keyPtr.baseAddress,
                    key.count,
                    ivPtr.baseAddress,
                    input,
                    length,
                    &out,
                    out.count,
                    &moved
                )
            }
        }
        guard status == kCCSuccess, moved == length else {
            throw LauncherError("GameData 页解密失败（status=\(status)）。")
        }
    }

    private static func hasValidSQLiteHeader(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url),
              let head = try? fh.read(upToCount: 16) else {
            try? FileHandle(forReadingFrom: url).close()
            return false
        }
        try? fh.close()
        return head == sqliteHeaderSalt
    }

    private static func sha1HexUpper(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { raw in
            _ = CC_SHA1(raw.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    private static func utf16LEBytes(_ s: String) -> Data {
        var out = Data(capacity: s.utf16.count * 2)
        for u in s.utf16 {
            out.append(UInt8(u & 0xff))
            out.append(UInt8(u >> 8))
        }
        return out
    }

    private static func isPrintableASCIIUTF16LE(_ slice: [UInt8]) -> Bool {
        guard slice.count >= 2 && slice.count % 2 == 0 else { return false }
        var i = 0
        while i < slice.count {
            if slice[i + 1] != 0 || slice[i] < 33 || slice[i] >= 127 {
                return false
            }
            i += 2
        }
        return true
    }
}
