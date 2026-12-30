import Foundation

/// 便携 HTTP 传输抽象，对应参考 `miclient/http.ts`。
struct MiHttpRequest {
    var url: String
    var method: String = "GET"
    var headers: [String: String] = [:]
    var body: String? = nil
    var redirect: RedirectPolicy = .follow
    var responseType: ResponseType = .text
    var timeoutMs: Int = 30_000

    enum RedirectPolicy: Equatable { case manual, follow }
    enum ResponseType: Equatable { case text, bytes }
}

struct MiHttpResponse {
    var status: Int
    var ok: Bool
    /// 小写键的单值 header 映射（如 `location`、`passtoken`、`ick`）。
    var headers: [String: String] = [:]
    /// 已按 RFC-6265 安全拆分的独立 Set-Cookie 行。
    var setCookies: [String] = []
    var text: String = ""
    var bytes: Data? = nil
}

protocol MiHttpTransport {
    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse
}

/// 拆分合并的逗号分隔 `Set-Cookie` 头，保留 `Expires=Day, DD Mon YYYY HH:MM:SS GMT` 中的逗号。
/// 移植自参考 `http.ts` 的 RFC-6265 拆分状态机。
func splitSetCookieHeaders(_ raw: String?) -> [String] {
    guard let raw = raw, !raw.isEmpty else { return [] }
    let chars = Array(raw)
    let n = chars.count
    var out: [String] = []
    var pos = 0
    var start = 0
    var lastComma = 0
    var nextStart = 0
    var cookiesSeparatorFound = false

    func skipWhitespace() -> Bool {
        while pos < n && chars[pos].isWhitespace {
            pos += 1
        }
        return pos < n
    }
    func notSpecialChar() -> Bool {
        let ch = chars[pos]
        return ch != "=" && ch != ";" && ch != ","
    }

    while pos < n {
        start = pos
        cookiesSeparatorFound = false

        while skipWhitespace() {
            let ch = chars[pos]
            if ch == "," {
                lastComma = pos
                pos += 1
                _ = skipWhitespace()
                nextStart = pos

                while pos < n && notSpecialChar() {
                    pos += 1
                }

                if pos < n && chars[pos] == "=" {
                    cookiesSeparatorFound = true
                    pos = nextStart
                    let part = String(chars[start..<lastComma])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !part.isEmpty { out.append(part) }
                    start = pos
                } else {
                    pos = lastComma + 1
                }
            } else {
                pos += 1
            }
        }

        if !cookiesSeparatorFound || pos >= n {
            let tail = String(chars[start..<n]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { out.append(tail) }
        }
    }

    return out
}

/// 单跳重定向决策结果。
struct MiRedirectDecision: Equatable {
    var follow: Bool
    var nextURL: String
    var method: String
    var headers: [String: String]
    var body: String?
}

/// URLSession 默认传输层。
///
/// 使用 ephemeral 配置且禁用系统 Cookie 处理/Cache，Cookie 由上层 `SimpleCookieJar` 管理。
/// 何时允许访问哪些 host（HTTPS + Xiaomi/Mi 白名单）由调用方负责；传输层本身不限制，
/// 便于单元测试注入任意 URL。`follow` 模式下逐跳手动跟随重定向，以便校验跳转目标并跨 host
/// 移除 Cookie/Authorization；`manual` 模式保留 3xx 响应与 `Location`。
final class URLSessionHttpTransport: MiHttpTransport {
    /// 单次请求最多跟随的重定向跳数。
    static let maxRedirectHops = 10

    private let session: URLSession
    private let redirectBlocker = RedirectBlocker()

    init(configuration: URLSessionConfiguration? = nil) {
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // 小米登录优先直连：系统代理/VPN 可能被小米风控识别为异地登录（如 20024）。
        config.connectionProxyDictionary = [:]
        self.session = URLSession(configuration: config)
    }

    /// 纯函数：根据当前响应与状态决定是否跟随下一跳，以及下一跳的 URL/方法/请求头/body。
    /// - 目标必须是允许的 Xiaomi/Mi HTTPS host，否则停止跟随并保留 3xx 响应。
    /// - 跨 host 时移除 `Cookie` 与 `Authorization`。
    /// - 303 以及 301/302 POST 转 GET 并丢弃 body 与 `Content-Type`。
    static func decideRedirect(
        status: Int,
        location: String?,
        currentURL: URL,
        method: String,
        headers: [String: String],
        body: String?,
        hop: Int,
        maxHops: Int
    ) -> MiRedirectDecision {
        let stop = MiRedirectDecision(follow: false, nextURL: currentURL.absoluteString,
                                      method: method, headers: headers, body: body)
        guard let location = location, !location.isEmpty,
              (300..<400).contains(status), hop < maxHops,
              let nextURL = URL(string: location, relativeTo: currentURL)?.absoluteURL else {
            return stop
        }
        let nextStr = nextURL.absoluteString
        guard isAllowedXiaomiHost(nextStr) else { return stop }

        var nextHeaders = headers
        var nextMethod = method
        var nextBody = body
        let sameHost = (nextURL.host ?? "").lowercased() == (currentURL.host ?? "").lowercased()
        if !sameHost {
            nextHeaders = nextHeaders.filter { key, _ in
                let k = key.lowercased()
                return k != "cookie" && k != "authorization"
            }
        }
        if status == 303
            || ((status == 301 || status == 302) && method.uppercased() == "POST") {
            nextMethod = "GET"
            nextBody = nil
            nextHeaders = nextHeaders.filter { $0.key.lowercased() != "content-type" }
        }
        return MiRedirectDecision(follow: true, nextURL: nextStr, method: nextMethod,
                                  headers: nextHeaders, body: nextBody)
    }

    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        guard let url = URL(string: req.url) else {
            throw NSError(domain: NSURLErrorDomain, code: NSURLErrorBadURL,
                          userInfo: [NSLocalizedDescriptionKey: "[network] Invalid request URL: \(req.url)"])
        }

        var currentURL = url
        var currentMethod = req.method
        var currentHeaders = req.headers
        var currentBody = req.body
        let maxHops = req.redirect == .manual ? 0 : URLSessionHttpTransport.maxRedirectHops

        var hop = 0
        while true {
            let (data, http) = try await performOnce(
                url: currentURL, method: currentMethod, headers: currentHeaders,
                body: currentBody, req: req
            )

            let location = http.value(forHTTPHeaderField: "Location")
            let decision = URLSessionHttpTransport.decideRedirect(
                status: http.statusCode, location: location, currentURL: currentURL,
                method: currentMethod, headers: currentHeaders, body: currentBody,
                hop: hop, maxHops: maxHops
            )
            if decision.follow, let nextURL = URL(string: decision.nextURL) {
                currentURL = nextURL
                currentMethod = decision.method
                currentHeaders = decision.headers
                currentBody = decision.body
                hop += 1
                continue
            }
            return Self.buildResponse(status: http.statusCode, http: http, data: data, req: req)
        }
    }

    private func performOnce(
        url: URL, method: String, headers: [String: String], body: String?, req: MiHttpRequest
    ) async throws -> (Data, HTTPURLResponse) {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.timeoutInterval = Foundation.TimeInterval(req.timeoutMs) / 1000.0
        urlRequest.httpShouldHandleCookies = false
        for (k, v) in headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }
        if let body = body {
            urlRequest.httpBody = Data(body.utf8)
        }
        do {
            let (data, response) = try await session.data(for: urlRequest, delegate: redirectBlocker)
            guard let http = response as? HTTPURLResponse else {
                throw NSError(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse,
                              userInfo: [NSLocalizedDescriptionKey: "[network] Non-HTTP response"])
            }
            return (data, http)
        } catch {
            let nsError = error as NSError
            if let desc = nsError.userInfo[NSLocalizedDescriptionKey] as? String, desc.hasPrefix("[") {
                throw nsError
            }
            throw Self.mapNetworkError(nsError)
        }
    }

    private static func mapNetworkError(_ error: NSError) -> NSError {
        let isTimeout = error.domain == NSURLErrorDomain && error.code == NSURLErrorTimedOut
        let prefix = isTimeout ? "[timeout]" : "[network]"
        let desc = error.localizedDescription
        return NSError(domain: NSURLErrorDomain, code: error.code,
                       userInfo: [NSLocalizedDescriptionKey: "\(prefix) \(desc)"])
    }

    private static func buildResponse(
        status: Int, http: HTTPURLResponse, data: Data, req: MiHttpRequest
    ) -> MiHttpResponse {
        var headers: [String: String] = [:]
        var setCookies: [String] = []
        for (rawKey, rawValue) in http.allHeaderFields {
            let key = String(describing: rawKey).lowercased()
            let value = String(describing: rawValue)
            if key == "set-cookie" {
                setCookies.append(contentsOf: splitSetCookieHeaders(value))
            } else {
                headers[key] = value
            }
        }
        // 某些平台会把多行 Set-Cookie 合并为一行；再以 value(forHTTPHeaderField:) 兜底拆分一次。
        if setCookies.isEmpty, let combined = http.value(forHTTPHeaderField: "Set-Cookie") {
            setCookies = splitSetCookieHeaders(combined)
        }

        let ok = (200..<300).contains(status)
        if req.responseType == .bytes {
            return MiHttpResponse(status: status, ok: ok, headers: headers, setCookies: setCookies,
                                  text: "", bytes: data)
        }
        return MiHttpResponse(status: status, ok: ok, headers: headers, setCookies: setCookies,
                              text: String(decoding: data, as: UTF8.self), bytes: nil)
    }
}

/// 以 `completionHandler(nil)` 阻止 URLSession 自动跟随重定向，使上层可以逐跳处理并保留 3xx 响应。
final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
