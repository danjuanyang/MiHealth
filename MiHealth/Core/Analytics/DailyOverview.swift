import Foundation

/// 每日总览统计内核，逐行移植参考 `packages/core/src/analytics/dailyOverview.ts`。
///
/// `computeDailyOverview(snapshot:)` 为纯函数（所有时间相关输入由快照携带，可确定性对拍）；
/// `buildDailyOverview(db:targetDate:timeZone:)` 从 `PulseDataReader` 读取并组装快照。

/// 纯函数计算每日总览（`computeDailyOverview`）。
func computeDailyOverview(snapshot: DailySnapshot) -> DailyOverview {
    let effectiveDate = snapshot.effectiveDate
    let timeZone = snapshot.timeZone
    let todayInTz = snapshot.todayInTz
    let nowHourInTz = snapshot.nowHourInTz
    let profile = snapshot.profile
    let sleepRows = snapshot.sleepRows
    let sleepByDate = snapshot.sleepByDate
    let primaryEpisodeByDate = snapshot.primaryEpisodeByDate
    let rhrMap = snapshot.rhrMap
    let hrByDate = snapshot.hrByDate
    let spo2Map = snapshot.spo2Map
    let overnightSpo2Vals = snapshot.overnightSpo2Vals
    let baselineOvernightSpo2ByDate = snapshot.baselineOvernightSpo2ByDate
    let todayStressSamples = snapshot.todayStressSamples
    let stepsMap = snapshot.stepsMap
    let todayHourlySteps = snapshot.todayHourlySteps
    let caloriesMap = snapshot.caloriesMap
    let allRecentWorkouts = snapshot.allRecentWorkouts
    let todayWorkouts = snapshot.todayWorkouts
    let yesterday = TimeUtil.shiftIsoDate(effectiveDate, -1)

    // One max HR for every calculation on this date: custom, else observed workout max, else age formula.
    let effectiveMaxHr = resolveEffectiveMaxHrForDate(
        age: Double(profile.age),
        customMaxHr: profile.customMaxHr.map { Double($0) },
        workouts: allRecentWorkouts,
        date: effectiveDate
    )
    var hrProfile = profile
    hrProfile.customMaxHr = Int(effectiveMaxHr)

    // Rolling 60-day baseline windows (excluding targetDate itself).
    let baselineDates = TimeUtil.buildDateList(
        endDate: TimeUtil.shiftIsoDate(effectiveDate, -1),
        count: 60
    )
    let dailyTzOffsets = collectDailyTzOffsets(
        dates: baselineDates + [effectiveDate],
        sleepByDate: sleepByDate,
        primaryEpisodeByDate: primaryEpisodeByDate,
        workouts: allRecentWorkouts
    )
    let travelStatus = calculateTravelStatus(dailyOffsets: dailyTzOffsets, effectiveDate: effectiveDate)
    var baselineHrvValues: [Double] = []
    var baselineRhrValues: [Double] = []
    var baselineSpo2Values: [Double] = []
    var baselineBreathRates: [Double] = []
    var dailyRhrCache: [String: Int] = [:]
    for date in baselineDates {
        let sessions = sleepByDate[date] ?? []
        let primaryEp = primaryEpisodeByDate[date]
        let hrv = extractHrvFromPrimaryEpisode(primaryEp).avg
        if let hrv = hrv { baselineHrvValues.append(hrv) }
        let breath = extractOvernightBreathRate(primaryEp)
        if let breath = breath { baselineBreathRates.append(breath) }
        let daySpo2Samples: [Int]
        if let byDate = baselineOvernightSpo2ByDate {
            daySpo2Samples = byDate[date] ?? []
        } else {
            daySpo2Samples = spo2Map[date] ?? []
        }
        let daySpo2Med = medianRecoverySpo2(daySpo2Samples)
        if let med = daySpo2Med { baselineSpo2Values.append(med) }
        let rhr = resolveRestingHr(
            date: date,
            explicitRhrMap: rhrMap,
            sessions: sessions,
            hrSamples: hrByDate[date] ?? []
        )
        if let rhr = rhr {
            dailyRhrCache[date] = rhr
            baselineRhrValues.append(Double(rhr))
        }
    }
    let rhrBaselineMean = meanValidRhr(baselineRhrValues)

    // Yesterday strain & sleep deficit for dynamic Sleep Need
    let ySessions = sleepByDate[yesterday] ?? []
    let yHr = hrByDate[yesterday] ?? []
    let yRhr: Int? = dailyRhrCache[yesterday] ?? resolveRestingHr(
        date: yesterday,
        explicitRhrMap: rhrMap,
        sessions: ySessions,
        hrSamples: yHr
    )
    let yStrain = calculateDailyStrain(yHr, options: StrainOptions(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: effectiveMaxHr,
        restingHr: yRhr.map { Double($0) } ?? rhrBaselineMean
    ))
    // Local alias kept for readability in the load-entry loop below.
    let yStrainFinal = yStrain
    let ySleep = calculateSleepAnalysis(sessions: ySessions, baseNeedMin: profile.baseSleepNeedMin)

    // Today metrics
    let todaySessions = sleepByDate[effectiveDate] ?? []
    let todayHr = hrByDate[effectiveDate] ?? []
    let primaryEpisode = primaryEpisodeByDate[effectiveDate]
    let todayHrv = extractHrvFromPrimaryEpisode(primaryEpisode)
    let todayRhr = resolveRestingHr(
        date: effectiveDate,
        explicitRhrMap: rhrMap,
        sessions: todaySessions,
        hrSamples: todayHr
    )
    let effectiveTodayRhr: Double? = todayRhr.map { Double($0) } ?? rhrBaselineMean
    let baseTodaySleep = calculateSleepAnalysis(
        sessions: todaySessions,
        baseNeedMin: profile.baseSleepNeedMin,
        priorSleepDeficitMin: ySleep.hasOvernight ? Double(ySleep.debtMin) : 0,
        priorStrainPct: yStrainFinal.strainPct
    )

    // 14-day Sleep Regularity & 60-day respiratory baseline
    let regularityDates = TimeUtil.buildDateList(endDate: effectiveDate, count: 14)
    var overnightNights: [OvernightNight] = []
    for d in regularityDates {
        if let ep = primaryEpisodeByDate[d] {
            let win = getEpisodeWindow(ep)
            overnightNights.append(OvernightNight(
                date: d,
                startTime: win.startTime,
                endTime: win.endTime,
                tzOffsetMin: extractEpisodeTzOffsetMin(ep)
            ))
        }
    }
    let sleepRegularity = calculateSleepRegularity(
        overnightNights: overnightNights,
        timeZone: timeZone
    )
    let breathEval = evaluateBreathStatus(
        breathRate: baseTodaySleep.breathRate,
        breathQuality: baseTodaySleep.breathQuality,
        baselineBreathRates: baselineBreathRates
    )
    let fallbackSleep = todaySessions.enumerated().sorted { a, b in
        a.element.session.durationMin != b.element.session.durationMin
            ? a.element.session.durationMin > b.element.session.durationMin
            : a.offset < b.offset
    }.first?.element
    let sleepStages = primaryEpisode.map { mergeEpisodeStages($0) }
        ?? fallbackSleep?.session.stages ?? []
    let sleepWindow: EpisodeWindow?
    if let primaryEpisode = primaryEpisode {
        sleepWindow = getEpisodeWindow(primaryEpisode)
    } else if let fallbackSleep = fallbackSleep {
        sleepWindow = EpisodeWindow(
            startTime: fallbackSleep.session.startTime,
            endTime: fallbackSleep.session.endTime
        )
    } else {
        sleepWindow = nil
    }
    let hrDip: OvernightHrDipResult?
    if baseTodaySleep.hasOvernight, let win = sleepWindow {
        hrDip = calculateOvernightHrDip(
            hrSamples: yHr + todayHr,
            sleepStartSec: win.startTime,
            sleepEndSec: win.endTime
        )
    } else {
        hrDip = nil
    }
    var todaySleep = baseTodaySleep
    todaySleep.breathRateBaseline = breathEval.breathRateBaseline
    todaySleep.breathStatus = breathEval.breathStatus
    todaySleep.regularity = sleepRegularity
    todaySleep.hrDip = hrDip

    // Display prefers overnight SpO2 (daytime fallback), while Recovery SpO2 penalty requires >= 3 overnight samples.
    let todaySpo2Vals = spo2Map[effectiveDate] ?? []
    let spo2Avg = !overnightSpo2Vals.isEmpty
        ? averageSpo2(overnightSpo2Vals)
        : averageSpo2(todaySpo2Vals)
    let recoverySpo2Avg = medianRecoverySpo2(overnightSpo2Vals)

    let todayStrain = calculateDailyStrain(todayHr, options: StrainOptions(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: effectiveMaxHr,
        restingHr: effectiveTodayRhr
    ))

    let todayRecovery = calculateRecovery(RecoveryInput(
        hrvMs: todayHrv.avg,
        restingHrBpm: todayRhr.map { Double($0) },
        sleepScore: todaySleep.score.map { Double($0) },
        spo2Avg: recoverySpo2Avg,
        baselineHrvValues: baselineHrvValues,
        baselineRhrValues: baselineRhrValues,
        jetLagProtection: travelStatus.active
    ))

    let healthMonitor = calculateHealthMonitor(HealthMonitorInput(
        hrvMs: todayHrv.avg,
        restingHrBpm: todayRhr.map { Double($0) },
        overnightSpo2Median: recoverySpo2Avg,
        breathRate: todaySleep.breathRate,
        baselineHrvValues: baselineHrvValues,
        baselineRhrValues: baselineRhrValues,
        baselineSpo2Values: baselineSpo2Values,
        baselineBreathRateValues: baselineBreathRates,
        jetLagProtection: travelStatus.active
    ))

    // 56-day EWMA lookback for converged 7d/28d Training Load Balance & Recovery-guided Target Strain
    let loadDates = TimeUtil.buildDateList(endDate: effectiveDate, count: TRAINING_LOAD_EWMA_DAYS)
    let loadEntries: [DailyLoadEntry] = loadDates.map { d -> DailyLoadEntry in
        if d == effectiveDate {
            return DailyLoadEntry(
                date: d,
                rawTrimp: todayStrain.rawTrimp,
                strainPct: todayStrain.strainPct,
                aerobicMin: todayStrain.zones.zone2 + todayStrain.zones.zone3 + todayStrain.zones.zone4 + todayStrain.zones.zone5,
                hasHrData: !todayHr.isEmpty,
                isPartialDay: isPartialDayForHr(
                    date: d,
                    todayInTz: todayInTz,
                    hrSamples: todayHr,
                    nowHourInTz: nowHourInTz
                )
            )
        }
        if d == yesterday {
            return DailyLoadEntry(
                date: d,
                rawTrimp: yStrainFinal.rawTrimp,
                strainPct: yStrainFinal.strainPct,
                aerobicMin: yStrainFinal.zones.zone2 + yStrainFinal.zones.zone3 + yStrainFinal.zones.zone4 + yStrainFinal.zones.zone5,
                hasHrData: !yHr.isEmpty,
                isPartialDay: isPartialDayForHr(
                    date: d,
                    todayInTz: todayInTz,
                    hrSamples: yHr,
                    nowHourInTz: nowHourInTz
                )
            )
        }
        let dayHr = hrByDate[d] ?? []
        if dayHr.isEmpty {
            return DailyLoadEntry(date: d, rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false)
        }
        let dayRhr: Int? = dailyRhrCache[d] ?? resolveRestingHr(
            date: d,
            explicitRhrMap: rhrMap,
            sessions: sleepByDate[d] ?? [],
            hrSamples: dayHr
        )
        let dayStrain = calculateDailyStrain(dayHr, options: StrainOptions(
            age: Double(profile.age),
            sex: profile.sex,
            customMaxHr: effectiveMaxHr,
            restingHr: dayRhr.map { Double($0) } ?? rhrBaselineMean
        ))
        return DailyLoadEntry(
            date: d,
            rawTrimp: dayStrain.rawTrimp,
            strainPct: dayStrain.strainPct,
            aerobicMin: dayStrain.zones.zone2 + dayStrain.zones.zone3 + dayStrain.zones.zone4 + dayStrain.zones.zone5,
            hasHrData: true,
            isPartialDay: isPartialDayForHr(
                date: d,
                todayInTz: todayInTz,
                hrSamples: dayHr,
                nowHourInTz: nowHourInTz
            )
        )
    }
    let trainingLoad = calculateTrainingLoad(entries: loadEntries)
    let targetStrain = calculateTargetStrain(
        recoveryScore: todayRecovery.score.map { Double($0) },
        recoveryZone: todayRecovery.zone,
        currentStrainPct: todayStrain.strainPct,
        trainingLoad: trainingLoad,
        healthAlert: healthMonitor.recommendRest
    )

    let scopedRecentWorkouts = scopeWorkoutsWeatherToProfile(allRecentWorkouts, profile: profile)
    let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil
    let cardioFitness = calculateCardioFitness(CardioFitnessInput(
        age: Double(profile.age),
        sex: profile.sex,
        customMaxHr: effectiveMaxHr,
        weightKg: profile.weightKg,
        restingHrBaseline: todayRecovery.rhrBaseline?.mean ?? todayRhr.map { Double($0) },
        workouts: scopedRecentWorkouts,
        applyHeatAdjustment: applyHeatAdjustment
    ))

    let enrichedTodayWorkouts = attachWorkoutVo2Estimates(
        todayWorkouts,
        profile: hrProfile,
        resolveRhrForDate: { _ in cardioFitness.restingHrUsed }
    )
    let calibratedVo2: Double? =
        (cardioFitness.method == .runningCalibrated || cardioFitness.method == .walkingCalibrated)
        ? cardioFitness.vo2Max
        : nil
    let workoutKcalFallback = todayWorkouts.reduce(0.0) { $0 + ($1.workout.calories ?? 0) }
    let todaySleepIntervals = extractSleepIntervalsForDate(date: effectiveDate, sleepByDate: sleepByDate)
    let todaySteps = stepsMap[effectiveDate] ?? 0
    let active = resolveActiveCalories(
        hr: todayHr,
        profile: hrProfile,
        restingHr: effectiveTodayRhr,
        deviceKcal: max(Double(caloriesMap[effectiveDate] ?? 0), workoutKcalFallback),
        calibratedVo2Max: calibratedVo2,
        sleepIntervals: todaySleepIntervals,
        dailySteps: Double(todaySteps),
        dayWorkouts: todayWorkouts.map { $0.asRow }
    )
    let bmrCalories = calculateBmrKcal(EnergyProfile(profile: profile))
    let totalCalories: Double? = bmrCalories.map { $0 + Double(active.kcal) }

    let todaySleepEnvelopes = extractSleepEnvelopeIntervalsForDate(date: effectiveDate, sleepByDate: sleepByDate)
    let stressWorkouts = allRecentWorkouts.filter { $0.date == effectiveDate || $0.date == yesterday }
    let stressResult = resolveDailyStress(input: ResolveDailyStressInput(
        preference: StressSource(rawValue: profile.stressSource) ?? .device,
        deviceSamples: todayStressSamples,
        sleepIntervals: todaySleepIntervals,
        sleepEnvelopes: todaySleepEnvelopes,
        hrSamples: todayHr,
        baselineRhrBpm: todayRecovery.rhrBaseline?.mean ?? todayRhr.map { Double($0) },
        age: Double(profile.age),
        customMaxHr: effectiveMaxHr,
        workouts: stressWorkouts.map {
            StressWorkoutSpan(startTime: Double($0.workout.startTime), endTime: Double($0.workout.endTime))
        },
        hourlySteps: todayHourlySteps
    ))

    let sevenDayStart = TimeUtil.shiftIsoDate(effectiveDate, -6)
    let recentWorkouts7d = allRecentWorkouts.filter { $0.date >= sevenDayStart && $0.date <= effectiveDate }.count
    let hasRecentHrv = sleepRows.contains { $0.session.avgHrvMs != nil }

    return DailyOverview(
        date: effectiveDate,
        recovery: todayRecovery,
        healthMonitor: healthMonitor,
        travelStatus: travelStatus,
        strain: todayStrain,
        sleep: todaySleep,
        stress: stressResult.stress,
        targetStrain: targetStrain,
        trainingLoad: trainingLoad,
        cardioFitness: cardioFitness,
        workouts: enrichedTodayWorkouts,
        hasRecentWorkouts: !allRecentWorkouts.isEmpty,
        recentWorkouts7d: recentWorkouts7d,
        hasRecentHrv: hasRecentHrv,
        hrvMs: todayHrv.avg,
        hrvRange: todayHrv.range,
        restingHrBpm: todayRhr,
        spo2Avg: spo2Avg,
        steps: todaySteps,
        activeCalories: active.kcal,
        caloriesSource: active.source,
        bmrCalories: bmrCalories,
        totalCalories: totalCalories,
        stepGoal: profile.stepGoal,
        sleepStages: sleepStages,
        sleepWindow: sleepWindow,
        heartRateSeries: downsampleHr(todayHr),
        hourlyStepsSeries: todayHourlySteps,
        stressSeries: stressResult.series
    )
}

