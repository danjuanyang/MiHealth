import Foundation

/// 与原项目 `packages/core/src/analytics/travel.ts` 逐行对应。

public enum TravelDirection: String, Sendable, Equatable, Codable {
    case eastward
    case westward
}

public struct DailyTimezoneEntry: Sendable, Equatable, Codable {
    public var date: String
    public var tzOffsetMin: Double

    public init(date: String, tzOffsetMin: Double) {
        self.date = date
        self.tzOffsetMin = tzOffsetMin
    }
}

public struct TravelStatusResult: Sendable, Equatable, Codable {
    /// 近期跨越 >= 3 小时时区偏移且仍在昼夜节律适应窗口内时为 true。
    public var active: Bool
    /// 时区跳变前已建立的常住地 UTC 偏移（分钟）。
    public var originOffsetMin: Int?
    /// 当前目的地 UTC 偏移（分钟）。
    public var currentOffsetMin: Int?
    /// 带符号的最短昼夜节律位移（小时，正为向东，负为向西；-12..+12）。
    public var circadianShiftHours: Double?
    public var direction: TravelDirection?
    /// 新时区首个记录夜晚/运动的本地 ISO 日期（`YYYY-MM-DD`）。
    public var transitionDate: String?
    /// 自 `transitionDate` 起经过的自然日数（抵达当天为 0）。
    public var daysSinceArrival: Int?
    /// 预计适应所需总天数（2–7 天；向东略慢于向西）。
    public var estimatedAdaptationDays: Int?
    /// 含当天在内的剩余适应天数（`estimatedAdaptationDays - daysSinceArrival`）。
    public var remainingAdaptationDays: Int?

    public init(
        active: Bool,
        originOffsetMin: Int? = nil,
        currentOffsetMin: Int? = nil,
        circadianShiftHours: Double? = nil,
        direction: TravelDirection? = nil,
        transitionDate: String? = nil,
        daysSinceArrival: Int? = nil,
        estimatedAdaptationDays: Int? = nil,
        remainingAdaptationDays: Int? = nil
    ) {
        self.active = active
        self.originOffsetMin = originOffsetMin
        self.currentOffsetMin = currentOffsetMin
        self.circadianShiftHours = circadianShiftHours
        self.direction = direction
        self.transitionDate = transitionDate
        self.daysSinceArrival = daysSinceArrival
        self.estimatedAdaptationDays = estimatedAdaptationDays
        self.remainingAdaptationDays = remainingAdaptationDays
    }
}

public enum TravelAnalytics {
    private static let minShiftMin = 180.0 // >= 3 小时（排除 1 小时夏令时与台北↔东京 1 小时跳）
    private static let maxStaleDays = 2
    private static let originLookbackDays = 30
    private static let minOriginDays = 2

    /// 严格匹配 `^(\d{4})-(\d{2})-(\d{2})$`，并把日期归一化为自 Unix 纪元起的整天数。
    ///
    /// 与 `Date.UTC(y, mo - 1, d)` 行为对齐：
    /// - 0–99 的年份按 JS 语义映射到 1900+year；
    /// - 月份与日期溢出时自动进位（`2026-13-01` → 2027-01-01）。
    static func isoDateToUtcDayNumber(_ isoDate: String) -> Int? {
        let parts = isoDate.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts[0].allSatisfy({ $0.isAsciiDigit }),
              parts[1].allSatisfy({ $0.isAsciiDigit }),
              parts[2].allSatisfy({ $0.isAsciiDigit }),
              let y = Int(parts[0]),
              let mo = Int(parts[1]),
              let d = Int(parts[2]) else {
            return nil
        }

        let normalized = normalizeUtcDateParts(year: y, month: mo, day: d)
        return daysFromCivil(year: normalized.year, month: normalized.month, day: normalized.day)
    }

    /// 等价于 `new Date(Date.UTC(year, month - 1, day))` 的年月日归一化结果。
    ///
    /// - 0–99 的年份按 JS 语义映射到 1900+year；
    /// - 月份与日期溢出时自动进位 / 退位。
    static func normalizeUtcDateParts(year: Int, month: Int, day: Int) -> (year: Int, month: Int, day: Int) {
        var y = year
        if y >= 0 && y <= 99 { y += 1900 }

        // 月份归一化：等价于 Date.UTC 的 (year, monthIndex) 进位
        var monthIndex = month - 1
        y += Int((Double(monthIndex) / 12.0).rounded(.down))
        monthIndex = ((monthIndex % 12) + 12) % 12

        // 日期归一化：逐月进位 / 退位
        var d = day
        while d > daysInMonth(year: y, monthIndex: monthIndex) {
            d -= daysInMonth(year: y, monthIndex: monthIndex)
            monthIndex += 1
            if monthIndex == 12 { monthIndex = 0; y += 1 }
        }
        while d < 1 {
            monthIndex -= 1
            if monthIndex < 0 { monthIndex = 11; y -= 1 }
            d += daysInMonth(year: y, monthIndex: monthIndex)
        }

        return (y, monthIndex + 1, d)
    }

