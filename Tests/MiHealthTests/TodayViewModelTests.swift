import Foundation
import Combine
import HealthKit
import XCTest
@testable import MiHealth

/// 任务 15：TodayViewModel 日期切换、日期校验、加载与边界测试。
@MainActor
final class TodayViewModelTests: XCTestCase {
    private let tz = "Asia/Taipei"
    /// 2026-06-15 10:30:00 UTC = 2026-06-15 18:30 Asia/Taipei
    private let fixedNow = 1_781_519_400

    private func makeDefaults() -> UserDefaults {
        let name = "TodayViewModelTests.\(UUID().uuidString)"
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

    private func makeViewModel() -> TodayViewModel {
        let fixed = fixedNow
        let fixedTz = tz
        return TodayViewModel(now: { fixed }, timeZone: fixedTz)
    }

    // MARK: - 1. 初始日期与日期切换边界

    func test_init_selectedDateIsTodayInTz() {
        let vm = makeViewModel()
        XCTAssertEqual(vm.selectedDate, "2026-06-15")
        XCTAssertTrue(vm.isTodaySelected)
        XCTAssertFalse(vm.canSelectNextDay())
    }

    func test_dayNavigation_neverMovesPastToday() {
        let vm = makeViewModel()
        // 今日不可前进到未来
        vm.selectNextDay()
        XCTAssertEqual(vm.selectedDate, "2026-06-15")
        XCTAssertFalse(vm.canSelectNextDay())

        // 向前一天，可再回到今日
        vm.selectPreviousDay()
        XCTAssertEqual(vm.selectedDate, "2026-06-14")
        XCTAssertFalse(vm.isTodaySelected)
        XCTAssertTrue(vm.canSelectNextDay())

        vm.selectNextDay()
        XCTAssertEqual(vm.selectedDate, "2026-06-15")
        XCTAssertFalse(vm.canSelectNextDay())

        // 跨月向前，再任意向后
        vm.selectPreviousDay()
        vm.selectPreviousDay() // 2026-06-13
        vm.selectToday()
        XCTAssertEqual(vm.selectedDate, "2026-06-15")

        // selectToday 从历史日期恢复
        vm.selectedDate = "2026-01-01"
        XCTAssertTrue(vm.canSelectNextDay())
        vm.selectToday()
        XCTAssertEqual(vm.selectedDate, "2026-06-15")

        // selectPreviousDay 任意向前，跨年
        vm.selectedDate = "2026-01-01"
        vm.selectPreviousDay()
        XCTAssertEqual(vm.selectedDate, "2025-12-31")
    }

    func test_selectNextDay_fromFutureDateBlocked() {
        let vm = makeViewModel()
        vm.selectedDate = "2026-06-20"
        XCTAssertFalse(vm.canSelectNextDay())
        vm.selectNextDay()
        XCTAssertEqual(vm.selectedDate, "2026-06-20")
    }

    // MARK: - 2. 日期校验

    func test_isValidIsoDate() {
        XCTAssertTrue(TodayViewModel.isValidIsoDate("2026-06-15"))
        XCTAssertTrue(TodayViewModel.isValidIsoDate("2024-02-29")) // 闰年
        XCTAssertFalse(TodayViewModel.isValidIsoDate("2026-02-29")) // 非闰年
        XCTAssertFalse(TodayViewModel.isValidIsoDate("2026-02-30"))
        XCTAssertFalse(TodayViewModel.isValidIsoDate("2026-6-15"))
        XCTAssertFalse(TodayViewModel.isValidIsoDate("2026/06/15"))
        XCTAssertFalse(TodayViewModel.isValidIsoDate(""))
        XCTAssertFalse(TodayViewModel.isValidIsoDate("abcd-ef-gh"))
        XCTAssertFalse(TodayViewModel.isValidIsoDate("2026-06-15T00:00"))
    }

    func test_load_invalidDate_setsErrorMessage() async throws {
        let container = try makeContainer()
        let vm = makeViewModel()

        vm.selectedDate = "2026-02-30"
        await vm.load(container: container)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertNil(vm.overview)
        XCTAssertNil(vm.comparison)
        XCTAssertFalse(vm.loading)

        vm.selectedDate = "not-a-date"
        await vm.load(container: container)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertNil(vm.overview)

        // 非法日期时导航操作不改变日期
        vm.selectPreviousDay()
        XCTAssertEqual(vm.selectedDate, "not-a-date")
        vm.selectNextDay()
        XCTAssertEqual(vm.selectedDate, "not-a-date")
    }

    // MARK: - 3. 空库加载

    func test_load_emptyStore_setsOverviewAndComparison() async throws {
        let container = try makeContainer()
        let vm = makeViewModel()

        await vm.load(container: container)

        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.loading)
        let overview = try XCTUnwrap(vm.overview)
        XCTAssertEqual(overview.date, "2026-06-15")
        XCTAssertNil(overview.recovery.score)
        XCTAssertEqual(overview.recovery.zone, "pending")
        XCTAssertEqual(overview.healthMonitor.status, .calibrating)
        XCTAssertEqual(overview.steps, 0)

        let comparison = try XCTUnwrap(vm.comparison)
        XCTAssertEqual(comparison.targetDate, "2026-06-15")
        // 空库：今日无值 → 所有指标进入 excluded，rows 为空，不为 nil
        XCTAssertTrue(comparison.rows.isEmpty)
        XCTAssertFalse(comparison.excludedMetrics.isEmpty)
        // 空库无任何夜间 HRV：hrvStatus 保持 nil（Trends 在无 HRV 时返回 nil）
        XCTAssertNil(vm.hrvStatus)
        XCTAssertNil(vm.stressHrvCorrelation)
    }

