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
    func load(container: AppContainer) async {
        loading = true
        defer { loading = false }

        let today = todayInTz
        let start = rangeStartDate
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
        trainingLoad = trends.trainingLoad
        // 用趋势响应中已补全 SpO2 / 单次 VO₂ / 热应激等级的摘要替换同 startTime 的原始摘要。
        if !trends.workouts.isEmpty {
            var enriched: [Int: WorkoutSummary] = [:]
            for w in trends.workouts { enriched[w.workout.startTime] = w }
            workouts = sorted.map { enriched[$0.workout.startTime] ?? $0 }
        }
        errorMessage = nil
    }
}
