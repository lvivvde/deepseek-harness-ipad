import Darwin
import Foundation
import NativeWorkspace

/// A local, offline copy. Only the user chooses whether it leaves the app.
public struct ProjectBackup: Identifiable, Sendable {
    // A UUID directory may contain multiple local archives.
    public var id: String { directoryID + "/" + url.lastPathComponent }
    fileprivate let directoryID: String
    public let name: String
    public let url: URL
    public let created: Date
    public let size: Int64

    fileprivate init(directoryID: String, file: URL) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let bytes = values.fileSize,
              let date = values.creationDate, file.pathExtension == "dshbackup" else { throw AppError("BACKUP_INVALID") }
        self.directoryID = directoryID
        name = file.deletingPathExtension().lastPathComponent
        url = file
        created = date
        size = Int64(bytes)
    }
}

/// A change is already visible, but its directory entry was not confirmed
/// durable. Retrying the whole operation can create an unwanted second copy.
public enum BackupSyncWarning: Error {
    case saved
    case restored(AppProject)
    case removed
}

private struct Settings: Codable {
    let pluginEnabled: Bool
}

private func archiveOperation<T>(_ body: () throws -> T) throws -> T {
    do { return try body() }
    catch is DecodingError { throw AppError("BACKUP_INVALID") }
    catch WorkspaceError.pathRefused("READ_TOO_LARGE") { throw AppError("BACKUP_TOO_LARGE") }
    catch WorkspaceError.pathRefused { throw AppError("BACKUP_INVALID") }
    catch let error as WorkspaceArchive.Failure {
        switch error {
        case .busy: throw AppError("WORKSPACE_LEASE_BUSY")
        case .unknownWriter: throw AppError("WRITER_UNKNOWN")
        case .incompleteDraft: throw AppError("BACKUP_DRAFT_INCOMPLETE")
        case .unsupported: throw AppError("BACKUP_UNSUPPORTED")
        case .invalid: throw AppError("BACKUP_INVALID")
        case .changed: throw AppError("BACKUP_CHANGED")
        case .tooLarge: throw AppError("BACKUP_TOO_LARGE")
        case .io: throw AppError("BACKUP_IO")
        }
    }
}

extension ProjectRegistry {
    private var backupRoot: URL { URL(fileURLWithPath: root).appendingPathComponent("backups", isDirectory: true) }

    /// Only complete directories become visible. The caller updates its live
    /// index at rename time, even when syncing the final name fails.
    func publishArchiveDirectory(_ staging: String, to path: String, warning: BackupSyncWarning,
                                 onPublish: () -> Void = {}) throws {
        try fullSyncDirectory(staging)
        try fullSyncDirectory(root) // projects/ or backups/ may itself be new
        try archiveFault?(FaultPoint(.archive, .beforeRename))
        try Task.checkCancellation()
        guard renameatx_np(AT_FDCWD, staging, AT_FDCWD, path, UInt32(RENAME_EXCL)) == 0 else {
            throw AppError("BACKUP_IO")
        }
        onPublish()
        do {
            try archiveFault?(FaultPoint(.archive, .afterRename))
            try fullSyncDirectory((path as NSString).deletingLastPathComponent)
        } catch {
            throw warning
        }
    }

    /// One advisory lock per staging tree. A newly opened registry can reclaim
    /// a terminated process's work, but never touches another active copy.
    private func lockStaging(_ path: String) -> Int32 {
        open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
    }

    private func createStaging(_ path: String) throws -> Int32 {
        guard mkdir(path, 0o700) == 0 else { throw AppError("BACKUP_IO") }
        let fd = lockStaging(path)
        guard fd >= 0 else { throw AppError("BACKUP_IO") }
        return fd
    }

    public func discardInterruptedBackups() {
        let files = FileManager.default
        for (path, prefix) in [(backupRoot.path, ".building-"), (root + "/projects", ".restore-")] {
            guard let attributes = try? files.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeDirectory,
                  let names = try? files.contentsOfDirectory(atPath: path) else { continue }
            for name in names where name.hasPrefix(prefix) {
                let suffix = String(name.dropFirst(prefix.count))
                guard UUID(uuidString: suffix)?.uuidString == suffix else { continue }
                let staging = path + "/" + name
                let fd = lockStaging(staging)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                try? files.removeItem(atPath: staging)
            }
        }
    }

    public func backups() throws -> [ProjectBackup] {
        try backupListing().copies
    }

