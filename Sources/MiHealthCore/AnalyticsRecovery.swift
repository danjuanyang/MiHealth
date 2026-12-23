import Foundation

/// 与原项目 `packages/core/src/analytics/recovery.ts` 逐行对应。

public struct RecoveryInput: Sendable, Equatable, Codable {
    public var hrvMs: Double?
    public var restingHrBpm: Double?
    public var sleepScore: Double?
    public var spo2Avg: Double?
    public var baselineHrvValues: [Double]
    public var baselineRhrValues: [Double]
    /// 跨时区昼夜节律适应期内，把负向 HRV/RHR Z 分数按 0.65 倍软化。
    public var jetLagProtection: Bool

    public init(
        hrvMs: Double? = nil,
        restingHrBpm: Double? = nil,
        sleepScore: Double? = nil,
        spo2Avg: Double? = nil,
        baselineHrvValues: [Double] = [],
        baselineRhrValues: [Double] = [],
        jetLagProtection: Bool = false
    ) {
        self.hrvMs = hrvMs
        self.restingHrBpm = restingHrBpm
        self.sleepScore = sleepScore
        self.spo2Avg = spo2Avg
        self.baselineHrvValues = baselineHrvValues
        self.baselineRhrValues = baselineRhrValues
        self.jetLagProtection = jetLagProtection
    }
}

public enum RecoveryZone: String, Sendable, Equatable, Codable {
    case green
    case yellow
    case red
    case calibrating
    case pending
}

public struct RecoveryResult: Sendable, Equatable, Codable {
    public var score: Int?
    public var zone: RecoveryZone
    public var calibrating: Bool
    public var hrvComponent: Int?
    public var rhrComponent: Int?
    public var sleepComponent: Double?
    public var hrvBaseline: BaselineStats?
    public var rhrBaseline: BaselineStats?
    public var hrvDeltaPct: Int?
    public var rhrDeltaBpm: Double?
    public var spo2Penalty: Int
    public var notes: [String]

    public init(
        score: Int?,
        zone: RecoveryZone,
        calibrating: Bool,
        hrvComponent: Int?,
        rhrComponent: Int?,
        sleepComponent: Double?,
        hrvBaseline: BaselineStats?,
        rhrBaseline: BaselineStats?,
        hrvDeltaPct: Int?,
        rhrDeltaBpm: Double?,
        spo2Penalty: Int,
        notes: [String]
    ) {
        self.score = score
        self.zone = zone
        self.calibrating = calibrating
        self.hrvComponent = hrvComponent
        self.rhrComponent = rhrComponent
        self.sleepComponent = sleepComponent
        self.hrvBaseline = hrvBaseline
        self.rhrBaseline = rhrBaseline
        self.hrvDeltaPct = hrvDeltaPct
        self.rhrDeltaBpm = rhrDeltaBpm
        self.spo2Penalty = spo2Penalty
        self.notes = notes
    }
}

public enum HrvTrendStatus: String, Sendable, Equatable, Codable {
    case balanced
    case unbalancedLow = "unbalanced_low"
    case low
    case unbalancedHigh = "unbalanced_high"
    case calibrating
}

public struct HrvStatusResult: Sendable, Equatable, Codable {
    public var status: HrvTrendStatus
    /// 7 天滚动几何平均夜间 HRV（ms）。
    public var rolling7dGeoMean: Double?
    /// 60 天个人几何基线均值（ms，MAD-Winsorized）。
    public var baselineGeoMean: Double?
    /// 7 日均值 ln(HRV) 相对 60 天个人 ln(HRV) 基线的标准化 Z 分数。
    public var zScore: Double?
    /// 7 日几何均值相对 60 天基线的带符号百分比差。
    public var deltaPct: Int?
    public var recent7dCount: Int
    public var baselineCount: Int
    /// 个人平衡走廊下界（ms，ln 空间 -0.5 SD SWC）。
    public var balancedLowMs: Double?
    /// 个人平衡走廊上界（ms，ln 空间 +1.0 SD）。
    public var balancedHighMs: Double?

