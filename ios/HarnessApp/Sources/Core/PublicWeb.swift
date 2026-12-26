import Darwin
import Foundation
import Network
import Security

/// Anonymous WebFetch only. The official provider validates the entire DNS answer set
/// before sending it back. No model, project, cookie store or browser session is involved.
final class PublicWeb {
    private let lock = NSLock()
    private var pending: [String: WebHop] = [:]

    func lookup(_ body: [String: Any]) throws -> [String: Any] {
        guard let hostname = body["hostname"] as? String, Self.isDNSName(hostname) else { throw AppError("WEB_BLOCKED_URL") }
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(hostname, nil, &hints, &list) == 0, let first = list else { throw AppError("WEB_DNS_FAILED") }
        defer { freeaddrinfo(first) }
        var answers = [[String: Any]]()
        var item = list
        while let entry = item?.pointee {
            item = entry.ai_next
            guard entry.ai_family == AF_INET || entry.ai_family == AF_INET6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard answers.count < 128,
                  getnameinfo(entry.ai_addr, entry.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
            else { throw AppError("WEB_DNS_FAILED") }
            answers.append(["address": String(cString: buffer), "family": entry.ai_family == AF_INET ? 4 : 6])
        }
        guard !answers.isEmpty else { throw AppError("WEB_DNS_FAILED") }
        return ["addresses": answers]
    }

    func get(_ body: [String: Any], timing: WebCheck.Timing? = nil) throws -> [String: Any] {
        guard let id = body["id"] as? String, (1...64).contains(id.utf8.count) else { throw AppError("WEB_INVALID_REQUEST") }
        let hop = try WebHop(body, timing: timing)
        lock.lock()
        guard pending.count < 8, pending[id] == nil else { lock.unlock(); throw AppError("WEB_BUSY") }
        pending[id] = hop
        lock.unlock()
        defer { lock.lock(); pending[id] = nil; lock.unlock() }
        // Cancellation may have arrived during lookup, before registration.
        if Task.isCancelled { throw AppError("WEB_ABORTED") }
        return try hop.run()
    }

    func cancel(_ body: [String: Any]) -> [String: Any] {
        lock.lock()
        let hop = pending[body["id"] as? String ?? ""]
        lock.unlock()
        hop?.cancel()
        return [:]
    }

    fileprivate static func isDNSName(_ name: String) -> Bool {
        let host = name.dropLast(name.hasSuffix(".") ? 1 : 0)
        guard host.utf8.count <= 253, host.contains("."),
              !host.lowercased().hasSuffix(".local"), !host.lowercased().hasSuffix(".localhost") else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }
}

/// Defense in depth at the native boundary. Only numeric public endpoints may reach
/// NWConnection, so it never performs a second hostname lookup after validation.
private func publicEndpoint(_ entry: [String: Any]) throws -> NWEndpoint.Host {
    guard let text = entry["address"] as? String, !text.contains("%") else { throw AppError("WEB_BLOCKED_URL") }
    if entry["family"] as? Int == 4, let ip = IPv4Address(text) {
        let b = Array(ip.rawValue)
        switch (b[0], b[1], b[2]) {
        case (0, _, _), (10, _, _), (100, 64...127, _), (127, _, _), (169, 254, _),
             (172, 16...31, _), (192, 0, 0), (192, 0, 2), (192, 88, 99), (192, 168, _),
             (198, 18...19, _), (198, 51, 100), (203, 0, 113), (224..., _, _):
            throw AppError("WEB_BLOCKED_URL")
        default: return .ipv4(ip)
        }
    }
    if entry["family"] as? Int == 6, let ip = IPv6Address(text) {
        let b = Array(ip.rawValue)
        guard (0x20...0x3f).contains(b[0]), !b.starts(with: [0x20, 0x02]),
              !b.starts(with: [0x20, 0x01, 0x0d, 0xb8]), !(b[0] == 0x20 && b[1] == 1 && b[2] <= 1),
              !(b[0] == 0x3f && b[1] == 0xff && b[2] <= 0x0f) else { throw AppError("WEB_BLOCKED_URL") }
        return .ipv6(ip)
    }
    throw AppError("WEB_BLOCKED_URL")
}

/// One HTTP request. All mutable state lives on the hop queue. The AppHost bridge
/// runs its synchronous handle() calls off the main thread, including cancellation.
private final class WebHop: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.web.get", qos: .userInitiated)
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<[String: Any], AppError>?
    private var connection: NWConnection?
    private var sent = false
    private var endpoints: ArraySlice<NWEndpoint.Host>
    private let port: NWEndpoint.Port
    private let peerName: String?
    private let request: Data
    private var response = WebResponse()
    private let timing: WebCheck.Timing?

