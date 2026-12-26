import Foundation
import SwiftUI

/// Coordinates login, sync, local storage and Swift analytics for the SwiftUI views.
@MainActor
final class AppState: ObservableObject {
    @Published var isLoggedIn = false
    @Published var loginChallenge: PendingLoginChallenge?
    @Published var otpSent = false
    @Published var sendOtpCaptchaBase64: String?
    @Published var errorMessage: String?
    @Published var isBusy = false
    @Published var lastSyncAt: String?
    @Published var report: DailyReport?

    var profile: UserProfile {
        get {
            let d = UserDefaults.standard
            var p = UserProfile()
            if d.object(forKey: "profile.age") != nil { p.age = d.integer(forKey: "profile.age") }
            if let sex = d.string(forKey: "profile.sex") { p.sex = sex }
            if d.object(forKey: "profile.heightCm") != nil { p.heightCm = d.double(forKey: "profile.heightCm") }
            if d.object(forKey: "profile.weightKg") != nil { p.weightKg = d.double(forKey: "profile.weightKg") }
            if d.object(forKey: "profile.customMaxHr") != nil { p.customMaxHr = d.integer(forKey: "profile.customMaxHr") }
            if d.object(forKey: "profile.baseSleepNeedMin") != nil { p.baseSleepNeedMin = d.integer(forKey: "profile.baseSleepNeedMin") }
            return p
        }
        set {
            let d = UserDefaults.standard
            d.set(newValue.age, forKey: "profile.age")
            d.set(newValue.sex, forKey: "profile.sex")
            d.set(newValue.heightCm, forKey: "profile.heightCm")
            d.set(newValue.weightKg, forKey: "profile.weightKg")
            d.set(newValue.customMaxHr, forKey: "profile.customMaxHr")
            d.set(newValue.baseSleepNeedMin, forKey: "profile.baseSleepNeedMin")
            recomputeReport()
        }
    }

    init() {
        isLoggedIn = KeychainStore.loadCredentials() != nil
        lastSyncAt = MetricsRepo.shared.getKv("last_sync_at")
        if isLoggedIn { recomputeReport() }
    }

    private func persistCredentials(_ creds: MiCredentials) {
        KeychainStore.saveCredentials(creds)
        // Stable device fingerprint: loginWithPassword generates a random wb_ deviceId
        // when none is supplied. Persist it so subsequent attempts do not look like
        // a brand-new device each time (which triggers Xiaomi risk control code 20024).
        KeychainStore.set(creds.deviceId, for: "device_id")
    }

    // MARK: Login (exact original miband-pulse flow via JS bundle)

    func login(account: String, password: String,
               captchaChallengeId: String? = nil, captchaCode: String? = nil) async {
        isBusy = true; errorMessage = nil; sendOtpCaptchaBase64 = nil
        defer { isBusy = false }
        do {
            var args: [String: Any] = [
                "account": account,
                "password": password,
                "deviceId": KeychainStore.get("device_id") as Any
            ]
            if let cid = captchaChallengeId, let code = captchaCode {
                args["captcha"] = ["challengeId": cid, "code": code]
            }
            let outcome = try await MiProtocolBridge.shared.call("login", args: args, as: LoginOutcome.self)
            switch outcome {
            case .success(let creds):
                persistCredentials(creds)
                loginChallenge = nil
                otpSent = false
                isLoggedIn = true
                await sync()
            case .challenge(let challenge):
                loginChallenge = challenge
                // loginWithPassword auto-sends OTP when notificationUrl is present.
                // Show the OTP input immediately; never trigger a duplicate send.
                otpSent = challenge.type == "otp" && challenge.otpSendNeedsCaptcha != true
            }
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func sendOtp(code: String? = nil, channel: String? = nil) async {
        guard let challenge = loginChallenge else { return }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do {
            var args: [String: Any] = ["challengeId": challenge.challengeId, "allowChannelFallback": true]
            if let code = code, !code.isEmpty { args["captchaCode"] = code }
            if let channel = channel { args["channel"] = channel }
            let result = try await MiProtocolBridge.shared.call("sendOtp", args: args, as: SendOtpResult.self)
            otpSent = result.sent
            sendOtpCaptchaBase64 = result.captchaImageBase64
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func verifyOtp(_ code: String) async {
        guard let challenge = loginChallenge else { return }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do {
            let creds = try await MiProtocolBridge.shared.call(
                "verifyOtp", args: ["challengeId": challenge.challengeId, "code": code],
                as: MiCredentials.self
            )
            persistCredentials(creds)
            loginChallenge = nil
            otpSent = false
            sendOtpCaptchaBase64 = nil
            isLoggedIn = true
            await sync()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    func logout() {
        // Keep the stable device fingerprint: it identifies THIS device, not the account.
        // Wiping it on logout makes every re-login look like a brand-new device, which
        // tightens Xiaomi risk control (observed as 非法请求 on auto-send OTP).
        KeychainStore.delete("mi_credentials")
        isLoggedIn = false
        loginChallenge = nil
        otpSent = false
        sendOtpCaptchaBase64 = nil
        report = nil
    }

    /// Clears only the device fingerprint for recovering from Xiaomi risk control (20024).
    func resetDeviceFingerprint() {
        KeychainStore.delete("device_id")
        logout()
    }

    // MARK: Sync

    func sync() async {
        guard var creds = KeychainStore.loadCredentials() else { return }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do {
            // Exactly the original mobile app orchestration (mobileSync.ts:455):
            // pull with current creds → on 401 auto-refresh via passToken → retry →
            // on zero records discoverRegion → retry. NO proactive refreshSession here:
            // it rotates the serviceToken server-side and, if the new token capture
            // fails, leaves us pulling with a dead token (observed as HTTP 401).
            var args: [String: Any] = [
                "credentials": credsJSON(creds),
                "days": 60,
                "timeZone": TimeZone.current.identifier
            ]
            if let since = MetricsRepo.shared.getKv("last_sync_at").flatMap({ Double($0) }), since > 0 {
                args["sinceSec"] = since
            }
            let outcome = try await MiProtocolBridge.shared.call("pull", args: args, as: PullOutcome.self)
            if outcome.credentialsUpdated {
                creds = outcome.credentials
                persistCredentials(creds)
            }
            let batch = outcome.batch
            if let failed = batch.failedStreams, !failed.isEmpty {
                errorMessage = "部分数据流同步失败：" + failed.map { $0.name }.joined(separator: "、")
            }
            await MainActor.run { MetricsRepo.shared.ingest(batch, timeZone: TimeZone.current.identifier) }
            MetricsRepo.shared.setKv("last_sync_at", String(Int(Date().timeIntervalSince1970)))
            lastSyncAt = MetricsRepo.shared.getKv("last_sync_at")
            recomputeReport()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    private func credsJSON(_ creds: MiCredentials) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(creds))) as? [String: Any] ?? [:]
    }

    func recomputeReport() {
        guard isLoggedIn else { return }
        let profile = self.profile
        Task.detached(priority: .utility) {
            let r = DailyReportBuilder.build(profile: profile)
            await MainActor.run { self.report = r }
        }
    }
}
