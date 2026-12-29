import Foundation
import UIKit

/// 健康分析报告（日报 / 周报）的数据模型。
/// 由 `ReportService.buildDailyReport` / `buildWeeklyReport` 生成，可编码、可比较，
/// 供视图展示、PDF 渲染与后续分享/存档复用。
struct HealthReport: Codable, Equatable {
    var targetDate: String
    var generatedAt: Int
    var isWeekly: Bool
    var recoveryScore: Int?
    var recoveryZone: String
    var hrvMs: Double?
    var restingHr: Int?
    var sleepScore: Int?
    var sleepDurationMin: Int
    /// 睡眠需求分钟（来自个人档案 `baseSleepNeedMin` 等动态计算）；nil 表示无有效值，要点回退通用参考值 450 分钟。
    var sleepNeedMin: Int? = nil
    var spo2Avg: Double?
    var steps: Int
    var activeCalories: Double
    var strainPct: Double
    var stressAvg: Double?
    var healthStatus: String
    var healthSignals: [HealthSignalSummary]
    var trainingLoadStatus: String
    var acwr: Double?
    var vo2Max: Double?
    var fitnessAge: Int?
    /// 7 日 HRV 趋势状态原始值（`balanced` / `unbalanced_low` / `low` / `unbalanced_high` / `calibrating`）。
    var hrvStatus: String? = nil
    /// 7 日 HRV 几何均值相对 60 天基线的带符号百分比差（百分数，如 +5.2 表示 +5.2%）。
    var hrvDeltaPct: Double? = nil
    var comparisonRows: [ComparisonReportRow]
    var highlights: [String]
}

/// 报告内的异常雷达信号摘要（仅保留展示所需字段）。
struct HealthSignalSummary: Codable, Equatable {
    var key: String
    var severity: String
    var value: Double?
    var zScore: Double?
}

/// 报告内的多期对比行（今日值 + 7/30 天差值 + 情感）。
struct ComparisonReportRow: Codable, Equatable {
    var key: String
    var today: Double
    var delta7: Double?
    var delta30: Double?
    var sentiment: String
}

/// 报告核心指标展示行（标签 + 已格式化文本），供视图、预览图与 PDF 共用。
struct ReportMetricRow: Equatable {
    var label: String
    var value: String
}

/// 报告构建与 PDF 渲染服务。
/// 纯构建函数不依赖 UI；`renderPDF` 使用 `UIGraphicsPDFRenderer` 在 A4 页面上绘制多页中文报告。
enum ReportService {

    // MARK: - 日 / 周报构建

    /// 由每日总览 + 多期对比构建日报。
    /// 写入动态睡眠需求（`overview.sleep.sleepNeedMin`）与 HRV 7 日状态（`hrvStatus`）。
    static func buildDailyReport(
        overview: DailyOverview,
        comparison: PeriodComparisonResult,
        hrvStatus: HrvStatusResult?,
        generatedAt: Int
    ) -> HealthReport {
        var report = HealthReport(
            targetDate: overview.date,
            generatedAt: generatedAt,
            isWeekly: false,
            recoveryScore: overview.recovery.score,
            recoveryZone: overview.recovery.zone,
            hrvMs: overview.hrvMs,
            restingHr: overview.restingHrBpm,
            sleepScore: overview.sleep.score,
            sleepDurationMin: overview.sleep.durationMin,
            sleepNeedMin: overview.sleep.sleepNeedMin > 0 ? overview.sleep.sleepNeedMin : nil,
            spo2Avg: overview.spo2Avg,
            steps: overview.steps,
            activeCalories: Double(overview.activeCalories),
            strainPct: overview.strain.strainPct,
            stressAvg: overview.stress.avg.map { Double($0) },
            healthStatus: overview.healthMonitor.status.rawValue,
            healthSignals: overview.healthMonitor.signals.map { signal in
                HealthSignalSummary(
                    key: signal.key.rawValue,
                    severity: signal.severity.rawValue,
                    value: signal.value,
                    zScore: signal.zScore
                )
            },
            trainingLoadStatus: overview.trainingLoad.status.rawValue,
            acwr: overview.trainingLoad.acwr,
            vo2Max: overview.cardioFitness.vo2Max,
            fitnessAge: overview.cardioFitness.fitnessAge,
            hrvStatus: hrvStatus?.status.rawValue,
            hrvDeltaPct: hrvStatus?.deltaPct,
            comparisonRows: comparison.rows.map { Self.comparisonRow($0) },
            highlights: []
        )
        report.highlights = highlights(for: report)
        return report
    }

