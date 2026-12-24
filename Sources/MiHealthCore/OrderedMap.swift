import Foundation

/// 保序映射：复刻 JavaScript `Map` 的插入顺序语义。
///
/// 聚合层大量依赖 `for (const [k, v] of map.entries())` 的遍历顺序来做浮点累加与
/// 「先到先得」判断，而 Swift 的 `Dictionary` 顺序不确定。`set` 已存在的键只替换值、
/// 保留首次插入位置；`delete` 会把键从顺序表里移除。
public struct OrderedMap<Value> {
    public private(set) var keys: [String] = []
    private var storage: [String: Value] = [:]

    public init() {}

    public init(_ pairs: [(String, Value)]) {
        for (key, value) in pairs { self[key] = value }
    }

    public subscript(key: String) -> Value? {
        get { storage[key] }
        set {
            if let newValue {
                if storage[key] == nil { keys.append(key) }
                storage[key] = newValue
            } else if storage[key] != nil {
                keys.removeAll { $0 == key }
                storage[key] = nil
            }
        }
    }

    public func has(_ key: String) -> Bool { storage[key] != nil }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    /// 按插入顺序的键值对，等价于 `[...map.entries()]`。
    public var pairs: [(String, Value)] { keys.map { ($0, storage[$0]!) } }

    public var values: [Value] { keys.map { storage[$0]! } }

    public mutating func removeAll() {
        keys.removeAll()
        storage.removeAll()
    }
}

extension OrderedMap: Equatable where Value: Equatable {
    public static func == (lhs: OrderedMap<Value>, rhs: OrderedMap<Value>) -> Bool {
        lhs.keys == rhs.keys && lhs.storage == rhs.storage
    }
}

extension OrderedMap: Sendable where Value: Sendable {}
