import Foundation
import Combine

/// 趋势页视图模型：按所选天数范围（7/14/30/90）加载趋势响应。
///
/// 调用约定：View 用 `.task(id: viewModel.days)` 在首次出现与天数切换时调用
/// `load(container:)`；`selectDays(_:)` 仅修改 `days`（由 `@Published` 驱动 View 重新加载）。
@MainActor
final class TrendsViewModel: ObservableObject {
    /// 可选天数范围。
    static let rangeOptions: [Int] = [7, 14, 30, 90]

    /// 当前趋势天数（默认 30；应取 `rangeOptions` 之一）。
    @Published var days: Int = 30
    /// 趋势结束日期（`YYYY-MM-DD`，默认注入时钟下的「今天」）。
    @Published var endDate: String
    /// 最近一次加载的趋势响应。
    @Published var response: TrendsResponse?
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
        self.endDate = TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    /// 注入时钟下的「今天」（`YYYY-MM-DD`）。
    var todayInTz: String {
        TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    /// 选择天数范围（仅更新 `days`；不直接加载，由 View 的 `.task(id:)` 触发）。
    func selectDays(_ d: Int) {
        days = d
    }

    /// 加载趋势响应；`AppContainer.buildTrends` 不抛错，因此本方法也不抛错。
    func load(container: AppContainer) async {
        loading = true
        defer { loading = false }

        guard TodayViewModel.isValidIsoDate(endDate) else {
            response = nil
            errorMessage = "日期格式无效，请选择 YYYY-MM-DD 格式的日期"
            return
        }
        let requestedDays = days
        let requestedEnd = endDate
        let result = await container.buildTrends(days: requestedDays, endDate: requestedEnd)
        // 快速切换范围时丢弃过期请求的结果。
        guard requestedDays == days, requestedEnd == endDate else { return }
        response = result
        errorMessage = nil
    }

    /// 下拉刷新：重新加载当前范围（不触发同步，避免与今日页同步入口重复）。
    func refresh(container: AppContainer) async {
        await load(container: container)
    }
}
