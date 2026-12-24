import Foundation

/// 与原项目 `packages/core/src/analytics/dailyOverview.ts` 逐行对应。
///
/// `computeDailyOverview` 是纯函数：输入 `DailySnapshot`，输出 `DailyOverview`。
/// `buildDailyOverview` 负责按查询窗口从 `HealthStore` 取数并组装快照
/// （对应原版的同步 `buildDailyOverview`；原版的 `buildDailyOverviewAsync` 只是
/// Capacitor 异步 SQLite 的镜像，Swift 侧同步读库即可，不需要移植）。

public enum DailyOverviewAnalytics {
    public static func compute(_ snapshot: DailySnapshot) -> DailyOverview {
        let effectiveDate = snapshot.effectiveDate
        let profile = snapshot.profile
        let sleepByDate = snapshot.sleepByDate
        let primaryEpisodeByDate = snapshot.primaryEpisodeByDate
        let rhrMap = snapshot.rhrMap
        let hrByDate = snapshot.hrByDate
        let spo2Map = snapshot.spo2Map
        let allRecentWorkouts = snapshot.allRecentWorkouts
        let yesterday = TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -1)

        // 这个日期上的所有计算共用同一个最大心率：自定义值优先，其次是观测到的训练峰值
        // 超过年龄公式时取观测值，否则用年龄公式（见 `resolveEffectiveMaxHr`）。
        // 趋势页按日期解析同一个值，保证今日与趋势完全一致。
        let effectiveMaxHr = Double(
            StrainAnalytics.resolveEffectiveMaxHrForDate(
                age: profile.age,
                customMaxHr: profile.customMaxHr,
                workouts: maxHrWorkouts(allRecentWorkouts),
                date: effectiveDate
            )
        )
        let hrProfile = profile.withCustomMaxHr(effectiveMaxHr)

