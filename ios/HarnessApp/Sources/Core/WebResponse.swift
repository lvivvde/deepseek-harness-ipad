import CFNetwork
import Foundation

/// A single, connection-closing HTTP/1 response. CFNetwork parses the head. Only
/// fields needed by the official provider are exposed. Keep one byte past its default
/// limit so a body without Content-Length still reports truncation to the caller.
struct WebResponse {
    private static let cap = 5_000_001
    private static let headEnd = Data("\r\n\r\n".utf8), crlf = Data("\r\n".utf8)
    private let invalid = AppError("WEB_INVALID_RESPONSE")
    private var buffer = Data(), content = Data()
    private var status = 0, headers = [String: String]()
    private enum Phase { case head, body(Int?), size, chunk(Int), delimiter }
    private var phase = Phase.head

    mutating func append(_ bytes: Data, eof: Bool) throws -> [String: Any]? {
        buffer.append(bytes)
        while true {
            switch phase {
            case .head:
                guard let end = buffer.range(of: Self.headEnd)?.upperBound else {
                    guard !eof, buffer.count < 65536 else { throw invalid }
                    return nil
                }
                let head = buffer[..<end]
                let message = CFHTTPMessageCreateEmpty(nil, false).takeRetainedValue()
                guard head.count <= 65536,
                      head.withUnsafeBytes({ CFHTTPMessageAppendBytes(message, $0.bindMemory(to: UInt8.self).baseAddress!, head.count) }),
                      CFHTTPMessageIsHeaderComplete(message) else { throw invalid }
                buffer = buffer[end...]
                status = CFHTTPMessageGetResponseStatusCode(message)
                if [100, 102, 103].contains(status) { continue }
                guard (200...599).contains(status) else { throw invalid }
                func field(_ name: String) -> String? {
                    CFHTTPMessageCopyHeaderFieldValue(message, name as CFString)?.takeRetainedValue() as String?
                }
                for name in ["content-type", "content-length", "location"] { headers[name] = field(name) }
                if [204, 205, 301, 302, 303, 304, 307, 308].contains(status) { return reply }
                guard (field("content-encoding") ?? "identity").lowercased() == "identity" else { throw invalid }
                if let encoding = field("transfer-encoding") {
                    guard encoding.lowercased() == "chunked", headers["content-length"] == nil else { throw invalid }
                    phase = .size
                } else if let length = headers["content-length"] {
                    guard let count = Int(length), count >= 0 else { throw invalid }
                    if count >= Self.cap { return reply } // Provider rejects the declared size before reading.
                    phase = .body(count)
                } else { phase = .body(nil) }

            case .body(let length):
                consume(min(buffer.count, (length ?? Self.cap) - content.count))
                if content.count == (length ?? Self.cap) || (eof && length == nil) { return reply }
                guard !eof else { throw invalid }
                return nil

            case .size:
                guard let line = buffer.range(of: Self.crlf) else {
                    guard !eof, buffer.count <= 1024 else { throw invalid }
                    return nil
                }
                let size = buffer[..<line.lowerBound].prefix(while: { $0 != 59 })
                guard line.lowerBound - buffer.startIndex <= 1024, (1...16).contains(size.count),
                      let count = Int(String(decoding: size, as: UTF8.self), radix: 16), count >= 0 else { throw invalid }
                if count == 0 { return reply }
                buffer = buffer[line.upperBound...]
                phase = .chunk(count)

            case .chunk(let remaining):
                let count = min(remaining, buffer.count, Self.cap - content.count)
                consume(count)
                if content.count == Self.cap { return reply }
                if count < remaining {
                    guard !eof else { throw invalid }
                    phase = .chunk(remaining - count)
                    return nil
                }
                phase = .delimiter

            case .delimiter:
                guard buffer.count >= 2 else {
                    guard !eof else { throw invalid }
                    return nil
                }
                guard buffer.starts(with: Self.crlf) else { throw invalid }
                buffer.removeFirst(2)
                phase = .size
            }
        }
    }

    private mutating func consume(_ count: Int) {
        content.append(buffer.prefix(count))
        buffer.removeFirst(count)
    }

    private var reply: [String: Any] {
        ["status": status, "headers": headers, "data": content.base64EncodedString()]
    }
}
