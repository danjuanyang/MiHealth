import SwiftUI
import Combine
import UIKit

/// 分析报告页：日期 / 日报周报切换 + 要点摘要 + 核心指标 + 多期对比 + 异常雷达 + 预览图 + PDF 分享导出。
/// 由今日页工具栏「报告」按钮以 sheet 方式打开（需注入 `AppContainer`）。
struct ReportView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ReportViewModel()

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    dateBar
                    content
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .navigationTitle("分析报告")
            .toolbar { toolbarContent }
            .task {
                await viewModel.load(container: container)
            }
            .onChange(of: viewModel.targetDate) { _, _ in
                Task { await viewModel.load(container: container) }
            }
            .onChange(of: viewModel.isWeekly) { _, _ in
                Task { await viewModel.load(container: container) }
            }
            // 数据版本变化（同步完成 / 清库 / 设置修改）时重新生成报告。
            .onReceive(container.syncManager.$dataVersion.dropFirst()) { _ in
                Task { await viewModel.load(container: container) }
            }
        }
    }

    // MARK: - 日期 / 类型栏

    private var dateBar: some View {
        GlassCard {
            Picker("报告类型", selection: $viewModel.isWeekly) {
                Text("日报").tag(false)
                Text("周报").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("报告类型")

            HStack(spacing: 12) {
                Button {
                    viewModel.selectPreviousDay()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("前一天")

                Spacer(minLength: 0)

                VStack(spacing: 2) {
                    Text(viewModel.isWeekly ? "截至 \(viewModel.targetDate)" : viewModel.targetDate)
                        .font(.headline.monospacedDigit())
                    Text(viewModel.isTodaySelected ? "今天" : "历史日期")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                if !viewModel.isTodaySelected {
                    Button("今日") {
                        viewModel.selectToday()
                    }
                    .font(.caption.weight(.semibold))
                }

                Button {
                    viewModel.selectNextDay()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 32, height: 32)
                }
                .disabled(!viewModel.canSelectNextDay())
                .accessibilityLabel("后一天")
            }
        }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("关闭") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Task { await viewModel.load(container: container) }
            } label: {
                if viewModel.loading {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .disabled(viewModel.loading)
            .accessibilityLabel("刷新报告")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if let url = viewModel.pdfURL {
                ShareLink(item: url) {
                    Label("分享 PDF", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let report = viewModel.report {
            // 同键刷新（如 dataVersion 变化）保留旧报告，同时提示正在重新生成。
            if viewModel.loading {
                ProgressView()
                    .padding(.top, 8)
            }
            if let message = viewModel.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            highlightsCard(report)
            metricsCard(report)
            if let comparison = viewModel.comparison {
                ComparisonCard(comparison: comparison)
            }
            radarCard(report)
            if let image = viewModel.previewImage {
                previewCard(image)
            }
            if let url = viewModel.pdfURL {
                ShareLink(item: url) {
                    Label("分享 / 导出 PDF", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        } else if viewModel.loading {
            ProgressView()
                .padding(.top, 40)
        } else if let message = viewModel.errorMessage {
            ContentUnavailableView(
                "无法生成报告",
                systemImage: "doc.text",
                description: Text(message)
            )
            .padding(.top, 20)
        } else {
            ContentUnavailableView("暂无报告数据", systemImage: "doc.text")
                .padding(.top, 20)
        }
    }

    private func highlightsCard(_ report: HealthReport) -> some View {
        GlassCard {
            CardTitle(
                title: "要点摘要",
                systemImage: "sparkles",
                trailing: report.isWeekly ? "周报" : "日报"
            )
            if report.highlights.isEmpty {
                Text("暂无要点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(report.highlights.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(report.highlights[i])
                                .font(.subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func metricsCard(_ report: HealthReport) -> some View {
        let rows = ReportService.metricRows(for: report)
        return GlassCard {
            CardTitle(title: "核心指标", systemImage: "list.bullet.rectangle")
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(rows.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rows[i].label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(rows[i].value)
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func radarCard(_ report: HealthReport) -> some View {
        let signals = report.healthSignals
        return GlassCard {
            CardTitle(
                title: "异常雷达",
                systemImage: "waveform.path.ecg",
                trailing: ReportService.healthStatusLabel(report.healthStatus)
            )
            if signals.isEmpty {
                Text("暂无信号数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(signals.indices, id: \.self) { i in
                        signalRow(signals[i])
                    }
                }
            }
        }
    }

    private func signalRow(_ signal: HealthSignalSummary) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(severityColor(signal.severity))
                .frame(width: 8, height: 8)
            Text(ReportService.healthSignalLabel(signal.key))
                .font(.caption)
                .frame(width: 72, alignment: .leading)
            Text(ReportService.healthSignalValueText(key: signal.key, value: signal.value))
                .font(.caption.monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .leading)
            if let z = signal.zScore {
                Text("Z \(TodayFormat.signedDouble(z, decimals: 1))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(ReportService.severityLabel(signal.severity))
                .font(.caption2)
                .foregroundStyle(severityColor(signal.severity))
        }
    }

    private func previewCard(_ image: UIImage) -> some View {
        GlassCard {
            CardTitle(title: "报告预览图", systemImage: "photo")
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func severityColor(_ severity: String) -> Color {
        switch severity {
        case "normal": return .green
        case "elevated": return .yellow
        case "alert": return .red
        default: return .gray
        }
    }
}

/// 报告摘要预览视图：由 `ImageRenderer` 渲染为图片（`ReportViewModel.renderPreview`）。
/// 使用显式浅色配色与非懒加载布局（Stack），避免深色模式与懒加载容器导致渲染异常。
struct ReportPreviewView: View {
    let report: HealthReport

    private var rows: [ReportMetricRow] {
        ReportService.metricRows(for: report)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("健康分析报告")
                    .font(.headline.bold())
                    .foregroundColor(.black)
                Text("\(report.isWeekly ? "周报" : "日报") · \(report.targetDate)")
                    .font(.caption)
                    .foregroundColor(.gray)
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(report.highlights.indices, id: \.self) { i in
                    Text("• \(report.highlights[i])")
                        .font(.caption)
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<((rows.count + 1) / 2), id: \.self) { pairIndex in
                    HStack(alignment: .top, spacing: 10) {
                        metricCell(rows[pairIndex * 2])
                        if pairIndex * 2 + 1 < rows.count {
                            metricCell(rows[pairIndex * 2 + 1])
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func metricCell(_ row: ReportMetricRow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.label)
                .font(.system(size: 9))
                .foregroundColor(.gray)
            Text(row.value)
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.black)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
