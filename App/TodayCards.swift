import SwiftUI
import UIKit
import MiHealthCore

// MARK: - 今日首屏：三个环形仪表 + 四项生命体征

struct HeroVitalsSection: View {
    let data: DailyOverview?
    let loading: Bool

    private var stepGoal: Double {
        if let g = data?.stepGoal, g > 0 { return g }
        return 8000
    }

    private var zoneText: String {
        guard let data else { return "—" }
        switch data.recovery.zone {
        case .green: return Copy.zoneGreen
        case .yellow: return Copy.zoneYellow
        case .red: return Copy.zoneRed
        case .pending: return Copy.zonePending
        default: return Copy.zoneCalibrating
        }
    }

    private var zoneColor: Color {
        switch data?.recovery.zone {
        case .green: return Palette.emerald
        case .yellow: return Palette.amber
        case .red: return Palette.rose
        default: return Palette.neutral
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            // 三个环形仪表（玻璃核心卡）
            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 4) {
                    GaugeRing(
                        value: data?.recovery.score,
                        color: Fmt.recoveryZoneColor(data?.recovery.zone ?? .pending),
                        sublabel: (data?.recovery.score != nil && data?.recovery.calibrating == true) ? Copy.calibratingShort : nil,
                        label: Copy.recovery,
                        size: 100
                    )
                    GaugeRing(
                        value: data?.strain.strainPct,
                        color: Palette.cyan,
                        sublabel: data.map { "\(Fmt.fixed($0.strain.strainIndex, 1)) \(Copy.perMinShort)" },
                        label: Copy.strain,
                        size: 100
                    )
                    GaugeRing(
                        value: data?.sleep.score,
                        color: Palette.indigo,
                        sublabel: (data?.sleep.durationMin ?? 0) > 0 ? Fmt.minutes(Double(data?.sleep.durationMin ?? 0)) : nil,
                        label: Copy.sleep,
                        size: 100
                    )
                }
                Text(loading && data == nil ? "..." : zoneText)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(zoneColor)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(zoneColor.opacity(0.14), in: Capsule())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))

            // 4 项生命体征
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                hrvTile
                rhrTile
                spo2Tile
                stepsTile
            }
        }
    }

    private var hrvTile: some View {
        StatTile(
            label: Copy.hrv,
            value: data?.hrvMs.map { Fmt.fixed($0, 1) } ?? "—",
            unit: data?.hrvMs != nil ? Copy.msUnit : nil,
            sub: hrvSub,
            tip: Copy.tipHrv,
            icon: "waveform.path.ecg",
            iconColor: Palette.emerald
        )
    }

    private var hrvSub: String? {
        guard let data, let delta = data.recovery.hrvDeltaPct else { return "—" }
        let mean = data.recovery.hrvBaseline.map { Fmt.fixed($0.mean, 1) } ?? "—"
        return "\(Fmt.signed(delta))% · \(Copy.baseline) \(mean) ms"
    }

    private var rhrTile: some View {
        StatTile(
            label: Copy.rhr,
            value: data?.restingHrBpm.map { Fmt.fixed($0, 0) } ?? "—",
            unit: data?.restingHrBpm != nil ? Copy.bpmUnit : nil,
            sub: rhrSub,
            tip: Copy.tipRhr,
            icon: "heart.fill",
            iconColor: Palette.rose
        )
    }

    private var rhrSub: String? {
        guard let data, let delta = data.recovery.rhrDeltaBpm else { return "—" }
        let mean = data.recovery.rhrBaseline.map { Fmt.fixed($0.mean, 1) } ?? "—"
        return "\(Fmt.signedFixed1(delta)) bpm · \(Copy.baseline) \(mean) bpm"
    }

    private var spo2Tile: some View {
        StatTile(
            label: Copy.spo2,
            value: data?.spo2Avg.map { Fmt.fixed($0, 1) } ?? "—",
            unit: data?.spo2Avg != nil ? "%" : nil,
            sub: data?.spo2Avg == nil ? "—" : ((data?.spo2Avg ?? 0) >= 95 ? Copy.spo2NormalNote : Copy.spo2LowNote),
            valueColor: .primary,
            icon: "wind",
            iconColor: Palette.sky
        )
    }

    private var stepsTile: some View {
        let steps = data?.steps ?? 0
        let pct = stepGoal > 0 ? min(100, steps / stepGoal * 100) : 0
        let reached = steps >= stepGoal
        let sub: String = data == nil ? "—" : (reached
            ? "\(Copy.stepGoalReached) · \(Int(JsMath.round(pct)))%"
            : "\(Int(JsMath.round(pct)))% · \(Copy.fill(Copy.stepGoalRemaining, ["n": Fmt.groupedInteger(max(0, stepGoal - steps))]))")
        return StatTile(
            label: Copy.steps,
            value: data != nil ? Fmt.groupedInteger(steps) : "—",
            unit: data != nil ? "/ \(Fmt.groupedInteger(stepGoal))" : nil,
            sub: sub,
            valueColor: .primary,
            icon: "figure.walk",
            iconColor: Palette.amber
        )
    }
}

