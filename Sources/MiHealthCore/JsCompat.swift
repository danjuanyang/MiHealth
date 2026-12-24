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

// MARK: - NaN 传播

/// 以下工具保证与 JavaScript 完全一致的 NaN / Infinity 语义。
///
/// Swift 的 `max` / `min` 遇到 NaN 会返回另一个操作数（吞掉 NaN），
/// `JsMath.roundInt` 也会把 NaN 钳成 0；而 JS 的 `Math.max` / `Math.min` / `Math.round`
/// 一律传播 NaN。统计内核里 `rawTrimp`、基线样本等都可能是 NaN，必须显式对齐。

/// 等价于 `Math.max(a, b)`：任一操作数为 NaN 时返回 NaN。
@inline(__always)
public func jsMax(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return max(a, b)
}

/// 等价于 `Math.min(a, b)`：任一操作数为 NaN 时返回 NaN。
@inline(__always)
public func jsMin(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    return min(a, b)
}

/// 等价于 `Math.max(lo, Math.min(hi, n))`，NaN 传播。
@inline(__always)
public func jsClamp(_ n: Double, _ lo: Double, _ hi: Double) -> Double {
    jsMax(lo, jsMin(hi, n))
}

/// 等价于 `Math.round(x)`，NaN / ±Infinity 原样返回（`JsMath.round` 已满足）。
@inline(__always)
public func jsRound(_ x: Double) -> Double {
    JsMath.round(x)
}

/// 等价于 `Math.round(x * 10) / 10`，NaN / ±Infinity 原样返回。
@inline(__always)
public func jsRound1(_ x: Double) -> Double {
    JsMath.round(x * 10) / 10.0
}

/// 等价于 `Math.round(x * 100) / 100`，NaN / ±Infinity 原样返回。
@inline(__always)
public func jsRound2(_ x: Double) -> Double {
    JsMath.round(x * 100) / 100.0
}

/// 等价于 `Math.round(x * 10000) / 10000`，NaN / ±Infinity 原样返回。
@inline(__always)
public func jsRound4(_ x: Double) -> Double {
    JsMath.round(x * 10000) / 10000.0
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

// MARK: - 字符串格式化

/// 等价于 `x.toFixed(1)`：按精确十进制值四舍五入到 1 位小数（远离零），
/// `-0` 输出 `"0.0"`（JS 的 `toFixed` 不会给负零加符号）。
public func jsToFixed1(_ x: Double) -> String {
    if x.isNaN { return "NaN" }
    if x.isInfinite { return x > 0 ? "Infinity" : "-Infinity" }
    let negative = x < 0
    let scaled = JsMath.roundInt((abs(x) * 10).rounded(.toNearestOrAwayFromZero))
    let intPart = scaled / 10
    let frac = scaled % 10
    return (negative ? "-" : "") + "\(intPart).\(frac)"
}
