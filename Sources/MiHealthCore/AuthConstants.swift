import Foundation

/// 与原项目 `miclient/auth/constants.ts` 对应。
public enum AuthConstants {
    public static let defaultSid = "miothealth"
    public static let defaultStsCallback = "https://sts-hlth.io.mi.com/healthapp/sts"
    public static let accountDomain = "https://account.xiaomi.com"
    public static let defaultPassportUserAgent =
        "APP/com.xiaomi.miwatch.pro APPV/3.49.1 iosPassportSDK/4.2.64 iOS/18.7.8 "
        + "MK/aVBob25lMTQsMw== DEVT/aVBob25l DEVS/aU9T BRA/QXBwbGU= L/en_US miHSTS"

    private static let xiaomiJsonPrefix = "&&&START&&&"

    /// 去掉小米 Passport 响应体前的 `&&&START&&&` 前缀。
    public static func stripXiaomiJsonPrefix(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(xiaomiJsonPrefix) else { return trimmed }
        return String(trimmed.dropFirst(xiaomiJsonPrefix.count))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从**原始响应文本**提取 nonce，保留 64 位整数精度（`JSON.parse` 会丢精度）。
    public static func extractRawNonce(_ rawJsonText: String) -> String {
        // 与原版 `/"nonce"\s*:\s*"?(-?\d+)"?/` 等价；数字直接取原始文本，避免 64 位精度丢失。
        guard let regex = try? NSRegularExpression(pattern: "\"nonce\"\\s*:\\s*\"?(-?\\d+)\"?") else {
            return ""
        }
        let text = rawJsonText as NSString
        let range = NSRange(location: 0, length: text.length)
        guard let match = regex.firstMatch(in: rawJsonText, options: [], range: range),
              match.numberOfRanges > 1 else {
            return ""
        }
        return text.substring(with: match.range(at: 1))
    }

    /// 把相对路径补成 `account.xiaomi.com` 绝对地址。
    public static func absAccountUrl(_ url: String) -> String {
        if url.hasPrefix("http://") || url.hasPrefix("https://") { return url }
        return accountDomain + (url.hasPrefix("/") ? "" : "/") + url
    }

    public static func normalizeCookieDomain(_ domain: String) -> String {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return d.hasPrefix(".") ? String(d.dropFirst()) : d
    }

    public static func isValidTokenValue(_ value: String?) -> Bool {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.uppercased() != "EXPIRED"
    }

    public static func parsePassportJson(_ res: MiHttpResponse, _ context: String) throws -> MiJSON {
        let raw = stripXiaomiJsonPrefix(res.text)
        if let parsed = MiJSON.parse(raw), case .object = parsed {
            return parsed
        }
        let preview = String(raw.prefix(120))
        throw AuthError.message(
            "Xiaomi Passport returned unexpected response for \(context) (HTTP \(res.status)): \(preview)"
        )
    }
}

/// 登录流程的普通错误（对应原版 `new Error(msg)`）。
public enum AuthError: Error, CustomStringConvertible, Equatable {
    case message(String)

    public var description: String {
        switch self {
        case .message(let msg): return msg
        }
    }

    public var message: String {
        switch self {
        case .message(let msg): return msg
        }
    }
}
