import Foundation

/// 恢复度（Recovery）统计内核，逐行移植参考 `packages/core/src/analytics/recovery.ts`。
///
/// 以滚动 60 天个人基线计算夜间恢复分数（0–100）：
/// - 夜间 ln(HRV) Z 分数（权重 45%）
/// - 静息心率反向 Z 分数（权重 30%）
/// - 睡眠表现分（权重 25%）
///
/// HRV 或 RHR 缺失时动态归一化权重；基线不足时降级为占位 70 分并标记校准中。

/// 基线统计量（`BaselineStats`）。
struct BaselineStats: Codable, Equatable {
    var mean: Double
    var std: Double
    var count: Int
}

/// 恢复度输入（`RecoveryInput`）。
struct RecoveryInput: Equatable {
    var hrvMs: Double?
    var restingHrBpm: Double?
    var sleepScore: Double?
    var spo2Avg: Double?
    var baselineHrvValues: [Double]
    var baselineRhrValues: [Double]
    /// 跨时区昼夜节律调整期间为 true：对负向 HRV/RHR Z 分数按 0.65x 阻尼。
    var jetLagProtection: Bool?

    init(
        hrvMs: Double?,
        restingHrBpm: Double?,
        sleepScore: Double?,
        spo2Avg: Double? = nil,
        baselineHrvValues: [Double],
        baselineRhrValues: [Double],
        jetLagProtection: Bool? = nil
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

/// 恢复度结果（`RecoveryResult`）。`zone` 为 `green` / `yellow` / `red` / `calibrating` / `pending`。
struct RecoveryResult: Codable, Equatable {
    var score: Int?
    var zone: String
    var calibrating: Bool
    var hrvComponent: Double?
    var rhrComponent: Double?
    var sleepComponent: Double?
    var hrvBaseline: BaselineStats?
    var rhrBaseline: BaselineStats?
    var hrvDeltaPct: Double?
    var rhrDeltaBpm: Double?
    var spo2Penalty: Double
    var notes: [String]
}

private func medianOf(_ sorted: [Double]) -> Double {
    let mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

/// 基线统计（`computeStats`）：空数组返回 nil；样本数 ≥ 7 时先做 MAD Winsorization
/// （`robustSigma = max(minStd * 0.5, 1.4826 * MAD)`，halfSpan = 3 * robustSigma），
/// 样本方差除以 `n - 1`，`std` 以 `minStd` 为下限；`count` 始终为原始输入长度。
func computeStats(_ values: [Double], minStd: Double) -> BaselineStats? {
    if values.isEmpty { return nil }
    // Apply MAD Winsorization on >= 7-day baselines so a single fever or loose-strap artifact
    // night cannot inflate std for 60 days and mask genuine fatigue spikes.
    var sample = values
    if values.count >= 7 {
        let sorted = values.sorted()
        let med = medianOf(sorted)
        let absDevs = sorted.map { abs($0 - med) }.sorted()
        let mad = medianOf(absDevs)
        let robustSigma = max(minStd * 0.5, 1.4826 * mad)
        let halfSpan = 3 * robustSigma
        sample = values.map { max(med - halfSpan, min(med + halfSpan, $0)) }
    }
    let mean = sample.reduce(0.0, +) / Double(sample.count)
    let variance: Double
    if sample.count > 1 {
        variance = sample.reduce(0.0) { acc, v in
            let d = v - mean
            return acc + d * d
        } / Double(sample.count - 1)
    } else {
        variance = minStd * minStd
    }
    return BaselineStats(mean: mean, std: max(minStd, variance.squareRoot()), count: values.count)
}

/// 将 Z 分数映射到 5–100 的恢复子分数（个人基线时中心为 70）：
///   z = +2.0 -> 100, z = +1.5 -> 93, z = 0 -> 70, z = -1.5 -> 31, z = -2.5 -> 5。
/// 负向斜率更陡，确保严重疾病/疲劳可靠地落入红区。
private func zScoreToSubScore(_ z: Double) -> Double {
    let clamped = max(-2.5, min(2.0, z))
    let score = clamped >= 0 ? 70 + clamped * 15 : 70 + clamped * 26
    return jsRound(max(5, min(100, score)))
}

/// 计算每日恢复度（`calculateRecovery`）。
func calculateRecovery(_ input: RecoveryInput) -> RecoveryResult {
    var notes: [String] = []

    // HRV baseline in log-space (Plews / Buchheit lnRMSSD method)
    let validHrv = input.baselineHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
    let validRhr = input.baselineRhrValues.filter { $0.isFinite && $0 >= 30 && $0 <= 130 }

    let rawHrvStats = computeStats(validHrv, minStd: 5)
    let lnHrvStats = computeStats(validHrv.map { log($0) }, minStd: 0.12)
    let rhrStats = computeStats(validRhr, minStd: 2.5)

    let jetLag = input.jetLagProtection == true

    var hrvComponent: Double? = nil
    var hrvDeltaPct: Double? = nil
    var jetLagDamped = false
    if let hrvMs = input.hrvMs,
       hrvMs.isFinite,
       hrvMs >= 5,
       hrvMs <= 300 {
        if let lnStats = lnHrvStats, rawHrvStats != nil {
            // Compare delta against geometric baseline mean exp(mean(ln HRV)) so its sign always
            // matches the ln(HRV) Z-score (avoids Jensen's inequality sign contradiction).
            let geoMean = exp(lnStats.mean)
            hrvDeltaPct = jsRound(((hrvMs - geoMean) / geoMean) * 100)
            if validHrv.count >= 3 {
                let rawZ = (log(hrvMs) - lnStats.mean) / lnStats.std
                let z = (jetLag && rawZ < 0) ? rawZ * 0.65 : rawZ
                if jetLag && rawZ < 0 { jetLagDamped = true }
                hrvComponent = zScoreToSubScore(z)
            } else {
                // Require >= 3 prior nights before applying full Z-score swings (prevents Day-2 cliff)
                hrvComponent = 70
            }
        } else {
            // First-day fallback before baseline exists
            hrvComponent = 70
        }
    } else {
        notes.append("no_hrv")
    }

    var rhrComponent: Double? = nil
    var rhrDeltaBpm: Double? = nil
    if let restingHr = input.restingHrBpm,
       restingHr.isFinite,
       restingHr >= 30,
       restingHr <= 130 {
        if let stats = rhrStats {
            rhrDeltaBpm = round1(restingHr - stats.mean)
            if validRhr.count >= 3 {
                // Lower RHR than baseline = better recovery (inverted Z-score)
                let rawZ = (stats.mean - restingHr) / stats.std
                let z = (jetLag && rawZ < 0) ? rawZ * 0.65 : rawZ
                if jetLag && rawZ < 0 { jetLagDamped = true }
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

    let sleepComponent: Double?
    if let sleepScore = input.sleepScore, sleepScore.isFinite {
        sleepComponent = sleepScore
    } else {
        sleepComponent = nil
    }

    // Calibrating whenever an active baseline-driven component has < 7 days of personal history.
    let calibrating =
        (hrvComponent != nil && validHrv.count < 7) ||
        (rhrComponent != nil && validRhr.count < 7)

    // Weighted combination with dynamic renormalization.
    // When one physiological baseline is established (>= 3d) and the other is still unestablished
    // (< 3d, e.g. upgrading from a non-HRV band to an HRV band), omit the placeholder 70 from the
    // weighted average so it cannot dilute an established illness/fatigue signal by 45%.
    let hrvEstablished = hrvComponent != nil && validHrv.count >= 3
    let rhrEstablished = rhrComponent != nil && validRhr.count >= 3
    let includeHrvWeight = hrvComponent != nil && (hrvEstablished || !rhrEstablished)
    let includeRhrWeight = rhrComponent != nil && (rhrEstablished || !hrvEstablished)
    var weighted: [(score: Double, weight: Double)] = []
    if includeHrvWeight, let s = hrvComponent { weighted.append((score: s, weight: 0.45)) }
    if includeRhrWeight, let s = rhrComponent { weighted.append((score: s, weight: 0.3)) }
    if let s = sleepComponent { weighted.append((score: s, weight: 0.25)) }

    let hrvBaseline: BaselineStats?
    if let lnStats = lnHrvStats, let rawStats = rawHrvStats {
        hrvBaseline = BaselineStats(
            mean: round1(exp(lnStats.mean)),
            std: round1(rawStats.std),
            count: rawStats.count
        )
    } else {
        hrvBaseline = nil
    }
    let rhrBaseline: BaselineStats?
    if let stats = rhrStats {
        rhrBaseline = BaselineStats(
            mean: round1(stats.mean),
            std: round1(stats.std),
            count: stats.count
        )
    } else {
        rhrBaseline = nil
    }

    if weighted.isEmpty {
        notes.append("awaiting_sleep")
        return RecoveryResult(
            score: nil,
            zone: "pending",
            calibrating: calibrating,
            hrvComponent: hrvComponent,
            rhrComponent: rhrComponent,
            sleepComponent: sleepComponent,
            hrvBaseline: hrvBaseline,
            rhrBaseline: rhrBaseline,
            hrvDeltaPct: hrvDeltaPct,
            rhrDeltaBpm: rhrDeltaBpm,
            spo2Penalty: 0,
            notes: notes
        )
    }

    let totalWeight = weighted.reduce(0.0) { $0 + $1.weight }
    var score = weighted.reduce(0.0) { acc, w in acc + w.score * (w.weight / totalWeight) }

    // Subtle penalty if overnight SpO2 drops abnormally (< 94%)
    var spo2Penalty: Double = 0
    if let spo2 = input.spo2Avg, spo2 > 0, spo2 < 94 {
        spo2Penalty = min(15, jsRound((94 - spo2) * 5))
        score -= spo2Penalty
        notes.append("low_spo2")
    }

    let finalScore = Int(jsRound(max(1, min(100, score))))
    let hasBaselineComponent = hrvComponent != nil || rhrComponent != nil
    let allBaselineUnestablished =
        hasBaselineComponent &&
        (hrvComponent == nil || validHrv.count < 3) &&
        (rhrComponent == nil || validRhr.count < 3)
    let zone: String
    if allBaselineUnestablished {
        zone = "calibrating"
    } else if finalScore >= 67 {
        zone = "green"
    } else if finalScore >= 34 {
        zone = "yellow"
    } else {
        zone = "red"
    }

    return RecoveryResult(
        score: finalScore,
        zone: zone,
        calibrating: calibrating,
        hrvComponent: hrvComponent,
        rhrComponent: rhrComponent,
        sleepComponent: sleepComponent,
        hrvBaseline: hrvBaseline,
        rhrBaseline: rhrBaseline,
        hrvDeltaPct: hrvDeltaPct,
        rhrDeltaBpm: rhrDeltaBpm,
        spo2Penalty: spo2Penalty,
        notes: notes
    )
}

/// HRV 趋势状态（`HrvTrendStatus`）。
enum HrvTrendStatus: String, Codable, Equatable {
    case balanced
    case unbalancedLow = "unbalanced_low"
    case low
    case unbalancedHigh = "unbalanced_high"
    case calibrating
}

/// 7 日 HRV 状态结果（`HrvStatusResult`）。
struct HrvStatusResult: Codable, Equatable {
    var status: HrvTrendStatus
    /// 7 日滚动夜间 HRV 几何均值（ms）。
    var rolling7dGeoMean: Double?
    /// 60 天个人夜间 HRV 几何基线均值（ms，MAD-Winsorized）。
    var baselineGeoMean: Double?
    /// 7 日 ln(HRV) 均值相对 60 天个人 ln(HRV) 基线的 Z 分数。
    var zScore: Double?
    /// 7 日几何均值相对 60 天基线带符号百分比差。
    var deltaPct: Double?
    var recent7dCount: Int
    var baselineCount: Int
    /// 个人平衡走廊下界（ms，-0.5 SD SWC，对数空间）。
    var balancedLowMs: Double?
    /// 个人平衡走廊上界（ms，+1.0 SD，对数空间）。
    var balancedHighMs: Double?
}

/// 计算 7 日滚动夜间 HRV 适应状态（`calculateHrvStatus`）：
///   - `balanced`:        -0.5 <= z <= +1.0
///   - `unbalanced_low`:  -1.0 <= z < -0.5
///   - `low`:             z < -1.0
///   - `unbalanced_high`: z > +1.0
///   - `calibrating`:     7 日窗口有效夜数 < 3 或 60 天基线有效夜数 < 14。
func calculateHrvStatus(
    recent7dHrvValues: [Double],
    baseline60dHrvValues: [Double]
) -> HrvStatusResult {
    let valid7d = recent7dHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
    let valid60d = baseline60dHrvValues.filter { $0.isFinite && $0 >= 5 && $0 <= 300 }

    let ln7dMean: Double?
    if valid7d.count > 0 {
        ln7dMean = valid7d.reduce(0.0) { $0 + log($1) } / Double(valid7d.count)
    } else {
        ln7dMean = nil
    }
    var rolling7dGeoMean: Double? = nil
    if let mean7 = ln7dMean {
        rolling7dGeoMean = round1(exp(mean7))
    }

    let lnBaseStats: BaselineStats?
    if valid60d.count > 0 {
        lnBaseStats = computeStats(valid60d.map { log($0) }, minStd: 0.12)
    } else {
        lnBaseStats = nil
    }
    var baselineGeoMean: Double? = nil
    if let baseStats = lnBaseStats {
        baselineGeoMean = round1(exp(baseStats.mean))
    }

    if valid7d.count < 3 || valid60d.count < 14 || ln7dMean == nil || lnBaseStats == nil {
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

    guard let mean7 = ln7dMean, let base = lnBaseStats else {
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
    let z = (mean7 - base.mean) / base.std
    let exp7d = exp(mean7)
    let expBase = exp(base.mean)
    let deltaPct = jsRound(((exp7d - expBase) / expBase) * 100)
    let balancedLowMs = round1(exp(base.mean - 0.5 * base.std))
    let balancedHighMs = round1(exp(base.mean + 1.0 * base.std))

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
        zScore: round2(z),
        deltaPct: deltaPct,
        recent7dCount: valid7d.count,
        baselineCount: valid60d.count,
        balancedLowMs: balancedLowMs,
        balancedHighMs: balancedHighMs
    )
}
