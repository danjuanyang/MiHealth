import Foundation

/// 粗粒度天气位置（隐私保护：0.1° 约 11 km 城市级精度）的补充工具。
/// `roundCoarseCoord` / `isValidCoarseLocation` 已在任务 3 的 `Storage/ProfileTypes.swift`
/// 的 `enum CoarseLocation` 中定义；此处按参考 `weather/location.ts` 补齐剩余函数与位置类型。

/// 采集到的粗粒度位置（对应参考 `CoarseWeatherLocation`）。
struct CoarseWeatherLocation: Equatable, Sendable {
    /// 粗粒度纬度（四舍五入到 0.1°，约 11 km）。
    var lat: Double
    /// 粗粒度经度（四舍五入到 0.1°，约 11 km）。
    var lon: Double
    /// 采集位置时的 UTC 偏移分钟数（可选）。
    var tzOffsetMin: Int? = nil
}

extension CoarseLocation {
    /// 粗粒度坐标对的确定性缓存键（例如 `"25.0,121.6"`）。
    /// 等价参考 `buildWeatherLocationKey`：`${roundCoarseCoord(lat).toFixed(1)},${roundCoarseCoord(lon).toFixed(1)}`。
    static func buildWeatherLocationKey(_ lat: Double, _ lon: Double) -> String {
        "\(fixedOne(roundCoarseCoord(lat))),\(fixedOne(roundCoarseCoord(lon)))"
    }

    /// 等价 JS `x.toFixed(1)`（x 为 0.1 的整数倍，避免 `-0.0` 与区域设置差异）。
    private static func fixedOne(_ v: Double) -> String {
        let tenths = jsRoundInt(v * 10)
        let sign = tenths < 0 ? "-" : ""
        let absTenths = abs(tenths)
        return "\(sign)\(absTenths / 10).\(absTenths % 10)"
    }

    /// 运动记录的 UTC 偏移是否与采集位置时的 UTC 偏移一致（±15 分钟内），
    /// 避免异地旅行的运动错误继承常驻地区天气；任一偏移缺失时返回 true。
    /// 等价参考 `isWorkoutTimezoneCompatible`。
    static func isWorkoutTimezoneCompatible(
        _ workoutTzOffsetMin: Int?,
        _ locationTzOffsetMin: Int?
    ) -> Bool {
        guard let workoutTzOffsetMin = workoutTzOffsetMin,
              let locationTzOffsetMin = locationTzOffsetMin else {
            return true
        }
        return abs(workoutTzOffsetMin - locationTzOffsetMin) <= 15
    }
}
