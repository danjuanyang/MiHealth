import Foundation

/// 与原项目 `packages/core/src/time/index.ts` 一一对应的时区与日期工具。
/// 所有 epoch 均为秒级 Unix 时间戳；日期字符串统一为 `YYYY-MM-DD`。
public enum TimeSupport {
    public static func isValidTzOffsetMin(_ value: Int?) -> Bool {
        guard let value else { return false }
        return (-720...840).contains(value)
    }

    public static func formatDateInTz(epochSec: Int, timeZone: String) -> String {
        let tz = TimeZone(identifier: timeZone) ?? TimeZone(secondsFromGMT: 0)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let comps = cal.dateComponents(
            [.year, .month, .day],
            from: Date(timeIntervalSince1970: Double(epochSec))
        )
        return formatIso(comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    /// 优先使用记录自带的 UTC 偏移；无有效偏移时回退到设备/用户时区。
    public static func formatDateWithTzOffset(
        epochSec: Int,
        tzOffsetMin: Int?,
        fallbackTimeZone: String
    ) -> String {
        if let offset = tzOffsetMin, isValidTzOffsetMin(offset) {
            return formatDateInTz(epochSec: epochSec + offset * 60, timeZone: "UTC")
        }
        return formatDateInTz(epochSec: epochSec, timeZone: fallbackTimeZone)
    }

    /// 将 epoch 秒向下取整到本地墙钟小时的起点。
    public static func floorToLocalHourSec(epochSec: Int, timeZone: String?) -> Int {
        guard let timeZone, !timeZone.isEmpty else {
            return Int(floor(Double(epochSec) / 3600.0)) * 3600
        }
        let tz = TimeZone(identifier: timeZone) ?? TimeZone(secondsFromGMT: 0)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let comps = cal.dateComponents(
            [.minute, .second],
            from: Date(timeIntervalSince1970: Double(epochSec))
        )
        return epochSec - (comps.minute ?? 0) * 60 - (comps.second ?? 0)
    }

    public static func floorToLocalHourWithOffset(
        epochSec: Int,
        tzOffsetMin: Int?,
        fallbackTimeZone: String?
    ) -> Int {
        if let offset = tzOffsetMin, isValidTzOffsetMin(offset) {
            let localSec = epochSec + offset * 60
            let rem = ((localSec % 3600) + 3600) % 3600
            return epochSec - rem
        }
        return floorToLocalHourSec(epochSec: epochSec, timeZone: fallbackTimeZone)
    }

    public static func getLocalHourInTz(epochSec: Int, timeZone: String) -> Int {
        minutesOfDay(epochSec: epochSec, timeZone: timeZone) / 60
    }

    public static func getLocalMinutesOfDay(epochSec: Int, timeZone: String) -> Int {
        minutesOfDay(epochSec: epochSec, timeZone: timeZone)
    }

    public static func getLocalMinutesWithOffset(
        epochSec: Int,
        tzOffsetMin: Int?,
        timeZone: String
    ) -> Int {
        if let offset = tzOffsetMin, isValidTzOffsetMin(offset) {
            return minutesOfDay(epochSec: epochSec + offset * 60, timeZone: "UTC")
        }
        return getLocalMinutesOfDay(epochSec: epochSec, timeZone: timeZone)
    }

    public static func shiftIsoDate(_ isoDate: String, deltaDays: Int) -> String {
        let parts = isoDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return isoDate }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        guard let base = cal.date(from: comps),
              let shifted = cal.date(byAdding: .day, value: deltaDays, to: base) else {
            return isoDate
        }
        let out = cal.dateComponents([.year, .month, .day], from: shifted)
        return formatIso(out.year ?? parts[0], out.month ?? parts[1], out.day ?? parts[2])
    }

    public static func buildDateList(endDate: String, count: Int) -> [String] {
        guard count > 0 else { return [] }
        return (0..<count).reversed().map { shiftIsoDate(endDate, deltaDays: -$0) }
    }

    public static func todayIso(timeZone: String, now: Date = Date()) -> String {
        formatDateInTz(epochSec: Int(now.timeIntervalSince1970), timeZone: timeZone)
    }

    private static func minutesOfDay(epochSec: Int, timeZone: String) -> Int {
        let tz = TimeZone(identifier: timeZone) ?? TimeZone(secondsFromGMT: 0)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let comps = cal.dateComponents(
            [.hour, .minute],
            from: Date(timeIntervalSince1970: Double(epochSec))
        )
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private static func formatIso(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}
