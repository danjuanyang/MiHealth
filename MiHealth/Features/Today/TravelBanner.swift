import SwiftUI

/// 跨时区调整横幅（`travelStatus.active` 时显示在今日页顶部）。
struct TravelBanner: View {
    let travel: TravelStatusResult

    var body: some View {
        GlassCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "airplane.departure")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("跨时区调整中")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(directionText)
                        .font(.subheadline)
                    Text(adaptationText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let transitionDate = travel.transitionDate,
                       let daysSince = travel.daysSinceArrival {
                        Text("到达 \(transitionDate) · 已过 \(daysSince) 天")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text("调整期间恢复度已启用跨时区保护（负向 HRV/静息心率偏差按 0.65x 阻尼）。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var directionText: String {
        let dir = travel.direction == TravelDirection.eastward ? "东行" : "西行"
        let hours = abs(travel.circadianShiftHours ?? 0)
        return "\(dir) \(TodayFormat.double(hours)) 小时"
    }

    private var adaptationText: String {
        "预计恢复 \(travel.estimatedAdaptationDays ?? 0) 天（剩余 \(travel.remainingAdaptationDays ?? 0) 天）"
    }
}
