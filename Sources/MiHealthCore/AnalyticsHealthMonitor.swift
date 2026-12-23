import Foundation

/// 与原项目 `packages/core/src/analytics/healthMonitor.ts` 逐行对应。
///
/// 基于滚动 60 天个人基线（RHR、ln(HRV)、隔夜 SpO2 中位数、可选呼吸率）评估早期生理异常 /
/// 疾病雷达信号。首周校准期内避免误报（Z 分数偏离要求 >= 7 个基线日），
/// 同时捕捉典型自主神经应激特征：RHR >= +2 SD 合并 ln(HRV) <= -1.5 SD，或隔夜 SpO2 偏低（< 94%）。

public enum HealthSignalKey: String, Sendable, Equatable, Codable {
    case rhr
    case hrv
    case spo2
    case breathRate = "breath_rate"
}

public enum HealthSignalSeverity: String, Sendable, Equatable, Codable {
    case normal
    case elevated
    case alert
    case noData = "no_data"
}

public enum HealthMonitorStatus: String, Sendable, Equatable, Codable {
    case normal
    case watch
    case alert
    case calibrating
}

public enum HealthMonitorReasonCode: String, Sendable, Equatable, Codable {
    case rhrHrvStrain = "rhr_hrv_strain"
    case lowSpo2 = "low_spo2"
    case rhrSpike = "rhr_spike"
    case hrvDrop = "hrv_drop"
    case breathRateElevated = "breath_rate_elevated"
}

public struct HealthMonitorSignal: Sendable, Equatable, Codable {
    public var key: HealthSignalKey
    public var severity: HealthSignalSeverity
    public var value: Double?
    public var baselineMean: Double?
    public var zScore: Double?
    /// 相对基线的有符号偏差（RHR 为 bpm，HRV 为 %，SpO2 为百分点，breath_rate 为 次/分）。
    public var delta: Double?

    public init(
        key: HealthSignalKey,
        severity: HealthSignalSeverity,
        value: Double?,
        baselineMean: Double?,
        zScore: Double?,
        delta: Double?
    ) {
        self.key = key
        self.severity = severity
        self.value = value
        self.baselineMean = baselineMean
        self.zScore = zScore
        self.delta = delta
    }
}

public struct HealthMonitorInput: Sendable, Equatable {
    public var hrvMs: Double?
    public var restingHrBpm: Double?
    /// 抗离群的隔夜 SpO2 中位数（要求 >= 3 个隔夜样本）。
    public var overnightSpo2Median: Double?
    public var breathRate: Double?
    public var baselineHrvValues: [Double]
    public var baselineRhrValues: [Double]
    public var baselineSpo2Values: [Double]
    public var baselineBreathRateValues: [Double]
    /// 跨时区适应中为 true：抑制仅由 RHR/HRV 引起的边缘 `watch` 告警，
    /// 但保留所有 `alert` 以及 SpO2 / 呼吸率告警。
    public var jetLagProtection: Bool

