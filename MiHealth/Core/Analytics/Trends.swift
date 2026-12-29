import Foundation

/// 趋势（Trends）统计内核，逐行移植参考 `packages/core/src/analytics/trends.ts`。
///
/// `computeTrends(snapshot:)` 为纯函数（所有时间相关输入由快照携带，可确定性对拍）；
/// `buildTrends(db:days:endDate:timeZone:)` 从 `PulseDataReader` 读取并组装快照。

/// 纯函数计算趋势响应（`computeTrends`）。
func computeTrends(snapshot: TrendsSnapshot) -> TrendsResponse {
    let clampedDays = snapshot.clampedDays
    let endDate = snapshot.endDate
    let todayInTz = snapshot.todayInTz
    let nowHourInTz = snapshot.nowHourInTz
    let evalDates = snapshot.evalDates
    let profile = snapshot.profile
    let sleepByDate = snapshot.sleepByDate
    let primaryEpisodeByDate = snapshot.primaryEpisodeByDate
    let rhrMap = snapshot.rhrMap
    let hrByDate = snapshot.hrByDate
    let spo2Map = snapshot.spo2Map
    let overnightSpo2ByDate = snapshot.overnightSpo2ByDate
    let stressByDate = snapshot.stressByDate
    let stepsMap = snapshot.stepsMap
    let hourlyStepsByDate = snapshot.hourlyStepsByDate
    let caloriesMap = snapshot.caloriesMap
    let allWorkouts = snapshot.allWorkouts
    let rangeWorkouts = snapshot.rangeWorkouts

    var workoutCalsByDate: [String: Double] = [:]
    var workoutsByDate: [String: [StoredWorkoutRow]] = [:]
    for w in allWorkouts {
        if let cals = w.workout.calories, cals > 0 {
            workoutCalsByDate[w.date, default: 0] += cals
        }
        workoutsByDate[w.date, default: []].append(w)
    }

    // Max HR per date (custom, else observed from that date's prior 60 days of workouts, else age formula).
    var maxHrByDate: [String: Double] = [:]
    let maxHrFor: (String) -> Double = { (date: String) -> Double in
        if let v = maxHrByDate[date] { return v }
        let v = resolveEffectiveMaxHrForDate(
            age: Double(profile.age),
            customMaxHr: profile.customMaxHr.map { Double($0) },
            workouts: allWorkouts,
            date: date
        )
        maxHrByDate[date] = v
        return v
    }
    let endDateMaxHr = maxHrFor(endDate)

    let allDatesInFetch = TimeUtil.buildDateList(endDate: endDate, count: evalDates.count + 60)
    let allDailyTzOffsets = collectDailyTzOffsets(
        dates: allDatesInFetch,
        sleepByDate: sleepByDate,
        primaryEpisodeByDate: primaryEpisodeByDate,
        workouts: allWorkouts
    )
    var dailyHrv: [(date: String, value: Double)] = []
    var dailyRhr: [(date: String, value: Int)] = []
    var hrvLookup: [String: Double] = [:]
    var rhrLookup: [String: Int] = [:]
    for d in allDatesInFetch {
        let sess = sleepByDate[d] ?? []
        let hrv = extractHrvFromPrimaryEpisode(primaryEpisodeByDate[d]).avg
        if let hrv = hrv {
            dailyHrv.append((date: d, value: hrv))
            hrvLookup[d] = hrv
        }
        let rhr = resolveRestingHr(
            date: d,
            explicitRhrMap: rhrMap,
            sessions: sess,
            hrSamples: hrByDate[d] ?? []
        )
        if let rhr = rhr {
            dailyRhr.append((date: d, value: rhr))
            rhrLookup[d] = rhr
        }
    }

    let computeRollingRhrBaseline: (String) -> Double? = { (targetDate: String) -> Double? in
        let winStart = TimeUtil.shiftIsoDate(targetDate, -60)
        var vals: [Double] = []
        for item in dailyRhr {
            if item.date >= winStart && item.date < targetDate, item.value >= 30, item.value <= 130 {
                vals.append(Double(item.value))
            }
        }
        if let stats = computeStats(vals, minStd: 2.5) {
            return round1(stats.mean)
        }
        return rhrLookup[targetDate].map { Double($0) }
    }

    // Compute Cardio Fitness using the same 60-day RHR baseline ending on endDate as buildDailyOverview.
    let fitnessWindowStart = TimeUtil.shiftIsoDate(endDate, -60)
    let fitnessRhrBaseline = computeRollingRhrBaseline(endDate)
    let scopedAllWorkouts = scopeWorkoutsWeatherToProfile(allWorkouts, profile: profile)
    let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil

    let cardioFitness = calculateCardioFitness(CardioFitnessInput(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: endDateMaxHr,
        weightKg: profile.weightKg,
        restingHrBaseline: fitnessRhrBaseline,
        workouts: scopedAllWorkouts.filter { $0.date >= fitnessWindowStart && $0.date <= endDate },
        applyHeatAdjustment: applyHeatAdjustment
    ))
    let rangeStart = TimeUtil.shiftIsoDate(endDate, -(clampedDays - 1))
    let cardioFitnessSeries = buildCardioFitnessSeries(CardioFitnessSeriesInput(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: endDateMaxHr,
        weightKg: profile.weightKg,
        workouts: scopedAllWorkouts,
        resolveRhrForDate: { date in computeRollingRhrBaseline(date) },
        resolveMaxHrForDate: { date in maxHrFor(date) },
        rangeStart: rangeStart,
        endDate: endDate,
        preferredMethod: cardioFitness.method,
        applyHeatAdjustment: applyHeatAdjustment
    ))
    // Match buildDailyOverview(w.date): evaluate each workout's VO2 max using the rolling 60-day
    // RHR baseline as of that workout's own date.
    let enrichedRangeWorkouts = attachWorkoutVo2Estimates(
        rangeWorkouts,
        profile: profile,
        resolveRhrForDate: { wDate in computeRollingRhrBaseline(wDate) },
        resolveMaxHrForDate: { date in maxHrFor(date) }
    )

    // Match Today's 1-day lookback sleep debt + 60-day rolling baselines + overnight SpO2.
    let prev0 = TimeUtil.shiftIsoDate(evalDates[0], -1)
    let prev0Hr = hrByDate[prev0] ?? []
    let prev0Rhr: Double? = rhrLookup[prev0].map { Double($0) }
        ?? resolveRestingHr(
            date: prev0,
            explicitRhrMap: rhrMap,
            sessions: sleepByDate[prev0] ?? [],
            hrSamples: prev0Hr
        ).map { Double($0) }
        ?? computeRollingRhrBaseline(prev0)
    var prevHr = prev0Hr
    var prevStrainRhr: Double? = prev0Rhr
    var prevStrain = calculateDailyStrain(prev0Hr, options: StrainOptions(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: maxHrFor(evalDates[0]),
        restingHr: prev0Rhr
    ))
    var prevBaseSleep = calculateSleepAnalysis(
        sessions: sleepByDate[prev0] ?? [],
        baseNeedMin: profile.baseSleepNeedMin
    )

    var stressSourceByDate: [String: StressSource] = [:]
    var allEvalPoints: [TrendPoint] = []
    allEvalPoints.reserveCapacity(evalDates.count)
    for d in evalDates {
        let baselineStart = TimeUtil.shiftIsoDate(d, -60)
        var baseHrv: [Double] = []
        var baseRhr: [Double] = []
        for item in dailyHrv where item.date >= baselineStart && item.date < d {
            baseHrv.append(item.value)
        }
        for item in dailyRhr where item.date >= baselineStart && item.date < d {
            baseRhr.append(Double(item.value))
        }
        let dayRhrBaseline = meanValidRhr(baseRhr)

        let sess = sleepByDate[d] ?? []
        let hr = hrByDate[d] ?? []
        let hrvMs: Double? = hrvLookup[d]
        let restingHrBpm: Int? = rhrLookup[d]
        let effectiveRhr: Double? = restingHrBpm.map { Double($0) } ?? dayRhrBaseline
        let dayMaxHr = maxHrFor(d)
        // Today(d) scores yesterday's strain with d's max HR; re-score it here if it differs.
        if prevStrain.maxHrUsed != dayMaxHr {
            prevStrain = calculateDailyStrain(prevHr, options: StrainOptions(
                age: Double(profile.age),
                sex: profile.sex,
                customMaxHr: dayMaxHr,
                restingHr: prevStrainRhr
            ))
        }
        let sleep = calculateSleepAnalysis(
            sessions: sess,
            baseNeedMin: profile.baseSleepNeedMin,
            priorSleepDeficitMin: prevBaseSleep.hasOvernight ? Double(prevBaseSleep.debtMin) : 0,
            priorStrainPct: prevStrain.strainPct
        )
        let strain = calculateDailyStrain(hr, options: StrainOptions(
            age: Double(profile.age),
            sex: profile.sex,
            customMaxHr: dayMaxHr,
            restingHr: effectiveRhr
        ))
        let overnightSpo2 = overnightSpo2ByDate[d] ?? []
        let recoverySpo2Avg = medianRecoverySpo2(overnightSpo2)
        let dayTravelStatus = calculateTravelStatus(dailyOffsets: allDailyTzOffsets, effectiveDate: d)
        let recovery = calculateRecovery(RecoveryInput(
            hrvMs: hrvMs,
            restingHrBpm: restingHrBpm.map { Double($0) },
            sleepScore: sleep.score.map { Double($0) },
            spo2Avg: recoverySpo2Avg,
            baselineHrvValues: baseHrv,
            baselineRhrValues: baseRhr,
            jetLagProtection: dayTravelStatus.active
        ))

        // Compute per-date rolling calibrated VO2 max (w.date in [d-60, d]) without future lookahead.
        var dayCalibratedVo2: Double? = nil
        if !allWorkouts.isEmpty && (dayRhrBaseline != nil || restingHrBpm != nil) {
            let dayWorkouts = allWorkouts.filter { $0.date >= baselineStart && $0.date <= d }
            if !dayWorkouts.isEmpty {
                let dayFitness = calculateCardioFitness(CardioFitnessInput(
                    age: Double(profile.age),
                    sex: profile.sex,
                    customMaxHr: dayMaxHr,
                    weightKg: profile.weightKg,
                    restingHrBaseline: recovery.rhrBaseline?.mean ?? restingHrBpm.map { Double($0) },
                    workouts: scopedAllWorkouts.filter { $0.date >= baselineStart && $0.date <= d },
                    applyHeatAdjustment: applyHeatAdjustment
                ))
                if dayFitness.method == CardioFitnessMethod.runningCalibrated || dayFitness.method == CardioFitnessMethod.walkingCalibrated {
                    dayCalibratedVo2 = dayFitness.vo2Max
                }
            }
        }

        let daySleepIntervals = extractSleepIntervalsForDate(date: d, sleepByDate: sleepByDate)
        let daySleepEnvelopes = extractSleepEnvelopeIntervalsForDate(date: d, sleepByDate: sleepByDate)
        let prevDate = TimeUtil.shiftIsoDate(d, -1)
        let dayStressWorkouts = (workoutsByDate[prevDate] ?? []) + (workoutsByDate[d] ?? [])
        let dayStress = resolveDailyStress(input: ResolveDailyStressInput(
            preference: StressSource(rawValue: profile.stressSource) ?? .device,
            deviceSamples: stressByDate[d] ?? [],
            sleepIntervals: daySleepIntervals,
            sleepEnvelopes: daySleepEnvelopes,
            hrSamples: hr,
            baselineRhrBpm: recovery.rhrBaseline?.mean ?? restingHrBpm.map { Double($0) },
            age: Double(profile.age),
            customMaxHr: dayMaxHr,
            workouts: dayStressWorkouts.map {
                StressWorkoutSpan(startTime: Double($0.workout.startTime), endTime: Double($0.workout.endTime))
            },
            hourlySteps: hourlyStepsByDate?[d] ?? []
        )).stress
        if let src = dayStress.source, src != StressSource.none {
            stressSourceByDate[d] = src
        }
        let daySpo2Vals = spo2Map[d] ?? []
        // Prefer overnight sleep-window SpO2 (matching TodayView), falling back to calendar day readings.
        let spo2Avg = !overnightSpo2.isEmpty
            ? averageSpo2(overnightSpo2)
            : averageSpo2(daySpo2Vals)
        prevStrain = strain
        prevHr = hr
        prevStrainRhr = effectiveRhr
        prevBaseSleep = calculateSleepAnalysis(sessions: sess, baseNeedMin: profile.baseSleepNeedMin)

        let daySteps = stepsMap[d] ?? 0
        var dayProfile = profile
        dayProfile.customMaxHr = Int(dayMaxHr)
        let activeCalories = resolveActiveCalories(
            hr: hr,
            profile: dayProfile,
            restingHr: effectiveRhr,
            deviceKcal: max(Double(caloriesMap[d] ?? 0), workoutCalsByDate[d] ?? 0),
            calibratedVo2Max: dayCalibratedVo2,
            sleepIntervals: daySleepIntervals,
            dailySteps: Double(daySteps),
            dayWorkouts: workoutsByDate[d] ?? []
        ).kcal

        allEvalPoints.append(TrendPoint(
            date: d,
            recoveryScore: recovery.score,
            recoveryZone: recovery.zone,
            strainPct: strain.strainPct,
            strainIndex: strain.strainIndex,
            rawTrimp: strain.rawTrimp,
            aerobicMin: strain.zones.zone2 + strain.zones.zone3 + strain.zones.zone4 + strain.zones.zone5,
            sleepScore: sleep.score,
            sleepDurationMin: sleep.durationMin,
            hrvMs: hrvMs,
            restingHrBpm: restingHrBpm,
            spo2Avg: spo2Avg,
            stressAvg: dayStress.avg,
            highStressMin: dayStress.highStressMin,
            steps: daySteps,
            activeCalories: activeCalories
        ))
    }

    let points = Array(allEvalPoints.suffix(clampedDays))
    let periodComparison = computePeriodComparison(input: PeriodComparisonInput(
        targetDate: endDate,
        isTargetToday: endDate == todayInTz,
        dailyPoints: allEvalPoints.map { p in
            ComparisonDailyPoint(
                date: p.date,
                recoveryScore: p.recoveryScore.map { Double($0) },
                hrvMs: p.hrvMs,
                restingHrBpm: p.restingHrBpm.map { Double($0) },
                sleepDurationMin: Double(p.sleepDurationMin),
                spo2Avg: p.spo2Avg,
                steps: Double(p.steps),
                activeCalories: Double(p.activeCalories),
                strainPct: p.strainPct,
                rawTrimp: p.rawTrimp,
                stressAvg: p.stressAvg.map { Double($0) }
            )
        }
    ))

    // Compute 56-day EWMA Training Load Balance ending at endDate.
    var endDatePriorRhrVals: [Double] = []
    for item in dailyRhr where item.date >= fitnessWindowStart && item.date < endDate {
        endDatePriorRhrVals.append(Double(item.value))
    }
    let endDateRhrBaselineMean = meanValidRhr(endDatePriorRhrVals)
    var pointMap: [String: TrendPoint] = [:]
    for p in allEvalPoints { pointMap[p.date] = p }
    let loadEntries: [DailyLoadEntry] = TimeUtil.buildDateList(
        endDate: endDate,
        count: TRAINING_LOAD_EWMA_DAYS
    ).map { d -> DailyLoadEntry in
        let hr = hrByDate[d] ?? []
        let existing = pointMap[d]
        if let existing = existing,
           (existing.restingHrBpm != nil || d == endDate),
           maxHrFor(d) == endDateMaxHr {
            return DailyLoadEntry(
                date: d,
                rawTrimp: existing.rawTrimp,
                strainPct: existing.strainPct,
                aerobicMin: existing.aerobicMin,
                hasHrData: !hr.isEmpty,
                isPartialDay: isPartialDayForHr(
                    date: d,
                    todayInTz: todayInTz,
                    hrSamples: hr,
                    nowHourInTz: nowHourInTz
                )
            )
        }
        if hr.isEmpty {
            return DailyLoadEntry(date: d, rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false)
        }
        let rhr: Double? = rhrLookup[d].map { Double($0) }
            ?? resolveRestingHr(
                date: d,
                explicitRhrMap: rhrMap,
                sessions: sleepByDate[d] ?? [],
                hrSamples: hr
            ).map { Double($0) }
            ?? endDateRhrBaselineMean
        let s = calculateDailyStrain(hr, options: StrainOptions(
            age: Double(profile.age),
            sex: profile.sex,
            customMaxHr: endDateMaxHr,
            restingHr: rhr
        ))
        return DailyLoadEntry(
            date: d,
            rawTrimp: s.rawTrimp,
            strainPct: s.strainPct,
            aerobicMin: s.zones.zone2 + s.zones.zone3 + s.zones.zone4 + s.zones.zone5,
            hasHrData: true,
            isPartialDay: isPartialDayForHr(
                date: d,
                todayInTz: todayInTz,
                hrSamples: hr,
                nowHourInTz: nowHourInTz
            )
        )
    }
    let trainingLoad = calculateTrainingLoad(entries: loadEntries)

    let hrvList = points.compactMap { $0.hrvMs }
    let rhrList = points.compactMap { $0.restingHrBpm }.map { Double($0) }

    // Anchor HRV/RHR baseline summary strictly to the prior 60 days [endDate-60 .. endDate-1].
    var hrvBaselinePrior60d: [Double] = []
    var hrvRecent7d: [Double] = []
    var rhrBaselinePrior60d: [Double] = []
    let recent7dStart = TimeUtil.shiftIsoDate(endDate, -6)
    for item in dailyHrv {
        if item.date >= fitnessWindowStart && item.date < endDate {
            hrvBaselinePrior60d.append(item.value)
        }
        if item.date >= recent7dStart && item.date <= endDate {
            hrvRecent7d.append(item.value)
        }
    }
    for item in dailyRhr where item.date >= fitnessWindowStart && item.date < endDate {
        rhrBaselinePrior60d.append(Double(item.value))
    }
    let effectiveHrvBase = (!hrvBaselinePrior60d.isEmpty ? hrvBaselinePrior60d : hrvList)
        .filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
    let effectiveRhrBase = (!rhrBaselinePrior60d.isEmpty ? rhrBaselinePrior60d : rhrList)
        .filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
    let lnHrvStats = computeStats(effectiveHrvBase.map { log($0) }, minStd: 0.12)
    let rawHrvStats = computeStats(effectiveHrvBase, minStd: 5)
    let rhrStats = computeStats(effectiveRhrBase, minStd: 2.5)
    let hrvBaselineMean: Double? = lnHrvStats.map { round1(exp($0.mean)) }
    let hrvBaselineStd: Double? =
        (rawHrvStats != nil && effectiveHrvBase.count >= 2) ? round1(rawHrvStats?.std ?? 0) : nil
    let rhrBaselineMean: Double? = rhrStats.map { round1($0.mean) }
    let rhrBaselineStd: Double? =
        (rhrStats != nil && effectiveRhrBase.count >= 2) ? round1(rhrStats?.std ?? 0) : nil
    let hrvStatus: HrvStatusResult? =
        (!hrvBaselinePrior60d.isEmpty || !hrvRecent7d.isEmpty)
        ? calculateHrvStatus(recent7dHrvValues: hrvRecent7d, baseline60dHrvValues: hrvBaselinePrior60d)
        : nil

    let calVals = points.map { $0.activeCalories }.filter { $0 > 0 }
    let avgActiveCalories: Int? = !calVals.isEmpty
        ? jsRoundInt(Double(calVals.reduce(0, +)) / Double(calVals.count))
        : nil
    let bmrCalories = calculateBmrKcal(EnergyProfile(profile: profile))

    let stressVals = points.compactMap { $0.stressAvg }
    let avgStress: Int? = !stressVals.isEmpty
        ? jsRoundInt(Double(stressVals.reduce(0, +)) / Double(stressVals.count))
        : nil
    var hasAutonomicStress = false
    var hasDeviceStress = false
    for p in points {
        let src = stressSourceByDate[p.date]
        if src == .autonomic { hasAutonomicStress = true }
        else if src == .device { hasDeviceStress = true }
    }
    let stressSource: StressSource =
        hasAutonomicStress ? .autonomic : (hasDeviceStress ? .device : .none)
    let stressHrvCorrelation = calculateStressHrvCorrelation(points.map { p in
        StressHrvDay(
            date: p.date,
            stressAvg: p.stressAvg.map { Double($0) },
            hrvMs: p.hrvMs
        )
    })

    return TrendsResponse(
        days: clampedDays,
        hrvBaselineMean: hrvBaselineMean,
        hrvBaselineStd: hrvBaselineStd,
        hrvStatus: hrvStatus,
        rhrBaselineMean: rhrBaselineMean,
        rhrBaselineStd: rhrBaselineStd,
        trainingLoad: trainingLoad,
        cardioFitness: cardioFitness,
        cardioFitnessSeries: cardioFitnessSeries,
        avgActiveCalories: avgActiveCalories,
        bmrCalories: bmrCalories,
        avgStress: avgStress,
        stressSource: stressSource,
        stressHrvCorrelation: stressHrvCorrelation,
        periodComparison: periodComparison,
        workouts: enrichedRangeWorkouts,
        points: points
    )
}