    /// 由 7 天每日总览 + 趋势响应构建周报：
    /// 恢复度 / HRV / 睡眠分数 / 静息心率 / 血氧 / 压力按有效天取均值；
    /// 步数与活动热量取 7 日合计；健康雷达取一周内最严重状态与各信号最严重项；
    /// 睡眠需求取有睡眠记录日的均值；HRV 状态取趋势响应。
    static func buildWeeklyReport(
        days: [DailyOverview],
        trends: TrendsResponse,
        generatedAt: Int
    ) -> HealthReport {
        let recoveryScore = averageInt(days.compactMap { $0.recovery.score })
        let recoveryZone: String
        if let score = recoveryScore {
            let allUnestablished = !days.isEmpty && days.allSatisfy {
                $0.recovery.zone == "calibrating" || $0.recovery.zone == "pending"
            }
            if allUnestablished {
                recoveryZone = days.contains { $0.recovery.zone == "calibrating" } ? "calibrating" : "pending"
            } else if score >= 67 {
                recoveryZone = "green"
            } else if score >= 34 {
                recoveryZone = "yellow"
            } else {
                recoveryZone = "red"
            }
        } else {
            recoveryZone = days.last?.recovery.zone ?? "pending"
        }

        let hrvAvg = average(days.compactMap { $0.hrvMs }).map { round1($0) }
        let rhrAvg = averageInt(days.compactMap { $0.restingHrBpm })
        let sleepScore = averageInt(days.compactMap { $0.sleep.score })
        let sleepDurations = days.map { $0.sleep.durationMin }.filter { $0 > 0 }
        let sleepDurationMin: Int
        if sleepDurations.isEmpty {
            sleepDurationMin = 0
        } else {
            let total = sleepDurations.reduce(0, +)
            sleepDurationMin = jsRoundInt(Double(total) / Double(sleepDurations.count))
        }
        // 仅取有睡眠记录日的动态睡眠需求（无睡眠日的 `sleepNeedMin` 只是占位基础值），全部无值时为 nil（要点回退 450）。
        let sleepNeeds = days.filter { $0.sleep.durationMin > 0 && $0.sleep.sleepNeedMin > 0 }
            .map { $0.sleep.sleepNeedMin }
        let sleepNeedMin: Int? = sleepNeeds.isEmpty
            ? nil
            : jsRoundInt(Double(sleepNeeds.reduce(0, +)) / Double(sleepNeeds.count))
        let spo2Avg = average(days.compactMap { $0.spo2Avg }).map { round1($0) }
        let steps = days.reduce(0) { $0 + $1.steps }
        let activeCalories = Double(days.reduce(0) { $0 + $1.activeCalories })
        // 仅统计有 HR 样本的有效日，避免无数据日按 0 拉低周均值。
        let strainValues = days.filter { $0.strain.sampleCount > 0 }.map { $0.strain.strainPct }.filter { $0.isFinite }
        let strainPct: Double
        if strainValues.isEmpty {
            strainPct = 0
        } else {
            strainPct = round1(strainValues.reduce(0.0, +) / Double(strainValues.count))
        }
        let stressAvg = average(days.compactMap { $0.stress.avg.map { Double($0) } }).map { round1($0) }

        let latest = days.last
        // 一周健康雷达状态取最严重：alert > watch > normal > calibrating；空周为 calibrating。
        let healthStatus = Self.worstHealthStatus(days.map { $0.healthMonitor.status })
        // 一周信号按 key 聚合最严重 severity（同级取较晚日期），顺序按 HealthMonitor 固定信号顺序。
        let healthSignals = Self.weeklyHealthSignals(days)
        // `buildTrends` 保证 `trends.points.count == days` 且最后日期 == 请求 endDate，因此该表达式即报告结束日。
        let targetDate = trends.points.last?.date ?? days.last?.date ?? ""
        let vo2Max = trends.cardioFitness.vo2Max ?? latest?.cardioFitness.vo2Max
        let fitnessAge = trends.cardioFitness.fitnessAge ?? latest?.cardioFitness.fitnessAge

        var report = HealthReport(
            targetDate: targetDate,
            generatedAt: generatedAt,
            isWeekly: true,
            recoveryScore: recoveryScore,
            recoveryZone: recoveryZone,
            hrvMs: hrvAvg,
            restingHr: rhrAvg,
            sleepScore: sleepScore,
            sleepDurationMin: sleepDurationMin,
            sleepNeedMin: sleepNeedMin,
            spo2Avg: spo2Avg,
            steps: steps,
            activeCalories: activeCalories,
            strainPct: strainPct,
            stressAvg: stressAvg,
            healthStatus: healthStatus,
            healthSignals: healthSignals,
            trainingLoadStatus: trends.trainingLoad.status.rawValue,
            acwr: trends.trainingLoad.acwr,
            vo2Max: vo2Max,
            fitnessAge: fitnessAge,
            hrvStatus: trends.hrvStatus?.status.rawValue,
            hrvDeltaPct: trends.hrvStatus?.deltaPct,
            comparisonRows: trends.periodComparison.rows.map { Self.comparisonRow($0) },
            highlights: []
        )
        report.highlights = highlights(for: report)
        return report
    }

