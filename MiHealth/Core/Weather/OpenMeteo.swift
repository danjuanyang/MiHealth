import Foundation

/// Open-Meteo 历史/近期天气补全，逐行移植参考 `packages/core/src/weather/openMeteo.ts`。
///
/// 仅传输粗粒度 0.1°（约 11 km）坐标，零 API key、零 PII；对离线/失败非致命（返回 `[]`）。

/// 待写回运动记录的一条天气更新（对应参考 `WorkoutWeatherUpdate`）。
struct WorkoutWeatherUpdate: Equatable, Sendable {
    var startTime: Int
    var sportKey: String
    var weatherTempC: Double
    var weatherHumidityPct: Int?
    var weatherDewPointC: Double?
    var weatherCityId: String
}

/// HTTP GET JSON 传输闭包（可注入用于测试）。
typealias WeatherHttpGetJson = (_ url: String, _ timeoutMs: Int) async throws -> Any

private let DEFAULT_TIMEOUT_MS = 7000
/// Archive API 较实时滞后约 2–5 天；最近 6 天改用 forecast API。
private let FORECAST_CUTOFF_DAYS = 6
private let MAX_MATCH_GAP_SEC: Double = 5400 // 90 min
private let MAX_AGE_SEC = 120 * 86400

private let outdoorWorkoutPattern = "(outdoor|run|walk|hik|cycl|rid|trail|climb|ski|row|kayak)"
private let indoorWorkoutPattern =
    "(indoor|treadmill|elliptical|pool|swim|strength|yoga|pilates|badminton|gym|free_training|rope|boxing)"

/// 是否为应补全天气的户外运动：先排除室内关键字，再匹配户外关键字（不区分大小写子串匹配）。
/// 对应参考 `isOutdoorWorkoutForWeather`。
func isOutdoorWorkoutForWeather(_ workout: WorkoutRecord) -> Bool {
    let text = "\(workout.category) \(workout.sportKey)"
    if text.range(of: indoorWorkoutPattern, options: [.regularExpression, .caseInsensitive]) != nil {
        return false
    }
    return text.range(of: outdoorWorkoutPattern, options: [.regularExpression, .caseInsensitive]) != nil
}

/// 参考 `isoDateUtc`：`new Date(tsSec * 1000).toISOString().slice(0, 10)`。
private func isoDateUtc(_ tsSec: Int) -> String {
    TimeUtil.formatDateInTz(tsSec, timeZone: "UTC")
}

/// 默认请求实现：`URLSession.shared.data(for:)`，超时取 `timeoutMs` 毫秒；非 2xx 抛错。
private func defaultWeatherHttpGetJson(_ url: String, _ timeoutMs: Int) async throws -> Any {
    guard let urlObj = URL(string: url) else {
        throw URLError(.badURL)
    }
    var request = URLRequest(url: urlObj)
    request.httpMethod = "GET"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.timeoutInterval = Double(timeoutMs) / 1000.0
    let (data, response) = try await URLSession.shared.data(for: request)
    if let http = response as? HTTPURLResponse, http.statusCode < 200 || http.statusCode >= 300 {
        throw URLError(.badServerResponse)
    }
    return try JSONSerialization.jsonObject(with: data)
}

/// 单个逐小时样本（对应参考 `HourlySample`）。
struct HourlySample: Equatable {
    var ts: Double
    var tempC: Double
    var humidityPct: Int?
    var dewPointC: Double?
}

/// JS `Number.isFinite(v)`：仅接受数值（不接受字符串/布尔/null）。
private func strictFiniteNumber(_ raw: Any?) -> Double? {
    guard let raw = raw, !(raw is NSNull) else { return nil }
    guard let n = raw as? NSNumber else { return nil }
    // JSONSerialization 的布尔值为 __NSCFBoolean（objCType "c"）。
    if String(cString: n.objCType) == "c" { return nil }
    let d = n.doubleValue
    return d.isFinite ? d : nil
}

