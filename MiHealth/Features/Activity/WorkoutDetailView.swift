import SwiftUI
import Foundation

/// 运动详情页：时长/距离/配速/心率、心率区间横向条、训练效果、恢复时间、爬升与天气、
/// VO₂max 单次估算、血氧与热应激等级。
struct WorkoutDetailView: View {
    let summary: WorkoutSummary

    private var w: WorkoutRecord { summary.workout }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                headerCard
                heartRateCard
                zonesCard
                effectCard
                environmentCard
                recoveryAndVo2Card
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle(WorkoutFormat.displayName(w))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - 头部

    private var headerCard: some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: WorkoutFormat.categorySymbol(w.category, sportKey: w.sportKey))
                    .font(.title2)
                    .foregroundStyle(.teal)
                    .frame(width: 44, height: 44)
                    .background(Color.teal.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(WorkoutFormat.displayName(w))
                        .font(.headline)
                    Text("\(summary.date) \(WorkoutFormat.startClock(w))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                bigStat("时长", WorkoutFormat.duration(w.durationSec))
                bigStat("距离", WorkoutFormat.distance(w.distanceM))
                bigStat("配速", WorkoutFormat.pace(w.avgPaceSecPerKm))
            }

            HStack(spacing: 12) {
                bigStat("热量", w.calories.map { "\(Int($0.rounded())) kcal" } ?? "—")
                bigStat("步数", w.steps.map { "\($0)" } ?? "—")
                bigStat("步频", w.avgCadence.map { "\($0) 步/分" } ?? "—")
            }
        }
    }

    // MARK: - 心率

    private var heartRateCard: some View {
        GlassCard {
            CardTitle(title: "心率", systemImage: "heart.fill")
            HStack(spacing: 12) {
                bigStat("平均心率", w.avgHr.map { "\($0) bpm" } ?? "—")
                bigStat("最大心率", w.maxHr.map { "\($0) bpm" } ?? "—")
                bigStat("最小心率", w.minHr.map { "\($0) bpm" } ?? "—")
            }
            if let temp = w.weatherTempC {
                Text("运动时环境温度 \(TodayFormat.double(temp))°C"
                     + (w.weatherHumidityPct.map { " · 湿度 \(TodayFormat.intPercent($0))" } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 心率区间

    private var zonesCard: some View {
        let z = w.zonesSec
        let zones: [(label: String, sec: Int, color: Color)] = [
            ("热身 Z1", z.warmup, .blue),
            ("燃脂 Z2", z.fatBurn, .green),
            ("有氧 Z3", z.aerobic, .yellow),
            ("无氧 Z4", z.anaerobic, .orange),
            ("极限 Z5", z.extreme, .red),
        ]
        let total = zones.reduce(0) { $0 + max(0, $1.sec) }
        let maxSec = max(1, zones.map { max(0, $0.sec) }.max() ?? 1)
        return GlassCard {
            CardTitle(title: "心率区间", systemImage: "chart.bar.fill", trailing: "共 \(WorkoutFormat.duration(total))")
            if total == 0 {
                Text("暂无心率区间数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                SegmentBar(segments: zones.indices.map { idx -> SegmentBar.Segment in
                    SegmentBar.Segment(id: idx, value: Double(max(0, zones[idx].sec)), color: zones[idx].color)
                })
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(zones.indices, id: \.self) { idx in
                        zoneRow(zones[idx], total: total, maxSec: maxSec)
                    }
                }
            }
        }
    }

    private func zoneRow(_ item: (label: String, sec: Int, color: Color), total: Int, maxSec: Int) -> some View {
        let safe = max(0, item.sec)
        return HStack(spacing: 8) {
            Text(item.label)
                .font(.caption2)
                .frame(width: 52, alignment: .leading)
            MetricBar(value: Double(safe) / Double(maxSec), color: item.color)
            Text(WorkoutFormat.duration(item.sec))
                .font(.caption2.monospacedDigit())
                .frame(width: 52, alignment: .trailing)
            Text(TodayFormat.progressPercent(Double(safe) / Double(max(1, total))))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: - 训练效果

    private var effectCard: some View {
        GlassCard {
            CardTitle(title: "训练效果", systemImage: "bolt.heart.fill")
            HStack(spacing: 12) {
                bigStat("有氧效果", TodayFormat.double(w.aerobicEffect))
                bigStat("无氧效果", TodayFormat.double(w.anaerobicEffect))
                bigStat("恢复建议", w.recoveryTimeHours.map { "\($0) 小时" } ?? "—")
            }
            if let aer = w.aerobicEffect {
                MetricBar(value: Double(aer) / 5.0, color: .teal)
            }
        }
    }

    // MARK: - 环境与爬升

    private var environmentCard: some View {
        GlassCard {
            CardTitle(title: "环境与地形", systemImage: "mountain.2.fill")
            HStack(spacing: 12) {
                bigStat("累计爬升", w.elevationGainM.map { "\(Int($0.rounded())) m" } ?? "—")
                bigStat("累计下降", w.elevationLossM.map { "\(Int($0.rounded())) m" } ?? "—")
                bigStat("最高速度", w.maxSpeedKmh.map { TodayFormat.double($0) + " km/h" } ?? "—")
            }
            HStack(spacing: 12) {
                bigStat("温度", w.weatherTempC.map { TodayFormat.double($0) + "°C" } ?? "—")
                bigStat("湿度", w.weatherHumidityPct.map { TodayFormat.intPercent($0) } ?? "—")
                bigStat("露点", w.weatherDewPointC.map { TodayFormat.double($0) + "°C" } ?? "—")
            }
            HStack(spacing: 12) {
                bigStat("热应激", WorkoutFormat.heatStressLabel(summary.heatStressLevel))
                bigStat("步幅", w.avgStrideCm.map { "\($0) cm" } ?? "—")
                bigStat("触地时间", w.avgGroundContactMs.map { "\($0) ms" } ?? "—")
            }
        }
    }

    // MARK: - 恢复与 VO₂

    private var recoveryAndVo2Card: some View {
        GlassCard {
            CardTitle(title: "恢复指标与估算", systemImage: "lungs.fill")
            HStack(spacing: 12) {
                bigStat("单次 VO₂ 估算", summary.vo2MaxEstimate.map { TodayFormat.double($0) } ?? "—")
                bigStat("血氧均值", summary.spo2Avg.map { TodayFormat.percent($0, decimals: 1) } ?? "—")
                bigStat("血氧范围", spo2RangeText)
            }
            if summary.vo2ExcludedByElevation == true {
                Text("本次运动因坡度/海拔被排除在 VO₂max 估算之外。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if summary.vo2HeatAdjusted == true {
                Text("本次 VO₂ 估算已应用高温/高湿补偿。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if summary.vo2MaxEstimate == nil, summary.spo2Avg == nil {
                Text("仅平坦户外跑步/步行且满足配速与心率条件时提供单次 VO₂ 估算；SpO₂ 需运动期间有血氧采样。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var spo2RangeText: String {
        if let minV = summary.spo2Min, let maxV = summary.spo2Max {
            return "\(minV)–\(maxV)%"
        }
        return "—"
    }

    // MARK: - 辅助

    private func bigStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
