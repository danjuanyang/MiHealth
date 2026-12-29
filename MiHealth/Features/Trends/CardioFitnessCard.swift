import SwiftUI
import Foundation

/// 心肺适能卡片：VO₂max、评级、体能年龄/差值、校准方法、常模范围与逐次训练趋势折线。
struct CardioFitnessCard: View {
    let cardioFitness: CardioFitnessResult
    let series: [CardioFitnessTrendPoint]

    var body: some View {
        GlassCard {
            CardTitle(
                title: "心肺适能",
                systemImage: "heart.text.square",
                trailing: methodLabel(cardioFitness.method)
            )

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(cardioFitness.vo2Max.map { TodayFormat.double($0) } ?? "—")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text("ml/kg/min VO₂max")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let rating = cardioFitness.rating {
                    Text(ratingLabel(rating))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(ratingColor(rating).opacity(0.18), in: Capsule())
                        .foregroundStyle(ratingColor(rating))
                }
            }

            if cardioFitness.vo2Max == nil {
                Text("完成有效户外跑步（或快走）校准后生成心肺适能估算。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // 常模范围条
            Vo2NormBar(vo2Max: cardioFitness.vo2Max, range: cardioFitness.normRange)

            // 体能年龄
            HStack(spacing: 12) {
                statItem("体能年龄", cardioFitness.fitnessAge.map { "\($0) 岁" } ?? "—")
                statItem("实际年龄", "\(cardioFitness.actualAge) 岁")
                statItem(
                    "年龄差",
                    cardioFitness.ageDelta.map { (v: Int) -> String in
                        if v == 0 { return "0 岁" }
                        return v < 0 ? "年轻 \(abs(v)) 岁" : "年长 \(v) 岁"
                    } ?? "—"
                )
                statItem("校准次数", "\(cardioFitness.calibratedRunsCount) 次")
            }

            // 校准细节
            VStack(alignment: .leading, spacing: 2) {
                Text("最大心率 \(TodayFormat.double(cardioFitness.maxHrUsed, decimals: 0)) bpm · 静息心率 "
                     + (cardioFitness.restingHrUsed.map { TodayFormat.double($0, decimals: 0) + " bpm" } ?? "—"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let hilly = cardioFitness.excludedHillyWorkoutsCount, hilly > 0 {
                    Text("山地/坡度排除 \(hilly) 次")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let heat = cardioFitness.heatAdjustedRunsCount, heat > 0 {
                    Text("高温/高湿补偿 \(heat) 次")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if !series.isEmpty {
                Divider()
                Text("逐次训练 VO₂max")
                    .font(.subheadline.weight(.medium))
                CardioFitnessSeriesChart(series: series)
                Text("实线为平滑 VO₂max，圆点为单次估算 · 共 \(series.count) 次")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func statItem(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ratingLabel(_ rating: CardioFitnessRating) -> String {
        switch rating {
        case .superior: return "优秀"
        case .excellent: return "很好"
        case .good: return "良好"
        case .fair: return "一般"
        case .poor: return "偏弱"
        }
    }

    private func ratingColor(_ rating: CardioFitnessRating) -> Color {
        switch rating {
        case .superior: return .green
        case .excellent: return .teal
        case .good: return .blue
        case .fair: return .orange
        case .poor: return .red
        }
    }

    private func methodLabel(_ method: CardioFitnessMethod) -> String {
        switch method {
        case .runningCalibrated: return "跑步校准"
        case .walkingCalibrated: return "步行校准"
        case .insufficient: return "数据不足"
        }
    }
}

/// VO₂max 常模范围条：按 fair/good/excellent/superior 阈值分段并在当前值处显示标记。
struct Vo2NormBar: View {
    let vo2Max: Double?
    let range: Vo2NormRange

    private var domainLower: Double {
        range.fairMin * 0.5
    }

    private var domainUpper: Double {
        let base = max(range.superiorMin * 1.15, 10)
        return max(base, (vo2Max ?? 0) * 1.05)
    }

    private func xFor(_ v: Double, width: CGFloat) -> CGFloat {
        let span = max(1, domainUpper - domainLower)
        let frac = max(0, min(1, (v - domainLower) / span))
        return CGFloat(frac) * width
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    // 分段色带
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.red.opacity(0.35))
                            .frame(width: xFor(range.fairMin, width: w))
                        Rectangle().fill(Color.orange.opacity(0.35))
                            .frame(width: max(0, xFor(range.goodMin, width: w) - xFor(range.fairMin, width: w)))
                        Rectangle().fill(Color.blue.opacity(0.35))
                            .frame(width: max(0, xFor(range.excellentMin, width: w) - xFor(range.goodMin, width: w)))
                        Rectangle().fill(Color.teal.opacity(0.35))
                            .frame(width: max(0, xFor(range.superiorMin, width: w) - xFor(range.excellentMin, width: w)))
                        Rectangle().fill(Color.green.opacity(0.45))
                            .frame(width: max(0, w - xFor(range.superiorMin, width: w)))
                    }
                    .clipShape(Capsule())

                    // 常模中位数刻度
                    Rectangle()
                        .fill(Color.secondary)
                        .frame(width: 1.5, height: 14)
                        .offset(x: max(0, xFor(range.normMid, width: w) - 0.75))

                    // 当前值标记
                    if let vo2 = vo2Max {
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .offset(x: max(0, min(w - 10, xFor(vo2, width: w) - 5)))
                    }
                }
            }
            .frame(height: 14)

            HStack(spacing: 0) {
                Text("偏弱").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("一般 ≥\(TodayFormat.double(range.fairMin, decimals: 0))")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("良好 ≥\(TodayFormat.double(range.goodMin, decimals: 0))")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("很好 ≥\(TodayFormat.double(range.excellentMin, decimals: 0))")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("优秀 ≥\(TodayFormat.double(range.superiorMin, decimals: 0))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
