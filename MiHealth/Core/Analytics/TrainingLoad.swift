import Foundation

/// 训练负荷（Training Load）与目标负荷建议，逐行移植参考 `packages/core/src/analytics/trainingLoad.ts`。
///
/// - 7 天急性 vs. 28 天慢性 Banister TRIMP 平衡（ACWR）：Williams et al.（2017）零偏 EWMA
/// - 每周 Zone 2–5 有氧分钟与 150 分钟目标
/// - 结合恢复度、恢复区间、训练负荷状态与健康告警的当日目标负荷区间（Target Strain）

/// 训练负荷状态（`TrainingLoadStatus`）。
enum TrainingLoadStatus: String, Codable, Equatable {
    case calibrating
    case undertraining
    case maintaining
    case productive
    case overreaching
}

/// 单日负荷条目（`DailyLoadEntry`）。
struct DailyLoadEntry: Codable, Equatable {
    var date: String
    var rawTrimp: Double
    var strainPct: Double
    var aerobicMin: Double
    var hasHrData: Bool
    var isPartialDay: Bool?

    init(
        date: String,
        rawTrimp: Double,
        strainPct: Double,
        aerobicMin: Double,
        hasHrData: Bool,
        isPartialDay: Bool? = nil
    ) {
        self.date = date
        self.rawTrimp = rawTrimp
        self.strainPct = strainPct
        self.aerobicMin = aerobicMin
        self.hasHrData = hasHrData
        self.isPartialDay = isPartialDay
    }
}

/// 训练负荷摘要（`TrainingLoadSummary`）。
struct TrainingLoadSummary: Codable, Equatable {
    var acuteTrimp7d: Double
    var chronicTrimp28d: Double
    var acwr: Double?
    var status: TrainingLoadStatus
    var activeSpanDays: Int
    var wornDays: Int
    var calibrating: Bool
    var weeklyTrimpTotal: Double
    var weeklyAerobicMin: Double
    var weeklyAerobicGoalMin: Double
}

/// 目标负荷建议代码（`TargetAdviceCode`）。
enum TargetAdviceCode: String, Codable, Equatable {
    case greenPush = "green_push"
    case greenBoost = "green_boost"
    case yellowSteady = "yellow_steady"
    case redRecover = "red_recover"
    case healthAlertRest = "health_alert_rest"
    case cappedOverreach = "capped_overreach"
    case inZoneDone = "in_zone_done"
    case aboveTarget = "above_target"
    case calibratingModerate = "calibrating_moderate"
    case awaitingSleep = "awaiting_sleep"
}

/// 目标负荷进度状态（`progressStatus`）。
enum TargetProgressStatus: String, Codable, Equatable {
    case below
    case inZone = "in_zone"
    case above
}

/// 负荷调整（`loadAdjustment`）。
enum TargetLoadAdjustment: String, Codable, Equatable {
    case none
    case boost
    case capped
}

/// 目标负荷指引（`TargetStrainGuidance`）。
struct TargetStrainGuidance: Codable, Equatable {
    var minPct: Double
    var maxPct: Double
    var minIndex: Double
    var maxIndex: Double
    var currentPct: Double
    var progressStatus: TargetProgressStatus
    var loadAdjustment: TargetLoadAdjustment
    var adviceCode: TargetAdviceCode
}

private let WEEKLY_AEROBIC_GOAL_MIN: Double = 150
/// 传入 Williams et al.（2017）EWMA 慢性负荷（λc = 2/29 ≈ 0.06897）的回看跨度（天）。
/// 56 天后残留权重 (1 - 2/29)^55 < 2%，保证完全收敛与 Today/Trends/Activity 一致。
let TRAINING_LOAD_EWMA_DAYS = 56
private let LAMBDA_ACUTE: Double = 2 / (7 + 1) // 0.25
private let LAMBDA_CHRONIC: Double = 2 / (28 + 1) // ~0.06897
/// 短于等于 7 天的非佩戴缺口暂停 EWMA 衰减（充电或无手环旅行不产生有意义的有氧失训）。
private let MAX_NON_WEAR_PAUSE_DAYS = 7

