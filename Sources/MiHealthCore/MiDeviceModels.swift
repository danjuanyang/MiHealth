import Foundation

/// 与原项目 `packages/core/src/miclient/deviceModels.ts` 对应。
///
/// 只使用 `/app/v1/source/get_source_list` 的公开字段（`model` / `status` / 时间戳），
/// 绝不读取 `detail`、SN、MAC、DID 或用户自定义别名，避免把设备指纹带进应用。

public struct RawMiSourceEntry: Codable, Sendable, Equatable {
    public var model: String?
    public var status: Double?
    public var createTime: Double?
    public var updateTime: Double?

    enum CodingKeys: String, CodingKey {
        case model
        case status
        case createTime = "create_time"
        case updateTime = "update_time"
    }

    public init(
        model: String? = nil,
        status: Double? = nil,
        createTime: Double? = nil,
        updateTime: Double? = nil
    ) {
        self.model = model
        self.status = status
        self.createTime = createTime
        self.updateTime = updateTime
    }

    /// 从云端返回的 JSON 构造；数值字段允许字符串形式（与原版 `Number(...)` 一致）。
    public init(json: MiJSON) {
        model = json["model"]?.stringValue
        status = RawMiSourceEntry.number(json["status"])
        createTime = RawMiSourceEntry.number(json["create_time"])
        updateTime = RawMiSourceEntry.number(json["update_time"])
    }

    private static func number(_ value: MiJSON?) -> Double? {
        guard let value, !value.isNull else { return nil }
        if let n = value.doubleValue, n.isFinite { return n }
        return nil
    }
}

/// 校验并规范化公开的小米穿戴设备型号（例如 `miwear.watch.q66gln`）。
/// 拒绝虚拟的手机/App/手动来源，以及任何数字 DID、MAC、SN 或自由别名。
public func sanitizeDeviceModel(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if cleaned.isEmpty || cleaned.count > 48 { return nil }
    if cleaned.hasPrefix("mihlth.xiaomi.fitness.")
        || cleaned.hasPrefix("hlth.gen_")
        || cleaned.hasSuffix(".phone")
        || cleaned.hasSuffix(".app")
        || cleaned.hasSuffix(".manually") {
        return nil
    }
    guard isPublicWearableModel(cleaned) else { return nil }
    return cleaned
}

/// 等价于正则 `^[a-z][a-z0-9_-]{1,20}\.[a-z][a-z0-9_-]{1,20}\.[a-z0-9_-]{1,32}$`。
private func isPublicWearableModel(_ value: String) -> Bool {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return false }

    func isHeadSegment(_ segment: Substring) -> Bool {
        guard let first = segment.first, first.isAsciiLowercase else { return false }
        let rest = segment.dropFirst()
        guard rest.count >= 1, rest.count <= 20 else { return false }
        return rest.allSatisfy { $0.isAsciiLowercase || $0.isAsciiDigit || $0 == "_" || $0 == "-" }
    }

    guard isHeadSegment(parts[0]), isHeadSegment(parts[1]) else { return false }
    let tail = parts[2]
    guard tail.count >= 1, tail.count <= 32 else { return false }
    return tail.allSatisfy { $0.isAsciiLowercase || $0.isAsciiDigit || $0 == "_" || $0 == "-" }
}

/// 从来源列表中选出主穿戴设备型号：激活状态优先，其次更新时间较新者。
public func parsePrimaryWearableModel(_ sources: [RawMiSourceEntry]) -> String? {
    var best: (model: String, active: Bool, updatedAt: Double)?
    for item in sources {
        guard let model = sanitizeDeviceModel(item.model) else { continue }
        let active = (item.status ?? 0) == 1
        let updatedAt = max(item.updateTime ?? 0, item.createTime ?? 0)
        if let current = best {
            if (active && !current.active) || (active == current.active && updatedAt > current.updatedAt) {
                best = (model, active, updatedAt)
            }
        } else {
            best = (model, active, updatedAt)
        }
    }
    return best?.model
}

