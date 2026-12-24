import SwiftUI
import UIKit
import MiHealthCore

// MARK: - 设置标签页

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MiAccountCard()
                ProfileSettingsCard()
                AnalyticsPreferencesCard()
                LocalStorageCard()
                AboutCard()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Copy.tabSettings)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsCardShell<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        SolidCard { content() }
    }
}

@MainActor
private func settingsCardShell<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> SettingsCardShell<Content> {
    SettingsCardShell(content: content)
}

// MARK: - 小米账号

private struct MiAccountCard: View {
    @Environment(AppModel.self) private var model

    @State private var email = ""
    @State private var password = ""
    @State private var showMiPassword = false
    @State private var confirmDisconnectMi = false
    @State private var captchaCode = ""
    @State private var otpCode = ""
    @State private var otpSendCaptcha = ""
    @State private var challenge: PendingLoginChallenge?
    @State private var busy = false
    @State private var syncBusy = false
    @State private var activeSyncDays: Int?
    @State private var message: String?
    @State private var error: String?
    @State private var showBackfill = false

    private var shownError: String? {
        error ?? model.syncError ?? (model.syncStatus.lastSyncStatus == .error ? model.syncStatus.lastSyncError : nil)
    }

    private var shownMessage: String? {
        message ?? model.lastSyncMessage
    }

    private var isConnected: Bool { model.connected }

    private var regionValue: String { model.credentials?.region ?? "sg" }

    private var deviceText: String? {
        guard let raw = model.syncStatus.deviceModel, !raw.isEmpty else { return nil }
        return resolveWearableModelName(raw) ?? raw
    }

    private var isSyncingNow: Bool { syncBusy || model.isSyncing }

    private var syncButtonTitle: String {
        if model.isSyncing && !syncBusy { return Copy.syncing }
        if syncBusy && activeSyncDays == 7 { return Copy.syncing }
        return Copy.syncLatestBtn
    }

    var body: some View {
        settingsCardShell {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.miAccountSection, systemImage: "person.crop.circle", color: Palette.emerald)
                    Spacer(minLength: 4)
                    Badge(
                        text: isConnected ? Copy.miConnected : Copy.miDisconnected,
                        color: isConnected ? Palette.emerald : Palette.neutral
                    )
                }

