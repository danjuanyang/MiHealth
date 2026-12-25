import Foundation

struct TrendDay: Identifiable {
    let id: String
    let date: String
    let recoveryScore: Int?
    let sleepScore: Int?
    let strainPct: Int
    let targetMinPct: Double
    let targetMaxPct: Double
    let steps: Int
    let activeCalories: Int
}

struct DailyReport {
    let date: String
    let profile: UserProfile
    let recovery: RecoveryResult
    let strain: StrainResult
    let sleep: SleepAnalysisResult
    let trainingLoad: TrainingLoadSummary
    let target: TargetStrainGuidance
    let hrvMs: Double?
    let restingHrBpm: Double?
    let spo2Avg: Double?
    let steps: Int
    let activeCalories: Int
    let bmrCalories: Int?
    let trend: [TrendDay]
}

/// Composes the 5 Swift analytics modules over the local SQLite store.
enum DailyReportBuilder {
    static func build(date: String? = nil, profile: UserProfile, repo: MetricsRepo = .shared) -> DailyReport {
        let today = date ?? formatDateWithTzOffset(Int(Date().timeIntervalSince1970), 480)
        let yesterday = shiftIsoDate(today, -1)
        let baselineStart = shiftIsoDate(today, -60)
        let ewmaStart = shiftIsoDate(today, -56)
        let trendStart = shiftIsoDate(today, -29)

        let sleepRows = repo.sleepRows(from: baselineStart, to: today)
        let sleepByDate = Dictionary(grouping: sleepRows, by: { $0.date })
        let baselineDates = (1...60).map { shiftIsoDate(today, -$0) }

        var baselineHrv: [Double] = []
        var baselineRhr: [Double] = []
        var baselineSpo2: [Double] = []
        var cloudRhr: [String: Double] = [:]
        for d in baselineDates {
            if let r = repo.restingHr(on: d) { cloudRhr[d] = Double(r) }
            let ep = Baseline.primaryOvernightEpisode(sleepByDate[d] ?? [])
            let hrv = Baseline.extractHrvFromPrimaryEpisode(ep)
            let rhr = Baseline.resolveRestingHr(date: d, cloudRhr: cloudRhr, sleepRows: sleepByDate[d] ?? [], hrSamples: repo.heartRate(on: d))
            let spo2 = Baseline.medianRecoverySpo2(repo.spo2(on: d))
            if let hrv = hrv { baselineHrv.append(hrv) }
            if let rhr = rhr { baselineRhr.append(rhr) }
            if let spo2 = spo2 { baselineSpo2.append(spo2) }
        }

        let rhrBaselineMean = Baseline.computeStats(baselineRhr, minStd: 2.5)?.mean
        let effectiveRhr = { (d: String) -> Double? in
            Baseline.resolveRestingHr(date: d, cloudRhr: cloudRhr, sleepRows: sleepByDate[d] ?? [], hrSamples: repo.heartRate(on: d))
                ?? rhrBaselineMean
        }

        let yStrain = StrainEngine.calculate(
            samples: repo.heartRate(on: yesterday), age: profile.age, sex: profile.sex,
            customMaxHr: profile.customMaxHr, restingHr: effectiveRhr(yesterday)
        )
        let ySleep = SleepEngine.calculate(sessions: sleepByDate[yesterday] ?? [], baseNeedMin: profile.baseSleepNeedMin)

        let todayHr = repo.heartRate(on: today)
        let todayRhr = effectiveRhr(today)
        let strain = StrainEngine.calculate(
            samples: todayHr, age: profile.age, sex: profile.sex,
            customMaxHr: profile.customMaxHr, restingHr: todayRhr
        )
        let sleep = SleepEngine.calculate(
            sessions: sleepByDate[today] ?? [], baseNeedMin: profile.baseSleepNeedMin,
            priorSleepDeficitMin: ySleep.debtMin, priorStrainPct: Double(yStrain.strainPct)
        )
        let todayHrv = Baseline.extractHrvFromPrimaryEpisode(Baseline.primaryOvernightEpisode(sleepByDate[today] ?? []))
        let spo2Avg = Baseline.medianRecoverySpo2(repo.spo2(on: today))
        let recovery = RecoveryEngine.calculate(
            hrvMs: todayHrv, restingHrBpm: todayRhr, sleepScore: sleep.score.map(Double.init),
            spo2Avg: spo2Avg, baselineHrvValues: baselineHrv, baselineRhrValues: baselineRhr
        )

        // 56-day zero-bias EWMA load entries derived from daily Strain.
        let ewmaDates = (0...56).map { shiftIsoDate(ewmaStart, $0) }
        let loadEntries: [DailyLoadEntry] = ewmaDates.map { d in
            let s = d == today ? strain : StrainEngine.calculate(
                samples: repo.heartRate(on: d), age: profile.age, sex: profile.sex,
                customMaxHr: profile.customMaxHr, restingHr: effectiveRhr(d)
            )
            return DailyLoadEntry(
                date: d, rawTrimp: s.rawTrimp, strainPct: Double(s.strainPct),
                aerobicMin: Double(s.zones.zone2 + s.zones.zone3 + s.zones.zone4 + s.zones.zone5),
                hasHrData: s.sampleCount > 0, isPartialDay: d == today
            )
        }
        let trainingLoad = TrainingLoadEngine.calculate(loadEntries)
        let target = TrainingLoadEngine.targetStrain(
            recoveryScore: recovery.score, recoveryZone: recovery.zone,
            currentStrainPct: Double(strain.strainPct), trainingLoad: trainingLoad
        )

        // 30-day trend directly from stored daily summaries (no comparison.ts port).
        let trendDates = (0...29).map { shiftIsoDate(trendStart, $0) }
        let trend: [TrendDay] = trendDates.map { d in
            let s = d == today ? strain : StrainEngine.calculate(
                samples: repo.heartRate(on: d), age: profile.age, sex: profile.sex,
                customMaxHr: profile.customMaxHr, restingHr: effectiveRhr(d)
            )
            let sl = SleepEngine.calculate(sessions: sleepByDate[d] ?? [], baseNeedMin: profile.baseSleepNeedMin)
            let rec: RecoveryResult? = d == today ? recovery : nil
            return TrendDay(
                id: d, date: d, recoveryScore: rec?.score, sleepScore: sl.score,
                strainPct: s.strainPct, targetMinPct: target.minPct, targetMaxPct: target.maxPct,
                steps: repo.steps(on: d), activeCalories: repo.calories(on: d)
            )
        }

        return DailyReport(
            date: today, profile: profile, recovery: recovery, strain: strain, sleep: sleep,
            trainingLoad: trainingLoad, target: target, hrvMs: todayHrv, restingHrBpm: todayRhr,
            spo2Avg: spo2Avg, steps: repo.steps(on: today),
            activeCalories: repo.calories(on: today),
            bmrCalories: Baseline.bmrKcal(profile: profile), trend: trend
        )
    }
}
