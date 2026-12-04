import BD2Core
import CommonCrypto
import Foundation

public enum BD2Crypto {
    public static func aes256CBCEncrypt(plainString: String, keyString: String) throws -> String {
        let keyData = Data(keyString.utf8)
        let plainData = Data(plainString.utf8)
        let encrypted = try crypt(data: plainData, key: keyData, operation: CCOperation(kCCEncrypt))
        return encrypted.base64EncodedString()
    }

    public static func aes256CBCDecrypt(cipherBase64: String, keyString: String) throws -> String {
        guard let cipherData = Data(base64Encoded: cipherBase64) else {
            throw LauncherError("游戏服返回的数据不是有效的 Base64 密文。")
        }
        let keyData = Data(keyString.utf8)
        let plainData = try crypt(data: cipherData, key: keyData, operation: CCOperation(kCCDecrypt))
        guard let text = String(data: plainData, encoding: .utf8) else {
            throw LauncherError("游戏服响应解密后不是有效的 UTF-8 文本。")
        }
        return text
    }

    public static func extractFixKey(fromGameApp gameURL: URL) throws -> String {
        let assemblyURL = gameURL.appendingPathComponent("Contents/Resources/Data/Managed/Assembly-CSharp.dll")
        guard FileManager.default.isReadableFile(atPath: assemblyURL.path) else {
            throw LauncherError("找不到游戏程序集 Assembly-CSharp.dll，请先安装或选择 BD2Game.app。")
        }
        let data = try Data(contentsOf: assemblyURL, options: .mappedIfSafe)
        return try extractFixKey(fromAssemblyData: data)
    }

    public static func extractFixKey(fromAssemblyData data: Data) throws -> String {
        let startAnchor = Data("NetworkManager::Success - ".utf16LEBytes)
        let endAnchor = Data("NetworkManager::SendPacket - ".utf16LEBytes)
        var searchRange = data.startIndex..<data.endIndex
        while let found = data.range(of: startAnchor, options: [], in: searchRange) {
            let windowEnd = min(data.endIndex, found.lowerBound + 512)
            let windowRange = found.upperBound..<windowEnd
            if let endFound = data.range(of: endAnchor, options: [], in: windowRange) {
                let slice = data.subdata(in: found.upperBound..<endFound.lowerBound)
                if let key = firstAlnumUTF16LEString(in: slice, exactLength: 32) {
                    return key
                }
            }
            searchRange = found.upperBound..<data.endIndex
        }
        throw LauncherError("未能从 Assembly-CSharp.dll 提取通信加密密钥。")
    }

    private static func firstAlnumUTF16LEString(in data: Data, exactLength: Int) -> String? {
        let byteLen = exactLength * 2
        guard data.count >= byteLen else { return nil }
        let bytes = [UInt8](data)
        var i = 0
        while i + byteLen <= bytes.count {
            var matched = true
            for c in 0..<exactLength {
                let lo = bytes[i + c * 2]
                let hi = bytes[i + c * 2 + 1]
                let isAlnum = (48...57).contains(lo) || (65...90).contains(lo) || (97...122).contains(lo)
                if hi != 0 || !isAlnum {
                    matched = false
                    break
                }
            }
            if matched {
                let slice = Data(bytes[i..<(i + byteLen)])
                return String(data: slice, encoding: .utf16LittleEndian)
            }
            i += 1
        }
        return nil
    }

    private static func crypt(data: Data, key: Data, operation: CCOperation) throws -> Data {
        guard key.count == kCCKeySizeAES256 else {
            throw LauncherError("AES-256 密钥长度无效（\(key.count) 字节）。")
        }
        let iv = [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        var outLength = 0
        var outData = Data(count: data.count + kCCBlockSizeAES128)
        let outCapacity = outData.count
        let status = outData.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { dataPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        key.count,
                        iv,
                        dataPtr.baseAddress,
                        data.count,
                        outPtr.baseAddress,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw LauncherError("AES 加解密失败（状态码 \(status)）。")
        }
        outData.removeSubrange(outLength..<outData.count)
        return outData
    }
}

private extension String {
    var utf16LEBytes: [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(utf16.count * 2)
        for unit in utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8((unit >> 8) & 0xff))
        }
        return bytes
    }
}
