import Foundation

/// One shell invocation from the native panel. The host owns dispatch, output limits,
/// cancellation and the project write lease, just as for an official shell request.
public struct WorkspaceCommand: Sendable {
    public struct Outcome: Sendable {
        public let output, errors: String
        public let refusal: String?
        public let exitCode: Int?
        public let signal: String?
        public let cancelled, timedOut, writerUnknown: Bool
    }

    private let host: AppHost
    private let operationID = "native-" + UUID().uuidString
    private let mount, text: String

    init(host: AppHost, mount: String, text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 256 * 1024,
              !text.utf8.contains(0) else { throw AppError("COMMAND_REFUSED") }
        self.host = host
        self.mount = mount
        self.text = text
    }

    public func run() -> Outcome {
        let reply = host.handle(["operation": "execute", "operationId": operationID,
                                 "cwd": mount, "command": text, "timeoutMs": 120_000])
        let status = reply["status"] as? String
        return Outcome(output: reply["stdout"] as? String ?? "", errors: reply["stderr"] as? String ?? "",
                       refusal: reply["reason"] as? String ?? reply["error"] as? String,
                       exitCode: reply["exitCode"] as? Int, signal: reply["signal"] as? String,
                       cancelled: status == "CANCELLED_BEFORE_DISPATCH" || reply["cancelled"] as? Bool == true,
                       timedOut: reply["timedOut"] as? Bool == true, writerUnknown: status == "WRITER_UNKNOWN")
    }

    public func cancel() {
        _ = host.handle(["operation": "cancel", "operationId": operationID])
    }
}