/// JS `Number(v)` 的有限数值转换（用于 `time` 数组元素的显式强制转换）。
private func jsNumberValue(_ raw: Any?) -> Double? {
    guard let raw = raw else { return nil }
    if raw is NSNull { return 0 }
    if let n = raw as? NSNumber {
        let boolType = String(cString: n.objCType) == "c"
        let d = boolType ? (n.boolValue ? 1.0 : 0.0) : n.doubleValue
        return d.isFinite ? d : nil
    }
    if let s = raw as? String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        guard let d = Double(t), d.isFinite else { return nil }
        return d
    }
    return nil
}

/// 解析 Open-Meteo `hourly` 负载；无效条目跳过（对应参考 `parseHourlySamples`）。
func parseHourlySamples(_ payload: Any?) -> [HourlySample] {
    guard let dict = payload as? [String: Any],
          let h = dict["hourly"] as? [String: Any],
          let timeArr = h["time"] as? [Any],
          let tempArr = h["temperature_2m"] as? [Any] else {
        return []
    }
    let humArr = h["relative_humidity_2m"] as? [Any]
    let dewArr = h["dew_point_2m"] as? [Any]
    var out: [HourlySample] = []
    let len = min(timeArr.count, tempArr.count)
    out.reserveCapacity(len)
    for i in 0..<len {
        guard let ts = jsNumberValue(timeArr[i]) else { continue }
        guard let temp = strictFiniteNumber(tempArr[i]) else { continue }
        let hum: Double? = {
            guard let arr = humArr, i < arr.count else { return nil }
            return strictFiniteNumber(arr[i])
        }()
        let dew: Double? = {
            guard let arr = dewArr, i < arr.count else { return nil }
            return strictFiniteNumber(arr[i])
        }()
        let humidityPct: Int? = hum.map { clamp(jsRoundInt($0), 0, 100) }
        out.append(
            HourlySample(
                ts: ts,
                tempC: round1(temp),
                humidityPct: humidityPct,
                dewPointC: dew.map { round1($0) }
            )
        )
    }
    return out
}

/// 在按 `ts` 升序排列的样本中二分查找最接近 `targetTs` 的样本；超过 90 分钟返回 nil。
/// 对应参考 `findNearestHourlySample`。
func findNearestHourlySample(_ samples: [HourlySample], targetTs: Double) -> HourlySample? {
    if samples.isEmpty { return nil }
    var lo = 0
    var hi = samples.count - 1
    while lo < hi {
        let mid = (lo + hi) / 2
        if samples[mid].ts < targetTs {
            lo = mid + 1
        } else {
            hi = mid
        }
    }
    var best = samples[lo]
    var bestDiff = abs(best.ts - targetTs)
    if lo > 0 {
        let prev = samples[lo - 1]
        let prevDiff = abs(prev.ts - targetTs)
        if prevDiff < bestDiff {
            best = prev
            bestDiff = prevDiff
        }
    }
    return bestDiff <= MAX_MATCH_GAP_SEC ? best : nil
}

/// JS 模板字符串 `${lat}` 的数字格式：整数值不带小数位（`25` 而非 `25.0`）。
private func jsNumberString(_ v: Double) -> String {
    if v.isFinite && v == v.rounded(.towardZero) && abs(v) < 1e15 {
        return String(Int(v))
    }
    return String(v)
}

