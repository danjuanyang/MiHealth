import Foundation
import JavaScriptCore
import Security

/// Errors surfaced by the JavaScriptCore protocol bridge.
enum MiBridgeError: LocalizedError {
    case bundleMissing
    case contextUnavailable
    case jsException(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .bundleMissing: return "miprotocol.js not found in app bundle."
        case .contextUnavailable: return "JavaScriptCore context is not ready."
        case .jsException(let msg): return msg
        case .invalidResponse: return "Invalid response from protocol bridge."
        }
    }
}

/// Owns the JavaScriptCore context running the verbatim miband-pulse protocol bundle.
///
/// Threading: all JS evaluation happens on `queue` (a dedicated serial queue).
/// Swift-provided native callbacks hop back onto `queue` before touching JSValue/JSContext.
final class MiProtocolBridge {
    static let shared = MiProtocolBridge()

    private let queue = DispatchQueue(label: "dev.mihealth.protocol", qos: .utility)
    private let transport = MiHttpTransport()
    private var context: JSContext?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var timerSeq = 0

    private init() {
        queue.async { self.setupContext() }
    }

    private func setupContext() {
        guard let jsPath = Bundle.main.path(forResource: "miprotocol", ofType: "js"),
              let source = try? String(contentsOfFile: jsPath, encoding: .utf8) else {
            NSLog("[MiProtocolBridge] miprotocol.js missing from bundle")
            return
        }
        let ctx = JSContext()
        ctx?.exceptionHandler = { _, exception in
            NSLog("[MiProtocolBridge] JS exception: %@", exception?.toString() ?? "unknown")
        }
        guard let ctx = ctx else { return }

        // 1) crypto.getRandomValues via SecRandomCopyBytes
        let cryptoObj = JSValue(object: [:], in: ctx)!
        let getRandomValues: @convention(block) (JSValue) -> JSValue = { arrayVal in
            guard arrayVal.isObject, let length = arrayVal.objectForKeyedSubscript("length")?.toInt32(), length > 0 else {
                return arrayVal
            }
            var bytes = [UInt8](repeating: 0, count: Int(length))
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            if status != errSecSuccess {
                for i in 0..<bytes.count { bytes[i] = UInt8(arc4random_uniform(256)) }
            }
            let typed = ctx.objectForKeyedSubscript("Uint8Array")?.construct(withArguments: [JSValue(int32: Int32(length), in: ctx)!])
            for i in 0..<bytes.count {
                typed?.setObject(JSValue(int32: Int32(bytes[i]), in: ctx)!, atIndexedSubscript: i)
            }
            return typed ?? arrayVal
        }
        cryptoObj.setObject(getRandomValues, forKeyedSubscript: "getRandomValues")
        ctx.setObject(cryptoObj, forKeyedSubscript: "crypto" as NSString)

        // 2) setTimeout / clearTimeout (region.ts fresh-grace + client.ts retry backoff)
        let setTimer: @convention(block) (JSValue, JSValue) -> JSValue = { [weak self] fn, delayVal in
            guard let self = self else { return JSValue(int32: 0, in: ctx)! }
            self.timerSeq += 1
            let id = self.timerSeq
            let ms = max(0, delayVal.toDouble())
            let item = DispatchWorkItem {
                self.queue.async {
                    self.timers.removeValue(forKey: id)
                    if fn.isObject { fn.call(withArguments: []) }
                }
            }
            self.timers[id] = item
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + ms / 1000.0, execute: item)
            return JSValue(int32: Int32(id), in: ctx)!
        }
        let clearTimer: @convention(block) (JSValue) -> Void = { [weak self] idVal in
            guard let self = self else { return }
            let id = idVal.toInt32()
            self.timers.removeValue(forKey: Int(id))?.cancel()
        }
        ctx.setObject(setTimer, forKeyedSubscript: "setTimeout" as NSString)
        ctx.setObject(clearTimer, forKeyedSubscript: "clearTimeout" as NSString)

        // 3) __miNativeRequest(reqJson, resolve(respJson), reject(errMsg))
        let nativeRequest: @convention(block) (String, JSValue, JSValue) -> Void = { [weak self] reqJson, resolve, reject in
            guard let self = self else { return }
            let req: MiHttpRequest
            do {
                req = try Self.decodeRequest(reqJson)
            } catch {
                self.queue.async { reject.call(withArguments: [JSValue(object: String(describing: error), in: ctx)!]) }
                return
            }
            Task {
                do {
                    let resp = try await self.transport.request(req)
                    let json = try Self.encodeResponse(resp)
                    self.queue.async { resolve.call(withArguments: [JSValue(object: json, in: ctx)!]) }
                } catch {
                    self.queue.async { reject.call(withArguments: [JSValue(object: String(describing: error), in: ctx)!]) }
                }
            }
        }
        ctx.setObject(nativeRequest, forKeyedSubscript: "__miNativeRequest" as NSString)

