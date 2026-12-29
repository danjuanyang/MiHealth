import SwiftUI

/// 小米账号登录页：账号密码（图形验证码 / OTP 挑战）与验证码登录。
struct MiLoginView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = MiLoginViewModel()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("登录方式", selection: $vm.mode) {
                        ForEach(MiLoginMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: vm.mode) { _, _ in
                        vm.resetForModeSwitch()
                    }
                }

                if vm.mode == .password {
                    passwordSections
                } else {
                    otpSections
                }

                if vm.errorMessage != nil || vm.infoMessage != nil {
                    Section {
                        if let error = vm.errorMessage {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                        if let info = vm.infoMessage {
                            Text(info)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("登录小米账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(vm.loading)
                }
            }
            .onChange(of: vm.didLogin) { _, done in
                if done { dismiss() }
            }
        }
    }

    // MARK: - 账号密码

    @ViewBuilder
    private var passwordSections: some View {
        Section {
            TextField("邮箱/手机号", text: $vm.identifier)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: vm.identifier) { _, _ in
                    vm.identifierChanged()
                }
            SecureField("密码", text: $vm.password)
                .textContentType(.password)
                .onSubmit {
                    Task { await vm.submitPasswordLogin(container: container) }
                }
        } footer: {
            Text("使用小米账号的邮箱/手机号与密码登录；若小米要求验证，将按提示完成图形验证码或短信/邮箱验证码。")
        }

        if let challenge = vm.captchaChallenge {
            Section("图形验证码") {
                captchaContent(challenge.captchaImageBase64)
                TextField("请输入图形验证码", text: $vm.captchaCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await vm.submitPasswordLogin(container: container) }
                } label: {
                    submitLabel("提交验证码")
                }
                .disabled(vm.loading)

                Button("重新输入账号密码") {
                    vm.cancelCaptcha()
                }
                .disabled(vm.loading)
            }
        } else {
            Section {
                Button {
                    Task { await vm.submitPasswordLogin(container: container) }
                } label: {
                    submitLabel("登录")
                }
                .disabled(vm.loading)
            }
        }

        if vm.otpStage != .idle {
            otpChallengeSection
        }
    }

    /// 密码登录返回 OTP 挑战后的验证码区域。
    @ViewBuilder
    private var otpChallengeSection: some View {
        switch vm.otpStage {
        case .passwordChallenge(let masked):
            Section("验证码验证") {
                if !masked.isEmpty {
                    HStack {
                        Text("发送至")
                        Spacer()
                        Text(masked).foregroundStyle(.secondary)
                    }
                }
                Button {
                    Task { await vm.sendOtp(container: container) }
                } label: {
                    submitLabel("发送验证码")
                }
                .disabled(vm.loading)
            }
        case .codeEntry(let masked):
            otpCodeSection(maskedTarget: masked, primaryTitle: "登录")
        case .captcha(let imageBase64, let masked):
            otpCaptchaSection(imageBase64: imageBase64, maskedTarget: masked)
        case .idle:
            EmptyView()
        }
    }

    // MARK: - 验证码登录

    @ViewBuilder
    private var otpSections: some View {
        Section {
            TextField("邮箱/手机号", text: $vm.identifier)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: vm.identifier) { _, _ in
                    vm.identifierChanged()
                }
        } footer: {
            Text("无需密码：向小米账号绑定的邮箱/手机发送验证码后登录。")
        }

        switch vm.otpStage {
        case .idle:
            Section {
                Button {
                    Task { await vm.sendOtp(container: container) }
                } label: {
                    submitLabel("发送验证码")
                }
                .disabled(vm.loading)
            }
        case .passwordChallenge(let masked), .codeEntry(let masked):
            otpCodeSection(maskedTarget: masked, primaryTitle: "登录")
        case .captcha(let imageBase64, let masked):
            otpCaptchaSection(imageBase64: imageBase64, maskedTarget: masked)
        }
    }

    // MARK: - OTP 子区域

    private func otpCodeSection(maskedTarget: String, primaryTitle: String) -> some View {
        Section("验证码") {
            if !maskedTarget.isEmpty {
                HStack {
                    Text("发送至")
                    Spacer()
                    Text(maskedTarget).foregroundStyle(.secondary)
                }
            }
            TextField("6 位验证码", text: $vm.otpCode)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button {
                Task { await vm.verifyOtp(container: container) }
            } label: {
                submitLabel(primaryTitle)
            }
            .disabled(vm.loading)

            Button("重新发送验证码") {
                Task { await vm.sendOtp(container: container) }
            }
            .disabled(vm.loading)
        }
    }

    private func otpCaptchaSection(imageBase64: String, maskedTarget: String) -> some View {
        Section("安全验证") {
            captchaContent(imageBase64)
            if !maskedTarget.isEmpty {
                HStack {
                    Text("发送至")
                    Spacer()
                    Text(maskedTarget).foregroundStyle(.secondary)
                }
            }
            TextField("请输入图形验证码", text: $vm.captchaCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task { await vm.sendOtp(container: container, captchaInput: vm.captchaCode) }
            } label: {
                submitLabel("提交并发送验证码")
            }
            .disabled(vm.loading)
        }
    }

    @ViewBuilder
    private func captchaContent(_ imageBase64: String?) -> some View {
        if let image = MiLoginViewModel.decodeImage(imageBase64) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 200, maxHeight: 72)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("图形验证码")
        } else {
            Text("验证码图片加载失败，请重试。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func submitLabel(_ title: String) -> some View {
        HStack {
            Spacer()
            if vm.loading { ProgressView().padding(.trailing, 6) }
            Text(title).fontWeight(.semibold)
            Spacer()
        }
    }
}
