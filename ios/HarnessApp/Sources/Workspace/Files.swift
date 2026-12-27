import CryptoKit
import Darwin
import Foundation
import os

func withCName<T>(_ bytes: [UInt8], _ body: (UnsafePointer<CChar>) throws -> T) rethrows -> T {
    var terminated = bytes; terminated.append(0)
    return try terminated.withUnsafeBufferPointer { buffer in
        try buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { try body($0) }
    }
}

/// Durable on Darwin storage: plain fsync hands data to the drive but does not flush its cache,
/// so a power loss can still drop or reorder it. F_FULLFSYNC asks the drive to flush; it fails on
/// file systems that do not support it, and then fsync is the best remaining guarantee. Any other
/// F_FULLFSYNC error (EIO) is a failed sync and is reported, not papered over by fsync.
func fullSync(_ descriptor: Int32) throws {
    if fcntl(descriptor, F_FULLFSYNC) == 0 { return }
    let code = errno
    guard code == ENOTSUP || code == EINVAL || code == ENOTTY else { throw WorkspaceError.io("F_FULLFSYNC", code) }
    if fsync(descriptor) != 0 { throw WorkspaceError.io("fsync", errno) }
}

/// Confirm a directory entry created or renamed in the App's private store.
package func fullSyncDirectory(_ path: String) throws {
    let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw WorkspaceError.io("directory", errno) }
    defer { close(fd) }
    try fullSync(fd)
}

func writeAll(_ descriptor: Int32, _ data: Data) throws {
    try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        var offset = 0
        while offset < raw.count {
            let written = Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
            if written < 0 { if errno == EINTR { continue }; throw WorkspaceError.io("write", errno) }
            offset += written
        }
    }
}

func openDirectory(_ path: String) throws -> Int32 {
    let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard descriptor >= 0 else { throw WorkspaceError.io("open", errno) }
    return descriptor
}

/// Atomically replace `name` in `directory`: O_EXCL temporary `temporary`, full sync, rename,
/// directory sync. An interruption at any stage leaves the previous `name` intact.
/// With `keepPrevious`, an existing `name` is swapped rather than replaced: the previous file stays
/// under `temporary` until the caller drops it or swaps it back (`restorePrevious`).
func atomicReplace(directory: Int32, name: [UInt8], temporary: [UInt8], data: Data, mode: mode_t?,
                   site: FaultPoint.Site, fault: FaultHook?, keepPrevious: Bool = false) throws {
    try fault?(FaultPoint(site, .beforeTemp))
    let descriptor = withCName(temporary) { openat(directory, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644) }
    guard descriptor >= 0 else { throw WorkspaceError.io("openat", errno) }
    do {
        let half = data.count / 2
        try writeAll(descriptor, data.prefix(half))
        try fault?(FaultPoint(site, .halfWritten))
        try writeAll(descriptor, data.dropFirst(half))
        if let mode, fchmod(descriptor, mode) != 0 { throw WorkspaceError.io("fchmod", errno) }
        try fault?(FaultPoint(site, .beforeSync))
        try fullSync(descriptor)
    } catch {
        close(descriptor); _ = withCName(temporary) { unlinkat(directory, $0, 0) }; throw error
    }
    close(descriptor)
    do { try fault?(FaultPoint(site, .beforeRename)) } catch { _ = withCName(temporary) { unlinkat(directory, $0, 0) }; throw error }
    var renamed = withCName(temporary) { from in
        withCName(name) { to in keepPrevious ? renameatx_np(directory, from, directory, to, UInt32(RENAME_SWAP)) : -1 }
    }
    if renamed != 0 && (!keepPrevious || errno == ENOENT || errno == ENOTSUP) {
        renamed = withCName(temporary) { from in withCName(name) { to in renameat(directory, from, directory, to) } }
    }
    guard renamed == 0 else {
        let code = errno; _ = withCName(temporary) { unlinkat(directory, $0, 0) }; throw WorkspaceError.io("renameat", code)
    }
    try fullSync(directory)
    try fault?(FaultPoint(site, .afterRename))
}

/// One durable file outside the workspace store (a registry record, the guest identity, a checkpoint):
/// the store's own replace, so it gets the full sync and a `.dsh-tmp-` temporary the scan treats as residue.
public func durableReplace(_ path: String, _ data: Data, mode: mode_t, fault: FaultHook? = nil) throws {
    let directory = try openDirectory((path as NSString).deletingLastPathComponent)
    defer { close(directory) }
    try atomicReplace(directory: directory, name: Array((path as NSString).lastPathComponent.utf8), temporary: temporaryName(),
                      data: data, mode: mode, site: .checkpoint, fault: fault)
}

