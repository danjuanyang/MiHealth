import SwiftUI
import Foundation
import Charts

/// 趋势页指标定义：每个指标包含中文名、图标、颜色、取值闭包、格式化与变化量计算方式。
struct TrendMetricSpec: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let color: Color
    /// 从趋势点取值；nil 表示当日缺失（折线跳过该点）。
    let value: (TrendPoint) -> Double?
    /// 数值格式化（最新值展示）。
    let format: (Double) -> String
    /// 变化量格式化（首末差）。
    let formatDelta: (Double) -> String

    static let all: [TrendMetricSpec] = [
        TrendMetricSpec(
            id: "recovery",
            title: "恢复度",
            systemImage: "heart.circle",
            color: .green,
            value: { $0.recoveryScore.map { Double($0) } },
            format: { "\(Int($0.rounded()))" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) }
        ),
        TrendMetricSpec(
            id: "hrv",
            title: "HRV",
            systemImage: "waveform.path.ecg",
            color: .teal,
            value: { $0.hrvMs },
            format: { TodayFormat.double($0) + " ms" },
            formatDelta: { TodayFormat.signedDouble($0) + " ms" }
        ),
        TrendMetricSpec(
            id: "rhr",
            title: "静息心率",
            systemImage: "heart.fill",
            color: .red,
            value: { $0.restingHrBpm.map { Double($0) } },
            format: { "\(Int($0.rounded())) bpm" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) + " bpm" }
        ),
        TrendMetricSpec(
            id: "sleepScore",
            title: "睡眠分数",
            systemImage: "moon.zzz",
            color: .indigo,
            value: { $0.sleepScore.map { Double($0) } },
            format: { "\(Int($0.rounded())) 分" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) + " 分" }
        ),
        TrendMetricSpec(
            id: "sleepDuration",
            title: "睡眠时长",
            systemImage: "bed.double",
            color: .purple,
            value: { Double($0.sleepDurationMin) },
            format: { TodayFormat.compactMinutes($0) },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) + " 分" }
        ),
        TrendMetricSpec(
            id: "spo2",
            title: "血氧",
            systemImage: "lungs.fill",
            color: .blue,
            value: { $0.spo2Avg },
            format: { TodayFormat.double($0) + "%" },
            formatDelta: { TodayFormat.signedDouble($0) + "%" }
        ),
        TrendMetricSpec(
            id: "steps",
            title: "步数",
            systemImage: "figure.walk",
            color: .orange,
            value: { Double($0.steps) },
            format: { "\(Int($0.rounded()))" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) }
        ),
        TrendMetricSpec(
            id: "activeCalories",
            title: "活动热量",
            systemImage: "flame.fill",
            color: .pink,
            value: { Double($0.activeCalories) },
            format: { "\(Int($0.rounded())) kcal" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) + " kcal" }
        ),
        TrendMetricSpec(
            id: "strain",
            title: "负荷",
            systemImage: "bolt.fill",
            color: .yellow,
            value: { $0.strainPct },
            format: { TodayFormat.double($0, decimals: 0) + "%" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) + "%" }
        ),
        TrendMetricSpec(
            id: "stress",
            title: "压力",
            systemImage: "brain.head.profile",
            color: .mint,
            value: { $0.stressAvg.map { Double($0) } },
            format: { "\(Int($0.rounded()))" },
            formatDelta: { TodayFormat.signedDouble($0, decimals: 0) }
        ),
    ]
}

/// 单个指标的第一步/最后一步有效值变化（首末差）；无有效值时 nil。
struct TrendMetricSummary {
    let latest: Double?
    let latestDate: String?
    let delta: Double?
    let first: Double?
    let last: Double?
    let validCount: Int

    init(points: [TrendPoint], spec: TrendMetricSpec) {
        var values: [(date: String, value: Double)] = []
        for p in points {
            if let v = spec.value(p), v.isFinite {
                values.append((p.date, v))
            }
        }
        self.validCount = values.count
        self.first = values.first?.value
        self.last = values.last?.value
        self.latest = values.last?.value
        self.latestDate = values.last?.date
        if let f = values.first?.value, let l = values.last?.value, values.count >= 2 {
            self.delta = l - f
        } else {
            self.delta = nil
        }
    }
}

/// 可复用的指标趋势折线图（Swift Charts `LineMark`，nil 点跳过）。
struct MetricTrendChart: View {
    let points: [TrendPoint]
    let spec: TrendMetricSpec
    var height: CGFloat = 64

    private struct SeriesPoint: Identifiable {
        let id: Int
        let date: String
        let value: Double
    }

    /// 绘图数据：只保留有效点，按原始顺序保留日期。
    private var series: [SeriesPoint] {
        points.enumerated().compactMap { pair -> SeriesPoint? in
            guard let v = spec.value(pair.element), v.isFinite else { return nil }
            return SeriesPoint(id: pair.offset, date: pair.element.date, value: v)
        }
    }

    var body: some View {
        if series.count < 2 {
            Text(series.isEmpty ? "暂无数据" : "数据不足")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .center)
        } else {
            Chart {
                ForEach(series) { item in
                    LineMark(
                        x: .value("日期", item.date),
                        y: .value(spec.title, item.value)
                    )
                    .foregroundStyle(spec.color)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(height: height)
        }
    }
}

/// 趋势指标卡片：标题 + 最新值 + 首末变化 + 小折线图。
struct TrendMetricCard: View {
    let spec: TrendMetricSpec
    let points: [TrendPoint]
    /// 恢复度卡片展示最新区间标签。
    var zoneLabel: String? = nil
    var zoneColor: Color? = nil

    private var summary: TrendMetricSummary {
        TrendMetricSummary(points: points, spec: spec)
    }

    var body: some View {
        let s = summary
        GlassCard {
            HStack(spacing: 6) {
                Image(systemName: spec.systemImage)
                    .font(.caption)
                    .foregroundStyle(spec.color)
                Text(spec.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(s.latest.map { spec.format($0) } ?? "—")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let zoneLabel = zoneLabel, let zoneColor = zoneColor {
                    Text(zoneLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(zoneColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(zoneColor)
                }
                Spacer(minLength: 0)
            }

            MetricTrendChart(points: points, spec: spec)

            HStack(spacing: 4) {
                if let delta = s.delta {
                    Text("首末 \(spec.formatDelta(delta))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(s.validCount == 0 ? "无有效数据" : "\(s.validCount) 天有效")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let date = s.latestDate {
                    Text(String(date.suffix(5)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 心肺适能趋势折线图（`CardioFitnessTrendPoint` 序列；平滑 VO2 与单次估算）。
struct CardioFitnessSeriesChart: View {
    let series: [CardioFitnessTrendPoint]

    var body: some View {
        if series.isEmpty {
            Text("暂无心肺适能趋势数据")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(series, id: \.startTime) { p in
                    LineMark(
                        x: .value("日期", p.date),
                        y: .value("平滑 VO₂max", p.smoothedVo2)
                    )
                    .foregroundStyle(.teal)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    PointMark(
                        x: .value("日期", p.date),
                        y: .value("单次估算", p.estimatedVo2)
                    )
                    .foregroundStyle(.teal.opacity(0.45))
                    .symbolSize(14)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 120)
        }
    }
}
