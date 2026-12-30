import SwiftUI

/// 设置页入口：账号、个人资料、同步、集成、数据与关于。
struct SettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @State private var accountStatus: String = ""
    @State private var profileStatus: String = ""

    private static let projectURL = URL(string: "https://github.com/chiehmin/miband-pulse")

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    NavigationLink {
                        MiAccountView()
                    } label: {
                        Label("小米账号", systemImage: "person.crop.circle")
                    }
                    .badge(accountStatus)
                }

                Section("个人资料") {
                    NavigationLink {
                        ProfileView()
                    } label: {
                        Label("个人资料", systemImage: "figure.stand")
                    }
                    .badge(profileStatus)
                }

                Section("同步") {
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        Label("同步设置", systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                Section("集成") {
                    NavigationLink {
                        IntegrationsView()
                    } label: {
                        Label("通知、健康与算法", systemImage: "heart.text.square")
                    }
                }

                Section("数据") {
                    NavigationLink {
                        DataView()
                    } label: {
                        Label("本地数据", systemImage: "internaldrive")
                    }
                }

                aboutSection
            }
            .navigationTitle("设置")
            .task {
                await refreshStatus()
            }
            .onChange(of: container.syncManager.dataVersion) { _, _ in
                Task { await refreshStatus() }
            }
        }
    }

    // MARK: - 关于 MiHealth

    @ViewBuilder
    private var aboutSection: some View {
        Section("关于 MiHealth") {
            aboutRow("版本号", value: appVersion)

            if let url = Self.projectURL {
                Link(destination: url) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("参考项目地址")
                        Spacer(minLength: 12)
                        Text("github.com/chiehmin/miband-pulse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            } else {
                aboutRow("参考项目地址", value: "github.com/chiehmin/miband-pulse")
            }

            aboutRow("开源许可", value: "CC BY-NC-SA 4.0（算法参考 miband-pulse）", footnote: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("非医疗器械声明")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("本应用仅供个人健康参考，不构成医疗建议，不能用于诊断、治疗或预防任何疾病。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func aboutRow(_ title: String, value: String, footnote: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .font(footnote ? .caption : .footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }

    /// 入口行右侧状态摘要：账号 已登录/未登录；个人资料 已设置/未设置。
    @MainActor
    private func refreshStatus() async {
        let connected = container.credentials.loadCredentials() != nil
        accountStatus = connected ? "已登录" : "未登录"
        let profile = container.store.getUserProfile()
        profileStatus = ProfileSummary.isCustomized(profile) ? "已设置" : "未设置"
    }
}
