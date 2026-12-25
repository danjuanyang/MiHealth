import Foundation

/// Exact Swift port of `calculateRecovery` (packages/core/src/analytics/recovery.ts:83).
/// Night ln(HRV) 45% + inverted RHR 30% + Sleep Score 25%, 60-day rolling personal baseline.
enum RecoveryEngine {
    private static func zScoreToSubScore(_ z: Double) -> Int {
        let clamped = max(-2.5, min(2.0, z))
        let score = clamped >= 0 ? 70 + clamped * 15 : 70 + clamped * 26
        return Int(max(5, min(100, score)).rounded())
    }

    static func calculate(
        hrvMs: Double?,
        restingHrBpm: Double?,
        sleepScore: Double?,
        spo2Avg: Double?,
        baselineHrvValues: [Double],
        baselineRhrValues: [Double],
        jetLagProtection: Bool = false
    ) -> RecoveryResult {
        var notes: [String] = []
        let validHrv = baselineHrvValues.filter { $0 >= 5 && $0 <= 300 }
        let validRhr = baselineRhrValues.filter { $0 >= 30 && $0 <= 130 }

        let rawHrvStats = Baseline.computeStats(validHrv, minStd: 5)
        let lnHrvStats = Baseline.computeStats(validHrv.map { log($0) }, minStd: 0.12)
        let rhrStats = Baseline.computeStats(validRhr, minStd: 2.5)

        var hrvComponent: Int? = nil
        var hrvDeltaPct: Int? = nil
        var jetLagDamped = false
        if let hrv = hrvMs, hrv >= 5 && hrv <= 300 {
            if let lnStats = lnHrvStats, let rawStats = rawHrvStats {
                let geoMean = exp(lnStats.mean)
                hrvDeltaPct = Int((((hrv - geoMean) / geoMean) * 100).rounded())
                if validHrv.count >= 3 {
                    let rawZ = (log(hrv) - lnStats.mean) / lnStats.std
                    let z = (jetLagProtection && rawZ < 0) ? rawZ * 0.65 : rawZ
                    if jetLagProtection && rawZ < 0 { jetLagDamped = true }
                    hrvComponent = zScoreToSubScore(z)
                } else {
                    hrvComponent = 70
                }
            } else {
                hrvComponent = 70
            }
        } else {
            notes.append("no_hrv")
        }

        var rhrComponent: Int? = nil
        var rhrDeltaBpm: Double? = nil
        if let rhr = restingHrBpm, rhr >= 30 && rhr <= 130 {
            if let stats = rhrStats {
                rhrDeltaBpm = round1(rhr - stats.mean)
                if validRhr.count >= 3 {
                    let rawZ = (stats.mean - rhr) / stats.std
                    let z = (jetLagProtection && rawZ < 0) ? rawZ * 0.65 : rawZ
                    if jetLagProtection && rawZ < 0 { jetLagDamped = true }
                    rhrComponent = zScoreToSubScore(z)
                } else {
                    rhrComponent = 70
                }
            } else {
                rhrComponent = 70
            }
        }
        if jetLagDamped { notes.append("jet_lag_protected") }

        let sleepComponent: Int? = sleepScore.map { Int($0.rounded()) }
        let calibrating = (hrvComponent != nil && validHrv.count < 7) || (rhrComponent != nil && validRhr.count < 7)

        let hrvEstablished = hrvComponent != nil && validHrv.count >= 3
        let rhrEstablished = rhrComponent != nil && validRhr.count >= 3
        let includeHrv = hrvComponent != nil && (hrvEstablished || !rhrEstablished)
        let includeRhr = rhrComponent != nil && (rhrEstablished || !hrvEstablished)

        var weighted: [(score: Double, weight: Double)] = []
        if includeHrv, let c = hrvComponent { weighted.append((Double(c), 0.45)) }
        if includeRhr, let c = rhrComponent { weighted.append((Double(c), 0.30)) }
        if let s = sleepComponent { weighted.append((Double(s), 0.25)) }

        let hrvBaseline: BaselineStats? = (rawHrvStats != nil && lnHrvStats != nil)
            ? BaselineStats(mean: round1(exp(lnHrvStats!.mean)), std: round1(rawHrvStats!.std), count: rawHrvStats!.count)
            : nil
        let rhrBaseline: BaselineStats? = rhrStats.map {
            BaselineStats(mean: round1($0.mean), std: round1($0.std), count: $0.count)
        }

        if weighted.isEmpty {
            notes.append("awaiting_sleep")
            return RecoveryResult(
                score: nil, zone: .pending, calibrating: calibrating,
                hrvComponent: hrvComponent, rhrComponent: rhrComponent, sleepComponent: sleepComponent,
                hrvBaseline: hrvBaseline, rhrBaseline: rhrBaseline,
                hrvDeltaPct: hrvDeltaPct, rhrDeltaBpm: rhrDeltaBpm, spo2Penalty: 0, notes: notes
            )
        }

        let totalWeight = weighted.reduce(0) { $0 + $1.weight }
        var score = weighted.reduce(0) { $0 + $1.score * ($1.weight / totalWeight) }

        var spo2Penalty = 0
        if let spo2 = spo2Avg, spo2 > 0 && spo2 < 94 {
            spo2Penalty = min(15, Int(((94 - spo2) * 5).rounded()))
            score -= Double(spo2Penalty)
            notes.append("low_spo2")
        }
        let finalScore = Int(max(1, min(100, score)).rounded())
        let hasBaselineComponent = hrvComponent != nil || rhrComponent != nil
        let allBaselineUnestablished = hasBaselineComponent &&
            (hrvComponent == nil || validHrv.count < 3) &&
            (rhrComponent == nil || validRhr.count < 3)
        let zone: RecoveryZone = allBaselineUnestablished ? .calibrating
            : finalScore >= 67 ? .green
            : finalScore >= 34 ? .yellow : .red

        return RecoveryResult(
            score: finalScore, zone: zone, calibrating: calibrating,
            hrvComponent: hrvComponent, rhrComponent: rhrComponent, sleepComponent: sleepComponent,
            hrvBaseline: hrvBaseline, rhrBaseline: rhrBaseline,
            hrvDeltaPct: hrvDeltaPct, rhrDeltaBpm: rhrDeltaBpm, spo2Penalty: spo2Penalty, notes: notes
        )
    }
}