                if let shownError, !shownError.isEmpty {
                    Text(shownError)
                        .font(.caption)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.rose.opacity(0.3), lineWidth: 1))
                }
                if let shownMessage, !shownMessage.isEmpty {
                    Text(shownMessage)
                        .font(.caption)
                        .foregroundStyle(Palette.emerald)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.emerald.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.emerald.opacity(0.3), lineWidth: 1))
                }

                if isConnected {
                    connectedContent
                } else {
                    loginForm
                }
            }
        }
        .onChange(of: model.miUserId) { _, _ in
            resetTransientState()
        }
        .onChange(of: model.connected) { _, connected in
            if connected {
                password = ""
                challenge = nil
                captchaCode = ""
                otpCode = ""
                otpSendCaptcha = ""
            }
        }
    }

    private func resetTransientState() {
        busy = false
        syncBusy = false
        activeSyncDays = nil
        error = nil
        message = nil
        challenge = nil
        captchaCode = ""
        otpCode = ""
        otpSendCaptcha = ""
        confirmDisconnectMi = false
    }

    // MARK: 已连接

    private var connectedContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("\(Copy.userIdLabel):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(model.credentials?.userId ?? model.miUserId ?? "—")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let deviceText {
                    HStack(spacing: 4) {
                        Text("\(Copy.deviceModelLabel):")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(deviceText)
                            .font(.caption.weight(.medium))
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(Copy.regionOverride)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Picker(Copy.regionOverride, selection: Binding(
                        get: { regionValue },
                        set: { newRegion in
                            handleRegionChange(newRegion)
                        }
                    )) {
                        ForEach(Copy.miRegionOptions.indices, id: \.self) { i in
                            Text(Copy.miRegionOptions[i].label).tag(Copy.miRegionOptions[i].code)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(busy || syncBusy || model.regionBusy || model.isSyncing)
                }
                if let lastSync = model.syncStatus.lastSyncAt, lastSync > 0 {
                    Text("\(Copy.lastSyncLabel): \(Fmt.localDateTime(lastSync))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let syncErr = model.syncStatus.lastSyncError, !syncErr.isEmpty {
                    Text(syncErr)
                        .font(.caption2)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.tileBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    handleSync(days: 7)
                } label: {
                    HStack(spacing: 6) {
                        if (syncBusy && activeSyncDays == 7) || (model.isSyncing && !syncBusy) {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text(syncButtonTitle)
                            .font(.caption.weight(.semibold))
                        Text(Copy.syncLatestBadge)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.1), in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.emerald)
                .disabled(isSyncingNow)

                Text(Copy.syncLatestHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DisclosureGroup(isExpanded: $showBackfill) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            handleSync(days: 30)
                        } label: {
                            HStack(spacing: 4) {
                                if syncBusy && activeSyncDays == 30 {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption2)
                                }
                                Text(Copy.backfill30Btn)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.glass)
                        .disabled(isSyncingNow)

                        Button {
                            handleSync(days: 60)
                        } label: {
                            HStack(spacing: 4) {
                                if syncBusy && activeSyncDays == 60 {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption2)
                                }
                                Text(Copy.backfill60Btn)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                        }
                        .buttonStyle(.glass)
                        .disabled(isSyncingNow)
                    }
                    Text(Copy.backfillHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)
            } label: {
                Text(Copy.backfillSectionTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(11)
            .background(Palette.tileBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if confirmDisconnectMi {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Copy.disconnectMiConfirm)
                        .font(.caption)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            handleDisconnect()
                        } label: {
                            Text(Copy.disconnectMi)
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Palette.rose)
                        .disabled(busy || isSyncingNow)

                        Button {
                            confirmDisconnectMi = false
                        } label: {
                            Text(Copy.cancel)
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.glass)
                        .disabled(busy)
                    }
                }
                .padding(11)
                .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.rose.opacity(0.3), lineWidth: 1))
            } else {
                Button {
                    confirmDisconnectMi = true
                } label: {
                    Text(Copy.disconnectMi)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.rose)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glass)
                .disabled(busy || isSyncingNow)
            }
        }
    }

    // MARK: 登录表单

    private var loginForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Copy.emailLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(Copy.emailLabel, text: $email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: email) { _, _ in
                        if challenge != nil {
                            challenge = nil
                            captchaCode = ""
                            otpCode = ""
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(Copy.miPasswordLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Group {
                        if showMiPassword {
                            TextField(Copy.miPasswordLabel, text: $password)
                        } else {
                            SecureField(Copy.miPasswordLabel, text: $password)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: password) { _, _ in
                        if challenge != nil {
                            challenge = nil
                            captchaCode = ""
                            otpCode = ""
                        }
                    }

                    Button {
                        showMiPassword.toggle()
                    } label: {
                        Image(systemName: showMiPassword ? "eye.slash" : "eye")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showMiPassword ? Copy.hideToken : Copy.showToken)
                }
            }

            if let ch = challenge, ch.type == .captcha, let img = ch.captchaImageBase64 {
                VStack(alignment: .leading, spacing: 8) {
                    if let ui = decodeCaptchaImage(img) {
                        Image(uiImage: ui)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 48)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(4)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    TextField(Copy.captchaLabel, text: $captchaCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button {
                        challenge = nil
                        captchaCode = ""
                        error = nil
                    } label: {
                        Text(Copy.cancel)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(.glass)
                    .disabled(busy || model.loginBusy)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.amber.opacity(0.35), lineWidth: 1))
            }

            if let ch = challenge, ch.type == .otp {
                otpBlock(ch)
            }

            Button {
                handleSubmit()
            } label: {
                HStack(spacing: 6) {
                    if busy || model.loginBusy {
                        ProgressView().controlSize(.mini)
                    }
                    Text(submitLabel)
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.emerald)
            .disabled(submitDisabled)
        }
    }

    private func otpBlock(_ ch: PendingLoginChallenge) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ch.message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if ch.otpSendNeedsCaptcha == true, let img = ch.captchaImageBase64 {
                if let ui = decodeCaptchaImage(img) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 48)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                TextField(Copy.captchaLabel, text: $otpSendCaptcha)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
            } else {
                TextField(otpPlaceholder(ch), text: $otpCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
            }

            FlowLayout(spacing: 6, lineSpacing: 6) {
                Button {
                    handleResendOtp(channel: ch.channel, captchaCode: nil)
                } label: {
                    Text(Copy.resendOtp)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.glass)
                .disabled(busy || model.loginBusy)

                if let avail = ch.availableChannels, avail.count > 1 {
                    let currentChannel = ch.channel ?? .email
                    if let alt = avail.first(where: { $0 != currentChannel }) {
                        Button {
                            handleResendOtp(channel: alt, captchaCode: nil)
                        } label: {
                            Text(alt == .phone ? Copy.otpSwitchToSms : Copy.otpSwitchToEmail)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.glass)
                        .disabled(busy || model.loginBusy)
                    }
                }

                Button {
                    challenge = nil
                    otpCode = ""
                    otpSendCaptcha = ""
                    error = nil
                } label: {
                    Text(Copy.cancel)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.glass)
                .disabled(busy || model.loginBusy)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.amber.opacity(0.35), lineWidth: 1))
    }

    private func otpPlaceholder(_ ch: PendingLoginChallenge) -> String {
        switch ch.channel {
        case .phone: return Copy.otpPlaceholderSms
        case .email: return Copy.otpPlaceholderEmail
        case .none: return Copy.otpPlaceholder
        }
    }

    private var submitLabel: String {
        if busy || model.loginBusy {
            return challenge?.type == .otp ? Copy.verifyingOtp : Copy.signingInMi
        }
        if let ch = challenge, ch.type == .otp {
            return ch.otpSendNeedsCaptcha == true ? Copy.otpSendWithCaptchaBtn : Copy.verifyOtpBtn
        }
        return Copy.signInMiShort
    }

    private var submitDisabled: Bool {
        if busy || model.loginBusy { return true }
        if let ch = challenge {
            if ch.type == .otp {
                return ch.otpSendNeedsCaptcha == true
                    ? otpSendCaptcha.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    : otpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if ch.type == .captcha {
                return captchaCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return false
    }

    // MARK: 操作

    private func handleRegionChange(_ newRegion: String) {
        guard !busy, !syncBusy, !model.regionBusy, !model.isSyncing else { return }
        error = nil
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                _ = try await model.changeRegion(newRegion)
                message = model.lastSyncMessage
            } catch {
                self.error = AppModel.errorMessage(error)
            }
        }
    }

    private func handleSync(days: Int) {
        guard !syncBusy, !model.isSyncing else { return }
        error = nil
        message = nil
        syncBusy = true
        activeSyncDays = days
        Task { @MainActor in
            defer {
                syncBusy = false
                activeSyncDays = nil
            }
            do {
                let summary = try await model.syncNow(days: days, incremental: days == 7, userInitiated: true)
                model.consumeSyncMessage(for: summary)
                message = model.lastSyncMessage
            } catch {
                self.error = AppModel.errorMessage(error)
            }
        }
    }

    private func handleDisconnect() {
        confirmDisconnectMi = false
        error = nil
        message = nil
        busy = true
        model.logout()
        model.refreshAllAfterDataChange()
        busy = false
    }

    private func handleSubmit() {
        guard !submitDisabled else { return }
        if let ch = challenge, ch.type == .otp {
            if ch.otpSendNeedsCaptcha == true {
                let code = otpSendCaptcha.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !code.isEmpty else { return }
                handleResendOtp(channel: ch.channel, captchaCode: code)
                return
            }
            let code = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { return }
            performOtpVerify(challengeId: ch.challengeId, code: code)
            return
        }
        if let ch = challenge, ch.type == .captcha {
            let code = captchaCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else { return }
            performPasswordLogin(captcha: PasswordCaptchaAnswer(challengeId: ch.challengeId, code: code))
            return
        }
        performPasswordLogin(captcha: nil)
    }

    private func performPasswordLogin(captcha: PasswordCaptchaAnswer?) {
        error = nil
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let outcome = try await model.signIn(email: email, password: password, captcha: captcha)
                switch outcome {
                case .challenge(let ch):
                    challenge = ch
                    captchaCode = ""
                    otpCode = ""
                    otpSendCaptcha = ""
                case .success:
                    clearCredentialsInput()
                    message = Copy.loginSuccessQuickSync
                }
            } catch {
                handleLoginError(error)
            }
        }
    }

    private func performOtpVerify(challengeId: String, code: String) {
        error = nil
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await model.verifyOtp(challengeId: challengeId, code: code)
                password = ""
                clearCredentialsInput()
                message = Copy.loginSuccessQuickSync
            } catch {
                handleLoginError(error)
            }
        }
    }

    private func clearCredentialsInput() {
        password = ""
        captchaCode = ""
        otpCode = ""
        otpSendCaptcha = ""
        challenge = nil
    }

    private func handleLoginError(_ err: Error) {
        let errMsg = AppModel.errorMessage(err)
        if let ch = challenge {
            let expiredPattern = "verification session expired|otp verified, but final login|signing in again|sign in here again|account\\.xiaomi\\.com"
            let resendPattern = "\\(code 2\\)|click resend"
            let isExpired = errMsg.range(of: expiredPattern, options: [.regularExpression, .caseInsensitive]) != nil
            let mentionsResend = errMsg.range(of: resendPattern, options: [.regularExpression, .caseInsensitive]) != nil
            if ch.type == .captcha || (ch.type == .otp && !mentionsResend && isExpired) {
                challenge = nil
                captchaCode = ""
                otpCode = ""
                otpSendCaptcha = ""
            }
        }
        error = errMsg
    }

    private func handleResendOtp(channel: OtpChannel?, captchaCode: String?) {
        guard let ch = challenge, ch.type == .otp else { return }
        error = nil
        message = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let res = try await model.resendOtp(challengeId: ch.challengeId, channel: channel, captchaCode: captchaCode)
                let nextChannel = res.channel
                let nextAvailable = res.availableChannels
                let needsCaptcha = (res.otpSendNeedsCaptcha ?? false) && res.captchaImageBase64 != nil
                if var prev = challenge, prev.type == .otp {
                    prev.channel = nextChannel
                    prev.availableChannels = nextAvailable
                    if !res.maskedTarget.isEmpty { prev.maskedTarget = res.maskedTarget }
                    prev.captchaImageBase64 = needsCaptcha ? res.captchaImageBase64 : nil
                    prev.otpSendNeedsCaptcha = needsCaptcha ? true : nil
                    if let msg = res.message, !msg.isEmpty { prev.message = msg }
                    challenge = prev
                }
                otpSendCaptcha = ""
                if !needsCaptcha {
                    otpCode = ""
                    if !res.maskedTarget.isEmpty {
                        message = Copy.fill(Copy.otpResentTo, ["target": res.maskedTarget])
                    } else if nextChannel == .phone {
                        message = Copy.otpResentSmsGeneric
                    } else {
                        message = Copy.otpResentGeneric
                    }
                }
            } catch {
                let errMsg = AppModel.errorMessage(error)
                if errMsg.range(of: "verification session expired|sign in again", options: [.regularExpression, .caseInsensitive]) != nil {
                    challenge = nil
                    otpCode = ""
                    otpSendCaptcha = ""
                }
                self.error = errMsg
            }
        }
    }
}