        // 4) banner polyfills + protocol bundle (order matters: polyfills run first)
        ctx.evaluateScript(source)
        context = ctx
    }

    private static func decodeRequest(_ json: String) throws -> MiHttpRequest {
        guard let data = json.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiBridgeError.invalidResponse
        }
        return MiHttpRequest(
            url: obj["url"] as? String ?? "",
            method: obj["method"] as? String ?? "GET",
            headers: obj["headers"] as? [String: String] ?? [:],
            body: obj["body"] as? String,
            redirect: obj["redirect"] as? String ?? "follow",
            responseType: obj["responseType"] as? String ?? "text",
            timeoutMs: (obj["timeoutMs"] as? NSNumber)?.doubleValue ?? 30_000
        )
    }

    private static func encodeResponse(_ resp: MiHttpResponse) throws -> String {
        let obj: [String: Any] = [
            "status": resp.status,
            "ok": resp.ok,
            "headers": resp.headers,
            "setCookies": resp.setCookies,
            "text": resp.text,
            "bytes": resp.bytes ?? []
        ]
        let data = try JSONSerialization.data(withJSONObject: obj)
        return String(decoding: data, as: UTF8.self)
    }

    /// Calls `__miCall(method, argsJson, callback)` and returns parsed JSON (as a JSON string).
    func call(_ method: String, args: [String: Any] = [:]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let ctx = self.context, let callFn = ctx.objectForKeyedSubscript("__miCall") else {
                    continuation.resume(throwing: MiBridgeError.contextUnavailable)
                    return
                }
                let argsJson: String
                do {
                    let data = try JSONSerialization.data(withJSONObject: args)
                    argsJson = String(decoding: data, as: UTF8.self)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let callback: @convention(block) (JSValue?, JSValue?) -> Void = { errVal, okVal in
                    if let err = errVal, !err.isUndefined && !err.isNull {
                        continuation.resume(throwing: MiBridgeError.jsException(err.toString()))
                    } else if let ok = okVal, !ok.isUndefined && !ok.isNull {
                        continuation.resume(returning: ok.toString())
                    } else {
                        continuation.resume(throwing: MiBridgeError.invalidResponse)
                    }
                }
                callFn.call(withArguments: [
                    JSValue(object: method, in: ctx)!,
                    JSValue(object: argsJson, in: ctx)!,
                    JSValue(object: callback, in: ctx)!
                ])
            }
        }
    }

    func call<T: Decodable>(_ method: String, args: [String: Any] = [:], as type: T.Type) async throws -> T {
        let json = try await call(method, args: args)
        guard let data = json.data(using: .utf8) else { throw MiBridgeError.invalidResponse }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - Codable protocol contracts

struct MiCredentials: Codable {
    var userId: String
    var ssecurity: String
    var serviceToken: String
    var passToken: String
    var deviceId: String
    var region: String
    var cUserId: String?
}

/// Result of `pullMiFitnessWithAutoRefresh` (mirrors PullWithAutoRefreshResult in engine.ts).
struct PullOutcome: Decodable {
    let batch: ParsedSyncBatch
    let credentials: MiCredentials
    let credentialsUpdated: Bool
}

struct PendingLoginChallenge: Codable {
    let type: String
    let message: String
    let challengeId: String
    let channel: String?
    let availableChannels: [String]?
    let maskedTarget: String?
    let captchaImageBase64: String?
    let otpSendNeedsCaptcha: Bool?
}

enum LoginOutcome: Decodable {
    case success(MiCredentials)
    case challenge(PendingLoginChallenge)

    private enum CodingKeys: String, CodingKey { case status, credentials, challenge }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .status) {
        case "success": self = .success(try c.decode(MiCredentials.self, forKey: .credentials))
        case "challenge": self = .challenge(try c.decode(PendingLoginChallenge.self, forKey: .challenge))
        default: throw MiBridgeError.invalidResponse
        }
    }
}

struct SendOtpResult: Decodable {
    let channel: String
    let availableChannels: [String]
    let maskedTarget: String
    let sent: Bool
    let captchaImageBase64: String?
    let otpSendNeedsCaptcha: Bool?
    let message: String?
}
