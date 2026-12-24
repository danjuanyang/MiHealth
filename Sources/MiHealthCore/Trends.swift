import Foundation

/// 与原项目 `packages/core/src/analytics/trends.ts` 逐行对应。
///
/// `computeTrends` 是纯函数：输入 `TrendsSnapshot`，输出 `TrendsResponse`。
/// `build` 负责按查询窗口从 `HealthStore` 取数并组装快照（原版的 `buildTrendsAsync`
/// 只是 Capacitor 异步 SQLite 的镜像，Swift 侧同步读库即可）。

public enum TrendsAnalytics {
    public static func compute(_ snapshot: TrendsSnapshot) -> TrendsResponse {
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

        var workoutCalsByDate = OrderedMap<Double>()
        var workoutsByDate = OrderedMap<[StoredWorkoutRow]>()
        for w in allWorkouts {
            if let cal = w.record.calories, cal > 0 {
                workoutCalsByDate[w.date] = (workoutCalsByDate[w.date] ?? 0) + cal
            }
            if workoutsByDate.has(w.date) {
                workoutsByDate[w.date]?.append(w)
            } else {
                workoutsByDate[w.date] = [w]
            }
        }

        // 每日最大心率（自定义 → 该日期前 60 天观测到的训练峰值 → 年龄公式），
        // 与 `computeDailyOverview(date)` 逐日一致，保证趋势点与今日页同日期数值相同。
        let maxHrWorkoutRows = maxHrWorkouts(allWorkouts)
        var maxHrByDate: [String: Double] = [:]
        func maxHrFor(_ date: String) -> Double {
            if let cached = maxHrByDate[date] { return cached }
            let value = Double(
                StrainAnalytics.resolveEffectiveMaxHrForDate(
                    age: profile.age,
                    customMaxHr: profile.customMaxHr,
                    workouts: maxHrWorkoutRows,
                    date: date
                )
            )
            maxHrByDate[date] = value
            return value
        }
        let endDateMaxHr = maxHrFor(endDate)

        let allDatesInFetch = TimeSupport.buildDateList(endDate: endDate, count: evalDates.count + 60)
        let allDailyTzOffsets = collectDailyTzOffsets(
            allDatesInFetch,
            sleepByDate,
            primaryEpisodeByDate,
            allWorkouts
        )
        var dailyHrv = OrderedMap<Double>()
        var dailyRhr = OrderedMap<Double>()
        for d in allDatesInFetch {
            let sess = sleepByDate[d] ?? []
            if let hrv = extractHrvFromPrimaryEpisode(primaryEpisodeByDate[d]).avg {
                dailyHrv[d] = hrv
            }
            if let rhr = resolveRestingHr(d, rhrMap, sess, hrByDate[d] ?? []) {
                dailyRhr[d] = rhr
            }
        }

        func computeRollingRhrBaseline(_ targetDate: String) -> Double? {
            let winStart = TimeSupport.shiftIsoDate(targetDate, deltaDays: -60)
            var vals: [Double] = []
            for (bd, val) in dailyRhr.pairs
            where !jsStringLessThan(bd, winStart)
                && jsStringLessThan(bd, targetDate)
                && val.isFinite && val >= 30 && val <= 130 {
                vals.append(val)
            }
            if let stats = computeBaselineStats(vals, minStd: 2.5) {
                return jsRound1(stats.mean)
            }
            return dailyRhr[targetDate]
        }

        // 心肺适能用与 `computeDailyOverview` 完全相同的、截至 endDate 的 60 天 RHR 基线，
        // 使 VO2 max 与 fitness age 在 7D / 30D / 60D 之间切换时不会跳变。
        let fitnessWindowStart = TimeSupport.shiftIsoDate(endDate, deltaDays: -60)
        let fitnessRhrBaseline = computeRollingRhrBaseline(endDate)
        let scopedAllWorkouts = scopeWorkoutsWeatherToProfile(allWorkouts, profile)
        let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil

        let cardioFitness = FitnessAnalytics.calculateCardioFitness(
            CardioFitnessInput(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: endDateMaxHr,
                weightKg: profile.weightKg,
                restingHrBaseline: fitnessRhrBaseline,
                workouts: scopedAllWorkouts
                    .filter {
                        !jsStringLessThan($0.date, fitnessWindowStart) && !jsStringLessThan(endDate, $0.date)
                    }
                    .map(\.record),
                applyHeatAdjustment: applyHeatAdjustment
            )
        )
        let rangeStart = TimeSupport.shiftIsoDate(endDate, deltaDays: -(clampedDays - 1))
        let cardioFitnessSeries = FitnessAnalytics.buildCardioFitnessSeries(
            CardioFitnessSeriesInput(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: endDateMaxHr,
                weightKg: profile.weightKg,
                workouts: scopedAllWorkouts,
                resolveRhrForDate: { computeRollingRhrBaseline($0) },
                resolveMaxHrForDate: { maxHrFor($0) },
                rangeStart: rangeStart,
                endDate: endDate,
                preferredMethod: cardioFitness.method,
                applyHeatAdjustment: applyHeatAdjustment
            )
        )
        // 与 `computeDailyOverview(w.date)` 对齐：每条训练用它自己日期的滚动 60 天 RHR 基线。
        let enrichedRangeWorkouts = attachWorkoutVo2Estimates(
            rangeWorkouts,
            profile,
            { computeRollingRhrBaseline($0) },
            { maxHrFor($0) }
        )

        // 与今日页对齐：1 天回溯睡眠债 + 60 天滚动基线 + 隔夜 SpO2，
        // 使每个日期的恢复度、睡眠、应变与活动热量在今日页与趋势页完全一致。
        let prev0 = TimeSupport.shiftIsoDate(evalDates[0], deltaDays: -1)
        let prev0Hr = hrByDate[prev0] ?? []
        let prev0Rhr = dailyRhr[prev0]
            ?? resolveRestingHr(prev0, rhrMap, sleepByDate[prev0] ?? [], prev0Hr)
            ?? computeRollingRhrBaseline(prev0)
        var prevHr = prev0Hr
        var prevStrainRhr = prev0Rhr
        var prevStrain = StrainAnalytics.calculateDailyStrain(
            samples: prev0Hr,
            options: StrainOptions(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: maxHrFor(evalDates[0]),
                restingHr: prev0Rhr
            )
        )
        var prevBaseSleep = SleepAnalytics.calculateSleepAnalysis(
            sleepByDate[prev0] ?? [],
            baseNeedMin: profile.baseSleepNeedMin
        )

        var stressSourceByDate = OrderedMap<StressSource>()
        let allEvalPoints: [TrendPoint] = evalDates.map { d in
            let baselineStart = TimeSupport.shiftIsoDate(d, deltaDays: -60)
            var baseHrv: [Double] = []
            var baseRhr: [Double] = []
            for (bd, val) in dailyHrv.pairs
            where !jsStringLessThan(bd, baselineStart) && jsStringLessThan(bd, d) {
                baseHrv.append(val)
            }
            for (bd, val) in dailyRhr.pairs
            where !jsStringLessThan(bd, baselineStart) && jsStringLessThan(bd, d) {
                baseRhr.append(val)
            }
            let dayRhrBaseline = meanValidRhr(baseRhr)

            let sess = sleepByDate[d] ?? []
            let hr = hrByDate[d] ?? []
            let hrvMs = dailyHrv[d]
            let restingHrBpm = dailyRhr[d]
            let effectiveRhr = restingHrBpm ?? dayRhrBaseline
            let dayMaxHr = maxHrFor(d)
            // 今日页用 d 的最大心率给昨日应变打分；这里在不一致时重算。
            if Double(prevStrain.maxHrUsed) != dayMaxHr {
                prevStrain = StrainAnalytics.calculateDailyStrain(
                    samples: prevHr,
                    options: StrainOptions(
                        age: profile.age,
                        sex: profile.sex,
                        customMaxHr: dayMaxHr,
                        restingHr: prevStrainRhr
                    )
                )
            }
            let sleep = SleepAnalytics.calculateSleepAnalysis(
                sess,
                baseNeedMin: profile.baseSleepNeedMin,
                priorSleepDeficitMin: prevBaseSleep.hasOvernight ? Double(prevBaseSleep.debtMin) : 0,
                priorStrainPct: Double(prevStrain.strainPct)
            )
            let strain = StrainAnalytics.calculateDailyStrain(
                samples: hr,
                options: StrainOptions(
                    age: profile.age,
                    sex: profile.sex,
                    customMaxHr: dayMaxHr,
                    restingHr: effectiveRhr
                )
            )
            let overnightSpo2 = overnightSpo2ByDate[d] ?? []
            let recoverySpo2Avg = medianRecoverySpo2(overnightSpo2)
            let dayTravelStatus = TravelAnalytics.calculateTravelStatus(
                dailyOffsets: allDailyTzOffsets,
                effectiveDate: d
            )
            let recovery = RecoveryAnalytics.calculateRecovery(
                RecoveryInput(
                    hrvMs: hrvMs,
                    restingHrBpm: restingHrBpm,
                    sleepScore: sleep.score.map(Double.init),
                    spo2Avg: recoverySpo2Avg,
                    baselineHrvValues: baseHrv,
                    baselineRhrValues: baseRhr,
                    jetLagProtection: dayTravelStatus.active
                )
            )

            // 逐日滚动标定 VO2 max（w.date ∈ [d-60, d]），让历史活动热量与
            // `computeDailyOverview(d)` 一致，且不会偷看未来的训练。
            var dayCalibratedVo2: Double?
            if !allWorkouts.isEmpty, dayRhrBaseline != nil || restingHrBpm != nil {
                let dayWorkouts = allWorkouts.filter {
                    !jsStringLessThan($0.date, baselineStart) && !jsStringLessThan(d, $0.date)
                }
                if !dayWorkouts.isEmpty {
                    let dayFitness = FitnessAnalytics.calculateCardioFitness(
                        CardioFitnessInput(
                            age: profile.age,
                            sex: profile.sex,
                            customMaxHr: dayMaxHr,
                            weightKg: profile.weightKg,
                            restingHrBaseline: recovery.rhrBaseline?.mean ?? restingHrBpm,
                            workouts: scopedAllWorkouts
                                .filter {
                                    !jsStringLessThan($0.date, baselineStart) && !jsStringLessThan(d, $0.date)
                                }
                                .map(\.record),
                            applyHeatAdjustment: applyHeatAdjustment
                        )
                    )
                    if dayFitness.method == .runningCalibrated || dayFitness.method == .walkingCalibrated {
                        dayCalibratedVo2 = dayFitness.vo2Max
                    }
                }
            }

            let daySleepIntervals = extractSleepIntervalsForDate(d, sleepByDate)
            let daySleepEnvelopes = extractSleepEnvelopeIntervalsForDate(d, sleepByDate)
            let prevDate = TimeSupport.shiftIsoDate(d, deltaDays: -1)
            let dayStressWorkouts = (workoutsByDate[prevDate] ?? []) + (workoutsByDate[d] ?? [])
            let dayStress = StressAnalytics.resolveDailyStress(
                ResolveDailyStressInput(
                    preference: profile.stressSource,
                    deviceSamples: stressByDate[d] ?? [],
                    sleepIntervals: daySleepIntervals,
                    sleepEnvelopes: daySleepEnvelopes,
                    hrSamples: hr,
                    baselineRhrBpm: recovery.rhrBaseline?.mean ?? restingHrBpm,
                    age: profile.age,
                    customMaxHr: dayMaxHr,
                    workouts: dayStressWorkouts.map {
                        WorkoutWindow(startTime: $0.record.startTime, endTime: $0.record.endTime)
                    },
                    hourlySteps: (hourlyStepsByDate?[d] ?? []).map {
                        HourlyStepsBucket(ts: $0.ts, steps: $0.steps)
                    }
                )
            ).stress
            if dayStress.source != .none {
                stressSourceByDate[d] = dayStress.source
            }
            let daySpo2Vals = spo2Map[d] ?? []
            // 优先用隔夜睡眠窗口的 SpO2（与今日页一致），回退到自然日读数。
            let spo2Avg = !overnightSpo2.isEmpty ? averageSpo2(overnightSpo2) : averageSpo2(daySpo2Vals)

            prevStrain = strain
            prevHr = hr
            prevStrainRhr = effectiveRhr
            prevBaseSleep = SleepAnalytics.calculateSleepAnalysis(sess, baseNeedMin: profile.baseSleepNeedMin)

            return TrendPoint(
                date: d,
                recoveryScore: recovery.score.map(Double.init),
                recoveryZone: recovery.zone,
                strainPct: Double(strain.strainPct),
                strainIndex: strain.strainIndex,
                rawTrimp: strain.rawTrimp,
                aerobicMin: Double(
                    strain.zones.zone2 + strain.zones.zone3 + strain.zones.zone4 + strain.zones.zone5
                ),
                sleepScore: sleep.score.map(Double.init),
                sleepDurationMin: Double(sleep.durationMin),
                hrvMs: hrvMs,
                restingHrBpm: restingHrBpm,
                spo2Avg: spo2Avg,
                stressAvg: dayStress.avg.map(Double.init),
                highStressMin: Double(dayStress.highStressMin),
                steps: stepsMap[d] ?? 0,
                activeCalories: resolveActiveCalories(
                    hr,
                    profile.withCustomMaxHr(dayMaxHr),
                    effectiveRhr,
                    jsMax(caloriesMap[d] ?? 0, workoutCalsByDate[d] ?? 0),
                    dayCalibratedVo2,
                    daySleepIntervals,
                    stepsMap[d] ?? 0,
                    workoutsByDate[d] ?? []
                ).kcal
            )
        }

        let points = Array(allEvalPoints.suffix(clampedDays))
        let periodComparison = PeriodComparison.compute(
            PeriodComparisonInput(
                targetDate: endDate,
                isTargetToday: endDate == todayInTz,
                dailyPoints: allEvalPoints.map { p in
                    ComparisonDailyPoint(
                        date: p.date,
                        recoveryScore: p.recoveryScore,
                        hrvMs: p.hrvMs,
                        restingHrBpm: p.restingHrBpm,
                        sleepDurationMin: p.sleepDurationMin,
                        spo2Avg: p.spo2Avg,
                        steps: p.steps,
                        activeCalories: p.activeCalories,
                        strainPct: p.strainPct,
                        rawTrimp: p.rawTrimp,
                        stressAvg: p.stressAvg
                    )
                }
            )
        )

        // 56 天 EWMA 训练负荷平衡，截至 endDate，并使用与 `computeDailyOverview`
        // 完全相同的缺失 RHR 回退（`endDateRhrBaselineMean`，[endDate-60..endDate-1] 的
        // 未加权 60 天均值），保证今日 ↔ 7D ↔ 30D ↔ 60D 的 ACWR 完全一致。
        var endDatePriorRhrVals: [Double] = []
        for (bd, val) in dailyRhr.pairs
        where !jsStringLessThan(bd, fitnessWindowStart) && jsStringLessThan(bd, endDate) {
            endDatePriorRhrVals.append(val)
        }
        let endDateRhrBaselineMean = meanValidRhr(endDatePriorRhrVals)
        var pointMap: [String: TrendPoint] = [:]
        for p in allEvalPoints { pointMap[p.date] = p }

        let loadEntries: [DailyLoadEntry] = TimeSupport
            .buildDateList(endDate: endDate, count: TrainingLoad.ewmaDays)
            .map { d in
                let hr = hrByDate[d] ?? []
                let existing = pointMap[d]
                if let existing,
                   (existing.restingHrBpm != nil || d == endDate),
                   maxHrFor(d) == endDateMaxHr {
                    return DailyLoadEntry(
                        date: d,
                        rawTrimp: existing.rawTrimp,
                        strainPct: existing.strainPct,
                        aerobicMin: existing.aerobicMin,
                        hasHrData: !hr.isEmpty,
                        isPartialDay: isPartialDayForHr(d, todayInTz, hr, nowHourInTz)
                    )
                }
                if hr.isEmpty {
                    return DailyLoadEntry(date: d, rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false)
                }
                let rhr = dailyRhr[d]
                    ?? resolveRestingHr(d, rhrMap, sleepByDate[d] ?? [], hr)
                    ?? endDateRhrBaselineMean
                let s = StrainAnalytics.calculateDailyStrain(
                    samples: hr,
                    options: StrainOptions(
                        age: profile.age,
                        sex: profile.sex,
                        customMaxHr: endDateMaxHr,
                        restingHr: rhr
                    )
                )
                return DailyLoadEntry(
                    date: d,
                    rawTrimp: s.rawTrimp,
                    strainPct: Double(s.strainPct),
                    aerobicMin: Double(s.zones.zone2 + s.zones.zone3 + s.zones.zone4 + s.zones.zone5),
                    hasHrData: true,
                    isPartialDay: isPartialDayForHr(d, todayInTz, hr, nowHourInTz)
                )
            }
        let trainingLoad = TrainingLoad.calculate(loadEntries)

        let hrvList = points.compactMap(\.hrvMs)
        let rhrList = points.compactMap(\.restingHrBpm)

        // HRV/RHR 基线摘要严格锚定到前 60 天 [endDate-60 .. endDate-1]，
        // 使用与 recovery.ts / hrvStatus 完全相同的 MAD-Winsorized computeStats 数学，
        // 使基线与今日页一致，且在 7D / 30D / 60D 之间切换时不跳变。
        var hrvBaselinePrior60d: [Double] = []
        var hrvRecent7d: [Double] = []
        var rhrBaselinePrior60d: [Double] = []
        let recent7dStart = TimeSupport.shiftIsoDate(endDate, deltaDays: -6)
        for (bd, val) in dailyHrv.pairs {
            if !jsStringLessThan(bd, fitnessWindowStart) && jsStringLessThan(bd, endDate) {
                hrvBaselinePrior60d.append(val)
            }
            if !jsStringLessThan(bd, recent7dStart) && !jsStringLessThan(endDate, bd) {
                hrvRecent7d.append(val)
            }
        }
        for (bd, val) in dailyRhr.pairs
        where !jsStringLessThan(bd, fitnessWindowStart) && jsStringLessThan(bd, endDate) {
            rhrBaselinePrior60d.append(val)
        }
        let effectiveHrvBase = (hrvBaselinePrior60d.isEmpty ? hrvList : hrvBaselinePrior60d)
            .filter { $0.isFinite && $0 >= 5 && $0 <= 300 }
        let effectiveRhrBase = (rhrBaselinePrior60d.isEmpty ? rhrList : rhrBaselinePrior60d)
            .filter { $0.isFinite && $0 >= 30 && $0 <= 130 }
        let lnHrvStats = computeBaselineStats(effectiveHrvBase.map { log($0) }, minStd: 0.12)
        let rawHrvStats = computeBaselineStats(effectiveHrvBase, minStd: 5)
        let rhrStats = computeBaselineStats(effectiveRhrBase, minStd: 2.5)
        let hrvBaselineMean = lnHrvStats.map { jsRound1(exp($0.mean)) }
        let hrvBaselineStd = (rawHrvStats != nil && effectiveHrvBase.count >= 2)
            ? rawHrvStats.map { jsRound1($0.std) }
            : nil
        let rhrBaselineMean = rhrStats.map { jsRound1($0.mean) }
        let rhrBaselineStd = (rhrStats != nil && effectiveRhrBase.count >= 2)
            ? rhrStats.map { jsRound1($0.std) }
            : nil
        let hrvStatus: HrvStatusResult? = (!hrvBaselinePrior60d.isEmpty || !hrvRecent7d.isEmpty)
            ? RecoveryAnalytics.calculateHrvStatus(
                recent7dHrvValues: hrvRecent7d,
                baseline60dHrvValues: hrvBaselinePrior60d
            )
            : nil

        let calVals = points.map(\.activeCalories).filter { $0 > 0 }
        let avgActiveCalories = calVals.isEmpty
            ? nil
            : jsRound(calVals.reduce(0.0, +) / Double(calVals.count))
        let bmrCalories = EnergyAnalytics.calculateBmrKcal(profile.energyProfile()).map(Double.init)

        let stressVals = points.compactMap(\.stressAvg)
        let avgStress = stressVals.isEmpty
            ? nil
            : jsRound(stressVals.reduce(0.0, +) / Double(stressVals.count))

        var hasAutonomicStress = false
        var hasDeviceStress = false
        for p in points {
            let src = stressSourceByDate[p.date]
            if src == .autonomic { hasAutonomicStress = true }
            else if src == .device { hasDeviceStress = true }
        }
        let stressSource: StressSource = hasAutonomicStress
            ? .autonomic
            : (hasDeviceStress ? .device : .none)

        let stressHrvCorrelation = StressAnalytics.calculateStressHrvCorrelation(
            days: points.map { StressHrvDay(date: $0.date, stressAvg: $0.stressAvg, hrvMs: $0.hrvMs) }
        )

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

    /// 按查询窗口从存储层取数并组装快照，再交给 `compute`。
    public static func build(
        _ store: HealthStore,
        days: Double,
        endDate: String,
        timeZone: String,
        nowSec: Int
    ) throws -> TrendsResponse {
        let win = planTrendsQueryWindow(days, endDate, timeZone, nowSec)
        let profile = DashboardProfile(try store.getUserProfile())

        let sleepRows = try store.getSleepSessionsByDateRange(
            startDate: win.sleepFetchStart,
            endDate: win.sleepFetchEnd
        )
        let rhrMap = try store.getRestingHrRange(startDate: win.fetchStart, endDate: endDate)
        let hrByDate = try store.getHeartRateByDateRange(startDate: win.hrFetchStart, endDate: endDate)
        let spo2Map = try store.getSpO2ByDateRange(startDate: win.evalDates[0], endDate: endDate)
        let stressMap = try store.getStressByDateRange(startDate: win.evalDates[0], endDate: endDate)
        let stepsMap = try store.getStepsByDateRange(startDate: win.evalDates[0], endDate: endDate)
        let hourlyStepsMap = try store.getHourlyStepsByDateRange(
            startDate: win.evalDates[0],
            endDate: endDate
        )
        let caloriesMap = try store.getCaloriesByDateRange(startDate: win.evalDates[0], endDate: endDate)
        let allWorkouts = dedupeStoredWorkoutRows(
            try store.getWorkoutsByDateRange(startDate: win.fetchStart, endDate: endDate)
        )

        let sleepByDate = groupSleepRowsByDate(sleepRows)
        let primaryEpisodeByDate = buildPrimaryOvernightMap(sleepByDate)
        let rhrOrdered = OrderedMap(rhrMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })
        let spo2Ordered = OrderedMap(spo2Map.map { ($0.key, $0.value.map(Double.init)) }.sorted { $0.0 < $1.0 })
        let stepsOrdered = OrderedMap(stepsMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })
        let caloriesOrdered = OrderedMap(caloriesMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })
        let stressOrdered = OrderedMap(stressMap.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 })
        let hourlyStepsOrdered = OrderedMap(
            hourlyStepsMap.map { entry in
                (entry.key, entry.value.map { HourlyStepsPoint(ts: $0.ts, steps: $0.steps) })
            }.sorted { $0.0 < $1.0 }
        )

        let missingRhrSpans = findMissingRhrDateSpans(
            win.allBaselineDates,
            win.hrFetchStart,
            rhrOrdered,
            sleepByDate
        )
        var extraMaps: [OrderedMap<[HeartRateSample]>] = []
        for (spanStart, spanEnd) in missingRhrSpans {
            let extra = try store.getHeartRateByDateRange(startDate: spanStart, endDate: spanEnd)
            extraMaps.append(OrderedMap(extra.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }))
        }
        var hrOrdered = OrderedMap(hrByDate.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 })
        mergeMissingHrMaps(&hrOrdered, extraMaps)

        let rawRangeWorkouts = allWorkouts.filter {
            !jsStringLessThan($0.date, win.dates[0]) && !jsStringLessThan(endDate, $0.date)
        }
        let batchedSpo2 = try store.getSpO2SamplesWithTimestampsByDateRange(
            startDate: win.spo2BatchStart,
            endDate: win.spo2BatchEnd
        )
        let assembled = assembleTrendsSpo2FromBatch(
            batchedSpo2,
            win.evalDates,
            primaryEpisodeByDate,
            rawRangeWorkouts
        )

        let snapshot = TrendsSnapshot(
            clampedDays: win.clampedDays,
            endDate: endDate,
            todayInTz: win.todayInTz,
            nowHourInTz: win.nowHourInTz,
            evalDates: win.evalDates,
            profile: profile,
            sleepByDate: sleepByDate,
            primaryEpisodeByDate: primaryEpisodeByDate,
            rhrMap: rhrOrdered,
            hrByDate: hrOrdered,
            spo2Map: spo2Ordered,
            overnightSpo2ByDate: assembled.overnightSpo2ByDate,
            stressByDate: stressOrdered,
            stepsMap: stepsOrdered,
            hourlyStepsByDate: hourlyStepsOrdered,
            caloriesMap: caloriesOrdered,
            allWorkouts: allWorkouts,
            rangeWorkouts: assembled.rangeWorkouts
        )
        return compute(snapshot)
    }
}
