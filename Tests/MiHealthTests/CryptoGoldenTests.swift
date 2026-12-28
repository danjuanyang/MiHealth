import Foundation
import XCTest
@testable import MiHealth

final class CryptoGoldenTests: XCTestCase {
    func test_hashes() throws {
        let j = try Golden.load("crypto")
        for h in Golden.array(j, "hashes") {
            let input = Golden.str(h, "input")
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.sha1(input)), Golden.str(h, "sha1"))
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.sha256(input)), Golden.str(h, "sha256"))
            XCTAssertEqual(MiCrypto.bytesToHex(MiCrypto.md5(input)), Golden.str(h, "md5"))
        }
        XCTAssertEqual(MiCrypto.md5HexUpper("admin"), Golden.str(j, "md5Admin"))
    }

    func test_rc4() throws {
        let j = try Golden.load("crypto")
        let rc4 = try XCTUnwrap(j["rc4"] as? [String: Any])
        let keyB64 = Golden.str(rc4, "keyB64")
        let inputB64 = Golden.str(rc4, "inputB64")
        let outputB64 = Golden.str(rc4, "outputB64")
        let input = try XCTUnwrap(MiCrypto.base64Decode(inputB64))
        XCTAssertEqual(input, Data((0..<100).map { UInt8($0) }))
        let output = MiCrypto.rc4Transform(signedNonceBase64: keyB64, payload: input)
        XCTAssertEqual(MiCrypto.base64(output), outputB64)
    }

    func test_request_and_decrypt() throws {
        let j = try Golden.load("crypto")
        let ssecurity = Golden.str(j, "ssecurity")
        let nonce = Golden.str(j, "nonce")
        let path = Golden.str(j, "path")
        let plaintext = Golden.str(j, "plaintext")
        let req = try XCTUnwrap(j["request"] as? [String: Any])

        let built = MiCrypto.buildEncryptedRequest(path: path, ssecurity: ssecurity, plaintext: plaintext, nonceOverride: nonce)
        XCTAssertEqual(built.nonce, Golden.str(req, "nonce"))
        XCTAssertEqual(built.data, Golden.str(req, "data"))
        XCTAssertEqual(built.rc4Hash, Golden.str(req, "rc4Hash"))
        XCTAssertEqual(built.signature, Golden.str(req, "signature"))
        XCTAssertEqual(built.signedNonce, Golden.str(req, "signedNonce"))
        XCTAssertEqual(built.nonce, nonce)

        let decryptInput = Golden.str(j, "decryptInput")
        let decryptOutput = Golden.str(j, "decryptOutput")
        XCTAssertEqual(
            MiCrypto.decryptMiResponseText(signedNonce: Golden.str(req, "signedNonce"), responseBase64: decryptInput),
            decryptOutput
        )
        XCTAssertEqual(MiCrypto.computeClientSign(nonce: "1700000000", ssecurity: ssecurity), Golden.str(j, "clientSign"))
    }

    func test_deviceId_format() {
        let id = MiCrypto.generateDeviceId()
        XCTAssertTrue(id.hasPrefix("wb_"))
        XCTAssertEqual(id.count, 27)
        let hexDigits = CharacterSet(charactersIn: "0123456789abcdef")
        XCTAssertNil(id.dropFirst(3).unicodeScalars.first { !hexDigits.contains($0) })
    }

    func test_generateNonce_format() throws {
        let nonce = MiCrypto.generateNonce(nowSec: 1700000000)
        let decoded = try XCTUnwrap(MiCrypto.base64Decode(nonce))
        XCTAssertEqual(decoded.count, 12)
        let minutes = UInt32(1700000000 / 60)
        let expectedTail = Data([UInt8((minutes >> 24) & 0xff), UInt8((minutes >> 16) & 0xff), UInt8((minutes >> 8) & 0xff), UInt8(minutes & 0xff)])
        let bytes = [UInt8](decoded)
        XCTAssertEqual(Data(bytes[decoded.count - 4..<decoded.count]), expectedTail)
        XCTAssertEqual(MiCrypto.base64(decoded), nonce)
    }
}
