import SwiftUI
import Combine

/// 今日页：日期切换 + 同步入口 + 每日总览的 Liquid Glass 卡片列表。
struct TodayView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = TodayViewModel()
    @State private var showReport = false
    /// 订阅同步阶段用于按钮文案（如「回填 60 天…」）。
    @State private var syncState: SyncState = SyncState()

    private var isSyncing: Bool {
        viewModel.syncing || container.syncManager.isSyncing || syncState.syncing
    }

    private var syncButtonTitle: String {
        SettingsViewModel.syncButtonTitle(syncing: isSyncing, state: syncState)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 14) {
                    dateBar
                    syncButton
                    content
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .navigationTitle("今日")
            .toolbar { toolbarContent }
            .task {
                await viewModel.load(container: container)
            }
            .refreshable {
                await viewModel.syncAndLoad(container: container)
            }
            .onChange(of: viewModel.selectedDate) { _, _ in
                Task { await viewModel.load(container: container) }
            }
            .onReceive(container.syncManager.$syncState) { state in
                syncState = state
            }
            // 数据版本变化（同步完成 / 清库 / 设置修改）时自动重新加载，避免展示过期数据。
            .onReceive(container.syncManager.$dataVersion.dropFirst()) { _ in
                Task { await viewModel.load(container: container) }
            }
            .sheet(isPresented: $showReport) {
                // sheet 位于新视图层级，需显式重新注入容器。
                ReportView()
                    .environmentObject(container)
            }
        }
    }

    // MARK: - 日期栏

    private var dateBar: some View {
        GlassCard {
            HStack(spacing: 8) {
                dateStepButton(systemImage: "chevron.left", label: "前一天", disabled: false) {
                    viewModel.selectPreviousDay()
                }

                Spacer(minLength: 4)

                VStack(spacing: 2) {
                    Text(viewModel.selectedDate)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel("所选日期 \(viewModel.selectedDate)")
                    Text(viewModel.isTodaySelected ? "今天" : "历史日期")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                dateStepButton(
                    systemImage: "chevron.right",
                    label: "后一天",
                    disabled: !viewModel.canSelectNextDay()
                ) {
                    viewModel.selectNextDay()
                }
            }

            if !viewModel.isTodaySelected {
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        viewModel.selectToday()
                    } label: {
                        Label("回到今天", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到今天")
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func dateStepButton(
        systemImage: String,
        label: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(label)
    }

    // MARK: - 同步入口

    private var syncButton: some View {
        Button {
            Task { await viewModel.syncAndLoad(container: container) }
        } label: {
            HStack(spacing: 8) {
                if isSyncing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                Text(syncButtonTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isSyncing)
        .accessibilityLabel(syncButtonTitle)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let overview = viewModel.overview {
            if overview.travelStatus.active {
                TravelBanner(travel: overview.travelStatus)
            }
            RecoveryCard(recovery: overview.recovery, hrvStatus: viewModel.hrvStatus)
            HealthRadarCard(monitor: overview.healthMonitor)
            TargetStrainCard(target: overview.targetStrain)
            StrainCard(
                strain: overview.strain,
                heartRateSeries: overview.heartRateSeries,
                hourlySteps: overview.hourlyStepsSeries
            )
            SleepCard(sleep: overview.sleep, stages: overview.sleepStages)
            StressCard(
                stress: overview.stress,
                series: overview.stressSeries,
                correlation: viewModel.stressHrvCorrelation
            )
            EnergyCard(
                bmrCalories: overview.bmrCalories,
                activeCalories: overview.activeCalories,
                totalCalories: overview.totalCalories,
                caloriesSource: overview.caloriesSource,
                steps: overview.steps,
                stepGoal: overview.stepGoal
            )
            if let comparison = viewModel.comparison {
                ComparisonCard(comparison: comparison)
            }
        } else if !viewModel.loading {
            if let message = viewModel.errorMessage {
                ContentUnavailableView(
                    "无法加载",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text(message)
                )
            } else {
                ContentUnavailableView("暂无数据", systemImage: "heart")
            }
        } else {
            ProgressView()
                .padding(.top, 40)
        }

        if let message = viewModel.errorMessage, viewModel.overview != nil {
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // 同步统一走页面内带文字的「立即同步」按钮，导航栏仅保留「报告」入口。
        ToolbarItem(placement: .topBarTrailing) {
            Button("报告", systemImage: "doc.text") {
                showReport = true
            }
        }
    }
}
