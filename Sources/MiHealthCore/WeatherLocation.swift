import Foundation

/// 与原项目 `packages/core/src/weather/location.ts` 逐行对应。
///
/// 隐私友好的粗粒度位置（~0.1° / ~11 km 城市级精度），用于可选的户外跑步天气与
/// 热应激 VO2 max 补偿。精确 GPS 坐标永不存储或传输——输入在 core 边界立即取整到 1 位小数。

public struct CoarseWeatherLocation: Sendable, Equatable, Codable {
    /// 取整到 1 位小数的粗粒度纬度（~11 km）。
    public var lat: Double
    /// 取整到 1 位小数的粗粒度经度（~11 km）。
    public var lon: Double
    /// 采集位置时的 UTC 偏移（分钟）。
    public var tzOffsetMin: Double?

    public init(lat: Double, lon: Double, tzOffsetMin: Double? = nil) {
        self.lat = lat
        self.lon = lon
        self.tzOffsetMin = tzOffsetMin
    }
}

/// 等价于 `Math.round(deg * 10) / 10`（向 +∞ 舍入，不是 Swift 的远离零舍入）。
public func roundCoarseCoord(_ deg: Double) -> Double {
    jsRound1(deg)
}

/// 纬度 [-90, 90]、经度 [-180, 180] 且均为有限数时为 true。
public func isValidCoarseLocation(_ lat: Double?, _ lon: Double?) -> Bool {
    guard let lat, let lon else { return false }
    return lat.isFinite && lon.isFinite && lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180
}

/// 粗粒度坐标对的确定性缓存键（如 `"25.0,121.6"`）。
public func buildWeatherLocationKey(_ lat: Double, _ lon: Double) -> String {
    "\(jsToFixed1(roundCoarseCoord(lat))),\(jsToFixed1(roundCoarseCoord(lon)))"
}

/// 训练记录的 UTC 偏移与采集位置时的偏移是否一致（±15 分钟内）。
/// 任一偏移缺失时返回 true，避免旅行中的训练错误继承常住地天气。
public func isWorkoutTimezoneCompatible(
    _ workoutTzOffsetMin: Double?,
    _ locationTzOffsetMin: Double?
) -> Bool {
    guard let w = workoutTzOffsetMin, w.isFinite,
          let l = locationTzOffsetMin, l.isFinite else { return true }
    return abs(w - l) <= 15
}
