import SwiftUI
import MiHealthCore

// MARK: - 通用几何

private let trendH: Double = 148
private let trendTotalH: Double = 166

private func xPos(_ i: Int, _ n: Int, _ left: Double, _ right: Double) -> Double {
    if n <= 1 { return (left + right) / 2 }
    return left + Double(i) / Double(n - 1) * (right - left)
}

private func barXPos(_ i: Int, _ n: Int, _ left: Double, _ right: Double) -> Double {
    if n <= 1 { return (left + right) / 2 }
    return left + Double(i) / Double(n - 1) * (right - left)
}

// MARK: - 恢复度 vs 负荷

struct RecoveryStrainChart: View {
    let points: [TrendPoint]
    @State private var activeIdx: Int?

    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 14

    var body: some View {
        if points.isEmpty {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let barW = min(16, max(3, (w - padX - padR) / Double(points.count) - 2))
                let plotLeft = padX + barW / 2
                let plotRight = w - padR - barW / 2
                let toX: (Int) -> Double = { i in barXPos(i, points.count, plotLeft, plotRight) }
                let toY: (Double) -> Double = { pct in
                    trendH - padY - min(100, max(0, pct)) / 100 * (trendH - 2 * padY)
                }
                let active: TrendPoint? = activeIdx.flatMap { $0 < points.count ? points[$0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        // 网格线
                        for tick in [0.0, 50.0, 100.0] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        // 恢复度柱
                        for (i, p) in points.enumerated() {
                            guard let score = p.recoveryScore, score.isFinite else { continue }
                            let x = toX(i) * sx
                            let y = toY(score) * sy
                            let bottom = (trendH - padY) * sy
                            let rect = CGRect(x: x - barW / 2 * sx, y: y, width: barW * sx, height: max(2 * sy, bottom - y))
                            let color = Fmt.recoveryZoneColor(p.recoveryZone)
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5 * sx),
                                     with: .color(color.opacity(activeIdx == i ? 0.9 : 0.6)))
                        }
                        // 负荷折线
                        var line = Path()
                        for (i, p) in points.enumerated() {
                            let pt = CGPoint(x: toX(i) * sx, y: toY(p.strainPct) * sy)
                            if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                        }
                        ctx.stroke(line, with: .color(Palette.cyan), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        if points.count == 1 {
                            let pt = CGPoint(x: toX(0) * sx, y: toY(points[0].strainPct) * sy)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)), with: .color(Palette.cyan))
                        }
                        // 选中元素
                        if let active, let idx = activeIdx {
                            let x = toX(idx) * sx
                            var v = Path()
                            v.move(to: CGPoint(x: x, y: padY * sy))
                            v.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(v, with: .color(Palette.cyan.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            let y = toY(active.strainPct) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(Palette.cyan.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(Palette.cyan))
                        }
                        // X 轴首尾标签
                        let firstText = Text(Fmt.shortMonthDay(points[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(points[points.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<points.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                        .onEnded { _ in }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Copy.recovery) \(active.recoveryScore.map { "\(Int(JsMath.round($0)))%" } ?? "—")")
                                        .foregroundStyle(Fmt.recoveryZoneColor(active.recoveryZone))
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Copy.strain) \(Int(JsMath.round(active.strainPct)))%")
                                        .foregroundStyle(Palette.cyan)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 220, g.size.width * ratio - 110)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}

// MARK: - 基线折线图（HRV / RHR）

struct BaselinePoint: Identifiable {
    let id = UUID()
    let date: String
    let value: Double?
}

struct BaselineLineChart: View {
    let points: [BaselinePoint]
    let mean: Double?
    let std: Double?
    let color: Color
    let unit: String
    @State private var activeIdx: Int?

    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 16

    private var boundsMinV: Double {
        var minVal = points.compactMap { $0.value }.filter { $0.isFinite }.min() ?? 0
        if let mean { minVal = min(minVal, mean) }
        if let mean, let std { minVal = min(minVal, mean - std) }
        return max(0, floor(minVal - 4))
    }

    private var boundsMaxV: Double {
        var maxVal = points.compactMap { $0.value }.filter { $0.isFinite }.max() ?? 0
        if let mean { maxVal = max(maxVal, mean) }
        if let mean, let std { maxVal = max(maxVal, mean + std) }
        return max(boundsMinV + 10, ceil(maxVal + 4))
    }

    var body: some View {
        let valid = points.enumerated().filter { ($0.element.value ?? .nan).isFinite }
        if valid.isEmpty {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let minV = boundsMinV
                let maxV = boundsMaxV
                let spanV = max(10, maxV - minV)
                let toX: (Int) -> Double = { i in xPos(i, points.count, padX, w - padR) }
                let toY: (Double) -> Double = { v in
                    let clamped = min(maxV, max(minV, v))
                    return trendH - padY - (clamped - minV) / spanV * (trendH - 2 * padY)
                }
                let midTick = JsMath.round((minV + maxV) / 2)
                let active: BaselinePoint? = activeIdx.flatMap { $0 < points.count ? points[$0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        for tick in [minV, midTick, maxV] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(JsMath.round(tick)))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        if let mean, let std {
                            let top = toY(mean + std) * sy
                            let bottom = toY(mean - std) * sy
                            let rect = CGRect(x: padX * sx, y: top, width: (w - padX - padR) * sx, height: max(2 * sy, bottom - top))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 4 * sx), with: .color(color.opacity(0.12)))
                            var meanLine = Path()
                            meanLine.move(to: CGPoint(x: padX * sx, y: toY(mean) * sy))
                            meanLine.addLine(to: CGPoint(x: size.width - padR * sx, y: toY(mean) * sy))
                            ctx.stroke(meanLine, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1.4, dash: [4, 4]))
                        }
                        var path = Path()
                        var penDown = false
                        for (i, p) in points.enumerated() {
                            guard let v = p.value, v.isFinite else { penDown = false; continue }
                            let pt = CGPoint(x: toX(i) * sx, y: toY(v) * sy)
                            if penDown { path.addLine(to: pt) } else { path.move(to: pt); penDown = true }
                        }
                        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        for (i, p) in points.enumerated() {
                            guard let v = p.value, v.isFinite else { continue }
                            let pt = CGPoint(x: toX(i) * sx, y: toY(v) * sy)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)), with: .color(color))
                        }
                        if let active, let idx = activeIdx, let v = active.value, v.isFinite {
                            let x = toX(idx) * sx
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(vline, with: .color(color.opacity(0.4)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            let y = toY(v) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(color.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(color))
                        }
                        let firstText = Text(Fmt.shortMonthDay(points[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(points[points.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<points.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active, let v = active.value, v.isFinite {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Fmt.fixed(v, 1)) \(unit)")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(color)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 180, g.size.width * ratio - 90)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}

// MARK: - 压力趋势（柱状 + 均值线）

struct StressTrendChart: View {
    let points: [TrendPoint]
    let avgStress: Double?
    let avgLabel: String
    let highTimeLabel: String
    @State private var activeIdx: Int?

    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 14

    var body: some View {
        let validPoints = points
        let hasAny = validPoints.contains { ($0.stressAvg ?? 0).isFinite && ($0.stressAvg ?? 0) > 0 }
        if !hasAny {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let barW = max(3, min(16, (w - padX - padR) / Double(max(1, validPoints.count)) - 2))
                let plotLeft = padX + barW / 2
                let plotRight = w - padR - barW / 2
                let toX: (Int) -> Double = { i in barXPos(i, validPoints.count, plotLeft, plotRight) }
                let toY: (Double) -> Double = { v in
                    trendH - padY - min(100, max(0, v)) / 100 * (trendH - 2 * padY)
                }
                let safeAvg: Double? = (avgStress ?? 0) > 0 ? avgStress : nil
                let active: TrendPoint? = activeIdx.flatMap { $0 < validPoints.count ? validPoints[$0] : nil }
                let activeVal: Double? = active.flatMap { ($0.stressAvg ?? 0).isFinite && ($0.stressAvg ?? 0) > 0 ? $0.stressAvg : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        for tick in [0.0, 30.0, 60.0, 100.0] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        if let safeAvg {
                            var avgLine = Path()
                            avgLine.move(to: CGPoint(x: padX * sx, y: toY(safeAvg) * sy))
                            avgLine.addLine(to: CGPoint(x: size.width - padR * sx, y: toY(safeAvg) * sy))
                            ctx.stroke(avgLine, with: .color(Palette.sky.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                        for (i, p) in validPoints.enumerated() {
                            guard let v = p.stressAvg, v.isFinite, v > 0 else { continue }
                            let x = toX(i) * sx
                            let y = toY(v) * sy
                            let bottom = (trendH - padY) * sy
                            let rect = CGRect(x: x - barW / 2 * sx, y: y, width: barW * sx, height: max(2 * sy, bottom - y))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5 * sx),
                                     with: .color(Fmt.stressZoneColor(v).opacity(activeIdx == i ? 0.95 : 0.68)))
                        }
                        if let activeVal, let idx = activeIdx {
                            let x = toX(idx) * sx
                            let y = toY(activeVal) * sy
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(vline, with: .color(Fmt.stressZoneColor(activeVal).opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(Fmt.stressZoneColor(activeVal).opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(Fmt.stressZoneColor(activeVal)))
                        }
                        let firstText = Text(Fmt.shortMonthDay(validPoints[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(validPoints[validPoints.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<validPoints.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active, let v = activeVal {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(avgLabel) \(Int(JsMath.round(v)))")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Fmt.stressZoneColor(v))
                                    if active.highStressMin > 0 {
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("\(highTimeLabel) \(Fmt.minutes(active.highStressMin))")
                                            .foregroundStyle(Palette.amber)
                                    }
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 240, g.size.width * ratio - 120)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}

// MARK: - 睡眠趋势（评分柱 + 时长柱/线，双指标合并展示）

struct SleepTrendChart: View {
    let points: [TrendPoint]
    @State private var activeIdx: Int?

    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 14

    var body: some View {
        let hasData = points.contains { ($0.sleepScore ?? 0) > 0 || $0.sleepDurationMin > 0 }
        if !hasData {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let barW = max(3, min(16, (w - padX - padR) / Double(max(1, points.count)) - 2))
                let plotLeft = padX + barW / 2
                let plotRight = w - padR - barW / 2
                let toX: (Int) -> Double = { i in barXPos(i, points.count, plotLeft, plotRight) }
                let toY: (Double) -> Double = { v in
                    trendH - padY - min(100, max(0, v)) / 100 * (trendH - 2 * padY)
                }
                let maxDur = max(1, points.map { $0.sleepDurationMin }.max() ?? 0)
                let active: TrendPoint? = activeIdx.flatMap { $0 < points.count ? points[$0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        for tick in [0.0, 50.0, 100.0] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        // 睡眠时长（浅色细柱，按最大时长归一化）
                        for (i, p) in points.enumerated() where p.sleepDurationMin > 0 {
                            let x = toX(i) * sx
                            let pct = p.sleepDurationMin / maxDur * 100
                            let y = toY(pct) * sy
                            let bottom = (trendH - padY) * sy
                            let rect = CGRect(x: x - barW * 0.28 * sx, y: y, width: barW * 0.56 * sx, height: max(2 * sy, bottom - y))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 2 * sx), with: .color(Palette.sky.opacity(activeIdx == i ? 0.55 : 0.3)))
                        }
                        // 睡眠评分（主柱）
                        for (i, p) in points.enumerated() {
                            guard let score = p.sleepScore, score.isFinite, score > 0 else { continue }
                            let x = toX(i) * sx
                            let y = toY(score) * sy
                            let bottom = (trendH - padY) * sy
                            let rect = CGRect(x: x - barW / 2 * sx, y: y, width: barW * sx, height: max(2 * sy, bottom - y))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5 * sx),
                                     with: .color(Palette.indigo.opacity(activeIdx == i ? 0.95 : 0.72)))
                        }
                        if let active, let idx = activeIdx {
                            let x = toX(idx) * sx
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(vline, with: .color(Palette.indigo.opacity(0.4)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            if let score = active.sleepScore, score > 0 {
                                let y = toY(score) * sy
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(Palette.indigo.opacity(0.22)))
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(Palette.indigo))
                            }
                        }
                        let firstText = Text(Fmt.shortMonthDay(points[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(points[points.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<points.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Copy.sleep) \(active.sleepScore.map { "\(Int(JsMath.round($0)))" } ?? "—")")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Palette.indigo)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text(Fmt.minutes(active.sleepDurationMin))
                                        .foregroundStyle(Palette.sky)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 240, g.size.width * ratio - 120)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}

// MARK: - 血氧趋势（折线）

struct Spo2TrendChart: View {
    let points: [TrendPoint]
    @State private var activeIdx: Int?

    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 16

    var body: some View {
        let hasData = points.contains { $0.spo2Avg != nil }
        if !hasData {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let values = points.compactMap { $0.spo2Avg }.filter { $0.isFinite }
                let rawMin = values.min() ?? 90
                let rawMax = values.max() ?? 100
                let minV = max(80, floor(rawMin - 1))
                let maxV = min(100, max(minV + 4, ceil(rawMax + 1)))
                let spanV = max(1, maxV - minV)
                let toX: (Int) -> Double = { i in xPos(i, points.count, padX, w - padR) }
                let toY: (Double) -> Double = { v in
                    let clamped = min(maxV, max(minV, v))
                    return trendH - padY - (clamped - minV) / spanV * (trendH - 2 * padY)
                }
                let midTick = JsMath.round((minV + maxV) / 2)
                let active: TrendPoint? = activeIdx.flatMap { $0 < points.count ? points[activeIdx ?? 0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        for tick in [minV, midTick, maxV] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(JsMath.round(tick)))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        // 95% 参考线
                        if 95 > minV && 95 < maxV {
                            let y = toY(95) * sy
                            var ref = Path()
                            ref.move(to: CGPoint(x: padX * sx, y: y))
                            ref.addLine(to: CGPoint(x: size.width - padR * sx, y: y))
                            ctx.stroke(ref, with: .color(Palette.sky.opacity(0.35)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                        }
                        var path = Path()
                        var penDown = false
                        for (i, p) in points.enumerated() {
                            guard let v = p.spo2Avg, v.isFinite else { penDown = false; continue }
                            let pt = CGPoint(x: toX(i) * sx, y: toY(v) * sy)
                            if penDown { path.addLine(to: pt) } else { path.move(to: pt); penDown = true }
                        }
                        ctx.stroke(path, with: .color(Palette.sky), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        for (i, p) in points.enumerated() {
                            guard let v = p.spo2Avg, v.isFinite else { continue }
                            let pt = CGPoint(x: toX(i) * sx, y: toY(v) * sy)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)), with: .color(Palette.sky))
                        }
                        if let active, let idx = activeIdx, let v = active.spo2Avg, v.isFinite {
                            let x = toX(idx) * sx
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(vline, with: .color(Palette.sky.opacity(0.4)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            let y = toY(v) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(Palette.sky.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(Palette.sky))
                        }
                        let firstText = Text(Fmt.shortMonthDay(points[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(points[points.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<points.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active, let v = active.spo2Avg, v.isFinite {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Fmt.fixed(v, 1))%")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(v >= 95 ? Palette.sky : Palette.amber)
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 160, g.size.width * ratio - 80)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}

// MARK: - 热量趋势

struct CaloriesTrendChart: View {
    let points: [TrendPoint]
    let avgActiveCalories: Double?
    let bmrCalories: Double?
    let activeLabel: String
    let totalLabel: String
    @State private var activeIdx: Int?

    private let padX: Double = 42
    private let padR: Double = 12
    private let padY: Double = 14

    var body: some View {
        let maxActive = points.compactMap { $0.activeCalories }.filter { $0.isFinite && $0 > 0 }.max() ?? 0
        if maxActive <= 0 {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let barW = max(3, min(16, (w - padX - padR) / Double(max(1, points.count)) - 2))
                let plotLeft = padX + barW / 2
                let plotRight = w - padR - barW / 2
                let toX: (Int) -> Double = { i in barXPos(i, points.count, plotLeft, plotRight) }
                let maxVal = max(300, ceil(maxActive * 1.15 / 100) * 100)
                let toY: (Double) -> Double = { v in
                    trendH - padY - min(1, max(0, v / maxVal)) * (trendH - 2 * padY)
                }
                let midTick = JsMath.round(maxVal / 2)
                let active: TrendPoint? = activeIdx.flatMap { $0 < points.count ? points[$0] : nil }
                let activeCal: Double = (active?.activeCalories ?? 0).isFinite ? (active?.activeCalories ?? 0) : 0
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / trendTotalH
                        for tick in [0.0, midTick, maxVal] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(JsMath.round(tick)))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        if let avg = avgActiveCalories, avg > 0 {
                            var avgLine = Path()
                            avgLine.move(to: CGPoint(x: padX * sx, y: toY(avg) * sy))
                            avgLine.addLine(to: CGPoint(x: size.width - padR * sx, y: toY(avg) * sy))
                            ctx.stroke(avgLine, with: .color(Palette.amber.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                        for (i, p) in points.enumerated() {
                            guard p.activeCalories.isFinite, p.activeCalories > 0 else { continue }
                            let x = toX(i) * sx
                            let y = toY(p.activeCalories) * sy
                            let bottom = (trendH - padY) * sy
                            let rect = CGRect(x: x - barW / 2 * sx, y: y, width: barW * sx, height: max(2 * sy, bottom - y))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5 * sx),
                                     with: .color(Palette.amber.opacity(activeIdx == i ? 0.95 : 0.65)))
                        }
                        if let idx = activeIdx, activeCal > 0 {
                            let x = toX(idx) * sx
                            let y = toY(activeCal) * sy
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (trendH - padY) * sy))
                            ctx.stroke(vline, with: .color(Palette.amber.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(Palette.amber.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(Palette.amber))
                        }
                        let firstText = Text(Fmt.shortMonthDay(points[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(points[points.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (trendH + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (trendH + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: trendTotalH)
                    .overlay(
                        GeometryReader { g in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            guard g.size.width > 0 else { return }
                                            let vbX = Double(value.location.x / g.size.width) * w
                                            var best = 0
                                            var bestDist = Double.infinity
                                            for i in 0..<points.count {
                                                let d = abs(toX(i) - vbX)
                                                if d < bestDist { bestDist = d; best = i }
                                            }
                                            if activeIdx != best { activeIdx = best }
                                        }
                                )
                                .onTapGesture { activeIdx = nil }
                        }
                    )
                    if let active {
                        GeometryReader { g in
                            let ratio = min(0.85, max(0.15, ax / max(1, w)))
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(activeLabel) \(Fmt.groupedInteger(activeCal)) kcal")
                                        .foregroundStyle(Palette.amber)
                                    if let bmr = bmrCalories, activeCal > 0 {
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("\(totalLabel) \(Fmt.groupedInteger(activeCal + bmr))")
                                            .foregroundStyle(Palette.emerald)
                                    }
                                }
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                .fixedSize()
                                Spacer()
                            }
                            .frame(width: g.size.width, alignment: .leading)
                            .offset(x: max(0, min(g.size.width - 280, g.size.width * ratio - 140)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: trendTotalH)
        }
    }
}
