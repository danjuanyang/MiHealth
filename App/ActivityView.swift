import SwiftUI
import UIKit
import MiHealthCore

// MARK: - 活动与训练标签页

struct ActivityView: View {
    @Environment(AppModel.self) private var model

    private var trends: TrendsResponse? { model.trends }
    private var load: TrainingLoadSummary? { trends?.trainingLoad }
    private var fitness: CardioFitnessResult? { trends?.cardioFitness }

    private var isCardioCalibrated: Bool {
        guard let fitness else { return false }
        return fitness.vo2Max != nil && fitness.fitnessAge != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    Text(Copy.activityTitle)
                        .font(.headline)
                    Spacer(minLength: 4)
                    DayRangeToggle(days: model.days, options: [7, 30, 90]) { newDays in
                        model.setDays(newDays)
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    if let load {
                        trainingLoadCard(load)
                    }

                    if let fitness, isCardioCalibrated {
                        cardioFitnessCard(fitness)
                    }

                    caloriesTrendCard

                    WorkoutsCard(
                        workouts: trends?.workouts ?? [],
                        days: model.days,
                        compact: false,
                        loading: model.trendsLoading || trends == nil
                    )

                    if let fitness, !isCardioCalibrated {
                        uncalibratedCardioNotice(fitness)
                    }
                }
                .opacity(model.trendsLoading && trends != nil ? 0.65 : 1)
                .animation(.easeInOut(duration: 0.2), value: model.trendsLoading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Copy.tabActivity)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            model.refreshTodayIfNeeded()
            if model.trends == nil { model.reloadTrends() }
        }
    }

    // MARK: 训练负荷

    private func loadBadge(_ load: TrainingLoadSummary) -> (label: String, color: Color) {
        let wornDays = max(load.wornDays, load.activeSpanDays)
        let hasFullBaseButLowWeek = wornDays >= 14 && load.status == .calibrating
        switch load.status {
        case .calibrating:
            let label: String
            if hasFullBaseButLowWeek {
                label = Copy.loadStatusWeeklyNeeded
            } else if wornDays > 0 {
                label = "\(Copy.loadStatusCalibrating) · \(min(wornDays, 14))/14\(Copy.daysShortUnit)"
            } else {
                label = Copy.loadStatusCalibrating
            }
            return (label, Palette.neutral)
        case .undertraining:
            return (Copy.loadStatusUndertraining, Palette.cyan)
        case .maintaining:
            return (Copy.loadStatusMaintaining, Palette.emerald)
        case .productive:
            return (Copy.loadStatusProductive, Palette.emerald)
        case .overreaching:
            return (Copy.loadStatusOverreaching, Palette.amber)
        }
    }

    private func loadSummary(_ load: TrainingLoadSummary) -> String {
        let wornDays = max(load.wornDays, load.activeSpanDays)
        let hasFullBaseButLowWeek = wornDays >= 14 && load.status == .calibrating
        switch load.status {
        case .calibrating:
            if hasFullBaseButLowWeek { return Copy.loadSummaryWeeklyNeeded }
            return Copy.fill(Copy.loadSummaryCalibrating, ["days": "\(min(wornDays, 14))"])
        case .undertraining: return Copy.loadSummaryUndertraining
        case .maintaining: return Copy.loadSummaryMaintaining
        case .productive: return Copy.loadSummaryProductive
        case .overreaching: return Copy.loadSummaryOverreaching
        }
    }

    private func acwrColor(_ load: TrainingLoadSummary) -> Color {
        switch load.status {
        case .overreaching: return Palette.amber
        case .undertraining: return Palette.sky
        case .calibrating: return Palette.neutral
        case .maintaining, .productive: return Palette.emerald
        }
    }

    private func trainingLoadCard(_ load: TrainingLoadSummary) -> some View {
        let badge = loadBadge(load)
        let summary = loadSummary(load)
        let acwrText = load.acwr.map { "\(Fmt.fixed($0, 2))×" } ?? "—"
        let acwrTint = acwrColor(load)
        let aerobicPct: Double = load.weeklyAerobicGoalMin > 0
            ? min(100, max(0, (load.weeklyAerobicMin / load.weeklyAerobicGoalMin) * 100))
            : 0
        let points = trends?.points ?? []

        return SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.trainingLoadTitle, systemImage: "flame.fill", color: Palette.cyan)
                    Spacer(minLength: 4)
                    Badge(text: badge.label, color: badge.color)
                }

                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    StatTile(
                        label: Copy.acute7dLabel,
                        value: Fmt.fixed(load.acuteTrimp7d, 1),
                        unit: Copy.loadUnit,
                        sub: Copy.acute7dSub,
                        valueColor: Palette.cyan,
                        tip: Copy.tipAcuteLoad
                    )
                    StatTile(
                        label: Copy.chronic28dLabel,
                        value: Fmt.fixed(load.chronicTrimp28d, 1),
                        unit: Copy.loadUnit,
                        sub: Copy.chronic28dSub,
                        tip: Copy.tipChronicLoad
                    )
                    StatTile(
                        label: Copy.acwrLabel,
                        value: acwrText,
                        sub: Copy.acwrSweetSpot,
                        valueColor: acwrTint,
                        tip: Copy.tipAcwr
                    )
                }

                // 本周有氧进度
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(Copy.weeklyAerobicLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        InfoTip(text: Copy.tipWeeklyAerobic)
                        Spacer(minLength: 4)
                        Text("\(Fmt.fixed(load.weeklyAerobicMin, 0)) / \(Fmt.fixed(load.weeklyAerobicGoalMin, 0)) \(Copy.weeklyAerobicUnit) (\(Copy.weeklyAerobicGoal))")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.gaugeTrack)
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.cyan, Palette.emerald], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(0, geo.size.width * aerobicPct / 100))
                        }
                    }
                    .frame(height: 8)
                }

                Divider().opacity(0.5)

                // 近 7 天负荷柱状图（原生新增）
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(Copy.dailyLoad7dTitle)
                            .font(.caption.weight(.semibold))
                        Text(Copy.dailyLoad7dSub)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    DailyLoadBarChart(points: points)
                }
            }
        }
    }

    // MARK: 心肺适能

    private func ratingBadge(_ rating: CardioFitnessRating) -> (label: String, color: Color) {
        switch rating {
        case .superior: return (Copy.ratingSuperior, Palette.emerald)
        case .excellent: return (Copy.ratingExcellent, Palette.emerald)
        case .good: return (Copy.ratingGood, Palette.cyan)
        case .fair: return (Copy.ratingFair, Palette.amber)
        case .poor: return (Copy.ratingPoor, Palette.rose)
        }
    }

    private func methodText(_ method: CardioFitnessMethod) -> String? {
        switch method {
        case .runningCalibrated: return "\(Copy.methodRunningCalibrated) · \(Copy.estimatedBadge)"
        case .walkingCalibrated: return "\(Copy.methodWalkingCalibrated) · \(Copy.estimatedBadge)"
        case .insufficient: return nil
        }
    }

    private func ageDeltaText(_ delta: Double) -> String {
        if delta < 0 {
            return Copy.fill(Copy.youngerBy, ["n": Fmt.fixed(Swift.abs(delta), 0)])
        }
        if delta > 0 {
            return Copy.fill(Copy.olderBy, ["n": Fmt.fixed(delta, 0)])
        }
        return Copy.sameAsActualAge
    }

    private func cardioFitnessCard(_ fitness: CardioFitnessResult) -> some View {
        let vo2 = fitness.vo2Max ?? 0
        let series = trends?.cardioFitnessSeries ?? []
        let nr = fitness.normRange
        let rawScaleMin = JsMath.round1(nr.fairMin - (nr.goodMin - nr.fairMin))
        let scaleMin = max(8, min(rawScaleMin, max(8, JsMath.round1(nr.fairMin - 2))))
        let scaleMax = JsMath.round1(nr.superiorMin + (nr.superiorMin - nr.excellentMin))
        let span = max(1, scaleMax - scaleMin)
        let pct: (Double) -> Double = { v in
            max(0, min(100, ((v - scaleMin) / span) * 100))
        }
        let markerPct = max(2, min(98, pct(vo2)))
        let segments: [(from: Double, to: Double, color: Color)] = [
            (scaleMin, nr.fairMin, Palette.rose.opacity(0.75)),
            (nr.fairMin, nr.goodMin, Palette.amber.opacity(0.8)),
            (nr.goodMin, nr.excellentMin, Palette.cyan.opacity(0.8)),
            (nr.excellentMin, nr.superiorMin, Palette.emerald.opacity(0.55)),
            (nr.superiorMin, scaleMax, Palette.emerald.opacity(0.9)),
        ]
        let ticks: [Double] = [nr.fairMin, nr.goodMin, nr.excellentMin, nr.superiorMin]

        return SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.cardioFitnessTitle, systemImage: "heart.text.square", color: Palette.emerald, tip: Copy.tipCardioFitness)
                    Spacer(minLength: 4)
                }

                FlowLayout(spacing: 6, lineSpacing: 4) {
                    if let mt = methodText(fitness.method) {
                        Badge(text: mt, color: Palette.neutral)
                    }
                    if let rating = fitness.rating {
                        let rb = ratingBadge(rating)
                        Badge(text: rb.label, color: rb.color)
                    }
                }

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Copy.vo2MaxLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(Fmt.fixed(vo2, 1))
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(Palette.emerald)
                            Text("mL/kg/min")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("\(Copy.vo2NormRangeLabel): \(Fmt.fixed(nr.goodMin, 1))–\(Fmt.fixed(nr.excellentMin, 1))")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(Copy.fitnessAgeLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(fitness.fitnessAge.map { Fmt.fixed($0, 0) } ?? "—")
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                            Text(Copy.yearsUnit)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        if let delta = fitness.ageDelta {
                            Text(ageDeltaText(delta))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(delta <= 0 ? Palette.emerald : Palette.amber)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                // 同龄分级标尺
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(Copy.fill(Copy.vo2ScaleCaption, ["age": Fmt.fixed(fitness.actualAge, 0)]))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        HStack(spacing: 6) {
                            legendDot(Copy.ratingPoor, Palette.rose.opacity(0.75))
                            legendDot(Copy.ratingGood, Palette.cyan.opacity(0.8))
                            legendDot(Copy.ratingSuperior, Palette.emerald)
                        }
                    }

                    GeometryReader { geo in
                        let w = geo.size.width
                        ZStack(alignment: .leading) {
                            HStack(spacing: 0) {
                                ForEach(segments.indices, id: \.self) { i in
                                    let seg = segments[i]
                                    Rectangle()
                                        .fill(seg.color)
                                        .frame(width: max(0, w * (seg.to - seg.from) / span))
                                }
                            }
                            .frame(width: w, height: 8, alignment: .leading)
                            .clipShape(Capsule())

                            Circle()
                                .fill(Color(uiColor: .label))
                                .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 2))
                                .frame(width: 14, height: 14)
                                .offset(x: max(0, min(w - 14, w * markerPct / 100 - 7)))
                        }
                        .frame(width: w, height: 14)
                    }
                    .frame(height: 14)

                    GeometryReader { geo in
                        let w = geo.size.width
                        ForEach(ticks.indices, id: \.self) { i in
                            let v = ticks[i]
                            let left = w * pct(v) / 100
                            Text(Fmt.fixed(v, 1))
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .position(x: max(14, min(w - 14, left)), y: 7)
                        }
                    }
                    .frame(height: 14)
                }

                if series.count >= 2 {
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(Copy.cardioTrendTitle)
                                .font(.caption.weight(.semibold))
                            InfoTip(text: Copy.tipCardioTrend)
                            Spacer(minLength: 0)
                        }
                        CardioFitnessTrendChart(points: series, normMid: nr.normMid)
                    }
                }

                if let heat = fitness.heatAdjustedRunsCount, heat > 0 {
                    Text(Copy.fill(Copy.cardioFitnessHeatAdjustedHint, ["n": "\(heat)"]))
                        .font(.caption2)
                        .foregroundStyle(Palette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if fitness.excludedHillyWorkoutsCount > 0 {
                    Text(Copy.fill(Copy.cardioFitnessHillyExcludedHint, ["n": "\(fitness.excludedHillyWorkoutsCount)"]))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func legendDot(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 每日热量消耗趋势

    private var caloriesTrendCard: some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.caloriesTrendTitle, systemImage: "flame.fill", color: Palette.amber, tip: Copy.tipCaloriesTrend)
                    Spacer(minLength: 4)
                    if let avg = trends?.avgActiveCalories, avg.isFinite {
                        let totalText: String = {
                            guard let bmr = trends?.bmrCalories, bmr.isFinite else { return "" }
                            return " · \(Copy.estTotalShort) ≈ \(Fmt.groupedInteger(avg + bmr)) \(Copy.kcalUnit)"
                        }()
                        Text("\(Copy.avgDailyActiveLabel) \(Fmt.groupedInteger(avg)) \(Copy.kcalUnit)\(totalText)")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.amber)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .multilineTextAlignment(.trailing)
                    }
                }
                CaloriesTrendChart(
                    points: trends?.points ?? [],
                    avgActiveCalories: trends?.avgActiveCalories,
                    bmrCalories: trends?.bmrCalories,
                    activeLabel: Copy.activeCaloriesLabel,
                    totalLabel: Copy.estTotalShort
                )
            }
        }
    }

    // MARK: 未校准心肺适能提示

    private func uncalibratedCardioNotice(_ fitness: CardioFitnessResult) -> some View {
        SolidCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    CardTitle(Copy.cardioFitnessTitle, systemImage: "heart.text.square", color: Palette.emerald, tip: Copy.cardioFitnessCalibrating)
                    Spacer(minLength: 4)
                }
                Text(Copy.cardioFitnessCompactHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if fitness.excludedHillyWorkoutsCount > 0 {
                    Text(Copy.fill(Copy.cardioFitnessHillyExcludedHint, ["n": "\(fitness.excludedHillyWorkoutsCount)"]))
                        .font(.caption2)
                        .foregroundStyle(Palette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
