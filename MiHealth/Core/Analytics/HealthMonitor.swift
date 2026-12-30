import Foundation

/// 健康异常雷达（Health Monitor / Illness Radar），逐行移植参考 `packages/core/src/analytics/healthMonitor.ts`。
///
/// 从滚动 60 天个人基线评估早期生理异常信号：
/// 1. 静息心率（RHR）
/// 2. 夜间 ln(HRV)
/// 3. 夜间 SpO2 中位数（有效样本 ≥ 3 时才评估）
/// 4. 夜间呼吸频率（手环上报时）
///
/// 前 7 天校准期不触发 Z 分数告警；`jetLagProtection` 抑制边缘 RHR/HRV 的 `watch`，
/// 但保留所有 `alert` 与 SpO2/呼吸告警。

/// 信号键（`HealthSignalKey`）。
enum HealthSignalKey: String, Codable, Equatable, Hashable {
    case rhr
    case hrv
    case spo2
    case breathRate = "breath_rate"
}

/// 信号严重级别（`HealthSignalSeverity`）。
enum HealthSignalSeverity: String, Codable, Equatable {
    case normal
    case elevated
    case alert
    case noData = "no_data"
}

/// 雷达整体状态（`HealthMonitorStatus`）。
enum HealthMonitorStatus: String, Codable, Equatable {
    case normal
    case watch
    case alert
    case calibrating
}

/// 告警原因码（`HealthMonitorReasonCode`）。
enum HealthMonitorReasonCode: String, Codable, Equatable {
    case rhrHrvStrain = "rhr_hrv_strain"
    case lowSpo2 = "low_spo2"
    case rhrSpike = "rhr_spike"
    case hrvDrop = "hrv_drop"
    case breathRateElevated = "breath_rate_elevated"
}

/// 单项信号（`HealthMonitorSignal`）。
struct HealthMonitorSignal: Codable, Equatable {
    var key: HealthSignalKey
    var severity: HealthSignalSeverity
    var value: Double?
    var baselineMean: Double?
    var zScore: Double?
    /// 相对基线的带符号差值（RHR 为 bpm，HRV 为 %，SpO2 为百分点，breath_rate 为 br/min）。
    var delta: Double?
}

/// 健康雷达输入（`HealthMonitorInput`）。
struct HealthMonitorInput: Equatable {
    var hrvMs: Double?
    var restingHrBpm: Double?
    /// 抗离群值的夜间 SpO2 中位数（需 ≥ 3 个夜间样本）。
    var overnightSpo2Median: Double?
    var breathRate: Double?
    var baselineHrvValues: [Double]
    var baselineRhrValues: [Double]
    var baselineSpo2Values: [Double]?
    var baselineBreathRateValues: [Double]?
    /// 跨时区调整期间为 true：抑制边缘 RHR/HRV-only `watch`，保留所有 `alert` 与 SpO2/呼吸告警。
    var jetLagProtection: Bool?

    init(
        hrvMs: Double?,
        restingHrBpm: Double?,
        overnightSpo2Median: Double? = nil,
        breathRate: Double? = nil,
        baselineHrvValues: [Double],
        baselineRhrValues: [Double],
        baselineSpo2Values: [Double]? = nil,
        baselineBreathRateValues: [Double]? = nil,
        jetLagProtection: Bool? = nil
    ) {
        self.hrvMs = hrvMs
        self.restingHrBpm = restingHrBpm
        self.overnightSpo2Median = overnightSpo2Median
        self.breathRate = breathRate
        self.baselineHrvValues = baselineHrvValues
        self.baselineRhrValues = baselineRhrValues
        self.baselineSpo2Values = baselineSpo2Values
        self.baselineBreathRateValues = baselineBreathRateValues
        self.jetLagProtection = jetLagProtection
    }
}

/// 健康雷达结果（`HealthMonitorResult`）。
struct HealthMonitorResult: Codable, Equatable {
    var status: HealthMonitorStatus
    var flaggedCount: Int
    var signals: [HealthMonitorSignal]
    var reasonCodes: [HealthMonitorReasonCode]
    /// 生理异常足够强，建议休息/限制当日负荷。
    var recommendRest: Bool
}

