import Foundation
import Combine
import SwiftUI
import UIKit

/// 报告页视图模型：按所选日期生成日报 / 周报，渲染 PDF 写入临时目录并生成摘要预览图。
///
/// 调用约定：View 用 `.task` 首次加载，并在 `targetDate` / `isWeekly` 变化时重新调用
/// `load(container:)`；`selectPreviousDay` / `selectNextDay` / `selectToday` 仅修改 `targetDate`。
@MainActor
final class ReportViewModel: ObservableObject {
    /// 报告目标日期（`YYYY-MM-DD`，默认注入时钟下的「今天」）。
    @Published var targetDate: String
    /// 是否生成周报（true = 截至 `targetDate` 的近 7 天周报；false = 当日日报）。
    @Published var isWeekly: Bool = false
    /// 最近一次生成的报告。
    @Published var report: HealthReport?
    /// 与报告同期的多期对比结果（供 `ComparisonListView` 复用展示）。
    @Published var comparison: PeriodComparisonResult?
    /// 已写入临时目录的 PDF 文件 URL（供 `ShareLink` 分享导出）。
    @Published var pdfURL: URL?
    /// 由 `ImageRenderer` 生成的报告摘要预览图。
    @Published var previewImage: UIImage?
    @Published var loading: Bool = false
    @Published var errorMessage: String?

    private let now: () -> Int
    let timeZone: String
    /// 请求代次：每次 `load` 递增，过期请求不再写状态 / 清 `loading`。
    private var loadGeneration = 0
    /// 当前已展示报告的请求键（`daily|YYYY-MM-DD` / `weekly|YYYY-MM-DD`）；
    /// 请求键变化时先清空旧报告，避免旧日期 / 旧类型结果残留；同键刷新保留旧报告直到新结果就绪。
    private var displayedKey: String?

    init(
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
        timeZone: String = TimeZone.current.identifier
    ) {
        self.now = now
        self.timeZone = timeZone
        self.targetDate = TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    /// 注入时钟下的「今天」（`YYYY-MM-DD`）。
    var todayInTz: String {
        TimeUtil.formatDateInTz(now(), timeZone: timeZone)
    }

    var isTodaySelected: Bool {
        targetDate == todayInTz
    }

    /// 是否允许前进到后一天（不允许越过今天）。
    func canSelectNextDay() -> Bool {
        guard TodayViewModel.isValidIsoDate(targetDate) else { return false }
        return targetDate < todayInTz
    }

    /// 向后翻一天；非法日期时不操作。
    func selectPreviousDay() {
        guard TodayViewModel.isValidIsoDate(targetDate) else { return }
        targetDate = TimeUtil.shiftIsoDate(targetDate, -1)
    }

    /// 向前翻一天；不允许越过今天。
    func selectNextDay() {
        guard TodayViewModel.isValidIsoDate(targetDate) else { return }
        let next = TimeUtil.shiftIsoDate(targetDate, 1)
        guard next <= todayInTz else { return }
        targetDate = next
    }

    /// 回到今天。
    func selectToday() {
        targetDate = todayInTz
    }

    /// 加载并生成报告：日报取 `buildDailyOverview` + 7 日趋势；周报逐日取近 7 天总览 + 7 日趋势。
    /// 随后渲染 PDF 写入临时目录，并用 `ImageRenderer` 生成预览图。
    /// 并发保护：仅最新一次 `load`（代次与目标日期/类型均一致）写状态并清除 `loading`；
    /// 过期请求直接返回，不动 `loading` 与其他状态。切换日期/类型时先清空旧报告，避免旧结果与新错误并存。
    /// `AppContainer.buildDailyOverview` / `buildTrends` 均不抛错，因此本方法也不抛错。
    func load(container: AppContainer) async {
        loadGeneration += 1
        let gen = loadGeneration
        let requestedDate = targetDate
        let requestedWeekly = isWeekly
        let requestKey = "\(requestedWeekly ? "weekly" : "daily")|\(requestedDate)"
        loading = true

        // 请求键变化（切换日期 / 日报周报）时先清空旧报告，避免旧结果残留；同键刷新保留旧报告直到新结果就绪。
        if requestKey != displayedKey {
            report = nil
            comparison = nil
            previewImage = nil
            pdfURL = nil
            errorMessage = nil
            displayedKey = nil
        }

        guard TodayViewModel.isValidIsoDate(requestedDate) else {
            report = nil
            comparison = nil
            pdfURL = nil
            previewImage = nil
            errorMessage = "日期格式无效，请选择 YYYY-MM-DD 格式的日期"
            loading = false
            return
        }

        let trends = await container.buildTrends(days: 7, endDate: requestedDate)
        let built: HealthReport
        if requestedWeekly {
            var dayOverviews: [DailyOverview] = []
            for offset in -6...0 {
                let d = TimeUtil.shiftIsoDate(requestedDate, offset)
                let overview = await container.buildDailyOverview(for: d)
                dayOverviews.append(overview)
            }
            built = ReportService.buildWeeklyReport(
                days: dayOverviews,
                trends: trends,
                generatedAt: now()
            )
        } else {
            let overview = await container.buildDailyOverview(for: requestedDate)
            built = ReportService.buildDailyReport(
                overview: overview,
                comparison: trends.periodComparison,
                hrvStatus: trends.hrvStatus,
                generatedAt: now()
            )
        }

        // 快速切换日期/报告类型时丢弃过期请求的结果（不动 loading 与其他状态）。
        guard gen == loadGeneration,
              requestedDate == targetDate,
              requestedWeekly == isWeekly else { return }

        report = built
        comparison = trends.periodComparison
        errorMessage = nil
        previewImage = renderPreview(report: built)
        displayedKey = requestKey

        // PDF 渲染已切到后台队列，await 期间可能又有新请求；完成后再次检查代次。
        let pdfData = await ReportService.renderPDF(report: built, highlights: built.highlights)
        guard gen == loadGeneration,
              requestedDate == targetDate,
              requestedWeekly == isWeekly else { return }

        guard let pdfData = pdfData else {
            pdfURL = nil
            errorMessage = "PDF 生成失败"
            loading = false
            return
        }

        let fileName = "MiHealth-report-\(built.targetDate)-\(requestedWeekly ? "weekly" : "daily").pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try pdfData.write(to: url, options: .atomic)
            pdfURL = url
        } catch {
            pdfURL = nil
            errorMessage = "PDF 写入失败：\(error.localizedDescription)"
        }
        loading = false
    }

    /// 用 SwiftUI `ImageRenderer` 将报告摘要渲染为预览图片（固定浅色外观，便于分享）。
    @MainActor
    func renderPreview(report: HealthReport) -> UIImage? {
        let content = ReportPreviewView(report: report)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.uiImage
    }
}
