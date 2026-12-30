import SwiftUI
import Foundation

/// 今日页数值格式化辅助（所有卡片共享；nil / 非有限值统一显示 "—"）。
enum TodayFormat {
    /// 保留指定小数位的数值文本；nil / 非有限值返回 "—"。
    static func double(_ v: Double?, decimals: Int = 1) -> String {
        guard let v = v, v.isFinite else { return "—" }
        return String(format: "%.\(decimals)f", v)
    }

    /// 带符号数值（+1.2 / -1.2 / 0.0）。
    static func signedDouble(_ v: Double?, decimals: Int = 1) -> String {
        guard let v = v, v.isFinite else { return "—" }
        if v == 0 { return String(format: "%.\(decimals)f", 0.0) }
        let absText = String(format: "%.\(decimals)f", abs(v))
        return (v > 0 ? "+" : "-") + absText
    }

    /// 带符号百分比（+5% / -3% / 0%）。
    static func signedPct(_ v: Double?, decimals: Int = 0) -> String {
        guard let v = v, v.isFinite else { return "—" }
        if v == 0 { return String(format: "%.\(decimals)f%%", 0.0) }
        let absText = String(format: "%.\(decimals)f", abs(v))
        return (v > 0 ? "+" : "-") + absText + "%"
    }

    /// 百分比（0–100 刻度数值加 % 后缀）。
    static func percent(_ v: Double?, decimals: Int = 0) -> String {
        guard let v = v, v.isFinite else { return "—" }
        return String(format: "%.\(decimals)f%%", v)
    }

    /// 进度比例（0…1，1 表示 100%）→ 取整百分比文本；超过上限时封顶，避免出现多位小数。
    static func progressPercent(_ fraction: Double, cap: Double = 999, decimals: Int = 0) -> String {
        guard fraction.isFinite else { return "—" }
        let pct = max(0, min(cap, (fraction * 100).rounded()))
        return percent(pct, decimals: decimals)
    }

    /// 整数百分比（`Int` 字段直接取整显示，如 `36%`）。
    static func intPercent(_ v: Int) -> String {
        "\(v)%"
    }

    /// 保留一位小数并去掉多余的 `.0`（如步数 `5000` → `5`、`5500` → `5.5`），用于目标步数摘要。
    static func compactNumber(_ v: Int) -> String {
        let k = Double(v) / 1000.0
        if abs(k - k.rounded()) < 0.001 { return "\(Int(k.rounded()))" }
        return String(format: "%.1f", k)
    }

    /// 分钟转「X 小时 Y 分」（用于睡眠时长/睡眠债）。
    static func minutes(_ min: Int?) -> String {
        guard let min = min else { return "—" }
        let h = min / 60
        let m = min % 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(m) 分"
    }

    /// 紧凑分钟文本（对比表用）："8时0分" / "45分"。
    static func compactMinutes(_ min: Double?) -> String {
        guard let min = min, min.isFinite else { return "—" }
        let total = Int(min.rounded())
        let h = total / 60
        let m = total % 60
        if h > 0 { return "\(h)时\(m)分" }
        return "\(m)分"
    }

    /// epoch 秒 → 本地 HH:mm；优先使用记录自身 UTC 偏移，缺失/越界时回退给定时区。
    static func clock(
        _ ts: Int?,
        tzOffsetMin: Int?,
        fallbackTimeZone: String = TimeZone.current.identifier
    ) -> String {
        guard let ts = ts else { return "—" }
        let mins = TimeUtil.getLocalMinutesWithOffset(
            ts, tzOffsetMin: tzOffsetMin, timeZone: fallbackTimeZone
        )
        let h = (mins / 60) % 24
        let m = mins % 60
        return String(format: "%02d:%02d", h, m)
    }
}

/// 今日页语义颜色与文案映射。
enum TodayStyle {
    static func recoveryZoneColor(_ zone: String) -> Color {
        switch zone {
        case "green": return .green
        case "yellow": return .yellow
        case "red": return .red
        default: return .gray
        }
    }

    static func recoveryZoneLabel(_ zone: String) -> String {
        switch zone {
        case "green": return "绿区"
        case "yellow": return "黄区"
        case "red": return "红区"
        case "calibrating": return "校准中"
        case "pending": return "待数据"
        default: return zone
        }
    }

    static func severityColor(_ severity: HealthSignalSeverity) -> Color {
        switch severity {
        case .normal: return .green
        case .elevated: return .yellow
        case .alert: return .red
        case .noData: return .gray
        }
    }

    static func healthStatusColor(_ status: HealthMonitorStatus) -> Color {
        switch status {
        case .normal: return .green
        case .watch: return .yellow
        case .alert: return .red
        case .calibrating: return .gray
        }
    }

    static func healthStatusLabel(_ status: HealthMonitorStatus) -> String {
        switch status {
        case .normal: return "正常"
        case .watch: return "留意"
        case .alert: return "建议减量"
        case .calibrating: return "校准中"
        }
    }

    static func sentimentColor(_ sentiment: ComparisonSentiment) -> Color {
        switch sentiment {
        case .positive: return .green
        case .negative: return .red
        case .neutral: return .gray
        }
    }

    static func sentimentArrow(_ sentiment: ComparisonSentiment) -> String {
        switch sentiment {
        case .positive: return "▲"
        case .negative: return "▼"
        case .neutral: return "•"
        }
    }
}

/// 卡片标题行。
struct CardTitle: View {
    let title: String
    var systemImage: String? = nil
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage = systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(title).font(.headline)
            Spacer(minLength: 0)
            if let trailing = trailing {
                Text(trailing).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// 单值横向进度条（value 为 0…1，超出范围自动截断）。
struct MetricBar: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.2))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat(clamped))
            }
        }
        .frame(height: 6)
    }

    private var clamped: Double {
        guard value.isFinite else { return 0 }
        return max(0, min(1, value))
    }
}

/// 多段堆叠条（睡眠分期占比等）。
struct SegmentBar: View {
    struct Segment: Identifiable {
        let id: Int
        let value: Double
        let color: Color
    }

    let segments: [Segment]

    var body: some View {
        GeometryReader { geo in
            let total = segments.reduce(0.0) { $0 + max(0, $1.value.isFinite ? $1.value : 0) }
            HStack(spacing: 0) {
                if total > 0 {
                    ForEach(segments) { seg in
                        Rectangle()
                            .fill(seg.color)
                            .frame(width: geo.size.width * CGFloat(max(0, seg.value.isFinite ? seg.value : 0) / total))
                    }
                } else {
                    Rectangle().fill(Color.gray.opacity(0.2))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
    }
}

/// 图例圆点 + 文本。
struct LegendDot: View {
    let color: Color
    let label: String
    var value: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label + (value.map { " \($0)" } ?? ""))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}

/// 卡片内指标格：标签与数值均单行显示，窄屏自动缩放，避免换行挤压。
struct MetricTile: View {
    let label: String
    let value: String
    var valueColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor ?? Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 多列指标网格（常见 2 列），用于卡片内并排展示 `MetricTile`。
struct MetricGrid<Content: View>: View {
    let columns: Int
    let content: Content

    init(columns: Int = 2, @ViewBuilder content: () -> Content) {
        self.columns = max(1, columns)
        self.content = content()
    }

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                count: columns
            ),
            alignment: .leading,
            spacing: 10
        ) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