    // MARK: - 4. 加载失败后的恢复：切换合法日期重新加载清空错误

    func test_load_recoversAfterInvalidDate() async throws {
        let container = try makeContainer()
        let vm = makeViewModel()

        vm.selectedDate = "bad"
        await vm.load(container: container)
        XCTAssertNotNil(vm.errorMessage)

        vm.selectedDate = "2026-06-15"
        await vm.load(container: container)
        XCTAssertNil(vm.errorMessage)
        XCTAssertNotNil(vm.overview)
        XCTAssertNotNil(vm.comparison)
    }

    // MARK: - 5. 有数据：overview / hrvStatus / comparison 填充

    /// 构造一个带 tzOffsetMin 的整夜睡眠会话（`localDate` 本地 00:00 入睡，07:00 醒来）。
    private func makeNightSleep(localDate: String, hrv: Double) -> SleepSession {
        let parts = localDate.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        var comps = DateComponents()
        comps.year = parts[0]
        comps.month = parts[1]
        comps.day = parts[2]
        comps.hour = 0
        // 本地 00:00（UTC+8）= 前一日 16:00 UTC
        let localMidnightUtc = (cal.date(from: comps)?.timeIntervalSince1970 ?? 0) - 8 * 3600
        let startTs = Int(localMidnightUtc)
        let durationMin = 420
        let endTs = startTs + durationMin * 60
        let deep = startTs + 60 * 60
        let rem = deep + 90 * 60
        let light = endTs - 60 * 60
        return SleepSession(
            startTime: startTs,
            endTime: endTs,
            inBedStart: startTs,
            inBedEnd: endTs,
            inBedStartTs: nil,
            inBedEndTs: nil,
            durationMin: durationMin,
            deepMin: 60,
            lightMin: 240,
            remMin: 100,
            awakeMin: 20,
            efficiency: 92,
            stages: [
                SleepStage(startTime: startTs, endTime: deep, stage: 2),
                SleepStage(startTime: deep, endTime: rem, stage: 3),
                SleepStage(startTime: rem, endTime: light, stage: 4),
                SleepStage(startTime: light, endTime: endTs, stage: 2),
            ],
            avgHrvMs: hrv,
            minHrvMs: hrv - 5,
            maxHrvMs: hrv + 5,
            hrvAnalysisTimeSec: nil,
            avgHr: 55,
            breathRate: 14.5,
            breathQuality: 80,
            tzIn15Min: nil,
            tzOffsetMin: 480
        )
    }