/// 已核实的官方型号代码到产品名映射（来自 miot-spec.org 与 Mi Fitness 来源列表）。
public let xiaomiWearableModels: [String: String] = [
    // Xiaomi Smart Band 6 / 7
    "hmpace.watch.v6": "Mi Smart Band 6",
    "hmpace.watch.v6nfc": "Mi Smart Band 6 NFC",
    "hmpace.watch.v7": "Xiaomi Smart Band 7",
    "hmpace.watch.v7nfc": "Xiaomi Smart Band 7 NFC",
    "miwear.watch.l66": "Xiaomi Smart Band 7",
    "miwear.watch.l67": "Xiaomi Smart Band 7 Pro",

    // Xiaomi Smart Band 8
    "miwear.watch.m66": "Xiaomi Smart Band 8",
    "miwear.watch.m66gl": "Xiaomi Smart Band 8",
    "miwear.watch.m66dsn": "Xiaomi Smart Band 8",
    "miwear.watch.m66nfc": "Xiaomi Smart Band 8 NFC",
    "miwear.watch.m66gln": "Xiaomi Smart Band 8 NFC",
    "miwear.watch.m66tc": "Xiaomi Smart Band 8 Ceramic",
    "lchz.watch.m67": "Xiaomi Smart Band 8 Pro",
    "lchz.watch.m67gl": "Xiaomi Smart Band 8 Pro",
    "lchz.watch.m67ys": "Xiaomi Smart Band 8 Pro",
    "mijia.watch.m69": "Xiaomi Smart Band 8 Active",
    "mijia.watch.m69gl": "Xiaomi Smart Band 8 Active",
    "mijia.watch.m69as": "Xiaomi Smart Band 8 Active",
    "mijia.watch.m69bas": "Xiaomi Smart Band 8 Active",
    "mijia.watch.m69bgl": "Xiaomi Smart Band 8 Active",

    // Xiaomi Smart Band 9
    "mijia.watch.n66": "Xiaomi Smart Band 9",
    "miwear.watch.n66cn": "Xiaomi Smart Band 9",
    "miwear.watch.n66gl": "Xiaomi Smart Band 9",
    "miwear.watch.n66nfc": "Xiaomi Smart Band 9 NFC",
    "miwear.watch.n66gln": "Xiaomi Smart Band 9 NFC",
    "miwear.watch.n66tc": "Xiaomi Smart Band 9 Ceramic",
    "miwear.watch.n67cn": "Xiaomi Smart Band 9 Pro",
    "miwear.watch.n67gl": "Xiaomi Smart Band 9 Pro",
    "miwear.watch.n69cn": "Xiaomi Smart Band 9 Active",
    "miwear.watch.n69gl": "Xiaomi Smart Band 9 Active",

    // Xiaomi Smart Band 10
    "miwear.watch.o66cn": "Xiaomi Smart Band 10",
    "miwear.watch.o66gl": "Xiaomi Smart Band 10",
    "miwear.watch.o66glp": "Xiaomi Smart Band 10",
    "miwear.watch.o6610": "Xiaomi Smart Band 10",
    "miwear.watch.o66lj": "Xiaomi Smart Band 10",
    "miwear.watch.o66nfc": "Xiaomi Smart Band 10 NFC",
    "miwear.watch.o66gln": "Xiaomi Smart Band 10 NFC",
    "miwear.watch.o66tc": "Xiaomi Smart Band 10 Ceramic",
    "miwear.watch.o66glt": "Xiaomi Smart Band 10 Ceramic",
    "miwear.watch.p67cn": "Xiaomi Smart Band 10 Pro",
    "miwear.watch.p67gl": "Xiaomi Smart Band 10 Pro",
    "miwear.watch.p67gln": "Xiaomi Smart Band 10 Pro NFC",
    "miwear.watch.p67tc": "Xiaomi Smart Band 10 Pro Ceramic",

    // Xiaomi Smart Band 11
    "miwear.watch.q66cn": "Xiaomi Smart Band 11",
    "miwear.watch.q66gl": "Xiaomi Smart Band 11",
    "miwear.watch.q66ys": "Xiaomi Smart Band 11",
    "miwear.watch.q66nfc": "Xiaomi Smart Band 11 NFC",
    "miwear.watch.q66gln": "Xiaomi Smart Band 11 NFC",
    "miwear.watch.q66tc": "Xiaomi Smart Band 11 Ceramic",
    "miwear.watch.q66u": "Xiaomi Smart Band 11 Full Metal",

    // Redmi Watch
    "lchz.watch.m65": "Redmi Watch 3",
    "lchz.watch.m65s": "Redmi Watch 3",
    "lchz.watch.m65sm": "Redmi Watch 3",
    "lchz.watch.m65a": "Redmi Watch 3 Active",
    "lchz.watch.m65ac": "Redmi Watch 3 Active",
    "lchz.watch.m65ai": "Redmi Watch 3 Active",
    "lchz.watch.m65sa": "Redmi Watch 3 Active",
    "lchz.watch.n65": "Redmi Watch 4",
    "lchz.watch.n65gl": "Redmi Watch 4",
    "lchz.watch.n65acn": "Redmi Watch 5 Active",
    "lchz.watch.n65agl": "Redmi Watch 5 Active",
    "lchz.watch.n65ain": "Redmi Watch 5 Active",
    "lchz.watch.n65bgl": "Redmi Watch 5 Lite",
    "miwear.watch.o65": "Redmi Watch 5",
    "miwear.watch.o65w": "Redmi Watch 5",
    "miwear.watch.o65m": "Redmi Watch 5 eSIM",
    "mijia.watch.o65": "Redmi Watch 5",
    "mijia.watch.o65w": "Redmi Watch 5",
    "miwear.watch.p65": "Redmi Watch 6",
    "miwear.watch.p65cn": "Redmi Watch 6",
    "miwear.watch.p65gl": "Redmi Watch 6",
    "miwear.watch.p65n": "Redmi Watch 6 NFC",
    "miwear.watch.p65nfc": "Redmi Watch 6 NFC",
    "miwear.watch.p65gln": "Redmi Watch 6 NFC",

    // Xiaomi Watch
    "mijia.watch.l61": "Xiaomi Watch S1 Pro",
    "mijia.watch.l61tw": "Xiaomi Watch S1 Pro",
    "mijia.watch.l61w": "Xiaomi Watch S1 Pro",
    "mijia.watch.m61": "Xiaomi Watch 2 Pro",
    "mijia.watch.m61c": "Xiaomi Watch 2 Pro",
    "mijia.watch.m61w": "Xiaomi Watch 2 Pro",
    "mijia.watch.m61wl": "Xiaomi Watch 2 Pro",
    "mijia.watch.m61twl": "Xiaomi Watch 2 Pro",
    "lchz.watch.n62": "Xiaomi Watch S3",
    "mijia.watch.n62": "Xiaomi Watch S3",
    "mijia.watch.n62w": "Xiaomi Watch S3",
    "mijia.watch.n62w2": "Xiaomi Watch S3",
    "mijia.watch.n62lte": "Xiaomi Watch S3 eSIM",
    "mijia.watch.n62car": "Xiaomi Watch S3 eSIM",
    "mijia.watch.n62cg": "Xiaomi Watch S3 eSIM",
    "mijia.watch.n62s": "Xiaomi Watch S4 Sport",
    "mijia.watch.o62": "Xiaomi Watch S4",
    "mijia.watch.o62gl": "Xiaomi Watch S4",
    "mijia.watch.o62lte": "Xiaomi Watch S4 eSIM",
    "mijia.watch.o62m": "Xiaomi Watch S4 eSIM",
    "mijia.watch.lteo62": "Xiaomi Watch S4 eSIM",
    "miwear.watch.o63": "Xiaomi Watch S4 41mm",
    "miwear.watch.o63w": "Xiaomi Watch S4 41mm",
    "miwear.watch.o61": "Xiaomi Watch 5",
    "miwear.watch.o61w": "Xiaomi Watch 5",
    "miwear.watch.o61lte": "Xiaomi Watch 5 eSIM",
    "miwear.watch.p62": "Xiaomi Watch S5",
    "miwear.watch.p62g": "Xiaomi Watch S5",
    "miwear.watch.p62lte": "Xiaomi Watch S5 eSIM",
    "miwear.watch.p62m": "Xiaomi Watch S5 eSIM",
    "miwear.watch.q63": "Xiaomi Watch S5",
]

