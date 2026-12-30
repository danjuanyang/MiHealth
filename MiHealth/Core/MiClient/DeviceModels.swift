import Foundation

// MARK: - 设备型号清洗与解析（移植自参考 `deviceModels.ts`）

/// 公开可穿戴型号代码（如 `miwear.watch.q66gln`）的校验正则。
private let publicWearableModelPattern =
    "^[a-z][a-z0-9_-]{1,20}\\.[a-z][a-z0-9_-]{1,20}\\.[a-z0-9_-]{1,32}$"

/// 校验并归一化公开的小米可穿戴型号代码（如 `miwear.watch.q66gln`）。
/// 拒绝虚拟 Mi Fitness 手机/应用/手动来源以及任何数字 DID、MAC、SN 或自由别名。
func sanitizeDeviceModel(_ raw: Any?) -> String? {
    guard let str = raw as? String else { return nil }
    let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if cleaned.isEmpty || cleaned.count > 48 { return nil }
    if cleaned.hasPrefix("mihlth.xiaomi.fitness.")
        || cleaned.hasPrefix("hlth.gen_")
        || cleaned.hasSuffix(".phone")
        || cleaned.hasSuffix(".app")
        || cleaned.hasSuffix(".manually") {
        return nil
    }
    guard cleaned.range(of: publicWearableModelPattern, options: .regularExpression) != nil else {
        return nil
    }
    return cleaned
}

/// 从 `/app/v1/source/get_source_list` 条目中挑选主可穿戴型号。
/// 仅检查公开的 `model`、`status` 与时间戳——忽略 `detail`、SN、MAC、DID 与别名。
func parsePrimaryWearableModel(_ sources: [[String: Any]]) -> String? {
    var bestModel: String? = nil
    var bestActive = false
    var bestUpdatedAt = -Double.greatestFiniteMagnitude
    for item in sources {
        guard let model = sanitizeDeviceModel(item["model"]) else { continue }
        let active = (deviceModelNumber(item["status"]) ?? Double.nan) == 1
        let a = deviceModelNumber(item["update_time"]) ?? 0
        let b = deviceModelNumber(item["create_time"]) ?? 0
        // 参考 JS: Math.max(Number(update_time ?? 0) || 0, Number(create_time ?? 0) || 0)
        // `|| 0` 会把 0 / NaN 转为 0；保留负值（与 JS Math.max 行为一致）。
        let updatedAt = max(a.isNaN ? 0 : a, b.isNaN ? 0 : b)
        if bestModel == nil
            || (active && !bestActive)
            || (active == bestActive && updatedAt > bestUpdatedAt) {
            bestModel = model
            bestActive = active
            bestUpdatedAt = updatedAt
        }
    }
    return bestModel
}

/// 近似 JS `Number(x)` 的数值转换（`undefined`/`null` → nil，空串 → 0）。
private func deviceModelNumber(_ raw: Any?) -> Double? {
    guard let raw = raw, !(raw is NSNull) else { return nil }
    if let n = raw as? NSNumber { return n.doubleValue }
    if let s = raw as? String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return 0 }
        return Double(t)
    }
    return nil
}