// MARK: - 跨时区与身体状态观察横幅

struct TravelAndHealthBanners: View {
    let data: DailyOverview?

    var body: some View {
        if let data {
            let ts = data.travelStatus
            if ts.active,
               let origin = ts.originOffsetMin,
               let current = ts.currentOffsetMin,
               let shift = ts.circadianShiftHours,
               let direction = ts.direction,
               let days = ts.daysSinceArrival,
               let total = ts.estimatedAdaptationDays {
                travelBanner(origin: origin, current: current, shift: shift, direction: direction, days: days, total: total)
            }
            let hm = data.healthMonitor
            if hm.status == .alert || hm.status == .watch {
                healthBanner(hm)
            }
        }
    }

    private func travelBanner(origin: Int, current: Int, shift: Double, direction: TravelDirection, days: Int, total: Int) -> some View {
        let dirText = direction == .eastward ? Copy.travelDirectionEast : Copy.travelDirectionWest
        let summary = Copy.fill(Copy.travelSummary, [
            "dir": dirText,
            "shift": Fmt.fixed(abs(shift), 0),
            "day": "\(days + 1)",
            "total": "\(total)",
        ])
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.travelTitle, systemImage: "airplane", color: Palette.sky, tip: Copy.tipTravelProtection)
                Spacer()
                Text("\(Fmt.utcOffsetShort(Double(origin))) → \(Fmt.utcOffsetShort(Double(current)))")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.sky)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.sky.opacity(0.16), in: Capsule())
            }
            Text(summary)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sky.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.sky.opacity(0.3), lineWidth: 1))
    }

    private func healthBanner(_ hm: HealthMonitorResult) -> some View {
        let isAlert = hm.status == .alert
        let tint = isAlert ? Palette.rose : Palette.amber
        let flagged = hm.signals.filter { $0.severity == .alert || $0.severity == .elevated }
        let reasons = hm.reasonCodes.compactMap { reasonText($0) }.prefix(2)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.healthMonitorTitle, systemImage: "exclamationmark.shield.fill", color: tint, tip: Copy.tipHealthMonitor)
                Spacer()
                Text(isAlert ? Copy.healthStatusAlert : Copy.healthStatusWatch)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.2), in: Capsule())
            }
            if !flagged.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(flagged.indices, id: \.self) { i in
                            let sig = flagged[i]
                            let item = healthSignalChip(sig)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(item.detail)
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(tint)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
            if !reasons.isEmpty {
                Text(reasons.joined(separator: " "))
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(Copy.healthDisclaimer)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.32), lineWidth: 1))
    }

    private func reasonText(_ code: HealthMonitorReasonCode) -> String? {
        switch code {
        case .rhrHrvStrain: return Copy.healthReasonRhrHrv
        case .lowSpo2: return Copy.healthReasonLowSpo2
        case .rhrSpike: return Copy.healthReasonRhrSpike
        case .hrvDrop: return Copy.healthReasonHrvDrop
        case .breathRateElevated: return Copy.healthReasonBreathElevated
        }
    }

    private func healthSignalChip(_ sig: HealthMonitorSignal) -> (label: String, detail: String) {
        func fmt(_ v: Double?) -> String {
            guard let v, v.isFinite else { return "—" }
            return Fmt.fixed(v, v == v.rounded() ? 0 : 1)
        }
        switch sig.key {
        case .rhr:
            let d = sig.delta.map { " (\($0 > 0 ? "+" : "")\(Fmt.fixed($0, 0)))" } ?? ""
            return (Copy.healthSignalRhr, "\(fmt(sig.value)) bpm\(d)")
        case .hrv:
            let d = sig.delta.map { " (\($0 > 0 ? "+" : "")\(Fmt.fixed($0, 0))%)" } ?? ""
            return (Copy.healthSignalHrv, "\(fmt(sig.value)) ms\(d)")
        case .spo2:
            return (Copy.healthSignalSpo2, "\(fmt(sig.value))%")
        case .breathRate:
            let d = sig.delta.map { " (\($0 > 0 ? "+" : "")\(Fmt.fixed($0, 1)))" } ?? ""
            return (Copy.healthSignalBreath, "\(fmt(sig.value)) \(Copy.breathUnit)\(d)")
        }
    }
}