public enum WearableFamily: String, Sendable {
    case band
    case redmiWatch = "redmi_watch"
    case watch
}

public struct WearableSeriesRule: Sendable {
    public let code: String
    public let baseName: String
    public let family: WearableFamily

    public init(code: String, baseName: String, family: WearableFamily) {
        self.code = code
        self.baseName = baseName
        self.family = family
    }
}

private let knownWatchVendors: Set<String> = ["miwear", "mijia", "lchz"]

/// 系列前缀规则；更具体的子系列（4–5 字符）必须排在 3 字符父系列之前。
public let wearableSeriesRules: [WearableSeriesRule] = [
    WearableSeriesRule(code: "m65sa", baseName: "Redmi Watch 3 Active", family: .redmiWatch),
    WearableSeriesRule(code: "m65a", baseName: "Redmi Watch 3 Active", family: .redmiWatch),
    WearableSeriesRule(code: "n65a", baseName: "Redmi Watch 5 Active", family: .redmiWatch),
    WearableSeriesRule(code: "n65b", baseName: "Redmi Watch 5 Lite", family: .redmiWatch),
    WearableSeriesRule(code: "n62s", baseName: "Xiaomi Watch S4 Sport", family: .watch),

    WearableSeriesRule(code: "l66", baseName: "Xiaomi Smart Band 7", family: .band),
    WearableSeriesRule(code: "l67", baseName: "Xiaomi Smart Band 7 Pro", family: .band),
    WearableSeriesRule(code: "m66", baseName: "Xiaomi Smart Band 8", family: .band),
    WearableSeriesRule(code: "m67", baseName: "Xiaomi Smart Band 8 Pro", family: .band),
    WearableSeriesRule(code: "m69", baseName: "Xiaomi Smart Band 8 Active", family: .band),
    WearableSeriesRule(code: "n66", baseName: "Xiaomi Smart Band 9", family: .band),
    WearableSeriesRule(code: "n67", baseName: "Xiaomi Smart Band 9 Pro", family: .band),
    WearableSeriesRule(code: "n69", baseName: "Xiaomi Smart Band 9 Active", family: .band),
    WearableSeriesRule(code: "o66", baseName: "Xiaomi Smart Band 10", family: .band),
    WearableSeriesRule(code: "p67", baseName: "Xiaomi Smart Band 10 Pro", family: .band),
    WearableSeriesRule(code: "q66", baseName: "Xiaomi Smart Band 11", family: .band),

    WearableSeriesRule(code: "m65", baseName: "Redmi Watch 3", family: .redmiWatch),
    WearableSeriesRule(code: "n65", baseName: "Redmi Watch 4", family: .redmiWatch),
    WearableSeriesRule(code: "o65", baseName: "Redmi Watch 5", family: .redmiWatch),
    WearableSeriesRule(code: "p65", baseName: "Redmi Watch 6", family: .redmiWatch),

    WearableSeriesRule(code: "l61", baseName: "Xiaomi Watch S1 Pro", family: .watch),
    WearableSeriesRule(code: "m61", baseName: "Xiaomi Watch 2 Pro", family: .watch),
    WearableSeriesRule(code: "n62", baseName: "Xiaomi Watch S3", family: .watch),
    WearableSeriesRule(code: "o62", baseName: "Xiaomi Watch S4", family: .watch),
    WearableSeriesRule(code: "o63", baseName: "Xiaomi Watch S4 41mm", family: .watch),
    WearableSeriesRule(code: "o61", baseName: "Xiaomi Watch 5", family: .watch),
    WearableSeriesRule(code: "p62", baseName: "Xiaomi Watch S5", family: .watch),
    WearableSeriesRule(code: "q63", baseName: "Xiaomi Watch S5", family: .watch),
]

