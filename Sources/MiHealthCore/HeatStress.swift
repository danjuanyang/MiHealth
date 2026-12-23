import Foundation

/// 与原项目 `packages/core/src/weather/heatStress.ts` 逐行对应。
///
/// 高温高湿环境下的跑步热应激分级与保守的配速等效补偿（Ely et al. 2007；
/// 常规 Temperature + Dew Point 跑步生理曲线）。只向上补偿：低温（< 18°C）或
/// T+D < 115°F 时返回 1.000，上限 +8%，因此凉爽/正常天气不会被扣分，极端值也不会过冲。

public enum HeatStressLevel: String, Sendable, Equatable, Codable {
    case cool
    case mild
    case warm
    case hot
    case extreme
}

public struct HeatStressEvaluation: Sendable, Equatable, Codable {
    public var level: HeatStressLevel
    /// 等效平地凉爽配速的速度倍率（>= 1.000，<= 1.080）。
    public var speedFactor: Double
    /// 存在实质热应激补偿（> +0.5%）时为 true。
    public var adjusted: Bool

    public init(level: HeatStressLevel, speedFactor: Double, adjusted: Bool) {
        self.level = level
        self.speedFactor = speedFactor
        self.adjusted = adjusted
    }
}

public enum HeatStress {
    /// 用 Magnus 公式由环境温度（°C）与相对湿度（%）估算露点（°C）。
    public static func estimateDewPointC(tempC: Double, humidityPct: Double) -> Double {
        let rh = jsClamp(humidityPct, 5, 100)
        let a = 17.625
        let b = 243.04
        let gamma = log(rh / 100) + (a * tempC) / (b + tempC)
        return jsRound1((b * gamma) / (a - gamma))
    }

    /// 由环境温度（°C）与露点（°C）（或回退到相对湿度 %）评估户外有氧运动的热负荷。
    ///
    /// 温度缺失、非有限或超出 [-40, 60] 时返回 nil。
    public static func evaluate(
        tempC: Double?,
        dewPointC: Double? = nil,
        humidityPct: Double? = nil
    ) -> HeatStressEvaluation? {
        guard let tempC, tempC.isFinite, tempC >= -40, tempC <= 60 else { return nil }

        let effectiveDewC: Double
        if let dewPointC, dewPointC.isFinite {
            effectiveDewC = dewPointC
        } else if let humidityPct, humidityPct.isFinite {
            effectiveDewC = estimateDewPointC(tempC: tempC, humidityPct: humidityPct)
        } else {
            effectiveDewC = estimateDewPointC(tempC: tempC, humidityPct: 55)
        }

        let sumF = 1.8 * (tempC + effectiveDewC) + 64

        // 低于 18°C 或 T+D < 115°F：最佳凉爽跑步窗口，零热拖拽。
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

        let speedFactor = jsRound4(1 + jsClamp(extraPct, 0, 0.08))
        return HeatStressEvaluation(
            level: level,
            speedFactor: speedFactor,
            adjusted: speedFactor > 1.005
        )
    }
}