// MARK: - 今日运动目标

struct TargetStrainCard: View {
    let target: TargetStrainGuidance

    private var isAwaitingSleep: Bool { target.adviceCode == .awaitingSleep }

    private var badge: (text: String, color: Color) {
        switch target.progressStatus {
        case .inZone: return (Copy.targetInZoneBadge, Palette.emerald)
        case .above: return (Copy.targetAboveBadge, Palette.amber)
        case .below: return (Copy.targetBelowBadge, Palette.cyan)
        }
    }

    private var advice: String {
        switch target.adviceCode {
        case .greenPush: return Copy.adviceGreenPush
        case .greenBoost: return Copy.adviceGreenBoost
        case .yellowSteady: return Copy.adviceYellowSteady
        case .redRecover: return Copy.adviceRedRecover
        case .healthAlertRest: return Copy.adviceHealthAlertRest
        case .cappedOverreach: return Copy.adviceCappedOverreach
        case .inZoneDone: return Copy.adviceInZoneDone
        case .aboveTarget: return Copy.adviceAboveTarget
        case .calibratingModerate: return Copy.adviceCalibratingModerate
        case .awaitingSleep: return Copy.adviceAwaitingSleep
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.targetStrainTitle, systemImage: "flame.fill", color: Palette.cyan, tip: Copy.tipTargetStrain)
                if !isAwaitingSleep {
                    Badge(text: badge.text, color: badge.color)
                }
                Spacer(minLength: 0)
            }
            if !isAwaitingSleep {
                HStack(spacing: 4) {
                    Text("\(Copy.targetRangeLabel):")
                        .foregroundStyle(.secondary)
                    Text("\(Fmt.fixed(target.minPct, 0))–\(Fmt.fixed(target.maxPct, 0))%")
                        .fontWeight(.semibold)
                    Text("(\(Fmt.fixed(target.minIndex, 1))–\(Fmt.fixed(target.maxIndex, 1)) / 21)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(Copy.targetCurrentLabel):")
                        .foregroundStyle(.secondary)
                    Text("\(Fmt.fixed(target.currentPct, 0))%")
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.cyan)
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                progressTrack
            }
            Text(advice)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.cyan.opacity(0.25), lineWidth: 1))
    }

    private var progressTrack: some View {
        let bandLeft = min(96, max(0, target.minPct))
        let bandWidth = min(100 - bandLeft, max(4, target.maxPct - target.minPct))
        let fill = min(100, max(0, target.currentPct))
        let fillColor: Color = target.progressStatus == .inZone ? Palette.emerald : (target.progressStatus == .above ? Palette.amber : Palette.cyan)
        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Palette.emerald.opacity(0.25))
                    .overlay(Capsule().strokeBorder(Palette.emerald.opacity(0.45), lineWidth: 1))
                    .frame(width: max(0, w * bandWidth / 100))
                    .offset(x: w * bandLeft / 100)
                Capsule()
                    .fill(fillColor)
                    .frame(width: max(0, w * fill / 100))
                Circle()
                    .fill(Color(uiColor: .label))
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 2))
                    .offset(x: max(0, min(w - 14, w * fill / 100 - 7)))
            }
        }
        .frame(height: 10)
    }
}