/// 获取活动粗粒度位置的户外运动逐小时历史/近期天气，生成待写回的更新列表。
///
/// 对应参考 `fetchOutdoorWorkoutWeather`：仅对尚未缓存当前粗粒度位置天气、时间在
/// 120 天内且时区兼容的户外运动发起请求；archive 与 forecast 两个请求非致命，
/// 任一失败或离线时返回空/部分结果。
func fetchOutdoorWorkoutWeather(
    location: CoarseWeatherLocation?,
    workouts: [WorkoutRecord],
    nowSec: Int? = nil,
    timeoutMs: Int? = nil,
    httpGetJson: WeatherHttpGetJson? = nil
) async -> [WorkoutWeatherUpdate] {
    guard let loc = location,
          CoarseLocation.isValidCoarseLocation(loc.lat, loc.lon) else {
        return []
    }

    let lat = CoarseLocation.roundCoarseCoord(loc.lat)
    let lon = CoarseLocation.roundCoarseCoord(loc.lon)
    let locationKey = CoarseLocation.buildWeatherLocationKey(lat, lon)

    let now = nowSec ?? Int(Date().timeIntervalSince1970)
    let candidates = workouts.filter { w in
        if !isOutdoorWorkoutForWeather(w) { return false }
        if !Double(w.startTime).isFinite || w.startTime <= 0 { return false }
        if w.startTime > now || now - w.startTime > MAX_AGE_SEC { return false }
        if w.weatherCityId == locationKey,
           let t = w.weatherTempC, t.isFinite {
            return false
        }
        return CoarseLocation.isWorkoutTimezoneCompatible(w.tzOffsetMin, loc.tzOffsetMin)
    }

    if candidates.isEmpty { return [] }

    let getJson: WeatherHttpGetJson = httpGetJson ?? defaultWeatherHttpGetJson
    let timeout = timeoutMs ?? DEFAULT_TIMEOUT_MS
    let forecastCutoffTs = now - FORECAST_CUTOFF_DAYS * 86400

    let archiveCandidates = candidates.filter { $0.startTime < forecastCutoffTs }
    let recentCandidates = candidates.filter { $0.startTime >= forecastCutoffTs }

    var byTs: [Double: HourlySample] = [:]

    if !archiveCandidates.isEmpty {
        var minTs = archiveCandidates[0].startTime
        var maxTs = archiveCandidates[0].startTime
        for w in archiveCandidates {
            if w.startTime < minTs { minTs = w.startTime }
            if w.startTime > maxTs { maxTs = w.startTime }
        }
        let startDate = isoDateUtc(minTs - 86400)
        let endDate = isoDateUtc(min(now - 2 * 86400, maxTs + 86400))
        let url =
            "https://archive-api.open-meteo.com/v1/archive" +
            "?latitude=\(jsNumberString(lat))&longitude=\(jsNumberString(lon))" +
            "&start_date=\(startDate)&end_date=\(endDate)" +
            "&hourly=temperature_2m,relative_humidity_2m,dew_point_2m" +
            "&timezone=GMT&timeformat=unixtime"
        // 尽力而为：天气 API 故障绝不中断同步或设置。
        do {
            let json = try await getJson(url, timeout)
            for s in parseHourlySamples(json) {
                byTs[s.ts] = s
            }
        } catch {
            // Best-effort: never break sync or settings on weather API outage
        }
    }

    if !recentCandidates.isEmpty {
        let url =
            "https://api.open-meteo.com/v1/forecast" +
            "?latitude=\(jsNumberString(lat))&longitude=\(jsNumberString(lon))" +
            "&past_days=\(FORECAST_CUTOFF_DAYS + 1)&forecast_days=1" +
            "&hourly=temperature_2m,relative_humidity_2m,dew_point_2m" +
            "&timezone=GMT&timeformat=unixtime"
        // 尽力而为。
        do {
            let json = try await getJson(url, timeout)
            for s in parseHourlySamples(json) {
                byTs[s.ts] = s
            }
        } catch {
            // Best-effort
        }
    }

    if byTs.isEmpty { return [] }

    let sortedSamples = byTs.values.sorted { $0.ts < $1.ts }
    var updates: [WorkoutWeatherUpdate] = []
    for w in candidates {
        let midTs: Double
        if Double(w.endTime).isFinite && w.endTime > w.startTime {
            midTs = jsRound((Double(w.startTime) + Double(w.endTime)) / 2)
        } else {
            midTs = Double(w.startTime)
        }
        guard let match = findNearestHourlySample(sortedSamples, targetTs: midTs) else { continue }
        updates.append(
            WorkoutWeatherUpdate(
                startTime: w.startTime,
                sportKey: w.sportKey,
                weatherTempC: match.tempC,
                weatherHumidityPct: match.humidityPct,
                weatherDewPointC: match.dewPointC,
                weatherCityId: locationKey
            )
        )
    }
    return updates
}