/// 从数据读取端口构建趋势响应（`buildTrends`）。
/// `nowSec` 为可选注入（默认当前时间），用于测试固定 `todayInTz` / `nowHourInTz`。
func buildTrends(
    db: PulseDataReader,
    days: Double,
    endDate: String,
    timeZone: String = "Asia/Taipei",
    nowSec: Int? = nil
) -> TrendsResponse {
    let win = planTrendsQueryWindow(days: days, endDate: endDate, timeZone: timeZone, nowSec: nowSec)
    let profile = db.getUserProfile()

    let sleepRows = db.getSleepSessionsByDateRange(win.sleepFetchStart, win.sleepFetchEnd)
    let rhrMap = db.getRestingHrRange(win.fetchStart, endDate)
    var hrByDate = db.getHeartRateByDateRange(win.hrFetchStart, endDate)
    let spo2Map = db.getSpO2ByDateRange(win.evalDates[0], endDate)
    let stressByDate = db.getStressByDateRange(win.evalDates[0], endDate)
    let stepsMap = db.getStepsByDateRange(win.evalDates[0], endDate)
    let hourlyStepsByDate = db.getHourlyStepsByDateRange(win.evalDates[0], endDate)
    let caloriesMap = db.getCaloriesByDateRange(win.evalDates[0], endDate)
    let allWorkouts = dedupeWorkoutRows(db.getWorkoutsByDateRange(win.fetchStart, endDate))

    let sleepByDate = groupSleepRowsByDate(sleepRows)
    let primaryEpisodeByDate = buildPrimaryOvernightMap(sleepByDate: sleepByDate)
    let missingRhrSpans = findMissingRhrDateSpans(
        baselineDates: win.allBaselineDates,
        hrFetchStart: win.hrFetchStart,
        rhrMap: rhrMap,
        sleepByDate: sleepByDate
    )
    mergeMissingHrMaps(&hrByDate, missingRhrSpans.map { span in
        db.getHeartRateByDateRange(span.start, span.end)
    })

    let rawRangeWorkouts = allWorkouts.filter { $0.date >= win.dates[0] && $0.date <= endDate }
    let batchedSpo2 = db.getSpO2SamplesWithTimestampsByDateRange(win.spo2BatchStart, win.spo2BatchEnd)
    let assembled = assembleTrendsSpo2FromBatch(
        batchedSpo2: batchedSpo2,
        evalDates: win.evalDates,
        primaryEpisodeByDate: primaryEpisodeByDate,
        rawRangeWorkouts: rawRangeWorkouts
    )

    return computeTrends(snapshot: TrendsSnapshot(
        clampedDays: win.clampedDays,
        endDate: endDate,
        todayInTz: win.todayInTz,
        nowHourInTz: win.nowHourInTz,
        evalDates: win.evalDates,
        profile: profile,
        sleepByDate: sleepByDate,
        primaryEpisodeByDate: primaryEpisodeByDate,
        rhrMap: rhrMap,
        hrByDate: hrByDate,
        spo2Map: spo2Map,
        overnightSpo2ByDate: assembled.overnightSpo2ByDate,
        stressByDate: stressByDate,
        stepsMap: stepsMap,
        hourlyStepsByDate: hourlyStepsByDate,
        caloriesMap: caloriesMap,
        allWorkouts: allWorkouts,
        rangeWorkouts: assembled.rangeWorkouts
    ))
}

/// 异步版本（`buildTrendsAsync`）：同步读取与计算切到全局并发队列的后台线程执行，不阻塞主线程。
func buildTrendsAsync(
    db: PulseDataReader,
    days: Double,
    endDate: String,
    timeZone: String = "Asia/Taipei",
    nowSec: Int? = nil
) async -> TrendsResponse {
    await runAnalyticsOnBackgroundQueue {
        buildTrends(db: db, days: days, endDate: endDate, timeZone: timeZone, nowSec: nowSec)
    }
}
