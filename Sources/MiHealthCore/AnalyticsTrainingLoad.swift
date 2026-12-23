import Foundation

/// 与原项目 `packages/core/src/analytics/trainingLoad.ts` 逐行对应。
///
/// 7 天急性 vs 28 天慢性 Banister TRIMP 平衡（ACWR），采用 Williams et al. (2017)
/// 的零偏（bias-corrected）指数加权移动平均，外加每周 Zone 2–5 有氧分钟数。

public enum TrainingLoadStatus: String, Sendable, Equatable, Codable {
    case calibrating
    case undertraining
    case maintaining
    case productive
    case overreaching
}

public struct DailyLoadEntry: Sendable, Equatable, Codable {
    public var date: String
    public var rawTrimp: Double
    public var strainPct: Double
    public var aerobicMin: Double
    public var hasHrData: Bool
    public var isPartialDay: Bool?

    public init(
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

public struct TrainingLoadSummary: Sendable, Equatable, Codable {
    public var acuteTrimp7d: Double
    public var chronicTrimp28d: Double
    public var acwr: Double?
    public var status: TrainingLoadStatus
    public var activeSpanDays: Int
    public var wornDays: Int
    public var calibrating: Bool
    public var weeklyTrimpTotal: Double
    public var weeklyAerobicMin: Double
    public var weeklyAerobicGoalMin: Double

    public init(
        acuteTrimp7d: Double,
        chronicTrimp28d: Double,
        acwr: Double?,
        status: TrainingLoadStatus,
        activeSpanDays: Int,
        wornDays: Int,
        calibrating: Bool,
        weeklyTrimpTotal: Double,
        weeklyAerobicMin: Double,
        weeklyAerobicGoalMin: Double
    ) {
        self.acuteTrimp7d = acuteTrimp7d
        self.chronicTrimp28d = chronicTrimp28d
        self.acwr = acwr
        self.status = status
        self.activeSpanDays = activeSpanDays
        self.wornDays = wornDays
        self.calibrating = calibrating
        self.weeklyTrimpTotal = weeklyTrimpTotal
        self.weeklyAerobicMin = weeklyAerobicMin
        self.weeklyAerobicGoalMin = weeklyAerobicGoalMin
    }
}

public enum TargetAdviceCode: String, Sendable, Equatable, Codable {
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

public enum TargetProgressStatus: String, Sendable, Equatable, Codable {
    case below
    case inZone = "in_zone"
    case above
}

public enum TargetLoadAdjustment: String, Sendable, Equatable, Codable {
    case none
    case boost
    case capped
}

public struct TargetStrainGuidance: Sendable, Equatable, Codable {
    public var minPct: Double
    public var maxPct: Double
    public var minIndex: Double
    public var maxIndex: Double
    public var currentPct: Double
    public var progressStatus: TargetProgressStatus
    public var loadAdjustment: TargetLoadAdjustment
    public var adviceCode: TargetAdviceCode

    public init(
        minPct: Double,
        maxPct: Double,
        minIndex: Double,
        maxIndex: Double,
        currentPct: Double,
        progressStatus: TargetProgressStatus,
        loadAdjustment: TargetLoadAdjustment,
        adviceCode: TargetAdviceCode
    ) {
        self.minPct = minPct
        self.maxPct = maxPct
        self.minIndex = minIndex
        self.maxIndex = maxIndex
        self.currentPct = currentPct
        self.progressStatus = progressStatus
        self.loadAdjustment = loadAdjustment
        self.adviceCode = adviceCode
    }
}

public struct TargetStrainInput: Sendable, Equatable {
    public var recoveryScore: Double?
    public var recoveryZone: RecoveryZone
    public var currentStrainPct: Double
    public var trainingLoad: TrainingLoadSummary
    public var healthAlert: Bool

    public init(
        recoveryScore: Double?,
        recoveryZone: RecoveryZone,
        currentStrainPct: Double,
        trainingLoad: TrainingLoadSummary,
        healthAlert: Bool = false
    ) {
        self.recoveryScore = recoveryScore
        self.recoveryZone = recoveryZone
        self.currentStrainPct = currentStrainPct
        self.trainingLoad = trainingLoad
        self.healthAlert = healthAlert
    }
}

public enum TrainingLoad {
    public static let weeklyAerobicGoalMin: Double = 150

    /// 喂给 Williams et al. (2017) EWMA 慢性负荷的回溯跨度（λc = 2/29 ≈ 0.06897）。
    /// 56 天时窗口外残余权重 (1 - 2/29)^55 < 2%，保证完全收敛；
    /// 而校准判定与 wornDays 仍严格限定在末尾 28 天窗口内。
    public static let ewmaDays = 56

    private static let lambdaAcute: Double = 2.0 / (7.0 + 1.0) // 0.25
    private static let lambdaChronic: Double = 2.0 / (28.0 + 1.0) // ~0.06897

    /// 短时未佩戴缺口（连续 <= 7 天，例如充电或出差没带手环）暂停 EWMA 衰减，
    /// 一周内不会发生有意义的有氧退化，因此恢复正常训练不会误报过度训练；
    /// 更长的缺口（> 7 天）按正常衰减处理。
    private static let maxNonWearPauseDays = 7

    /// 零偏（bias-corrected）Williams et al. (2017) EWMA 递推：
    ///   S_t = λ * x_t + (1 - λ) * S_{t-1}
    ///   W_t = λ + (1 - λ) * W_{t-1}
    ///   EWMA_t = S_t / W_t
    /// 消除短历史上第 1 天的锚定偏差，随 n 增大渐近收敛到精确的 Williams (2017) EWMA。
    static func computeBiasCorrectedEwma(_ entries: [DailyLoadEntry]) -> (acute: Double, chronic: Double) {
        guard let firstActiveIdx = entries.firstIndex(where: { $0.hasHrData }) else {
            return (0, 0)
        }

        var numA = 0.0
        var denA = 0.0
        var numC = 0.0
        var denC = 0.0
        var consecMissing = 0

        for i in firstActiveIdx..<entries.count {
            let e = entries[i]
            if !e.hasHrData {
                consecMissing += 1
                if consecMissing > maxNonWearPauseDays && denC > 0 {
                    numA = (1 - lambdaAcute) * numA
                    denA = lambdaAcute + (1 - lambdaAcute) * denA
                    numC = (1 - lambdaChronic) * numC
                    denC = lambdaChronic + (1 - lambdaChronic) * denC
                }
                continue
            }
            consecMissing = 0
            let x = (e.rawTrimp.isFinite && e.rawTrimp > 0) ? e.rawTrimp : 0
            numA = lambdaAcute * x + (1 - lambdaAcute) * numA
            denA = lambdaAcute + (1 - lambdaAcute) * denA
            numC = lambdaChronic * x + (1 - lambdaChronic) * numC
            denC = lambdaChronic + (1 - lambdaChronic) * denC
        }

        return (
            acute: denA > 0 ? numA / denA : 0,
            chronic: denC > 0 ? numC / denC : 0
        )
    }

    /// 计算 7 天急性 vs 28 天慢性 Banister TRIMP 平衡（ACWR）。
    public static func calculate(_ entries: [DailyLoadEntry]) -> TrainingLoadSummary {
        // `entries.slice(-56)`：不足 56 条时取全部。
        let window56 = Array(entries.suffix(ewmaDays))
        let window28 = Array(window56.suffix(28))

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
                weeklyAerobicGoalMin: weeklyAerobicGoalMin
            )
        }

        let activeSlice = Array(window28[firstActiveIdx...])
        let activeSpanDays = activeSlice.count
        let acuteSlice = Array(activeSlice.suffix(min(7, activeSpanDays)))

        let lastIsPartial = activeSlice[activeSlice.count - 1].isPartialDay == true && activeSpanDays >= 2

        func countWornDays(_ slice: [DailyLoadEntry]) -> Int {
            slice.reduce(0) { $0 + ($1.hasHrData ? 1 : 0) }
        }

        let acuteWornDays = countWornDays(acuteSlice)
        let chronicWornDays = countWornDays(activeSlice)
        let acuteSum = acuteSlice.reduce(0.0) { $0 + ($1.hasHrData ? $1.rawTrimp : 0) }
        let currentEwma = computeBiasCorrectedEwma(window56)

        var acuteTrimp7d = jsRound1(currentEwma.acute)
        var chronicTrimp28d = jsRound1(currentEwma.chronic)
        var weeklyTrimpTotal = jsRound1(acuteSum)
        var weeklyAerobicMin = jsRound(acuteSlice.reduce(0.0) { $0 + $1.aerobicMin })
        var effectiveAcuteWornDays = acuteWornDays
        var effectiveChronicWornDays = chronicWornDays

        if lastIsPartial {
            let partialEntry = activeSlice[activeSlice.count - 1]
            // `slice(0, -1)`：去掉最后一条；空数组时结果仍为空。
            let completed56 = Array(window56.dropLast())
            let completedSlice = Array(activeSlice.dropLast())
            let completedAcute = Array(completedSlice.suffix(min(7, completedSlice.count)))
            let completedAcuteWorn = countWornDays(completedAcute)
            let completedChronicWorn = countWornDays(completedSlice)
            let completedAcuteSum = completedAcute.reduce(0.0) { $0 + ($1.hasHrData ? $1.rawTrimp : 0) }
            let completedAerobic = jsRound(completedAcute.reduce(0.0) { $0 + $1.aerobicMin })
            let completedEwma = computeBiasCorrectedEwma(completed56)

            // 今天仍未同步完时，始终保留完整的 7 天滚动总量。
            weeklyTrimpTotal = jsRound1(jsMax(completedAcuteSum, acuteSum))
            weeklyAerobicMin = jsMax(completedAerobic, weeklyAerobicMin)

            // 统一使用同一窗口（仅已完成的天 vs 含今天的部分天），
            // 避免清晨 TRIMP ≈ 0 的部分天把急性 EWMA 拉低约 25%。
            if !partialEntry.hasHrData || completedEwma.acute >= currentEwma.acute {
                acuteTrimp7d = jsRound1(completedEwma.acute)
                chronicTrimp28d = jsRound1(completedEwma.chronic)
                effectiveAcuteWornDays = completedAcuteWorn
                effectiveChronicWornDays = completedChronicWorn
            }
        }

        // 只有当所选慢性窗口严格超过 7 天急性窗口时（有效切片中实际佩戴 >= 8 天、
        // 近 7 天 >= 4 天）才提前给出 ACWR，避免第 8 天清晨输出恒等于 1.00 的同义反复；
        // `calibrating` 仍锚定总 `chronicWornDays`，清晨部分天被排除不会让 14 天用户退回 13 天。
        let hasEarlyRatio = effectiveChronicWornDays >= 8 && effectiveAcuteWornDays >= 4
        let calibrating = chronicWornDays < 14 || effectiveAcuteWornDays < 4
        let acwr: Double? = hasEarlyRatio
            ? jsRound2(acuteTrimp7d / jsMax(8, chronicTrimp28d))
            : nil

        let status: TrainingLoadStatus
        if calibrating || acwr == nil {
            status = .calibrating
        } else if let acwr, acwr > 1.35 && acuteTrimp7d >= 20 {
            status = .overreaching
        } else if let acwr, acwr < 0.8 || acuteTrimp7d < 12 {
            status = .undertraining
        } else if let acwr, acwr >= 1.0 {
            status = .productive
        } else {
            status = .maintaining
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
            weeklyAerobicGoalMin: weeklyAerobicGoalMin
        )
    }

    /// 基于隔夜恢复、7d/28d 训练负荷护栏与健康监测异常告警，推荐每日心血管 Strain 目标区间。
    public static func calculateTargetStrain(_ input: TargetStrainInput) -> TargetStrainGuidance {
        let recoveryScore = input.recoveryScore
        let recoveryZone = input.recoveryZone
        let currentStrainPct = input.currentStrainPct
        let trainingLoad = input.trainingLoad
        let healthAlert = input.healthAlert

        var minPct: Double
        var maxPct: Double

        switch recoveryZone {
        case .green:
            if let recoveryScore, recoveryScore >= 85 {
                minPct = 55
                maxPct = 75
            } else {
                minPct = 50
                maxPct = 70
            }
        case .yellow:
            minPct = 30
            maxPct = 50
        case .red:
            minPct = 0
            maxPct = 25
        case .calibrating, .pending:
            minPct = 35
            maxPct = 55
        }

        var loadAdjustment: TargetLoadAdjustment = .none
        if healthAlert && recoveryZone != .pending {
            minPct = 0
            maxPct = 25
            loadAdjustment = .capped
        } else if trainingLoad.status == .overreaching && recoveryZone != .red {
            minPct = jsMax(0, minPct - 10)
            maxPct = jsMax(15, maxPct - 10)
            loadAdjustment = .capped
        } else if trainingLoad.status == .undertraining && recoveryZone == .green {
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
        if recoveryZone == .pending {
            adviceCode = .awaitingSleep
        } else if progressStatus == .above {
            adviceCode = .aboveTarget
        } else if healthAlert {
            adviceCode = .healthAlertRest
        } else if progressStatus == .inZone && recoveryZone != .red {
            adviceCode = .inZoneDone
        } else if recoveryZone == .red {
            adviceCode = .redRecover
        } else if loadAdjustment == .capped {
            adviceCode = .cappedOverreach
        } else if recoveryZone == .green && loadAdjustment == .boost {
            adviceCode = .greenBoost
        } else if recoveryZone == .green {
            adviceCode = .greenPush
        } else if recoveryZone == .yellow {
            adviceCode = .yellowSteady
        } else {
            adviceCode = .calibratingModerate
        }

        return TargetStrainGuidance(
            minPct: minPct,
            maxPct: maxPct,
            minIndex: jsRound1((minPct / 100) * 21),
            maxIndex: jsRound1((maxPct / 100) * 21),
            currentPct: currentStrainPct,
            progressStatus: progressStatus,
            loadAdjustment: loadAdjustment,
            adviceCode: adviceCode
        )
    }
}