private let nfcSuffixes: Set<String> = ["n", "nfc", "gln", "cnn", "gcn", "inn"]
private let ceramicSuffixes: Set<String> = ["tc", "glt", "cnt", "gltc"]
private let fullMetalSuffixes: Set<String> = ["u", "glu"]
private let esimSuffixes: Set<String> = ["lte", "esim", "car", "cg", "m", "glm", "gllte", "cnlte"]

private func formatSeriesVariant(_ rule: WearableSeriesRule, suffix: String, ltePrefixed: Bool) -> String {
    if ltePrefixed { return "\(rule.baseName) eSIM" }
    if nfcSuffixes.contains(suffix) { return "\(rule.baseName) NFC" }
    if ceramicSuffixes.contains(suffix) { return "\(rule.baseName) Ceramic" }
    if rule.family == .band, fullMetalSuffixes.contains(suffix) {
        return "\(rule.baseName) Full Metal"
    }
    if rule.family != .band, esimSuffixes.contains(suffix) {
        return "\(rule.baseName) eSIM"
    }
    return rule.baseName
}

/// 把规范化后的型号代码解析为官方产品名；未收录的新机型回退为型号代码本身。
public func resolveWearableModelName(_ rawModel: String?) -> String? {
    guard let cleaned = sanitizeDeviceModel(rawModel) else { return nil }
    if let exact = xiaomiWearableModels[cleaned] { return exact }

    let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
    if parts.count != 3 { return cleaned }
    let vendor = String(parts[0])
    let category = String(parts[1])
    let rawSlug = String(parts[2])

    if vendor == "hmpace", category == "watch" {
        if rawSlug.hasPrefix("v7") {
            let suffix = String(rawSlug.dropFirst(2))
            return nfcSuffixes.contains(suffix) ? "Xiaomi Smart Band 7 NFC" : "Xiaomi Smart Band 7"
        }
        if rawSlug.hasPrefix("v6") {
            let suffix = String(rawSlug.dropFirst(2))
            return nfcSuffixes.contains(suffix) ? "Mi Smart Band 6 NFC" : "Mi Smart Band 6"
        }
        return cleaned
    }

    if category != "watch" || !knownWatchVendors.contains(vendor) {
        return cleaned
    }

    let ltePrefixed = rawSlug.hasPrefix("lte") && rawSlug.count >= 6
    let slug = ltePrefixed ? String(rawSlug.dropFirst(3)) : rawSlug

    for rule in wearableSeriesRules {
        guard slug.hasPrefix(rule.code) else { continue }
        let suffix = String(slug.dropFirst(rule.code.count))
        return formatSeriesVariant(rule, suffix: suffix, ltePrefixed: ltePrefixed)
    }

    return cleaned
}