    /// 一周健康雷达整体状态：取最严重（alert > watch > normal > calibrating）。
    static func worstHealthStatus(_ statuses: [HealthMonitorStatus]) -> String {
        var worst = HealthMonitorStatus.calibrating
        for status in statuses {
            if Self.healthStatusRank(status) > Self.healthStatusRank(worst) {
                worst = status
            }
        }
        return worst.rawValue
    }

    private static func healthStatusRank(_ status: HealthMonitorStatus) -> Int {
        switch status {
        case .calibrating: return 0
        case .normal: return 1
        case .watch: return 2
        case .alert: return 3
        }
    }

    private static func signalSeverityRank(_ severity: HealthSignalSeverity) -> Int {
        switch severity {
        case .noData: return 0
        case .normal: return 1
        case .elevated: return 2
        case .alert: return 3
        }
    }

    /// 一周信号聚合：对每个信号 key 取最严重 severity（同级取较晚日期条目），
    /// 输出顺序按 `HealthMonitor` 固定信号顺序（rhr → hrv → spo2 → breath_rate）；无数据返回空数组。
    static func weeklyHealthSignals(_ days: [DailyOverview]) -> [HealthSignalSummary] {
        let keyOrder: [HealthSignalKey] = [.rhr, .hrv, .spo2, .breathRate]
        var chosen: [HealthSignalKey: (severity: HealthSignalSeverity, signal: HealthMonitorSignal)] = [:]
        for day in days {
            for signal in day.healthMonitor.signals {
                if let existing = chosen[signal.key] {
                    // 同级取较晚日期（遍历按日期递增，用 >= 让后者覆盖）。
                    if Self.signalSeverityRank(signal.severity) >= Self.signalSeverityRank(existing.severity) {
                        chosen[signal.key] = (signal.severity, signal)
                    }
                } else {
                    chosen[signal.key] = (signal.severity, signal)
                }
            }
        }
        // 先按固定顺序输出已知 key，再补任何未知 key（保持首次出现顺序，理论上不存在）。
        var orderedKeys: [HealthSignalKey] = keyOrder.filter { chosen[$0] != nil }
        for day in days {
            for signal in day.healthMonitor.signals where !orderedKeys.contains(signal.key) {
                orderedKeys.append(signal.key)
            }
        }
        return orderedKeys.compactMap { key in
            guard let item = chosen[key] else { return nil }
            return HealthSignalSummary(
                key: item.signal.key.rawValue,
                severity: item.severity.rawValue,
                value: item.signal.value,
                zScore: item.signal.zScore
            )
        }
    }

    // MARK: - 中文要点（highlights）

