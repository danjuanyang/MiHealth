import SwiftUI

enum Theme {
    static func zoneColor(_ zone: RecoveryZone) -> Color {
        switch zone {
        case .green: return .green
        case .yellow: return .orange
        case .red: return .red
        case .calibrating, .pending: return .secondary
        }
    }

    static func statusText(_ status: TrainingLoadStatus) -> String {
        switch status {
        case .calibrating: return "校准中"
        case .undertraining: return "负荷偏低"
        case .maintaining: return "维持"
        case .productive: return "有效提升"
        case .overreaching: return "负荷过高"
        }
    }

    static func adviceText(_ code: TargetAdviceCode) -> String {
        switch code {
        case .greenPush: return "状态良好，可正常推进"
        case .greenBoost: return "恢复充分，可适当加量"
        case .yellowSteady: return "保持中等强度"
        case .redRecover: return "恢复不足，建议减量休息"
        case .healthAlertRest: return "优先休息补水"
        case .cappedOverreach: return "负荷偏高，上限已自动收敛"
        case .inZoneDone: return "今日目标已达成"
        case .aboveTarget: return "已超出建议区间"
        case .calibratingModerate: return "基线校准中，建议中等强度"
        case .awaitingSleep: return "等待夜间睡眠数据"
        }
    }

    /// Native Liquid Glass on iOS 26+ (when built with the iOS 26 SDK),
    /// standard translucent material fallback on iOS 17–25.
    struct GlassCard: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16))
            } else {
                content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    static func hourMin(_ ts: Int, tzOffsetMin: Int?) -> String {
        let offset = tzOffsetMin ?? 480
        let d = Date(timeIntervalSince1970: TimeInterval(ts + offset * 60))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