private func decodeCaptchaImage(_ base64: String) -> UIImage? {
    var payload = base64
    if let comma = base64.firstIndex(of: ",") {
        payload = String(base64[base64.index(after: comma)...])
    }
    guard let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]) else { return nil }
    return UIImage(data: data)
}

// MARK: - 个人生理参数

private struct ProfileSettingsCard: View {
    @Environment(AppModel.self) private var model

    @State private var ageDraft = ""
    @State private var sexDraft = "male"
    @State private var heightDraft = ""
    @State private var weightDraft = ""
    @State private var maxHrDraft = ""
    @State private var sleepNeedDraft = 450
    @State private var stepGoalDraft = 8000
    @State private var intervalDraft = "60"
    @State private var saving = false
    @State private var savedNotice = false
    @State private var error: String?
    @State private var hydrated = false

    private var sleepOptions: [Int] { (0..<19).map { 330 + $0 * 15 } }
    private var stepOptions: [Int] { (0..<35).map { 3000 + $0 * 500 } }

    private func sleepLabel(_ min: Int) -> String {
        let m = min % 60
        return "\(min / 60)h \(m < 10 ? "0" : "")\(m)m"
    }

    var body: some View {
        settingsCardShell {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(Copy.profileSection, systemImage: "slider.horizontal.3", color: Palette.indigo)

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(alignment: .bottom, spacing: 10) {
                    fieldColumn(Copy.age) {
                        TextField("30", text: $ageDraft)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                    }
                    fieldColumn(Copy.sex) {
                        Picker(Copy.sex, selection: $sexDraft) {
                            Text(Copy.male).tag("male")
                            Text(Copy.female).tag("female")
                            Text(Copy.other).tag("other")
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    fieldColumn(Copy.heightCmLabel) {
                        TextField("175 cm", text: $heightDraft)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                    }
                    fieldColumn(Copy.weightKgLabel) {
                        TextField("70 kg", text: $weightDraft)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    fieldColumn(Copy.customMaxHr) {
                        TextField(maxHrPlaceholder, text: $maxHrDraft)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                    }
                    fieldColumn(Copy.baseSleepNeed) {
                        Picker(Copy.baseSleepNeed, selection: $sleepNeedDraft) {
                            ForEach(sleepOptions, id: \.self) { min in
                                Text(sleepLabel(min)).tag(min)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                HStack(alignment: .bottom, spacing: 10) {
                    fieldColumn(Copy.stepGoalLabel) {
                        Picker(Copy.stepGoalLabel, selection: $stepGoalDraft) {
                            ForEach(stepOptions, id: \.self) { n in
                                Text("\(Fmt.grouped(n)) \(Copy.stepsUnit)").tag(n)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    fieldColumn(Copy.language) {
                        Text(Copy.languageZhCN)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                            .padding(.horizontal, 8)
                            .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                fieldColumn(Copy.syncInterval) {
                    TextField("60", text: $intervalDraft)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                }

                Button {
                    handleSave()
                } label: {
                    HStack(spacing: 6) {
                        if saving {
                            ProgressView().controlSize(.mini)
                        } else if savedNotice {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.emerald)
                        }
                        Text(saving ? Copy.saving : (savedNotice ? Copy.saved : Copy.saveProfile))
                            .font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.emerald)
                .disabled(saving)
            }
        }
        .onAppear {
            hydrate(from: model.profile)
        }
        .onChange(of: model.profile) { _, newProfile in
            if !hydrated {
                hydrate(from: newProfile)
            }
        }
    }

    private var maxHrPlaceholder: String {
        let age = Int(ageDraft) ?? model.profile.age
        let est = Int(JsMath.round(208 - 0.7 * Double(age)))
        return "\(est) bpm"
    }

    private func fieldColumn<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hydrate(from p: UserProfileSettings) {
        ageDraft = "\(p.age)"
        sexDraft = p.sex
        heightDraft = p.heightCm.map { "\($0)" } ?? ""
        weightDraft = p.weightKg.map { String(format: "%g", $0) } ?? ""
        maxHrDraft = p.customMaxHr.map { "\($0)" } ?? ""
        sleepNeedDraft = p.baseSleepNeedMin
        stepGoalDraft = p.stepGoal
        intervalDraft = "\(p.syncIntervalMinutes)"
        hydrated = true
    }

    private func handleSave() {
        guard !saving else { return }
        error = nil
        let current = model.profile
        let parsedAge: Int = {
            let raw = ageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let n = Int(raw) ?? current.age
            return min(110, max(10, n))
        }()
        let parsedInterval: Int = {
            let raw = intervalDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return 0 }
            let n = Int(raw) ?? 0
            return min(1440, max(0, n))
        }()
        let parsedHeight: Int? = {
            let raw = heightDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, let d = Double(raw), d.isFinite, d > 0 else { return nil }
            return Int(JsMath.round(d))
        }()
        let parsedWeight: Double? = {
            let raw = weightDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, let d = Double(raw), d.isFinite, d > 0 else { return nil }
            return d
        }()
        let parsedMaxHr: Int? = {
            let raw = maxHrDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, let n = Int(raw) else { return nil }
            return n
        }()

        let patch = UserProfilePatch(
            age: parsedAge,
            sex: sexDraft,
            customMaxHr: .some(parsedMaxHr),
            heightCm: .some(parsedHeight),
            weightKg: .some(parsedWeight),
            baseSleepNeedMin: sleepNeedDraft,
            stepGoal: stepGoalDraft,
            syncIntervalMinutes: parsedInterval,
            language: .zhCN
        )

        saving = true
        do {
            try model.updateProfile(patch)
            hydrate(from: model.profile)
            saving = false
            savedNotice = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                savedNotice = false
            }
        } catch {
            saving = false
            self.error = AppModel.errorMessage(error)
        }
    }
}

// MARK: - 算法与环境偏好

private struct AnalyticsPreferencesCard: View {
    @Environment(AppModel.self) private var model

    @State private var saving = false
    @State private var locating = false
    @State private var savedNotice = false
    @State private var error: String?

    private var weatherEnabled: Bool {
        let p = model.profile
        return (p.weatherHeatAdjust ?? false) && p.weatherLat != nil && p.weatherLon != nil
    }

    private var busy: Bool { saving || locating }

    var body: some View {
        settingsCardShell {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.analyticsPrefsTitle, systemImage: "sparkles", color: Palette.emerald)
                    Spacer(minLength: 4)
                    if busy {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(locating ? Copy.weatherLocating : Copy.saving)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    } else if savedNotice {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.semibold))
                            Text(Copy.saved)
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(Palette.emerald)
                    }
                }

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(Copy.stressSourceLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        InfoTip(text: Copy.stressSourceHint)
                    }
                    Picker(Copy.stressSourceLabel, selection: Binding(
                        get: { model.profile.stressSource },
                        set: { next in
                            savePatch(UserProfilePatch(stressSource: next))
                        }
                    )) {
                        Text(Copy.stressSourceAutonomic).tag(StressSourcePreference.autonomic)
                        Text(Copy.stressSourceDevice).tag(StressSourcePreference.device)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(busy)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(Copy.weatherHeatAdjustTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        InfoTip(text: Copy.weatherLocationPrivacyHint)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "location.fill")
                            .font(.caption)
                            .foregroundStyle(weatherEnabled ? Palette.emerald : Color.secondary)
                        if weatherEnabled, let lat = model.profile.weatherLat, let lon = model.profile.weatherLon {
                            Text("\(Copy.weatherLocationEnabled) (~\(Fmt.fixed(lat, 1))°, \(Fmt.fixed(lon, 1))°)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        } else {
                            Text(Copy.weatherLocationOff)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if weatherEnabled {
                            Button {
                                enableOrRefreshWeather(isRefresh: true)
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .accessibilityLabel(Copy.weatherRefreshLocation)
                        }
                        Toggle(Copy.weatherHeatAdjustTitle, isOn: Binding(
                            get: { weatherEnabled },
                            set: { on in
                                if on {
                                    enableOrRefreshWeather(isRefresh: false)
                                } else {
                                    disableWeather()
                                }
                            }
                        ))
                        .labelsHidden()
                        .disabled(busy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Palette.tileBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
                }
            }
        }
    }

    private func savePatch(_ patch: UserProfilePatch) {
        guard !busy else { return }
        error = nil
        saving = true
        do {
            try model.updateProfile(patch)
            saving = false
            flashSaved()
        } catch {
            saving = false
            self.error = AppModel.errorMessage(error)
        }
    }

    private func flashSaved() {
        savedNotice = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            savedNotice = false
        }
    }

    private func disableWeather() {
        guard !busy else { return }
        error = nil
        saving = true
        do {
            try model.updateProfile(UserProfilePatch(
                weatherHeatAdjust: false,
                weatherLat: .some(nil),
                weatherLon: .some(nil),
                weatherTzOffsetMin: .some(nil)
            ))
            saving = false
            flashSaved()
        } catch {
            saving = false
            self.error = AppModel.errorMessage(error)
        }
    }

    private func enableOrRefreshWeather(isRefresh: Bool) {
        guard !busy else { return }
        error = nil
        locating = true
        Task { @MainActor in
            let provider = LocationProvider()
            do {
                let loc = try await provider.requestCoarseLocation()
                locating = false
                let tz: Int? = loc.tzOffsetMin.map { Int(JsMath.round($0)) }
                savePatch(UserProfilePatch(
                    weatherHeatAdjust: true,
                    weatherLat: .some(loc.lat),
                    weatherLon: .some(loc.lon),
                    weatherTzOffsetMin: .some(tz)
                ))
            } catch LocationProvider.ProviderError.unsupported {
                locating = false
                error = Copy.weatherLocationUnsupported
            } catch LocationProvider.ProviderError.denied {
                locating = false
                error = Copy.weatherLocationDenied
            } catch {
                locating = false
                self.error = Copy.weatherLocationDenied
            }
        }
    }
}

// MARK: - 本地存储与维护

private struct LocalStorageCard: View {
    @Environment(AppModel.self) private var model

    @State private var confirmClear = false
    @State private var busy = false
    @State private var showDetails = false
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        settingsCardShell {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.standaloneSection, systemImage: "checkmark.shield.fill", color: Palette.emerald)
                    Spacer(minLength: 4)
                    Badge(text: "iOS", color: Palette.emerald)
                }

                Text(Copy.standaloneStorageSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                DisclosureGroup(isExpanded: $showDetails) {
                    Text(Copy.standaloneStorageHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.tileBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } label: {
                    Text(Copy.standaloneDetailsSummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Palette.rose)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Palette.emerald)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.emerald.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if confirmClear {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Copy.clearLocalCacheConfirm)
                            .font(.caption)
                            .foregroundStyle(Palette.rose)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button {
                                handleClear()
                            } label: {
                                Text(Copy.clearLocalCacheBtn)
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(Palette.rose)
                            .disabled(busy || model.isSyncing)

                            Button {
                                confirmClear = false
                            } label: {
                                Text(Copy.cancel)
                                    .font(.caption.weight(.medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                            }
                            .buttonStyle(.glass)
                            .disabled(busy)
                        }
                    }
                    .padding(11)
                    .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.rose.opacity(0.3), lineWidth: 1))
                } else {
                    Button {
                        confirmClear = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.caption)
                            Text(Copy.clearLocalCacheBtn)
                                .font(.caption.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.glass)
                    .disabled(busy || model.isSyncing)
                }
            }
        }
    }

    private func handleClear() {
        confirmClear = false
        error = nil
        message = nil
        busy = true
        defer { busy = false }
        do {
            try model.clearLocalCache()
            message = Copy.clearLocalCacheDone
        } catch {
            self.error = AppModel.errorMessage(error)
        }
    }
}

// MARK: - 关于（SET-06）

private struct AboutCard: View {
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.1"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        settingsCardShell {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(Copy.aboutSection, systemImage: "info.circle", color: Palette.cyan)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(Copy.aboutVersionLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(versionText)
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                    }
                    HStack {
                        Text(Copy.aboutAuthorLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Copy.aboutAuthor)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    HStack {
                        Text(Copy.aboutLicenseLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(Copy.aboutLicense)
                            .font(.caption.weight(.medium))
                    }
                }

                Text(Copy.aboutAttribution)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(Copy.aboutNonMedicalTitle)
                        .font(.caption.weight(.semibold))
                    Text(Copy.aboutNonMedical)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.tileBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    linkRow(Copy.aboutAuthorLink, url: "https://cmwang.dev")
                    linkRow(Copy.aboutOpenSourceLink, url: "https://github.com/chiehmin/miband-pulse")
                    linkRow(Copy.aboutLicenseLink, url: "https://creativecommons.org/licenses/by-nc-sa/4.0/")
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(Copy.aboutFooterRights)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(Copy.aboutFooterLicense)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 2)
            }
        }
    }

    private func linkRow(_ title: String, url: String) -> some View {
        Group {
            if let u = URL(string: url) {
                Link(destination: u) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.emerald)
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption2)
                            .foregroundStyle(Palette.emerald)
                        Spacer()
                    }
                }
            } else {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
