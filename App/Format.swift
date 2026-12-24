import Foundation
import SwiftUI
import MiHealthCore

/// 与原项目 `packages/web/src/lib/format.ts` 和 `workoutMeta.ts` 对应的格式化辅助。
enum Fmt {
    // MARK: - 数字

    /// 等价于 JS 的 `n.toFixed(digits)`（远离零舍入）。
    static func fixed(_ value: Double, _ digits: Int) -> String {
        guard value.isFinite else { return value.isNaN ? "NaN" : (value > 0 ? "Infinity" : "-Infinity") }
        let factor = pow(10.0, Double(digits))
        let scaled = (abs(value) * factor).rounded(.toNearestOrAwayFromZero)
        let negative = value < 0 && scaled != 0
        if digits <= 0 {
            return (negative ? "-" : "") + "\(Int(scaled))"
        }
        let intPart = Int(scaled / factor)
        let frac = Int(scaled.truncatingRemainder(dividingBy: factor))
        let fracText = String(frac)
        let padded = String(repeating: "0", count: max(0, digits - fracText.count)) + fracText
        return (negative ? "-" : "") + "\(intPart).\(padded)"
    }

    /// 等价于 `Math.round(n).toLocaleString()`（带千位分隔的整数）。
    static func groupedInteger(_ value: Double) -> String {
        let rounded = JsMath.roundInt(value.isFinite ? value : 0)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
    }

    static func grouped(_ value: Int) -> String {
        groupedInteger(Double(value))
    }

