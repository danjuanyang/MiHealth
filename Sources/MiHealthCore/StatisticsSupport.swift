import Foundation

/// 基础统计工具：统计内核移植后的公共函数，需与原项目 `computeStats` 保持一致。
public enum StatisticsSupport {
    /// 算术平均；空数组返回 nil。
    public static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0.0, +) / Double(values.count)
    }

    /// 中位数；空数组返回 nil；偶数个样本取中间两数平均。
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[mid]
        }
        return (sorted[mid - 1] + sorted[mid]) / 2.0
    }
}
