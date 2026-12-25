import Foundation

struct BaselineStats {
    let mean: Double
    let std: Double
    let count: Int
}

enum RecoveryZone: String { case green, yellow, red, calibrating, pending }
enum TrainingLoadStatus: String { case calibrating, undertraining, maintaining, productive, overreaching }
enum TargetAdviceCode: String {
    case greenPush = "green_push", greenBoost = "green_boost", yellowSteady = "yellow_steady"
    case redRecover = "red_recover", healthAlertRest = "health_alert_rest"
    case cappedOverreach = "capped_overreach", inZoneDone = "in_zone_done"
    case aboveTarget = "above_target", calibratingModerate = "calibrating_moderate"
    case awaitingSleep = "awaiting_sleep"
}

struct RecoveryResult {
    let score: Int?
    let zone: RecoveryZone
    let calibrating: Bool
    let hrvComponent: Int?
    let rhrComponent: Int?
    let sleepComponent: Int?
    let hrvBaseline: BaselineStats?
    let rhrBaseline: BaselineStats?
    let hrvDeltaPct: Int?
    let rhrDeltaBpm: Double?
    let spo2Penalty: Int
    let notes: [String]
}

struct HrZonesMinutes {
    var zone1: Double = 0, zone2: Double = 0, zone3: Double = 0, zone4: Double = 0, zone5: Double = 0
}

struct StrainResult {
    let strainPct: Int
    let strainIndex: Double
    let rawTrimp: Double
    let maxHrUsed: Int
    let restingHrUsed: Int
    let peakBpm: Int?
    let avgBpm: Int?
    let sampleCount: Int
    let zones: HrZonesMinutes
}

struct SleepAnalysisResult {
    let score: Int?
    let hasOvernight: Bool
    let durationMin: Int
    let primaryDurationMin: Int
    let napMin: Int
    let napCreditMin: Int
    let baseSleepNeedMin: Int
    let sleepNeedMin: Int
    let efficiency: Int
    let deepMin: Int
    let lightMin: Int
    let remMin: Int
    let awakeMin: Int
    let restorativePct: Int
    let debtMin: Int
    let sleepLatencyMin: Int?
    let awakeningsCount: Int?
    let breathRate: Double?
}

struct DailyLoadEntry {
    let date: String
    let rawTrimp: Double
    let strainPct: Double
    let aerobicMin: Double
    let hasHrData: Bool
    let isPartialDay: Bool
}

struct TrainingLoadSummary {
    let acuteTrimp7d: Double
    let chronicTrimp28d: Double
    let acwr: Double?
    let status: TrainingLoadStatus
    let activeSpanDays: Int
    let wornDays: Int
    let calibrating: Bool
    let weeklyTrimpTotal: Double
    let weeklyAerobicMin: Int
    let weeklyAerobicGoalMin: Int
}

struct TargetStrainGuidance {
    let minPct: Double
    let maxPct: Double
    let minIndex: Double
    let maxIndex: Double
    let currentPct: Double
    let progressStatus: String
    let loadAdjustment: String
    let adviceCode: TargetAdviceCode
}

struct UserProfile {
    var age: Int = 30
    var sex: String = "male" // male | female | other
    var heightCm: Double? = 175
    var weightKg: Double? = 70
    var customMaxHr: Int? = nil
    var baseSleepNeedMin: Int = 450
}

func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