    init(_ body: [String: Any], timing: WebCheck.Timing?) throws {
        self.timing = timing
        guard let url = body["url"] as? String, url.utf8.count <= 2048,
              let parts = URLComponents(string: url), parts.scheme == "https" || parts.scheme == "http",
              parts.user == nil, parts.password == nil, let host = parts.host, !host.isEmpty,
              let agent = body["userAgent"] as? String, (1...512).contains(agent.utf8.count),
              agent.utf8.allSatisfy({ (32...126).contains($0) }),
              let addresses = body["addresses"] as? [[String: Any]], (1...128).contains(addresses.count),
              let number = UInt16(exactly: parts.port ?? (parts.scheme == "https" ? 443 : 80)), number != 0,
              let destination = NWEndpoint.Port(rawValue: number) else { throw AppError("WEB_BLOCKED_URL") }
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        guard PublicWeb.isDNSName(bare) || (!bare.contains("%") && IPv6Address(bare) != nil) else { throw AppError("WEB_BLOCKED_URL") }
        endpoints = try addresses.map(publicEndpoint)[...]
        port = destination
        peerName = parts.scheme == "https" ? bare : nil
        let authority = (bare.contains(":") ? "[\(bare)]" : bare) + (parts.port.map { ":\($0)" } ?? "")
        let target = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        guard target.hasPrefix("/"), target.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AppError("WEB_INVALID_URL") }
        request = Data(("GET \(target) HTTP/1.1\r\nHost: \(authority)\r\nUser-Agent: \(agent)\r\n" +
                        "Accept: text/html,application/xhtml+xml,text/*;q=0.9,application/json;q=0.8\r\n" +
                        "Accept-Encoding: identity\r\nConnection: close\r\n\r\n").utf8)
    }

    func run() throws -> [String: Any] {
        queue.async { self.connect() }
        queue.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finish(.failure(AppError("WEB_FETCH_TIMEOUT"))) }
        done.wait()
        return try result!.get()
    }

    func cancel() { queue.async { self.finish(.failure(AppError("WEB_ABORTED"))) } }

    private func finish(_ value: Result<[String: Any], AppError>) {
        guard result == nil else { return }
        result = value
        connection?.cancel()
        connection = nil
        done.signal()
    }

    private func connect(after lastFailure: NWError? = nil) {
        guard result == nil else { return }
        connection?.cancel()
        guard let host = endpoints.popFirst() else {
            let code: String
            switch lastFailure {
            case .tls: code = "WEB_TLS_FAILED"
            case .dns: code = "WEB_DNS_FAILED"
            case .posix(.ETIMEDOUT): code = "WEB_FETCH_TIMEOUT"
            case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH): code = "WEB_NETWORK_UNAVAILABLE"
            default: code = "WEB_CONNECT_FAILED"
            }
            finish(.failure(AppError(code)))
            return
        }
        var tls: NWProtocolTLS.Options?
        if let peerName {
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, peerName)
            sec_protocol_options_add_tls_application_protocol(options.securityProtocolOptions, "http/1.1")
            tls = options
        }
        let socket = NWConnection(host: host, port: port, using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
        connection = socket
        socket.stateUpdateHandler = { [weak self, weak socket] state in
            guard let self, let socket, self.connection === socket, !self.sent else { return }
            switch state {
            case .ready:
                self.timing?.connected()
                if self.timing != nil {
                    // Never hold up the HTTP request for diagnostic metadata.
                    socket.requestEstablishmentReport(queue: self.queue) { [weak self, weak socket] report in
                        guard let self, let socket, self.connection === socket,
                              let tls = report?.handshakes.first(where: { $0.definition == NWProtocolTLS.definition }) else { return }
                        self.timing?.handshake(tls.handshakeDuration)
                    }
                }
                self.sent = true
                socket.stateUpdateHandler = nil
                socket.send(content: self.request, completion: .contentProcessed { error in
                    if error != nil { self.finish(.failure(AppError("WEB_SEND_FAILED"))) }
                    else { self.receive() }
                })
            case .failed(let error), .waiting(let error): self.connect(after: error)
            default: break
            }
        }
        socket.start(queue: queue)
        // Try another approved address only before any request bytes have been sent.
        if !endpoints.isEmpty {
            queue.asyncAfter(deadline: .now() + 3) { [weak self, weak socket] in
                guard let self, let socket, self.connection === socket, !self.sent else { return }
                self.connect()
            }
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
            guard self.result == nil else { return }
            if let data, !data.isEmpty { self.timing?.received() }
            do {
                if let value = try self.response.append(data ?? Data(), eof: complete) { self.finish(.success(value)) }
                else if error != nil { self.finish(.failure(AppError("WEB_READ_FAILED"))) }
                else { self.receive() }
            } catch { self.finish(.failure(AppError("WEB_INVALID_RESPONSE"))) }
        }
    }
}
