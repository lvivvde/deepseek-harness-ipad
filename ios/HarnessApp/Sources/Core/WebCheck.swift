import Foundation

/// A transient result for the native status page. Never contains the request,
/// address list, headers, payload or arbitrary transport error descriptions.
public struct WebCheck: Sendable {
    public enum Outcome: Equatable, Sendable {
        case success, http(Int), failed(String)
    }
    public let outcome: Outcome
    public let dnsMS, connectionMS, firstByteMS: Int?
    public let elapsedMS: Int

    /// Only one writer at a time. DNS finishes before the handoff to WebHop.
    /// Its serial queue signals completion before the snapshot is read.
    final class Timing {
        private let start = DispatchTime.now().uptimeNanoseconds
        private var elapsed: Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
        private var dns: Int?, ready: Int?, first: Int?
        func resolved() { dns = elapsed }
        func connected() { ready = elapsed }
        func received() { if first == nil { first = elapsed } }
        func result(_ outcome: Outcome) -> WebCheck {
            WebCheck(outcome: outcome, dnsMS: dns,
                     connectionMS: ready.map { $0 - (dns ?? 0) },
                     firstByteMS: first.map { $0 - (ready ?? 0) }, elapsedMS: elapsed)
        }
    }
}

extension PublicWeb {
    func check(id: String) -> WebCheck {
        let timing = WebCheck.Timing()
        let result = timing.result
        do {
            try Task.checkCancellation()
            let dns = try { () -> [String: Any] in
                defer { timing.resolved() }
                return try lookup(["hostname": "api.github.com"])
            }()
            try Task.checkCancellation()
            guard let addresses = dns["addresses"] as? [[String: Any]] else { throw AppError("WEB_DNS_FAILED") }
            let reply = try get([
                "id": id, "addresses": addresses, "userAgent": "DeepSeek-Harness-Web-Check",
                "url": "https://api.github.com/repos/lvivvde/deepseek-harness-ipad/git/ref/heads/main",
            ], timing: timing)
            guard let status = reply["status"] as? Int else { throw AppError("WEB_INVALID_RESPONSE") }
            guard status == 200 else { return result(.http(status)) }
            guard let encoded = reply["data"] as? String, let bytes = Data(base64Encoded: encoded),
                  let response = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  response["ref"] as? String == "refs/heads/main" else { throw AppError("WEB_INVALID_RESPONSE") }
            return result(.success)
        } catch is CancellationError { return result(.failed("WEB_ABORTED")) }
        catch let error as AppError { return result(.failed(error.code)) }
        catch { return result(.failed("WEB_INVALID_RESPONSE")) }
    }
}
