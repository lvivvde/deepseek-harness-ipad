import Darwin
import Foundation
import NativeWorkspace

/// A refusal with a fixed code, made before anything ran.
public struct AppError: Error, Equatable {
    public let code: String
    public init(_ code: String) { self.code = code }
}

/// One project: a native workspace the Worker sees at `/dsh/workspace/<name>`, with the
/// Linux plugin enabled or not.
public struct AppProject: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let pluginEnabled: Bool
    public var mount: String { "/dsh/workspace/" + name }

    func contains(path: String) -> Bool {
        path == mount || path.hasPrefix(mount + "/")
    }
}

/// The App's projects under `<root>/projects/<id>/`: `project.json`, the native `workspace`,
/// the store's `state`. Native tools share one scratch directory, `<root>/scratch`.
public final class ProjectRegistry: @unchecked Sendable {
    public let root: String
    private let lock = NSLock()
    private var known: [AppProject] = []
    private var unavailable = Set<String>()
    private var conflictingNames = Set<String>()
    private var preference: String?

    let archiveFault: FaultHook?

    public convenience init(root: String, skipUnreadableRecords: Bool = false) throws {
        try self.init(root: root, archiveFault: nil, skipUnreadableRecords: skipUnreadableRecords)
    }

    package init(root: String, archiveFault: FaultHook?, skipUnreadableRecords: Bool = false) throws {
        self.root = root
        self.archiveFault = archiveFault
        try FileManager.default.createDirectory(atPath: root + "/projects", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        for id in try FileManager.default.contentsOfDirectory(atPath: root + "/projects") where UUID(uuidString: id) != nil {
            guard let data = FileManager.default.contents(atPath: root + "/projects/" + id + "/project.json") else {
                // A migration without its final record can still be resumed.
                unavailable.insert(id)
                continue
            }
            do {
                let project = try JSONDecoder().decode(AppProject.self, from: data)
                guard project.id == id else { throw AppError("PROJECT_RECORD_REFUSED") }
                try Self.validate(name: project.name)
                known.append(project)
            } catch {
                guard skipUnreadableRecords else { throw error }
                unavailable.insert(id)
            }
        }
        // Worker sessions address projects by mount. Never pick a winner by
        // directory order, including canonically equivalent Unicode names.
        for (name, records) in Dictionary(grouping: known, by: \.name) where records.count > 1 {
            guard skipUnreadableRecords else { throw AppError("PROJECT_RECORD_REFUSED") }
            conflictingNames.insert(name)
            unavailable.formUnion(records.map(\.id))
        }
        known.removeAll { conflictingNames.contains($0.name) }
        if let value = try? String(contentsOfFile: root + "/linux-project", encoding: .utf8),
           known.contains(where: { $0.id == value && $0.pluginEnabled }) {
            preference = value
        }
    }

    /// A damaged or ambiguous record is never routed or rewritten.
    public var unreadableProjectCount: Int {
        lock.lock(); defer { lock.unlock() }
        return unavailable.count
    }

    /// A stable project ID for the next launch. A missing or retired preference never blocks startup.
    public var preferredLinux: String? {
        lock.lock(); defer { lock.unlock() }
        return preference
    }

    public func preferLinux(_ id: String?) throws {
        lock.lock(); defer { lock.unlock() }
        if let id, !known.contains(where: { $0.id == id && $0.pluginEnabled }) {
            throw AppError("PROJECT_REFUSED")
        }
        try Self.durableWrite(Data((id ?? "").utf8), to: root + "/linux-project")
        preference = id
    }

    public var projects: [AppProject] {
        lock.lock(); defer { lock.unlock() }; return known.sorted { $0.name < $1.name }
    }

    public var scratch: String { root + "/scratch" }
    public func directory(_ project: AppProject) -> String { root + "/projects/" + project.id }
    public func workspace(_ project: AppProject) -> String { directory(project) + "/workspace" }
    public func state(_ project: AppProject) -> String { directory(project) + "/state" }

    public func project(_ id: String) -> AppProject? {
        lock.lock(); defer { lock.unlock() }; return known.first { $0.id == id }
    }

    private func checkAvailable(_ name: String) throws {
        guard !conflictingNames.contains(name), !known.contains(where: { $0.name == name }) else {
            throw AppError("PROJECT_NAME_TAKEN")
        }
    }

    /// A missing record may own any user-entered mount. Give a new project
    /// a fresh visible name, stored unchanged even after the old record returns.
    func newProjectName(_ name: String, id: String) throws -> String {
        try Self.validate(name: name)
        lock.lock(); defer { lock.unlock() }
        try checkAvailable(name)
        guard !unavailable.isEmpty else { return name }
        let suffix = "-" + id.suffix(12)
        var stem = name
        while stem.utf8.count + suffix.utf8.count > 64 { stem.removeLast() }
        return (stem.isEmpty ? "项目" : stem) + suffix
    }

    public func create(name: String, pluginEnabled: Bool) throws -> AppProject {
        let id = UUID().uuidString
        let name = try newProjectName(name, id: id)
        let project = AppProject(id: id, name: name, pluginEnabled: pluginEnabled)
        lock.lock(); defer { lock.unlock() }
        try checkAvailable(project.name)
        let base = directory(project)
        let files = FileManager.default
        // Only the workspace is exported over 9P. Its unleased reader must
        // traverse it even under umask 077. Keep the enclosing host path private.
        try files.createDirectory(atPath: base, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        try files.createDirectory(atPath: workspace(project), withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: pluginEnabled ? 0o755 : 0o700])
        try files.createDirectory(atPath: state(project), withIntermediateDirectories: false)
        try Self.durableWrite(try JSONEncoder().encode(project), to: base + "/project.json")
        known.append(project)
        return project
    }

    func publishRestored(_ project: AppProject, from staging: String) throws {
        lock.lock(); defer { lock.unlock() }
        try checkAvailable(project.name)
        try publishArchiveDirectory(staging, to: directory(project), warning: .restored(project)) {
            known.append(project)
        }
    }

    static func validate(name: String) throws {
        // A combining mark can make a dot or slash part of a larger Character.
        let scalars = name.unicodeScalars
        guard (1...64).contains(name.utf8.count), scalars.first != ".", !scalars.contains("/"),
              !scalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw AppError("PROJECT_NAME_REFUSED")
        }
    }