    public init(
        hrvMs: Double?,
        restingHrBpm: Double?,
        overnightSpo2Median: Double? = nil,
        breathRate: Double? = nil,
        baselineHrvValues: [Double],
        baselineRhrValues: [Double],
        baselineSpo2Values: [Double] = [],
        baselineBreathRateValues: [Double] = [],
        jetLagProtection: Bool = false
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

public struct HealthMonitorResult: Sendable, Equatable, Codable {
    public var status: HealthMonitorStatus
    public var flaggedCount: Int
    public var signals: [HealthMonitorSignal]
    public var reasonCodes: [HealthMonitorReasonCode]
    /// 生理异常强到足以建议休息 / 限制每日 strain 时为 true。
    public var recommendRest: Bool

    public init(
        status: HealthMonitorStatus,
        flaggedCount: Int,
        signals: [HealthMonitorSignal],
        reasonCodes: [HealthMonitorReasonCode],
        recommendRest: Bool
    ) {
        self.status = status
        self.flaggedCount = flaggedCount
        self.signals = signals
        self.reasonCodes = reasonCodes
        self.recommendRest = recommendRest
    }
}

public enum HealthMonitor {
    private static let minBaselineDays = 7

    public static func calculate(_ input: HealthMonitorInput) -> HealthMonitorResult {
        let validRhr = input.baselineRhrValues.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
        let validHrv = input.baselineHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
        let validSpo2Base = input.baselineSpo2Values.filter { $0.isFinite && $0 >= 70 && $0 <= 100 }
        let validBreathBase = input.baselineBreathRateValues.filter { $0.isFinite && $0 >= 6 && $0 <= 40 }

        // 1. 静息心率信号
        var rhrSignal = HealthMonitorSignal(
            key: .rhr, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
        )
        var rhrCalibrated = false
        if let rhr = input.restingHrBpm, rhr.isFinite, rhr >= 30, rhr <= 130 {
            rhrSignal.value = jsRound1(rhr)
            if validRhr.count >= minBaselineDays {
                if let stats = computeBaselineStats(validRhr, minStd: 2.5) {
                    rhrCalibrated = true
                    let delta = jsRound1(rhr - stats.mean)
                    let z = (rhr - stats.mean) / stats.std
                    rhrSignal.baselineMean = jsRound1(stats.mean)
                    rhrSignal.delta = delta
                    rhrSignal.zScore = jsRound2(z)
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

        // 2. 隔夜 ln(HRV) 信号
        var hrvSignal = HealthMonitorSignal(
            key: .hrv, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
        )
        var hrvCalibrated = false
        if let hrv = input.hrvMs, hrv.isFinite, hrv >= 5, hrv <= 300 {
            hrvSignal.value = jsRound1(hrv)
            if validHrv.count >= minBaselineDays {
                if let lnStats = computeBaselineStats(validHrv.map { log($0) }, minStd: 0.12) {
                    hrvCalibrated = true
                    let geoMean = exp(lnStats.mean)
                    let deltaPct = jsRound(((hrv - geoMean) / geoMean) * 100)
                    let z = (log(hrv) - lnStats.mean) / lnStats.std
                    hrvSignal.baselineMean = jsRound1(geoMean)
                    hrvSignal.delta = deltaPct
                    hrvSignal.zScore = jsRound2(z)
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

        // 3. 隔夜 SpO2 中位数信号（存在 >= 3 个隔夜读数时始终生效）
        var spo2Signal = HealthMonitorSignal(
            key: .spo2, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
        )
        var spo2Evaluated = false
        if let spo2 = input.overnightSpo2Median, spo2.isFinite, spo2 >= 70, spo2 <= 100 {
            spo2Evaluated = true
            let val = jsRound1(spo2)
            spo2Signal.value = val
            let spo2Stats = validSpo2Base.count >= minBaselineDays
                ? computeBaselineStats(validSpo2Base, minStd: 0.8)
                : nil
            if let spo2Stats {
                spo2Signal.baselineMean = jsRound1(spo2Stats.mean)
                spo2Signal.delta = jsRound1(val - spo2Stats.mean)
                spo2Signal.zScore = jsRound2((val - spo2Stats.mean) / spo2Stats.std)
            }
            let personalDropAlert = spo2Stats != nil
                && val <= (spo2Stats?.mean ?? 0) - 2.5
                && val < 95.5
            if val < 94 || personalDropAlert {
                spo2Signal.severity = .alert
            } else if val < 95 {
                spo2Signal.severity = .elevated
            } else {
                spo2Signal.severity = .normal
            }
        }

        // 4. 隔夜呼吸率信号（手环上报时）
        var breathSignal = HealthMonitorSignal(
            key: .breathRate, severity: .noData, value: nil, baselineMean: nil, zScore: nil, delta: nil
        )
        var breathEvaluated = false
        if let breath = input.breathRate, breath.isFinite, breath >= 6, breath <= 40 {
            breathEvaluated = true
            let val = jsRound1(breath)
            breathSignal.value = val
            let breathStats = validBreathBase.count >= minBaselineDays
                ? computeBaselineStats(validBreathBase, minStd: 1.0)
                : nil
            if let breathStats {
                breathSignal.baselineMean = jsRound1(breathStats.mean)
                breathSignal.delta = jsRound1(val - breathStats.mean)
                breathSignal.zScore = jsRound2((val - breathStats.mean) / breathStats.std)
            }
            let personalSpikeAlert = breathStats != nil
                && (breathSignal.zScore ?? 0) >= 2.0
                && val - (breathStats?.mean ?? 0) >= 2.0
            let personalElevated = breathStats != nil
                && (breathSignal.zScore ?? 0) >= 1.5
                && val - (breathStats?.mean ?? 0) >= 1.5

            if val >= 21 || personalSpikeAlert {
                breathSignal.severity = .alert
            } else if val >= 20 || personalElevated {
                breathSignal.severity = .elevated
            } else {
                breathSignal.severity = .normal
            }
        }

        let signals = [rhrSignal, hrvSignal, spo2Signal, breathSignal]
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
            (rhrSignal.zScore != nil && (rhrSignal.zScore ?? 0) >= 2.5 && flaggedSignals.count >= 2)

        let isWatch: Bool
        if isAlert {
            isWatch = false
        } else if input.jetLagProtection {
            isWatch =
                breathAlert ||
                (rhrSignal.zScore != nil && (rhrSignal.zScore ?? 0) >= 2.5 && (rhrSignal.delta ?? 0) >= 6.0) ||
                (hrvSignal.zScore != nil && (hrvSignal.zScore ?? 0) <= -2.5) ||
                (rhrAlert && hrvFlagged) ||
                (hrvAlert && rhrFlagged)
        } else {
            isWatch =
                (rhrFlagged && hrvFlagged) ||
                rhrAlert ||
                breathAlert ||
                (hrvSignal.zScore != nil && (hrvSignal.zScore ?? 0) <= -2.0)
        }

        let hasAnyEvaluated = rhrCalibrated || hrvCalibrated || spo2Evaluated || breathEvaluated

        let status: HealthMonitorStatus = isAlert
            ? .alert
            : (isWatch ? .watch : (hasAnyEvaluated ? .normal : .calibrating))

        return HealthMonitorResult(
            status: status,
            flaggedCount: flaggedSignals.count,
            signals: signals,
            reasonCodes: (status == .alert || status == .watch) ? reasonCodes : [],
            recommendRest: status == .alert
        )
    }
}