    public init(
        status: HrvTrendStatus,
        rolling7dGeoMean: Double?,
        baselineGeoMean: Double?,
        zScore: Double?,
        deltaPct: Int?,
        recent7dCount: Int,
        baselineCount: Int,
        balancedLowMs: Double?,
        balancedHighMs: Double?
    ) {
        self.status = status
        self.rolling7dGeoMean = rolling7dGeoMean
        self.baselineGeoMean = baselineGeoMean
        self.zScore = zScore
        self.deltaPct = deltaPct
        self.recent7dCount = recent7dCount
        self.baselineCount = baselineCount
        self.balancedLowMs = balancedLowMs
        self.balancedHighMs = balancedHighMs
    }
}

public enum RecoveryAnalytics {
    /// 把 Z 分数映射到 5–100 的恢复度子分，个人基线处居中于 70：
    /// z = +2.0 → 100，z = +1.5 → 93，z = 0 → 70，z = -1.5 → 31，z = -2.5 → 5。
    /// 负向斜率更陡，保证严重疾病/疲劳能可靠落入红色区间。
    static func zScoreToSubScore(_ z: Double) -> Int {
        let clamped = max(-2.5, min(2.0, z))
        let score = clamped >= 0 ? 70 + clamped * 15 : 70 + clamped * 26
        return JsMath.roundInt(max(5, min(100, score)))
    }

    /// 计算每日恢复度（0–100），使用 60 天滚动个人基线：
    /// 夜间 ln(HRV) Z 分数（权重 45%）、静息心率反向 Z 分数（权重 30%）、睡眠表现分（权重 25%）。
    /// 当日缺少 HRV 或 RHR 时自动重新归一化权重。
    public static func calculateRecovery(_ input: RecoveryInput) -> RecoveryResult {
        var notes: [String] = []

        // HRV 基线在对数空间（Plews / Buchheit lnRMSSD 方法）
        let validHrv = input.baselineHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
        let validRhr = input.baselineRhrValues.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }

        let rawHrvStats = computeBaselineStats(validHrv, minStd: 5)
        let lnHrvStats = computeBaselineStats(validHrv.map { log($0) }, minStd: 0.12)
        let rhrStats = computeBaselineStats(validRhr, minStd: 2.5)

        var hrvComponent: Int?
        var hrvDeltaPct: Int?
        var jetLagDamped = false
        if let hrvMs = input.hrvMs, hrvMs.isFinite, hrvMs >= 5, hrvMs <= 300 {
            if let lnHrvStats, rawHrvStats != nil {
                // 与几何基线均值 exp(mean(ln HRV)) 比较，使差值符号始终与 ln(HRV) Z 分数一致
                // （避免 Jensen 不等式造成的符号矛盾）。
                let geoMean = exp(lnHrvStats.mean)
                hrvDeltaPct = JsMath.roundInt(((hrvMs - geoMean) / geoMean) * 100)
                if validHrv.count >= 3 {
                    let rawZ = (log(hrvMs) - lnHrvStats.mean) / lnHrvStats.std
                    let z = (input.jetLagProtection && rawZ < 0) ? rawZ * 0.65 : rawZ
                    if input.jetLagProtection && rawZ < 0 { jetLagDamped = true }
                    hrvComponent = zScoreToSubScore(z)
                } else {
                    // 至少 3 晚历史才允许完整的 Z 分数摆动（防止第 2 天断崖）
                    hrvComponent = 70
                }
            } else {
                // 基线建立前的首日回退
                hrvComponent = 70
            }
        } else {
            notes.append("no_hrv")
        }