/// 零偏（偏差校正）Williams et al.（2017）EWMA 递推：
///   S_t = λ * x_t + (1 - λ) * S_{t-1}
///   W_t = λ + (1 - λ) * W_{t-1}
///   EWMA_t = S_t / W_t
private func computeBiasCorrectedEwma(_ entries: [DailyLoadEntry]) -> (acute: Double, chronic: Double) {
    guard let firstActiveIdx = entries.firstIndex(where: { $0.hasHrData }) else {
        return (acute: 0, chronic: 0)
    }

    var numA: Double = 0
    var denA: Double = 0
    var numC: Double = 0
    var denC: Double = 0
    var consecMissing = 0

    for i in firstActiveIdx..<entries.count {
        let e = entries[i]
        if !e.hasHrData {
            consecMissing += 1
            if consecMissing > MAX_NON_WEAR_PAUSE_DAYS && denC > 0 {
                numA = (1 - LAMBDA_ACUTE) * numA
                denA = LAMBDA_ACUTE + (1 - LAMBDA_ACUTE) * denA
                numC = (1 - LAMBDA_CHRONIC) * numC
                denC = LAMBDA_CHRONIC + (1 - LAMBDA_CHRONIC) * denC
            }
            continue
        }
        consecMissing = 0
        let x: Double = (e.rawTrimp.isFinite && e.rawTrimp > 0) ? e.rawTrimp : 0
        numA = LAMBDA_ACUTE * x + (1 - LAMBDA_ACUTE) * numA
        denA = LAMBDA_ACUTE + (1 - LAMBDA_ACUTE) * denA
        numC = LAMBDA_CHRONIC * x + (1 - LAMBDA_CHRONIC) * numC
        denC = LAMBDA_CHRONIC + (1 - LAMBDA_CHRONIC) * denC
    }

    return (
        acute: denA > 0 ? numA / denA : 0,
        chronic: denC > 0 ? numC / denC : 0
    )
}

/// 计算 7 天急性 vs. 28 天慢性 TRIMP 平衡（ACWR）与每周 Zone 2–5 有氧分钟（`calculateTrainingLoad`）。
func calculateTrainingLoad(entries: [DailyLoadEntry]) -> TrainingLoadSummary {
    let window56: [DailyLoadEntry] = entries.count > TRAINING_LOAD_EWMA_DAYS
        ? Array(entries.suffix(TRAINING_LOAD_EWMA_DAYS))
        : entries
    let window28: [DailyLoadEntry] = window56.count > 28
        ? Array(window56.suffix(28))
        : window56
    guard let firstActiveIdx = window28.firstIndex(where: { $0.hasHrData }) else {
        return TrainingLoadSummary(
            acuteTrimp7d: 0,
            chronicTrimp28d: 0,
            acwr: nil,
            status: .calibrating,
            activeSpanDays: 0,
            wornDays: 0,
            calibrating: true,
            weeklyTrimpTotal: 0,
            weeklyAerobicMin: 0,
            weeklyAerobicGoalMin: WEEKLY_AEROBIC_GOAL_MIN
        )
    }

    let activeSlice = Array(window28[firstActiveIdx...])
    let activeSpanDays = activeSlice.count
    let acuteSlice = Array(activeSlice.suffix(min(7, activeSpanDays)))

    let lastIsPartial: Bool
    if let lastEntry = activeSlice.last, lastEntry.isPartialDay == true, activeSpanDays >= 2 {
        lastIsPartial = true
    } else {
        lastIsPartial = false
    }
    func countWornDays(_ slice: [DailyLoadEntry]) -> Int {
        slice.reduce(0) { $0 + ($1.hasHrData ? 1 : 0) }
    }

    let acuteWornDays = countWornDays(acuteSlice)
    let chronicWornDays = countWornDays(activeSlice)
    let acuteSum = acuteSlice.reduce(0.0) { sum, e in sum + (e.hasHrData ? e.rawTrimp : 0) }
    let currentEwma = computeBiasCorrectedEwma(window56)

    var acuteTrimp7d = round1(currentEwma.acute)
    var chronicTrimp28d = round1(currentEwma.chronic)
    var weeklyTrimpTotal = round1(acuteSum)
    var weeklyAerobicMin = jsRound(acuteSlice.reduce(0.0) { sum, e in sum + e.aerobicMin })
    var effectiveAcuteWornDays = acuteWornDays
    var effectiveChronicWornDays = chronicWornDays

    if lastIsPartial {
        let partialEntry = activeSlice[activeSlice.count - 1]
        let completed56 = Array(window56.dropLast())
        let completedSlice = Array(activeSlice.dropLast())
        let completedAcute = Array(completedSlice.suffix(min(7, completedSlice.count)))
        let completedAcuteWorn = countWornDays(completedAcute)
        let completedChronicWorn = countWornDays(completedSlice)
        let completedAcuteSum = completedAcute.reduce(0.0) { sum, e in sum + (e.hasHrData ? e.rawTrimp : 0) }
        let completedAerobic = jsRound(completedAcute.reduce(0.0) { sum, e in sum + e.aerobicMin })
        let completedEwma = computeBiasCorrectedEwma(completed56)

        // Always preserve full 7-day rolling totals when today is still partial/unsynced.
        weeklyTrimpTotal = round1(max(completedAcuteSum, acuteSum))
        weeklyAerobicMin = max(completedAerobic, weeklyAerobicMin)

        // Use one consistent window (prior completed days vs including partial today)
        if !partialEntry.hasHrData || completedEwma.acute >= currentEwma.acute {
            acuteTrimp7d = round1(completedEwma.acute)
            chronicTrimp28d = round1(completedEwma.chronic)
            effectiveAcuteWornDays = completedAcuteWorn
            effectiveChronicWornDays = completedChronicWorn
        }
    }

    // Show an early ACWR ratio only when the selected chronic window strictly exceeds the
    // 7-day acute window (>= 8 actual worn days in the effective slice, >= 4 in recent 7d)
    let hasEarlyRatio = effectiveChronicWornDays >= 8 && effectiveAcuteWornDays >= 4
    let calibrating = chronicWornDays < 14 || effectiveAcuteWornDays < 4
    let acwr: Double? = hasEarlyRatio ? round2(acuteTrimp7d / max(8, chronicTrimp28d)) : nil

    let status: TrainingLoadStatus
    if calibrating || acwr == nil {
        status = .calibrating
    } else if let ratio = acwr {
        if ratio > 1.35 && acuteTrimp7d >= 20 {
            status = .overreaching
        } else if ratio < 0.8 || acuteTrimp7d < 12 {
            status = .undertraining
        } else if ratio >= 1.0 {
            status = .productive
        } else {
            status = .maintaining
        }
    } else {
        status = .calibrating
    }

    return TrainingLoadSummary(
        acuteTrimp7d: acuteTrimp7d,
        chronicTrimp28d: chronicTrimp28d,
        acwr: acwr,
        status: status,
        activeSpanDays: activeSpanDays,
        wornDays: chronicWornDays,
        calibrating: calibrating,
        weeklyTrimpTotal: weeklyTrimpTotal,
        weeklyAerobicMin: weeklyAerobicMin,
        weeklyAerobicGoalMin: WEEKLY_AEROBIC_GOAL_MIN
    )
}