    /// 带符号整数（`+3` / `-2` / `0`）。
    static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "\(value)"
    }

    /// 带符号一位小数（`+1.2` / `-0.4` / `0.0`）。
    static func signedFixed1(_ value: Double) -> String {
        let text = fixed(abs(value), 1)
        if value > 0 { return "+\(text)" }
        if value < 0 { return "-\(text)" }
        return text
    }

    // MARK: - 分钟 / 秒 / 配速

    /// 等价于 web `formatMinutes`：`h m` 或 `m`。
    static func minutes(_ min: Double) -> String {
        let safe = min.isFinite ? max(0, min) : 0
        let total = JsMath.roundInt(safe)
        let h = total / 60
        let m = total % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// 等价于 web `formatDurationSec`。
    static func durationSec(_ sec: Double) -> String {
        let safe = sec.isFinite ? max(0, sec) : 0
        let totalMin = JsMath.roundInt(safe / 60)
        let h = totalMin / 60
        let m = totalMin % 60
        return h > 0 ? "\(h)h \(m)m" : "\(totalMin)m"
    }

    /// 等价于 web `formatZoneSec`。
    static func zoneSec(_ sec: Double) -> String {
        if !sec.isFinite || sec <= 0 { return "0m" }
        if sec < 60 { return "<1m" }
        return "\(JsMath.roundInt(sec / 60))m"
    }

    /// 等价于 web `formatPace`（例如 `5'32"`）。
    static func pace(_ secPerKm: Double) -> String {
        let total = max(0, JsMath.roundInt(secPerKm))
        let m = total / 60
        let s = total % 60
        return "\(m)'\(s < 10 ? "0" : "")\(s)\""
    }

    /// 体能趋势图里的配速（带 `/km` 后缀）。
    static func pacePerKm(_ secPerKm: Double) -> String {
        "\(pace(secPerKm))/km"
    }

    // MARK: - UTC 偏移与时刻

    /// 等价于 web `formatUtcOffsetShort`：`UTC+8`、`UTC-5`、`UTC+5:30`。
    static func utcOffsetShort(_ offsetMin: Double) -> String {
        let rounded = JsMath.roundInt(offsetMin)
        let sign = rounded >= 0 ? "+" : "-"
        let abs = rounded < 0 ? -rounded : rounded
        let h = abs / 60
        let m = abs % 60
        return m == 0 ? "UTC\(sign)\(h)" : "UTC\(sign)\(h):\(m < 10 ? "0" : "")\(m)"
    }

    private static func pad2(_ n: Int) -> String {
        n < 10 ? "0\(n)" : "\(n)"
    }

    /// 本地时区 HH:mm（h23）。
    static func clockHm(_ tsSec: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(tsSec))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return "\(pad2(comps.hour ?? 0)):\(pad2(comps.minute ?? 0))"
    }

    /// 使用记录的 UTC 偏移（有效时）格式化 HH:mm，否则回退本地时区。
    static func clockHmWithOffset(_ tsSec: Int, _ tzOffsetMin: Int?) -> String {
        if let tz = tzOffsetMin, TimeSupport.isValidTzOffsetMin(tz) {
            let shifted = Date(timeIntervalSince1970: TimeInterval(tsSec + tz * 60))
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0)!
            let comps = cal.dateComponents([.hour, .minute], from: shifted)
            return "\(pad2(comps.hour ?? 0)):\(pad2(comps.minute ?? 0))"
        }
        return clockHm(tsSec)
    }

    /// 图表 X 轴时刻标签。
    static func chartTime(_ tsSec: Int) -> String {
        clockHm(tsSec)
    }

    /// 本地日期时间 `yyyy-MM-dd HH:mm`（用于「上次同步」）。
    static func localDateTime(_ tsSec: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(tsSec))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// 本地 `MM-dd`。
    static func shortMonthDay(_ isoDate: String) -> String {
        isoDate.count >= 10 ? String(isoDate.dropFirst(5).prefix(5)) : isoDate
    }

    /// 本地日期 `yyyy年M月d日 EEE`（用于今日页非当天日期标题）。
    static func longChineseDate(_ isoDate: String) -> String {
        let parts = isoDate.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
            return isoDate
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = cal.component(.weekday, from: cal.date(from: comps) ?? Date())
        let name = weekdayNames[max(0, min(6, weekday - 1))]
        return "\(m)月\(d)日 \(name)"
    }

    /// 运动开始时间：`MM/dd HH:mm`（或 compact 的 `HH:mm`）与跨时区标签。
    static func workoutTime(
        _ startTime: Int,
        compact: Bool = false,
        tzOffsetMin: Int?
    ) -> (timeText: String, tzTag: String?) {
        if let tz = tzOffsetMin, tz.isFinite, tz >= -720, tz <= 840 {
            let shifted = Date(timeIntervalSince1970: TimeInterval(startTime + tz * 60))
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0)!
            let comps = cal.dateComponents([.hour, .minute, .month, .day], from: shifted)
            let hh = pad2(comps.hour ?? 0)
            let mm = pad2(comps.minute ?? 0)
            let mon = pad2(comps.month ?? 1)
            let day = pad2(comps.day ?? 1)
            let localOffsetMin = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(startTime))) / 60
            let tzTag: String? = JsMath.roundInt(Double(tz)) != localOffsetMin ? utcOffsetShort(Double(tz)) : nil
            return (compact ? "\(hh):\(mm)" : "\(mon)/\(day) \(hh):\(mm)", tzTag)
        }
        let date = Date(timeIntervalSince1970: TimeInterval(startTime))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let comps = cal.dateComponents([.hour, .minute, .month, .day], from: date)
        let hh = pad2(comps.hour ?? 0)
        let mm = pad2(comps.minute ?? 0)
        if compact { return ("\(hh):\(mm)", nil) }
        let mon = pad2(comps.month ?? 1)
        let day = pad2(comps.day ?? 1)
        return ("\(mon)/\(day) \(hh):\(mm)", nil)
    }

    // MARK: - 运动项目

    enum SportGroup: String, CaseIterable {
        case all, run, ride, walk, other
    }

    static func localizeSportName(_ sportKey: String, _ category: String) -> String {
        let key = sportKey.lowercased()
        let cat = category.lowercased()
        if let name = sportNameMap[key] { return name }
        if let name = sportNameMap[cat] { return name }
        let replaced = sportKey.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression)
        return replaced.capitalized
    }

    private static let sportNameMap: [String: String] = [
        "outdoor_running": Copy.sportOutdoorRunning,
        "running": Copy.sportOutdoorRunning,
        "indoor_running": Copy.sportIndoorRunning,
        "treadmill": Copy.sportIndoorRunning,
        "outdoor_walking": Copy.sportOutdoorWalking,
        "walking": Copy.sportOutdoorWalking,
        "indoor_walking": Copy.sportIndoorWalking,
        "outdoor_riding": Copy.sportOutdoorRiding,
        "cycling": Copy.sportOutdoorRiding,
        "riding": Copy.sportOutdoorRiding,
        "indoor_riding": Copy.sportIndoorRiding,
        "spinning": Copy.sportIndoorRiding,
        "pool_swimming": Copy.sportPoolSwimming,
        "swimming": Copy.sportPoolSwimming,
        "free_training": Copy.sportFreeTraining,
        "strength_training": Copy.sportFreeTraining,
        "hiking": Copy.sportHiking,
        "mountaineering": Copy.sportHiking,
        "badminton": Copy.sportBadminton,
        "yoga": Copy.sportYoga,
        "elliptical": Copy.sportElliptical,
        "rowing": Copy.sportRowing,
    ]

    struct SportVisual {
        let systemImage: String
        let color: Color
    }

    static func sportVisual(_ sportKey: String, _ category: String) -> SportVisual {
        let s = "\(sportKey) \(category)".lowercased()
        if s.contains("riding") || s.contains("cycl") {
            return SportVisual(systemImage: "bicycle", color: Color(hex: 0x06b6d4))
        }
        if s.contains("run") {
            return SportVisual(systemImage: "flame.fill", color: Color(hex: 0x10b981))
        }
        if s.contains("walk") || s.contains("hik") {
            return SportVisual(systemImage: "figure.walk", color: Color(hex: 0xf59e0b))
        }
        return SportVisual(systemImage: "dumbbell.fill", color: Color(hex: 0x6366f1))
    }

    static func classifySportGroup(_ sportKey: String, _ category: String) -> SportGroup {
        let s = "\(sportKey) \(category)".lowercased()
        if s.contains("run") { return .run }
        if s.contains("rid") || s.contains("cycl") || s.contains("spin") { return .ride }
        if s.contains("walk") || s.contains("hik") || s.contains("mount") { return .walk }
        return .other
    }

    // MARK: - 颜色

    /// 恢复度区间颜色（web `recoveryZoneHex`）。
    static func recoveryZoneColor(_ zone: RecoveryZone) -> Color {
        switch zone {
        case .green: return Color(hex: 0x10b981)
        case .yellow: return Color(hex: 0xf59e0b)
        case .red: return Color(hex: 0xf43f5e)
        default: return Color(hex: 0x52525b)
        }
    }

    /// 压力值区间颜色（web `stressZoneHex`）。
    static func stressZoneColor(_ value: Double) -> Color {
        if value < 30 { return Color(hex: 0x10b981) }
        if value < 60 { return Color(hex: 0x0ea5e9) }
        if value < 80 { return Color(hex: 0xf59e0b) }
        return Color(hex: 0xf43f5e)
    }
}

extension Color {
    /// 以 0xRRGGBB 创建 sRGB 颜色。
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}
