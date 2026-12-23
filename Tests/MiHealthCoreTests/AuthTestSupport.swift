import XCTest
@testable import MiHealthCore

/// 登录流程一致性测试的公共支撑：黄金向量加载、id/时间戳归一化、脚本化 HTTP 传输。
enum AuthTestSupport {
    static func loadAuthVectors() throws -> MiJSON {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../Golden/auth_vectors.json")
            .standardizedFileURL
        let data = try Data(contentsOf: url)
        guard let json = MiJSON.parse(String(decoding: data, as: UTF8.self)) else {
            throw AuthError.message("cannot parse auth_vectors.json")
        }
        return json
    }

    /// 把随机设备号与时间戳参数替换成稳定占位符，使两条实现可比。
    ///
    /// 占位符按「首次出现顺序」编号，因此必须对期望值与实际值使用相同的遍历顺序；
    /// 这里统一先序列化再归一化，键序由 `MiJSON` 的字典序保证。
    static func normalize(_ text: String) -> String {
        var ids: [String: String] = [:]
        var out = text
        out = replaceRegex(in: out, pattern: "_dc=\\d+", template: "_dc=<ts>")
        out = replaceIds(in: out, ids: &ids)
        return out
    }

    private static func replaceRegex(in text: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func replaceIds(in text: String, ids: inout [String: String]) -> String {
        guard let regex = try? NSRegularExpression(pattern: "wb_[0-9a-f]{24}") else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = 0
        for match in matches {
            let raw = nsText.substring(with: match.range)
            if ids[raw] == nil { ids[raw] = "<id\(ids.count + 1)>" }
            result += nsText.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += ids[raw] ?? raw
            cursor = match.range.location + match.range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    static func jsonText(_ value: MiJSON) -> String {
        normalize(value.jsonString())
    }
}

// MARK: - 脚本化传输

struct ScriptedRoute {
    struct Response {
        var status: Int
        var ok: Bool
        var headers: [String: String]
        var setCookies: [String]
        var text: String
        var bytesBase64: String?
    }

    var match: String
    var method: String?
    var responses: [Response]

    static func decode(_ json: MiJSON) throws -> ScriptedRoute {
        guard let match = json["match"]?.stringValue else {
            throw AuthError.message("route missing match")
        }
        let method = json["method"]?.stringValue
        guard let rawResponses = json["responses"]?.arrayValue else {
            throw AuthError.message("route missing responses")
        }
        let responses = rawResponses.map { raw -> Response in
            var headers: [String: String] = [:]
            if case .object(let pairs)? = raw["headers"] {
                for (key, value) in pairs {
                    headers[key.lowercased()] = value.jsString()
                }
            }
            let setCookies = raw["setCookies"]?.arrayValue?.map { $0.jsString() } ?? []
            return Response(
                status: raw["status"]?.intValue ?? 200,
                ok: raw["ok"]?.boolValue ?? false,
                headers: headers,
                setCookies: setCookies,
                text: raw["text"]?.stringValue ?? "",
                bytesBase64: raw["bytesBase64"]?.stringValue
            )
        }
        return ScriptedRoute(match: match, method: method, responses: responses)
    }
}

/// 按路由表回放请求并记录请求序列；未命中任何路由时抛错，避免测试静默通过。
final class ScriptedTransport: MiHttpTransport, @unchecked Sendable {
    private static let recordedHeaders: Set<String> = [
        "cookie", "referer", "content-type", "x-requested-with", "user-agent",
    ]

    private let lock = NSLock()
    private let routes: [ScriptedRoute]
    private var counters: [Int]
    private var recorded: [MiJSON] = []

    init(routes: [ScriptedRoute]) {
        self.routes = routes
        self.counters = Array(repeating: 0, count: routes.count)
    }

    func requests() -> [MiJSON] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        guard let (callIndex, route) = recordAndMatch(req) else {
            throw AuthError.message("unmatched request: \(req.method) \(req.url)")
        }

        let raw = route.responses[min(callIndex, route.responses.count - 1)]
        var bytes: [UInt8]?
        if let base64 = raw.bytesBase64 {
            bytes = try? XiaomiCrypto.bytes(fromBase64: base64)
        }
        return MiHttpResponse(
            status: raw.status,
            ok: raw.ok,
            headers: raw.headers,
            setCookies: raw.setCookies,
            text: raw.text,
            bytes: bytes
        )
    }

    /// 临界区必须是同步方法：Swift 6 把 `NSLock.lock()/unlock()` 标为 `noasync`，
    /// 不能在 `async` 函数体里直接调用，所以记录请求 + 匹配路由整体收进这里。
    private func recordAndMatch(_ req: MiHttpRequest) -> (Int, ScriptedRoute)? {
        lock.lock()
        defer { lock.unlock() }

        var headerPairs: [(String, MiJSON)] = []
        for (key, value) in req.headers {
            let lower = key.lowercased()
            if Self.recordedHeaders.contains(lower) { headerPairs.append((lower, .string(value))) }
        }
        headerPairs.sort { $0.0 < $1.0 }

        recorded.append(
            MiJSON.object([
                "method": .string(req.method),
                "url": .string(req.url),
                "headers": .object(headerPairs),
                "body": req.body.map { MiJSON.string($0) } ?? .null,
            ])
        )

        for (index, route) in routes.enumerated() {
            guard req.url.contains(route.match) else { continue }
            if let method = route.method, method != req.method { continue }
            let callIndex = counters[index]
            counters[index] += 1
            return (callIndex, route)
        }
        return nil
    }
}
