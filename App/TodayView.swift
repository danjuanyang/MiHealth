import SwiftUI
import UIKit
import MiHealthCore

// MARK: - 单条运动记录

struct WorkoutRow: View {
    let workout: WorkoutSummary
    let compact: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void

    private var w: WorkoutRecord { workout.record }

    private var isRide: Bool {
        let s = "\(w.sportKey) \(w.category)".lowercased()
        return s.contains("rid") || s.contains("cycl") || s.contains("spin")
    }

    private var sportName: String { Fmt.localizeSportName(w.sportKey, w.category) }
    private var visual: Fmt.SportVisual { Fmt.sportVisual(w.sportKey, w.category) }

    private var avgSpeedKmh: Double? {
        guard let dist = w.distanceM, dist.isFinite, dist > 0,
              w.durationSec > 0 else { return nil }
        return dist / 1000 / (Double(w.durationSec) / 3600)
    }

    private var totalZoneSec: Int {
        let z = w.zonesSec
        return z.warmup + z.fatBurn + z.aerobic + z.anaerobic + z.extreme
    }

    private var zoneRows: [(key: String, label: String, sec: Int, color: Color)] {
        let z = w.zonesSec
        return [
            ("warmup", Copy.workoutZoneWarmup, z.warmup, Palette.neutral),
            ("fatBurn", Copy.workoutZoneFatBurn, z.fatBurn, Palette.sky.opacity(0.85)),
            ("aerobic", Copy.workoutZoneAerobic, z.aerobic, Palette.emerald.opacity(0.85)),
            ("anaerobic", Copy.workoutZoneAnaerobic, z.anaerobic, Palette.amber.opacity(0.9)),
            ("extreme", Copy.workoutZoneExtreme, z.extreme, Palette.rose),
        ]
    }

    private var detailItems: [(key: String, label: String, value: String)] {
        var out: [(key: String, label: String, value: String)] = []
        if let g = w.elevationGainM, g > 0 {
            out.append(("elevGain", Copy.elevationGainLabel, "↗ \(Int(JsMath.round(g))) m"))
        }
        if let l = w.elevationLossM, l > 0 {
            out.append(("elevLoss", Copy.elevationLossLabel, "↘ \(Int(JsMath.round(l))) m"))
        }
        if let ae = w.aerobicEffect, ae > 0 {
            out.append(("aerobicTe", Copy.aerobicEffectLabel, "\(Fmt.fixed(ae, 1)) / 5.0"))
        }
        if let an = w.anaerobicEffect, an > 0 {
            out.append(("anaerobicTe", Copy.anaerobicEffectLabel, "\(Fmt.fixed(an, 1)) / 5.0"))
        }
        if let rt = w.recoveryTimeHours, rt > 0 {
            out.append(("recovery", Copy.recoveryTimeLabel, "\(rt) \(Copy.hoursUnitShort)"))
        }
        if let cad = w.avgCadence, cad > 0 {
            out.append(("cadence", isRide ? Copy.cyclingCadenceLabel : Copy.cadenceLabel, "\(cad) \(isRide ? "rpm" : "spm")"))
        }
        if let stride = w.avgStrideCm, stride > 0 {
            out.append(("stride", Copy.strideLabel, "\(stride) cm"))
        }
        if let gct = w.avgGroundContactMs, gct > 0 {
            out.append(("gct", Copy.gctLabel, "\(gct) ms"))
        }
        if let steps = w.steps, steps > 0 {
            out.append(("steps", Copy.workoutStepsLabel, Fmt.grouped(steps)))
        }
        if let maxSpd = w.maxSpeedKmh, maxSpd > 0 {
            out.append(("maxSpeed", Copy.maxSpeedLabel, "\(Fmt.fixed(maxSpd, 1)) km/h"))
        }
        if let temp = w.weatherTempC, temp.isFinite {
            out.append(("weatherTemp", Copy.weatherTempLabel, "\(Fmt.fixed(temp, 1))°C"))
            var parts: [String] = []
            if let hum = w.weatherHumidityPct { parts.append("\(hum)%") }
            if let dew = w.weatherDewPointC, dew.isFinite {
                parts.append("\(Copy.weatherDewPointShort) \(Fmt.fixed(dew, 1))°C")
            }
            if !parts.isEmpty {
                out.append(("weatherHumidity", Copy.weatherHumidityLabel, parts.joined(separator: " · ")))
            }
        }
        return out
    }

    private var hasExpandableDetails: Bool {
        totalZoneSec > 0 || !detailItems.isEmpty || workout.vo2ExcludedByElevation == true
    }