// MARK: - 恢复度构成

struct RecoveryBreakdownCard: View {
    let data: DailyOverview

    private struct Row {
        let key: String
        let label: String
        let value: Double?
        let included: Bool
        let weight: Double
        let color: Color
        let detail: String?
    }

    private var rows: [Row] {
        let r = data.recovery
        let hrvEstablished = r.hrvComponent != nil && (r.hrvBaseline?.count ?? 0) >= 3
        let rhrEstablished = r.rhrComponent != nil && (r.rhrBaseline?.count ?? 0) >= 3
        let includeHrv = r.hrvComponent != nil && (hrvEstablished || !rhrEstablished)
        let includeRhr = r.rhrComponent != nil && (rhrEstablished || !hrvEstablished)
        let includeSleep = r.sleepComponent != nil

        var hrvDetail: String?
        if let hrv = data.hrvMs {
            var parts = [Fmt.fixed(hrv, 1) + " ms"]
            if let base = r.hrvBaseline {
                var s = "vs \(Copy.baselineShort) \(Fmt.fixed(base.mean, 1)) ms"
                if let d = r.hrvDeltaPct { s += " (\(Fmt.signed(d))%)" }
                parts.append(s)
            }
            hrvDetail = parts.joined(separator: " ")
        }
        var rhrDetail: String?
        if let rhr = data.restingHrBpm {
            var parts = [Fmt.fixed(rhr, 0) + " bpm"]
            if let base = r.rhrBaseline {
                var s = "vs \(Copy.baselineShort) \(Fmt.fixed(base.mean, 1)) bpm"
                if let d = r.rhrDeltaBpm { s += " (\(Fmt.signedFixed1(d)) bpm)" }
                parts.append(s)
            }
            rhrDetail = parts.joined(separator: " ")
        }
        var sleepDetail: String?
        if data.sleep.durationMin > 0 {
            sleepDetail = "\(Fmt.minutes(Double(data.sleep.durationMin))) / \(Copy.sleepNeedShort) \(Fmt.minutes(Double(data.sleep.sleepNeedMin))) · \(Copy.deepRemLabel) \(data.sleep.restorativePct)%"
        }
        return [
            Row(key: "hrv", label: Copy.hrvContrib, value: r.hrvComponent.map { Double($0) }, included: includeHrv, weight: 0.45, color: Palette.emerald, detail: hrvDetail),
            Row(key: "rhr", label: Copy.rhrContrib, value: r.rhrComponent.map { Double($0) }, included: includeRhr, weight: 0.30, color: Palette.rose, detail: rhrDetail),
            Row(key: "sleep", label: Copy.sleepContrib, value: r.sleepComponent, included: includeSleep, weight: 0.25, color: Palette.indigo, detail: sleepDetail),
        ]
    }

    private var activeWeightSum: Double {
        rows.reduce(0) { $0 + ($1.included ? $1.weight : 0) }
    }