    /// 等价于 `new Date(Date.UTC(year, month - 1, day)).getUTCDay()`（0 = 周日，6 = 周六）。
    static func utcDayOfWeek(year: Int, month: Int, day: Int) -> Int {
        let normalized = normalizeUtcDateParts(year: year, month: month, day: day)
        let dayNumber = daysFromCivil(year: normalized.year, month: normalized.month, day: normalized.day)
        // 1970-01-01（dayNumber = 0）是周四（getUTCDay() = 4）
        return (((dayNumber + 4) % 7) + 7) % 7
    }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    static func daysInMonth(year: Int, monthIndex: Int) -> Int {
        switch monthIndex {
        case 0, 2, 4, 6, 7, 9, 11: return 31
        case 3, 5, 8, 10: return 30
        default: return isLeapYear(year) ? 29 : 28
        }
    }

    /// Howard Hinnant 的 `days_from_civil`：返回自 1970-01-01 起的整天数。
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        var y = year
        if month <= 2 { y -= 1 }
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    static func isoDateDiffDays(from fromIso: String, to toIso: String) -> Int? {
        guard let a = isoDateToUtcDayNumber(fromIso), let b = isoDateToUtcDayNumber(toIso) else {
            return nil
        }
        return b - a
    }

    /// 计算 24 小时钟面上最短的带符号昼夜节律相位位移，范围 `(-720, +720]` 分钟。
    /// 正确处理国际日期变更线穿越：
    /// - 台北（+480）→ 洛杉矶（-480）：+480 分钟（跨越太平洋向东 +8h）
    /// - 洛杉矶（-480）→ 台北（+480）：-480 分钟（跨越太平洋向西 -8h）
    /// - 台北（+480）→ 伦敦（0）：-480 分钟（向西 -8h）
    public static func circularTzShiftMin(originOffsetMin: Double, currentOffsetMin: Double) -> Double {
        // JS 的 `%` 与 Swift 的 `truncatingRemainder` 都是向零截断的余数，语义一致。
        var diff = (currentOffsetMin - originOffsetMin).truncatingRemainder(dividingBy: 1440)
        diff = (diff + 1440).truncatingRemainder(dividingBy: 1440)
        if diff > 720 { diff -= 1440 }
        return diff
    }

    /// 把带符号的 UTC 偏移（分钟）格式化为紧凑标签（如 `UTC+8`、`UTC-8`、`UTC+5:30`、`UTC+0`）。
    public static func formatUtcOffset(_ offsetMin: Double) -> String {
        let rounded = JsMath.roundInt(offsetMin)
        if rounded == 0 { return "UTC+0" }
        let sign = rounded > 0 ? "+" : "-"
        let abs = rounded < 0 ? -rounded : rounded
        let hours = abs / 60
        let mins = abs % 60
        if mins == 0 { return "UTC\(sign)\(hours)" }
        return "UTC\(sign)\(hours):\(mins < 10 ? "0" : "")\(mins)"
    }

    public static func createInactiveTravelStatus() -> TravelStatusResult {
        TravelStatusResult(active: false)
    }