    /// 基于报告字段生成中文要点列表（纯函数，不读取 `report.highlights`，可独立调用）。
    /// 顺序：恢复度 → 异常雷达 → 睡眠 → HRV →（有 hrvStatus 时）HRV 7 日状态 → 负荷/ACWR → VO₂max → 体能年龄。
    /// 至少返回恢复度与雷达两条，保证列表非空。
    static func highlights(for report: HealthReport) -> [String] {
        var out: [String] = []

        // 1. 恢复度
        if let score = report.recoveryScore {
            switch report.recoveryZone {
            case "green":
                out.append("恢复度 \(score)（绿区，状态良好）")
            case "yellow":
                out.append("恢复度 \(score)（黄区，注意休息）")
            case "red":
                out.append("恢复度 \(score)（红区，建议休整）")
            case "calibrating":
                out.append("恢复度 \(score)（校准中）")
            case "pending":
                out.append("恢复度 \(score)（待数据）")
            default:
                out.append("恢复度 \(score)（\(report.recoveryZone)）")
            }
        } else if report.recoveryZone == "calibrating" {
            out.append("恢复度：校准中（正在建立个人基线）")
        } else {
            out.append("恢复度：暂无数据")
        }

        // 2. 身体异常雷达
        switch report.healthStatus {
        case "normal":
            out.append("身体异常雷达：正常")
        case "watch":
            let flagged = report.healthSignals.filter { $0.severity == "elevated" || $0.severity == "alert" }.count
            out.append("身体异常雷达：留意（\(flagged) 项信号）")
        case "alert":
            out.append("身体异常雷达：建议减量")
        case "calibrating":
            out.append("身体异常雷达：校准中")
        default:
            out.append("身体异常雷达：\(report.healthStatus)")
        }

        // 3. 睡眠是否达标（优先使用报告记录的个人睡眠需求；无值时回退通用参考值 450 分钟并标注）
        if report.sleepDurationMin <= 0 {
            out.append("睡眠：暂无数据")
        } else {
            let target = report.sleepNeedMin ?? 450
            let sleepText = "睡眠 \(durationText(report.sleepDurationMin))"
            if report.sleepDurationMin >= target {
                out.append("\(sleepText)（达标）")
            } else if report.sleepNeedMin != nil {
                out.append("\(sleepText)（未达标，缺口 \(target - report.sleepDurationMin) 分）")
            } else {
                out.append("\(sleepText)（未达标，缺口 \(target - report.sleepDurationMin) 分，按通用参考值 450 分钟）")
            }
        }

        // 4. HRV（当日 / 周均夜间 HRV；若报告含 HRV 7 日趋势状态则紧随其后追加一行）
        if let hrv = report.hrvMs, hrv.isFinite {
            out.append("夜间 HRV \(fmt(hrv, decimals: 1)) ms")
        } else {
            out.append("夜间 HRV：暂无数据")
        }
        if let rawStatus = report.hrvStatus, !rawStatus.isEmpty {
            let label = Self.hrvStatusLabel(rawStatus)
            if let delta = report.hrvDeltaPct, delta.isFinite {
                out.append("HRV 7 日状态：\(label)（较基线 \(signed(delta, decimals: 1))%）")
            } else {
                out.append("HRV 7 日状态：\(label)")
            }
        }

        // 5. 训练负荷 / ACWR
        let loadText = trainingLoadLabel(report.trainingLoadStatus)
        if let acwr = report.acwr, acwr.isFinite {
            out.append("训练负荷：\(loadText)（ACWR \(fmt(acwr, decimals: 2))）")
        } else {
            out.append("训练负荷：\(loadText)")
        }

        // 6. VO₂max / 体能年龄（有则附加）
        if let vo2 = report.vo2Max, vo2.isFinite {
            out.append("VO₂max \(fmt(vo2, decimals: 1)) mL/kg/min")
        }
        if let age = report.fitnessAge {
            out.append("体能年龄 \(age) 岁")
        }

        return out
    }

    /// HRV 7 日趋势状态中文名：balanced「平衡」、unbalanced_low「偏低失衡」、low「偏低」、
    /// unbalanced_high「偏高」、calibrating「校准中」；未知值原样返回。
    static func hrvStatusLabel(_ rawStatus: String) -> String {
        switch rawStatus {
        case "balanced": return "平衡"
        case "unbalanced_low": return "偏低失衡"
        case "low": return "偏低"
        case "unbalanced_high": return "偏高"
        case "calibrating": return "校准中"
        default: return rawStatus
        }
    }

    // MARK: - 指标行（视图 / 预览 / PDF 共用）

