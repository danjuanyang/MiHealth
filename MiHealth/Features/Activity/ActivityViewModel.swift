import Foundation
import Combine

/// 活动页视图模型：加载最近 90 天运动（去重后按日期倒序），并支持按分类筛选。
@MainActor
final class ActivityViewModel: ObservableObject {
    /// 活动列表回看天数。
    static let lookbackDays: Int = 90

    /// 当前分类筛选（nil 表示全部）；取值为 `WorkoutRecord.category`。
    @Published var selectedCategory: String? = nil
    @Published var workouts: [WorkoutSummary] = []
    @Published var categories: [String] = []
    @Published var trainingLoad: TrainingLoadSummary?
    @Published var loading: Bool = false
    @Published var errorMessage: String?

    private let now: () -> Int
    let timeZone: String
    /// 请求代次：每次 `load` 递增，过期请求不写状态也不清 `loading`。
    private var loadGeneration = 0

    init(
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
        timeZone: String = TimeZone.current.identifier
    ) {
        self.now = now
        self.timeZone = timeZone
    }

    /// 注入时钟下的「今天」（`YYYY-MM-DD`）。
    var todayInTz: String {
        TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    /// 最近 90 天查询的起始日期。
    var rangeStartDate: String {
        TimeUtil.shiftIsoDate(todayInTz, -Self.lookbackDays)
    }

    /// 当前筛选下的运动列表。
    var filteredWorkouts: [WorkoutSummary] {
        guard let selected = selectedCategory else { return workouts }
        return workouts.filter { $0.workout.category == selected }
    }

    /// 选择分类筛选（nil 为全部）。
    func selectCategory(_ c: String?) {
        selectedCategory = c
    }

    /// 某分类中文展示名（使用该分类下首个运动的 sportKey 辅助映射）。
    func categoryDisplayName(_ category: String) -> String {
        let sportKey = workouts.first { $0.workout.category == category }?.workout.sportKey
        return WorkoutFormat.categoryLabel(category, sportKey: sportKey)
    }

    /// 加载最近 90 天运动与 90 天训练负荷。
    /// 并发保护：仅最新一次请求（代次一致）写状态并清除 `loading`，过期请求直接返回。
    func load(container: AppContainer) async {
        loadGeneration += 1
        let gen = loadGeneration
        let today = todayInTz
        let start = TimeUtil.shiftIsoDate(today, -Self.lookbackDays)
        loading = true

        let rows = container.store.getWorkoutsByDateRange(start, today)
        let deduped = Dedupe.dedupeStoredWorkouts(rows)
        let summaries = deduped.map { WorkoutSummary(from: $0) }
        let sorted = summaries.enumerated().sorted { a, b in
            if a.element.date != b.element.date { return a.element.date > b.element.date }
            if a.element.workout.startTime != b.element.workout.startTime {
                return a.element.workout.startTime > b.element.workout.startTime
            }
            return a.offset < b.offset
        }.map { $0.element }

        workouts = sorted
        var unique: [String] = []
        var seen = Set<String>()
        for w in sorted where !seen.contains(w.workout.category) {
            seen.insert(w.workout.category)
            unique.append(w.workout.category)
        }
        categories = unique.sorted()
        // 若当前选中的分类已不存在则回到全部。
        if let selected = selectedCategory, !categories.contains(selected) {
            selectedCategory = nil
        }

        let trends = await container.buildTrends(days: 90, endDate: today)
        guard gen == loadGeneration else { return }
        trainingLoad = trends.trainingLoad
        // 用趋势响应中已补全的 SpO2 / 单次 VO₂ / 热应激字段逐字段合并到原始摘要，
        // 保留原始存储行的 workout（含天气字段）：`scopeWorkoutsWeatherToProfile` 在未开启
        // 天气补偿（默认 weatherHeatAdjust=false）时会把 enriched 摘要的天气字段清空。
        if !trends.workouts.isEmpty {
            var enriched: [String: WorkoutSummary] = [:]
            for w in trends.workouts { enriched[Self.enrichedKey(for: w.workout)] = w }
            workouts = sorted.map { base in
                guard let e = enriched[Self.enrichedKey(for: base.workout)] else { return base }
                return Self.merge(base: base, enriched: e)
            }
        }
        errorMessage = nil
        loading = false
    }

    /// 趋势摘要与存储行的复合合并键：`startTime|sportKey`，避免相同 startTime 的不同运动类型 / 跨时区错配。
    nonisolated static func enrichedKey(for workout: WorkoutRecord) -> String {
        "\(workout.startTime)|\(workout.sportKey)"
    }

    /// 逐字段合并 enriched 摘要：只覆盖 SpO2 / 单次 VO₂ / 热应激；原始天气字段与 workout 始终保留。
    private static func merge(base: WorkoutSummary, enriched e: WorkoutSummary) -> WorkoutSummary {
        var out = base
        out.spo2Avg = e.spo2Avg ?? base.spo2Avg
        out.spo2Min = e.spo2Min ?? base.spo2Min
        out.spo2Max = e.spo2Max ?? base.spo2Max
        out.vo2MaxEstimate = e.vo2MaxEstimate ?? base.vo2MaxEstimate
        out.vo2ExcludedByElevation = e.vo2ExcludedByElevation ?? base.vo2ExcludedByElevation
        out.vo2HeatAdjusted = e.vo2HeatAdjusted ?? base.vo2HeatAdjusted
        // 热应激等级：若 enriched 的 workout 缺少天气字段（被 scopeWorkoutsWeatherToProfile 清空），用原始行当场补算。
        if let level = e.heatStressLevel {
            out.heatStressLevel = level
        } else if base.heatStressLevel != nil {
            out.heatStressLevel = base.heatStressLevel
        } else {
            let raw = base.workout
            out.heatStressLevel = evaluateHeatStress(
                tempC: raw.weatherTempC,
                dewPointC: raw.weatherDewPointC,
                humidityPct: raw.weatherHumidityPct.map { Double($0) }
            )?.level
        }
        return out
    }
}
