import SwiftUI

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @State private var account = ""
    @State private var password = ""
    @State private var otpCode = ""
    @State private var captchaCode = ""

    private func decodeImage(_ base64: String?) -> UIImage? {
        guard let b64 = base64 else { return nil }
        let cleaned = b64.replacingOccurrences(of: "data:image/jpeg;base64,", with: "")
        guard let data = Data(base64Encoded: cleaned) else { return nil }
        return UIImage(data: data)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("小米账号") {
                    TextField("手机号 / 邮箱", text: $account)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                    SecureField("密码", text: $password)
                    if !app.isBusy {
                        Button("登录") { Task { await app.login(account: account, password: password) } }
                            .disabled(account.isEmpty || password.isEmpty)
                    }
                }

                if let ch = app.loginChallenge {
                    Section(ch.type == "captcha" ? "图形验证码" : "安全验证") {
                        Text(ch.message).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)

                        if ch.type == "captcha" {
                            if let image = decodeImage(ch.captchaImageBase64) {
                                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 120)
                            }
                            TextField("图形验证码", text: $captchaCode)
                            Button("验证并继续登录") {
                                Task {
                                    await app.login(account: account, password: password,
                                                    captchaChallengeId: ch.challengeId, captchaCode: captchaCode)
                                }
                            }
                            .disabled(captchaCode.isEmpty)
                        } else {
                            // OTP challenge: loginWithPassword auto-sends a code, so show the
                            // verification input immediately instead of forcing a duplicate send.
                            if app.otpSent {
                                if let target = ch.maskedTarget, !target.isEmpty {
                                    Text("验证码已发送至 \(target)").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text("验证码自动发送未成功（见上方提示），请点「重新发送验证码」或切换接收方式。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                TextField("短信 / 邮箱验证码", text: $otpCode)
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                Button("验证并登录") { Task { await app.verifyOtp(otpCode) } }
                                    .disabled(otpCode.isEmpty)
                                Button("重新发送验证码") { Task { await app.sendOtp() } }
                                    .font(.footnote)
                            } else {
                                // Auto-send needed a captcha first (or failed), show it now.
                                if let b64 = app.sendOtpCaptchaBase64 ?? ch.captchaImageBase64,
                                   let image = decodeImage(b64) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 120)
                                    TextField("图形验证码", text: $captchaCode)
                                }
                                Button("发送验证码") { Task { await app.sendOtp(code: captchaCode) } }
                            }

                            if let channels = ch.availableChannels, channels.count > 1 {
                                Picker("接收方式", selection: Binding(
                                    get: { ch.channel ?? channels[0] },
                                    set: { channel in Task { await app.sendOtp(channel: channel) } }
                                )) {
                                    ForEach(channels, id: \.self) { Text($0 == "phone" ? "短信" : "邮箱").tag($0) }
                                }
                            }
                        }
                    }
                }

                if let err = app.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote).textSelection(.enabled)
                        Text("若反复出现 20024（用户行为被限制），请确认未走代理/VPN，并在「设置」中重置登录指纹后间隔数小时再试。")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text("若发送验证码报「非法请求」，多为小米风控/频控：请先等待 30–60 分钟，期间勿反复点击重发；也可切换接收方式（短信 ↔ 邮箱）后再试。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Text("凭证仅保存在系统钥匙串；健康数据只存本机，不经过任何第三方服务器。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("MiHealth")
            .overlay {
                if app.isBusy {
                    ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}
