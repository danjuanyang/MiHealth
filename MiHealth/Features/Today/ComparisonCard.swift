import SwiftUI

/// 多期对比卡片：今日 vs 7 日均值 vs 30 日均值（9 项指标）。
/// 行渲染复用共享的 `ComparisonListView`（趋势页同样使用）。
struct ComparisonCard: View {
    let comparison: PeriodComparisonResult

    var body: some View {
        GlassCard {
            CardTitle(title: "多期对比", systemImage: "chart.bar.xaxis")
            Text("7 天样本 \(comparison.days7d) 天 · 30 天样本 \(comparison.days30d) 天")
                .font(.caption)
                .foregroundStyle(.secondary)
            ComparisonListView(comparison: comparison)
        }
    }
}