        var rhrComponent: Int?
        var rhrDeltaBpm: Double?
        if let restingHrBpm = input.restingHrBpm,
           restingHrBpm.isFinite, restingHrBpm >= 30, restingHrBpm <= 130 {
            if let rhrStats {
                rhrDeltaBpm = JsMath.round1(restingHrBpm - rhrStats.mean)
                if validRhr.count >= 3 {
                    // 静息心率低于基线代表恢复更好（反向 Z 分数）
                    let rawZ = (rhrStats.mean - restingHrBpm) / rhrStats.std
                    let z = (input.jetLagProtection && rawZ < 0) ? rawZ * 0.65 : rawZ
                    if input.jetLagProtection && rawZ < 0 { jetLagDamped = true }
                    rhrComponent = zScoreToSubScore(z)
                } else {
                    rhrComponent = 70
                }
            } else {
                rhrComponent = 70
            }
        }

        if jetLagDamped {
            notes.append("jet_lag_protected")
        }

        let sleepComponent: Double? = input.sleepScore.flatMap { $0.isFinite ? $0 : nil }

        // 只要有一个依赖基线的分量其个人历史不足 7 天，就处于校准中。
        let calibrating =
            (hrvComponent != nil && validHrv.count < 7) ||
            (rhrComponent != nil && validRhr.count < 7)

        // 加权合成并动态归一化。
        // 当一个生理基线已建立（>= 3 天）而另一个尚未建立（< 3 天，例如从无 HRV 手环升级到有 HRV 手环）时，
        // 把占位的 70 从加权平均中剔除，避免它以 45% 的权重稀释已成立的疾病/疲劳信号。
        let hrvEstablished = hrvComponent != nil && validHrv.count >= 3
        let rhrEstablished = rhrComponent != nil && validRhr.count >= 3
        let includeHrvWeight = hrvComponent != nil && (hrvEstablished || !rhrEstablished)
        let includeRhrWeight = rhrComponent != nil && (rhrEstablished || !hrvEstablished)

        var weighted: [(score: Double, weight: Double)] = []
        if includeHrvWeight, let hrvComponent {
            weighted.append((Double(hrvComponent), 0.45))
        }
        if includeRhrWeight, let rhrComponent {
            weighted.append((Double(rhrComponent), 0.3))
        }
        if let sleepComponent {
            weighted.append((sleepComponent, 0.25))
        }

        let roundedHrvBaseline: BaselineStats? = {
            guard let rawHrvStats, let lnHrvStats else { return nil }
            return BaselineStats(
                mean: JsMath.round1(exp(lnHrvStats.mean)),
                std: JsMath.round1(rawHrvStats.std),
                count: rawHrvStats.count
            )
        }()
        let roundedRhrBaseline: BaselineStats? = rhrStats.map {
            BaselineStats(mean: JsMath.round1($0.mean), std: JsMath.round1($0.std), count: $0.count)
        }

        if weighted.isEmpty {
            notes.append("awaiting_sleep")
            return RecoveryResult(
                score: nil,
                zone: .pending,
                calibrating: calibrating,
                hrvComponent: hrvComponent,
                rhrComponent: rhrComponent,
                sleepComponent: sleepComponent,
                hrvBaseline: roundedHrvBaseline,
                rhrBaseline: roundedRhrBaseline,
                hrvDeltaPct: hrvDeltaPct,
                rhrDeltaBpm: rhrDeltaBpm,
                spo2Penalty: 0,
                notes: notes
            )
        }

        let totalWeight = weighted.reduce(0.0) { $0 + $1.weight }
        var score = weighted.reduce(0.0) { $0 + $1.score * ($1.weight / totalWeight) }

        // 夜间血氧异常偏低（< 94%）时施加轻微惩罚
        var spo2Penalty = 0
        if let spo2Avg = input.spo2Avg, spo2Avg > 0, spo2Avg < 94 {
            spo2Penalty = min(15, JsMath.roundInt((94 - spo2Avg) * 5))
            score -= Double(spo2Penalty)
            notes.append("low_spo2")
        }