    /// 核心指标行（标签 + 已格式化文本）。周报的均值/合计标注在标签中体现。
    static func metricRows(for report: HealthReport) -> [ReportMetricRow] {
        let avgSuffix = report.isWeekly ? "（周均）" : ""
        let sumSuffix = report.isWeekly ? "（7 日合计）" : ""

        let recoveryText: String
        if let score = report.recoveryScore {
            recoveryText = "\(score)（\(recoveryZoneLabel(report.recoveryZone))）"
        } else {
            recoveryText = recoveryZoneLabel(report.recoveryZone)
        }

        let sleepValue: String
        if report.sleepDurationMin > 0 {
            let duration = durationText(report.sleepDurationMin)
            if let score = report.sleepScore {
                sleepValue = "\(duration) · 评分 \(score)"
            } else {
                sleepValue = duration
            }
        } else {
            sleepValue = "—"
        }

        var rows: [ReportMetricRow] = []
        rows.append(ReportMetricRow(label: "恢复度\(avgSuffix)", value: recoveryText))
        rows.append(ReportMetricRow(label: "夜间 HRV\(avgSuffix)", value: report.hrvMs.map { "\(Self.fmt($0, decimals: 1)) ms" } ?? "—"))
        rows.append(ReportMetricRow(label: "静息心率\(avgSuffix)", value: report.restingHr.map { "\($0) bpm" } ?? "—"))
        rows.append(ReportMetricRow(label: "睡眠\(report.isWeekly ? "（日均）" : "")", value: sleepValue))
        rows.append(ReportMetricRow(label: "夜间血氧\(avgSuffix)", value: report.spo2Avg.map { "\(Self.fmt($0, decimals: 1))%" } ?? "—"))
        rows.append(ReportMetricRow(label: "步数\(sumSuffix)", value: "\(report.steps) 步"))
        rows.append(ReportMetricRow(label: "活动热量\(sumSuffix)", value: "\(jsRoundInt(report.activeCalories)) kcal"))
        rows.append(ReportMetricRow(label: "负荷\(avgSuffix)", value: "\(Self.fmt(report.strainPct, decimals: 1))%"))
        rows.append(ReportMetricRow(label: "压力\(avgSuffix)", value: report.stressAvg.map { "\(jsRoundInt($0))" } ?? "—"))
        rows.append(ReportMetricRow(label: "训练负荷", value: Self.trainingLoadLabel(report.trainingLoadStatus)))
        rows.append(ReportMetricRow(label: "ACWR", value: report.acwr.map { Self.fmt($0, decimals: 2) } ?? "—"))
        rows.append(ReportMetricRow(label: "VO₂max", value: report.vo2Max.map { "\(Self.fmt($0, decimals: 1)) mL/kg/min" } ?? "—"))
        rows.append(ReportMetricRow(label: "体能年龄", value: report.fitnessAge.map { "\($0) 岁" } ?? "—"))
        return rows
    }

    // MARK: - 中文标签 / 格式化映射（供视图与 PDF 复用）

    static func recoveryZoneLabel(_ zone: String) -> String {
        switch zone {
        case "green": return "绿区"
        case "yellow": return "黄区"
        case "red": return "红区"
        case "calibrating": return "校准中"
        case "pending": return "待数据"
        default: return zone
        }
    }

    static func healthStatusLabel(_ status: String) -> String {
        switch status {
        case "normal": return "正常"
        case "watch": return "留意"
        case "alert": return "建议减量"
        case "calibrating": return "校准中"
        default: return status
        }
    }

    static func severityLabel(_ severity: String) -> String {
        switch severity {
        case "normal": return "正常"
        case "elevated": return "偏高"
        case "alert": return "警示"
        case "no_data": return "无数据"
        default: return severity
        }
    }

    static func healthSignalLabel(_ key: String) -> String {
        switch key {
        case "rhr": return "静息心率"
        case "hrv": return "HRV"
        case "spo2": return "夜间血氧"
        case "breath_rate", "breathRate": return "呼吸频率"
        default: return key
        }
    }

    static func healthSignalValueText(key: String, value: Double?) -> String {
        guard let value = value, value.isFinite else { return "—" }
        switch key {
        case "rhr":
            return "\(jsRoundInt(value)) bpm"
        case "hrv":
            return "\(fmt(value, decimals: 1)) ms"
        case "spo2":
            return "\(fmt(value, decimals: 1))%"
        case "breath_rate", "breathRate":
            return "\(fmt(value, decimals: 1)) 次/分"
        default:
            return fmt(value, decimals: 1)
        }
    }

    static func trainingLoadLabel(_ status: String) -> String {
        switch status {
        case "calibrating": return "校准中"
        case "undertraining": return "训练不足"
        case "maintaining": return "维持"
        case "productive": return "有效提升"
        case "overreaching": return "过度负荷"
        default: return status
        }
    }

