import Foundation

/// 时间与时区工具，语义与参考实现 `packages/core/src/time/index.ts` 一致。
enum TimeUtil {
    private static let utcTimeZone: TimeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!

    /// 无效时区标识回退 GMT。
    private static func resolvedTimeZone(_ identifier: String) -> TimeZone {
        TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: 0)!
    }

    private static func gregorianCalendar(in timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    /// JS `Math.floor(a / b)` 等价（Swift `/` 向零截断，负数需修正）。
    private static func floorDiv(_ a: Int, _ b: Int) -> Int {
        let q = a / b
        let r = a % b
        if r != 0 && ((r < 0) != (b < 0)) {
            return q - 1
        }
        return q
    }

    private static func formatYmd(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// UTC 偏移分钟是否在合法范围 `-720 ... 840`。
    static func isValidTzOffsetMin(_ v: Int?) -> Bool {
        guard let v = v else { return false }
        return v >= -720 && v <= 840
    }

    /// 将 epoch 秒按指定 IANA 时区格式化为 `YYYY-MM-DD`；无效时区回退 GMT。
    static func formatDateInTz(_ epochSec: Int, timeZone: String) -> String {
        let tz = resolvedTimeZone(timeZone)
        let cal = gregorianCalendar(in: tz)
        let date = Date(timeIntervalSince1970: Double(epochSec))
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return formatYmd(comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    /// 优先使用记录自身 UTC 偏移（`tzOffsetMin`）格式化日期；缺失或越界时回退 `fallbackTimeZone`。
    static func formatDateWithTzOffset(_ epochSec: Int, tzOffsetMin: Int?, fallbackTimeZone: String) -> String {
        if isValidTzOffsetMin(tzOffsetMin), let off = tzOffsetMin {
            let shifted = epochSec + off * 60
            let cal = gregorianCalendar(in: utcTimeZone)
            let date = Date(timeIntervalSince1970: Double(shifted))
            let comps = cal.dateComponents([.year, .month, .day], from: date)
            return formatYmd(comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
        }
        return formatDateInTz(epochSec, timeZone: fallbackTimeZone)
    }

    /// 将 epoch 秒向下取整到 `timeZone` 本地整点；`timeZone` 为 nil/空/无效时按 UTC 整点对齐。
    static func floorToLocalHourSec(_ epochSec: Int, timeZone: String?) -> Int {
        let ts = epochSec
        guard let name = timeZone, !name.isEmpty, let tz = TimeZone(identifier: name) else {
            return floorDiv(ts, 3600) * 3600
        }
        let sec = ((ts % 60) + 60) % 60
        let cal = gregorianCalendar(in: tz)
        let localMin = cal.component(.minute, from: Date(timeIntervalSince1970: Double(ts)))
        return ts - localMin * 60 - sec
    }

    /// 优先按记录自身 UTC 偏移对齐本地整点；缺失或越界时回退 `floorToLocalHourSec`。
    static func floorToLocalHourWithOffset(_ epochSec: Int, tzOffsetMin: Int?, fallbackTimeZone: String?) -> Int {
        if isValidTzOffsetMin(tzOffsetMin), let off = tzOffsetMin {
            let ts = epochSec
            let localSec = ts + off * 60
            let rem = ((localSec % 3600) + 3600) % 3600
            return ts - rem
        }
        return floorToLocalHourSec(epochSec, timeZone: fallbackTimeZone)
    }

    /// `timeZone` 下的本地小时（0–23）；无法解析时回退 12（与参考一致）。
    static func getLocalHourInTz(_ epochSec: Int, timeZone: String) -> Int {
        let tz = resolvedTimeZone(timeZone)
        let cal = gregorianCalendar(in: tz)
        let comps = cal.dateComponents([.hour], from: Date(timeIntervalSince1970: Double(epochSec)))
        return comps.hour ?? 12
    }

    /// `timeZone` 下当天已经过的分钟数（0–1439）。
    static func getLocalMinutesOfDay(_ epochSec: Int, timeZone: String) -> Int {
        let tz = resolvedTimeZone(timeZone)
        let cal = gregorianCalendar(in: tz)
        let comps = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(epochSec)))
        let h = (comps.hour ?? 0) % 24
        let m = comps.minute ?? 0
        return h * 60 + m
    }

    /// 优先按记录自身 UTC 偏移计算当天分钟数；缺失或越界时回退 `timeZone`。
    static func getLocalMinutesWithOffset(_ epochSec: Int, tzOffsetMin: Int?, timeZone: String) -> Int {
        if isValidTzOffsetMin(tzOffsetMin), let off = tzOffsetMin {
            let localSec = epochSec + off * 60
            let cal = gregorianCalendar(in: utcTimeZone)
            let comps = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(localSec)))
            return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        }
        return getLocalMinutesOfDay(epochSec, timeZone: timeZone)
    }

    /// 纯日期算术：`YYYY-MM-DD` 加减天数（不受时区/DST 影响）。
    static func shiftIsoDate(_ isoDate: String, _ deltaDays: Int) -> String {
        let parts = isoDate.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
            return isoDate
        }
        let cal = gregorianCalendar(in: utcTimeZone)
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        guard let base = cal.date(from: comps),
              let shifted = cal.date(byAdding: .day, value: deltaDays, to: base) else {
            return isoDate
        }
        let out = cal.dateComponents([.year, .month, .day], from: shifted)
        return formatYmd(out.year ?? 0, out.month ?? 0, out.day ?? 0)
    }

    /// 以 `endDate` 结尾、长度为 `count` 的连续日期列表（升序）。
    static func buildDateList(endDate: String, count: Int) -> [String] {
        guard count > 0 else { return [] }
        var dates: [String] = []
        dates.reserveCapacity(count)
        for i in stride(from: count - 1, through: 0, by: -1) {
            dates.append(shiftIsoDate(endDate, -i))
        }
        return dates
    }
}
