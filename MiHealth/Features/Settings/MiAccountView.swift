import SwiftUI
import Combine

/// 小米账号页：登录状态、脱敏账号、区域、设备型号、同步状态与立即同步 / 重新登录 / 退出登录。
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
                deviceSection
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
                        Label("登录小米账号", systemImage: "person.crop.circle.badge.plus")
                    }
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

    @ViewBuilder
    private var accountSection: some View {
        Section("账号") {
            labeledRow("账号", SettingsViewModel.maskedAccount(vm.miUserId))
            labeledRow("区域", "\(SettingsViewModel.regionDisplayName(vm.miRegion))（\(vm.miRegion.isEmpty ? "—" : vm.miRegion)）")
        }
    }

    @ViewBuilder
    private var deviceSection: some View {
        Section("设备") {
            labeledRow("型号", deviceModelText)
        }
    }

    private var deviceModelText: String {
        if let raw = vm.syncStatus.deviceModel, !raw.isEmpty {
            return resolveWearableModelName(raw) ?? raw
        }
        return "—"
    }

    @ViewBuilder
    private var syncSection: some View {
        Section("同步") {
            labeledRow(
                "状态",
                SettingsViewModel.syncStatusLabel(vm.syncStatus.lastSyncStatus),
                valueColor: syncStatusColor
            )
            if let phaseText = SettingsViewModel.syncPhaseDescription(vm.syncState) {
                labeledRow("当前阶段", phaseText)
            }
            labeledRow("上次成功时间", SettingsViewModel.formatDateTime(vm.syncStatus.lastSyncAt, timeZone: container.timeZone()))
            if vm.syncStatus.consecutiveFailures > 0 {
                labeledRow("连续失败次数", "\(vm.syncStatus.consecutiveFailures)", valueColor: .orange)
            }
            if vm.syncStatus.authExpired {
                labeledRow("登录状态", "登录已过期，请重新登录", valueColor: .red)
            }
            if let error = vm.lastSyncError ?? vm.syncStatus.lastSyncError, !error.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("上次错误").font(.subheadline).foregroundStyle(.secondary)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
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

    @ViewBuilder
    private var actionSection: some View {
        Section {
            Button {
                actionError = nil
                Task { await vm.syncNow(container: container) }
            } label: {
                HStack {
                    if isSyncing {
                        ProgressView().padding(.trailing, 6)
                    }
                    Text(syncButtonTitle)
                }
            }
            .disabled(isSyncing)

            Button {
                actionError = nil
                showLoginSheet = true
            } label: {
                Label("重新登录", systemImage: "arrow.triangle.2.circlepath.circle")
            }

            Button(role: .destructive) {
                showLogoutConfirm = true
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
            }
        }
    }

    private func labeledRow(_ title: String, _ value: String, valueColor: Color = .secondary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(valueColor)
        }
    }
}
