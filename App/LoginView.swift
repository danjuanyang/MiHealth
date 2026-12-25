import SwiftUI

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @State private var account = ""
    @State private var password = ""
    @State private var otpCode = ""
    @State private var captchaCode = ""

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

                if let challenge = app.loginChallenge {
                    Section("安全验证 · \(challenge.message)") {
                        if let b64 = challenge.captchaImageBase64,
                           let data = Data(base64Encoded: b64.replacingOccurrences(of: "data:image/jpeg;base64,", with: "")),
                           let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 120)
                            TextField("图形验证码", text: $captchaCode)
                            Button("提交验证码并发送 OTP") { Task { await app.sendOtp(code: captchaCode) } }
                        } else {
                            Button("发送验证码") { Task { await app.sendOtp() } }
                        }
                        if app.otpResult != nil {
                            TextField("短信 / 邮箱验证码", text: $otpCode).keyboardType(.numberPad)
                            Button("验证并登录") { Task { await app.verifyOtp(otpCode) } }
                                .disabled(otpCode.isEmpty)
                        }
                        if let channels = challenge.availableChannels, channels.count > 1 {
                            Picker("接收方式", selection: Binding(
                                get: { app.otpResult?.channel ?? channels[0] },
                                set: { channel in Task { await app.sendOtp(channel: channel) } }
                            )) {
                                ForEach(channels, id: \.self) { Text($0 == "phone" ? "短信" : "邮箱").tag($0) }
                            }
                        }
                    }
                }

                if let err = app.errorMessage {
                    Section {
                        Text(err).foregroundStyle(.red).font(.footnote)
                        Text("登录流程与小米官方协议一致；若使用蜂窝数据失败，请核对网络代理与系统时间。")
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
                if app.isBusy { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
            }
        }
    }
}
