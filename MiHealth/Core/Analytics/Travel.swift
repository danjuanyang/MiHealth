import Foundation

/// 跨时区行程与昼夜节律适应窗口，逐行移植参考 `packages/core/src/analytics/travel.ts`。
///
/// 检测活跃跨时区旅行（相对已建立的 ≥2 天前一时区，环形昼夜节律偏移 ≥ 3 小时），并计算适应窗口：
///   - 东行（相位提前，更难）：`clamp(ceil(hours / 1.2), 2, 7)` 天
///   - 西行（相位延迟，更易）：`clamp(ceil(hours / 1.5), 2, 7)` 天
///
/// 对 1 小时夏令时跳变、1–2 小时区域飞行与单日固件时区抖动免疫。

/// 行程方向（`TravelDirection`）。
enum TravelDirection: String, Codable, Equatable {
    case eastward
    case westward
}

/// 单日时区条目（`DailyTimezoneEntry`）。`tzOffsetMin` 为非有限/缺失时按非法忽略。
struct DailyTimezoneEntry: Codable, Equatable {
    var date: String
    var tzOffsetMin: Double?

    init(date: String, tzOffsetMin: Double?) {
        self.date = date
        self.tzOffsetMin = tzOffsetMin
    }

    /// 便捷构造：接受整数偏移（存储层 `tzOffsetMin` 为 `Int?`）。
    init(date: String, tzOffsetMin: Int?) {
        self.date = date
        self.tzOffsetMin = tzOffsetMin.map { Double($0) }
    }
}

/// 行程状态结果（`TravelStatusResult`）。
struct TravelStatusResult: Codable, Equatable {
    /// 最近跨越 ≥ 3 小时时区偏移且仍在昼夜节律适应窗口内时为 true。
    var active: Bool
    /// 跨越前的已建立来源地 UTC 偏移（分钟）。
    var originOffsetMin: Int?
    /// 当前目的地 UTC 偏移（分钟）。
    var currentOffsetMin: Int?
    /// 带符号最短昼夜节律偏移小时数（正 = 东行，负 = 西行；-12..+12）。
    var circadianShiftHours: Double?
    var direction: TravelDirection?
    /// 新时区首个记录夜/运动的本地 ISO 日期（`YYYY-MM-DD`）。
    var transitionDate: String?
    /// 自 `transitionDate` 起已过日历天数（到达当天为 0）。
    var daysSinceArrival: Int?
    /// 预计所需适应天数（2–7 天；东行略慢于西行）。
    var estimatedAdaptationDays: Int?
    /// 剩余适应天数（含今天，`estimatedAdaptationDays - daysSinceArrival`）。
    var remainingAdaptationDays: Int?
}

private let MIN_SHIFT_MIN = 180 // >= 3 hours (excludes 1h DST & Taipei<->Tokyo 1h hops)
private let MAX_STALE_DAYS = 2
private let ORIGIN_LOOKBACK_DAYS = 30
private let MIN_ORIGIN_DAYS = 2

/// JS `Date.UTC(y, mo - 1, d)` 语义（月份/日期溢出自动进位，0–99 年按 1900+ 处理），
/// 返回自 1970-01-01 起向下取整的天数；无法解析时返回 nil。
private func isoDateToUtcDayNumber(_ isoDate: String) -> Int? {
    let parts = isoDate.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 3,
          parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
          parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
          let rawYear = Int(parts[0]),
          let rawMonth = Int(parts[1]),
          let rawDay = Int(parts[2]) else {
        return nil
    }
    let y = rawYear <= 99 ? rawYear + 1900 : rawYear
    // 归一化月份到 1...12（JS Date.UTC 对溢出月份进位）
    let monthIndex = rawMonth - 1
    let yearShift = floorDivInt(monthIndex, 12)
    let month0 = monthIndex - yearShift * 12 // 0...11
    let year = y + yearShift
    // Howard Hinnant days_from_civil（闰年精确）
    let yy = month0 < 2 ? year - 1 : year
    let era = floorDivInt(yy, 400)
    let yoe = yy - era * 400 // [0, 399]
    let doy = (153 * (month0 + (month0 < 2 ? 10 : -2)) + 2) / 5 + rawDay - 1 // [0, 365] 起（可按 JS 溢出）
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146097 + doe - 719468
}

