import Foundation

/// Exact Swift port of `calculateDailyStrain` (packages/core/src/analytics/strain.ts:189).
/// Banister (1991) sex-specific exponential TRIMP + %HRR Karvonen zones + log compression.
enum StrainEngine {
    static func calculate(
        samples: [(ts: Int, bpm: Int)],
        age: Int,
        sex: String,
        customMaxHr: Int? = nil,
        restingHr: Double? = nil
    ) -> StrainResult {
        let maxHr = Baseline.estimateMaxHr(age: age, customMaxHr: customMaxHr)
        let maxValidRhr = min(130.0, Double(maxHr - 20))
        let rhr: Double
        if let v = restingHr, v >= 30 && v <= maxValidRhr { rhr = v } else { rhr = 60 }
        let hrrSpan = max(40.0, Double(maxHr) - rhr)
        let a = sex == "male" ? 0.64 : (sex == "female" ? 0.86 : 0.75)
        let k = sex == "male" ? 1.92 : (sex == "female" ? 1.67 : 1.80)
        var zones = HrZonesMinutes()

        // Dedupe identical timestamps (keep highest BPM), filter invalid, sort by ts.
        var byTs: [Int: Int] = [:]
        for s in samples where s.bpm >= 25 && s.bpm <= 240 && s.ts >= 0 {
            if let prev = byTs[s.ts] {
                if s.bpm > prev { byTs[s.ts] = s.bpm }
            } else {
                byTs[s.ts] = s.bpm
            }
        }
        let sorted = byTs.keys.sorted().map { (ts: $0, bpm: byTs[$0]!) }
        guard !sorted.isEmpty else {
            return StrainResult(strainPct: 0, strainIndex: 0, rawTrimp: 0,
                                maxHrUsed: maxHr, restingHrUsed: Int(rhr),
                                peakBpm: nil, avgBpm: nil, sampleCount: 0, zones: zones)
        }

        var totalTrimp = 0.0
        var peakBpm = 0
        var weightedBpmSum = 0.0
        var totalWeightMin = 0.0

        func inferBoundaryMin(_ i: Int) -> Double {
            if i + 1 < sorted.count {
                let gap = sorted[i + 1].ts - sorted[i].ts
                if gap > 0 && gap < 60 { return Double(gap) / 60.0 }
            }
            return 1.0
        }

        for i in 0..<sorted.count {
            let s = sorted[i]
            if s.bpm > peakBpm { peakBpm = s.bpm }
            var dtMin = i == 0 ? inferBoundaryMin(i) : 1.0
            var effectiveBpm = Double(s.bpm)
            if i > 0 {
                let gapSec = s.ts - sorted[i - 1].ts
                if gapSec <= 0 { continue }
                if gapSec > 900 {
                    dtMin = inferBoundaryMin(i)
                } else {
                    dtMin = min(10.0, Double(gapSec) / 60.0)
                    if gapSec > 60 {
                        effectiveBpm = (Double(sorted[i - 1].bpm) + Double(s.bpm)) / 2.0
                    }
                }
            }
            weightedBpmSum += effectiveBpm * dtMin
            totalWeightMin += dtMin

            let hrr = max(0, min(1.05, (effectiveBpm - rhr) / hrrSpan))
            if hrr >= 0.9 { zones.zone5 += dtMin }
            else if hrr >= 0.8 { zones.zone4 += dtMin }
            else if hrr >= 0.7 { zones.zone3 += dtMin }
            else if hrr >= 0.6 { zones.zone2 += dtMin }
            else if hrr >= 0.5 { zones.zone1 += dtMin }

            if hrr > 0.25 {
                let rampT = min(1.0, (hrr - 0.25) / 0.25)
                let weight = 0.12 + 0.88 * rampT * rampT
                totalTrimp += dtMin * weight * hrr * a * exp(k * hrr)
            }
        }

        let strainPctRaw = totalTrimp <= 0
            ? 0.0
            : min(100.0, (log(1 + totalTrimp / 14.0) / log(1 + 240.0 / 14.0)) * 100.0)
        return StrainResult(
            strainPct: Int(strainPctRaw.rounded()),
            strainIndex: round1(strainPctRaw / 100.0 * 21.0),
            rawTrimp: round1(totalTrimp),
            maxHrUsed: maxHr,
            restingHrUsed: Int(rhr),
            peakBpm: peakBpm,
            avgBpm: totalWeightMin > 0 ? Int((weightedBpmSum / totalWeightMin).rounded()) : nil,
            sampleCount: sorted.count,
            zones: HrZonesMinutes(
                zone1: zones.zone1.rounded(), zone2: zones.zone2.rounded(),
                zone3: zones.zone3.rounded(), zone4: zones.zone4.rounded(),
                zone5: zones.zone5.rounded()
            )
        )
    }
}
