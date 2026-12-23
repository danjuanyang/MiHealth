import XCTest
@testable import MiHealthCore

final class XiaomiCryptoTests: XCTestCase {
    private struct Vectors: Decodable {
        struct EncryptedRequest: Decodable, Equatable {
            var nonce: String
            var data: String
            var rc4Hash: String
            var signature: String
            var signedNonce: String
        }
        struct SignedNonce: Decodable {
            var ssecurity: String
            var nonce: String
            var expected: String
        }
        struct BuildRequest: Decodable {
            var path: String
            var ssecurity: String
            var plaintext: String
            var nonce: String
            var data: String
            var rc4Hash: String
            var signature: String
            var signedNonce: String
        }
        struct DecryptResponse: Decodable {
            var signedNonce: String
            var responseBase64: String
            var expectedText: String
        }
        struct ClientSign: Decodable {
            var nonce: String
            var ssecurity: String
            var expected: String
        }
        struct Base64Case: Decodable {
            var raw: String
            var encoded: String
        }
        struct RC4Case: Decodable {
            var keyBase64: String
            var inputHex: String
            var outputHex: String
        }
        var sha1: [String: String]
        var sha256: [String: String]
        var md5: [String: String]
        var md5HexUpper: [String: String]
        var base64: Base64Case
        var skippedRC4: RC4Case
        var signedNonce: SignedNonce
        var buildEncryptedRequest: BuildRequest
        var decryptMiResponse: DecryptResponse
        var computeClientSign: ClientSign
    }

    private func loadVectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/crypto_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Vectors.self, from: data)
    }

    func testHashParityWithOriginalTypeScript() throws {
        let v = try loadVectors()
        for (input, expected) in v.sha1 {
            XCTAssertEqual(XiaomiCrypto.hex(XiaomiCrypto.sha1(input)), expected, "sha1: \(input)")
        }
        for (input, expected) in v.sha256 {
            XCTAssertEqual(XiaomiCrypto.hex(XiaomiCrypto.sha256(XiaomiCrypto.utf8Bytes(input))), expected, "sha256: \(input)")
        }
        for (input, expected) in v.md5 {
            XCTAssertEqual(XiaomiCrypto.hex(XiaomiCrypto.md5(input)), expected, "md5: \(input)")
        }
        for (input, expected) in v.md5HexUpper {
            XCTAssertEqual(XiaomiCrypto.md5HexUpper(input), expected)
        }
    }

    func testBase64Parity() throws {
        let v = try loadVectors()
        XCTAssertEqual(XiaomiCrypto.base64(XiaomiCrypto.utf8Bytes(v.base64.raw)), v.base64.encoded)
        XCTAssertEqual(XiaomiCrypto.utf8Text(try XiaomiCrypto.bytes(fromBase64: v.base64.encoded)), v.base64.raw)
        XCTAssertThrowsError(try XiaomiCrypto.bytes(fromBase64: "!!!"))
        XCTAssertEqual(try XiaomiCrypto.bytes(fromHex: v.skippedRC4.inputHex).count, v.base64.raw.utf8.count)
    }

    func testSkippedRC4Parity() throws {
        let v = try loadVectors()
        let input = try XiaomiCrypto.bytes(fromHex: v.skippedRC4.inputHex)
        let output = try XiaomiCrypto.rc4Transform(signedNonceBase64: v.skippedRC4.keyBase64, payload: input)
        XCTAssertEqual(XiaomiCrypto.hex(output), v.skippedRC4.outputHex)
    }

    func testSignedNonceAndEncryptedRequestParity() throws {
        let v = try loadVectors()
        let signed = try XiaomiCrypto.computeSignedNonce(
            ssecurityBase64: v.signedNonce.ssecurity,
            nonceBase64: v.signedNonce.nonce
        )
        XCTAssertEqual(signed, v.signedNonce.expected)

        let req = try XiaomiCrypto.buildEncryptedRequest(
            path: v.buildEncryptedRequest.path,
            ssecurity: v.buildEncryptedRequest.ssecurity,
            plaintext: v.buildEncryptedRequest.plaintext,
            nonceOverride: v.buildEncryptedRequest.nonce
        )
        let expected = Vectors.EncryptedRequest(
            nonce: v.buildEncryptedRequest.nonce,
            data: v.buildEncryptedRequest.data,
            rc4Hash: v.buildEncryptedRequest.rc4Hash,
            signature: v.buildEncryptedRequest.signature,
            signedNonce: v.buildEncryptedRequest.signedNonce
        )
        XCTAssertEqual(req, expected)
    }

    func testDecryptResponseAndClientSignParity() throws {
        let v = try loadVectors()
        let text = try XiaomiCrypto.decryptMiResponseText(
            signedNonce: v.decryptMiResponse.signedNonce,
            responseBase64: v.decryptMiResponse.responseBase64
        )
        XCTAssertEqual(text, v.decryptMiResponse.expectedText)
        XCTAssertEqual(
            XiaomiCrypto.computeClientSign(nonce: v.computeClientSign.nonce, ssecurity: v.computeClientSign.ssecurity),
            v.computeClientSign.expected
        )
    }

    func testNonceAndDeviceIdFormat() throws {
        let nonce = try XiaomiCrypto.generateNonce()
        XCTAssertEqual(try XiaomiCrypto.bytes(fromBase64: nonce).count, 12)
        let deviceId = try XiaomiCrypto.generateDeviceId()
        XCTAssertTrue(deviceId.hasPrefix("wb_"))
        XCTAssertEqual(deviceId.count, 3 + 24)
    }
}
