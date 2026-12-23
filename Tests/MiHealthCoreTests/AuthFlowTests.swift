import XCTest
@testable import MiHealthCore

/// M2 登录流程一致性测试（流程部分）：用同一份脚本化路由表驱动原项目 TS 与 Swift 实现，
/// 比对「请求序列 + 结果」，覆盖密码登录、图形验证码、短信/邮箱 OTP、多级兜底与安全拦截。
final class AuthFlowTests: XCTestCase {
    private func credentialsOutcome(_ creds: MiCredentials) -> MiJSON {
        MiJSON.object([
            "kind": .string("credentials"),
            "value": MiJSON.object([
                "userId": .string(creds.userId),
                "ssecurity": .string(creds.ssecurity),
                "serviceToken": .string(creds.serviceToken),
                "passToken": .string(creds.passToken),
                "deviceId": .string(creds.deviceId),
                "region": .string(creds.region),
                "cUserId": .string(creds.cUserId ?? ""),
            ]),
        ])
    }

    private func challengeOutcome(_ challenge: PendingLoginChallenge) -> MiJSON {
        var value: [String: MiJSON] = [
            "type": .string(challenge.type.rawValue),
            "challengeId": .string(challenge.challengeId),
            "message": .string(challenge.message),
        ]
        if let channel = challenge.channel { value["channel"] = .string(channel.rawValue) }
        if let channels = challenge.availableChannels {
            value["availableChannels"] = .array(channels.map { .string($0.rawValue) })
        }
        if let masked = challenge.maskedTarget { value["maskedTarget"] = .string(masked) }
        if let url = challenge.notificationUrl { value["notificationUrl"] = .string(url) }
        if let image = challenge.captchaImageBase64 { value["captchaImageBase64"] = .string(image) }
        if let needs = challenge.otpSendNeedsCaptcha { value["otpSendNeedsCaptcha"] = .bool(needs) }
        return MiJSON.object([
            "kind": .string("challenge"),
            "value": MiJSON.object(value),
        ])
    }

    private func sendOtpOutcome(_ result: SendOtpResult) -> MiJSON {
        var value: [String: MiJSON] = [
            "channel": .string(result.channel.rawValue),
            "availableChannels": .array(result.availableChannels.map { .string($0.rawValue) }),
            "maskedTarget": .string(result.maskedTarget),
            "sent": .bool(result.sent),
        ]
        if let image = result.captchaImageBase64 { value["captchaImageBase64"] = .string(image) }
        if let needs = result.otpSendNeedsCaptcha { value["otpSendNeedsCaptcha"] = .bool(needs) }
        if let message = result.message { value["message"] = .string(message) }
        return MiJSON.object([
            "kind": .string("sendOtp"),
            "value": MiJSON.object(value),
        ])
    }

    private func errorOutcome(_ error: Error) -> MiJSON {
        let name = error is MiAuthExpiredError ? "MiAuthExpiredError" : "Error"
        return MiJSON.object([
            "kind": .string("error"),
            "name": .string(name),
            "message": .string(authErrorMessage(error)),
        ])
    }

    func testLoginFlowsParity() async throws {
        let vectors = try AuthTestSupport.loadAuthVectors()
        guard let flows = vectors["flows"]?.arrayValue else {
            throw AuthError.message("auth_vectors.json missing flows")
        }
        XCTAssertFalse(flows.isEmpty)

        for flow in flows {
            let name = flow["name"]?.stringValue ?? "?"
            let routes = try (flow["routes"]?.arrayValue ?? []).map { try ScriptedRoute.decode($0) }
            let transport = ScriptedTransport(routes: routes)
            let store = InMemoryAuthChallengeStore()
            let scope = AuthSessionScopeOptions(store: store)

            var challenges: [Int: PendingLoginChallenge] = [:]
            var outcomes: [MiJSON] = []

            for step in flow["steps"]?.arrayValue ?? [] {
                let op = step["op"]?.stringValue ?? ""
                switch op {
                case "login":
                    var captcha: PasswordCaptchaAnswer?
                    if let from = step["captchaFrom"]?.intValue, let pending = challenges[from] {
                        captcha = PasswordCaptchaAnswer(
                            challengeId: pending.challengeId,
                            code: step["captchaCode"]?.stringValue ?? ""
                        )
                    }
                    do {
                        let result = try await loginWithPassword(
                            step["email"]?.stringValue ?? "",
                            step["password"]?.stringValue ?? "",
                            step["deviceId"]?.stringValue,
                            captcha,
                            transport,
                            scope
                        )
                        switch result {
                        case .success(let creds):
                            outcomes.append(credentialsOutcome(creds))
                        case .challenge(let challenge):
                            challenges[outcomes.count] = challenge
                            outcomes.append(challengeOutcome(challenge))
                        }
                    } catch {
                        outcomes.append(errorOutcome(error))
                    }

                case "sendOtp":
                    guard let from = step["challengeFrom"]?.intValue, let pending = challenges[from] else {
                        throw AuthError.message("flow \(name): missing challenge for sendOtp")
                    }
                    do {
                        let result = try await sendEmailOtp(
                            pending.challengeId,
                            transport,
                            SendOtpOptions(
                                channel: step["channel"]?.stringValue.flatMap { OtpChannel(rawValue: $0) },
                                captchaCode: step["captchaCode"]?.stringValue,
                                allowChannelFallback: step["allowChannelFallback"]?.boolValue ?? false,
                                store: store
                            )
                        )
                        outcomes.append(sendOtpOutcome(result))
                    } catch {
                        outcomes.append(errorOutcome(error))
                    }

                case "verifyOtp":
                    guard let from = step["challengeFrom"]?.intValue, let pending = challenges[from] else {
                        throw AuthError.message("flow \(name): missing challenge for verifyOtp")
                    }
                    do {
                        let creds = try await verifyEmailOtp(
                            pending.challengeId,
                            step["code"]?.stringValue ?? "",
                            transport,
                            scope
                        )
                        outcomes.append(credentialsOutcome(creds))
                    } catch {
                        outcomes.append(errorOutcome(error))
                    }

                case "refresh":
                    let raw = step["credentials"]
                    let creds = MiCredentials(
                        userId: raw?["userId"]?.stringValue ?? "",
                        ssecurity: raw?["ssecurity"]?.stringValue ?? "",
                        serviceToken: raw?["serviceToken"]?.stringValue ?? "",
                        passToken: raw?["passToken"]?.stringValue ?? "",
                        deviceId: raw?["deviceId"]?.stringValue ?? "",
                        region: raw?["region"]?.stringValue ?? ""
                    )
                    do {
                        let refreshed = try await refreshSession(creds, transport)
                        outcomes.append(credentialsOutcome(refreshed))
                    } catch {
                        outcomes.append(errorOutcome(error))
                    }

                default:
                    throw AuthError.message("flow \(name): unknown op \(op)")
                }
            }

            let actual = MiJSON.object([
                "requests": .array(transport.requests()),
                "outcomes": .array(outcomes),
            ])
            let expected = flow["expected"] ?? .null
            let actualText = AuthTestSupport.jsonText(actual)
            let expectedText = AuthTestSupport.jsonText(expected)
            if actualText != expectedText {
                XCTFail(
                    "flow \(name) mismatch\n--- expected ---\n\(expectedText)\n--- actual ---\n\(actualText)"
                )
            }
        }
    }
}
