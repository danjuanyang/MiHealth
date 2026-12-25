import Foundation

/// Exact Swift port of trainingLoad.ts (Williams 2017 zero-bias EWMA + target guidance).
enum TrainingLoadEngine {
    private static let ewmaDays = 56
    private static let weeklyAerobicGoalMin = 150
    private static let lambdaAcute = 2.0 / 8.0       // 0.25
    private static let lambdaChronic = 2.0 / 29.0    // ~0.06897
    private static let maxNonWearPauseDays = 7

    private static func computeBiasCorrectedEwma(_ entries: [DailyLoadEntry]) -> (acute: Double, chronic: Double) {
        guard let firstActiveIdx = entries.firstIndex(where: { $0.hasHrData }) else { return (0, 0) }
        var numA = 0.0, denA = 0.0, numC = 0.0, denC = 0.0
        var consecMissing = 0
        for i in firstActiveIdx..<entries.count {
            let e = entries[i]
            if !e.hasHrData {
                consecMissing += 1
                if consecMissing > maxNonWearPauseDays && denC > 0 {
                    numA *= (1 - lambdaAcute)
                    denA = lambdaAcute + (1 - lambdaAcute) * denA
                    numC *= (1 - lambdaChronic)
                    denC = lambdaChronic + (1 - lambdaChronic) * denC
                }
                continue
            }
            consecMissing = 0
            let x = e.rawTrimp.isFinite && e.rawTrimp > 0 ? e.rawTrimp : 0
            numA = lambdaAcute * x + (1 - lambdaAcute) * numA
            denA = lambdaAcute + (1 - lambdaAcute) * denA
            numC = lambdaChronic * x + (1 - lambdaChronic) * numC
            denC = lambdaChronic + (1 - lambdaChronic) * denC
        }
        return (denA > 0 ? numA / denA : 0, denC > 0 ? numC / denC : 0)
    }

    static func calculate(_ entries: [DailyLoadEntry]) -> TrainingLoadSummary {
        let window56 = Array(entries.suffix(ewmaDays))
        let window28 = Array(window56.suffix(28))
        guard let firstActiveIdx = window28.firstIndex(where: { $0.hasHrData }) else {
            return TrainingLoadSummary(
                acuteTrimp7d: 0, chronicTrimp28d: 0, acwr: nil, status: .calibrating,
                activeSpanDays: 0, wornDays: 0, calibrating: true,
                weeklyTrimpTotal: 0, weeklyAerobicMin: 0, weeklyAerobicGoalMin: weeklyAerobicGoalMin
            )
        }
        let activeSlice = Array(window28[firstActiveIdx...])
        let activeSpanDays = activeSlice.count
        let acuteSlice = Array(activeSlice.suffix(min(7, activeSpanDays)))
        let lastIsPartial = activeSlice.last?.isPartialDay == true && activeSpanDays >= 2

        func countWorn(_ slice: [DailyLoadEntry]) -> Int { slice.reduce(0) { $0 + ($1.hasHrData ? 1 : 0) } }
        func sumTrimp(_ slice: [DailyLoadEntry]) -> Double {
            slice.reduce(0) { $0 + ($1.hasHrData ? $1.rawTrimp : 0) }
        }

        let acuteWornDays = countWorn(acuteSlice)
        let chronicWornDays = countWorn(activeSlice)
        let acuteSum = sumTrimp(acuteSlice)
        let currentEwma = computeBiasCorrectedEwma(window56)

        var acuteTrimp7d = round1(currentEwma.acute)
        var chronicTrimp28d = round1(currentEwma.chronic)
        var weeklyTrimpTotal = round1(acuteSum)
        var weeklyAerobicMin = Int(acuteSlice.reduce(0.0) { $0 + $1.aerobicMin }.rounded())
        var effectiveAcuteWornDays = acuteWornDays
        var effectiveChronicWornDays = chronicWornDays

        if lastIsPartial {
            let partialEntry = activeSlice[activeSlice.count - 1]
            let completed56 = Array(window56.dropLast())
            let completedSlice = Array(activeSlice.dropLast())
            let completedAcute = Array(completedSlice.suffix(min(7, completedSlice.count)))
            let completedAcuteWorn = countWorn(completedAcute)
            let completedChronicWorn = countWorn(completedSlice)
            let completedAcuteSum = sumTrimp(completedAcute)
            let completedAerobic = Int(completedAcute.reduce(0.0) { $0 + $1.aerobicMin }.rounded())
            let completedEwma = computeBiasCorrectedEwma(completed56)

            weeklyTrimpTotal = round1(max(completedAcuteSum, acuteSum))
            weeklyAerobicMin = max(completedAerobic, weeklyAerobicMin)
            if !partialEntry.hasHrData || completedEwma.acute >= currentEwma.acute {
                acuteTrimp7d = round1(completedEwma.acute)
                chronicTrimp28d = round1(completedEwma.chronic)
                effectiveAcuteWornDays = completedAcuteWorn
                effectiveChronicWornDays = completedChronicWorn
            }
        }

        let hasEarlyRatio = effectiveChronicWornDays >= 8 && effectiveAcuteWornDays >= 4
        let calibrating = chronicWornDays < 14 || effectiveAcuteWornDays < 4
        let acwr = hasEarlyRatio ? round2(acuteTrimp7d / max(8.0, chronicTrimp28d)) : nil

        let status: TrainingLoadStatus
        if calibrating || acwr == nil {
            status = .calibrating
        } else if acwr! > 1.35 && acuteTrimp7d >= 20 {
            status = .overreaching
        } else if acwr! < 0.8 || acuteTrimp7d < 12 {
            status = .undertraining
        } else if acwr! >= 1.0 {
            status = .productive
        } else {
            status = .maintaining
        }

        return TrainingLoadSummary(
            acuteTrimp7d: acuteTrimp7d, chronicTrimp28d: chronicTrimp28d, acwr: acwr,
            status: status, activeSpanDays: activeSpanDays, wornDays: chronicWornDays,
            calibrating: calibrating, weeklyTrimpTotal: weeklyTrimpTotal,
            weeklyAerobicMin: weeklyAerobicMin, weeklyAerobicGoalMin: weeklyAerobicGoalMin
        )
    }

