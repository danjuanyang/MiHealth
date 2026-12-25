import Foundation

/// Swift port of `calculateSleepNeed` + `calculateSleepAnalysis` (sleep.ts:159, 600).
/// Score = duration 70% (r^1.85) + restorative Deep/REM 20% + continuity 10%,
/// capped by duration ratio; naps credited at 35%; nap-only days return score = nil.
enum SleepEngine {
    static func calculateSleepNeed(baseNeedMin: Int, priorDeficitMin: Int = 0, priorStrainPct: Double = 0) -> Int {
        let debtAdd = max(0, min(90, Int((Double(priorDeficitMin) * 0.4).rounded())))
        let strainAdd = priorStrainPct > 40 ? min(45, Int((((priorStrainPct - 40) / 60) * 45).rounded())) : 0
        return baseNeedMin + debtAdd + strainAdd
    }

    private static func extractSleepLatencyMin(_ episode: [LocalSleepRow]) -> Int? {
        guard let first = episode.min(by: { $0.startTime < $1.startTime }) else { return nil }
        guard let inBed = first.inBedStartTs, inBed > 0, inBed <= first.startTime else { return nil }
        let lat = Int((Double(first.startTime - inBed) / 60.0).rounded())
        return lat >= 0 && lat <= 240 ? lat : nil
    }

    private static func countWasoAwakenings(_ episode: [LocalSleepRow], awakeMin: Int, splitGapCount: Int) -> Int? {
        let rawStages = episode.flatMap { $0.stages }.sorted { $0.startTime < $1.startTime }
        if rawStages.isEmpty {
            if splitGapCount > 0 { return splitGapCount }
            return awakeMin == 0 ? 0 : nil
        }
        var merged: [LocalSleepStage] = [rawStages[0]]
        for st in rawStages.dropFirst() {
            let prev = merged[merged.count - 1]
            if st.startTime - prev.endTime >= 60 {
                merged.append(LocalSleepStage(startTime: prev.endTime, endTime: st.startTime, stage: 5))
            }
            merged.append(st)
        }
        guard let firstSleepIdx = merged.firstIndex(where: { $0.stage != 5 }),
              let lastSleepIdx = merged.lastIndex(where: { $0.stage != 5 }),
              lastSleepIdx > firstSleepIdx else { return splitGapCount }

        var bouts = 0
        var boutStart = -1, boutEnd = -1
        func flush() {
            if boutStart >= 0 && boutEnd - boutStart >= 60 { bouts += 1 }
            boutStart = -1; boutEnd = -1
        }
        for i in (firstSleepIdx + 1)..<lastSleepIdx {
            let st = merged[i]
            if st.stage == 5 {
                if boutStart < 0 {
                    boutStart = st.startTime; boutEnd = st.endTime
                } else if st.startTime - boutEnd < 60 {
                    boutEnd = max(boutEnd, st.endTime)
                } else {
                    flush(); boutStart = st.startTime; boutEnd = st.endTime
                }
            } else {
                flush()
            }
        }
        flush()
        return max(bouts, splitGapCount)
    }