/// JS `Math.floor(a / b)` 等价（Swift `/` 向零截断，负数需修正）。
private func floorDivInt(_ a: Int, _ b: Int) -> Int {
    let q = a / b
    let r = a % b
    if r != 0 && ((r < 0) != (b < 0)) {
        return q - 1
    }
    return q
}

private func isoDateDiffDays(fromIso: String, toIso: String) -> Int? {
    guard let a = isoDateToUtcDayNumber(fromIso), let b = isoDateToUtcDayNumber(toIso) else {
        return nil
    }
    return b - a
}

/// 计算 24 小时时钟上的最短带符号昼夜节律偏移，范围 `(-720, +720]` 分钟（`circularTzShiftMin`）。
/// 正确处理国际日期变更线：
///   - Taipei (+480) -> Los Angeles (-480): +480 min（东行 +8h）
///   - Los Angeles (-480) -> Taipei (+480): -480 min（西行 -8h）
///   - Taipei (+480) -> London (0): -480 min（西行 -8h）
func circularTzShiftMin(originOffsetMin: Int, currentOffsetMin: Int) -> Int {
    var diff = (((currentOffsetMin - originOffsetMin) % 1440) + 1440) % 1440
    if diff > 720 { diff -= 1440 }
    return diff
}

/// 将带符号 UTC 偏移（分钟）格式化为紧凑 UTC 标签（如 `UTC+8`、`UTC-8`、`UTC+5:30`、`UTC+0`）。
func formatUtcOffset(_ offsetMin: Double) -> String {
    let rounded = jsRoundInt(offsetMin)
    if rounded == 0 { return "UTC+0" }
    let sign = rounded > 0 ? "+" : "-"
    let absVal = abs(rounded)
    let hours = absVal / 60
    let mins = absVal % 60
    if mins == 0 { return "UTC\(sign)\(hours)" }
    let minsStr = String(mins)
    let padded = minsStr.count >= 2 ? minsStr : String(repeating: "0", count: 2 - minsStr.count) + minsStr
    return "UTC\(sign)\(hours):\(padded)"
}

/// 非活跃行程状态（`createInactiveTravelStatus`）。
func createInactiveTravelStatus() -> TravelStatusResult {
    TravelStatusResult(
        active: false,
        originOffsetMin: nil,
        currentOffsetMin: nil,
        circadianShiftHours: nil,
        direction: nil,
        transitionDate: nil,
        daysSinceArrival: nil,
        estimatedAdaptationDays: nil,
        remainingAdaptationDays: nil
    )
}

