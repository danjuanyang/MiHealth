import SwiftUI
import Foundation
import Charts

/// 睡眠分期时间轴图（Swift Charts：每段用 `BarMark(xStart:xEnd:y:)` 横跨对应阶段行）。
struct SleepStagesChart: View {
    let stages: [SleepStage]

    /// 自上而下：清醒 / REM / 浅睡 / 深睡（分类轴 domain 顺序为自下而上）。
    private static let order: [Int] = [3, 2, 4, 5]

    var body: some View {
        if stages.isEmpty {
            Text("暂无睡眠分期数据")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Chart {
                ForEach(stages.indices, id: \.self) { i in
                    BarMark(
                        xStart: .value("开始", Date(timeIntervalSince1970: Double(stages[i].startTime))),
                        xEnd: .value("结束", Date(timeIntervalSince1970: Double(stages[i].endTime))),
                        y: .value("阶段", Self.label(stages[i].stage))
                    )
                    .foregroundStyle(Self.color(stages[i].stage))
                }
            }
            .chartYScale(domain: Self.order.map { Self.label($0) })
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .frame(height: 110)
        }
    }

    static func label(_ stage: Int) -> String {
        switch stage {
        case 2: return "浅睡"
        case 3: return "深睡"
        case 4: return "REM"
        case 5: return "清醒"
        default: return "其他"
        }
    }

    static func color(_ stage: Int) -> Color {
        switch stage {
        case 2: return .blue.opacity(0.55)
        case 3: return .indigo
        case 4: return .purple
        case 5: return .orange.opacity(0.8)
        default: return .gray
        }
    }
}
