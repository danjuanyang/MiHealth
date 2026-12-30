import Foundation
import Combine
import HealthKit
import XCTest
@testable import MiHealth

/// 任务 16：TrendsViewModel 与 ActivityViewModel 的天数切换、加载、筛选与格式化测试。
@MainActor
final class TrendsAndActivityViewModelTests: XCTestCase {
    private let tz = "Asia/Taipei"
    /// 2026-06-15 10:30:00 UTC = 2026-06-15 18:30 Asia/Taipei
    private let fixedNow = 1_781_519_400
    private let today = "2026-06-15"

    // MARK: - 测试底座

    private func makeDefaults() -> UserDefaults {
        let name = "TrendsAndActivityViewModelTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private nonisolated static func makeTransport() -> MiDataMockTransport {
        MiDataMockTransport { _ in
            MiHttpResponse(status: 200, ok: true, headers: [:], setCookies: [], text: "{}", bytes: nil)
        }
    }

    /// 内存库 + mock 调度器 / 通知 / HealthKit 的隔离容器（不触碰真实系统服务）。
    private func makeContainer() throws -> AppContainer {
        let db = try HealthDatabase(path: ":memory:")
        let defaults = makeDefaults()
        return AppContainer(
            database: db,
            credentials: InMemoryCredentialStore(),
            transport: Self.makeTransport(),
            notifications: NotificationService(client: MockNotificationCenterClient(), defaults: defaults),
            healthKit: HealthKitService(client: MockHealthKitClient(), defaults: defaults),
            backgroundSyncScheduler: MockBGTaskScheduler(),
            timeZone: { "Asia/Taipei" }
        )
    }

    private func makeTrendsViewModel() -> TrendsViewModel {
        let fixed = fixedNow
        let fixedTz = tz
        return TrendsViewModel(now: { fixed }, timeZone: fixedTz)
    }

    private func makeActivityViewModel() -> ActivityViewModel {
        let fixed = fixedNow
        let fixedTz = tz
        return ActivityViewModel(now: { fixed }, timeZone: fixedTz)
    }

    /// 将 `YYYY-MM-DD` 的本地（UTC+8）正午转为 epoch 秒。
    private func localNoonTs(_ date: String) -> Int {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.hour = 12
        let utcNoon = Int(cal.date(from: comps)?.timeIntervalSince1970 ?? 0)
        // 本地正午（UTC+8 12:00）= UTC 04:00
        return utcNoon - 8 * 3600
    }

    /// 写入某天步数。
    private func writeSteps(_ container: AppContainer, date: String, steps: Int) throws {
        let batch = ParsedSyncBatch(
            heartRate: [],
            restingHr: [],
            sleep: [],
            spo2: [],
            steps: [StepsRecord(timestamp: localNoonTs(date), steps: steps, tzOffsetMin: 480)],
            calories: [],
            workouts: []
        )
        _ = try container.store.upsertBatch(batch, timeZone: tz)
    }

    /// 构造一条带分类的运动记录。
    private func makeWorkout(
        localDate: String,
        hour: Int = 8,
        sportKey: String,
        category: String,
        durationSec: Int = 1800,
        distanceM: Double? = 5000,
        avgHr: Int? = 150
    ) -> WorkoutRecord {
        let base = localNoonTs(localDate) // 本地 12:00
        let start = base + (hour - 12) * 3600
        let end = start + durationSec
        return WorkoutRecord(
            startTime: start,
            endTime: end,
            sportKey: sportKey,
            category: category,
            sportType: nil,
            durationSec: durationSec,
            distanceM: distanceM,
            calories: 320,
            avgHr: avgHr,
            maxHr: 178,
            minHr: 92,
            avgPaceSecPerKm: 330,
            maxSpeedKmh: 14.2,
            steps: 5200,
            avgCadence: 170,
            zonesSec: WorkoutHrZonesSec(warmup: 180, fatBurn: 420, aerobic: 900, anaerobic: 240, extreme: 60),
            elevationGainM: 42,
            elevationLossM: 40,
            aerobicEffect: 3.6,
            anaerobicEffect: 1.2,
            recoveryTimeHours: 24,
            avgStrideCm: 112,
            avgGroundContactMs: 240,
            tzOffsetMin: 480,
            weatherTempC: 24.5,
            weatherHumidityPct: 62,
            weatherDewPointC: 16.8,
            weatherCityId: nil
        )
    }

