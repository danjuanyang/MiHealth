import Foundation
import CryptoKit

struct EncryptedMiRequest: Equatable {
    let nonce: String
    let data: String
    let rc4Hash: String
    let signature: String
    let signedNonce: String
}

enum MiCrypto {
    // MARK: - 哈希

    static func sha1(_ data: Data) -> Data {
        Data(Insecure.SHA1.hash(data: data))
    }

    static func sha1(_ string: String) -> Data {
        sha1(Data(string.utf8))
    }

    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    static func sha256(_ string: String) -> Data {
        sha256(Data(string.utf8))
    }

    static func md5(_ data: Data) -> Data {
        Data(Insecure.MD5.hash(data: data))
    }

    static func md5(_ string: String) -> Data {
        md5(Data(string.utf8))
    }

    static func md5HexUpper(_ string: String) -> String {
        bytesToHex(md5(string)).uppercased()
    }

    // MARK: - 编码

    static func bytesToHex(_ data: Data) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for b in data {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func base64(_ data: Data) -> String {
        data.base64EncodedString()
    }

    /// 与 crypto.ts 的 base64ToBytes 行为对齐：忽略空白；非法输入返回 nil。
    static func base64Decode(_ s: String) -> Data? {
        let cleaned = s.filter { !$0.isWhitespace }
        if cleaned.isEmpty { return Data() }
        return Data(base64Encoded: cleaned)
    }

    // MARK: - 随机

    static func randomBytes(_ count: Int) -> Data {
        guard count > 0 else { return Data() }
        // Apple 平台上的 SystemRandomNumberGenerator 是密码学安全随机源。
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8]()
        bytes.reserveCapacity(count)
        for _ in 0..<count {
            bytes.append(UInt8.random(in: 0...255, using: &generator))
        }
        return Data(bytes)
    }

    /// 8 随机字节 + 大端 UInt32(nowSec / 60)，Base64。
    static func generateNonce(nowSec: Int = Int(Date().timeIntervalSince1970)) -> String {
        var buf = Data()
        buf.append(randomBytes(8))
        let minutes = UInt32(truncatingIfNeeded: nowSec / 60)
        buf.append(UInt8((minutes >> 24) & 0xff))
        buf.append(UInt8((minutes >> 16) & 0xff))
        buf.append(UInt8((minutes >> 8) & 0xff))
        buf.append(UInt8(minutes & 0xff))
        return base64(buf)
    }

    /// Base64(SHA256(base64Decode(ssecurity) + base64Decode(nonce)))。
    static func computeSignedNonce(ssecurityBase64: String, nonceBase64: String) -> String {
        let ssec = base64Decode(ssecurityBase64) ?? Data()
        let nonce = base64Decode(nonceBase64) ?? Data()
        return base64(sha256(ssec + nonce))
    }

    // MARK: - RC4（小米变体：跳过前 1024 字节密钥流）

    static func rc4Transform(signedNonceBase64: String, payload: Data) -> Data {
        let key = [UInt8](base64Decode(signedNonceBase64) ?? Data())
        precondition(!key.isEmpty, "MiCrypto: RC4 key must not be empty")

        var s = [UInt8](repeating: 0, count: 256)
        for idx in 0..<256 { s[idx] = UInt8(idx) }
        var j = 0
        for idx in 0..<256 {
            j = (j + Int(s[idx]) + Int(key[idx % key.count])) & 0xff
            s.swapAt(idx, j)
        }

        var i = 0
        var jj = 0
        func nextKeystreamByteCount(_ count: Int) {
            for _ in 0..<count {
                i = (i + 1) & 0xff
                jj = (jj + Int(s[i])) & 0xff
                s.swapAt(i, jj)
            }
        }
        // Xiaomi 协议跳过前 1024 字节密钥流。
        nextKeystreamByteCount(1024)

        let input = [UInt8](payload)
        var out = [UInt8](repeating: 0, count: input.count)
        for n in 0..<input.count {
            i = (i + 1) & 0xff
            jj = (jj + Int(s[i])) & 0xff
            s.swapAt(i, jj)
            let k = s[(Int(s[i]) + Int(s[jj])) & 0xff]
            out[n] = input[n] ^ k
        }
        return Data(out)
    }

    // MARK: - 请求构造 / 响应解密 / 签名

    static func buildEncryptedRequest(path: String, ssecurity: String, plaintext: String, nonceOverride: String? = nil) -> EncryptedMiRequest {
        let nonce = nonceOverride ?? generateNonce()
        let signedNonce = computeSignedNonce(ssecurityBase64: ssecurity, nonceBase64: nonce)

        let preHashInput = "POST&\(path)&data=\(plaintext)&\(signedNonce)"
        let rc4HashPlain = base64(sha1(preHashInput))
        let rc4Hash = base64(rc4Transform(signedNonceBase64: signedNonce, payload: Data(rc4HashPlain.utf8)))

        let data = base64(rc4Transform(signedNonceBase64: signedNonce, payload: Data(plaintext.utf8)))

        let sigInput = "POST&\(path)&data=\(data)&rc4_hash__=\(rc4Hash)&\(signedNonce)"
        let signature = base64(sha1(sigInput))

        return EncryptedMiRequest(nonce: nonce, data: data, rc4Hash: rc4Hash, signature: signature, signedNonce: signedNonce)
    }

    static func decryptMiResponse(signedNonce: String, responseBase64: String) -> Data {
        let cleaned = responseBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        let ciphertext = base64Decode(cleaned) ?? Data()
        return rc4Transform(signedNonceBase64: signedNonce, payload: ciphertext)
    }

    /// UTF-8 解码，非法字节替换为 U+FFFD（与 TextDecoder 默认行为一致）。
    static func decryptMiResponseText(signedNonce: String, responseBase64: String) -> String {
        String(decoding: decryptMiResponse(signedNonce: signedNonce, responseBase64: responseBase64), as: UTF8.self)
    }

    /// base64(SHA-1("nonce=" + nonce + "&" + ssecurity))。
    static func computeClientSign(nonce: String, ssecurity: String) -> String {
        base64(sha1("nonce=\(nonce)&\(ssecurity)"))
    }

    /// "wb_" + 12 个随机字节的十六进制（共 27 个字符）。
    static func generateDeviceId() -> String {
        "wb_" + bytesToHex(randomBytes(12))
    }
}
