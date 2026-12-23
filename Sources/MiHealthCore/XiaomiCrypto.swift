import Foundation
import CryptoKit
import Security

/// 与原项目 `packages/core/src/miclient/crypto.ts` 逐字节对应的小米登录/请求加密原语。
/// 用系统 CryptoKit 替代纯 JS 哈希实现；RC4 跳过前 1024 字节密钥流的小米变体按原逻辑实现。
public enum XiaomiCrypto {
    public static func utf8Bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    public static func utf8Text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    public static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func bytes(fromHex hexText: String) throws -> [UInt8] {
        guard hexText.count % 2 == 0 else { throw CryptoError.invalidHex }
        var out: [UInt8] = []
        out.reserveCapacity(hexText.count / 2)
        var idx = hexText.startIndex
        while idx < hexText.endIndex {
            let next = hexText.index(idx, offsetBy: 2)
            guard let byte = UInt8(hexText[idx..<next], radix: 16) else { throw CryptoError.invalidHex }
            out.append(byte)
            idx = next
        }
        return out
    }

    public static func base64(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString()
    }

    public static func bytes(fromBase64 text: String) throws -> [UInt8] {
        let cleaned = text.filter { !$0.isWhitespace }
        if cleaned.isEmpty { return [] }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
        guard cleaned.allSatisfy({ allowed.contains($0) }),
              let data = Data(base64Encoded: cleaned, options: []) else {
            throw CryptoError.invalidBase64
        }
        return Array(data)
    }

    public static func sha1(_ input: String) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: Data(input.utf8)))
    }

    public static func sha1(_ input: [UInt8]) -> [UInt8] {
        Array(Insecure.SHA1.hash(data: Data(input)))
    }

    public static func sha256(_ input: [UInt8]) -> [UInt8] {
        Array(SHA256.hash(data: Data(input)))
    }

    public static func md5(_ input: String) -> [UInt8] {
        Array(Insecure.MD5.hash(data: Data(input.utf8)))
    }

    public static func md5HexUpper(_ input: String) -> String {
        hex(md5(input)).uppercased()
    }

    public static func randomBytes(_ length: Int) throws -> [UInt8] {
        guard length > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &buffer)
        guard status == errSecSuccess else { throw CryptoError.randomFailed(status) }
        return buffer
    }

    /// 小米变体 RC4：初始化后先丢弃 1024 字节密钥流。
    public struct SkippedRC4 {
        private var s = [UInt8](repeating: 0, count: 256)
        private var i: UInt8 = 0
        private var j: UInt8 = 0

        public init(key: [UInt8]) throws {
            guard !key.isEmpty else { throw CryptoError.emptyRC4Key }
            for idx in 0..<256 { s[idx] = UInt8(idx) }
            var j: UInt8 = 0
            for idx in 0..<256 {
                j = j &+ s[idx] &+ key[idx % key.count]
                s.swapAt(idx, Int(j))
            }
            skip(1024)
        }

        private mutating func skip(_ count: Int) {
            for _ in 0..<count {
                i = i &+ 1
                j = j &+ s[Int(i)]
                s.swapAt(Int(i), Int(j))
            }
        }

        public mutating func process(_ input: [UInt8]) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: input.count)
            for n in 0..<input.count {
                i = i &+ 1
                j = j &+ s[Int(i)]
                s.swapAt(Int(i), Int(j))
                let k = s[Int(s[Int(i)] &+ s[Int(j)])]
                out[n] = input[n] ^ k
            }
            return out
        }
    }

    public struct EncryptedMiRequest: Codable, Sendable, Equatable {
        public var nonce: String
        public var data: String
        public var rc4Hash: String
        public var signature: String
        public var signedNonce: String
    }

    /// 12 字节 nonce：8 字节随机 + 4 字节大端分钟数。
    public static func generateNonce(nowSec: Int = Int(Date().timeIntervalSince1970)) throws -> String {
        var buf = try randomBytes(12)
        let minutes = UInt32(truncatingIfNeeded: nowSec / 60)
        buf[8] = UInt8((minutes >> 24) & 0xff)
        buf[9] = UInt8((minutes >> 16) & 0xff)
        buf[10] = UInt8((minutes >> 8) & 0xff)
        buf[11] = UInt8(minutes & 0xff)
        return base64(buf)
    }

    public static func computeSignedNonce(ssecurityBase64: String, nonceBase64: String) throws -> String {
        let ssec = try bytes(fromBase64: ssecurityBase64)
        let nonce = try bytes(fromBase64: nonceBase64)
        return base64(sha256(ssec + nonce))
    }

    public static func rc4Transform(signedNonceBase64: String, payload: [UInt8]) throws -> [UInt8] {
        let key = try bytes(fromBase64: signedNonceBase64)
        var cipher = try SkippedRC4(key: key)
        return cipher.process(payload)
    }

    public static func buildEncryptedRequest(
        path: String,
        ssecurity: String,
        plaintext: String,
        nonceOverride: String? = nil
    ) throws -> EncryptedMiRequest {
        let nonce = try nonceOverride ?? generateNonce()
        let signedNonce = try computeSignedNonce(ssecurityBase64: ssecurity, nonceBase64: nonce)

        let preHashInput = "POST&\(path)&data=\(plaintext)&\(signedNonce)"
        let rc4HashPlain = base64(sha1(preHashInput))
        let rc4Hash = base64(try rc4Transform(signedNonceBase64: signedNonce, payload: utf8Bytes(rc4HashPlain)))
        let data = base64(try rc4Transform(signedNonceBase64: signedNonce, payload: utf8Bytes(plaintext)))

        let sigInput = "POST&\(path)&data=\(data)&rc4_hash__=\(rc4Hash)&\(signedNonce)"
        let signature = base64(sha1(sigInput))
        return EncryptedMiRequest(
            nonce: nonce,
            data: data,
            rc4Hash: rc4Hash,
            signature: signature,
            signedNonce: signedNonce
        )
    }

    public static func decryptMiResponse(signedNonce: String, responseBase64: String) throws -> [UInt8] {
        let ciphertext = try bytes(fromBase64: responseBase64.trimmingCharacters(in: .whitespacesAndNewlines))
        return try rc4Transform(signedNonceBase64: signedNonce, payload: ciphertext)
    }

    public static func decryptMiResponseText(signedNonce: String, responseBase64: String) throws -> String {
        utf8Text(try decryptMiResponse(signedNonce: signedNonce, responseBase64: responseBase64))
    }

    /// 小米 Passport STS `clientSign`：base64(SHA1("nonce=" + nonce + "&" + ssecurity))。
    public static func computeClientSign(nonce: String, ssecurity: String) -> String {
        base64(sha1("nonce=\(nonce)&\(ssecurity)"))
    }

    public static func generateDeviceId() throws -> String {
        "wb_" + hex(try randomBytes(12))
    }
}

public enum CryptoError: Error, CustomStringConvertible {
    case invalidHex
    case invalidBase64
    case emptyRC4Key
    case randomFailed(OSStatus)

    public var description: String {
        switch self {
        case .invalidHex: return "Invalid hex string"
        case .invalidBase64: return "Invalid Base64 string"
        case .emptyRC4Key: return "RC4 key must not be empty"
        case .randomFailed(let status): return "SecRandomCopyBytes failed: \(status)"
        }
    }
}
