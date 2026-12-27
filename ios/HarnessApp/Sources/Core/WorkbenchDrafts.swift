import Foundation

/// Recent plain-text edits, separate from the Worker checkpoint, the project
/// and the native handoff copy. The caller serializes updates with native edits.
public struct WorkbenchDrafts: Sendable {
    public static let byteLimit = 64 * 1024
    public struct Entry: Codable, Sendable, Identifiable, Equatable {
        public let id: String
        public let text: String
        public let edited: Date
    }

    public struct State: Codable, Sendable {
        public let enabled: Bool
        public fileprivate(set) var entries: [Entry]
    }

    private let file: URL
    public init(root: URL) {
        file = root.appendingPathComponent("workbench-drafts.json")
    }

    public func read() throws -> State {
        do { return try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return State(enabled: true, entries: []) }
    }

    public func setEnabled(_ enabled: Bool) throws -> State {
        if enabled {
            let current = try read()
            if current.enabled { return current }
        }
        return try store(State(enabled: enabled, entries: []))
    }

    /// Session identifiers are opaque. They never become filenames.
    public func update(session: String, text: String) throws -> State {
        guard !session.isEmpty, session.utf8.count <= 256 else { throw AppError("DRAFT_SESSION_INVALID") }
        var state = try read()
        guard state.enabled else { return state }
        guard text.utf8.count <= Self.byteLimit else { throw AppError("DRAFT_TOO_LARGE") }
        let count = state.entries.count
        state.entries.removeAll { $0.id == session }
        if !text.isEmpty {
            state.entries.insert(Entry(id: session, text: text, edited: Date()), at: 0)
            state.entries = Array(state.entries.prefix(5))
        } else if state.entries.count == count { return state }
        return try store(state)
    }

    /// Run on the drafts' shared serial queue. An empty editor on screen does
    /// not prove the on-disk text is empty or that the selected copy is current.
    public func restore(_ entry: Entry, into draft: NativeDraft) throws -> State {
        let current = try read()
        guard current.enabled, current.entries.contains(entry) else { throw AppError("DRAFT_STALE") }
        guard try draft.read().isEmpty else { throw AppError("NATIVE_DRAFT_OCCUPIED") }
        try draft.save(entry.text)
        guard try draft.read().utf8.elementsEqual(entry.text.utf8) else { throw AppError("DRAFT_WRITE_UNCONFIRMED") }
        return try remove(entry)
    }

    /// A late tap on a stale list must not delete newer edits.
    public func remove(_ entry: Entry) throws -> State {
        var state = try read()
        guard let index = state.entries.firstIndex(of: entry) else { return state }
        state.entries.remove(at: index)
        return try store(state)
    }

    private func store(_ state: State) throws -> State {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try ProjectRegistry.durableWrite(try JSONEncoder().encode(state), to: file.path)
        return state
    }
}