        let finalScore = JsMath.roundInt(max(1, min(100, score)))
        let hasBaselineComponent = hrvComponent != nil || rhrComponent != nil
        let allBaselineUnestablished =
            hasBaselineComponent &&
            (hrvComponent == nil || validHrv.count < 3) &&
            (rhrComponent == nil || validRhr.count < 3)
        let zone: RecoveryZone
        if allBaselineUnestablished {
            zone = .calibrating
        } else if finalScore >= 67 {
            zone = .green
        } else if finalScore >= 34 {
            zone = .yellow
        } else {
            zone = .red
        }

        return RecoveryResult(
            score: finalScore,
            zone: zone,
            calibrating: calibrating,
            hrvComponent: hrvComponent,
            rhrComponent: rhrComponent,
            sleepComponent: sleepComponent,
            hrvBaseline: roundedHrvBaseline,
            rhrBaseline: roundedRhrBaseline,
            hrvDeltaPct: hrvDeltaPct,
            rhrDeltaBpm: rhrDeltaBpm,
            spo2Penalty: spo2Penalty,
            notes: notes
        )
    }

    /// 计算 7 天滚动夜间 HRV 相对个人 60 天 ln(rMSSD) 基线的适应状态，
    /// 使用 Plews / Laursen / Buchheit 最小有意义变化（SWC = 0.5 SD）。
    public static func calculateHrvStatus(
        recent7dHrvValues: [Double],
        baseline60dHrvValues: [Double]
    ) -> HrvStatusResult {
        let valid7d = recent7dHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
        let valid60d = baseline60dHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }

        let ln7dMean: Double? = valid7d.isEmpty
            ? nil
            : valid7d.reduce(0.0) { $0 + log($1) } / Double(valid7d.count)
        let rolling7dGeoMean: Double? = ln7dMean.map { JsMath.round1(exp($0)) }

        let lnBaseStats: BaselineStats? = valid60d.isEmpty
            ? nil
            : computeBaselineStats(valid60d.map { log($0) }, minStd: 0.12)
        let baselineGeoMean: Double? = lnBaseStats.map { JsMath.round1(exp($0.mean)) }

        guard valid7d.count >= 3,
              valid60d.count >= 14,
              let ln7dMean,
              let lnBaseStats else {
            return HrvStatusResult(
                status: .calibrating,
                rolling7dGeoMean: rolling7dGeoMean,
                baselineGeoMean: baselineGeoMean,
                zScore: nil,
                deltaPct: nil,
                recent7dCount: valid7d.count,
                baselineCount: valid60d.count,
                balancedLowMs: nil,
                balancedHighMs: nil
            )
        }

        let z = (ln7dMean - lnBaseStats.mean) / lnBaseStats.std
        let exp7d = exp(ln7dMean)
        let expBase = exp(lnBaseStats.mean)
        let deltaPct = JsMath.roundInt(((exp7d - expBase) / expBase) * 100)
        let balancedLowMs = JsMath.round1(exp(lnBaseStats.mean - 0.5 * lnBaseStats.std))
        let balancedHighMs = JsMath.round1(exp(lnBaseStats.mean + 1.0 * lnBaseStats.std))

        let status: HrvTrendStatus
        if z < -1.0 {
            status = .low
        } else if z < -0.5 {
            status = .unbalancedLow
        } else if z > 1.0 {
            status = .unbalancedHigh
        } else {
            status = .balanced
        }

        return HrvStatusResult(
            status: status,
            rolling7dGeoMean: rolling7dGeoMean,
            baselineGeoMean: baselineGeoMean,
            zScore: Double(JsMath.roundInt(z * 100)) / 100,
            deltaPct: deltaPct,
            recent7dCount: valid7d.count,
            baselineCount: valid60d.count,
            balancedLowMs: balancedLowMs,
            balancedHighMs: balancedHighMs
        )
    }
}