    private var hasSecondLine: Bool {
        w.avgHr != nil
            || (!isRide && (w.avgPaceSecPerKm ?? 0) > 0)
            || (isRide && avgSpeedKmh != nil)
            || (w.elevationGainM ?? 0) >= 10
            || workout.spo2Avg != nil
            || w.weatherTempC != nil
            || workout.vo2MaxEstimate != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 第一行：项目 + 时间；右侧汇总
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(visual.color.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: visual.systemImage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(visual.color)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sportName)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(Fmt.workoutTime(w.startTime, compact: compact, tzOffsetMin: w.tzOffsetMin).timeText)
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if let tag = Fmt.workoutTime(w.startTime, compact: compact, tzOffsetMin: w.tzOffsetMin).tzTag {
                                Text(tag)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                    }
                }
                Spacer(minLength: 4)
                if hasExpandableDetails {
                    Button(action: onToggleExpand) {
                        HStack(spacing: 3) {
                            Text(isExpanded ? Copy.workoutDetailsCollapse : Copy.workoutDetailsExpand)
                                .font(.caption2.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.semibold))
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Palette.tileBackground, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(sportName) \(Fmt.workoutTime(w.startTime, compact: compact, tzOffsetMin: w.tzOffsetMin).timeText) — \(isExpanded ? Copy.workoutDetailsCollapse : Copy.workoutDetailsExpand)")
                }
            }