    static func calculate(
        sessions: [LocalSleepRow],
        baseNeedMin: Int = 450,
        priorSleepDeficitMin: Int = 0,
        priorStrainPct: Double = 0
    ) -> SleepAnalysisResult {
        let sleepNeedMin = calculateSleepNeed(baseNeedMin: baseNeedMin, priorDeficitMin: priorSleepDeficitMin, priorStrainPct: priorStrainPct)
        if sessions.isEmpty {
            return SleepAnalysisResult(
                score: nil, hasOvernight: false, durationMin: 0, primaryDurationMin: 0,
                napMin: 0, napCreditMin: 0, baseSleepNeedMin: baseNeedMin, sleepNeedMin: sleepNeedMin,
                efficiency: 0, deepMin: 0, lightMin: 0, remMin: 0, awakeMin: 0,
                restorativePct: 0, debtMin: sleepNeedMin, sleepLatencyMin: nil,
                awakeningsCount: nil, breathRate: nil
            )
        }

        let deduped = Baseline.dedupeSleepRows(sessions)
        let durationMin = Baseline.clipOverlappingDurationMin(deduped)
        let episodes = Baseline.groupSleepEpisodes(deduped)
        let overnight = episodes.map { (ep: $0, min: Baseline.clipOverlappingDurationMin($0)) }
            .filter { $0.min >= 180 }.sorted { $0.min > $1.min }
        let hasOvernight = !overnight.isEmpty
        let primaryEpisode = hasOvernight ? overnight[0].ep : nil
        let qualitySessions = primaryEpisode ?? deduped

        let primaryDurationMin = Baseline.clipOverlappingDurationMin(qualitySessions)
        let napMin = hasOvernight ? max(0, durationMin - primaryDurationMin) : durationMin
        let napCreditMin = Int((Double(napMin) * 0.35).rounded())
        let effectiveDurationMin = hasOvernight ? primaryDurationMin + napCreditMin : durationMin

        let deepMin = qualitySessions.reduce(0) { $0 + $1.deepMin }
        let lightMin = qualitySessions.reduce(0) { $0 + $1.lightMin }
        let remMin = qualitySessions.reduce(0) { $0 + $1.remMin }
        let segmentAwakeMin = qualitySessions.reduce(0) { $0 + $1.awakeMin }

        var splitGapAwakeMin = 0, splitGapCount = 0
        if let ep = primaryEpisode, ep.count > 1 {
            let ordered = ep.sorted { $0.startTime < $1.startTime }
            for i in 1..<ordered.count {
                let gapSec = ordered[i].startTime - ordered[i - 1].endTime
                if gapSec >= 60 {
                    splitGapAwakeMin += Int((Double(gapSec) / 60).rounded())
                    splitGapCount += 1
                }
            }
        }
        let awakeMin = segmentAwakeMin + splitGapAwakeMin
        let sleepLatencyMin = extractSleepLatencyMin(qualitySessions)
        let awakeningsCount = countWasoAwakenings(qualitySessions, awakeMin: awakeMin, splitGapCount: splitGapCount)
        let breathRate = qualitySessions.compactMap { $0.breathRate }.last

        var weightedEff = 0
        if primaryDurationMin > 0 {
            if splitGapAwakeMin > 0 {
                let inSegmentAwake = qualitySessions.reduce(0) { acc, s in
                    let effAwake = (s.efficiency > 0 && s.efficiency < 100)
                        ? Int((Double(s.durationMin * (100 - s.efficiency)) / Double(s.efficiency)).rounded())
                        : 0
                    return acc + max(s.awakeMin, effAwake)
                }
                let totalBedMin = primaryDurationMin + inSegmentAwake + splitGapAwakeMin
                weightedEff = max(0, min(100, Int((Double(primaryDurationMin) / Double(totalBedMin) * 100).rounded())))
            } else {
                let rawDurSum = qualitySessions.reduce(0) { $0 + max(0, $1.durationMin) }
                if rawDurSum > 0 {
                    let weighted = qualitySessions.reduce(0.0) { $0 + Double($1.efficiency) * Double(max(0, $1.durationMin)) }
                    weightedEff = max(0, min(100, Int((weighted / Double(rawDurSum)).rounded())))
                }
            }
        }

        let restorativeMin = deepMin + remMin
        let stagedMin = deepMin + lightMin + remMin
        let restorativePct = stagedMin > 0
            ? Int((Double(restorativeMin) / Double(stagedMin) * 100).rounded())
            : (primaryDurationMin > 0 ? Int((Double(restorativeMin) / Double(primaryDurationMin) * 100).rounded()) : 0)

        if !hasOvernight {
            return SleepAnalysisResult(
                score: nil, hasOvernight: false, durationMin: durationMin, primaryDurationMin: 0,
                napMin: durationMin, napCreditMin: napCreditMin, baseSleepNeedMin: baseNeedMin,
                sleepNeedMin: sleepNeedMin, efficiency: weightedEff, deepMin: deepMin,
                lightMin: lightMin, remMin: remMin, awakeMin: awakeMin, restorativePct: restorativePct,
                debtMin: max(0, sleepNeedMin - napCreditMin), sleepLatencyMin: sleepLatencyMin,
                awakeningsCount: awakeningsCount, breathRate: breathRate
            )
        }

        let durationRatio = min(1.0, Double(effectiveDurationMin) / Double(max(180, sleepNeedMin)))
        let durationScore = pow(durationRatio, 1.85) * 100

        let hasStages = stagedMin > 0
        let deepScore = min(100.0, Double(deepMin) / max(1.0, Double(stagedMin) * 0.2) * 100)
        let remScore = min(100.0, Double(remMin) / max(1.0, Double(stagedMin) * 0.23) * 100)
        let stageScore = hasStages ? deepScore * 0.5 + remScore * 0.5 : durationScore

        let effBase = max(0.0, min(100.0, (Double(weightedEff - 75) / 20.0) * 100))
        let awakePenalty = min(20.0, max(0.0, Double(awakeMin - 20)))
        let solPenalty = sleepLatencyMin.map { min(15.0, max(0.0, Double($0 - 30)) * 0.5) } ?? 0
        let awakeningPenalty = awakeningsCount.map { min(15.0, max(0.0, Double($0 - 1)) * 5) } ?? 0
        let continuityScore = max(0.0, effBase - awakePenalty - solPenalty - awakeningPenalty)

        let rawScore = durationScore * 0.7 + stageScore * 0.2 + continuityScore * 0.1
        let durationCap = min(100, Int((durationRatio * 100 + 2).rounded()))
        let score = Int(max(0, min(Double(durationCap), rawScore)).rounded())

        return SleepAnalysisResult(
            score: score, hasOvernight: true, durationMin: durationMin,
            primaryDurationMin: primaryDurationMin, napMin: napMin, napCreditMin: napCreditMin,
            baseSleepNeedMin: baseNeedMin, sleepNeedMin: sleepNeedMin,
            efficiency: weightedEff, deepMin: deepMin, lightMin: lightMin, remMin: remMin,
            awakeMin: awakeMin, restorativePct: restorativePct,
            debtMin: max(0, sleepNeedMin - effectiveDurationMin),
            sleepLatencyMin: sleepLatencyMin, awakeningsCount: awakeningsCount, breathRate: breathRate
        )
    }
}
