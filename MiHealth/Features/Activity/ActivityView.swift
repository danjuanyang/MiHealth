import SwiftUI
import Foundation
import Combine

/// 活动页：本周训练负荷 + 分类筛选 chips + 最近 90 天运动列表（点击进入详情）。
struct ActivityView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ActivityViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    WeeklyLoadCard(trainingLoad: viewModel.trainingLoad)
                    categoryChips
                    workoutList
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .navigationTitle("活动")
            .task {
                await viewModel.load(container: container)
            }
            .refreshable {
                await viewModel.load(container: container)
            }
            // 数据版本变化（同步完成 / 清库 / 设置修改）时自动重新加载。
            .onReceive(container.syncManager.$dataVersion.dropFirst()) { _ in
                Task { await viewModel.load(container: container) }
            }
        }
    }

    // MARK: - 分类筛选

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", selected: viewModel.selectedCategory == nil) {
                    viewModel.selectCategory(nil)
                }
                ForEach(viewModel.categories, id: \.self) { category in
                    chip(
                        title: viewModel.categoryDisplayName(category),
                        selected: viewModel.selectedCategory == category
                    ) {
                        viewModel.selectCategory(category)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    selected ? Color.teal.opacity(0.2) : Color.gray.opacity(0.15),
                    in: Capsule()
                )
                .foregroundStyle(selected ? Color.teal : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    // MARK: - 运动列表

    @ViewBuilder
    private var workoutList: some View {
        let items = viewModel.filteredWorkouts
        if viewModel.loading && items.isEmpty && viewModel.workouts.isEmpty {
            ProgressView()
                .padding(.top, 40)
        } else if viewModel.workouts.isEmpty {
            ContentUnavailableView(
                "暂无运动记录",
                systemImage: "figure.run",
                description: Text("最近 90 天没有已同步的运动数据。")
            )
            .padding(.top, 20)
        } else if items.isEmpty {
            ContentUnavailableView("该分类暂无运动记录", systemImage: "figure.run")
                .padding(.top, 20)
        } else {
            ForEach(items.indices, id: \.self) { idx in
                workoutLink(items[idx])
            }
        }

        if let message = viewModel.errorMessage {
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func workoutLink(_ summary: WorkoutSummary) -> some View {
        NavigationLink {
            WorkoutDetailView(summary: summary)
        } label: {
            workoutRow(summary)
        }
        .buttonStyle(.plain)
    }

    private func workoutRow(_ summary: WorkoutSummary) -> some View {
        let w = summary.workout
        return GlassCard {
            HStack(spacing: 12) {
                Image(systemName: WorkoutFormat.categorySymbol(w.category, sportKey: w.sportKey))
                    .font(.title3)
                    .foregroundStyle(.teal)
                    .frame(width: 40, height: 40)
                    .background(Color.teal.opacity(0.15), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(WorkoutFormat.displayName(w))
                            .font(.headline)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(summary.date)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        labeledValue("时长", WorkoutFormat.duration(w.durationSec))
                        labeledValue("距离", WorkoutFormat.distance(w.distanceM))
                        labeledValue("均心率", w.avgHr.map { "\($0)" } ?? "—")
                        labeledValue("有氧效果", TodayFormat.double(w.aerobicEffect))
                    }
                    HStack(spacing: 4) {
                        Text(WorkoutFormat.startClock(w))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let kcal = w.calories {
                            Text("· \(Int(kcal.rounded())) kcal")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func labeledValue(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit())
                .lineLimit(1)
        }
    }
}
