import Foundation

// MARK: - MiHttpTransport contract (mirrors packages/core/src/miclient/http.ts)

struct MiHttpRequest {
    let url: String
    var method: String = "GET"
    var headers: [String: String] = [:]
    var body: String?
    var redirect: String = "follow"
    var responseType: String = "text"
    var timeoutMs: Double = 30_000
}

struct MiHttpResponse {
    let status: Int
    let ok: Bool
    /// Lowercased single-value header map (exact `MiHttpResponse.headers` contract).
    let headers: [String: String]
    /// Individually split Set-Cookie lines (RFC-6265), passed to SimpleCookieJar.ingestSetCookies.
    let setCookies: [String]
    let text: String
    let bytes: [UInt8]?
}

enum MiHttpError: LocalizedError {
    case blockedURL(String)
    case blockedRedirect
    case oversized
    case timeout
    case network(String)

    var errorDescription: String? {
        switch self {
        case .blockedURL: return "Blocked URL: MiHttp only allows HTTPS requests to Xiaomi/Mi domains."
        case .blockedRedirect: return "Blocked redirect: MiHttp only allows HTTPS redirects to Xiaomi/Mi domains."
        case .oversized: return "MiHttp response exceeded maximum size limit."
        case .timeout: return "MiHttp request failed: [timeout] Request exceeded total timeout limit."
        case .network(let msg): return "MiHttp request failed: [network] \(msg)"
        }
    }
}

private let kMaxMiHttpResponseBytes = 16 * 1024 * 1024

/// Lightweight network diagnostics ring buffer (shown in Settings → 同步诊断).
/// Records every transport outcome with a short body snippet so auth failures like
/// "Mi rejected session (HTTP 401)" can be diagnosed from the device itself.
enum MiNetLog {
    static let maxEntries = 80
    private static let lock = NSLock()
    private static var entries: [String] = []

    static func record(_ line: String) {
        NSLog("[MiNet] %@", line)
        lock.lock()
        entries.append(line)
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
        lock.unlock()
    }

    static func snapshot() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    static func clear() {
        lock.lock(); entries.removeAll(); lock.unlock()
    }

    static func snippet(_ text: String, _ limit: Int = 240) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= limit { return trimmed }
        return String(trimmed.prefix(limit)) + "…"
    }
}

private func isAllowedXiaomiURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty else {
        return false
    }
    return host == "xiaomi.com" || host.hasSuffix(".xiaomi.com")
        || host == "mi.com" || host.hasSuffix(".mi.com")
}