    static func metricLabel(_ key: String) -> String {
        switch key {
        case "recovery": return "恢复度"
        case "hrv": return "HRV"
        case "rhr": return "静息心率"
        case "sleep": return "睡眠"
        case "spo2": return "血氧"
        case "steps": return "步数"
        case "activeCalories": return "活动热量"
        case "strain": return "负荷"
        case "stress": return "压力"
        default: return key
        }
    }

    static func sentimentLabel(_ sentiment: String) -> String {
        switch sentiment {
        case "positive": return "改善"
        case "negative": return "下降"
        case "neutral": return "持平"
        default: return sentiment
        }
    }

    static func sentimentSymbol(_ sentiment: String) -> String {
        switch sentiment {
        case "positive": return "▲"
        case "negative": return "▼"
        case "neutral": return "•"
        default: return "•"
        }
    }

    /// 对比表今日值文本（按指标键格式化）。
    static func comparisonValueText(key: String, value: Double) -> String {
        guard value.isFinite else { return "—" }
        switch key {
        case "recovery":
            return "\(jsRoundInt(value))"
        case "hrv":
            return "\(fmt(value, decimals: 1)) ms"
        case "rhr":
            return "\(fmt(value, decimals: 1)) bpm"
        case "sleep":
            return compactMinutes(value)
        case "spo2":
            return "\(fmt(value, decimals: 1))%"
        case "steps":
            return "\(jsRoundInt(value))"
        case "activeCalories":
            return "\(jsRoundInt(value)) kcal"
        case "strain":
            return "\(jsRoundInt(value))%"
        case "stress":
            return "\(jsRoundInt(value))"
        default:
            return fmt(value, decimals: 1)
        }
    }

    /// 对比表差值文本（带符号，按指标键追加单位）。
    static func comparisonDeltaText(key: String, delta: Double?) -> String {
        guard let delta = delta, delta.isFinite else { return "—" }
        switch key {
        case "recovery", "steps", "activeCalories", "stress":
            return signed(delta, decimals: 0)
        case "hrv":
            return signed(delta, decimals: 1) + " ms"
        case "rhr":
            return signed(delta, decimals: 1) + " bpm"
        case "sleep":
            return signed(delta, decimals: 0) + " 分"
        case "spo2":
            return signed(delta, decimals: 1) + "%"
        case "strain":
            return signed(delta, decimals: 0) + "%"
        default:
            return signed(delta, decimals: 1)
        }
    }

    // MARK: - PDF 渲染

