import SwiftUI
import Foundation
import Combine

/// 趋势页：范围分段选择 + 指标卡片网格（小折线 + 最新值 + 变化）+ 心肺适能 + 压力×HRV 关联
/// + 训练负荷 + 多期对比。
struct TrendsView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = TrendsViewModel()

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    rangePicker
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .navigationTitle("趋势")
            .task(id: viewModel.days) {
                await viewModel.load(container: container)
            }
            .refreshable {
                await viewModel.refresh(container: container)
            }
            // 数据版本变化（同步完成 / 清库 / 设置修改）时自动重新加载。
            .onReceive(container.syncManager.$dataVersion.dropFirst()) { _ in
                Task { await viewModel.load(container: container) }
            }
        }
    }

    // MARK: - 范围选择

    private var rangePicker: some View {
        Picker("范围", selection: $viewModel.days) {
            ForEach(TrendsViewModel.rangeOptions, id: \.self) { d in
                Text("\(d) 天").tag(d)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("趋势范围")
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let response = viewModel.response {
            if let message = viewModel.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            summaryHeader(response)
            metricGrid(response)
            CardioFitnessCard(
                cardioFitness: response.cardioFitness,
                series: response.cardioFitnessSeries ?? []
            )
            StressHrvCard(
                correlation: response.stressHrvCorrelation,
                source: response.stressSource
            )
            TrainingLoadCard(trainingLoad: response.trainingLoad)
            ComparisonCard(comparison: response.periodComparison)
        } else if viewModel.loading {
            ProgressView()
                .padding(.top, 40)
        } else if let message = viewModel.errorMessage {
            ContentUnavailableView(
                "无法加载",
                systemImage: "chart.xyaxis.line",
                description: Text(message)
            )
            .padding(.top, 20)
        } else {
            ContentUnavailableView(
                "暂无趋势数据",
                systemImage: "chart.xyaxis.line",
                description: Text("同步并积累多日数据后显示趋势。")
            )
            .padding(.top, 20)
        }
    }

    private func summaryHeader(_ response: TrendsResponse) -> some View {
        GlassCard {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("近 \(response.days) 天")
                    .font(.headline)
                Spacer(minLength: 0)
                Text("截至 \(viewModel.endDate)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                headerStat(
                    "HRV 基线",
                    response.hrvBaselineMean.map { TodayFormat.double($0) + " ms" } ?? "—"
                )
                headerStat(
                    "静息心率基线",
                    response.rhrBaselineMean.map { TodayFormat.double($0, decimals: 0) + " bpm" } ?? "—"
                )
                headerStat(
                    "日均活动热量",
                    response.avgActiveCalories.map { "\($0) kcal" } ?? "—"
                )
                headerStat(
                    "日均压力",
                    response.avgStress.map { "\($0)" } ?? "—"
                )
            }
        }
    }

    private func headerStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metricGrid(_ response: TrendsResponse) -> some View {
        let points = response.points
        let zone = latestRecoveryZone(points)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(TrendMetricSpec.all) { spec in
                TrendMetricCard(
                    spec: spec,
                    points: points,
                    zoneLabel: spec.id == "recovery" ? zone.label : nil,
                    zoneColor: spec.id == "recovery" ? zone.color : nil
                )
            }
        }
    }

    /// 最新一个有效恢复度点的区间（用于恢复度卡片标签）。
    private func latestRecoveryZone(_ points: [TrendPoint]) -> (label: String?, color: Color?) {
        guard let p = points.last(where: { $0.recoveryScore != nil }) else {
            return (label: nil, color: nil)
        }
        return (
            label: TodayStyle.recoveryZoneLabel(p.recoveryZone),
            color: TodayStyle.recoveryZoneColor(p.recoveryZone)
        )
    }
}