func temporaryName(_ suffix: String = UUID().uuidString.lowercased()) -> [UInt8] { WorkspaceFiles.temporaryPrefix + Array(suffix.utf8) }

/// POSIX view of the native workspace. Every walk is relative to directory descriptors with
/// O_NOFOLLOW, so a symlinked parent cannot redirect a native write outside the workspace, and
/// special files (FIFO, socket, device) are fingerprinted from lstat without being opened.
public final class WorkspaceFiles: Sendable {
    public static let identity = Array(".dsh-identity".utf8)
    /// The guest agent's copy of the project identity and the per-boot mount-check sentinel.
    public static let guestIdentity = Array(".plan500-identity".utf8)
    public static let mountCheck = Array(".dsh-mount-check".utf8)
    /// Workspace-root names the store and the Linux plugin own; never part of the user's files.
    public static let reservedRootNames: Set<[UInt8]> = [identity, guestIdentity, mountCheck]
    public static let temporaryPrefix = Array(".dsh-tmp-".utf8)
    public let root: String

    public init(root: String) { self.root = root }

    /// Opens the parent directory of `path` and returns it with the leaf name. Returns nil when a
    /// parent is missing and `create` is false. A symlinked or non-directory parent is refused.
    func openParent(_ path: RelativePath, create: Bool) throws -> (Int32, [UInt8])? {
        var directory = try openDirectory(root)
        let components = path.components
        for component in components.dropLast() {
            var next = withCName(component) { openat(directory, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            if next < 0 && errno == ENOENT && create {
                if withCName(component, { mkdirat(directory, $0, 0o755) }) != 0 {
                    if errno != EEXIST { let code = errno; close(directory); throw WorkspaceError.io("mkdirat", code) }
                } else {
                    do { try fullSync(directory) } catch { close(directory); throw error }
                }
                next = withCName(component) { openat(directory, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            }
            let code = errno
            close(directory)
            if next < 0 {
                if code == ENOENT { return nil }
                if code == ELOOP || code == ENOTDIR { throw WorkspaceError.pathRefused("PATH_REFUSED") }
                throw WorkspaceError.io("openat", code)
            }
            directory = next
        }
        return (directory, components.last!)
    }

    /// Fingerprint of one entry, or nil when it does not exist.
    public func fingerprint(_ path: RelativePath) throws -> String? {
        guard let (directory, name) = try openParent(path, create: false) else { return nil }
        defer { close(directory) }
        var buffer: [UInt8] = []
        return try fingerprint(directory: directory, name: name, buffer: &buffer)
    }

    private enum Traversal { case adaptive, worker, serial }

    private static func descriptorLimit(_ code: Int32) -> Bool { code == EMFILE || code == ENFILE }

    private func unavailable(_ code: Int32, _ traversal: Traversal) throws -> String {
        if traversal == .worker && Self.descriptorLimit(code) { throw WorkspaceError.io("openat", code) }
        return "U:\(code)"
    }

    private func fingerprint(directory: Int32, name: [UInt8], buffer: inout [UInt8],
                             traversal: Traversal = .serial) throws -> String? {
        var status = stat()
        if withCName(name, { fstatat(directory, $0, &status, AT_SYMLINK_NOFOLLOW) }) != 0 {
            if errno == ENOENT { return nil }
            return "U:\(errno)"
        }
        let mode = String(status.st_mode & 0o777, radix: 8)
        switch status.st_mode & S_IFMT {
        case S_IFLNK:
            var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
            let length = withCName(name) { cName in
                buffer.withUnsafeMutableBufferPointer { out in
                    out.baseAddress!.withMemoryRebound(to: CChar.self, capacity: out.count) { readlinkat(directory, cName, $0, out.count) }
                }
            }
            return length < 0 ? "U:\(errno)" : "L:" + hex(buffer[0..<length])
        case S_IFREG:
            let descriptor = withCName(name) { openat(directory, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
            if descriptor < 0 { return errno == ENOENT ? nil : try unavailable(errno, traversal) }
            defer { close(descriptor) }
            var opened = stat()
            guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG else { return "S:raced:\(mode)" }
            var hasher = SHA256()
            if buffer.isEmpty { buffer = [UInt8](repeating: 0, count: 1 << 16) }
            while true {
                let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress!, $0.count) }
                if count < 0 { if errno == EINTR { continue }; return "U:\(errno)" }
                if count == 0 { break }
                buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<count])) }
            }
            return Self.fileFingerprint(digest: hex(hasher.finalize()), mode: opened.st_mode & 0o777)
        case S_IFDIR: return "D"
        case S_IFIFO: return "S:fifo:\(mode)"
        case S_IFSOCK: return "S:socket:\(mode)"
        case S_IFCHR: return "S:char:\(mode)"
        case S_IFBLK: return "S:block:\(mode)"
        default: return "S:other:\(mode)"
        }
    }

