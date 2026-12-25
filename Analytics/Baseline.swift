import Foundation

/// Shared 60-day personal baseline, MAD winsorization, RHR resolution and
/// primary overnight sleep extraction (mirrors recovery.ts / dashboardHelpers.ts / sleep.ts).
enum Baseline {

    // MARK: computeStats (recovery.ts:38)

    static func median(_ sorted: [Double]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    static func computeStats(_ values: [Double], minStd: Double) -> BaselineStats? {
        guard !values.isEmpty else { return nil }
        var sample = values
        if values.count >= 7 {
            let sorted = values.sorted()
            let med = median(sorted)
            let absDevs = sorted.map { abs($0 - med) }.sorted()
            let mad = median(absDevs)
            let robustSigma = max(minStd * 0.5, 1.4826 * mad)
            let halfSpan = 3 * robustSigma
            sample = values.map { max(med - halfSpan, min(med + halfSpan, $0)) }
        }
        let mean = sample.reduce(0, +) / Double(sample.count)
        let variance = sample.count > 1
            ? sample.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(sample.count - 1)
            : minStd * minStd
        return BaselineStats(mean: mean, std: max(minStd, sqrt(variance)), count: values.count)
    }

    // MARK: Tanaka HRmax (strain.ts:37)

    static func estimateMaxHr(age: Int, customMaxHr: Int? = nil) -> Int {
        if let c = customMaxHr, c >= 120 && c <= 230 { return c }
        let clampedAge = min(100, max(12, age))
        return Int((208.0 - 0.7 * Double(clampedAge)).rounded())
    }

    static func bmrKcal(profile: UserProfile) -> Int? {
        guard let h = profile.heightCm, let w = profile.weightKg, h > 0, w > 0 else { return nil }
        let safeAge = min(100, max(12, profile.age))
        let base = 10 * w + 6.25 * h - 5 * Double(safeAge)
        let c = profile.sex == "male" ? 5.0 : (profile.sex == "female" ? -161.0 : -78.0)
        return Int((base + c).rounded())
    }

    // MARK: RHR three-layer resolution (Wiki §0)

    static func resolveRestingHr(
        date: String,
        cloudRhr: [String: Double],
        sleepRows: [LocalSleepRow],
        hrSamples: [(ts: Int, bpm: Int)]
    ) -> Double? {
        if let v = cloudRhr[date], v >= 30 && v <= 130 { return v }

        // Layer 2: duration-weighted average HR of primary overnight episode (>= 180 min, 25-220 bpm)
        let eps = groupSleepEpisodes(dedupeSleepRows(sleepRows))
        let overnight = eps.map { (ep: $0, min: clipOverlappingDurationMin($0)) }
            .filter { $0.min >= 180 }
            .sorted { $0.min > $1.min }
        if let primary = overnight.first {
            var num = 0.0, den = 0.0
            for row in primary.ep {
                if let hr = row.avgHr, hr >= 25 && hr <= 220 {
                    num += hr * Double(max(0, row.durationMin))
                    den += Double(max(0, row.durationMin))
                }
            }
            if den > 0 { return num / den }
        }

        // Layer 3: P10 of per-minute averaged HR, requiring >= 6h span and >= 12 distinct minutes
        var buckets: [Int: (sum: Int, count: Int)] = [:]
        for s in hrSamples where s.bpm >= 25 && s.bpm <= 240 {
            let minute = s.ts / 60
            var b = buckets[minute] ?? (0, 0)
            b.sum += s.bpm; b.count += 1
            buckets[minute] = b
        }
        guard buckets.count >= 12,
              let minTs = buckets.keys.min(), let maxTs = buckets.keys.max(),
              (maxTs - minTs + 1) >= 360 else { return nil }
        let perMinute = buckets.values.map { Double($0.sum) / Double($0.count) }.sorted()
        let idx = Int(floor(0.10 * Double(perMinute.count - 1)))
        return perMinute[max(0, min(perMinute.count - 1, idx))]
    }

    // MARK: Sleep dedupe + episode grouping (simplified from domain/dedupe.ts)

    static func dedupeSleepRows(_ rows: [LocalSleepRow]) -> [LocalSleepRow] {
        let sorted = rows.sorted { $0.startTime < $1.startTime }
        var clusters: [[LocalSleepRow]] = []
        for row in sorted {
            if let idx = clusters.firstIndex(where: { cluster in
                cluster.contains { other in
                    let overlap = min(row.endTime, other.endTime) - max(row.startTime, other.startTime)
                    let span = max(1, min(row.endTime - row.startTime, other.endTime - other.startTime))
                    return overlap > 0 && (Double(overlap) >= 0.5 * Double(span) || abs(row.startTime - other.startTime) <= 300)
                }
            }) {
                clusters[idx].append(row)
            } else {
                clusters.append([row])
            }
        }
        return clusters.map { cluster in
            cluster.max { a, b in
                let scoreA = (a.avgHrvMs != nil ? 2 : 0) + (!a.stages.isEmpty ? 1 : 0) + a.durationMin / 1000
                let scoreB = (b.avgHrvMs != nil ? 2 : 0) + (!b.stages.isEmpty ? 1 : 0) + b.durationMin / 1000
                return scoreA < scoreB
            }!
        }.sorted { $0.startTime < $1.startTime }
    }

    static func groupSleepEpisodes(_ rows: [LocalSleepRow]) -> [[LocalSleepRow]] {
        let deduped = dedupeSleepRows(rows)
        var episodes: [[LocalSleepRow]] = []
        var totalGap: [Int] = []
        for s in deduped {
            guard let lastEp = episodes.last, let lastTotalGap = totalGap.last else {
                episodes.append([s]); totalGap.append(0); continue
            }
            let lastEnd = lastEp.map { $0.endTime }.max() ?? 0
            let gapSec = max(0, s.startTime - lastEnd)
            let prevDuration = lastEp.reduce(0) { $0 + $1.durationMin }
            let isShortWithLongOvernight = gapSec > 3600 &&
                ((prevDuration < 90 && s.durationMin >= 360) || (prevDuration >= 360 && s.durationMin < 90))
            if gapSec <= 7200 && lastTotalGap + gapSec <= 7200 && !isShortWithLongOvernight {
                episodes[episodes.count - 1].append(s)
                totalGap[totalGap.count - 1] = lastTotalGap + gapSec
            } else {
                episodes.append([s]); totalGap.append(0)
            }
        }
        return episodes
    }

    static func mergedIntervalSec(_ intervals: [(start: Int, end: Int)]) -> Int {
        guard !intervals.isEmpty else { return 0 }
        let sorted = intervals.sorted { $0.start < $1.start }
        var total = 0
        var curStart = sorted[0].start, curEnd = sorted[0].end
        for iv in sorted.dropFirst() {
            if iv.start <= curEnd {
                curEnd = max(curEnd, iv.end)
            } else {
                total += max(0, curEnd - curStart)
                curStart = iv.start; curEnd = iv.end
            }
        }
        total += max(0, curEnd - curStart)
        return total
    }

    static func clipOverlappingDurationMin(_ rows: [LocalSleepRow]) -> Int {
        let rawSum = rows.reduce(0) { $0 + $1.durationMin }
        let unionMin = Int((Double(mergedIntervalSec(rows.map { ($0.startTime, $0.endTime) })) / 60).rounded())
        return unionMin > 0 ? min(rawSum, unionMin) : rawSum
    }

    static func primaryOvernightEpisode(_ rows: [LocalSleepRow]) -> [LocalSleepRow]? {
        let eps = groupSleepEpisodes(rows)
            .map { (ep: $0, min: clipOverlappingDurationMin($0)) }
            .filter { $0.min >= 180 }
            .sorted { $0.min > $1.min }
        return eps.first?.ep
    }

    static func extractHrvFromPrimaryEpisode(_ ep: [LocalSleepRow]?) -> Double? {
        guard let ep = ep else { return nil }
        var num = 0.0, den = 0.0
        for row in ep {
            if let hrv = row.avgHrvMs, hrv >= 5 && hrv <= 300 {
                num += hrv * Double(max(0, row.durationMin))
                den += Double(max(0, row.durationMin))
            }
        }
        return den > 0 ? num / den : nil
    }

    static func medianRecoverySpo2(_ values: [Int]) -> Double? {
        let valid = values.filter { $0 >= 70 && $0 <= 100 }.sorted().map(Double.init)
        guard !valid.isEmpty else { return nil }
        return median(valid)
    }
}