/// 检测活跃跨时区旅行并计算昼夜节律适应窗口（`calculateTravelStatus`）。
func calculateTravelStatus(
    dailyOffsets: [DailyTimezoneEntry],
    effectiveDate: String
) -> TravelStatusResult {
    if effectiveDate.isEmpty || dailyOffsets.count < 3 {
        return createInactiveTravelStatus()
    }

    // Deduplicate by date (keep latest entry per date) and filter to <= effectiveDate
    var byDate: [String: Int] = [:]
    for entry in dailyOffsets {
        if entry.date.isEmpty || entry.date > effectiveDate { continue }
        guard let raw = entry.tzOffsetMin, raw.isFinite, raw >= -720, raw <= 840 else { continue }
        byDate[entry.date] = jsRoundInt(raw)
    }

    let entries: [DailyTimezoneEntry] = byDate
        .sorted { $0.key < $1.key }
        .map { pair in DailyTimezoneEntry(date: pair.key, tzOffsetMin: Double(pair.value)) }

    if entries.count < 3 {
        return createInactiveTravelStatus()
    }

    let latest = entries[entries.count - 1]
    let latestOffset = Int(latest.tzOffsetMin ?? 0)
    guard let staleDays = isoDateDiffDays(fromIso: latest.date, toIso: effectiveDate),
          staleDays >= 0, staleDays <= MAX_STALE_DAYS else {
        return createInactiveTravelStatus()
    }

    let currentOffsetMin = latestOffset

    // Walk backward across contiguous records within < 3h of currentOffsetMin to find arrival date.
    var arrivalIdx = entries.count - 1
    while arrivalIdx > 0 {
        let prevOffset = Int(entries[arrivalIdx - 1].tzOffsetMin ?? 0)
        if abs(circularTzShiftMin(originOffsetMin: prevOffset, currentOffsetMin: currentOffsetMin)) < MIN_SHIFT_MIN {
            arrivalIdx -= 1
        } else {
            break
        }
    }

    if arrivalIdx == 0 {
        return createInactiveTravelStatus()
    }

    let transitionDate = entries[arrivalIdx].date
    guard let daysSinceArrival = isoDateDiffDays(fromIso: transitionDate, toIso: effectiveDate),
          daysSinceArrival >= 0, daysSinceArrival < 7 else {
        return createInactiveTravelStatus()
    }

    // Find the most recent established timezone (>= 2 days within 30d window, allowing <= 60m DST variance)
    // preceding arrivalIdx. Automatically skips 1-day layovers and single-day firmware glitches.
    var originOffsetMin: Int? = nil
    var i = arrivalIdx - 1
    while i >= 0 {
        let candidate = entries[i]
        let candidateOffset = Int(candidate.tzOffsetMin ?? 0)
        guard let gapToTransition = isoDateDiffDays(fromIso: candidate.date, toIso: transitionDate),
              gapToTransition <= ORIGIN_LOOKBACK_DAYS else {
            break
        }

        var matchingDays = 0
        var j = i
        while j >= 0 {
            guard let lookbackToTransition = isoDateDiffDays(fromIso: entries[j].date, toIso: transitionDate),
                  lookbackToTransition <= ORIGIN_LOOKBACK_DAYS else {
                break
            }
            let offJ = Int(entries[j].tzOffsetMin ?? 0)
            if abs(circularTzShiftMin(originOffsetMin: offJ, currentOffsetMin: candidateOffset)) <= 60 {
                matchingDays += 1
            }
            j -= 1
        }
        if matchingDays >= MIN_ORIGIN_DAYS {
            originOffsetMin = candidateOffset
            break
        }
        i -= 1
    }

    guard let origin = originOffsetMin else {
        return createInactiveTravelStatus()
    }

    let shiftMin = circularTzShiftMin(originOffsetMin: origin, currentOffsetMin: currentOffsetMin)
    if abs(shiftMin) < MIN_SHIFT_MIN {
        return createInactiveTravelStatus()
    }

    let direction: TravelDirection = shiftMin > 0 ? .eastward : .westward
    let absHours = Double(abs(shiftMin)) / 60
    let circadianShiftHours = round1(Double(shiftMin) / 60)
    let rawAdaptationDays = direction == .eastward ? Int(ceil(absHours / 1.2)) : Int(ceil(absHours / 1.5))
    let estimatedAdaptationDays = max(2, min(7, rawAdaptationDays))

    if daysSinceArrival >= estimatedAdaptationDays {
        return createInactiveTravelStatus()
    }

    return TravelStatusResult(
        active: true,
        originOffsetMin: origin,
        currentOffsetMin: currentOffsetMin,
        circadianShiftHours: circadianShiftHours,
        direction: direction,
        transitionDate: transitionDate,
        daysSinceArrival: daysSinceArrival,
        estimatedAdaptationDays: estimatedAdaptationDays,
        remainingAdaptationDays: max(1, estimatedAdaptationDays - daysSinceArrival)
    )
}
