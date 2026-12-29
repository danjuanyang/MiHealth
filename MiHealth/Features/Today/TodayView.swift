import SwiftUI
import Combine

/// 今日页：日期切换 + 每日总览的 Liquid Glass 卡片列表。
struct TodayView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = TodayViewModel()
    @State private var showReport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    dateBar
                    content
                }
                .padding(.horizontal, 16)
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
            HStack(spacing: 12) {
                Button {
                    viewModel.selectPreviousDay()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("前一天")

                Spacer(minLength: 0)

                VStack(spacing: 2) {
                    Text(viewModel.selectedDate)
                        .font(.headline.monospacedDigit())
                    Text(viewModel.isTodaySelected ? "今天" : "历史日期")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                if !viewModel.isTodaySelected {
                    Button("今日") {
                        viewModel.selectToday()
                    }
                    .font(.caption.weight(.semibold))
                }

                Button {
                    viewModel.selectNextDay()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 32, height: 32)
                }
                .disabled(!viewModel.canSelectNextDay())
                .accessibilityLabel("后一天")
            }
        }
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
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task {
                    await viewModel.syncAndLoad(container: container)
                }
            } label: {
                if viewModel.syncing {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(viewModel.syncing)
            .accessibilityLabel("同步")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("报告", systemImage: "doc.text") {
                showReport = true
            }
        }
    }
}