/// 从数据读取端口构建每日总览（`buildDailyOverview`）。
/// `nowSec` 为可选注入（默认当前时间），用于测试固定 `todayInTz` / `nowHourInTz`。
func buildDailyOverview(
    db: PulseDataReader,
    targetDate: String,
    timeZone: String,
    nowSec: Int? = nil
) -> DailyOverview {
    let win = planDailyQueryWindow(targetDate: targetDate, timeZone: timeZone, nowSec: nowSec)
    let profile = db.getUserProfile()

    let sleepRows = db.getSleepSessionsByDateRange(win.sleepFetchStart, win.sleepFetchEnd)
    let rhrMap = db.getRestingHrRange(win.baselineStart, win.effectiveDate)
    var hrByDate = db.getHeartRateByDateRange(win.loadStart, win.effectiveDate)
    let spo2Map = db.getSpO2ByDateRange(win.effectiveDate, win.effectiveDate)
    let stressMap = db.getStressByDateRange(win.effectiveDate, win.effectiveDate)
    let stepsMap = db.getStepsByDateRange(win.effectiveDate, win.effectiveDate)
    let hourlyStepsMap = db.getHourlyStepsByDateRange(win.effectiveDate, win.effectiveDate)
    let caloriesMap = db.getCaloriesByDateRange(win.effectiveDate, win.effectiveDate)
    let allRecentWorkouts = dedupeWorkoutRows(
        db.getWorkoutsByDateRange(win.baselineStart, win.effectiveDate)
    )

    let sleepByDate = groupSleepRowsByDate(sleepRows)
    let primaryEpisodeByDate = buildPrimaryOvernightMap(sleepByDate: sleepByDate)
    let missingRhrSpans = findMissingRhrDateSpans(
        baselineDates: win.baselineDates,
        hrFetchStart: win.loadStart,
        rhrMap: rhrMap,
        sleepByDate: sleepByDate
    )
    mergeMissingHrMaps(&hrByDate, missingRhrSpans.map { span in
        db.getHeartRateByDateRange(span.start, span.end)
    })

    let primaryOvernightEp = primaryEpisodeByDate[win.effectiveDate]
    let overnightWindow: EpisodeWindow? = primaryOvernightEp.map { getEpisodeWindow($0) }
    let rawTodayWorkouts = allRecentWorkouts.filter { $0.date == win.effectiveDate }

    let batchedSpo2 = db.getSpO2SamplesWithTimestampsByDateRange(win.spo2BatchStart, win.spo2BatchEnd)
    let assembled = assembleDailySpo2FromBatch(
        batchedSpo2: batchedSpo2,
        overnightWindow: overnightWindow.map { win in (startTime: win.startTime, endTime: win.endTime) },
        baselineDates: win.baselineDates,
        primaryEpisodeByDate: primaryEpisodeByDate,
        rawTodayWorkouts: rawTodayWorkouts
    )
    let overnightSpo2Vals = assembled.overnightSpo2Vals
    let baselineOvernightSpo2ByDate: [String: [Int]]? = assembled.baselineOvernightSpo2ByDate
    let todayWorkouts = assembled.todayWorkouts

    // Scope sleepRows for hasRecentHrv strictly to [baselineStart, effectiveDate]
    let baselineSleepRows = sleepRows.filter { $0.date >= win.baselineStart && $0.date <= win.effectiveDate }

    return computeDailyOverview(snapshot: DailySnapshot(
        effectiveDate: win.effectiveDate,
        timeZone: timeZone,
        todayInTz: win.todayInTz,
        nowHourInTz: win.nowHourInTz,
        profile: profile,
        sleepRows: baselineSleepRows,
        sleepByDate: sleepByDate,
        primaryEpisodeByDate: primaryEpisodeByDate,
        rhrMap: rhrMap,
        hrByDate: hrByDate,
        spo2Map: spo2Map,
        overnightSpo2Vals: overnightSpo2Vals,
        baselineOvernightSpo2ByDate: baselineOvernightSpo2ByDate,
        todayStressSamples: stressMap[win.effectiveDate] ?? [],
        stepsMap: stepsMap,
        todayHourlySteps: hourlyStepsMap[win.effectiveDate] ?? [],
        caloriesMap: caloriesMap,
        allRecentWorkouts: allRecentWorkouts,
        todayWorkouts: todayWorkouts
    ))
}

/// 在全局并发队列（userInitiated）执行同步工作并桥接为 async，避免阻塞主线程。
/// `buildDailyOverviewAsync` / `buildTrendsAsync` 共用；`work` 只应访问线程安全的读取端口（GRDB
/// `DatabaseQueue` 读取线程安全）或纯计算，不得触碰 `@MainActor` 状态。
func runAnalyticsOnBackgroundQueue<T>(_ work: @escaping () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: work())
        }
    }
}

/// 异步版本（`buildDailyOverviewAsync`）：同步读取与计算切到全局并发队列的后台线程执行，不阻塞主线程。
func buildDailyOverviewAsync(
    db: PulseDataReader,
    targetDate: String,
    timeZone: String,
    nowSec: Int? = nil
) async -> DailyOverview {
    await runAnalyticsOnBackgroundQueue {
        buildDailyOverview(db: db, targetDate: targetDate, timeZone: timeZone, nowSec: nowSec)
    }
}