    private func writeWorkouts(_ container: AppContainer, _ workouts: [WorkoutRecord]) throws {
        let batch = ParsedSyncBatch(
            heartRate: [],
            restingHr: [],
            sleep: [],
            spo2: [],
            steps: [],
            calories: [],
            workouts: workouts
        )
        _ = try container.store.upsertBatch(batch, timeZone: tz)
    }

    // MARK: - 1. TrendsViewModel

    func test_trends_init_defaults() {
        let vm = makeTrendsViewModel()
        XCTAssertEqual(vm.days, 30)
        XCTAssertEqual(vm.endDate, today)
        XCTAssertEqual(vm.todayInTz, today)
        XCTAssertNil(vm.response)
        XCTAssertFalse(vm.loading)
        XCTAssertNil(vm.errorMessage)
    }

    func test_trends_load_emptyStore_pointsCountEqualsDays() async throws {
        let container = try makeContainer()
        let vm = makeTrendsViewModel()

        await vm.load(container: container)

        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.loading)
        let response = try XCTUnwrap(vm.response)
        XCTAssertEqual(response.days, 30)
        XCTAssertEqual(response.points.count, 30)
        XCTAssertEqual(response.points.last?.date, today)
        XCTAssertEqual(response.points.first?.date, TimeUtil.shiftIsoDate(today, -29))
    }

    func test_trends_switchDays_recomputesWithNewDayCount() async throws {
        let container = try makeContainer()
        // 写入最近 35 天步数（递增），并以今天为最后一个点。
        var expectedStepsByDate: [String: Int] = [:]
        for offset in stride(from: 34, through: 0, by: -1) {
            let date = TimeUtil.shiftIsoDate(today, -offset)
            let steps = 4000 + (34 - offset) * 100
            try writeSteps(container, date: date, steps: steps)
            expectedStepsByDate[date] = steps
        }
        container.syncManager.bumpDataVersion()

        let vm = makeTrendsViewModel()
        vm.selectDays(7)
        await vm.load(container: container)
        var response = try XCTUnwrap(vm.response)
        XCTAssertEqual(response.days, 7)
        XCTAssertEqual(response.points.count, 7)
        XCTAssertEqual(response.points.first?.date, TimeUtil.shiftIsoDate(today, -6))
        XCTAssertEqual(response.points.last?.steps, expectedStepsByDate[today])

        vm.selectDays(30)
        await vm.load(container: container)
        response = try XCTUnwrap(vm.response)
        XCTAssertEqual(response.days, 30)
        XCTAssertEqual(response.points.count, 30)
        XCTAssertEqual(response.points.first?.date, TimeUtil.shiftIsoDate(today, -29))
        XCTAssertEqual(response.points.last?.steps, expectedStepsByDate[today])

        vm.selectDays(14)
        await vm.load(container: container)
        XCTAssertEqual(vm.response?.days, 14)
        XCTAssertEqual(vm.response?.points.count, 14)

        vm.selectDays(90)
        await vm.load(container: container)
        XCTAssertEqual(vm.response?.days, 90)
        XCTAssertEqual(vm.response?.points.count, 90)
        XCTAssertEqual(vm.response?.points.last?.date, today)
    }

    func test_trends_invalidEndDate_setsErrorMessage() async throws {
        let container = try makeContainer()
        let vm = makeTrendsViewModel()
        await vm.load(container: container)
        XCTAssertNotNil(vm.response)

        vm.endDate = "not-a-date"
        await vm.load(container: container)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertNil(vm.response)
        XCTAssertFalse(vm.loading)
    }

    // MARK: - 2. TrendMetricSpec / 摘要

    func test_trendMetricSpec_allCoversTenMetrics() {
        let specs = TrendMetricSpec.all
        XCTAssertEqual(specs.count, 10)
        let ids = specs.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.contains("recovery"))
        XCTAssertTrue(ids.contains("hrv"))
        XCTAssertTrue(ids.contains("rhr"))
        XCTAssertTrue(ids.contains("sleepScore"))
        XCTAssertTrue(ids.contains("sleepDuration"))
        XCTAssertTrue(ids.contains("spo2"))
        XCTAssertTrue(ids.contains("steps"))
        XCTAssertTrue(ids.contains("activeCalories"))
        XCTAssertTrue(ids.contains("strain"))
        XCTAssertTrue(ids.contains("stress"))
    }

    func test_trendMetricSummary_firstLastDelta() throws {
        let points = [
            TrendPoint(
                date: "2026-06-13", recoveryScore: nil, recoveryZone: "pending",
                strainPct: 10, strainIndex: 1, rawTrimp: 5, aerobicMin: 0,
                sleepScore: nil, sleepDurationMin: 400, hrvMs: nil, restingHrBpm: nil,
                spo2Avg: nil, stressAvg: nil, highStressMin: 0, steps: 1000, activeCalories: 100
            ),
            TrendPoint(
                date: "2026-06-14", recoveryScore: 70, recoveryZone: "green",
                strainPct: 20, strainIndex: 2, rawTrimp: 15, aerobicMin: 0,
                sleepScore: 80, sleepDurationMin: 420, hrvMs: 50, restingHrBpm: 54,
                spo2Avg: 97, stressAvg: 30, highStressMin: 10, steps: 5000, activeCalories: 300
            ),
            TrendPoint(
                date: "2026-06-15", recoveryScore: 82, recoveryZone: "green",
                strainPct: 20, strainIndex: 2, rawTrimp: 15, aerobicMin: 0,
                sleepScore: 88, sleepDurationMin: 450, hrvMs: 55, restingHrBpm: 52,
                spo2Avg: 98, stressAvg: 25, highStressMin: 5, steps: 8000, activeCalories: 400
            ),
        ]
        let recoverySpec = TrendMetricSpec.all.first { $0.id == "recovery" }!
        let recovery = TrendMetricSummary(points: points, spec: recoverySpec)
        XCTAssertEqual(recovery.validCount, 2)
        XCTAssertEqual(try XCTUnwrap(recovery.latest), 82.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(recovery.delta), 12.0, accuracy: 0.0001)
        XCTAssertEqual(recovery.latestDate, "2026-06-15")

        let hrvSpec = TrendMetricSpec.all.first { $0.id == "hrv" }!
        let hrv = TrendMetricSummary(points: points, spec: hrvSpec)
        XCTAssertEqual(hrv.validCount, 2)
        XCTAssertEqual(try XCTUnwrap(hrv.delta), 5.0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(hrv.latest), 55.0, accuracy: 0.0001)

        // 只有一个有效点：无首末差
        let single = TrendMetricSummary(points: [points[0], points[1]], spec: hrvSpec)
        XCTAssertEqual(single.validCount, 1)
        XCTAssertNil(single.delta)
        XCTAssertEqual(try XCTUnwrap(single.latest), 50.0, accuracy: 0.0001)
    }

    // MARK: - 3. ActivityViewModel

    func test_activity_init_defaults() {
        let vm = makeActivityViewModel()
        XCTAssertNil(vm.selectedCategory)
        XCTAssertTrue(vm.workouts.isEmpty)
        XCTAssertTrue(vm.categories.isEmpty)
        XCTAssertNil(vm.trainingLoad)
        XCTAssertFalse(vm.loading)
        XCTAssertEqual(vm.todayInTz, today)
        XCTAssertEqual(vm.rangeStartDate, TimeUtil.shiftIsoDate(today, -90))
    }

    func test_activity_load_workoutsSortedDescendingAndCategories() async throws {
        let container = try makeContainer()
        // 写入：6-14 跑步、6-13 跑步、6-12 骑行（故意乱序写入）
        try writeWorkouts(container, [
            makeWorkout(localDate: "2026-06-12", sportKey: "outdoor_cycling", category: "cycling"),
            makeWorkout(localDate: "2026-06-14", sportKey: "outdoor_running", category: "running"),
            makeWorkout(localDate: "2026-06-13", sportKey: "outdoor_running", category: "running"),
        ])
        container.syncManager.bumpDataVersion()

        let vm = makeActivityViewModel()
        await vm.load(container: container)

        XCTAssertFalse(vm.loading)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.workouts.count, 3)
        // 日期倒序
        XCTAssertEqual(vm.workouts.map { $0.date }, ["2026-06-14", "2026-06-13", "2026-06-12"])
        // 同日按开始时间倒序（此处不同日，仅验证首条 startTime 最大）
        XCTAssertGreaterThan(vm.workouts[0].workout.startTime, vm.workouts[1].workout.startTime)
        // 分类去重并排序
        XCTAssertEqual(vm.categories, ["cycling", "running"])
        // 训练负荷随 90 天趋势一同加载
        XCTAssertNotNil(vm.trainingLoad)
        XCTAssertNotNil(vm.trainingLoad?.weeklyAerobicGoalMin)
    }

    func test_activity_filter_byCategory() async throws {
        let container = try makeContainer()
        try writeWorkouts(container, [
            makeWorkout(localDate: "2026-06-14", sportKey: "outdoor_running", category: "running"),
            makeWorkout(localDate: "2026-06-13", sportKey: "outdoor_running", category: "running"),
            makeWorkout(localDate: "2026-06-12", sportKey: "outdoor_cycling", category: "cycling"),
        ])
        container.syncManager.bumpDataVersion()

        let vm = makeActivityViewModel()
        await vm.load(container: container)

        // 未筛选：返回全部
        XCTAssertNil(vm.selectedCategory)
        XCTAssertEqual(vm.filteredWorkouts.count, vm.workouts.count)

        vm.selectCategory("running")
        XCTAssertEqual(vm.selectedCategory, "running")
        XCTAssertEqual(vm.filteredWorkouts.count, 2)
        XCTAssertTrue(vm.filteredWorkouts.allSatisfy { $0.workout.category == "running" })

        vm.selectCategory("cycling")
        XCTAssertEqual(vm.filteredWorkouts.count, 1)
        XCTAssertEqual(vm.filteredWorkouts.first?.workout.category, "cycling")

        // 不存在的分类：空列表
        vm.selectCategory("swimming")
        XCTAssertTrue(vm.filteredWorkouts.isEmpty)

        // 回到全部
        vm.selectCategory(nil)
        XCTAssertEqual(vm.filteredWorkouts.count, 3)
    }

    func test_activity_load_emptyStore_hasNoWorkouts() async throws {
        let container = try makeContainer()
        let vm = makeActivityViewModel()

        await vm.load(container: container)

        XCTAssertTrue(vm.workouts.isEmpty)
        XCTAssertTrue(vm.categories.isEmpty)
        XCTAssertTrue(vm.filteredWorkouts.isEmpty)
        XCTAssertNil(vm.errorMessage)
        // 空库训练负荷为校准中占位
        let load = try XCTUnwrap(vm.trainingLoad)
        XCTAssertEqual(load.status, .calibrating)
        XCTAssertTrue(load.calibrating)
        XCTAssertEqual(load.weeklyAerobicGoalMin, 150, accuracy: 0.001)
    }

    /// 默认配置（weatherHeatAdjust=false）下：趋势 enriched 摘要的天气字段被 scopeWorkoutsWeatherToProfile 清空，
    /// ActivityViewModel 合并时必须保留原始存储行的天气字段，并据其补算热应激等级。
    func test_activity_load_preservesRawWeatherAndHeatStressUnderDefaultProfile() async throws {
        let container = try makeContainer()
        XCTAssertFalse(container.store.getUserProfile().weatherHeatAdjust)
        try writeWorkouts(container, [
            makeWorkout(localDate: "2026-06-14", sportKey: "outdoor_running", category: "running"),
        ])
        container.syncManager.bumpDataVersion()

        // 先确认趋势响应本身确实丢失了天气字段（复现审查发现的前置条件）。
        let trends = await container.buildTrends(days: 90, endDate: today)
        let trendWorkout = try XCTUnwrap(trends.workouts.first)
        XCTAssertNil(trendWorkout.workout.weatherTempC)
        XCTAssertNil(trendWorkout.workout.weatherHumidityPct)
        XCTAssertNil(trendWorkout.workout.weatherDewPointC)
        XCTAssertNil(trendWorkout.heatStressLevel)

        let vm = makeActivityViewModel()
        await vm.load(container: container)

        let w = try XCTUnwrap(vm.workouts.first)
        // 原始天气字段保留
        XCTAssertNotNil(w.workout.weatherTempC)
        XCTAssertEqual(w.workout.weatherTempC ?? 0, 24.5, accuracy: 0.001)
        XCTAssertEqual(w.workout.weatherHumidityPct, 62)
        XCTAssertNotNil(w.workout.weatherDewPointC)
        XCTAssertEqual(w.workout.weatherDewPointC ?? 0, 16.8, accuracy: 0.001)
        // 热应激等级按原始天气补算，与真实评估一致
        let expected = evaluateHeatStress(tempC: 24.5, dewPointC: 16.8, humidityPct: 62)?.level
        XCTAssertNotNil(expected)
        XCTAssertEqual(w.heatStressLevel, expected)
    }

    func test_activity_load_excludesWorkoutsOlderThan90Days() async throws {
        let container = try makeContainer()
        let oldDate = TimeUtil.shiftIsoDate(today, -120)
        try writeWorkouts(container, [
            makeWorkout(localDate: oldDate, sportKey: "outdoor_running", category: "running"),
            makeWorkout(localDate: "2026-06-14", sportKey: "outdoor_running", category: "running"),
        ])
        container.syncManager.bumpDataVersion()

        let vm = makeActivityViewModel()
        await vm.load(container: container)

        XCTAssertEqual(vm.workouts.count, 1)
        XCTAssertEqual(vm.workouts.first?.date, "2026-06-14")
    }

    // MARK: - 3b. 复合合并键与过期保护（M6）

    func test_activity_enrichedKey_includesSportKey() {
        let running = makeWorkout(localDate: "2026-06-14", hour: 8, sportKey: "outdoor_running", category: "running")
        let cycling = makeWorkout(localDate: "2026-06-14", hour: 8, sportKey: "outdoor_cycling", category: "cycling")
        // 相同 startTime、不同 sportKey → 键不同，避免趋势 enriched 摘要串到另一项。
        XCTAssertEqual(running.startTime, cycling.startTime)
        XCTAssertEqual(
            ActivityViewModel.enrichedKey(for: running),
            "\(running.startTime)|outdoor_running"
        )
        XCTAssertEqual(
            ActivityViewModel.enrichedKey(for: cycling),
            "\(cycling.startTime)|outdoor_cycling"
        )
        XCTAssertNotEqual(
            ActivityViewModel.enrichedKey(for: running),
            ActivityViewModel.enrichedKey(for: cycling)
        )
        // 相同 sportKey、不同 startTime → 键不同。
        let later = makeWorkout(localDate: "2026-06-14", hour: 9, sportKey: "outdoor_running", category: "running")
        XCTAssertNotEqual(
            ActivityViewModel.enrichedKey(for: running),
            ActivityViewModel.enrichedKey(for: later)
        )
    }

    // MARK: - 4. WorkoutFormat

    func test_workoutFormat_helpers() {
        XCTAssertEqual(WorkoutFormat.categoryLabel("running", sportKey: "outdoor_running"), "跑步")
        XCTAssertEqual(WorkoutFormat.categoryLabel("cycling", sportKey: "outdoor_cycling"), "骑行")
        XCTAssertEqual(WorkoutFormat.categoryLabel("strength", sportKey: "strength"), "力量训练")
        XCTAssertEqual(WorkoutFormat.categoryLabel("unknown_sport"), "unknown_sport")

        XCTAssertEqual(WorkoutFormat.categorySymbol("running"), "figure.run")
        XCTAssertEqual(WorkoutFormat.categorySymbol("cycling"), "bicycle")
        XCTAssertEqual(WorkoutFormat.categorySymbol("unknown_sport"), "figure.mixed.cardio")

        XCTAssertEqual(WorkoutFormat.duration(4500), "1:15:00")
        XCTAssertEqual(WorkoutFormat.duration(1800), "30:00")
        XCTAssertEqual(WorkoutFormat.duration(nil), "—")

        XCTAssertEqual(WorkoutFormat.pace(330), "5'30\"/km")
        XCTAssertEqual(WorkoutFormat.pace(0), "—")
        XCTAssertEqual(WorkoutFormat.pace(nil), "—")

        XCTAssertEqual(WorkoutFormat.distance(5230), "5.23 km")
        XCTAssertEqual(WorkoutFormat.distance(800), "800 m")
        XCTAssertEqual(WorkoutFormat.distance(nil), "—")

        XCTAssertEqual(WorkoutFormat.loadStatusLabel(.calibrating), "校准中")
        XCTAssertEqual(WorkoutFormat.loadStatusLabel(.undertraining), "训练不足")
        XCTAssertEqual(WorkoutFormat.loadStatusLabel(.maintaining), "维持")
        XCTAssertEqual(WorkoutFormat.loadStatusLabel(.productive), "有效提升")
        XCTAssertEqual(WorkoutFormat.loadStatusLabel(.overreaching), "过度负荷")

        XCTAssertEqual(WorkoutFormat.heatStressLabel(.hot), "炎热")
        XCTAssertEqual(WorkoutFormat.heatStressLabel(nil), "—")
    }
}