/// 结合夜间恢复度、7d/28d 训练负荷护栏与健康异常告警，推荐当日心血管负荷目标区间
/// （`calculateTargetStrain`）。
func calculateTargetStrain(
    recoveryScore: Double?,
    recoveryZone: String,
    currentStrainPct: Double,
    trainingLoad: TrainingLoadSummary,
    healthAlert: Bool = false
) -> TargetStrainGuidance {
    var minPct: Double
    var maxPct: Double

    if recoveryZone == "green" {
        if let score = recoveryScore, score >= 85 {
            minPct = 55
            maxPct = 75
        } else {
            minPct = 50
            maxPct = 70
        }
    } else if recoveryZone == "yellow" {
        minPct = 30
        maxPct = 50
    } else if recoveryZone == "red" {
        minPct = 0
        maxPct = 25
    } else {
        minPct = 35
        maxPct = 55
    }

    var loadAdjustment: TargetLoadAdjustment = .none
    if healthAlert && recoveryZone != "pending" {
        minPct = 0
        maxPct = 25
        loadAdjustment = .capped
    } else if trainingLoad.status == .overreaching && recoveryZone != "red" {
        minPct = max(0, minPct - 10)
        maxPct = max(15, maxPct - 10)
        loadAdjustment = .capped
    } else if trainingLoad.status == .undertraining && recoveryZone == "green" {
        loadAdjustment = .boost
    }

    let progressStatus: TargetProgressStatus
    if currentStrainPct < minPct {
        progressStatus = .below
    } else if currentStrainPct > maxPct {
        progressStatus = .above
    } else {
        progressStatus = .inZone
    }

    let adviceCode: TargetAdviceCode
    if recoveryZone == "pending" {
        adviceCode = .awaitingSleep
    } else if progressStatus == .above {
        adviceCode = .aboveTarget
    } else if healthAlert {
        adviceCode = .healthAlertRest
    } else if progressStatus == .inZone && recoveryZone != "red" {
        adviceCode = .inZoneDone
    } else if recoveryZone == "red" {
        adviceCode = .redRecover
    } else if loadAdjustment == .capped {
        adviceCode = .cappedOverreach
    } else if recoveryZone == "green" && loadAdjustment == .boost {
        adviceCode = .greenBoost
    } else if recoveryZone == "green" {
        adviceCode = .greenPush
    } else if recoveryZone == "yellow" {
        adviceCode = .yellowSteady
    } else {
        adviceCode = .calibratingModerate
    }

    return TargetStrainGuidance(
        minPct: minPct,
        maxPct: maxPct,
        minIndex: round1((minPct / 100) * 21),
        maxIndex: round1((maxPct / 100) * 21),
        currentPct: currentStrainPct,
        progressStatus: progressStatus,
        loadAdjustment: loadAdjustment,
        adviceCode: adviceCode
    )
}
