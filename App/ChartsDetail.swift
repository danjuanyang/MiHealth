import SwiftUI
import MiHealthCore

// MARK: - 环形仪表

struct GaugeRing: View {
    let value: Int?
    let color: Color
    var sublabel: String? = nil
    var label: String? = nil
    var size: CGFloat = 108

    private let stroke: CGFloat = 9

    var body: some View {
        let radius = (size - stroke) / 2
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Palette.gaugeTrack, lineWidth: stroke)
                if let value {
                    Circle()
                        .trim(from: 0, to: min(1, max(0, CGFloat(value) / 100)))
                        .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 1) {
                    Text(value.map { "\($0)" } ?? "—")
                        .font(.system(size: size * 0.28, weight: .bold, design: .rounded))
                        .foregroundStyle(value != nil ? color : Color.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if let sublabel {
                        Text(sublabel)
                            .font(.system(size: max(9, size * 0.1), weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .padding(.horizontal, stroke + 4)
            }
            .frame(width: size, height: size)
            if let label {
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "")
        .accessibilityValue(value.map { "\($0)%" } ?? "—")
        .accessibilityHint(sublabel ?? "")
        .accessibilityIdentifier("gauge-\(label ?? "")")
        .frame(width: radius * 2 + stroke)
    }
}

// MARK: - 心率曲线（含步数叠加）

struct HeartRateLineChart: View {
    let points: [HeartRatePoint]
    var stepsSeries: [HourlyStepsPoint] = []
    var showSteps: Bool = false
    @State private var activeIdx: Int?

    private let h: Double = 148
    private let totalH: Double = 166
    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 16

    var body: some View {
        if points.isEmpty {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let bpmValues = points.map { Double($0.bpm) }
                let minBpm = min(200, max(30, floor((bpmValues.min() ?? 60) - 8)))
                let maxBpm = min(230, max(minBpm + 20, ceil((bpmValues.max() ?? 100) + 8)))
                let spanBpm = max(1, maxBpm - minBpm)
                let minTs = points.first?.ts ?? 0
                let maxTs = points.last?.ts ?? 0
                let spanTs = max(1, maxTs - minTs)
                let toX: (Int) -> Double = { i in
                    padX + Double(i) / Double(max(1, points.count - 1)) * (w - padX - padR)
                }
                let toXts: (Int) -> Double = { ts in
                    padX + Double(ts - minTs) / Double(spanTs) * (w - padX - padR)
                }
                let toY: (Double) -> Double = { bpm in
                    let clamped = min(maxBpm, max(minBpm, bpm))
                    return h - padY - (clamped - Double(minBpm)) / spanBpm * (h - 2 * padY)
                }
                let visibleSteps: [HourlyStepsPoint] = (showSteps && !stepsSeries.isEmpty)
                    ? stepsSeries.filter { $0.steps > 0 && $0.ts + 3600 >= minTs && $0.ts <= maxTs }
                    : []
                let maxStepBucket = max(1, visibleSteps.map { $0.steps }.max() ?? 1)
                let rawSlotW = (w - padX - padR) / max(1, Double(visibleSteps.count))
                let stepBarW = min(22, max(4, rawSlotW * 0.68))
                let midTick = JsMath.round(Double(minBpm + maxBpm) / 2)
                let active: HeartRatePoint? = activeIdx.flatMap { $0 < points.count ? points[$0] : nil }
                let activeStep = active.flatMap { p in stepsSeries.first { $0.ts <= p.ts && p.ts < $0.ts + 3600 } }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / totalH
                        for tick in [Double(minBpm), Double(midTick), Double(maxBpm)] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        // 步数柱
                        if showSteps && !visibleSteps.isEmpty {
                            let plotH = (h - 2 * padY)
                            for bucket in visibleSteps {
                                let centerTs = min(maxTs, max(minTs, bucket.ts + 1800))
                                let cx = toXts(centerTs) * sx
                                let bh = max(3, Double(bucket.steps) / Double(maxStepBucket) * plotH * 0.36)
                                let bottom = (h - padY) * sy
                                let rect = CGRect(x: cx - stepBarW / 2 * sx, y: bottom - bh * sy, width: stepBarW * sx, height: bh * sy)
                                let isActive = active != nil && bucket.ts <= (active?.ts ?? -1) && (active?.ts ?? -1) < bucket.ts + 3600
                                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5 * sx),
                                         with: .color(Palette.amber.opacity(isActive ? 0.38 : 0.16)))
                            }
                        }
                        // 面积
                        var area = Path()
                        area.move(to: CGPoint(x: toX(0) * sx, y: (h - padY) * sy))
                        for (i, p) in points.enumerated() {
                            area.addLine(to: CGPoint(x: toX(i) * sx, y: toY(Double(p.bpm)) * sy))
                        }
                        area.addLine(to: CGPoint(x: toX(points.count - 1) * sx, y: (h - padY) * sy))
                        area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(
                            Gradient(colors: [Palette.cyan.opacity(0.32), Palette.cyan.opacity(0)]),
                            startPoint: CGPoint(x: 0, y: padY * sy),
                            endPoint: CGPoint(x: 0, y: (h - padY) * sy)
                        ))
                        // 折线
                        var line = Path()
                        for (i, p) in points.enumerated() {
                            let pt = CGPoint(x: toX(i) * sx, y: toY(Double(p.bpm)) * sy)
                            if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                        }
                        ctx.stroke(line, with: .color(Palette.cyan), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        if points.count == 1 {
                            let pt = CGPoint(x: toX(0) * sx, y: toY(Double(points[0].bpm)) * sy)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)), with: .color(Palette.cyan))
                        }
                        if let active, let idx = activeIdx {
                            let x = toX(idx) * sx
                            let y = toY(Double(active.bpm)) * sy
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (h - padY) * sy))
                            ctx.stroke(vline, with: .color(Palette.cyan.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(Palette.cyan.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(Palette.cyan))
                        }
                        let firstText = Text(Fmt.chartTime(minTs)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.chartTime(maxTs)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (h + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (h + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: totalH)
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
                                    Text(Fmt.chartTime(active.ts)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(active.bpm) bpm")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Palette.cyan)
                                    if showSteps, let step = activeStep, step.steps > 0 {
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("\(Fmt.groupedInteger(Double(step.steps))) \(Copy.stepsPerHourUnit)")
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
                            .offset(x: max(0, min(g.size.width - 260, g.size.width * ratio - 130)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: totalH)
        }
    }
}

// MARK: - 日间压力曲线

struct StressLineChart: View {
    let points: [StressPoint]
    @State private var activeIdx: Int?

    private let h: Double = 148
    private let totalH: Double = 166
    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 16

    private static let stops: [(Double, Color)] = [
        (0.0, Color(hex: 0xf43f5e)),
        (0.3, Color(hex: 0xf43f5e)),
        (0.6, Color(hex: 0xf59e0b)),
        (0.8, Color(hex: 0x0ea5e9)),
        (1.0, Color(hex: 0x10b981)),
    ]

    private static func color(for value: Double) -> Color {
        // 值越低越放松：0 → 绿，100 → 红（起点 100 红到 0 绿）。
        Fmt.stressZoneColor(value)
    }

    private static func word(for value: Double) -> String {
        if value < 30 { return Copy.stressRelaxed }
        if value < 60 { return Copy.stressNormal }
        if value < 80 { return Copy.stressModerate }
        return Copy.stressHigh
    }

    var body: some View {
        let valid = points.filter { Double($0.value).isFinite }
        if valid.isEmpty {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let minTs = valid.first?.ts ?? 0
                let maxTs = valid.last?.ts ?? 0
                let spanTs = max(1, maxTs - minTs)
                let toX: (Int) -> Double = { i in
                    if valid.count <= 1 { return (padX + w - padR) / 2 }
                    let ts = valid[i].ts
                    if maxTs > minTs {
                        return padX + Double(ts - minTs) / Double(spanTs) * (w - padX - padR)
                    }
                    return padX + Double(i) / Double(valid.count - 1) * (w - padX - padR)
                }
                let toY: (Double) -> Double = { v in
                    h - padY - min(100, max(0, v)) / 100 * (h - 2 * padY)
                }
                let active: StressPoint? = activeIdx.flatMap { $0 < valid.count ? valid[$0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / totalH
                        for tick in [0.0, 30.0, 60.0, 100.0] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        // 80 高压力参考线
                        let y80 = toY(80) * sy
                        var ref = Path()
                        ref.move(to: CGPoint(x: padX * sx, y: y80))
                        ref.addLine(to: CGPoint(x: size.width - padR * sx, y: y80))
                        ctx.stroke(ref, with: .color(Palette.rose.opacity(0.28)), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))

                        // 面积
                        if valid.count >= 2 {
                            var area = Path()
                            area.move(to: CGPoint(x: toX(0) * sx, y: (h - padY) * sy))
                            for (i, p) in valid.enumerated() {
                                area.addLine(to: CGPoint(x: toX(i) * sx, y: toY(Double(p.value)) * sy))
                            }
                            area.addLine(to: CGPoint(x: toX(valid.count - 1) * sx, y: (h - padY) * sy))
                            area.closeSubpath()
                            ctx.fill(area, with: .linearGradient(
                                Gradient(colors: [
                                    Palette.rose.opacity(0.28),
                                    Palette.amber.opacity(0.22),
                                    Palette.sky.opacity(0.16),
                                    Palette.emerald.opacity(0.02),
                                ]),
                                startPoint: CGPoint(x: 0, y: padY * sy),
                                endPoint: CGPoint(x: 0, y: (h - padY) * sy)
                            ))
                        }
                        // 折线（渐变）
                        var line = Path()
                        for (i, p) in valid.enumerated() {
                            let pt = CGPoint(x: toX(i) * sx, y: toY(Double(p.value)) * sy)
                            if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                        }
                        ctx.stroke(line, with: .linearGradient(
                            Gradient(colors: [
                                Color(hex: 0xf43f5e),
                                Color(hex: 0xf59e0b),
                                Color(hex: 0x0ea5e9),
                                Color(hex: 0x10b981),
                            ]),
                            startPoint: CGPoint(x: 0, y: padY * sy),
                            endPoint: CGPoint(x: 0, y: (h - padY) * sy)
                        ), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                        if valid.count == 1 {
                            let pt = CGPoint(x: toX(0) * sx, y: toY(Double(valid[0].value)) * sy)
                            ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)), with: .color(Self.color(for: Double(valid[0].value))))
                        } else {
                            for (i, p) in valid.enumerated() {
                                let pt = CGPoint(x: toX(i) * sx, y: toY(Double(p.value)) * sy)
                                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 2, y: pt.y - 2, width: 4, height: 4)), with: .color(Self.color(for: Double(p.value))))
                            }
                        }
                        if let active, let idx = activeIdx {
                            let x = toX(idx) * sx
                            let y = toY(Double(active.value)) * sy
                            let color = Self.color(for: Double(active.value))
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (h - padY) * sy))
                            ctx.stroke(vline, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(color.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(color))
                        }
                        let firstText = Text(Fmt.chartTime(minTs)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.chartTime(maxTs)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (h + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (h + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: totalH)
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
                                            for i in 0..<valid.count {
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
                            let v = Double(active.value)
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Text(Fmt.chartTime(active.ts)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(active.value)（\(Self.word(for: v))）")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Self.color(for: v))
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
                            .offset(x: max(0, min(g.size.width - 200, g.size.width * ratio - 100)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: totalH)
        }
    }
}

// MARK: - 心肺适能趋势（VO₂ max / 有氧效率）

struct CardioFitnessTrendChart: View {
    let points: [CardioFitnessTrendPoint]
    let normMid: Double?
    var initialMetric: CardioMetric = .vo2
    @State private var metric: CardioMetric?
    @State private var activeIdx: Int?

    enum CardioMetric: String {
        case vo2, efficiency
    }

    private let h: Double = 148
    private let totalH: Double = 178
    private let padX: Double = 40
    private let padR: Double = 12
    private let padY: Double = 16

    private var validPoints: [CardioFitnessTrendPoint] {
        points.filter {
            Double($0.startTime).isFinite
                && $0.estimatedVo2.isFinite && $0.smoothedVo2.isFinite
                && $0.aerobicEfficiency.isFinite && $0.aerobicEfficiency > 0
        }
    }

    private var currentMetric: CardioMetric { metric ?? initialMetric }

    var body: some View {
        let valid = validPoints
        if valid.count < 2 {
            ChartPlaceholder()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                header(valid)
                GeometryReader { geo in
                    chartContent(valid: valid, w: Double(geo.size.width))
                }
                .frame(height: totalH)
                legend(valid)
            }
        }
    }

    private func header(_ valid: [CardioFitnessTrendPoint]) -> some View {
        HStack(spacing: 8) {
            CardTitle(Copy.cardioTrendTitle, systemImage: "chart.line.uptrend.xyaxis", color: Palette.emerald, tip: Copy.tipCardioTrend)
            Spacer()
            HStack(spacing: 4) {
                ForEach([CardioMetric.vo2, .efficiency], id: \.self) { m in
                    Button {
                        metric = m
                    } label: {
                        Text(m == .vo2 ? Copy.cardioTrendTabVo2 : Copy.cardioTrendTabEfficiency)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(currentMetric == m ? Color.primary : Color.secondary)
                            .background(
                                currentMetric == m ? Palette.tileBackground : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func legend(_ valid: [CardioFitnessTrendPoint]) -> some View {
        let m = currentMetric
        return HStack(spacing: 12) {
            if m == .vo2 {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1).fill(Palette.emerald).frame(width: 14, height: 2.5)
                    Text(Copy.cardioTrendEwmaLabel).font(.caption2).foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Circle().fill(Palette.emerald.opacity(0.45)).frame(width: 6, height: 6)
                    Text(Copy.cardioTrendSessionLabel).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                let first = valid.first
                let last = valid.last
                let delta = JsMath.round(((last?.smoothedVo2 ?? 0) - (first?.smoothedVo2 ?? 0)) * 10) / 10
                let unit = valid.first?.method == .walkingCalibrated ? Copy.cardioTrendWalksUnit : Copy.cardioTrendSessionsUnit
                let tone: Color = delta >= 0.2 ? Palette.emerald : (delta <= -0.2 ? Palette.rose : Palette.neutral)
                Text("\(valid.count) \(unit) · \(Fmt.signedFixed1(delta))")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(tone)
                    .monospacedDigit()
            } else {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1).fill(Palette.cyan).frame(width: 14, height: 2.5)
                    Text("m/beat").font(.caption2).foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Palette.cyan.opacity(0.6))
                        .frame(width: 14, height: 1.5)
                        .overlay(
                            Rectangle().stroke(Color.primary.opacity(0.0), lineWidth: 0)
                        )
                    Text(Copy.cardioTrendAvgLabel).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                let avgEff = roundTo(avg(valid.map { $0.aerobicEfficiency }), 2)
                let first = valid.first?.aerobicEfficiency ?? 0
                let last = valid.last?.aerobicEfficiency ?? 0
                let effDeltaPct = first > 0 ? JsMath.round((last - first) / first * 1000) / 10 : 0
                let tone: Color = effDeltaPct >= 1 ? Palette.emerald : (effDeltaPct <= -1 ? Palette.rose : Palette.neutral)
                Text("\(Fmt.fixed(avgEff, 2)) m/beat · \(Fmt.signedFixed1(effDeltaPct))%")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(tone)
                    .monospacedDigit()
            }
        }
    }

    private func roundTo(_ value: Double, _ places: Double) -> Double {
        let f = pow(10, places)
        return (value * f).rounded() / f
    }

    private func avg(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    @ViewBuilder
    private func chartContent(valid: [CardioFitnessTrendPoint], w: Double) -> some View {
        let m = currentMetric
        let minTs = valid.map { $0.startTime }.min() ?? 0
        let maxTs = valid.map { $0.startTime }.max() ?? 0
        let useTimeAxis = maxTs > minTs
        let toX: (Int) -> Double = { i in
            if valid.count <= 1 { return (padX + w - padR) / 2 }
            if useTimeAxis {
                return padX + Double(valid[i].startTime - minTs) / Double(max(1, maxTs - minTs)) * (w - padX - padR)
            }
            return padX + Double(i) / Double(valid.count - 1) * (w - padX - padR)
        }

        let range: (minV: Double, maxV: Double, ticks: [Double], ref: Double?, accent: Color)
        switch m {
        case .vo2:
            let raw = valid.flatMap { [$0.estimatedVo2, $0.smoothedVo2] }
            let rawMin = raw.min() ?? 30
            let rawMax = raw.max() ?? 50
            var minV = max(15, floor(rawMin - 1.5))
            var maxV = ceil(rawMax + 1.5)
            if maxV - minV < 6 {
                let mid = (rawMin + rawMax) / 2
                minV = max(15, floor(mid - 3))
                maxV = minV + 6
            }
            let midTick = roundTo((minV + maxV) / 2, 1)
            let ref: Double? = normMid.flatMap { normMid in (normMid >= minV && normMid <= maxV) ? normMid : nil }
            range = (minV, maxV, [minV, midTick, maxV], ref, Palette.emerald)
        case .efficiency:
            let vals = valid.map { $0.aerobicEfficiency }
            let rawMin = vals.min() ?? 0.5
            let rawMax = vals.max() ?? 2
            let pad = max(0.04, (rawMax - rawMin) * 0.22)
            var minV = max(0.2, floor((rawMin - pad) * 20) / 20)
            var maxV = ceil((rawMax + pad) * 20) / 20
            if maxV - minV < 0.16 {
                let mid = (rawMin + rawMax) / 2
                minV = max(0.2, floor((mid - 0.08) * 20) / 20)
                maxV = ((minV + 0.16) * 100).rounded() / 100
            }
            let midTick = ((minV + maxV) / 2 * 100).rounded() / 100
            let avgEff = roundTo(avg(vals), 2)
            range = (minV, maxV, [minV, midTick, maxV], avgEff, Palette.cyan)
        }
        let spanV = max(m == .vo2 ? 4 : 0.1, range.maxV - range.minV)
        let toY: (Double) -> Double = { v in
            let clamped = min(range.maxV, max(range.minV, v))
            return h - padY - (clamped - range.minV) / spanV * (h - 2 * padY)
        }
        let active: CardioFitnessTrendPoint? = activeIdx.flatMap { $0 < valid.count ? valid[$0] : nil }
        let ax = active != nil ? toX(activeIdx ?? 0) : 0

        return GeometryReader { geo in
            let sx = geo.size.width / w
            let sy = geo.size.height / totalH
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let sx = size.width / w
                    let sy = size.height / totalH
                    for tick in range.ticks {
                        let y = toY(tick) * sy
                        var grid = Path()
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                        ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        let text = m == .vo2
                            ? (tick == tick.rounded() ? "\(Int(tick))" : Fmt.fixed(tick, 1))
                            : Fmt.fixed(tick, 2)
                        ctx.draw(Text(text).font(.system(size: 10)).foregroundStyle(.secondary),
                                 at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                    }
                    if let ref = range.ref {
                        let y = toY(ref) * sy
                        var refPath = Path()
                        refPath.move(to: CGPoint(x: padX * sx, y: y))
                        refPath.addLine(to: CGPoint(x: size.width - padR * sx, y: y))
                        ctx.stroke(refPath, with: .color(range.accent.opacity(0.45)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 4]))
                    }
                    let primary: (CardioFitnessTrendPoint) -> Double = { m == .vo2 ? $0.smoothedVo2 : $0.aerobicEfficiency }

                    // 面积
                    var area = Path()
                    area.move(to: CGPoint(x: toX(0) * sx, y: (h - padY) * sy))
                    for i in 0..<valid.count {
                        area.addLine(to: CGPoint(x: toX(i) * sx, y: toY(primary(valid[i])) * sy))
                    }
                    area.addLine(to: CGPoint(x: toX(valid.count - 1) * sx, y: (h - padY) * sy))
                    area.closeSubpath()
                    ctx.fill(area, with: .linearGradient(
                        Gradient(colors: [range.accent.opacity(0.22), range.accent.opacity(0.01)]),
                        startPoint: CGPoint(x: 0, y: padY * sy),
                        endPoint: CGPoint(x: 0, y: (h - padY) * sy)
                    ))

                    if m == .vo2 {
                        // 单次估算（次级虚线）
                        var rawPath = Path()
                        for (i, p) in valid.enumerated() {
                            let pt = CGPoint(x: toX(i) * sx, y: toY(p.estimatedVo2) * sy)
                            if i == 0 { rawPath.move(to: pt) } else { rawPath.addLine(to: pt) }
                        }
                        ctx.stroke(rawPath, with: .color(range.accent.opacity(0.28)),
                                   style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round, dash: [2, 3]))
                    }

                    // 主折线
                    var line = Path()
                    for (i, p) in valid.enumerated() {
                        let pt = CGPoint(x: toX(i) * sx, y: toY(primary(p)) * sy)
                        if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                    }
                    ctx.stroke(line, with: .color(range.accent),
                               style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))

                    for (i, p) in valid.enumerated() {
                        let x = toX(i) * sx
                        if m == .vo2 {
                            let rawY = toY(p.estimatedVo2) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.2, y: rawY - 3.2, width: 6.4, height: 6.4)),
                                     with: .color(range.accent.opacity(activeIdx == i ? 0.9 : 0.42)))
                            let smoothY = toY(p.smoothedVo2) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: smoothY - 2.6, width: 5.2, height: 5.2)),
                                     with: .color(range.accent))
                        } else {
                            let y = toY(p.aerobicEfficiency) * sy
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.2, y: y - 3.2, width: 6.4, height: 6.4)),
                                     with: .color(range.accent))
                        }
                    }
                    if let active, let idx = activeIdx {
                        let x = toX(idx) * sx
                        let y = toY(primary(active)) * sy
                        var vline = Path()
                        vline.move(to: CGPoint(x: x, y: padY * sy))
                        vline.addLine(to: CGPoint(x: x, y: (h - padY) * sy))
                        ctx.stroke(vline, with: .color(range.accent.opacity(0.4)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                        if m == .vo2 {
                            let rawY = toY(active.estimatedVo2) * sy
                            ctx.stroke(Path(ellipseIn: CGRect(x: x - 4.5, y: rawY - 4.5, width: 9, height: 9)),
                                       with: .color(range.accent.opacity(0.75)), lineWidth: 1.5)
                        }
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(range.accent.opacity(0.22)))
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(range.accent))
                    }
                    let firstText = Text(Fmt.shortMonthDay(valid[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                    let lastText = Text(Fmt.shortMonthDay(valid[valid.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                    ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (h + 8) * sy), anchor: .leading)
                    ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (h + 8) * sy), anchor: .trailing)
                }
                .frame(height: totalH)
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
                                        for i in 0..<valid.count {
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
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(Fmt.shortMonthDay(active.date)).foregroundStyle(.secondary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Fmt.fixed(active.distanceM / 1000, 1)) km").foregroundStyle(.primary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text(Fmt.pace(active.avgPaceSecPerKm)).foregroundStyle(.primary)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Int(JsMath.round(active.avgHr))) bpm").foregroundStyle(.primary)
                                    if let temp = active.weatherTempC, temp.isFinite {
                                        Text("·").foregroundStyle(.tertiary)
                                        let hot = active.heatStressLevel == .hot || active.heatStressLevel == .extreme
                                        Text("\(Int(JsMath.round(temp)))°C")
                                            .foregroundStyle(hot ? Palette.amber : Palette.sky)
                                    }
                                }
                                HStack(spacing: 4) {
                                    if m == .vo2 {
                                        Text("VO₂ \(Fmt.fixed(active.estimatedVo2, 1))").foregroundStyle(Palette.emerald)
                                        Text("(\(Copy.cardioTrendEwmaLabel) \(Fmt.fixed(active.smoothedVo2, 1)))").foregroundStyle(Palette.emerald.opacity(0.75))
                                        if active.heatAdjusted == true {
                                            Text(Copy.weatherHeatAdjTag).foregroundStyle(Palette.amber)
                                        }
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("\(Fmt.fixed(active.aerobicEfficiency, 2)) m/beat").foregroundStyle(Palette.cyan)
                                    } else {
                                        Text("\(Fmt.fixed(active.aerobicEfficiency, 2)) m/beat").foregroundStyle(Palette.cyan)
                                        Text("·").foregroundStyle(.tertiary)
                                        Text("VO₂ \(Fmt.fixed(active.estimatedVo2, 1))").foregroundStyle(Palette.emerald)
                                    }
                                }
                            }
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                            .fixedSize()
                            Spacer()
                        }
                        .frame(width: g.size.width, alignment: .leading)
                        .offset(x: max(0, min(g.size.width - 320, g.size.width * ratio - 160)))
                        .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(height: totalH)
    }
}