    var body: some View {
        let list = rows
        let sum = activeWeightSum
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(Copy.recoveryBreakdown, systemImage: nil, color: Palette.neutral, tip: Copy.tipRecoveryBreakdown)
            ForEach(list, id: \.key) { row in
                let pct = row.included && sum > 0 ? Int(JsMath.round(row.weight / sum * 100)) : nil
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.label)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let pct {
                            Text("\(Copy.weightShort)\(pct)%")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(row.value.map { "\(Int(JsMath.round($0)))%" } ?? "—")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule()
                                .fill(row.color)
                                .frame(width: max(0, geo.size.width * min(100, max(0, row.value ?? 0)) / 100))
                        }
                    }
                    .frame(height: 6)
                    if let detail = row.detail {
                        Text(detail)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            let notes = data.recovery.notes
            if data.recovery.spo2Penalty > 0 || (data.recovery.score != nil && (notes.contains("no_hrv") || notes.contains("jet_lag_protected"))) {
                VStack(alignment: .leading, spacing: 4) {
                    if data.recovery.spo2Penalty > 0 {
                        Text(Copy.fill(Copy.spo2PenaltyNote, [
                            "val": data.spo2Avg.map { Fmt.fixed($0, 1) } ?? "—",
                            "pts": "\(data.recovery.spo2Penalty)",
                        ]))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Palette.amber)
                    }
                    if data.recovery.score != nil && notes.contains("no_hrv") {
                        Text(Copy.noHrvNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if data.recovery.score != nil && notes.contains("jet_lag_protected") {
                        Text(Copy.jetLagRecoveryNote)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Palette.sky)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }
}

// MARK: - 睡眠结构与需求

struct SleepStagesCard: View {
    let sleep: SleepAnalysisResult
    let sleepWindow: EpisodeWindow?
    let onGoSettings: () -> Void

    private struct DepthTile: Identifiable {
        let id: String
        let label: String
        let value: String
        let sub: String?
        let tip: String?
        let color: Color
    }

    private var totalStageMin: Int {
        sleep.deepMin + sleep.remMin + sleep.lightMin + sleep.awakeMin
    }

    private var isNapOnly: Bool {
        !sleep.hasOvernight && !sleep.naps.isEmpty && sleep.durationMin > 0
    }

    private var startTs: Int? {
        sleep.bedtimeTs ?? (sleep.hasOvernight ? sleepWindow.map { Int($0.startTime) } : nil)
    }

    private var endTs: Int? {
        sleep.wakeTimeTs ?? (sleep.hasOvernight ? sleepWindow.map { Int($0.endTime) } : nil)
    }

    private var hasPrimaryWindow: Bool {
        guard let s = startTs, let e = endTs else { return false }
        return e > s
    }

    private var primaryDurationMin: Int {
        if sleep.primaryDurationMin > 0 { return sleep.primaryDurationMin }
        return max(0, sleep.durationMin - sleep.napMin)
    }

    private var tiles: [DepthTile] {
        var out: [DepthTile] = []
        if let latency = sleep.sleepLatencyMin {
            out.append(DepthTile(id: "sol", label: Copy.sleepLatencyLabel, value: Fmt.minutes(Double(latency)), sub: nil, tip: nil, color: latency > 30 ? Palette.amber : .primary))
        }
        if let aw = sleep.awakeningsCount {
            out.append(DepthTile(id: "waso", label: Copy.awakeningsLabel, value: Copy.fill(Copy.awakeningsValue, ["n": "\(aw)"]), sub: nil, tip: nil, color: aw >= 4 ? Palette.amber : .primary))
        }
        if let reg = sleep.regularity {
            let statusLabel: String
            switch reg.status {
            case .consistent: statusLabel = Copy.regularityConsistent
            case .moderate: statusLabel = Copy.regularityModerate
            case .irregular: statusLabel = Copy.regularityIrregular
            }
            let sub: String
            if let jet = reg.socialJetlagMin, jet >= 30 {
                sub = Copy.fill(Copy.socialJetlagShort, ["m": "\(jet)"])
            } else {
                sub = statusLabel
            }
            let tone: Color = reg.status == .consistent ? Palette.emerald : (reg.status == .moderate ? Palette.amber : Palette.rose)
            let tip = Copy.fill(Copy.tipSleepRegularityDetail, [
                "days": "\(reg.sampleDays)",
                "score": "\(reg.score)",
                "bed": "\(reg.bedtimeStdMin)",
                "wake": "\(reg.wakeTimeStdMin)",
            ])
            out.append(DepthTile(id: "reg", label: Copy.sleepRegularityLabel, value: "±\(reg.avgStdMin)m", sub: sub, tip: tip, color: tone))
        }
        if sleep.breathRate != nil || sleep.breathQuality != nil {
            let br = sleep.breathRate
            let bq = sleep.breathQuality
            let bs = sleep.breathStatus
            let statusWord: String?
            switch bs {
            case .elevated: statusWord = Copy.breathStatusElevated
            case .low: statusWord = Copy.breathStatusLow
            case .watch: statusWord = Copy.breathStatusWatch
            default: statusWord = nil
            }
            let sub: String?
            if let statusWord {
                sub = statusWord
            } else if br != nil && bq != nil {
                sub = Copy.fill(Copy.breathQualityShort, ["q": "\(bq ?? 0)"])
            } else {
                sub = nil
            }
            let tone: Color = (bs == .elevated || bs == .low) ? Palette.rose : (bs == .watch ? Palette.amber : .primary)
            out.append(DepthTile(id: "breath", label: Copy.breathRateLabel,
                                 value: br != nil ? "\(Fmt.fixed(br ?? 0, 0)) \(Copy.breathUnit)" : "\(bq ?? 0)/100",
                                 sub: sub, tip: Copy.tipBreathDetail, color: tone))
        }
        if let dip = sleep.hrDip {
            let sub: String
            switch dip.status {
            case .early: sub = Copy.hrDipEarly
            case .mid: sub = Copy.hrDipMid
            case .late: sub = Copy.hrDipLate
            }
            let tone: Color = dip.status == .early ? Palette.emerald : (dip.status == .late ? Palette.amber : .primary)
            let tip = Copy.fill(Copy.tipHrDipDetail, ["pct": "\(dip.nadirPct)", "bpm": "\(dip.nadirBpm)"])
            out.append(DepthTile(id: "hr_dip", label: Copy.hrDipLabel, value: "\(dip.nadirBpm) bpm", sub: sub, tip: tip, color: tone))
        }
        return out
    }

    private var napRangeSummary: String {
        sleep.naps.map { n in
            let tz = n.tzOffsetMin ?? sleep.tzOffsetMin
            return "\(Fmt.clockHmWithOffset(n.startTime, tz))–\(Fmt.clockHmWithOffset(n.endTime, tz))"
        }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.sleepStages, systemImage: "moon.fill", color: Palette.indigo)
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Text("\(Copy.sleepNeed): \(Fmt.minutes(Double(sleep.sleepNeedMin)))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if sleep.baseSleepNeedMin != sleep.sleepNeedMin {
                        Button(action: onGoSettings) {
                            Text("\(Copy.sleepGoalTag) \(Fmt.minutes(Double(sleep.baseSleepNeedMin)))")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Palette.tileBackground, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if isNapOnly {
                napOnlyContent
            } else if sleep.durationMin > 0 {
                regularContent
            } else {
                Text(Copy.noDataDay)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private var napOnlyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Badge(text: Copy.sleepNapOnlyBadge, color: Palette.amber)
                Spacer()
                Text(Fmt.minutes(Double(sleep.napMin)))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            ForEach(sleep.naps.indices, id: \.self) { i in
                let n = sleep.naps[i]
                let tz = n.tzOffsetMin ?? sleep.tzOffsetMin
                HStack {
                    Text("\(Fmt.clockHmWithOffset(n.startTime, tz)) → \(Fmt.clockHmWithOffset(n.endTime, tz))")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                    Spacer()
                    Text(Fmt.minutes(Double(n.durationMin)))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.amber)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text(Copy.fill(Copy.sleepNapOnlySub, ["credit": Fmt.minutes(Double(sleep.napCreditMin))]))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var regularContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if hasPrimaryWindow, let s = startTs, let e = endTs {
                HStack(spacing: 8) {
                    Text("\(Fmt.clockHmWithOffset(s, sleep.tzOffsetMin)) → \(Fmt.clockHmWithOffset(e, sleep.tzOffsetMin))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    if primaryDurationMin > 0 {
                        Text("\(Copy.sleepPrimaryLabel) \(Fmt.minutes(Double(primaryDurationMin)))")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            stageBar
            HStack(spacing: 6) {
                stageTile(Copy.deep, sleep.deepMin, Palette.indigo)
                stageTile(Copy.rem, sleep.remMin, Palette.purple)
                stageTile(Copy.light, sleep.lightMin, Palette.sky.opacity(0.8))
                stageTile(Copy.awake, sleep.awakeMin, Palette.amber.opacity(0.8))
            }
            HStack {
                Text("\(Copy.efficiency): \(sleep.efficiency)%")
                Spacer()
                Text("\(Copy.deepRemLabel): \(sleep.restorativePct)%")
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            if !sleep.naps.isEmpty || !tiles.isEmpty {
                Divider().opacity(0.5)
                if !sleep.naps.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.max.fill")
                            .font(.caption2)
                            .foregroundStyle(Palette.amber)
                        Text(sleep.naps.count > 1 ? Copy.fill(Copy.sleepNapCountLabel, ["n": "\(sleep.naps.count)"]) : Copy.sleepNapLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.amber)
                        Text(napRangeSummary)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Fmt.minutes(Double(sleep.napMin)))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.amber)
                        InfoTip(text: Copy.fill(Copy.tipNapCredit, ["credit": Fmt.minutes(Double(sleep.napCreditMin))]))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Palette.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if !tiles.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(tiles) { tile in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 3) {
                                    Text(tile.label)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let tip = tile.tip { InfoTip(text: tip) }
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(tile.value)
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(tile.color)
                                    if let sub = tile.sub {
                                        Text(sub)
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    private var stageBar: some View {
        let segs: [(Int, Color)] = [
            (sleep.deepMin, Palette.indigo),
            (sleep.remMin, Palette.purple),
            (sleep.lightMin, Palette.sky.opacity(0.8)),
            (sleep.awakeMin, Palette.amber.opacity(0.8)),
        ]
        let total = Double(max(1, totalStageMin))
        return GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(segs.indices, id: \.self) { i in
                    let seg = segs[i]
                    if seg.0 > 0 {
                        Rectangle()
                            .fill(seg.1)
                            .frame(width: geo.size.width * Double(seg.0) / total)
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 11)
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    private func stageTile(_ label: String, _ min: Int, _ color: Color) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            Text(Fmt.minutes(Double(min)))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 今日心率变化

struct HeartRateCard: View {
    let data: DailyOverview
    @State private var showStepsOverlay = true

    private var totalZoneMin: Int {
        let z = data.strain.zones
        return z.zone1 + z.zone2 + z.zone3 + z.zone4 + z.zone5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.hrCurve, systemImage: nil, color: Palette.neutral, tip: Copy.tipHrCurve)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Text("\(Copy.rawTrimp): \(Fmt.fixed(data.strain.rawTrimp, 0))")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let steps = data.hourlyStepsSeries, !steps.isEmpty {
                        Button {
                            showStepsOverlay.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "figure.walk").font(.caption2)
                                Text(Copy.stepsOverlayLabel).font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(showStepsOverlay ? Palette.amber : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(showStepsOverlay ? Palette.amber.opacity(0.14) : Palette.tileBackground, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(showStepsOverlay ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: 12) {
                Text("\(Copy.peakHr): \(data.strain.peakBpm.map { "\($0) bpm" } ?? "—")")
                Text("\(Copy.avgHr): \(data.strain.avgBpm.map { "\($0) bpm" } ?? "—")")
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            HeartRateLineChart(points: data.heartRateSeries, stepsSeries: data.hourlyStepsSeries ?? [], showSteps: showStepsOverlay)

            if totalZoneMin > 0 {
                let zones: [(String, Int, Color)] = [
                    ("Z1", data.strain.zones.zone1, Palette.neutral),
                    ("Z2", data.strain.zones.zone2, Palette.sky),
                    ("Z3", data.strain.zones.zone3, Palette.emerald),
                    ("Z4", data.strain.zones.zone4, Palette.amber),
                    ("Z5", data.strain.zones.zone5, Palette.rose),
                ]
                HStack(spacing: 6) {
                    ForEach(zones.indices, id: \.self) { i in
                        let z = zones[i]
                        VStack(spacing: 2) {
                            Text(z.0).font(.caption2.weight(.bold)).foregroundStyle(z.2)
                            Text("\(z.1)m").font(.caption2.weight(.medium)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }
}

// MARK: - 全天压力与恢复平衡

struct DaytimeStressCard: View {
    let stress: StressAnalysisResult
    let stressSeries: [StressPoint]

    private var balanceText: String? {
        switch stress.balanceStatus {
        case .restorative: return Copy.stressBalanceRestorative
        case .strained: return Copy.stressBalanceStrained
        case .balanced: return Copy.stressBalanceBalanced
        default: return nil
        }
    }

    private var balanceColor: Color {
        switch stress.balanceStatus {
        case .restorative: return Palette.emerald
        case .strained: return Palette.rose
        default: return Palette.sky
        }
    }

    private var sourceBadge: String? {
        switch stress.source {
        case .autonomic: return Copy.stressSourceBadgeAutonomic
        case .device: return Copy.stressSourceBadgeDevice
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.daytimeStressTitle, systemImage: "brain.head.profile", color: Palette.sky,
                          tip: stress.source == .autonomic ? Copy.tipDaytimeStressAutonomic : Copy.tipDaytimeStress)
                if let balanceText {
                    Badge(text: balanceText, color: balanceColor)
                }
                if let sourceBadge {
                    Badge(text: sourceBadge, color: Palette.neutral)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Text("\(Copy.stressAvgLabel): \(stress.avg.map { "\($0)" } ?? "—")")
                Text("\(Copy.stressPeakLabel): \(stress.max.map { "\($0)" } ?? "—")")
                if let score = stress.balanceScore {
                    Text("\(Copy.stressBalanceLabel): \(score)").foregroundStyle(Palette.sky)
                }
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)

            if !stressSeries.isEmpty {
                StressLineChart(points: stressSeries)
            }

            let segs = zoneSegs
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(segs.indices, id: \.self) { i in
                        let seg = segs[i]
                        if seg.pct > 0 {
                            Rectangle()
                                .fill(seg.color)
                                .frame(width: geo.size.width * Double(seg.pct) / 100)
                        }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 9)
            .background(Color.primary.opacity(0.08), in: Capsule())

            HStack(spacing: 6) {
                ForEach(segs.indices, id: \.self) { i in
                    let seg = segs[i]
                    VStack(spacing: 2) {
                        HStack(spacing: 3) {
                            Circle().fill(seg.color).frame(width: 6, height: 6)
                            Text(seg.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text("\(seg.pct)%").font(.caption.weight(.semibold)).monospacedDigit()
                        Text(Fmt.minutes(Double(seg.min))).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Palette.tileBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
            HStack {
                Text("\(Copy.stressPeakLabel): \(stress.max.map { "\($0)" } ?? "—")")
                Spacer()
                Text("\(Copy.stressHighTimeLabel): \(Fmt.minutes(Double(stress.highStressMin)))")
            }
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }

    private var zoneSegs: [(label: String, pct: Int, min: Int, color: Color)] {
        [
            (Copy.stressRelaxed, stress.zonesPct.relaxed, stress.zonesMin.relaxed, Palette.emerald),
            (Copy.stressNormal, stress.zonesPct.normal, stress.zonesMin.normal, Palette.sky),
            (Copy.stressModerate, stress.zonesPct.moderate, stress.zonesMin.moderate, Palette.amber),
            (Copy.stressHigh, stress.zonesPct.high, stress.zonesMin.high, Palette.rose),
        ]
    }
}

// MARK: - 今日热量消耗

struct DailyBurnCard: View {
    let data: DailyOverview
    let onGoSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                CardTitle(Copy.dailyBurnTitle, systemImage: "flame.fill", color: Palette.amber, tip: Copy.tipDailyBurn)
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    if data.caloriesSource == .heartRate || data.caloriesSource == .device {
                        Badge(text: data.caloriesSource == .heartRate ? Copy.caloriesFromHr : Copy.caloriesFromDevice, color: Palette.neutral)
                    }
                    if data.bmrCalories == nil {
                        Button(action: onGoSettings) {
                            Text("\(data.caloriesSource == .heartRate ? Copy.addHeightForBmr : Copy.setBodyMetricsHint) →")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Palette.emerald)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let bmr = data.bmrCalories, let total = data.totalCalories {
                HStack(spacing: 8) {
                    StatTile(label: Copy.activeCaloriesLabel, value: Fmt.groupedInteger(data.activeCalories), unit: Copy.kcalUnit, valueColor: Palette.amber)
                    StatTile(label: Copy.bmrLabel, value: Fmt.groupedInteger(bmr), unit: Copy.kcalUnit)
                    StatTile(label: Copy.totalBurnLabel, value: Fmt.groupedInteger(total), unit: Copy.kcalUnit, valueColor: Palette.emerald)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(Copy.activeCaloriesLabel):")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(Fmt.groupedInteger(data.activeCalories))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Palette.amber)
                        .monospacedDigit()
                    Text(Copy.kcalUnit)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
