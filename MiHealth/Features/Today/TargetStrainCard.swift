import SwiftUI

/// 目标负荷卡片：目标区间 + 当前进度条 + 进度状态 + 建议文案 + 调整徽标。
struct TargetStrainCard: View {
    let target: TargetStrainGuidance

    var body: some View {
        GlassCard {
            HStack(spacing: 6) {
                Image(systemName: "target")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("目标负荷").font(.headline)
                Spacer(minLength: 0)
                loadAdjustmentBadge(target.loadAdjustment)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(TodayFormat.percent(target.minPct, decimals: 0))–\(TodayFormat.percent(target.maxPct, decimals: 0))")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("指数 \(TodayFormat.double(target.minIndex))–\(TodayFormat.double(target.maxIndex))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("当前 \(TodayFormat.percent(target.currentPct, decimals: 1))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(TodayStyle.progressColor(target.progressStatus))
                    .lineLimit(1)
            }

            targetBar

            HStack(spacing: 6) {
                Text(progressLabel(target.progressStatus))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TodayStyle.progressColor(target.progressStatus))
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(.secondary)
                Text(adviceLabel(target.adviceCode))
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
    }

    /// 0–100% 刻度上的目标区间高亮与当前值游标。
    private var targetBar: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.2))
                Capsule()
                    .fill(Color.green.opacity(0.35))
                    .frame(width: w * CGFloat(clamp(target.maxPct) - clamp(target.minPct)))
                    .offset(x: w * CGFloat(clamp(target.minPct)))
                Circle()
                    .fill(TodayStyle.progressColor(target.progressStatus))
                    .frame(width: 12, height: 12)
                    .offset(x: max(0, min(w - 12, w * CGFloat(clamp(target.currentPct)) - 6)))
            }
            .frame(height: 12)
        }
        .frame(height: 12)
    }

    private func clamp(_ pct: Double) -> Double {
        guard pct.isFinite else { return 0 }
        return max(0, min(1, pct / 100.0))
    }

    private func progressLabel(_ s: TargetProgressStatus) -> String {
        switch s {
        case .below: return "未达标"
        case .inZone: return "区间内"
        case .above: return "超目标"
        }
    }

    private func adviceLabel(_ code: TargetAdviceCode) -> String {
        switch code {
        case .greenPush: return "积极推进"
        case .greenBoost: return "状态很好可加量"
        case .yellowSteady: return "保持稳态"
        case .redRecover: return "优先恢复"
        case .healthAlertRest: return "异常警示，休息为主"
        case .cappedOverreach: return "负荷过高已封顶"
        case .inZoneDone: return "今日达标"
        case .aboveTarget: return "超过目标"
        case .calibratingModerate: return "校准期适度活动"
        case .awaitingSleep: return "等待睡眠数据"
        }
    }

    @ViewBuilder
    private func loadAdjustmentBadge(_ adj: TargetLoadAdjustment) -> some View {
        switch adj {
        case .none:
            EmptyView()
        case .boost:
            Text("加量")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.18), in: Capsule())
                .foregroundStyle(.green)
        case .capped:
            Text("已封顶")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.18), in: Capsule())
                .foregroundStyle(.orange)
        }
    }
}

private extension TodayStyle {
    static func progressColor(_ s: TargetProgressStatus) -> Color {
        switch s {
        case .below: return .yellow
        case .inZone: return .green
        case .above: return .red
        }
    }
}