            // 汇总数值
            FlowLayout(spacing: 8, lineSpacing: 4) {
                Text(Fmt.durationSec(Double(w.durationSec)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                if let dist = w.distanceM, dist > 0 {
                    Text("·").foregroundStyle(.tertiary)
                    Text("\(Fmt.fixed(dist / 1000, 2)) \(Copy.kmUnit)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.cyan)
                }
                if let kcal = w.calories {
                    Text("·").foregroundStyle(.tertiary)
                    Text("\(Fmt.fixed(kcal, 0)) \(Copy.activeKcalUnit)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.amber)
                }
            }

            // 第二行：生理 / 环境指标
            if hasSecondLine {
                FlowLayout(spacing: 12, lineSpacing: 5) {
                    if let avgHr = w.avgHr {
                        HStack(spacing: 4) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(Palette.rose)
                            Text(hrText(avgHr))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !isRide, let pace = w.avgPaceSecPerKm, pace > 0 {
                        Text("\(Copy.paceLabel) \(Fmt.pace(pace))/km")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if isRide, let spd = avgSpeedKmh {
                        Text("\(Copy.speedLabel) \(Fmt.fixed(spd, 1)) km/h")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    if let gain = w.elevationGainM, gain >= 10 {
                        HStack(spacing: 3) {
                            Image(systemName: "mountain.2.fill")
                                .font(.caption2)
                            Text("↗ \(Int(JsMath.round(gain))) m")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(Palette.emerald)
                    }
                    if let spo2 = workout.spo2Avg {
                        HStack(spacing: 3) {
                            Image(systemName: "wind")
                                .font(.caption2)
                                .foregroundStyle(Palette.sky)
                            Text(spo2Text(spo2))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let temp = w.weatherTempC, temp.isFinite {
                        let hot = workout.heatStressLevel == .hot || workout.heatStressLevel == .extreme
                        let cool = workout.heatStressLevel == .cool
                        HStack(spacing: 3) {
                            Image(systemName: "thermometer.medium")
                                .font(.caption2)
                            Text(weatherText(temp, hot: hot))
                                .font(.caption2)
                                .monospacedDigit()
                        }
                        .foregroundStyle(hot ? Palette.amber : (cool ? Palette.sky : Color.secondary))
                    }
                    if let vo2 = workout.vo2MaxEstimate {
                        HStack(spacing: 3) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.caption2)
                            Text(vo2Text(vo2))
                                .font(.caption2)
                                .monospacedDigit()
                        }
                        .foregroundStyle(Palette.emerald)
                    }
                }
            }

            // 心率区间比例条
            if totalZoneSec > 0 {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(zoneRows.indices, id: \.self) { i in
                            let zr = zoneRows[i]
                            if zr.sec > 0 {
                                Rectangle()
                                    .fill(zr.color)
                                    .frame(width: geo.size.width * Double(zr.sec) / Double(totalZoneSec))
                            }
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 6)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }

            // 展开详情
            if isExpanded && hasExpandableDetails {
                Divider().opacity(0.5)
                if totalZoneSec > 0 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(zoneRows.indices, id: \.self) { i in
                            let zr = zoneRows[i]
                            let pct = Int(JsMath.round(Double(zr.sec) / Double(totalZoneSec) * 100))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Circle().fill(zr.color).frame(width: 6, height: 6)
                                    Text(zr.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 4) {
                                    Text(Fmt.zoneSec(Double(zr.sec)))
                                        .font(.caption2.weight(.semibold))
                                        .monospacedDigit()
                                    Text("\(pct)%")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 6)
                            .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                if !detailItems.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(detailItems.indices, id: \.self) { i in
                            let item = detailItems[i]
                            HStack(spacing: 4) {
                                Text(item.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(item.value)
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                if workout.vo2ExcludedByElevation == true {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "mountain.2.fill")
                            .font(.caption2)
                        Text(Copy.vo2ExcludedHillyNote)
                            .font(.caption2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Palette.amber)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.tileBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private func hrText(_ avgHr: Int) -> String {
        if let maxHr = w.maxHr {
            return "\(Copy.avgHrShort) \(avgHr) / \(Copy.maxHrShort) \(maxHr) bpm"
        }
        return "\(Copy.avgHrShort) \(avgHr) bpm"
    }

    private func spo2Text(_ avg: Double) -> String {
        if let mn = workout.spo2Min, let mx = workout.spo2Max, mn != mx {
            return "\(Copy.spo2Short) \(Fmt.fixed(mn, 1))–\(Fmt.fixed(mx, 1))%"
        }
        return "\(Copy.spo2Short) \(Fmt.fixed(avg, 1))%"
    }

    private func weatherText(_ temp: Double, hot: Bool) -> String {
        let base = "\(Int(JsMath.round(temp)))°C"
        return hot ? "\(base) · \(Copy.weatherHotTag)" : base
    }

    private func vo2Text(_ vo2: Double) -> String {
        var s = "VO₂ max \(Fmt.fixed(vo2, 1))"
        if workout.vo2HeatAdjusted == true {
            s += " (\(Copy.weatherHeatAdjTag))"
        }
        return s
    }
}

// MARK: - 运动记录卡片

struct WorkoutsCard: View {
    let workouts: [WorkoutSummary]
    let days: Int?
    var compact: Bool = false
    var loading: Bool = false

    private static let pageSize = 5

    @State private var page = 1
    @State private var sportFilter: Fmt.SportGroup = .all
    @State private var expandedKeys: Set<String> = []

    private var signature: String {
        workouts.map { "\($0.startTime)-\($0.record.sportKey)" }.joined(separator: "|")
    }

    private var sportCounts: [Fmt.SportGroup: Int] {
        var counts: [Fmt.SportGroup: Int] = [.run: 0, .ride: 0, .walk: 0, .other: 0]
        for w in workouts {
            let g = Fmt.classifySportGroup(w.record.sportKey, w.record.category)
            counts[g, default: 0] += 1
        }
        return counts
    }

    private var filterOptions: [(group: Fmt.SportGroup, label: String, count: Int)] {
        if compact { return [] }
        let present = [Fmt.SportGroup.run, .ride, .walk, .other].filter { (sportCounts[$0] ?? 0) > 0 }
        if present.count < 2 { return [] }
        var out: [(Fmt.SportGroup, String, Int)] = [(.all, Copy.workoutFilterAll, workouts.count)]
        for g in present {
            let label: String
            switch g {
            case .run: label = Copy.workoutFilterRun
            case .ride: label = Copy.workoutFilterRide
            case .walk: label = Copy.workoutFilterWalk
            default: label = Copy.workoutFilterOther
            }
            out.append((g, label, sportCounts[g] ?? 0))
        }
        return out
    }

    private var filteredWorkouts: [WorkoutSummary] {
        if compact || sportFilter == .all { return workouts }
        return workouts.filter { Fmt.classifySportGroup($0.record.sportKey, $0.record.category) == sportFilter }
    }

    private var totals: (sec: Double, distKm: Double, kcal: Double) {
        var sec = 0.0
        var dist = 0.0
        var kcal = 0.0
        for w in filteredWorkouts {
            sec += Double(w.record.durationSec)
            dist += w.record.distanceM ?? 0
            kcal += w.record.calories ?? 0
        }
        return (sec, dist / 1000, kcal)
    }

    private var totalPages: Int {
        max(1, Int(ceil(Double(filteredWorkouts.count) / Double(Self.pageSize))))
    }

    var body: some View {
        let filtered = filteredWorkouts
        let totalPages = self.totalPages
        let safePage = min(page, totalPages)
        let startIdx = (safePage - 1) * Self.pageSize
        let visible: [WorkoutSummary] = compact ? filtered : Array(filtered.dropFirst(startIdx).prefix(Self.pageSize))
        let totals = self.totals
        let options = filterOptions

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(compact ? Copy.todayWorkoutsTitle : Copy.workoutsTitle,
                          systemImage: "timer", color: Palette.emerald)
                Spacer(minLength: 4)
                if !compact, let days {
                    Badge(text: "\(days)D · \(filtered.count) \(Copy.workoutCountUnit)", color: Palette.neutral)
                }
            }

            if !options.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(options.indices, id: \.self) { i in
                            let opt = options[i]
                            let active = sportFilter == opt.group
                            Button {
                                sportFilter = opt.group
                                page = 1
                            } label: {
                                HStack(spacing: 4) {
                                    Text(opt.label)
                                        .font(.caption.weight(.medium))
                                    Text("\(opt.count)")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .opacity(0.7)
                                }
                                .foregroundStyle(active ? Palette.emerald : Color.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? Palette.emerald.opacity(0.15) : Palette.tileBackground, in: Capsule())
                                .overlay(Capsule().strokeBorder(active ? Palette.emerald.opacity(0.4) : Color.clear, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                }
            }

            if !compact && !workouts.isEmpty {
                HStack(spacing: 8) {
                    totalTile(Copy.totalDurationLabel, Fmt.durationSec(totals.sec), nil, .primary)
                    totalTile(Copy.totalDistanceLabel, Fmt.fixed(totals.distKm, 1), Copy.kmUnit, Palette.cyan)
                    totalTile(Copy.totalCaloriesLabel, Fmt.groupedInteger(totals.kcal), Copy.kcalUnit, Palette.amber)
                }
            }

            if loading && workouts.isEmpty {
                VStack(spacing: 8) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Palette.tileBackground.opacity(0.6))
                            .frame(height: 76)
                    }
                }
            } else if workouts.isEmpty {
                Text(Copy.workoutsEmpty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(visible.indices, id: \.self) { i in
                        let w = visible[i]
                        let key = "\(w.startTime)-\(w.record.sportKey)"
                        WorkoutRow(
                            workout: w,
                            compact: compact,
                            isExpanded: expandedKeys.contains(key),
                            onToggleExpand: {
                                if expandedKeys.contains(key) {
                                    expandedKeys.remove(key)
                                } else {
                                    expandedKeys.insert(key)
                                }
                            }
                        )
                    }
                }
                if !compact && totalPages > 1 {
                    Divider().opacity(0.5)
                    HStack {
                        Text("\(startIdx + 1)–\(min(startIdx + Self.pageSize, filtered.count)) / \(filtered.count)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 6) {
                            Button {
                                page = max(1, safePage - 1)
                            } label: {
                                Label(Copy.prevPage, systemImage: "chevron.left")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.glass)
                            .disabled(safePage <= 1)
                            .opacity(safePage <= 1 ? 0.35 : 1)

                            Button {
                                page = min(totalPages, safePage + 1)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(Copy.nextPage)
                                    Image(systemName: "chevron.right")
                                }
                                .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.glass)
                            .disabled(safePage >= totalPages)
                            .opacity(safePage >= totalPages ? 0.35 : 1)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
        .onChange(of: days) { _, _ in
            page = 1
            sportFilter = .all
            expandedKeys = []
        }
        .onChange(of: signature) { _, _ in
            page = 1
            sportFilter = .all
            expandedKeys = []
        }
    }

    private func totalTile(_ label: String, _ value: String, _ unit: String?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.headline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - 今日标签页

struct TodayView: View {
    @Environment(AppModel.self) private var model
    let onGoSettings: () -> Void

    @State private var showDatePicker = false

    private var data: DailyOverview? { model.overview }
    private var isToday: Bool { model.selectedDate == model.todayDate }

    private var activeDate: String {
        model.selectedDate.isEmpty ? (data?.date ?? model.todayDate) : model.selectedDate
    }

    private var hideEmptyDisconnected: Bool {
        guard let data else { return false }
        return !model.connected
            && data.steps == 0
            && data.sleep.durationMin == 0
            && data.heartRateSeries.isEmpty
            && data.workouts.isEmpty
    }

    private var activeStress: StressAnalysisResult? {
        guard let data, let s = Optional(data.stress), s.sampleCount > 0 else { return nil }
        return s
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                if model.syncBanner != nil || model.syncError != nil || model.lastSyncMessage != nil {
                    banners
                }

                if !model.connected && !hideEmptyDisconnected {
                    disconnectedBanner
                }

                if !hideEmptyDisconnected {
                    content
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Copy.tabToday)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            model.refreshTodayIfNeeded()
            if model.overview == nil { model.reloadOverview() }
        }
        .refreshable {
            if model.connected {
                _ = try? await model.syncNow(days: 7, incremental: true, userInitiated: true)
            }
        }
        .sheet(isPresented: $showDatePicker) {
            datePickerSheet
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                model.shiftSelectedDate(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.glass)
            .accessibilityLabel(Copy.swipePrevDay)

            Button {
                showDatePicker = true
            } label: {
                VStack(spacing: 1) {
                    Text(headerTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(Fmt.longChineseDate(activeDate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Copy.selectDate)

            Button {
                model.shiftSelectedDate(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.glass)
            .disabled(isToday)
            .opacity(isToday ? 0.35 : 1)
            .accessibilityLabel(Copy.swipeNextDay)

            if !isToday {
                Button {
                    model.selectDate(model.todayDate)
                } label: {
                    Text(Copy.backToToday)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.emerald)
            }

            Spacer(minLength: 0)

            Button {
                guard model.connected else { onGoSettings(); return }
                Task {
                    if let result = try? await model.syncNow(days: 7, incremental: true, userInitiated: true) {
                        model.consumeSyncMessage(for: result)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if model.isSyncing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    Text(model.isSyncing ? Copy.syncing : Copy.syncNow)
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .buttonStyle(.glass)
            .disabled(model.isSyncing)
            .accessibilityLabel(model.isSyncing ? Copy.syncing : Copy.syncNow)
        }
        .padding(.top, 4)
    }

    private var headerTitle: String {
        let datePart = String(activeDate.dropFirst(5))
        return isToday ? "\(Copy.today) · \(datePart)" : activeDate
    }

    private var banners: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let banner = model.syncBanner {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text(banner)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.sky.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.sky.opacity(0.3), lineWidth: 1))
            }
            if let err = model.syncError {
                Text("\(Copy.syncFailedPrefix)\(err)")
                    .font(.caption)
                    .foregroundStyle(Palette.rose)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.rose.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.rose.opacity(0.3), lineWidth: 1))
            }
            if let msg = model.lastSyncMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(Palette.emerald)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.emerald.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.emerald.opacity(0.3), lineWidth: 1))
            }
        }
    }

    private var disconnectedBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Copy.miDisconnected)
                .font(.subheadline.weight(.semibold))
            Text(Copy.notConnectedBanner)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(Copy.goToSettings, action: onGoSettings)
                .buttonStyle(.glassProminent)
                .tint(Palette.amber)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.amber.opacity(0.32), lineWidth: 1))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassEffectContainer(spacing: 10) {
                HeroVitalsSection(data: data, loading: model.overviewLoading)
            }

            TravelAndHealthBanners(data: data)

            if let target = data?.targetStrain {
                TargetStrainCard(target: target)
            }

            if let data {
                RecoveryBreakdownCard(data: data)
                SleepStagesCard(sleep: data.sleep, sleepWindow: data.sleepWindow, onGoSettings: onGoSettings)
                HeartRateCard(data: data)
                if let stress = activeStress {
                    DaytimeStressCard(stress: stress, stressSeries: data.stressSeries)
                }
                DailyBurnCard(data: data, onGoSettings: onGoSettings)
                if !data.workouts.isEmpty {
                    WorkoutsCard(workouts: data.workouts, days: nil, compact: true, loading: false)
                }
            } else if model.overviewLoading {
                SolidCard {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        }
        .opacity(model.overviewLoading && data != nil ? 0.65 : 1)
        .animation(.easeInOut(duration: 0.2), value: model.overviewLoading)
    }

    private var datePickerSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                DatePicker(
                    Copy.selectDate,
                    selection: Binding(
                        get: { parseIsoDate(activeDate) ?? Date() },
                        set: { newDate in
                            if let iso = formatIsoDate(newDate) {
                                model.selectDate(iso)
                            }
                        }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .padding(.horizontal, 8)

                Button {
                    model.selectDate(model.todayDate)
                    showDatePicker = false
                } label: {
                    Text(Copy.backToToday)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.emerald)
                .padding(.horizontal, 16)

                Spacer()
            }
            .padding(.top, 8)
            .navigationTitle(Copy.selectDate)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Copy.saved) { showDatePicker = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func parseIsoDate(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12
        return cal.date(from: comps)
    }

    private func formatIsoDate(_ date: Date) -> String? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }
}