    /// 异步渲染 PDF：把同步绘制切到全局并发队列（userInitiated）执行，避免在主线程阻塞。
    /// `UIGraphicsPDFRenderer` / `NSAttributedString` / `UIFont` 可在任意线程使用，绘制过程不访问任何 UI 视图或 `@MainActor` 状态。
    static func renderPDF(report: HealthReport, highlights: [String]) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: Self.renderPDFSync(report: report, highlights: highlights))
            }
        }
    }

    /// 使用 `UIGraphicsPDFRenderer` 绘制 A4（595×842pt）多页健康分析报告：
    /// 标题、要点摘要、核心指标、多期对比、异常雷达信号；内容超出页面时自动分页。
    /// 仅供 `renderPDF` 在后台队列调用；除绘图外不访问 UI / 主线程状态。
    private static func renderPDFSync(report: HealthReport, highlights: [String]) -> Data? {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        let margin: CGFloat = 40
        let contentWidth = pageRect.width - margin * 2
        let bottomLimit: CGFloat = pageRect.height - 56

        let labelFont = UIFont.systemFont(ofSize: 11)
        let valueFont = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let bodyFont = UIFont.systemFont(ofSize: 12)
        let tableHeaderFont = UIFont.boldSystemFont(ofSize: 10)
        let tableValueFont = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

        let generatedText: String = {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "yyyy-MM-dd HH:mm"
            return df.string(from: Date(timeIntervalSince1970: Double(report.generatedAt)))
        }()

        let comparisonWidths: [CGFloat] = [80, 115, 105, 105, 110]
        let signalWidths: [CGFloat] = [130, 100, 150, 135]

        // PDF 页面固定为白底，文字使用固定深色（不随系统深色模式变化，避免白底白字）。
        let ink = UIColor(white: 0.1, alpha: 1)
        let mutedInk = UIColor(white: 0.42, alpha: 1)
        let ruleColor = UIColor(white: 0.8, alpha: 1).cgColor

        return renderer.pdfData { ctx in
            var y: CGFloat = 48
            var pageNumber = 0

            func drawFooter(_ n: Int) {
                let attr = NSAttributedString(string: "MiHealth 健康分析报告 · 第 \(n) 页", attributes: [
                    .font: UIFont.systemFont(ofSize: 9),
                    .foregroundColor: mutedInk,
                ])
                attr.draw(
                    with: CGRect(x: margin, y: pageRect.height - 32, width: contentWidth, height: 14),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
            }

            func beginPage() {
                if pageNumber > 0 { drawFooter(pageNumber) }
                ctx.beginPage()
                pageNumber += 1
                ctx.cgContext.setFillColor(UIColor.white.cgColor)
                ctx.cgContext.fill(pageRect)
                y = 48
            }

            func textHeight(_ text: String, font: UIFont, width: CGFloat) -> CGFloat {
                let attr = NSAttributedString(string: text, attributes: [.font: font])
                let rect = attr.boundingRect(
                    with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                return max(1, rect.height.rounded(.up))
            }

            func ensureSpace(_ h: CGFloat) {
                if pageNumber == 0 {
                    beginPage()
                } else if y + h > bottomLimit {
                    beginPage()
                }
            }

            @discardableResult
            func drawText(
                _ text: String,
                font: UIFont,
                color: UIColor,
                indent: CGFloat = 0,
                spacingAfter: CGFloat = 4
            ) -> CGFloat {
                let width = contentWidth - indent
                let h = textHeight(text, font: font, width: width)
                ensureSpace(h)
                let rect = CGRect(x: margin + indent, y: y, width: width, height: h)
                NSAttributedString(string: text, attributes: [
                    .font: font,
                    .foregroundColor: color,
                ]).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                y += h + spacingAfter
                return h
            }

            func drawSectionTitle(_ title: String) {
                ensureSpace(36)
                y += 4
                drawText(title, font: UIFont.boldSystemFont(ofSize: 15), color: ink, spacingAfter: 8)
                ctx.cgContext.setStrokeColor(ruleColor)
                ctx.cgContext.setLineWidth(0.5)
                ctx.cgContext.move(to: CGPoint(x: margin, y: y - 4))
                ctx.cgContext.addLine(to: CGPoint(x: pageRect.width - margin, y: y - 4))
                ctx.cgContext.strokePath()
                y += 6
            }

            func drawRow(cells: [String], widths: [CGFloat], font: UIFont, color: UIColor, spacingAfter: CGFloat = 4) {
                let count = min(cells.count, widths.count)
                guard count > 0 else { return }
                var rowHeight: CGFloat = 0
                for i in 0..<count {
                    rowHeight = max(rowHeight, textHeight(cells[i], font: font, width: widths[i] - 4))
                }
                ensureSpace(rowHeight)
                var x = margin
                for i in 0..<count {
                    let w = widths[i] - 4
                    let h = textHeight(cells[i], font: font, width: w)
                    let rect = CGRect(x: x, y: y, width: w, height: h)
                    NSAttributedString(string: cells[i], attributes: [
                        .font: font,
                        .foregroundColor: color,
                    ]).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                    x += widths[i]
                }
                y += rowHeight + spacingAfter
            }

            // 起始页
            ensureSpace(0)

            // 标题区
            drawText("健康分析报告", font: UIFont.boldSystemFont(ofSize: 24), color: ink, spacingAfter: 4)
            drawText(
                "\(report.isWeekly ? "周报" : "日报") · \(report.targetDate)",
                font: UIFont.systemFont(ofSize: 13),
                color: mutedInk,
                spacingAfter: 2
            )
            drawText(
                "生成时间：\(generatedText)",
                font: UIFont.systemFont(ofSize: 10),
                color: mutedInk,
                spacingAfter: 12
            )

            // 要点摘要
            drawSectionTitle("要点摘要")
            let highlightItems = highlights.isEmpty ? report.highlights : highlights
            if highlightItems.isEmpty {
                drawText("暂无要点", font: bodyFont, color: mutedInk, spacingAfter: 4)
            } else {
                for item in highlightItems {
                    drawText("• \(item)", font: bodyFont, color: ink, indent: 4, spacingAfter: 4)
                }
            }

            // 核心指标
            drawSectionTitle("核心指标")
            let metricWidths: [CGFloat] = [150, contentWidth - 150]
            for row in Self.metricRows(for: report) {
                let rowHeight = max(
                    textHeight(row.label, font: labelFont, width: metricWidths[0] - 4),
                    textHeight(row.value, font: valueFont, width: metricWidths[1] - 4)
                )
                ensureSpace(rowHeight)
                NSAttributedString(string: row.label, attributes: [
                    .font: labelFont,
                    .foregroundColor: mutedInk,
                ]).draw(
                    with: CGRect(x: margin, y: y, width: metricWidths[0] - 4, height: rowHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                NSAttributedString(string: row.value, attributes: [
                    .font: valueFont,
                    .foregroundColor: ink,
                ]).draw(
                    with: CGRect(x: margin + metricWidths[0], y: y, width: metricWidths[1] - 4, height: rowHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                )
                y += rowHeight + 3
            }

            // 多期对比
            drawSectionTitle("多期对比（今日 vs 7 日 vs 30 日）")
            if report.comparisonRows.isEmpty {
                drawText("暂无对比数据", font: bodyFont, color: mutedInk, spacingAfter: 4)
            } else {
                drawRow(
                    cells: ["指标", "今日", "7 天变化", "30 天变化", "趋势"],
                    widths: comparisonWidths,
                    font: tableHeaderFont,
                    color: mutedInk,
                    spacingAfter: 5
                )
                for row in report.comparisonRows {
                    drawRow(
                        cells: [
                            Self.metricLabel(row.key),
                            Self.comparisonValueText(key: row.key, value: row.today),
                            Self.comparisonDeltaText(key: row.key, delta: row.delta7),
                            Self.comparisonDeltaText(key: row.key, delta: row.delta30),
                            Self.sentimentLabel(row.sentiment),
                        ],
                        widths: comparisonWidths,
                        font: tableValueFont,
                        color: ink,
                        spacingAfter: 3
                    )
                }
            }

            // 异常雷达
            drawSectionTitle("异常雷达")
            drawText(
                "整体状态：\(Self.healthStatusLabel(report.healthStatus))",
                font: bodyFont,
                color: ink,
                spacingAfter: 6
            )
            if report.healthSignals.isEmpty {
                drawText("暂无信号数据", font: bodyFont, color: mutedInk, spacingAfter: 4)
            } else {
                drawRow(
                    cells: ["信号", "状态", "数值", "Z 分数"],
                    widths: signalWidths,
                    font: tableHeaderFont,
                    color: mutedInk,
                    spacingAfter: 5
                )
                for signal in report.healthSignals {
                    let zText = signal.zScore.map { String(format: "%+.2f", $0) } ?? "—"
                    drawRow(
                        cells: [
                            Self.healthSignalLabel(signal.key),
                            Self.severityLabel(signal.severity),
                            Self.healthSignalValueText(key: signal.key, value: signal.value),
                            zText,
                        ],
                        widths: signalWidths,
                        font: tableValueFont,
                        color: ink,
                        spacingAfter: 3
                    )
                }
            }

            // 末页页脚
            drawFooter(pageNumber)
        }
    }

    // MARK: - 内部聚合与格式化辅助

    private static func comparisonRow(_ row: ComparisonMetricRow) -> ComparisonReportRow {
        ComparisonReportRow(
            key: row.key.rawValue,
            today: row.todayValue,
            delta7: row.w7.delta,
            delta30: row.w30.delta,
            sentiment: row.w7.sentiment.rawValue
        )
    }

    private static func average(_ values: [Double]) -> Double? {
        let valid = values.filter { $0.isFinite }
        guard !valid.isEmpty else { return nil }
        return valid.reduce(0.0, +) / Double(valid.count)
    }

    private static func averageInt(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return jsRoundInt(Double(values.reduce(0, +)) / Double(values.count))
    }

    private static func fmt(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "—" }
        return String(format: "%.\(decimals)f", value)
    }

    private static func signed(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "—" }
        if value == 0 { return String(format: "%.\(decimals)f", 0.0) }
        let absText = String(format: "%.\(decimals)f", abs(value))
        return (value > 0 ? "+" : "-") + absText
    }

    /// 分钟 → 「X 小时 Y 分」（不足 1 小时仅显示「Y 分」）。
    private static func durationText(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 { return "\(h) 小时 \(m) 分" }
        return "\(m) 分"
    }

    /// 分钟紧凑文本（对比表用）："8时0分" / "45分"。
    private static func compactMinutes(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let total = jsRoundInt(value)
        let h = total / 60
        let m = total % 60
        if h > 0 { return "\(h)时\(m)分" }
        return "\(m)分"
    }
}