    /// 检测活跃的跨时区旅行（相对已建立 >= 2 天的先前时区，环形昼夜节律位移 >= 3 小时），
    /// 并计算适应窗口：
    /// - 向东（相位提前，更难）：`clamp(ceil(hours / 1.2), 2, 7)` 天
    /// - 向西（相位延后，更易）：`clamp(ceil(hours / 1.5), 2, 7)` 天
    ///
    /// 对 1 小时夏令时翻转、1–2 小时区域跳变与单日固件时区故障免疫。
    public static func calculateTravelStatus(
        dailyOffsets: [DailyTimezoneEntry],
        effectiveDate: String
    ) -> TravelStatusResult {
        if effectiveDate.isEmpty || dailyOffsets.count < 3 {
            return createInactiveTravelStatus()
        }

        // 按日期去重（保留该日期最后一条）并过滤掉晚于 effectiveDate 的记录。
        // 有效性校验作用在原始值上（-720...840），与原版 `isValidTzOffsetMin` 顺序一致。
        var byDate: [String: Int] = [:]
        for entry in dailyOffsets {
            if entry.date.isEmpty || entry.date > effectiveDate { continue }
            let raw = entry.tzOffsetMin
            guard raw.isFinite, raw >= -720, raw <= 840 else { continue }
            byDate[entry.date] = JsMath.roundInt(raw)
        }

        let entries: [DailyTimezoneEntry] = byDate.keys.sorted().map { date in
            DailyTimezoneEntry(date: date, tzOffsetMin: Double(byDate[date] ?? 0))
        }

        if entries.count < 3 {
            return createInactiveTravelStatus()
        }

        let latest = entries[entries.count - 1]
        guard let staleDays = isoDateDiffDays(from: latest.date, to: effectiveDate),
              staleDays >= 0, staleDays <= maxStaleDays else {
            return createInactiveTravelStatus()
        }

        let currentOffsetMin = latest.tzOffsetMin

        // 向前回溯，找出与当前偏移相差 < 3 小时的连续记录边界，即抵达日。
        var arrivalIdx = entries.count - 1
        while arrivalIdx > 0 &&
                abs(circularTzShiftMin(
                    originOffsetMin: entries[arrivalIdx - 1].tzOffsetMin,
                    currentOffsetMin: currentOffsetMin
                )) < minShiftMin {
            arrivalIdx -= 1
        }

        if arrivalIdx == 0 {
            return createInactiveTravelStatus()
        }

        let transitionDate = entries[arrivalIdx].date
        guard let daysSinceArrival = isoDateDiffDays(from: transitionDate, to: effectiveDate),
              daysSinceArrival >= 0, daysSinceArrival < 7 else {
            return createInactiveTravelStatus()
        }

        // 找出抵达前最近一个已建立的时区（30 天窗口内 >= 2 天，允许 <= 60 分钟夏令时偏差），
        // 自动跳过 1 天中转与单日固件故障。
        var originOffsetMin: Double?
        var i = arrivalIdx - 1
        while i >= 0 {
            let candidate = entries[i]
            guard let gapToTransition = isoDateDiffDays(from: candidate.date, to: transitionDate),
                  gapToTransition <= originLookbackDays else { break }

            var matchingDays = 0
            var j = i
            while j >= 0 {
                guard let lookbackToTransition = isoDateDiffDays(from: entries[j].date, to: transitionDate),
                      lookbackToTransition <= originLookbackDays else { break }
                if abs(circularTzShiftMin(
                    originOffsetMin: entries[j].tzOffsetMin,
                    currentOffsetMin: candidate.tzOffsetMin
                )) <= 60 {
                    matchingDays += 1
                }
                j -= 1
            }
            if matchingDays >= minOriginDays {
                originOffsetMin = candidate.tzOffsetMin
                break
            }
            i -= 1
        }

        guard let originOffsetMin else {
            return createInactiveTravelStatus()
        }

        let shiftMin = circularTzShiftMin(originOffsetMin: originOffsetMin, currentOffsetMin: currentOffsetMin)
        if abs(shiftMin) < minShiftMin {
            return createInactiveTravelStatus()
        }

        let direction: TravelDirection = shiftMin > 0 ? .eastward : .westward
        let absHours = abs(shiftMin) / 60
        let circadianShiftHours = JsMath.round1(shiftMin / 60)
        let rawAdaptationDays: Int = direction == .eastward
            ? Int(ceil(absHours / 1.2))
            : Int(ceil(absHours / 1.5))
        let estimatedAdaptationDays = max(2, min(7, rawAdaptationDays))

        if daysSinceArrival >= estimatedAdaptationDays {
            return createInactiveTravelStatus()
        }

        return TravelStatusResult(
            active: true,
            originOffsetMin: JsMath.roundInt(originOffsetMin),
            currentOffsetMin: JsMath.roundInt(currentOffsetMin),
            circadianShiftHours: circadianShiftHours,
            direction: direction,
            transitionDate: transitionDate,
            daysSinceArrival: daysSinceArrival,
            estimatedAdaptationDays: estimatedAdaptationDays,
            remainingAdaptationDays: max(1, estimatedAdaptationDays - daysSinceArrival)
        )
    }
}
