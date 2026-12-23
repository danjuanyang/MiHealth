import XCTest
@testable import MiHealthCore

/// M2 登录流程一致性测试（纯函数部分）：与原项目 TypeScript 实现导出的黄金向量逐项比对。
final class AuthParityTests: XCTestCase {
    private func vectors() throws -> MiJSON {
        try AuthTestSupport.loadAuthVectors()
    }

    private func pure(_ name: String) throws -> MiJSON {
        guard let section = try vectors()["pure"]?[name] else {
            throw AuthError.message("missing pure.\(name)")
        }
        return section
    }

    private func items(_ section: MiJSON, _ key: String) throws -> [MiJSON] {
        guard let list = section[key]?.arrayValue else {
            throw AuthError.message("missing \(key)")
        }
        return list
    }

    private func assertJSONEqual(
        _ actual: MiJSON,
        _ expected: MiJSON,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            actual.jsonString(),
            expected.jsonString(),
            label,
            file: file,
            line: line
        )
    }

    // MARK: - constants

    func testConstantsParity() throws {
        let section = try pure("constants")

        for item in try items(section, "stripXiaomiJsonPrefix") {
            let input = item["input"]?.stringValue ?? ""
            let actual = AuthConstants.stripXiaomiJsonPrefix(input)
            assertJSONEqual(.string(actual), item["expected"] ?? .null, "stripXiaomiJsonPrefix(\(input))")
        }

        for item in try items(section, "extractRawNonce") {
            let input = item["input"]?.stringValue ?? ""
            let actual = AuthConstants.extractRawNonce(input)
            assertJSONEqual(.string(actual), item["expected"] ?? .null, "extractRawNonce(\(input))")
        }

        for item in try items(section, "absAccountUrl") {
            let input = item["input"]?.stringValue ?? ""
            let actual = AuthConstants.absAccountUrl(input)
            assertJSONEqual(.string(actual), item["expected"] ?? .null, "absAccountUrl(\(input))")
        }

        for item in try items(section, "normalizeCookieDomain") {
            let input = item["input"]?.stringValue ?? ""
            let actual = AuthConstants.normalizeCookieDomain(input)
            assertJSONEqual(.string(actual), item["expected"] ?? .null, "normalizeCookieDomain(\(input))")
        }

        for item in try items(section, "isValidTokenValue") {
            let input = item["input"]?.stringValue ?? ""
            let actual = AuthConstants.isValidTokenValue(input)
            assertJSONEqual(.bool(actual), item["expected"] ?? .null, "isValidTokenValue(\(input))")
        }

        for item in try items(section, "parsePassportJson") {
            let name = item["name"]?.stringValue ?? ""
            let status = item["status"]?.intValue ?? 200
            let text = item["text"]?.stringValue ?? ""
            let res = MiHttpResponse(status: status, ok: (200..<300).contains(status), headers: [:], setCookies: [], text: text)
            do {
                let parsed = try AuthConstants.parsePassportJson(res, "ctx")
                XCTAssertEqual(item["ok"]?.boolValue, true, "parsePassportJson(\(name)) should throw")
                assertJSONEqual(parsed, item["expected"] ?? .null, "parsePassportJson(\(name))")
            } catch let error as AuthError {
                XCTAssertEqual(item["ok"]?.boolValue, false, "parsePassportJson(\(name)) should succeed")
                assertJSONEqual(.string(error.message), item["expected"] ?? .null, "parsePassportJson(\(name)) error")
            }
        }

        let literals = section["literals"]
        XCTAssertEqual(literals?["DEFAULT_SID"]?.stringValue, AuthConstants.defaultSid)
        XCTAssertEqual(literals?["DEFAULT_STS_CALLBACK"]?.stringValue, AuthConstants.defaultStsCallback)
        XCTAssertEqual(literals?["ACCOUNT_DOMAIN"]?.stringValue, AuthConstants.accountDomain)
        XCTAssertEqual(literals?["DEFAULT_PASSPORT_UA"]?.stringValue, AuthConstants.defaultPassportUserAgent)
    }

    // MARK: - cookieJar

    func testCookieJarParity() throws {
        let section = try pure("cookieJar")
        guard let scenarios = section.arrayValue else {
            throw AuthError.message("cookieJar must be a list")
        }
        for scenario in scenarios {
            let name = scenario["name"]?.stringValue ?? ""
            guard let ops = scenario["ops"]?.arrayValue,
                  let expectedResults = scenario["expected"]?.arrayValue else {
                throw AuthError.message("cookieJar scenario \(name) malformed")
            }
            let jar = SimpleCookieJar()
            for (index, op) in ops.enumerated() {
                let kind = op["op"]?.stringValue ?? ""
                var actual: MiJSON = .null
                switch kind {
                case "set":
                    jar.set(
                        op["name"]?.stringValue ?? "",
                        op["value"]?.stringValue ?? "",
                        op["domain"]?.stringValue ?? ".xiaomi.com",
                        op["hostOnly"]?.boolValue ?? false
                    )
                case "setOverride":
                    jar.setOverride(
                        op["name"]?.stringValue ?? "",
                        op["value"]?.stringValue ?? "",
                        op["domain"]?.stringValue ?? ".xiaomi.com"
                    )
                case "delete":
                    jar.delete(
                        op["name"]?.stringValue ?? "",
                        op["domain"]?.stringValue,
                        op["hostOnly"]?.boolValue
                    )
                case "ingest":
                    let cookies = op["setCookies"]?.arrayValue?.map { $0.jsString() } ?? []
                    jar.ingestSetCookies(cookies, op["requestHost"]?.stringValue ?? "")
                case "headerForHost":
                    actual = .string(jar.headerForHost(op["host"]?.stringValue ?? ""))
                case "find":
                    let cookieName = op["name"]?.stringValue ?? ""
                    let filter: ((String) -> Bool)?
                    if let suffix = op["domainEndsWith"]?.stringValue {
                        filter = { $0.hasSuffix(suffix) }
                    } else if let equals = op["domainEquals"]?.stringValue {
                        filter = { $0 == equals }
                    } else {
                        filter = nil
                    }
                    actual = jar.find(cookieName, domainFilter: filter).map { MiJSON.string($0) } ?? .null
                case "findServiceToken":
                    let sid = op["sid"]?.stringValue ?? AuthConstants.defaultSid
                    actual = jar.findServiceToken(sid).map { MiJSON.string($0) } ?? .null
                case "dump":
                    actual = .array(jar.allEntries().map { entry in
                        MiJSON.object([
                            "name": .string(entry.name),
                            "value": .string(entry.value),
                            "domain": .string(entry.domain),
                            "hostOnly": .bool(entry.hostOnly),
                        ])
                    })
                default:
                    throw AuthError.message("unknown cookie op \(kind)")
                }
                let expected = expectedResults[index]["result"] ?? .null
                assertJSONEqual(actual, expected, "cookieJar(\(name)).\(kind)#\(index)")
            }
        }
    }

    func testExtractHeaderOrCookieParity() throws {
        let section = try pure("extractHeaderOrCookie")
        guard let cases = section.arrayValue else {
            throw AuthError.message("extractHeaderOrCookie must be a list")
        }
        for item in cases {
            let name = item["name"]?.stringValue ?? ""
            let jar = SimpleCookieJar()
            for cookie in item["cookies"]?.arrayValue ?? [] {
                jar.set(cookie["name"]?.stringValue ?? "", cookie["value"]?.stringValue ?? "", ".xiaomi.com")
            }
            var headers: [String: String] = [:]
            if case .object(let pairs)? = item["headers"] {
                for (key, value) in pairs { headers[key.lowercased()] = value.jsString() }
            }
            let res = MiHttpResponse(status: 200, ok: true, headers: headers, setCookies: [], text: "")
            let actual = extractHeaderOrCookie(res, jar, "passToken")
            assertJSONEqual(.string(actual), item["expected"] ?? .null, "extractHeaderOrCookie(\(name))")
        }
    }

    // MARK: - sts

    func testStsParity() throws {
        let section = try pure("sts")

        for item in try items(section, "extractRegionFromUrl") {
            let url = item["url"]?.stringValue ?? ""
            let actual = extractRegionFromUrl(url)
            assertJSONEqual(
                actual.map { MiJSON.string($0) } ?? .null,
                item["expected"] ?? .null,
                "extractRegionFromUrl(\(url))"
            )
        }

        for item in try items(section, "isAllowedXiaomiHost") {
            let url = item["url"]?.stringValue ?? ""
            assertJSONEqual(
                .bool(isAllowedXiaomiHost(url)),
                item["expected"] ?? .null,
                "isAllowedXiaomiHost(\(url))"
            )
        }

        for item in try items(section, "parseExtensionPragmaSsecurity") {
            let name = item["name"]?.stringValue ?? ""
            var headers: [String: String] = [:]
            if let raw = item["raw"]?.stringValue {
                headers["extension-pragma"] = raw
            }
            let res = MiHttpResponse(status: 200, ok: true, headers: headers, setCookies: [], text: "")
            assertJSONEqual(
                .string(parseExtensionPragmaSsecurity(res)),
                item["expected"] ?? .null,
                "parseExtensionPragmaSsecurity(\(name))"
            )
        }
    }

    // MARK: - otp

    func testOtpPureParity() throws {
        let section = try pure("otp")

        for item in try items(section, "flagToChannel") {
            let flag: OtpFlag = (item["flag"]?.intValue ?? 4) == 4 ? .phone : .email
            assertJSONEqual(
                .string(flagToChannel(flag).rawValue),
                item["expected"] ?? .null,
                "flagToChannel(\(flag.rawValue))"
            )
        }

        for item in try items(section, "channelToFlag") {
            let channel = OtpChannel(rawValue: item["channel"]?.stringValue ?? "email") ?? .email
            assertJSONEqual(
                .number(Double(channelToFlag(channel).rawValue)),
                item["expected"] ?? .null,
                "channelToFlag(\(channel.rawValue))"
            )
        }

        for item in try items(section, "flagApiSuffix") {
            let flag: OtpFlag = (item["flag"]?.intValue ?? 4) == 4 ? .phone : .email
            assertJSONEqual(
                .string(flagApiSuffix(flag)),
                item["expected"] ?? .null,
                "flagApiSuffix(\(flag.rawValue))"
            )
        }

        for item in try items(section, "looksLikePhoneIdentifier") {
            let id = item["id"]?.stringValue ?? ""
            assertJSONEqual(
                .bool(looksLikePhoneIdentifier(id)),
                item["expected"] ?? .null,
                "looksLikePhoneIdentifier(\(id))"
            )
        }

        for item in try items(section, "parseSupportedOtpFlags") {
            let name = item["name"]?.stringValue ?? ""
            let list = item["list"]
            let flags = parseSupportedOtpFlags(
                list,
                item["notificationUrl"]?.stringValue ?? "",
                item["loginIdentifier"]?.stringValue ?? ""
            )
            assertJSONEqual(
                .array(flags.map { .number(Double($0.rawValue)) }),
                item["expected"] ?? .null,
                "parseSupportedOtpFlags(\(name))"
            )
        }

        for item in try items(section, "buildVerifyPageUrl") {
            let url = item["notificationUrl"]?.stringValue ?? ""
            let flag: OtpFlag = (item["flag"]?.intValue ?? 4) == 4 ? .phone : .email
            assertJSONEqual(
                .string(buildVerifyPageUrl(url, flag)),
                item["expected"] ?? .null,
                "buildVerifyPageUrl(\(url), \(flag.rawValue))"
            )
        }

        for item in try items(section, "isSecuritySetupInterstitialUrl") {
            let url = item["url"]?.stringValue ?? ""
            assertJSONEqual(
                .bool(isSecuritySetupInterstitialUrl(url)),
                item["expected"] ?? .null,
                "isSecuritySetupInterstitialUrl(\(url))"
            )
        }

        for key in ["formatOtpSentMessage", "formatOtpCaptchaMessage"] {
            for item in try items(section, key) {
                let channel = OtpChannel(rawValue: item["channel"]?.stringValue ?? "email") ?? .email
                let masked = item["maskedTarget"]?.stringValue ?? ""
                let actual = key == "formatOtpSentMessage"
                    ? formatOtpSentMessage(channel, masked)
                    : formatOtpCaptchaMessage(channel, masked)
                assertJSONEqual(.string(actual), item["expected"] ?? .null, "\(key)(\(channel.rawValue))")
            }
        }

        for item in try items(section, "formatVerifyOtpError") {
            let name = item["name"]?.stringValue ?? ""
            let code = item["code"]?.doubleValue ?? -1
            let obj = item["obj"] ?? MiJSON.null
            assertJSONEqual(
                .string(formatVerifyOtpError(code, obj)),
                item["expected"] ?? .null,
                "formatVerifyOtpError(\(name))"
            )
        }
    }

    // MARK: - challengeStore

    func testChallengeStoreParity() throws {
        let section = try pure("challengeStore")
        guard let scenarios = section.arrayValue else {
            throw AuthError.message("challengeStore must be a list")
        }
        for scenario in scenarios {
            let name = scenario["name"]?.stringValue ?? ""
            let options = scenario["options"]
            let store = InMemoryAuthChallengeStore(
                maxEntries: options?["maxEntries"]?.intValue ?? InMemoryAuthChallengeStore.defaultMaxPendingSessions,
                maxPerOwner: options?["maxPerOwner"]?.intValue ?? InMemoryAuthChallengeStore.defaultMaxPerOwner,
                ttlMs: Int64(options?["ttlMs"]?.intValue ?? Int(InMemoryAuthChallengeStore.defaultTtlMs))
            )
            let base = AuthHooks.nowMs()
            guard let ops = scenario["ops"]?.arrayValue,
                  let expectedResults = scenario["expected"]?.arrayValue else {
                throw AuthError.message("challengeStore scenario \(name) malformed")
            }

            for (index, op) in ops.enumerated() {
                let kind = op["op"]?.stringValue ?? ""
                var actual: MiJSON = .null
                switch kind {
                case "set":
                    let session = PendingSession(
                        jar: SimpleCookieJar(),
                        transport: URLSessionMiHttpTransport(),
                        email: "user@example.com",
                        passwordHash: "hash",
                        deviceId: "device",
                        meta: AuthMeta(sign: "", qs: "", callback: ""),
                        ownerId: op["ownerId"]?.stringValue,
                        createdAt: base + Int64(op["createdAtOffsetMs"]?.intValue ?? 0)
                    )
                    store.set(op["id"]?.stringValue ?? "", session: session)
                case "get":
                    if let session = store.get(op["id"]?.stringValue ?? "") {
                        actual = MiJSON.object([
                            "ownerId": session.ownerId.map { MiJSON.string($0) } ?? .null,
                        ])
                    } else {
                        actual = .null
                    }
                case "getOwner":
                    actual = store.getOwner(op["id"]?.stringValue ?? "").map { MiJSON.string($0) } ?? .null
                case "delete":
                    actual = .bool(store.delete(op["id"]?.stringValue ?? ""))
                case "deleteByOwner":
                    actual = .number(Double(store.deleteByOwner(op["ownerId"]?.stringValue ?? "")))
                case "prune":
                    store.prune(nowMs: base + Int64(op["nowOffsetMs"]?.intValue ?? 0))
                case "size":
                    actual = .number(Double(store.size))
                case "dump":
                    let ids = store.allIds()
                    let sessions = store.allSessions()
                    actual = .array(zip(ids, sessions).map { id, session in
                        MiJSON.object([
                            "id": .string(id),
                            "ownerId": session.ownerId.map { MiJSON.string($0) } ?? .null,
                        ])
                    })
                default:
                    throw AuthError.message("unknown store op \(kind)")
                }
                let expected = expectedResults[index]["result"] ?? .null
                assertJSONEqual(actual, expected, "challengeStore(\(name)).\(kind)#\(index)")
            }
        }
    }
}
