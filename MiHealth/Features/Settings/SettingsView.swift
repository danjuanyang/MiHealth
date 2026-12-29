import SwiftUI

/// 设置页入口：账号、个人资料、同步、集成、数据与关于。
struct SettingsView: View {
    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    NavigationLink {
                        MiAccountView()
                    } label: {
                        Label("小米账号", systemImage: "person.crop.circle")
                    }
                }

                Section("个人资料") {
                    NavigationLink {
                        ProfileView()
                    } label: {
                        Label("个人资料", systemImage: "figure.stand")
                    }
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

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("设置")
        }
    }
}