    static func fileFingerprint(digest: String, mode: mode_t) -> String { "F:" + digest + ":" + String(mode, radix: 8) }
    static func mode(of fingerprint: String?) -> mode_t? {
        guard let fingerprint, fingerprint.hasPrefix("F:"), let last = fingerprint.split(separator: ":").last else { return nil }
        return mode_t(last, radix: 8)
    }

    func names(_ directory: Int32) throws -> [[UInt8]] { try listing(directory).names }

    private func listing(_ directory: Int32, groupFolders: Bool = false) throws -> (names: [[UInt8]], folderCount: Int) {
        let copy = dup(directory)
        guard copy >= 0 else { throw WorkspaceError.io("dup", errno) }
        guard let stream = fdopendir(copy) else { let code = errno; close(copy); throw WorkspaceError.io("fdopendir", code) }
        defer { closedir(stream) }
        var found: [[UInt8]] = [], folderCount = 0
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw WorkspaceError.io("readdir", errno) }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { Array($0.prefix(length)) }
            if name == [0x2E] || name == [0x2E, 0x2E] { continue }
            found.append(name)
            if groupFolders && entry.pointee.d_type == DT_DIR {
                found.swapAt(folderCount, found.count - 1)
                folderCount += 1
            }
        }
        return (found, folderCount)
    }

    /// Every non-directory entry (files, symlinks including symlinked directories, special files),
    /// keyed by exact bytes. Empty directories and the store's own temporaries are not tracked.
    public func scan() throws -> [RelativePath: String] { try inventory().found }

    /// Store temporaries left anywhere in the workspace by an interrupted write.
    public func temporaries() throws -> [RelativePath] { try inventory().temporaries.sorted() }

    private struct Scan {
        var found: [RelativePath: String] = [:]
        var temporaries: [RelativePath] = []
        var buffer: [UInt8] = []
    }

    private struct Directory {
        let descriptor: Int32
        let prefix: RelativePath
        var entries: ArraySlice<[UInt8]>
        var folderCount = 0

        // d_type guides scheduling only. Visit a few subdirectories first so
        // their contents can split. A wide directory can split immediately.
        var shouldSplit: Bool {
            let minimum = 16
            return entries.count >= minimum && (folderCount >= minimum || entries.startIndex >= folderCount)
        }
    }

    /// Both results belong to the same directory walk. Do not reuse them across writes.
    func inventory() throws -> (found: [RelativePath: String], temporaries: [RelativePath]) {
        let directory = try openDirectory(root)
        defer { close(directory) }
        let contents = try listing(directory, groupFolders: true)
        let root = Directory(descriptor: directory, prefix: RelativePath(bytes: []),
                             entries: contents.names[...], folderCount: contents.folderCount)
        let scan = try walk(root, traversal: .adaptive)
        return (scan.found, scan.temporaries)
    }

    /// Use an explicit directory stack so a deep tree cannot exhaust a worker's stack.
    /// The caller owns the starting descriptor. Each reader owns all of its descendants.
    private func walk(_ start: Directory, traversal: Traversal) throws -> Scan {
        var scan = Scan()
        var stack = [start]
        defer { for pending in stack.dropFirst() { close(pending.descriptor) } }
        while !stack.isEmpty {
            let index = stack.count - 1
            let directory = stack[index].descriptor
            if traversal == .adaptive, stack[index].shouldSplit {
                var parts = try split(stack[index])
                scan.found.reserveCapacity(scan.found.count + parts.reduce(0) { $0 + $1.found.count })
                while let part = parts.popLast() {
                    scan.found.merge(part.found) { _, value in value }
                    scan.temporaries += part.temporaries
                }
                stack[index].entries = []
            }
            guard let name = stack[index].entries.popFirst() else {
                if index > 0 { close(directory) }
                stack.removeLast()
                continue
            }
            let prefix = stack[index].prefix
            let path = prefix.appending(name)
            if name.starts(with: Self.temporaryPrefix) { scan.temporaries.append(path); continue }
            if prefix.bytes.isEmpty && Self.reservedRootNames.contains(name) { continue }
            guard let value = try fingerprint(directory: directory, name: name, buffer: &scan.buffer,
                                              traversal: traversal) else { continue }
            if value != "D" { scan.found[path] = value; continue }
            let child = withCName(name) { openat(directory, $0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            if child < 0 { scan.found[path] = try unavailable(errno, traversal); continue }
            stack.append(Directory(descriptor: child, prefix: path, entries: []))
            let contents = try listing(child, groupFolders: traversal == .adaptive)
            stack[index + 1].entries = contents.names[...]
            stack[index + 1].folderCount = contents.folderCount
        }
        return scan
    }

    /// Workers never split again. Join all readers before closing the shared directory.
    private func split(_ directory: Directory) throws -> [Scan] {
        let workers = 3
        let parts = OSAllocatedUnfairLock(initialState: [Result<Scan, Error>]())
        DispatchQueue.concurrentPerform(iterations: workers) { index in
            let entries = directory.entries
            let lower = entries.startIndex + entries.count * index / workers
            let upper = entries.startIndex + entries.count * (index + 1) / workers
            var part = directory
            part.entries = entries[lower..<upper]
            let result = Result { try walk(part, traversal: .worker) }
            parts.withLock { $0.append(result) }
        }
        do {
            return try parts.withLock { results in
                defer { results.removeAll() }
                return try results.map { try $0.get() }
            }
        } catch WorkspaceError.io(_, let code) where Self.descriptorLimit(code) {
            // Concurrent descent may exhaust the process file limit. Discard
            // the entire batch and retry serially before publishing versions.
            return [try walk(directory, traversal: .serial)]
        }
    }

    /// Bounded regular-file read without following a leaf or parent symlink.
    public func readData(_ path: RelativePath, limit: Int = 8 << 20) throws -> Data {
        guard let (directory, name) = try openParent(path, create: false) else { throw WorkspaceError.io("read", ENOENT) }
        defer { close(directory) }
        let descriptor = withCName(name) { openat(directory, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard descriptor >= 0 else { throw WorkspaceError.io("openat", errno) }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw WorkspaceError.pathRefused("NOT_REGULAR") }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress!, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw WorkspaceError.io("read", errno) }
            if count == 0 { return data }
            guard data.count + count <= limit else { throw WorkspaceError.pathRefused("READ_TOO_LARGE") }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    /// Atomic replace of a regular file through the caller-chosen temporary name. The previous file
    /// stays under `temporary` until `dropPrevious` or `restorePrevious` settles the write.
    func write(_ path: RelativePath, _ data: Data, mode: mode_t?, temporary: [UInt8], fault: FaultHook?) throws {
        guard let (directory, name) = try openParent(path, create: true) else { throw WorkspaceError.io("openParent", ENOENT) }
        defer { close(directory) }
        try atomicReplace(directory: directory, name: name, temporary: temporary, data: data, mode: mode,
                          site: .workspace, fault: fault, keepPrevious: true)
    }

    /// The write is committed: the previous file kept under `temporary` is no longer needed.
    func dropPrevious(_ temporary: RelativePath) {
        guard let (directory, name) = try? openParent(temporary, create: false) else { return }
        defer { close(directory) }
        _ = withCName(name) { unlinkat(directory, $0, 0) }
    }

    /// Undoes a write that landed but could not be committed: the previous file (or no file, when
    /// there was none) goes back under `path`, and the new bytes are discarded.
    func restorePrevious(_ path: RelativePath, temporary: RelativePath) throws {
        guard let (directory, name) = try openParent(path, create: false) else { return }
        defer { close(directory) }
        let leaf = temporary.components.last!
        let swapped = withCName(leaf) { from in withCName(name) { to in renameatx_np(directory, from, directory, to, UInt32(RENAME_SWAP)) } }
        if swapped != 0 && errno != ENOENT { throw WorkspaceError.io("renameatx_np", errno) }
        // After the swap the temporary holds the new bytes; without a previous file the new bytes are under `name`.
        let discard = swapped == 0 ? leaf : name
        if withCName(discard, { unlinkat(directory, $0, 0) }) != 0 && errno != ENOENT { throw WorkspaceError.io("unlinkat", errno) }
        try fullSync(directory)
    }

    /// Moves a store temporary out of the workspace (same volume) so Linux never sees it.
    func moveOut(_ path: RelativePath, to destination: String) throws {
        guard let (directory, name) = try openParent(path, create: false) else { return }
        defer { close(directory) }
        let moved = withCName(name) { from in renameat(directory, from, AT_FDCWD, destination) }
        if moved != 0 && errno != ENOENT { throw WorkspaceError.io("renameat", errno) }
        try fullSync(directory)
    }
}
