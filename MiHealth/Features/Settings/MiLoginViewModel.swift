import Foundation
import Combine
import UIKit

/// 登录方式分段。
enum MiLoginMode: String, CaseIterable, Identifiable {
    case password
    case otp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .password: return "账号密码"
        case .otp: return "验证码登录"
        }
    }
}

/// 登录页 OTP 阶段。
enum MiLoginOtpStage: Equatable {
    /// 未进入 OTP 流程。
    case idle
    /// 密码登录返回 otp 挑战：会话已建立但尚未发送验证码。
    case passwordChallenge(maskedTarget: String)
    /// 验证码已发送：输入验证码后登录（可重新发送）。
    case codeEntry(maskedTarget: String)
    /// 发送验证码需要图形验证码：显示图片并由用户输入后重新发送。
    case captcha(imageBase64: String, maskedTarget: String)
}

/// 小米登录页视图模型：账号密码（含图形验证码 / OTP 挑战）与验证码登录（OTP）。
@MainActor
final class MiLoginViewModel: ObservableObject {
    @Published var mode: MiLoginMode = .password
    @Published var identifier: String = ""
    @Published var password: String = ""
    @Published var captchaCode: String = ""
    @Published var otpCode: String = ""
    @Published var loading: Bool = false
    @Published var errorMessage: String?
    @Published var infoMessage: String?
    @Published var didLogin: Bool = false
    /// 密码登录返回的图形验证码挑战（非 nil 时展示图片与验证码输入）。
    @Published var captchaChallenge: PendingLoginChallenge?
    /// 无密码验证码登录被小米要求图形验证码时的登录挑战（提交后需回传 challengeId）。
    @Published var pendingLoginCaptcha: PendingLoginChallenge?
    /// OTP 阶段状态。
    @Published var otpStage: MiLoginOtpStage = .idle

    /// 待完成登录会话存储（与 `PassportAuth` / `OtpFlow` 共享）。
    let challengeStore = AuthChallengeStore()

    // MARK: - 状态重置

    func resetForModeSwitch() {
        captchaChallenge = nil
        pendingLoginCaptcha = nil
        otpStage = .idle
        captchaCode = ""
        otpCode = ""
        errorMessage = nil
        infoMessage = nil
        didLogin = false
    }

    func identifierChanged() {
        if captchaChallenge != nil {
            captchaChallenge = nil
            captchaCode = ""
        }
        pendingLoginCaptcha = nil
        otpStage = .idle
        infoMessage = nil
    }

    func cancelCaptcha() {
        captchaChallenge = nil
        pendingLoginCaptcha = nil
        captchaCode = ""
        errorMessage = nil
        infoMessage = nil
    }

    // MARK: - 账号密码登录

    /// 提交账号密码（或图形验证码）。成功时设置 `didLogin = true`，由视图负责关闭。
    func submitPasswordLogin(container: AppContainer) async {
        guard !loading else { return }
        let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            errorMessage = "请输入邮箱或手机号"
            return
        }
        var captcha: (challengeId: String, code: String)? = nil
        if let challenge = captchaChallenge {
            let code = captchaCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else {
                errorMessage = "请输入图形验证码"
                return
            }
            captcha = (challengeId: challenge.challengeId, code: code)
        } else {
            guard !password.isEmpty else {
                errorMessage = "请输入密码"
                return
            }
        }

        loading = true
        errorMessage = nil
        infoMessage = nil
        defer { loading = false }

