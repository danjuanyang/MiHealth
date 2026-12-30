import Foundation

/// 跑步热应激分级与保守配速等效补偿，逐行移植参考 `packages/core/src/weather/heatStress.ts`
/// （Ely et al. 2007；标准 Temperature + Dew Point 跑步生理曲线）。
///
/// 仅在高温/高湿条件下向上补偿（凉爽条件 < 18°C 或 T+D < 115°F 时返回 1.000），
/// 速度等效系数封顶 +8%，既不惩罚凉爽/正常跑步，也避免极端值过冲。

/// 热应激等级：`cool` / `mild` / `warm` / `hot` / `extreme`。
enum HeatStressLevel: String, Equatable, Codable {
    case cool
    case mild
    case warm
    case hot
    case extreme
}

/// 热应激评估结果。
struct HeatStressEvaluation: Equatable {
    /// 热应激等级。
    var level: HeatStressLevel
    /// 等效平坦凉爽条件下的跑步速度系数（>= 1.000，<= 1.080）。
    var speedFactor: Double
    /// 是否存在有意义的热应激补偿（> +0.5%）。
    var adjusted: Bool
}

/// 由环境温度（°C）与相对湿度（%）经 Magnus 公式估算露点（°C）。
/// 对应参考 `estimateDewPointC`：`Math.round(x * 10) / 10` → `round1`（保留 1 位小数，半值向 +∞）。
func estimateDewPointC(tempC: Double, humidityPct: Double) -> Double {
    let rh = max(5, min(100, humidityPct))
    let a = 17.625
    let b = 243.04
    let gamma = log(rh / 100) + (a * tempC) / (b + tempC)
    return round1((b * gamma) / (a - gamma))
}

/// 评估户外有氧运动的热负荷：输入温度（°C）与露点（°C）（或湿度 % 回退）。
///
/// 与参考 `evaluateHeatStress(tempC, dewPointC, humidityPct)` 一致：
/// - `tempC` 为 nil / 非有限 / 超出 `-40...60` → 返回 nil；
/// - 有效露点优先取 `dewPointC`，否则用 `estimateDewPointC(tempC, humidityPct)`，湿度缺失时按 55% 估算；
/// - `sumF = 1.8 * (T + D) + 64`，按 115/130/145/160 分段，速度系数向上封顶 +8%，`round4` 舍入。
func evaluateHeatStress(
    tempC: Double?,
    dewPointC: Double? = nil,
    humidityPct: Double? = nil
) -> HeatStressEvaluation? {
    guard let tempC = tempC, tempC.isFinite, tempC >= -40, tempC <= 60 else {
        return nil
    }
    let effectiveDewC: Double
    if let dewPointC = dewPointC, dewPointC.isFinite {
        effectiveDewC = dewPointC
    } else if let humidityPct = humidityPct, humidityPct.isFinite {
        effectiveDewC = estimateDewPointC(tempC: tempC, humidityPct: humidityPct)
    } else {
        effectiveDewC = estimateDewPointC(tempC: tempC, humidityPct: 55)
    }

    let sumF = 1.8 * (tempC + effectiveDewC) + 64

    // 环境温度 < 18°C 或 T+D < 115°F：最佳凉爽跑步窗口，无热负荷拖累。
    if tempC < 18 || sumF < 115 {
        return HeatStressEvaluation(level: .cool, speedFactor: 1.0, adjusted: false)
    }

    let extraPct: Double
    let level: HeatStressLevel
    if sumF < 130 {
        level = .mild
        extraPct = ((sumF - 115) / 15) * 0.015
    } else if sumF < 145 {
        level = .warm
        extraPct = 0.015 + ((sumF - 130) / 15) * 0.02
    } else if sumF < 160 {
        level = .hot
        extraPct = 0.035 + ((sumF - 145) / 15) * 0.025
    } else {
        level = .extreme
        extraPct = min(0.08, 0.06 + ((sumF - 160) / 15) * 0.02)
    }

    let speedFactor = round4(1 + clamp(extraPct, 0, 0.08))
    return HeatStressEvaluation(
        level: level,
        speedFactor: speedFactor,
        adjusted: speedFactor > 1.005
    )
}
