import SwiftUI
import Combine

/// 同步设置：自动同步间隔、立即同步与同步状态卡片。
struct SyncSettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SettingsViewModel()

    @State private var interval: Int = 60
    @State private var lastPersistedInterval: Int = 60
    @State private var loaded: Bool = false
    @State private var savedMessage: String? = nil

    private var isSyncing: Bool {
        vm.syncing || container.syncManager.isSyncing || vm.syncState.syncing
    }

    private var syncButtonTitle: String {
        if vm.syncing {
            return SettingsViewModel.syncButtonTitle(syncing: true, state: vm.syncState)
        }
        return SettingsViewModel.syncButtonTitle(syncing: isSyncing, state: container.syncManager.syncState)
    }

    var body: some View {
        Form {
            Section {
                Stepper(value: $interval, in: 0...1440, step: 15) {
                    HStack {
                        Text("同步间隔")
                        Spacer()
                        Text(interval == 0 ? "关闭自动同步" : "\(interval) 分钟")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: interval) { _, newValue in
                    guard loaded, newValue != lastPersistedInterval else { return }
                    Task { await saveInterval(newValue) }
                }
            } footer: {
                Text("设为 0 可关闭自动同步（后台刷新与回到前台后的自动同步）；登录后的初始同步与手动同步不受影响。最短自动同步间隔为 5 分钟。")
            }

            Section("操作") {
                Button {
                    Task { await vm.syncNow(container: container) }
                } label: {
                    HStack {
                        Spacer()
                        if isSyncing {
                            ProgressView().padding(.trailing, 6)
                        }
                        Text(syncButtonTitle)
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(isSyncing || !vm.miConnected)

                if let savedMessage = savedMessage {
                    Text(savedMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("同步状态") {
                statusRow("状态", SettingsViewModel.syncStatusLabel(vm.syncStatus.lastSyncStatus))
                if let phaseText = SettingsViewModel.syncPhaseDescription(vm.syncState) {
                    statusRow("当前阶段", phaseText)
                }
                statusRow("上次成功时间", SettingsViewModel.formatDateTime(vm.syncStatus.lastSyncAt, timeZone: container.timeZone()))
                statusRow("连续失败次数", "\(vm.syncStatus.consecutiveFailures)")
                statusRow("登录过期", vm.syncStatus.authExpired ? "是，请重新登录" : "否")
                if let error = vm.syncStatus.lastSyncError, !error.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("上次错误").font(.subheadline).foregroundStyle(.secondary)
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }

                if !vm.miConnected {
                    Text("未登录小米账号，无法同步。请先在「小米账号」中登录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("同步设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.refresh(container: container)
            interval = vm.profile.syncIntervalMinutes
            lastPersistedInterval = vm.profile.syncIntervalMinutes
            loaded = true
        }
        // 观察 SyncManager 的同步阶段（含后台 / 自动 / 登录后初始同步），实时刷新按钮与状态文本。
        .onReceive(container.syncManager.$syncState) { state in
            vm.syncState = state
        }
        .onReceive(container.syncManager.$status) { status in
            vm.syncStatus = status
            vm.lastSyncError = status.lastSyncError
        }
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func saveInterval(_ value: Int) async {
        let ok = await vm.saveProfile(UserProfilePatch(syncIntervalMinutes: value), container: container)
        if ok {
            let persisted = vm.profile.syncIntervalMinutes
            lastPersistedInterval = persisted
            container.rescheduleBackgroundRefresh()
            savedMessage = persisted == 0 ? "已关闭自动同步" : "同步间隔已设为 \(persisted) 分钟"
        } else {
            interval = lastPersistedInterval
            savedMessage = "保存失败，请稍后重试"
        }
    }
}