    static func targetStrain(
        recoveryScore: Int?,
        recoveryZone: RecoveryZone,
        currentStrainPct: Double,
        trainingLoad: TrainingLoadSummary,
        healthAlert: Bool = false
    ) -> TargetStrainGuidance {
        var minPct: Double, maxPct: Double
        switch recoveryZone {
        case .green:
            if let s = recoveryScore, s >= 85 { minPct = 55; maxPct = 75 }
            else { minPct = 50; maxPct = 70 }
        case .yellow: minPct = 30; maxPct = 50
        case .red: minPct = 0; maxPct = 25
        default: minPct = 35; maxPct = 55
        }

        var loadAdjustment = "none"
        if healthAlert && recoveryZone != .pending {
            minPct = 0; maxPct = 25; loadAdjustment = "capped"
        } else if trainingLoad.status == .overreaching && recoveryZone != .red {
            minPct = max(0, minPct - 10); maxPct = max(15, maxPct - 10); loadAdjustment = "capped"
        } else if trainingLoad.status == .undertraining && recoveryZone == .green {
            loadAdjustment = "boost"
        }

        let progressStatus = currentStrainPct < minPct ? "below" : (currentStrainPct > maxPct ? "above" : "in_zone")
        let adviceCode: TargetAdviceCode
        if recoveryZone == .pending { adviceCode = .awaitingSleep }
        else if progressStatus == "above" { adviceCode = .aboveTarget }
        else if healthAlert { adviceCode = .healthAlertRest }
        else if progressStatus == "in_zone" && recoveryZone != .red { adviceCode = .inZoneDone }
        else if recoveryZone == .red { adviceCode = .redRecover }
        else if loadAdjustment == "capped" { adviceCode = .cappedOverreach }
        else if recoveryZone == .green && loadAdjustment == "boost" { adviceCode = .greenBoost }
        else if recoveryZone == .green { adviceCode = .greenPush }
        else if recoveryZone == .yellow { adviceCode = .yellowSteady }
        else { adviceCode = .calibratingModerate }

        return TargetStrainGuidance(
            minPct: minPct, maxPct: maxPct,
            minIndex: round1(minPct / 100 * 21), maxIndex: round1(maxPct / 100 * 21),
            currentPct: currentStrainPct, progressStatus: progressStatus,
            loadAdjustment: loadAdjustment, adviceCode: adviceCode
        )
    }
}