        // 滚动 60 天基线窗口（不含目标日本身），与 buildTrends 完全一致。
        let baselineDates = TimeSupport.buildDateList(
            endDate: TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -1),
            count: 60
        )
        let dailyTzOffsets = collectDailyTzOffsets(
            baselineDates + [effectiveDate],
            sleepByDate,
            primaryEpisodeByDate,
            allRecentWorkouts
        )
        let travelStatus = TravelAnalytics.calculateTravelStatus(
            dailyOffsets: dailyTzOffsets,
            effectiveDate: effectiveDate
        )

        var baselineHrvValues: [Double] = []
        var baselineRhrValues: [Double] = []
        var baselineSpo2Values: [Double] = []
        var baselineBreathRates: [Double] = []
        var dailyRhrCache = OrderedMap<Double?>()
        for date in baselineDates {
            let sessions = sleepByDate[date] ?? []
            let primaryEp = primaryEpisodeByDate[date]
            if let hrv = extractHrvFromPrimaryEpisode(primaryEp).avg {
                baselineHrvValues.append(hrv)
            }
            if let breath = extractOvernightBreathRate(primaryEp) {
                baselineBreathRates.append(breath)
            }
            let daySpo2Samples: [Double]
            if let baselineOvernight = snapshot.baselineOvernightSpo2ByDate {
                daySpo2Samples = baselineOvernight[date] ?? []
            } else {
                daySpo2Samples = spo2Map[date] ?? []
            }
            if let daySpo2Med = medianRecoverySpo2(daySpo2Samples) {
                baselineSpo2Values.append(daySpo2Med)
            }
            let rhr = resolveRestingHr(date, rhrMap, sessions, hrByDate[date] ?? [])
            dailyRhrCache[date] = rhr
            if let rhr { baselineRhrValues.append(rhr) }
        }
        let rhrBaselineMean = meanValidRhr(baselineRhrValues)

        // 昨日应变与睡眠缺口，用于动态睡眠需求。
        let ySessions = sleepByDate[yesterday] ?? []
        let yHr = hrByDate[yesterday] ?? []
        // `dailyRhrCache` 在基线循环里必然已写入 yesterday；值为 nil 时重算（输入相同，结果一致）。
        let cachedYesterdayRhr: Double? = dailyRhrCache[yesterday] ?? nil
        let yRhr = cachedYesterdayRhr ?? resolveRestingHr(yesterday, rhrMap, ySessions, yHr)
        let yStrain = StrainAnalytics.calculateDailyStrain(
            samples: yHr,
            options: StrainOptions(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: effectiveMaxHr,
                restingHr: yRhr ?? rhrBaselineMean
            )
        )
        let ySleep = SleepAnalytics.calculateSleepAnalysis(ySessions, baseNeedMin: profile.baseSleepNeedMin)

        // 今日指标（只有昨日确实有隔夜睡眠时才结转睡眠债）。
        let todaySessions = sleepByDate[effectiveDate] ?? []
        let todayHr = hrByDate[effectiveDate] ?? []
        let primaryEpisode = primaryEpisodeByDate[effectiveDate]
        let todayHrv = extractHrvFromPrimaryEpisode(primaryEpisode)
        let todayRhr = resolveRestingHr(effectiveDate, rhrMap, todaySessions, todayHr)
        let effectiveTodayRhr = todayRhr ?? rhrBaselineMean
        var baseTodaySleep = SleepAnalytics.calculateSleepAnalysis(
            todaySessions,
            baseNeedMin: profile.baseSleepNeedMin,
            priorSleepDeficitMin: ySleep.hasOvernight ? Double(ySleep.debtMin) : 0,
            priorStrainPct: Double(yStrain.strainPct)
        )

        // 14 天睡眠规律性（环形入睡/起床标准差 + 社交时差）与 60 天呼吸基线。
        let regularityDates = TimeSupport.buildDateList(endDate: effectiveDate, count: 14)
        var overnightNights: [SleepRegularityNight] = []
        for d in regularityDates {
            if let ep = primaryEpisodeByDate[d] {
                let win = getEpisodeWindow(ep)
                overnightNights.append(
                    SleepRegularityNight(
                        date: d,
                        startTime: Int(win.startTime),
                        endTime: Int(win.endTime),
                        tzOffsetMin: extractEpisodeTzOffsetMin(ep).map { Int($0) }
                    )
                )
            }
        }
        let sleepRegularity = SleepAnalytics.calculateSleepRegularity(
            overnightNights: overnightNights,
            timeZone: snapshot.timeZone
        )
        let breathEval = SleepAnalytics.evaluateBreathStatus(
            baseTodaySleep.breathRate,
            baseTodaySleep.breathQuality,
            baselineBreathRates: baselineBreathRates
        )
        let fallbackSleep = todaySessions.stableSorted { $0.durationMin > $1.durationMin }.first
        let sleepStages = primaryEpisode.map { mergeEpisodeStages($0) } ?? (fallbackSleep?.stages ?? [])
        let sleepWindow: EpisodeWindow? = primaryEpisode.map { getEpisodeWindow($0) }
            ?? fallbackSleep.map { EpisodeWindow(startTime: Double($0.startTime), endTime: Double($0.endTime)) }
        let hrDip: OvernightHrDipResult? = (baseTodaySleep.hasOvernight && sleepWindow != nil)
            ? SleepAnalytics.calculateOvernightHrDip(
                hrSamples: yHr + todayHr,
                sleepStartSec: Int(sleepWindow!.startTime),
                sleepEndSec: Int(sleepWindow!.endTime)
            )
            : nil

        baseTodaySleep.breathRateBaseline = breathEval.breathRateBaseline
        baseTodaySleep.breathStatus = breathEval.breathStatus
        baseTodaySleep.regularity = sleepRegularity
        baseTodaySleep.hrDip = hrDip
        let todaySleep = baseTodaySleep

        // 展示优先用隔夜 SpO2（回退到日间读数），而恢复度的 SpO2 惩罚严格要求
        // >= 3 个隔夜样本（中位数），避免单次噪声或日间读数扣掉 15 分。
        let todaySpo2Vals = spo2Map[effectiveDate] ?? []
        let spo2Avg = !snapshot.overnightSpo2Vals.isEmpty
            ? averageSpo2(snapshot.overnightSpo2Vals)
            : averageSpo2(todaySpo2Vals)
        let recoverySpo2Avg = medianRecoverySpo2(snapshot.overnightSpo2Vals)

        let todayStrain = StrainAnalytics.calculateDailyStrain(
            samples: todayHr,
            options: StrainOptions(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: effectiveMaxHr,
                restingHr: effectiveTodayRhr
            )
        )

        let todayRecovery = RecoveryAnalytics.calculateRecovery(
            RecoveryInput(
                hrvMs: todayHrv.avg,
                restingHrBpm: todayRhr,
                sleepScore: todaySleep.score.map(Double.init),
                spo2Avg: recoverySpo2Avg,
                baselineHrvValues: baselineHrvValues,
                baselineRhrValues: baselineRhrValues,
                jetLagProtection: travelStatus.active
            )
        )

        let healthMonitor = HealthMonitor.calculate(
            HealthMonitorInput(
                hrvMs: todayHrv.avg,
                restingHrBpm: todayRhr,
                overnightSpo2Median: recoverySpo2Avg,
                breathRate: todaySleep.breathRate,
                baselineHrvValues: baselineHrvValues,
                baselineRhrValues: baselineRhrValues,
                baselineSpo2Values: baselineSpo2Values,
                baselineBreathRateValues: baselineBreathRates,
                jetLagProtection: travelStatus.active
            )
        )

        // 56 天 EWMA 回溯，收敛出 7d/28d 训练负荷平衡与恢复度引导的目标应变。
        let loadDates = TimeSupport.buildDateList(endDate: effectiveDate, count: TrainingLoad.ewmaDays)
        let loadEntries: [DailyLoadEntry] = loadDates.map { d in
            if d == effectiveDate {
                return DailyLoadEntry(
                    date: d,
                    rawTrimp: todayStrain.rawTrimp,
                    strainPct: Double(todayStrain.strainPct),
                    aerobicMin: Double(
                        todayStrain.zones.zone2 + todayStrain.zones.zone3
                            + todayStrain.zones.zone4 + todayStrain.zones.zone5
                    ),
                    hasHrData: !todayHr.isEmpty,
                    isPartialDay: isPartialDayForHr(d, snapshot.todayInTz, todayHr, snapshot.nowHourInTz)
                )
            }
            if d == yesterday {
                return DailyLoadEntry(
                    date: d,
                    rawTrimp: yStrain.rawTrimp,
                    strainPct: Double(yStrain.strainPct),
                    aerobicMin: Double(
                        yStrain.zones.zone2 + yStrain.zones.zone3
                            + yStrain.zones.zone4 + yStrain.zones.zone5
                    ),
                    hasHrData: !yHr.isEmpty,
                    isPartialDay: isPartialDayForHr(d, snapshot.todayInTz, yHr, snapshot.nowHourInTz)
                )
            }
            let dayHr = hrByDate[d] ?? []
            if dayHr.isEmpty {
                return DailyLoadEntry(date: d, rawTrimp: 0, strainPct: 0, aerobicMin: 0, hasHrData: false)
            }
            let cachedDayRhr: Double? = dailyRhrCache[d] ?? nil
            let dayRhr = cachedDayRhr ?? resolveRestingHr(d, rhrMap, sleepByDate[d] ?? [], dayHr)
            let dayStrain = StrainAnalytics.calculateDailyStrain(
                samples: dayHr,
                options: StrainOptions(
                    age: profile.age,
                    sex: profile.sex,
                    customMaxHr: effectiveMaxHr,
                    restingHr: dayRhr ?? rhrBaselineMean
                )
            )
            return DailyLoadEntry(
                date: d,
                rawTrimp: dayStrain.rawTrimp,
                strainPct: Double(dayStrain.strainPct),
                aerobicMin: Double(
                    dayStrain.zones.zone2 + dayStrain.zones.zone3
                        + dayStrain.zones.zone4 + dayStrain.zones.zone5
                ),
                hasHrData: true,
                isPartialDay: isPartialDayForHr(d, snapshot.todayInTz, dayHr, snapshot.nowHourInTz)
            )
        }
        let trainingLoad = TrainingLoad.calculate(loadEntries)
        let targetStrain = TrainingLoad.calculateTargetStrain(
            TargetStrainInput(
                recoveryScore: todayRecovery.score.map(Double.init),
                recoveryZone: todayRecovery.zone,
                currentStrainPct: Double(todayStrain.strainPct),
                trainingLoad: trainingLoad,
                healthAlert: healthMonitor.recommendRest
            )
        )

        let scopedRecentWorkouts = scopeWorkoutsWeatherToProfile(allRecentWorkouts, profile)
        let applyHeatAdjustment = resolveActiveWeatherLocationKey(profile) != nil
        let cardioFitness = FitnessAnalytics.calculateCardioFitness(
            CardioFitnessInput(
                age: profile.age,
                sex: profile.sex,
                customMaxHr: effectiveMaxHr,
                weightKg: profile.weightKg,
                restingHrBaseline: todayRecovery.rhrBaseline?.mean ?? todayRhr,
                workouts: scopedRecentWorkouts.map(\.record),
                applyHeatAdjustment: applyHeatAdjustment
            )
        )

        let enrichedTodayWorkouts = attachWorkoutVo2Estimates(
            snapshot.todayWorkouts,
            hrProfile,
            { _ in cardioFitness.restingHrUsed }
        )
        let calibratedVo2: Double? = (cardioFitness.method == .runningCalibrated
            || cardioFitness.method == .walkingCalibrated)
            ? cardioFitness.vo2Max
            : nil
        let workoutKcalFallback = snapshot.todayWorkouts.reduce(0.0) { $0 + ($1.record.calories ?? 0) }
        let todaySleepIntervals = extractSleepIntervalsForDate(effectiveDate, sleepByDate)
        let todaySteps = snapshot.stepsMap[effectiveDate] ?? 0
        let activeCalories = resolveActiveCalories(
            todayHr,
            hrProfile,
            effectiveTodayRhr,
            jsMax(snapshot.caloriesMap[effectiveDate] ?? 0, workoutKcalFallback),
            calibratedVo2,
            todaySleepIntervals,
            todaySteps,
            snapshot.todayWorkouts.map(\.row)
        )
        let bmrCalories = EnergyAnalytics.calculateBmrKcal(profile.energyProfile()).map(Double.init)
        let totalCalories = bmrCalories.map { $0 + activeCalories.kcal }

        let todaySleepEnvelopes = extractSleepEnvelopeIntervalsForDate(effectiveDate, sleepByDate)
        let stressWorkouts = allRecentWorkouts.filter { $0.date == effectiveDate || $0.date == yesterday }
        let resolvedStress = StressAnalytics.resolveDailyStress(
            ResolveDailyStressInput(
                preference: profile.stressSource,
                deviceSamples: snapshot.todayStressSamples,
                sleepIntervals: todaySleepIntervals,
                sleepEnvelopes: todaySleepEnvelopes,
                hrSamples: todayHr,
                baselineRhrBpm: todayRecovery.rhrBaseline?.mean ?? todayRhr,
                age: profile.age,
                customMaxHr: effectiveMaxHr,
                workouts: stressWorkouts.map {
                    WorkoutWindow(startTime: $0.record.startTime, endTime: $0.record.endTime)
                },
                hourlySteps: snapshot.todayHourlySteps.map { HourlyStepsBucket(ts: $0.ts, steps: $0.steps) }
            )
        )

        let sevenDayStart = TimeSupport.shiftIsoDate(effectiveDate, deltaDays: -6)
        let recentWorkouts7d = allRecentWorkouts.filter {
            !jsStringLessThan($0.date, sevenDayStart) && !jsStringLessThan(effectiveDate, $0.date)
        }.count
        let hasRecentHrv = snapshot.sleepRows.contains { $0.avgHrvMs != nil }

        return DailyOverview(
            date: effectiveDate,
            recovery: todayRecovery,
            healthMonitor: healthMonitor,
            travelStatus: travelStatus,
            strain: todayStrain,
            sleep: todaySleep,
            stress: resolvedStress.stress,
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
            activeCalories: activeCalories.kcal,
            caloriesSource: activeCalories.source,
            bmrCalories: bmrCalories,
            totalCalories: totalCalories,
            stepGoal: Double(profile.stepGoal),
            sleepStages: sleepStages,
            sleepWindow: sleepWindow,
            heartRateSeries: downsampleHr(todayHr),
            hourlyStepsSeries: snapshot.todayHourlySteps,
            stressSeries: resolvedStress.series
        )
    }

    /// 按查询窗口从存储层取数并组装快照，再交给 `compute`。
    public static func build(
        _ store: HealthStore,
        targetDate: String,
        timeZone: String,
        nowSec: Int
    ) throws -> DailyOverview {
        let win = planDailyQueryWindow(targetDate, timeZone, nowSec)
        let profile = DashboardProfile(try store.getUserProfile())

        let sleepRows = try store.getSleepSessionsByDateRange(
            startDate: win.sleepFetchStart,
            endDate: win.sleepFetchEnd
        )
        let rhrMap = try store.getRestingHrRange(startDate: win.baselineStart, endDate: win.effectiveDate)
        let hrByDate = try store.getHeartRateByDateRange(startDate: win.loadStart, endDate: win.effectiveDate)
        let spo2Map = try store.getSpO2ByDateRange(startDate: win.effectiveDate, endDate: win.effectiveDate)
        let stressMap = try store.getStressByDateRange(startDate: win.effectiveDate, endDate: win.effectiveDate)
        let stepsMap = try store.getStepsByDateRange(startDate: win.effectiveDate, endDate: win.effectiveDate)
        let hourlyStepsMap = try store.getHourlyStepsByDateRange(
            startDate: win.effectiveDate,
            endDate: win.effectiveDate
        )
        let caloriesMap = try store.getCaloriesByDateRange(
            startDate: win.effectiveDate,
            endDate: win.effectiveDate
        )
        let allRecentWorkouts = dedupeStoredWorkoutRows(
            try store.getWorkoutsByDateRange(startDate: win.baselineStart, endDate: win.effectiveDate)
        )

        let sleepByDate = groupSleepRowsByDate(sleepRows)
        let primaryEpisodeByDate = buildPrimaryOvernightMap(sleepByDate)
        // 存储层返回的是无序字典；这里按键排序转成保序映射。聚合层只按键查找这些映射，
        // 顺序不影响结果，但保序映射能让快照与原版 `Map` 的行为保持一致。
        let rhrOrdered = OrderedMap(rhrMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })
        let spo2Ordered = OrderedMap(spo2Map.map { ($0.key, $0.value.map(Double.init)) }.sorted { $0.0 < $1.0 })
        let stepsOrdered = OrderedMap(stepsMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })
        let caloriesOrdered = OrderedMap(caloriesMap.map { ($0.key, Double($0.value)) }.sorted { $0.0 < $1.0 })

        let missingRhrSpans = findMissingRhrDateSpans(
            win.baselineDates,
            win.loadStart,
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

        let primaryOvernightEp = primaryEpisodeByDate[win.effectiveDate]
        let overnightWindow = primaryOvernightEp.map { getEpisodeWindow($0) }
        let rawTodayWorkouts = allRecentWorkouts.filter { $0.date == win.effectiveDate }

        let batchedSpo2 = try store.getSpO2SamplesWithTimestampsByDateRange(
            startDate: win.spo2BatchStart,
            endDate: win.spo2BatchEnd
        )
        let assembled = assembleDailySpo2FromBatch(
            batchedSpo2,
            overnightWindow,
            win.baselineDates,
            primaryEpisodeByDate,
            rawTodayWorkouts
        )

        // `hasRecentHrv` 严格限定在 [baselineStart, effectiveDate] 内。
        let baselineSleepRows = sleepRows.filter {
            !jsStringLessThan($0.date, win.baselineStart) && !jsStringLessThan(win.effectiveDate, $0.date)
        }

        let snapshot = DailySnapshot(
            effectiveDate: win.effectiveDate,
            timeZone: timeZone,
            todayInTz: win.todayInTz,
            nowHourInTz: win.nowHourInTz,
            profile: profile,
            sleepRows: baselineSleepRows,
            sleepByDate: sleepByDate,
            primaryEpisodeByDate: primaryEpisodeByDate,
            rhrMap: rhrOrdered,
            hrByDate: hrOrdered,
            spo2Map: spo2Ordered,
            overnightSpo2Vals: assembled.overnightSpo2Vals,
            baselineOvernightSpo2ByDate: assembled.baselineOvernightSpo2ByDate,
            todayStressSamples: stressMap[win.effectiveDate] ?? [],
            stepsMap: stepsOrdered,
            todayHourlySteps: (hourlyStepsMap[win.effectiveDate] ?? []).map {
                HourlyStepsPoint(ts: $0.ts, steps: $0.steps)
            },
            caloriesMap: caloriesOrdered,
            allRecentWorkouts: allRecentWorkouts,
            todayWorkouts: assembled.todayWorkouts
        )
        return compute(snapshot)
    }
}
