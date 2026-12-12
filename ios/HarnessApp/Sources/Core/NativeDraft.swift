import Foundation

/// One local scratch draft, outside every project, the Worker home and the Linux share.
/// The owner serializes edits and acknowledgements on its I/O queue.
public struct NativeDraft: Sendable {
    private let file: URL
    private var previous: URL { file.deletingLastPathComponent().appendingPathComponent("last-transfer.txt") }
    public init(root: URL) { file = root.appendingPathComponent("native-draft.txt") }

    public func read() throws -> String {
        do { return try String(contentsOf: file, encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return "" }
    }

    public func save(_ text: String) throws {
        if text.isEmpty {
            do { try FileManager.default.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile {}
        } else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try ProjectRegistry.durableWrite(Data(text.utf8), to: file.path)
        }
    }

    /// Unsent text in the official editor is volatile. Keep at most one local, explicitly
    /// recoverable copy. Never restore it automatically into a different conversation.
    public func archive(ifUnchanged submitted: String) throws -> Bool {
        guard !submitted.isEmpty, try read().utf8.elementsEqual(submitted.utf8) else { return false }
        try ProjectRegistry.durableWrite(Data(submitted.utf8), to: previous.path)
        return try clear(ifUnchanged: submitted)
    }

    public func lastTransfer() throws -> String? {
        do { return try String(contentsOf: previous, encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func forgetTransfer() throws {
        do { try FileManager.default.removeItem(at: previous) }
        catch CocoaError.fileNoSuchFile {}
    }

    /// A late editor acknowledgement cannot discard newer input, including canonically equal
    /// Unicode with a different byte representation.
    public func clear(ifUnchanged submitted: String) throws -> Bool {
        guard try read().utf8.elementsEqual(submitted.utf8) else { return false }
        try save("")
        return true
    }
}