    /// Count each inaccessible UUID directory once and each unreadable archive
    /// in a readable directory separately. Contents are verified at restoration.
    public func backupListing() throws -> (copies: [ProjectBackup], unreadableCount: Int) {
        let files = FileManager.default
        do {
            let attributes = try files.attributesOfItem(atPath: backupRoot.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw AppError("BACKUP_IO") }
        } catch CocoaError.fileReadNoSuchFile {
            return ([], 0) // The first local backup creates this directory.
        }
        var result: [ProjectBackup] = []
        var unreadableCount = 0
        for folder in try files.contentsOfDirectory(at: backupRoot, includingPropertiesForKeys: nil) {
            let id = folder.lastPathComponent
            guard UUID(uuidString: id) != nil else { continue }
            guard let flags = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  flags.isDirectory == true, flags.isSymbolicLink != true,
                  let entries = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                               options: .skipsHiddenFiles) else {
                unreadableCount += 1
                continue
            }
            // Enumeration can expand an ancestor alias such as /var. Keep the
            // registry's original path so deletion can require the exact parent.
            let parent = backupRoot.appendingPathComponent(id, isDirectory: true)
            for entry in entries where entry.pathExtension == "dshbackup" {
                let file = parent.appendingPathComponent(entry.lastPathComponent, isDirectory: false)
                guard let copy = try? ProjectBackup(directoryID: id, file: file),
                      files.isReadableFile(atPath: file.path) else {
                    unreadableCount += 1
                    continue
                }
                result.append(copy)
            }
        }
        return (result.sorted { $0.created > $1.created }, unreadableCount)
    }

    /// Delete exactly the selected local file, never a user-selected provider URL.
    public func deleteBackup(_ backup: ProjectBackup) throws {
        let parent = backupRoot.appendingPathComponent(backup.directoryID, isDirectory: true)
        try Task.checkCancellation()
        guard UUID(uuidString: backup.directoryID) != nil, backup.url.deletingLastPathComponent() == parent,
              unlink(backup.url.path) == 0 else { throw AppError("BACKUP_DELETE_FAILED") }
        do {
            try archiveFault?(FaultPoint(.archive, .beforeSync))
            try fullSyncDirectory(parent.path)
            if rmdir(parent.path) == 0 { try fullSyncDirectory(backupRoot.path) }
        } catch { throw BackupSyncWarning.removed }
    }

    func makeBackup(_ project: AppProject, store: WorkspaceStore) throws -> ProjectBackup {
        let files = FileManager.default
        let id = UUID().uuidString
        let building = backupRoot.appendingPathComponent(".building-" + id, isDirectory: true)
        let destination = backupRoot.appendingPathComponent(id, isDirectory: true)
        try files.createDirectory(at: backupRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = try createStaging(building.path)
        defer { try? files.removeItem(at: building); close(lock) }
        let filename = project.name + ".dshbackup"
        let metadata = try JSONEncoder().encode(Settings(pluginEnabled: project.pluginEnabled))
        try archiveOperation {
            try WorkspaceArchive.write(store, to: building.appendingPathComponent(filename), metadata: metadata)
        }
        try publishArchiveDirectory(building.path, to: destination.path, warning: .saved)
        do { return try ProjectBackup(directoryID: id, file: destination.appendingPathComponent(filename)) }
        catch { throw BackupSyncWarning.saved }
    }

    /// Prepare a fresh root off the registry's visible path. Never adopt a
    /// project identifier, guest state or journal supplied by an archive.
    public func restoreBackup(from url: URL, as name: String) throws -> AppProject {
        let id = UUID().uuidString
        let name = try newProjectName(name, id: id)
        let temp = root + "/projects/.restore-" + id
        let lock = try createStaging(temp)
        defer { try? FileManager.default.removeItem(atPath: temp); close(lock) }
        let workspace = temp + "/workspace"
        let settings = try archiveOperation {
            let metadata = try WorkspaceArchive.restore(from: url, in: temp)
            return try JSONDecoder().decode(Settings.self, from: metadata)
        }
        let project = AppProject(id: id, name: name, pluginEnabled: settings.pluginEnabled)
        guard chmod(workspace, project.pluginEnabled ? 0o755 : 0o700) == 0 else { throw AppError("BACKUP_IO") }
        try fullSyncDirectory(workspace)
        try Self.durableWrite(try JSONEncoder().encode(project), to: temp + "/project.json")
        try Task.checkCancellation()
        try publishRestored(project, from: temp)
        return project
    }
}