/// Faithful Swift port of `splitSetCookieHeaders` in miclient/http.ts.
/// Preserves commas inside `Expires=Day, DD Mon YYYY HH:MM:SS GMT`.
func splitSetCookieHeaders(_ raw: String) -> [String] {
    var out: [String] = []
    let chars = Array(raw)
    var pos = 0
    var lastComma = 0
    var nextStart = 0

    func skipWhitespace() -> Bool {
        while pos < chars.count && (chars[pos] == " " || chars[pos] == "\t") { pos += 1 }
        return pos < chars.count
    }
    func isNotSpecial(_ c: Character) -> Bool {
        return c != "=" && c != ";" && c != ","
    }

    while pos < chars.count {
        let start = pos
        var cookiesSeparatorFound = false
        while skipWhitespace() {
            if chars[pos] == "," {
                lastComma = pos
                pos += 1
                _ = skipWhitespace()
                nextStart = pos
                while pos < chars.count && isNotSpecial(chars[pos]) { pos += 1 }
                if pos < chars.count && chars[pos] == "=" {
                    cookiesSeparatorFound = true
                    pos = nextStart
                    let part = String(chars[start..<lastComma]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !part.isEmpty { out.append(part) }
                } else {
                    pos = lastComma + 1
                }
            } else {
                pos += 1
            }
        }
        if !cookiesSeparatorFound || pos >= chars.count {
            let tail = String(chars[start..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { out.append(tail) }
        }
    }
    return out
}

private final class MiTaskState {
    let disableRedirects: Bool
    let responseType: String
    let label: String
    let hasCookie: Bool
    var response: HTTPURLResponse?
    var data = Data()
    var blockedRedirect = false
    var oversized = false
    var continuation: CheckedContinuation<MiHttpResponse, Error>?

    init(disableRedirects: Bool, responseType: String, label: String, hasCookie: Bool) {
        self.disableRedirects = disableRedirects
        self.responseType = responseType
        self.label = label
        self.hasCookie = hasCookie
    }
}

private final class MiSessionDelegate: NSObject, URLSessionDataDelegate {
    private let lock = NSLock()
    private var states: [Int: MiTaskState] = [:]

    func register(task: URLSessionDataTask, state: MiTaskState) {
        lock.lock(); states[task.taskIdentifier] = state; lock.unlock()
    }

    func state(for task: URLSessionTask) -> MiTaskState? {
        lock.lock(); defer { lock.unlock() }; return states[task.taskIdentifier]
    }

    func takeState(for task: URLSessionTask) -> MiTaskState? {
        lock.lock(); defer { lock.unlock() }; return states.removeValue(forKey: task.taskIdentifier)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let state = state(for: task) else { completionHandler(nil); return }
        if state.disableRedirects {
            completionHandler(nil)
            return
        }
        guard let nextURL = request.url, isAllowedXiaomiURL(nextURL) else {
            state.blockedRedirect = true
            completionHandler(nil)
            return
        }
        var sanitized = request
        let currentHost = (response.url ?? task.originalRequest?.url)?.host?.lowercased()
        if currentHost != nextURL.host?.lowercased() {
            sanitized.setValue(nil, forHTTPHeaderField: "Cookie")
            sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(sanitized)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        if http.expectedContentLength > Int64(kMaxMiHttpResponseBytes) {
            state(for: dataTask)?.oversized = true
            completionHandler(.cancel)
            return
        }
        state(for: dataTask)?.response = http
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = state(for: dataTask) else { return }
        lock.lock()
        if state.data.count + data.count > kMaxMiHttpResponseBytes {
            state.oversized = true
            state.data.removeAll(keepingCapacity: false)
            lock.unlock()
            dataTask.cancel()
        } else {
            state.data.append(data)
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = takeState(for: task) else { return }
        defer { state.continuation = nil }
        if state.blockedRedirect {
            MiNetLog.record("\(state.label) -> BLOCKED-REDIRECT")
            state.continuation?.resume(throwing: MiHttpError.blockedRedirect)
            return
        }
        if state.oversized {
            MiNetLog.record("\(state.label) -> OVERSIZED")
            state.continuation?.resume(throwing: MiHttpError.oversized)
            return
        }
        if let error = error {
            let ns = error as NSError
            let err: MiHttpError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut {
                err = .timeout
            } else {
                err = .network(error.localizedDescription)
            }
            MiNetLog.record("\(state.label) -> ERROR \(err.localizedDescription)")
            state.continuation?.resume(throwing: err)
            return
        }
        guard let http = state.response ?? (task.response as? HTTPURLResponse) else {
            MiNetLog.record("\(state.label) -> NON-HTTP")
            state.continuation?.resume(throwing: MiHttpError.network("non-HTTP response"))
            return
        }
        var headers: [String: String] = [:]
        var setCookies: [String] = []
        for (rawKey, rawVal) in http.allHeaderFields {
            let key = String(describing: rawKey).lowercased()
            let value = String(describing: rawVal)
            headers[key] = value
            if key == "set-cookie", !value.isEmpty {
                setCookies.append(contentsOf: splitSetCookieHeaders(value))
            }
        }
        let text = String(decoding: state.data, as: UTF8.self)
        if http.statusCode >= 300 || http.statusCode < 200 {
            let cookieMark = state.hasCookie ? "cookie=yes" : "cookie=NO"
            MiNetLog.record("\(state.label) -> \(http.statusCode) \(cookieMark) body=\(MiNetLog.snippet(text))")
        }
        // Captcha image fetches (passport.ts:112, otp.ts:307) require raw bytes.
        let bytes: [UInt8]? = state.responseType.lowercased() == "bytes" ? [UInt8](state.data) : nil
        state.continuation?.resume(returning: MiHttpResponse(
            status: http.statusCode,
            ok: (200..<300).contains(http.statusCode),
            headers: headers,
            setCookies: setCookies,
            text: text,
            bytes: bytes
        ))
    }
}

/// Native URLSession transport implementing the exact `MiHttpTransport` contract.
/// Adapted from miband-pulse `packages/mobile/ios/App/App/MiHttpPlugin.swift` (Capacitor removed).
final class MiHttpTransport {
    private let blockingDelegate = MiSessionDelegate()
    private let followingDelegate = MiSessionDelegate()
    private let lock = NSLock()
    private var blockingSession: URLSession?
    private var followingSession: URLSession?

    private static func makeConfig() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.urlCache = nil
        // Force direct connection for Xiaomi domains; an active VPN/proxy can look like
        // an overseas login and trigger Xiaomi risk control (code 20024).
        c.connectionProxyDictionary = [:]
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForResource = 60
        return c
    }

    private func session(disableRedirects: Bool) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        if disableRedirects {
            if let s = blockingSession { return s }
            let s = URLSession(configuration: Self.makeConfig(), delegate: blockingDelegate, delegateQueue: nil)
            blockingSession = s
            return s
        } else {
            if let s = followingSession { return s }
            let s = URLSession(configuration: Self.makeConfig(), delegate: followingDelegate, delegateQueue: nil)
            followingSession = s
            return s
        }
    }

    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        guard let url = URL(string: req.url), isAllowedXiaomiURL(url) else {
            throw MiHttpError.blockedURL(req.url)
        }
        let disableRedirects = req.redirect.lowercased() == "manual"
        let timeoutSec = max(1.0, req.timeoutMs / 1000.0)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = req.method.uppercased()
        urlRequest.timeoutInterval = timeoutSec
        urlRequest.httpShouldHandleCookies = false
        urlRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (k, v) in req.headers { urlRequest.setValue(v, forHTTPHeaderField: k) }
        if let body = req.body, ["POST", "PUT", "PATCH", "DELETE"].contains(urlRequest.httpMethod) {
            urlRequest.httpBody = body.data(using: .utf8)
        }
        let delegate = disableRedirects ? blockingDelegate : followingDelegate
        let task = session(disableRedirects: disableRedirects).dataTask(with: urlRequest)
        let label = "\(req.method.uppercased()) \(url.host ?? "")\(url.path)"
        let hasCookie = req.headers.keys.contains { $0.lowercased() == "cookie" }
        let state = MiTaskState(disableRedirects: disableRedirects, responseType: req.responseType, label: label, hasCookie: hasCookie)
        return try await withCheckedThrowingContinuation { continuation in
            state.continuation = continuation
            delegate.register(task: task, state: state)
            task.resume()
            // Total request deadline, matching MiHttpPlugin.swift.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSec + 1.0) {
                guard state.continuation != nil else { return }
                state.oversized = false
                task.cancel()
                delegate.takeState(for: task)?.continuation?.resume(throwing: MiHttpError.timeout)
            }
        }
    }
}
