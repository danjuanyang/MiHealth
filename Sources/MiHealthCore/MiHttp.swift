import Foundation

/// 与原项目 `miclient/http.ts` 对应的可替换 HTTP 传输抽象。
public struct MiHttpRequest: Sendable {
    public var url: String
    public var method: String = "GET"
    public var headers: [String: String] = [:]
    public var body: String?
    public var redirect: String = "follow"
    public var responseType: String = "text"
    public var timeoutMs: Int?

    public init(
        url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil,
        redirect: String = "follow",
        responseType: String = "text",
        timeoutMs: Int? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.redirect = redirect
        self.responseType = responseType
        self.timeoutMs = timeoutMs
    }
}

public struct MiHttpResponse: Sendable {
    public var status: Int
    public var ok: Bool
    /// 小写键的响应头表。
    public var headers: [String: String]
    public var setCookies: [String]
    public var text: String
    public var bytes: [UInt8]?

    public init(
        status: Int,
        ok: Bool,
        headers: [String: String],
        setCookies: [String],
        text: String,
        bytes: [UInt8]? = nil
    ) {
        self.status = status
        self.ok = ok
        self.headers = headers
        self.setCookies = setCookies
        self.text = text
        self.bytes = bytes
    }
}

public protocol MiHttpTransport: Sendable {
    func request(_ req: MiHttpRequest) async throws -> MiHttpResponse
}

/// 按 RFC-6265 拆分逗号合并的 `Set-Cookie` 头，保留 `Expires=Day, DD Mon YYYY ...` 中的逗号。
public func splitSetCookieHeaders(_ raw: String?) -> [String] {
    guard let cookiesString = raw, !cookiesString.isEmpty else { return [] }
    var out: [String] = []
    var pos = cookiesString.startIndex
    var start = pos
    var lastComma = pos
    var nextStart = pos

    func skipWhitespace() -> Bool {
        while pos < cookiesString.endIndex && cookiesString[pos].isWhitespace {
            pos = cookiesString.index(after: pos)
        }
        return pos < cookiesString.endIndex
    }

    func notSpecialChar() -> Bool {
        guard pos < cookiesString.endIndex else { return false }
        let ch = cookiesString[pos]
        return ch != "=" && ch != ";" && ch != ","
    }

    while pos < cookiesString.endIndex {
        start = pos
        var separatorFound = false
        while skipWhitespace() {
            if cookiesString[pos] == "," {
                lastComma = pos
                pos = cookiesString.index(after: pos)
                _ = skipWhitespace()
                nextStart = pos
                while notSpecialChar() {
                    pos = cookiesString.index(after: pos)
                }
                if pos < cookiesString.endIndex && cookiesString[pos] == "=" {
                    separatorFound = true
                    pos = nextStart
                    let part = String(cookiesString[start..<lastComma]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !part.isEmpty { out.append(part) }
                    start = pos
                } else {
                    pos = cookiesString.index(after: lastComma)
                }
            } else {
                pos = cookiesString.index(after: pos)
            }
        }
        if !separatorFound || pos >= cookiesString.endIndex {
            let tail = String(cookiesString[start..<cookiesString.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { out.append(tail) }
        }
    }
    return out
}

/// 系统 `URLSession` 实现；支持超时、手动/自动跳转与二进制响应。
public struct URLSessionMiHttpTransport: MiHttpTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func request(_ req: MiHttpRequest) async throws -> MiHttpResponse {
        guard let url = URL(string: req.url) else {
            throw MiHttpError.invalidURL(req.url)
        }
        var request = URLRequest(url: url)
        request.httpMethod = req.method
        for (key, value) in req.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body = req.body {
            request.httpBody = Data(body.utf8)
        }
        if let timeoutMs = req.timeoutMs {
            request.timeoutInterval = Double(timeoutMs) / 1000.0
        }
        let follow = req.redirect != "manual"
        let delegate = RedirectDelegate(followRedirects: follow)
        let localSession = follow ? session : URLSession(configuration: session.configuration, delegate: delegate, delegateQueue: nil)
        defer {
            if !follow { localSession.finishTasksAndInvalidate() }
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await localSession.data(for: request)
        } catch {
            throw MiHttpError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw MiHttpError.network("Non-HTTP response")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key.lowercased()] = value
            }
        }
        let setCookies = splitSetCookieHeaders(headers["set-cookie"])
        let text = req.responseType == "bytes" ? "" : String(decoding: data, as: UTF8.self)
        let bytes = req.responseType == "bytes" ? Array(data) : nil
        return MiHttpResponse(
            status: http.statusCode,
            ok: (200..<300).contains(http.statusCode),
            headers: headers,
            setCookies: setCookies,
            text: text,
            bytes: bytes
        )
    }

    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        let followRedirects: Bool
        init(followRedirects: Bool) { self.followRedirects = followRedirects }
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(followRedirects ? request : nil)
        }
    }
}

public enum MiHttpError: Error, CustomStringConvertible {
    case invalidURL(String)
    case network(String)

    public var description: String {
        switch self {
        case .invalidURL(let url): return "Invalid URL: \(url)"
        case .network(let msg): return "[network] \(msg)"
        }
    }
}