/// 已核验的小米 / Redmi MIoT 可穿戴型号代码到营销名称的映射（从参考 `deviceModels.ts` 逐条照抄）。
/// 未知的未来型号回退为清洗后的原始型号 slug（绝不泄漏序列号、MAC、DID 或用户别名）。
let XIAOMI_WEARABLE_MODELS: [String: String] = [
    "hmpace.watch.v6": "Mi Smart Band 6",
    "hmpace.watch.v6nfc": "Mi Smart Band 6 NFC",
    "hmpace.watch.v7": "Xiaomi Smart Band 7",
    "hmpace.watch.v7nfc": "Xiaomi Smart Band 7 NFC",
    "miwear.watch.l66": "Xiaomi Smart Band 7",
    "miwear.watch.l67": "Xiaomi Smart Band 7 Pro",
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
    "miwear.watch.q66cn": "Xiaomi Smart Band 11",
    "miwear.watch.q66gl": "Xiaomi Smart Band 11",
    "miwear.watch.q66ys": "Xiaomi Smart Band 11",
    "miwear.watch.q66nfc": "Xiaomi Smart Band 11 NFC",
    "miwear.watch.q66gln": "Xiaomi Smart Band 11 NFC",
    "miwear.watch.q66tc": "Xiaomi Smart Band 11 Ceramic",
    "miwear.watch.q66u": "Xiaomi Smart Band 11 Full Metal",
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
    "mijia.watch.o65m": "Redmi Watch 5 eSIM",
    "miwear.watch.p65": "Redmi Watch 6",
    "miwear.watch.p65cn": "Redmi Watch 6",
    "miwear.watch.p65gl": "Redmi Watch 6",
    "miwear.watch.p65n": "Redmi Watch 6 NFC",
    "miwear.watch.p65nfc": "Redmi Watch 6 NFC",
    "miwear.watch.p65gln": "Redmi Watch 6 NFC",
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

private enum WearableFamily: Equatable {
    case band
    case redmiWatch
    case watch
}

private struct WearableSeriesRule {
    /// `<vendor>.watch.` 之后的系列根代号（更具体的前缀必须排在前面）。
    var code: String
    var baseName: String
    var family: WearableFamily
}

private let knownWatchVendors: Set<String> = ["miwear", "mijia", "lchz"]

/// 跨 `miwear.watch.*`、`mijia.watch.*`、`lchz.watch.*` 的通用系列前缀规则，
/// 使地区/版本后缀（cn/gl/gln/nfc/tc/glt/lte/m/in/w 等）自动解析。
/// 注意：更具体的子系列（n65a、n65b、m65a、m65sa、n62s）必须排在 3 字符父代号之前。
private let wearableSeriesRules: [WearableSeriesRule] = [
    // 4-5 字符的具体子系列覆盖，需排在 3 字符系列根之前
    WearableSeriesRule(code: "m65sa", baseName: "Redmi Watch 3 Active", family: .redmiWatch),
    WearableSeriesRule(code: "m65a", baseName: "Redmi Watch 3 Active", family: .redmiWatch),
    WearableSeriesRule(code: "n65a", baseName: "Redmi Watch 5 Active", family: .redmiWatch),
    WearableSeriesRule(code: "n65b", baseName: "Redmi Watch 5 Lite", family: .redmiWatch),
    WearableSeriesRule(code: "n62s", baseName: "Xiaomi Watch S4 Sport", family: .watch),

    // Xiaomi Smart Band 系列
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

    // Redmi Watch 系列
    WearableSeriesRule(code: "m65", baseName: "Redmi Watch 3", family: .redmiWatch),
    WearableSeriesRule(code: "n65", baseName: "Redmi Watch 4", family: .redmiWatch),
    WearableSeriesRule(code: "o65", baseName: "Redmi Watch 5", family: .redmiWatch),
    WearableSeriesRule(code: "p65", baseName: "Redmi Watch 6", family: .redmiWatch),

    // Xiaomi Watch 系列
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
    if rule.family == .band && fullMetalSuffixes.contains(suffix) {
        return "\(rule.baseName) Full Metal"
    }
    if rule.family != .band && esimSuffixes.contains(suffix) {
        return "\(rule.baseName) eSIM"
    }
    return rule.baseName
}

/// 将清洗后的小米可穿戴型号 slug 解析为官方营销名称
/// （如 `miwear.watch.q66gln` → `Xiaomi Smart Band 11 NFC`，`miwear.watch.p65gln` → `Redmi Watch 6 NFC`）。
/// 未收录的未来可穿戴型号回退为清洗后的 slug；输入非法/虚拟/PII 类时返回 `nil`。
func resolveWearableModelName(_ rawModel: String?) -> String? {
    guard let cleaned = sanitizeDeviceModel(rawModel) else { return nil }

    if let exact = XIAOMI_WEARABLE_MODELS[cleaned] { return exact }

    let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false).map { String($0) }
    if parts.count != 3 { return cleaned }
    let vendor = parts[0]
    let category = parts[1]
    let rawSlug = parts[2]

    if vendor == "hmpace" && category == "watch" {
        if rawSlug.hasPrefix("v7") {
            let rest = String(rawSlug.dropFirst(2))
            return nfcSuffixes.contains(rest) ? "Xiaomi Smart Band 7 NFC" : "Xiaomi Smart Band 7"
        }
        if rawSlug.hasPrefix("v6") {
            let rest = String(rawSlug.dropFirst(2))
            return nfcSuffixes.contains(rest) ? "Mi Smart Band 6 NFC" : "Mi Smart Band 6"
        }
        return cleaned
    }

    if category != "watch" || !knownWatchVendors.contains(vendor) {
        return cleaned
    }

    let ltePrefixed = rawSlug.hasPrefix("lte") && rawSlug.count >= 6
    let slug = ltePrefixed ? String(rawSlug.dropFirst(3)) : rawSlug

    for rule in wearableSeriesRules {
        if !slug.hasPrefix(rule.code) { continue }
        let suffix = String(slug.dropFirst(rule.code.count))
        return formatSeriesVariant(rule, suffix: suffix, ltePrefixed: ltePrefixed)
    }

    return cleaned
}
