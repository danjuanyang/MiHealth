import Foundation

@inline(__always) func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
@inline(__always) func jsRoundInt(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
@inline(__always) func clamp<T: Comparable>(_ x: T, _ lo: T, _ hi: T) -> T { max(lo, min(hi, x)) }
@inline(__always) func round1(_ x: Double) -> Double { jsRound(x * 10) / 10 }
@inline(__always) func round2(_ x: Double) -> Double { jsRound(x * 100) / 100 }
@inline(__always) func round4(_ x: Double) -> Double { jsRound(x * 10000) / 10000 }