private let MIN_BASELINE_DAYS = 7

/// 评估早期生理异常 / 疾病雷达信号（`calculateHealthMonitor`）。
func calculateHealthMonitor(_ input: HealthMonitorInput) -> HealthMonitorResult {
    let validRhr = input.baselineRhrValues.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
    let validHrv = input.baselineHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
    let validSpo2Base = (input.baselineSpo2Values ?? []).filter { $0.isFinite && $0 >= 70 && $0 <= 100 }
    let validBreathBase = (input.baselineBreathRateValues ?? []).filter { $0.isFinite && $0 >= 6 && $0 <= 40 }
    let jetLag = input.jetLagProtection == true

    // 1. Resting Heart Rate signal
    var rhrSignal = HealthMonitorSignal(
        key: .rhr, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
    )
    var rhrCalibrated = false
    if let restingHr = input.restingHrBpm,
       restingHr.isFinite,
       restingHr >= 30,
       restingHr <= 130 {
        rhrSignal.value = round1(restingHr)
        if validRhr.count >= MIN_BASELINE_DAYS {
            if let stats = computeStats(validRhr, minStd: 2.5) {
                rhrCalibrated = true
                let delta = round1(restingHr - stats.mean)
                let z = (restingHr - stats.mean) / stats.std
                rhrSignal.baselineMean = round1(stats.mean)
                rhrSignal.delta = delta
                rhrSignal.zScore = round2(z)
                if z >= 2.0 && delta >= 4.0 {
                    rhrSignal.severity = .alert
                } else if z >= 1.5 && delta >= 3.0 {
                    rhrSignal.severity = .elevated
                } else {
                    rhrSignal.severity = .normal
                }
            }
        }
    }

    // 2. Overnight ln(HRV) signal
    var hrvSignal = HealthMonitorSignal(
        key: .hrv, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
    )
    var hrvCalibrated = false
    if let hrvMs = input.hrvMs,
       hrvMs.isFinite,
       hrvMs >= 5,
       hrvMs <= 300 {
        hrvSignal.value = round1(hrvMs)
        if validHrv.count >= MIN_BASELINE_DAYS {
            if let lnStats = computeStats(validHrv.map { log($0) }, minStd: 0.12) {
                hrvCalibrated = true
                let geoMean = exp(lnStats.mean)
                let deltaPct = jsRound(((hrvMs - geoMean) / geoMean) * 100)
                let z = (log(hrvMs) - lnStats.mean) / lnStats.std
                hrvSignal.baselineMean = round1(geoMean)
                hrvSignal.delta = deltaPct
                hrvSignal.zScore = round2(z)
                if z <= -1.5 {
                    hrvSignal.severity = .alert
                } else if z <= -1.0 {
                    hrvSignal.severity = .elevated
                } else {
                    hrvSignal.severity = .normal
                }
            }
        }
    }

    // 3. Overnight SpO2 median signal (always active when >= 3 overnight readings exist)
    var spo2Signal = HealthMonitorSignal(
        key: .spo2, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
    )
    var spo2Evaluated = false
    if let spo2Median = input.overnightSpo2Median,
       spo2Median.isFinite,
       spo2Median >= 70,
       spo2Median <= 100 {
        spo2Evaluated = true
        let val = round1(spo2Median)
        spo2Signal.value = val
        let spo2Stats: BaselineStats? =
            validSpo2Base.count >= MIN_BASELINE_DAYS ? computeStats(validSpo2Base, minStd: 0.8) : nil
        if let stats = spo2Stats {
            spo2Signal.baselineMean = round1(stats.mean)
            spo2Signal.delta = round1(val - stats.mean)
            spo2Signal.zScore = round2((val - stats.mean) / stats.std)
        }
        let personalDropAlert: Bool
        if let stats = spo2Stats {
            personalDropAlert = val <= stats.mean - 2.5 && val < 95.5
        } else {
            personalDropAlert = false
        }
        if val < 94 || personalDropAlert {
            spo2Signal.severity = .alert
        } else if val < 95 {
            spo2Signal.severity = .elevated
        } else {
            spo2Signal.severity = .normal
        }
    }

    // 4. Overnight Respiratory Rate signal (when reported by band)
    var breathSignal = HealthMonitorSignal(
        key: .breathRate, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
    )
    var breathEvaluated = false
    if let breathRate = input.breathRate,
       breathRate.isFinite,
       breathRate >= 6,
       breathRate <= 40 {
        breathEvaluated = true
        let val = round1(breathRate)
        breathSignal.value = val
        let breathStats: BaselineStats? =
            validBreathBase.count >= MIN_BASELINE_DAYS ? computeStats(validBreathBase, minStd: 1.0) : nil
        if let stats = breathStats {
            breathSignal.baselineMean = round1(stats.mean)
            breathSignal.delta = round1(val - stats.mean)
            breathSignal.zScore = round2((val - stats.mean) / stats.std)
        }
        let personalSpikeAlert: Bool
        let personalElevated: Bool
        if let stats = breathStats, let z = breathSignal.zScore {
            personalSpikeAlert = z >= 2.0 && val - stats.mean >= 2.0
            personalElevated = z >= 1.5 && val - stats.mean >= 1.5
        } else {
            personalSpikeAlert = false
            personalElevated = false
        }

        if val >= 21 || personalSpikeAlert {
            breathSignal.severity = .alert
        } else if val >= 20 || personalElevated {
            breathSignal.severity = .elevated
        } else {
            breathSignal.severity = .normal
        }
    }

    let signals: [HealthMonitorSignal] = [rhrSignal, hrvSignal, spo2Signal, breathSignal]
    let flaggedSignals = signals.filter { $0.severity == .alert || $0.severity == .elevated }
    let alertSignals = signals.filter { $0.severity == .alert }

    let rhrAlert = rhrSignal.severity == .alert
    let hrvAlert = hrvSignal.severity == .alert
    let spo2Alert = spo2Signal.severity == .alert
    let breathAlert = breathSignal.severity == .alert

    let rhrFlagged = rhrAlert || rhrSignal.severity == .elevated
    let hrvFlagged = hrvAlert || hrvSignal.severity == .elevated

    var reasonCodes: [HealthMonitorReasonCode] = []
    if rhrFlagged && hrvFlagged {
        reasonCodes.append(.rhrHrvStrain)
    } else {
        if rhrAlert { reasonCodes.append(.rhrSpike) }
        if hrvAlert { reasonCodes.append(.hrvDrop) }
    }
    if spo2Alert { reasonCodes.append(.lowSpo2) }
    if breathAlert { reasonCodes.append(.breathRateElevated) }

    let isAlert =
        (rhrAlert && hrvAlert) ||
        spo2Alert ||
        alertSignals.count >= 2 ||
        ((rhrSignal.zScore ?? -Double.infinity) >= 2.5 && flaggedSignals.count >= 2)

    let isWatch: Bool
    if jetLag {
        isWatch =
            !isAlert &&
            (breathAlert ||
                ((rhrSignal.zScore ?? -Double.infinity) >= 2.5 && (rhrSignal.delta ?? 0) >= 6.0) ||
                ((hrvSignal.zScore ?? Double.infinity) <= -2.5) ||
                (rhrAlert && hrvFlagged) ||
                (hrvAlert && rhrFlagged))
    } else {
        isWatch =
            !isAlert &&
            ((rhrFlagged && hrvFlagged) ||
                rhrAlert ||
                breathAlert ||
                ((hrvSignal.zScore ?? Double.infinity) <= -2.0))
    }

    let hasAnyEvaluated = rhrCalibrated || hrvCalibrated || spo2Evaluated || breathEvaluated

    let status: HealthMonitorStatus
    if isAlert {
        status = .alert
    } else if isWatch {
        status = .watch
    } else if hasAnyEvaluated {
        status = .normal
    } else {
        status = .calibrating
    }

    return HealthMonitorResult(
        status: status,
        flaggedCount: flaggedSignals.count,
        signals: signals,
        reasonCodes: (status == .alert || status == .watch) ? reasonCodes : [],
        recommendRest: status == .alert
    )
}