        do {
            let outcome = try await PassportAuth.loginWithPassword(
                email: id,
                password: password,
                existingDeviceId: container.credentials.getStableDeviceId(),
                captcha: captcha,
                transport: container.transport,
                store: challengeStore
            )
            switch outcome {
            case .success(let creds):
                try await completeLogin(creds, container: container)
            case .challenge(let challenge):
                handleChallenge(challenge, fallbackTarget: id)
            }
        } catch {
            errorMessage = SettingsViewModel.mapErrorMessage(for: error)
        }
    }

    private func handleChallenge(_ challenge: PendingLoginChallenge, fallbackTarget: String) {
        if challenge.type == "captcha" {
            captchaChallenge = challenge
            captchaCode = ""
            infoMessage = "小米要求图形验证码验证，请输入图片中的字符后重新提交。"
        } else if challenge.type == "otp" {
            captchaChallenge = nil
            let masked = nonEmpty(challenge.maskedTarget) ?? fallbackTarget
            if challenge.otpSendNeedsCaptcha == true || challenge.captchaImageBase64 != nil {
                otpStage = .captcha(
                    imageBase64: challenge.captchaImageBase64 ?? "",
                    maskedTarget: masked
                )
                captchaCode = ""
                infoMessage = "发送验证码需要图形验证码验证，请输入图片中的字符后重新发送。"
            } else if challenge.message.contains("Could not auto-send") {
                otpStage = .passwordChallenge(maskedTarget: masked)
                infoMessage = "验证码自动发送未成功，请点击「发送验证码」重试。"
            } else if challenge.message.lowercased().contains("required") {
                otpStage = .passwordChallenge(maskedTarget: masked)
                infoMessage = "小米要求验证码验证，请点击「发送验证码」发送至 \(masked)。"
            } else {
                otpStage = .codeEntry(maskedTarget: masked)
                otpCode = ""
                infoMessage = masked.isEmpty
                    ? "验证码已发送，请输入 6 位验证码。"
                    : "验证码已发送至 \(masked)，请输入 6 位验证码。"
            }
        } else {
            errorMessage = "登录需要额外的验证步骤，请稍后重试。"
        }
    }

    // MARK: - 验证码（OTP）

    /// 发送验证码。密码登录挑战路径使用默认选项（不新建会话）；验证码登录路径显式 `createIfMissing: true`，
    /// 会话缺失时通过 Passport 无密码登录获取服务端下发的真实 notificationUrl。
    /// `captchaInput` 非空时作为发送验证码的图形验证码一并提交。
    func sendOtp(container: AppContainer, captchaInput: String? = nil) async {
        guard !loading else { return }
        let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            errorMessage = "请输入邮箱或手机号"
            return
        }

        var options = SendOtpOptions(
            createIfMissing: mode == .otp,
            existingDeviceId: container.credentials.getStableDeviceId()
        )
        if let code = captchaInput?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            if let pending = pendingLoginCaptcha {
                options.loginCaptchaChallengeId = pending.challengeId
                options.loginCaptchaCode = code
                options.allowChannelFallback = true
            } else {
                options.captchaCode = code
            }
        } else {
            // 首次发送 / 重发时允许在短信与邮箱通道间回退（与旧版登录流程一致）。
            options.allowChannelFallback = true
        }

        loading = true
        errorMessage = nil
        infoMessage = nil
        defer { loading = false }

        do {
            let result = try await OtpFlow.sendEmailOtp(
                email: id,
                transport: container.transport,
                store: challengeStore,
                options: options
            )
            if let loginCaptcha = result.loginCaptcha {
                pendingLoginCaptcha = loginCaptcha
                otpStage = .captcha(
                    imageBase64: loginCaptcha.captchaImageBase64 ?? result.captchaImageBase64 ?? "",
                    maskedTarget: result.maskedTarget.isEmpty ? id : result.maskedTarget
                )
                captchaCode = ""
                infoMessage = "登录需要图形验证码验证，请输入图片中的字符后继续。"
            } else if result.otpSendNeedsCaptcha == true || result.captchaImageBase64 != nil {
                pendingLoginCaptcha = nil
                otpStage = .captcha(
                    imageBase64: result.captchaImageBase64 ?? "",
                    maskedTarget: result.maskedTarget
                )
                captchaCode = ""
                infoMessage = "发送验证码需要图形验证码验证，请输入图片中的字符后重新发送。"
            } else {
                pendingLoginCaptcha = nil
                otpStage = .codeEntry(maskedTarget: result.maskedTarget)
                otpCode = ""
                infoMessage = result.maskedTarget.isEmpty
                    ? "验证码已发送，请输入 6 位验证码。"
                    : "验证码已发送至 \(result.maskedTarget)，请输入 6 位验证码。"
            }
        } catch {
            errorMessage = SettingsViewModel.mapErrorMessage(for: error)
        }
    }

    /// 校验验证码并完成登录（换取凭据 → `completeLogin`）。
    func verifyOtp(container: AppContainer) async {
        guard !loading else { return }
        let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            errorMessage = "请输入邮箱或手机号"
            return
        }
        guard !code.isEmpty else {
            errorMessage = "请输入验证码"
            return
        }

        loading = true
        errorMessage = nil
        defer { loading = false }

        do {
            let creds = try await OtpFlow.verifyEmailOtp(
                email: id,
                code: code,
                transport: container.transport,
                store: challengeStore
            )
            try await completeLogin(creds, container: container)
        } catch {
            errorMessage = SettingsViewModel.mapErrorMessage(for: error)
        }
    }

    // MARK: - 完成登录

    private func completeLogin(_ creds: MiCredentials, container: AppContainer) async throws {
        _ = try await container.syncManager.completeLogin(creds)
        // 登录成功：按当前同步间隔提交后台刷新请求（间隔为 0 时取消）。
        container.rescheduleBackgroundRefresh()
        captchaChallenge = nil
        pendingLoginCaptcha = nil
        otpStage = .idle
        didLogin = true
    }

    // MARK: - 工具

    private func nonEmpty(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    /// 解码 `data:image/jpeg;base64,...` 或纯 base64 图片数据。
    nonisolated static func decodeImage(_ raw: String?) -> UIImage? {
        guard let raw = raw, !raw.isEmpty else { return nil }
        let b64: String
        if let range = raw.range(of: "base64,") {
            b64 = String(raw[range.upperBound...])
        } else {
            b64 = raw
        }
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return nil }
        return UIImage(data: data)
    }
}
