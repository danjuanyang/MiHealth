import Foundation

/// 与 JavaScript 语义对齐的数值与排序工具。
///
/// 原项目是 TypeScript，`Math.round` 采用「向 +∞ 舍入」（`Math.round(-2.5) == -2`），
/// 而 Swift 的 `rounded()` 是「远离零舍入」；`Array.prototype.sort` 自 ES2019 起保证稳定，
/// Swift 的 `sort` 不保证稳定。移植时必须显式对齐，否则在负值与并列元素上会出现偏差。
public enum JsMath {
    /// 等价于 `Math.round(x)`。
    @inline(__always)
    public static func round(_ x: Double) -> Double {
        (x + 0.5).rounded(.down)
    }

    /// 等价于 `Math.round(x)` 后转整数；超出 `Int` 范围或非有限值时钳制，避免崩溃。
    @inline(__always)
    public static func roundInt(_ x: Double) -> Int {
        clampToInt((x + 0.5).rounded(.down))
    }

    /// 等价于 `Math.round(x * 10) / 10`。
    @inline(__always)
    public static func round1(_ x: Double) -> Double {
        Double(roundInt(x * 10)) / 10.0
    }

    /// 等价于 `Math.floor(x)` 后转整数；超出 `Int` 范围或非有限值时钳制，避免崩溃。
    @inline(__always)
    public static func floorInt(_ x: Double) -> Int {
        clampToInt(x.rounded(.down))
    }

    @inline(__always)
    private static func clampToInt(_ value: Double) -> Int {
        if value.isNaN { return 0 }
        if value >= Double(Int.max) { return Int.max }
        if value <= Double(Int.min) { return Int.min }
        return Int(value)
    }
}

extension Array {
    /// 稳定排序：比较器返回相等时保持原始顺序，等价于 JS 的 `Array.prototype.sort`。
    public func stableSorted(by areInIncreasingOrder: (Element, Element) -> Bool) -> [Element] {
        enumerated()
            .sorted { lhs, rhs in
                if areInIncreasingOrder(lhs.element, rhs.element) { return true }
                if areInIncreasingOrder(rhs.element, lhs.element) { return false }
                return lhs.offset < rhs.offset
            }
            .map { $0.element }
    }
}

extension Character {
    /// 仅 ASCII 小写字母，等价于正则字符类 `[a-z]`。
    var isAsciiLowercase: Bool {
        guard let v = asciiValue else { return false }
        return v >= 97 && v <= 122
    }

    /// 仅 ASCII 数字，等价于正则字符类 `[0-9]`。
    var isAsciiDigit: Bool {
        guard let v = asciiValue else { return false }
        return v >= 48 && v <= 57
    }
}
