import Foundation
import SwiftUI

/// 运动与训练负荷的中文文案、图标与格式化辅助（活动页/趋势页共享）。
enum WorkoutFormat {
    /// 运动分类中文名（按 category / sportKey 关键词映射，未知回退原值）。
    static func categoryLabel(_ category: String, sportKey: String? = nil) -> String {
        let text = "\(category) \(sportKey ?? "")".lowercased()
        if text.contains("run") || text.contains("jog") { return "跑步" }
        if text.contains("walk") { return "步行" }
        if text.contains("stair") { return "爬楼" }
        if text.contains("hik") || text.contains("climb") || text.contains("mount") { return "徒步" }
        if text.contains("cycl") || text.contains("bike") || text.contains("rid") { return "骑行" }
        if text.contains("swim") { return "游泳" }
        if text.contains("strength") || text.contains("weight") || text.contains("gym") { return "力量训练" }
        if text.contains("yoga") { return "瑜伽" }
        if text.contains("interval") || text.contains("hiit") { return "间歇训练" }
        if text.contains("elliptical") { return "椭圆机" }
        if text.contains("rower") || text.contains("rowing") { return "划船" }
        if text.contains("jump") { return "跳绳" }
        if text.contains("basketball") { return "篮球" }
        if text.contains("football") || text.contains("soccer") { return "足球" }
        if text.contains("badminton") { return "羽毛球" }
        if text.contains("tennis") { return "网球" }
        return category.isEmpty ? "运动" : category
    }

    /// 运动分类对应 SF Symbol（未知回退 `figure.mixed.cardio`）。
    static func categorySymbol(_ category: String, sportKey: String? = nil) -> String {
        let text = "\(category) \(sportKey ?? "")".lowercased()
        if text.contains("run") || text.contains("jog") { return "figure.run" }
        if text.contains("walk") { return "figure.walk" }
        if text.contains("stair") { return "figure.stair.stepper" }
        if text.contains("hik") || text.contains("climb") || text.contains("mount") { return "figure.hiking" }
        if text.contains("cycl") || text.contains("bike") || text.contains("rid") { return "bicycle" }
        if text.contains("swim") { return "figure.pool.swim" }
        if text.contains("strength") || text.contains("weight") || text.contains("gym") { return "dumbbell.fill" }
        if text.contains("yoga") { return "figure.yoga" }
        if text.contains("interval") || text.contains("hiit") { return "figure.highintensity.intervaltraining" }
        if text.contains("elliptical") { return "figure.elliptical" }
        if text.contains("rower") || text.contains("rowing") { return "figure.rower" }
        if text.contains("jump") { return "figure.jumprope" }
        if text.contains("basketball") { return "basketball.fill" }
        if text.contains("football") || text.contains("soccer") { return "soccerball" }
        if text.contains("badminton") { return "figure.badminton" }
        if text.contains("tennis") { return "tennis.racket" }
        return "figure.mixed.cardio"
    }

    /// 训练负荷状态中文。
    static func loadStatusLabel(_ status: TrainingLoadStatus) -> String {
        switch status {
        case .calibrating: return "校准中"
        case .undertraining: return "训练不足"
        case .maintaining: return "维持"
        case .productive: return "有效提升"
        case .overreaching: return "过度负荷"
        }
    }

    /// 训练负荷状态颜色。
    static func loadStatusColor(_ status: TrainingLoadStatus) -> Color {
        switch status {
        case .calibrating: return .gray
        case .undertraining: return .blue
        case .maintaining: return .green
        case .productive: return .teal
        case .overreaching: return .red
        }
    }

    /// 热应激等级中文。
    static func heatStressLabel(_ level: HeatStressLevel?) -> String {
        switch level {
        case .some(.cool): return "凉爽"
        case .some(.mild): return "温和"
        case .some(.warm): return "偏热"
        case .some(.hot): return "炎热"
        case .some(.extreme): return "酷热"
        default: return "—"
        }
    }

    /// 秒 → `H:MM:SS` / `M:SS`。
    static func duration(_ sec: Int?) -> String {
        guard let sec = sec, sec >= 0 else { return "—" }
        let h = sec / 3600
        let m = (sec % 3600) / 60
        let s = sec % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// 配速（秒/公里）→ `5'30"/km`。
    static func pace(_ secPerKm: Double?) -> String {
        guard let v = secPerKm, v.isFinite, v > 0 else { return "—" }
        let total = Int(v.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d'%02d\"/km", m, s)
    }

    /// 距离（米）→ `5.23 km`（不足 1 km 时显示米）。
    static func distance(_ meters: Double?) -> String {
        guard let d = meters, d.isFinite, d > 0 else { return "—" }
        if d >= 1000 { return String(format: "%.2f km", d / 1000) }
        return "\(Int(d.rounded())) m"
    }

    /// 运动开始时刻（按记录自身 UTC 偏移，回退给定时区）。
    static func startClock(_ workout: WorkoutRecord, fallbackTimeZone: String = TimeZone.current.identifier) -> String {
        TodayFormat.clock(workout.startTime, tzOffsetMin: workout.tzOffsetMin, fallbackTimeZone: fallbackTimeZone)
    }

    /// 运动展示名称：中文分类（未知时附 sportKey）。
    static func displayName(_ workout: WorkoutRecord) -> String {
        let label = categoryLabel(workout.category, sportKey: workout.sportKey)
        if label == workout.category && !workout.sportKey.isEmpty {
            return "\(workout.category) · \(workout.sportKey)"
        }
        return label
    }
}
