import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var profile = UserProfile()

    var body: some View {
        NavigationStack {
            Form {
                Section("个人资料") {
                    Picker("性别", selection: $profile.sex) {
                        Text("男").tag("male"); Text("女").tag("female"); Text("其他").tag("other")
                    }
                    Stepper("年龄 \(profile.age)", value: $profile.age, in: 12...100)
                    HStack { Text("身高 (cm)"); Spacer(); TextField("175", value: $profile.heightCm, format: .number).frame(width: 90) }
                    HStack { Text("体重 (kg)"); Spacer(); TextField("70", value: $profile.weightKg, format: .number).frame(width: 90) }
                    HStack { Text("最大心率 (留空自动)"); Spacer(); TextField("自动", value: $profile.customMaxHr, format: .number).frame(width: 90) }
                    Stepper("基础睡眠需求 \(profile.baseSleepNeedMin / 60)小时\(profile.baseSleepNeedMin % 60)分",
                            value: $profile.baseSleepNeedMin, in: 360...600, step: 15)
                    Button("保存并重算") { app.profile = profile }
                }

                Section("小米账号") {
                    Button("退出登录并清除凭证", role: .destructive) { app.logout() }
                    Button("重置登录指纹（用于风控 20024 后恢复）") { app.resetDeviceFingerprint() }
                        .font(.footnote)
                }

                Section("关于") {
                    Text("MiHealth 原生 iOS 版 v2.1").font(.subheadline)
                    Text("核心算法与协议层移植自 miband-pulse v0.2.7（作者 Chieh-Min Wang，CC BY-NC-SA 4.0）。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("本应用为个人健康观察工具，并非医疗器械，不作疾病诊断或筛查。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .onAppear { profile = app.profile }
        }
    }
}