    func test_load_withData_fillsHrvStatusAndComparison() async throws {
        let container = try makeContainer()
        // 写入 45 天基线夜（2026-05-01 … 2026-06-14，HRV=50）+ 今日（2026-06-15，HRV=44）
        var dates: [String] = []
        var d = "2026-05-01"
        while d <= "2026-06-14" {
            dates.append(d)
            d = TimeUtil.shiftIsoDate(d, 1)
        }
        XCTAssertEqual(dates.count, 45)
        for date in dates {
            let batch = ParsedSyncBatch(
                heartRate: [], restingHr: [], sleep: [makeNightSleep(localDate: date, hrv: 50)],
                spo2: [], steps: [], calories: [], workouts: []
            )
            _ = try container.store.upsertBatch(batch, timeZone: tz)
        }
        let todayBatch = ParsedSyncBatch(
            heartRate: [], restingHr: [], sleep: [makeNightSleep(localDate: "2026-06-15", hrv: 44)],
            spo2: [], steps: [], calories: [], workouts: []
        )
        _ = try container.store.upsertBatch(todayBatch, timeZone: tz)
        container.syncManager.bumpDataVersion()

        let vm = makeViewModel()
        await vm.load(container: container)

        XCTAssertNil(vm.errorMessage)
        let overview = try XCTUnwrap(vm.overview)
        XCTAssertEqual(overview.date, "2026-06-15")
        XCTAssertNotNil(overview.recovery.score)
        XCTAssertNotEqual(overview.recovery.zone, "pending")
        XCTAssertEqual(overview.sleep.durationMin, 420)
        XCTAssertEqual(overview.sleepStages.count, 4)
        XCTAssertNotNil(overview.hrvMs)

        let hrvStatus = try XCTUnwrap(vm.hrvStatus)
        XCTAssertNotEqual(hrvStatus.status, .calibrating)
        XCTAssertEqual(hrvStatus.recent7dCount, 7)
        XCTAssertGreaterThanOrEqual(hrvStatus.baselineCount, 40)
        XCTAssertNotNil(hrvStatus.rolling7dGeoMean)

        let comparison = try XCTUnwrap(vm.comparison)
        XCTAssertEqual(comparison.targetDate, "2026-06-15")
        XCTAssertTrue(comparison.rows.contains { $0.key == .recovery })
        XCTAssertTrue(comparison.rows.contains { $0.key == .hrv })
        XCTAssertGreaterThan(comparison.days7d, 0)
        XCTAssertGreaterThan(comparison.days30d, 0)
        let hrvRow = try XCTUnwrap(comparison.rows.first { $0.key == .hrv })
        XCTAssertEqual(hrvRow.todayValue, 44, accuracy: 0.01)
        XCTAssertNotNil(hrvRow.w7.avg)
        XCTAssertNotNil(hrvRow.w30.avg)

        // 切到前一天重新加载：dataVersion 未变仍可读缓存；日期变化后 overview.date 跟随
        vm.selectPreviousDay()
        await vm.load(container: container)
        XCTAssertEqual(vm.overview?.date, "2026-06-14")
        XCTAssertEqual(vm.comparison?.targetDate, "2026-06-14")
    }

    // MARK: - 6. 同步进度状态（syncing）

    /// `syncing` 为 @Published：同步开始前置 true（视图据此显示 ProgressView 并禁用按钮），
    /// 同步 + 加载结束后复位 false。通过 Combine 订阅记录真实的状态翻转序列。
    func test_syncAndLoad_togglesSyncingAroundLoad() async throws {
        let container = try makeContainer()
        let vm = makeViewModel()
        var observed: [Bool] = []
        let cancellable = vm.$syncing.sink { observed.append($0) }

        // 空库无线程凭据：syncNow 立即返回，随后重新加载所选日期。
        await vm.syncAndLoad(container: container)
        cancellable.cancel()

        XCTAssertEqual(observed, [false, true, false])
        XCTAssertFalse(vm.syncing)
        XCTAssertNotNil(vm.overview)
        XCTAssertNil(vm.errorMessage)
    }

    /// 同步进行中再次调用 `syncAndLoad` 直接忽略（即使从非按钮入口如 refreshable 触发也不会重入）。
    func test_syncAndLoad_reentrantCallIgnoredWhileSyncing() async throws {
        let container = try makeContainer()
        let vm = makeViewModel()
        vm.syncing = true
        await vm.syncAndLoad(container: container)
        // 重入被忽略：未执行同步/加载，syncing 保持原值由调用方负责。
        XCTAssertTrue(vm.syncing)
        XCTAssertNil(vm.overview)
        vm.syncing = false
    }
}
