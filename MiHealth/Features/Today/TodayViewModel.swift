import Foundation
import Combine

/// 今日页视图模型：按所选日期加载每日总览与 7 日趋势（HRV 状态、多期对比、压力×HRV 关联）。
@MainActor
final class TodayViewModel: ObservableObject {
    @Published var selectedDate: String
    @Published var overview: DailyOverview?
    @Published var comparison: PeriodComparisonResult?
    @Published var hrvStatus: HrvStatusResult?
    @Published var stressHrvCorrelation: StressHrvCorrelation?
    @Published var loading: Bool = false
    /// 手动同步进行中（工具栏同步按钮据此显示进度并禁用，防止连点重复同步）。
    @Published var syncing: Bool = false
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
        self.selectedDate = TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    /// 注入时钟下的「今天」（`YYYY-MM-DD`）。
    var todayInTz: String {
        TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    var isTodaySelected: Bool {
        selectedDate == todayInTz
    }

    /// 是否允许前进到后一天（不允许越过今天）。
    func canSelectNextDay() -> Bool {
        guard Self.isValidIsoDate(selectedDate) else { return false }
        return selectedDate < todayInTz
    }

    /// 向后翻一天；非法日期时不操作。
    func selectPreviousDay() {
        guard Self.isValidIsoDate(selectedDate) else { return }
        selectedDate = TimeUtil.shiftIsoDate(selectedDate, -1)
    }

    /// 向前翻一天；不允许越过今天。
    func selectNextDay() {
        guard Self.isValidIsoDate(selectedDate) else { return }
        let next = TimeUtil.shiftIsoDate(selectedDate, 1)
        guard next <= todayInTz else { return }
        selectedDate = next
    }

    /// 回到今天。
    func selectToday() {
        selectedDate = todayInTz
    }

    /// 严格校验 `YYYY-MM-DD` 且为真实存在的公历日期（如 2026-02-30 无效）。
    static func isValidIsoDate(_ s: String) -> Bool {
        guard s.count == 10,
              s.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            return false
        }
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
            return false
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone(identifier: "UTC")!
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        guard let date = cal.date(from: comps) else { return false }
        let back = cal.dateComponents([.year, .month, .day], from: date)
        return back.year == y && back.month == m && back.day == d
    }

    /// 加载当前所选日期的每日总览与 7 日趋势；非法日期设置中文错误提示。
    /// 并发保护：仅最新一次请求（代次与 `selectedDate` 均一致）写状态并清除 `loading`；
    /// 过期请求直接返回，不动 `loading` 与其他状态（此时更新的请求正在运行）。
    /// `AppContainer.buildDailyOverview` / `buildTrends` 均不抛错，因此本方法也不抛错。
    func load(container: AppContainer) async {
        loadGeneration += 1
        let gen = loadGeneration
        let requestedDate = selectedDate
        loading = true

        guard Self.isValidIsoDate(requestedDate) else {
            overview = nil
            comparison = nil
            hrvStatus = nil
            stressHrvCorrelation = nil
            errorMessage = "日期格式无效，请选择 YYYY-MM-DD 格式的日期"
            loading = false
            return
        }

        let ov = await container.buildDailyOverview(for: requestedDate)
        let trends = await container.buildTrends(days: 7, endDate: requestedDate)
        guard gen == loadGeneration, requestedDate == selectedDate else { return }
        overview = ov
        comparison = trends.periodComparison
        hrvStatus = trends.hrvStatus
        stressHrvCorrelation = trends.stressHrvCorrelation
        errorMessage = nil
        loading = false
    }

    /// 下拉刷新 / 同步按钮：先触发手动同步，再重新加载所选日期。
    /// `syncing` 在同步全程保持 true（@Published 驱动视图显示进度并禁用按钮）。
    func syncAndLoad(container: AppContainer) async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        await container.syncManager.syncNow()
        await load(container: container)
    }
}