    /// Registers a migrated project, plugin enabled, by moving `workspace` into place. The record is
    /// written last, so a crash before it leaves no project and a later call finishes the same one.
    /// The workspace root gets the mode `create` gives: the guest's unleased reader (uid 65534) must
    /// traverse it, or the mount check fails and Linux never comes up for the process.
    func adopt(id: String, name: String, workspace source: String) throws {
        try Self.validate(name: name)
        lock.lock(); defer { lock.unlock() }
        guard !known.contains(where: { $0.id == id }) else { return }
        try checkAvailable(name)
        let project = AppProject(id: id, name: name, pluginEnabled: true)
        let base = directory(project)
        // Only an unfinished migration can resume with its original mount.
        // A damaged record, or another unknown mount, must be resolved first.
        var record = stat()
        guard UUID(uuidString: id) != nil, unavailable.isSubset(of: [id]),
              lstat(base + "/project.json", &record) != 0, errno == ENOENT else {
            throw AppError("PROJECT_RECORD_REFUSED")
        }
        try FileManager.default.createDirectory(atPath: state(project), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: source) {
            guard !FileManager.default.fileExists(atPath: workspace(project)) else { throw AppError("IMPORT_WORKSPACE_EXISTS") }
            guard rename(source, workspace(project)) == 0 else { throw AppError("IMPORT_MOVE_FAILED") }
        }
        guard FileManager.default.fileExists(atPath: workspace(project)) else { throw AppError("IMPORT_WORKSPACE_MISSING") }
        guard chmod(workspace(project), 0o755) == 0 else { throw AppError("IMPORT_MOVE_FAILED") }
        try Self.durableWrite(try JSONEncoder().encode(project), to: base + "/project.json")
        known.append(project)
        unavailable.remove(id)
    }

    /// The workspace store's durable replace; the record is private to the App.
    static func durableWrite(_ data: Data, to path: String, mode: mode_t = 0o600) throws {
        do { try durableReplace(path, data, mode: mode) } catch { throw AppError("STORE_FAILED") }
    }
}
