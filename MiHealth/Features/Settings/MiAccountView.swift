import SwiftUI
import Combine

/// 小米账号页：登录状态、脱敏账号与设备、精简同步状态、立即同步 / 退出登录。
struct MiAccountView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var vm = SettingsViewModel()

    @State private var showLoginSheet: Bool = false
    @State private var showLogoutConfirm: Bool = false
    @State private var actionError: String? = nil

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
            if vm.miConnected {
                accountSection
                syncSection
                actionSection
            } else {
                Section {
                    ContentUnavailableView {
                        Label("未登录", systemImage: "person.crop.circle.badge.questionmark")
                    } description: {
                        Text("登录小米账号后即可同步手环的心率、睡眠、步数、运动与压力数据。")
                    }
                }
                Section {
                    Button {
                        actionError = nil
                        showLoginSheet = true
                    } label: {
                        HStack {
                            Spacer()
                            Label("登录小米账号", systemImage: "person.crop.circle.badge.plus")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
            }

            if let actionError = actionError {
                Section {
                    Text(actionError).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("小米账号")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.refresh(container: container)
        }
        .refreshable {
            await vm.refresh(container: container)
        }
        .onReceive(container.syncManager.$syncState) { state in
            vm.syncState = state
        }
        .onReceive(container.syncManager.$status) { status in
            vm.syncStatus = status
            vm.lastSyncError = status.lastSyncError
        }
        .sheet(isPresented: $showLoginSheet, onDismiss: {
            Task { await vm.refresh(container: container) }
        }) {
            MiLoginView()
                .environmentObject(container)
        }
        .alert("退出登录？", isPresented: $showLogoutConfirm) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                vm.logout(container: container)
                actionError = nil
            }
        } message: {
            Text("退出后将清除小米账号登录凭据，并清空本地健康数据与同步状态。重新登录后可重新同步。")
        }
    }

    // MARK: - 已登录区段

    /// 账号、区域与设备型号合并为一节，减少已登录后的页面占用。
    @ViewBuilder
    private var accountSection: some View {
        Section("账号与设备") {
            labeledRow("账号", SettingsViewModel.maskedAccount(vm.miUserId))
            labeledRow("区域", SettingsViewModel.regionDisplayName(vm.miRegion))
            labeledRow("设备", deviceModelText)
        }
    }

    private var deviceModelText: String {
        if let raw = vm.syncStatus.deviceModel, !raw.isEmpty {
            return resolveWearableModelName(raw) ?? raw
        }
        return "—"
    }

    /// 默认仅展示状态与上次成功时间；阶段 / 失败次数 / 过期 / 错误按条件出现。
    @ViewBuilder
    private var syncSection: some View {
        Section("同步") {
            labeledRow(
                "状态",
                SettingsViewModel.syncStatusLabel(vm.syncStatus.lastSyncStatus),
                valueColor: syncStatusColor
            )
            labeledRow("上次成功时间", SettingsViewModel.formatDateTime(vm.syncStatus.lastSyncAt, timeZone: container.timeZone()))
            if let phaseText = SettingsViewModel.syncPhaseDescription(vm.syncState) {
                labeledRow("当前阶段", phaseText)
            }
            if vm.syncStatus.consecutiveFailures > 0 {
                labeledRow("连续失败次数", "\(vm.syncStatus.consecutiveFailures)", valueColor: .orange)
            }
            if vm.syncStatus.authExpired {
                labeledRow("登录状态", "登录已过期，请重新登录", valueColor: .red)
            }
            if let error = vm.lastSyncError ?? vm.syncStatus.lastSyncError, !error.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("上次错误").foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                }
            }
        }
    }

    private var syncStatusColor: Color {
        switch vm.syncStatus.lastSyncStatus {
        case .ok: return .green
        case .error: return .red
        case .syncing: return .blue
        case .idle: return .secondary
        }
    }

    /// 操作区：主按钮「立即同步」+ 退出登录；重新登录仅在登录过期时作为次级入口出现。
    @ViewBuilder
    private var actionSection: some View {
        Section {
            Button {
                actionError = nil
                Task { await vm.syncNow(container: container) }
            } label: {
                HStack {
                    Spacer()
                    if isSyncing {
                        ProgressView().padding(.trailing, 6)
                    }
                    Text(syncButtonTitle).fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(isSyncing)

            if vm.syncStatus.authExpired {
                Button {
                    actionError = nil
                    showLoginSheet = true
                } label: {
                    Label("重新登录", systemImage: "person.crop.circle.badge.plus")
                }
            }

            Button(role: .destructive) {
                showLogoutConfirm = true
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } footer: {
            if vm.syncStatus.authExpired {
                Text("登录已过期，请先重新登录后再同步。")
            }
        }
    }

    private func labeledRow(_ title: String, _ value: String, valueColor: Color = .secondary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }
}