// MARK: - 近 7 天负荷柱状图（原生新增）

struct DailyLoadBarChart: View {
    let points: [TrendPoint]
    @State private var activeIdx: Int?

    private let h: Double = 148
    private let totalH: Double = 166
    private let padX: Double = 36
    private let padR: Double = 12
    private let padY: Double = 14

    var body: some View {
        let slice = Array(points.suffix(7))
        if slice.isEmpty {
            ChartPlaceholder()
        } else {
            GeometryReader { geo in
                let w = Double(geo.size.width)
                let barW = max(4, min(22, (w - padX - padR) / Double(max(1, slice.count)) - 6))
                let plotLeft = padX + barW / 2
                let plotRight = w - padR - barW / 2
                let toX: (Int) -> Double = { i in
                    if slice.count <= 1 { return (plotLeft + plotRight) / 2 }
                    return plotLeft + Double(i) / Double(slice.count - 1) * (plotRight - plotLeft)
                }
                let toY: (Double) -> Double = { v in
                    h - padY - min(100, max(0, v)) / 100 * (h - 2 * padY)
                }
                let active: TrendPoint? = activeIdx.flatMap { $0 < slice.count ? slice[$0] : nil }
                let ax = active != nil ? toX(activeIdx ?? 0) : 0

                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let sx = size.width / w
                        let sy = size.height / totalH
                        for tick in [0.0, 50.0, 100.0] {
                            let y = toY(tick) * sy
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            ctx.stroke(grid, with: .color(.primary.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            ctx.draw(Text("\(Int(tick))").font(.system(size: 10)).foregroundStyle(.secondary),
                                     at: CGPoint(x: 2 * sx, y: y), anchor: .leading)
                        }
                        for (i, p) in slice.enumerated() {
                            let x = toX(i) * sx
                            let y = toY(p.strainPct) * sy
                            let bottom = (h - padY) * sy
                            let rect = CGRect(x: x - barW / 2 * sx, y: y, width: barW * sx, height: max(2 * sy, bottom - y))
                            ctx.fill(Path(roundedRect: rect, cornerRadius: 3 * sx),
                                     with: .color(Palette.cyan.opacity(activeIdx == i ? 0.95 : 0.68)))
                        }
                        if let active, let idx = activeIdx {
                            let x = toX(idx) * sx
                            let y = toY(active.strainPct) * sy
                            var vline = Path()
                            vline.move(to: CGPoint(x: x, y: padY * sy))
                            vline.addLine(to: CGPoint(x: x, y: (h - padY) * sy))
                            ctx.stroke(vline, with: .color(Palette.cyan.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(Palette.cyan.opacity(0.22)))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(Palette.cyan))
                        }
                        let firstText = Text(Fmt.shortMonthDay(slice[0].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        let lastText = Text(Fmt.shortMonthDay(slice[slice.count - 1].date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        ctx.draw(firstText, at: CGPoint(x: padX / 2 * sx, y: (h + 8) * sy), anchor: .leading)
                        ctx.draw(lastText, at: CGPoint(x: size.width - padR / 2 * sx, y: (h + 8) * sy), anchor: .trailing)
                    }
                    .frame(height: totalH)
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
                                            for i in 0..<slice.count {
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
                                    Text("\(Copy.strain) \(active.strainPct)%")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Palette.cyan)
                                    Text("·").foregroundStyle(.tertiary)
                                    Text("\(Int(JsMath.round(active.rawTrimp))) TRIMP")
                                        .foregroundStyle(.secondary)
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
                            .offset(x: max(0, min(g.size.width - 260, g.size.width * ratio - 130)))
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: totalH)
        }
    }
}
