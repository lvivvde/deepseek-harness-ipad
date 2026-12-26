import CryptoKit
import Darwin
import Foundation
import os

/// A single workspace, never the app container, journal or guest. Only a new,
/// private staging directory can become the destination of a restore.
public enum WorkspaceArchive {
    public enum Failure: Error, Equatable {
        case busy, unknownWriter, incompleteDraft, unsupported, invalid, changed, tooLarge, io
    }

    private static let magic = Data("DSHPRJ01".utf8)
    private static let chunk = 128 * 1024
    private static let draftLimit = 16 * 1024 * 1024

    private struct Item: Codable {
        enum Kind: String, Codable { case folder, file, link, draft }
        let kind: Kind
        let path: RelativePath
        let mode: mode_t
        let size: Int
        var status: Draft.Status?

        func check() throws {
            guard path.bytes.count <= 4096, path.components.count <= 128,
                  path.components.allSatisfy({ $0.count <= 255 }) else { throw Failure.tooLarge }
            try path.validate()
            guard mode <= 0o777, size >= 0 else { throw Failure.invalid }
        }
    }

    /// Little-endian lengths frame the opaque project header and each record.
    /// Only the metadata is JSON. File bytes flow directly to and from disk.
    private final class Stream {
        let fd: Int32
        var digest = SHA256()
        // Bound memory used by the restored workspace index. Bulk file bytes
        // are uncompressed, transferred in chunks, and do not count as metadata.
        private var framesLeft = 100_000 + 2
        private var metadataLeft = 32 * 1024 * 1024

        private func charge(_ count: Int) throws {
            guard framesLeft > 0, count <= 65536, count <= metadataLeft else { throw Failure.tooLarge }
            framesLeft -= 1
            metadataLeft -= count
        }

        init(_ url: URL, writing: Bool) throws {
            guard url.isFileURL else { throw Failure.invalid }
            let flags = O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | (writing ? O_CREAT | O_EXCL | O_WRONLY : O_RDONLY)
            fd = url.withUnsafeFileSystemRepresentation { path in
                path.map { Darwin.open($0, flags, 0o600) } ?? -1
            }
            guard fd >= 0 else { throw Failure.io }
            var status = stat()
            guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
                throw Failure.invalid
            }
        }
        deinit { if fd >= 0 { close(fd) } }

        func write(_ data: Data) throws {
            try Task.checkCancellation()
            try writeAll(fd, data)
            digest.update(data: data)
        }
        func read(_ size: Int) throws -> Data {
            try Task.checkCancellation()
            let data = try bytes(fd, size)
            digest.update(data: data)
            return data
        }
        func frame(_ data: Data) throws {
            try charge(data.count)
            try write(withUnsafeBytes(of: UInt32(data.count).littleEndian) { Data($0) })
            try write(data)
        }
        func next() throws -> Data {
            let size = try read(4).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
            try charge(size)
            return try read(size)
        }
    }

    private static func bytes(_ fd: Int32, _ size: Int) throws -> Data {
        var data = Data(count: size)
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            var position = 0
            while position < size {
                let count = Darwin.read(fd, buffer.baseAddress! + position, size - position)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Failure.invalid }
                position += count
            }
        }
        return data
    }

    /// Call inside ProjectGateway.withStore. Do not grant or clear a lease.
    public static func write(_ store: WorkspaceStore, to url: URL, metadata: Data) throws {
        if let lease = store.lease { throw lease.state == .active ? Failure.busy : Failure.unknownWriter }
        let out = try Stream(url, writing: true)
        try out.write(magic)
        try out.frame(metadata)
        let root = open(store.files.root, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw Failure.io }
        defer { close(root) }
        try pack(store.files, root, RelativePath(bytes: []), out)
        let drafts = WorkspaceFiles(root: store.stateDirectory + "/drafts")
        for draft in store.draftList {
            guard draft.status != .missing, draft.status != .held else { throw Failure.incompleteDraft }
            let source = RelativePath(draft.id)
            try source.validate()
            guard source.components.count == 1 else { throw Failure.incompleteDraft }
            let data = try drafts.readData(source, limit: draftLimit)
            guard sha256(data) == draft.sha256 else { throw Failure.incompleteDraft }
            let item = Item(kind: .draft, path: draft.path, mode: 0, size: data.count, status: draft.status)
            try item.check()
            try out.frame(JSONEncoder().encode(item))
            try out.write(data)
        }
        try out.frame(Data())
        try writeAll(out.fd, Data(out.digest.finalize()))
        try fullSync(out.fd)
    }

    /// Package managers often link .bin/x to ../pkg/x. Permit initial
    /// climbs within the project, never a climb through another symlink.
    private static func checkTarget(_ target: Data, at path: RelativePath) throws {
        guard !target.isEmpty, target.first != 47, !target.contains(0), target.count < PATH_MAX else {
            throw Failure.unsupported
        }
        var climbs = path.components.count - 1
        for part in target.split(separator: 47) {
            if part.elementsEqual([46]) { continue }
            if part.elementsEqual([46, 46]) {
                guard climbs > 0 else { throw Failure.unsupported }
                climbs -= 1
            } else {
                climbs = 0
            }
        }
    }

    private static func pack(_ files: WorkspaceFiles, _ parent: Int32, _ prefix: RelativePath, _ out: Stream) throws {
        for name in try files.names(parent) {
            if prefix.bytes.isEmpty && WorkspaceFiles.reservedRootNames.contains(name) { continue }
            if name.starts(with: WorkspaceFiles.temporaryPrefix) { continue }
            let path = prefix.appending(name)
            var st = stat()
            guard withCName(name, { fstatat(parent, $0, &st, AT_SYMLINK_NOFOLLOW) }) == 0 else { throw Failure.changed }
            if st.st_mode & S_IFMT == S_IFLNK {
                var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
                let length = withCName(name) { readlinkat(parent, $0, &buffer, Int(PATH_MAX)) }
                guard length > 0 else { throw Failure.io }
                let target = buffer.withUnsafeBytes { Data($0.prefix(length)) }
                try checkTarget(target, at: path)
                let item = Item(kind: .link, path: path, mode: 0, size: length)
                try item.check()
                try out.frame(JSONEncoder().encode(item))
                try out.write(target)
                continue
            }
            let directory = st.st_mode & S_IFMT == S_IFDIR
            guard directory || st.st_mode & S_IFMT == S_IFREG else { throw Failure.unsupported }
            let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (directory ? O_DIRECTORY : 0)
            let fd = withCName(name) { openat(parent, $0, flags) }
            guard fd >= 0 else { throw Failure.io }
            defer { close(fd) }
            var opened = stat()
            guard fstat(fd, &opened) == 0, opened.st_dev == st.st_dev, opened.st_ino == st.st_ino,
                  opened.st_mode == st.st_mode else { throw Failure.changed }
            let item = Item(kind: directory ? .folder : .file, path: path,
                            mode: st.st_mode & 0o777, size: directory ? 0 : Int(opened.st_size))
            try item.check()
            try out.frame(JSONEncoder().encode(item))
            if directory {
                try pack(files, fd, path, out)
            } else {
                var left = item.size
                while left > 0 {
                    let n = min(left, chunk)
                    try out.write(bytes(fd, n))
                    left -= n
                }
                var final = stat()
                guard fstat(fd, &final) == 0, final.st_size == opened.st_size,
                      final.st_ctimespec.tv_sec == opened.st_ctimespec.tv_sec,
                      final.st_ctimespec.tv_nsec == opened.st_ctimespec.tv_nsec else { throw Failure.changed }
            }
        }
    }

    /// Keep a small bound on open descriptors. Each file gets a full flush,
    /// including the last partial batch, before the project is published.
    private static func flush(_ files: inout [Int32]) throws {
        guard !files.isEmpty else { return }
        let batch = files
        files.removeAll()
        let failed = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.concurrentPerform(iterations: batch.count) { index in
            let fd = batch[index]
            defer { close(fd) }
            do { try fullSync(fd) }
            catch { failed.withLock { $0 = true } }
        }
        if failed.withLock({ $0 }) { throw Failure.io }
    }

    public static func restore(from url: URL, in staging: String) throws -> Data {
        let input = try Stream(url, writing: false)
        guard try input.read(magic.count) == magic else { throw Failure.invalid }
        let metadata = try input.next()
        let workspace = staging + "/workspace"
        let state = staging + "/state"
        guard mkdir(workspace, 0o700) == 0, mkdir(state, 0o700) == 0 else { throw Failure.io }
        let root = try openDirectory(workspace)
        defer { close(root) }
        let files = WorkspaceFiles(root: workspace)
        var folders: [Item] = []
        var unsynced: [Int32] = []
        defer { for fd in unsynced { close(fd) } }
        var recovered: WorkspaceStore?
        while true {
            let frame = try input.next()
            if frame.isEmpty { break }
            let item = try JSONDecoder().decode(Item.self, from: frame)
            try item.check()
            if item.kind == .draft {
                try flush(&unsynced)
                guard let status = item.status, item.size <= draftLimit else { throw Failure.invalid }
                let store = try recovered ?? WorkspaceStore(workspace: workspace, state: state)
                recovered = store
                try store.importDraft(item.path, input.read(item.size), status: status)
                continue
            }
            guard recovered == nil, item.status == nil else { throw Failure.invalid }
            guard let (parent, name) = try files.openParent(item.path, create: false) else { throw Failure.invalid }
            defer { close(parent) }
            if item.kind == .link {
                guard item.size < PATH_MAX else { throw Failure.invalid }
                let target = try input.read(item.size)
                try checkTarget(target, at: item.path)
                let result = withCName(Array(target)) { pointer in withCName(name) { symlinkat(pointer, parent, $0) } }
                guard result == 0 else { throw Failure.io }
                continue
            }
            if item.kind == .folder {
                guard item.size == 0, withCName(name, { mkdirat(parent, $0, 0o700) }) == 0 else { throw Failure.invalid }
                folders.append(item)
                continue
            }
            let fd = withCName(name) { openat(parent, $0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }
            guard fd >= 0 else { throw Failure.io }
            unsynced.append(fd)
            var left = item.size
            while left > 0 {
                let n = min(left, chunk)
                try writeAll(fd, input.read(n))
                left -= n
            }
            guard fchmod(fd, item.mode) == 0 else { throw Failure.io }
            if unsynced.count == 32 { try flush(&unsynced) }
        }
        try flush(&unsynced)
        var extra: UInt8 = 0
        guard try bytes(input.fd, 32) == Data(input.digest.finalize()), Darwin.read(input.fd, &extra, 1) == 0 else {
            throw Failure.invalid
        }
        // Delay read-only directory modes until after their children are in place.
        for item in folders.reversed() {
            try Task.checkCancellation()
            guard let (parent, name) = try files.openParent(item.path, create: false) else { throw Failure.invalid }
            defer { close(parent) }
            let fd = withCName(name) { openat(parent, $0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW) }
            guard fd >= 0 else { throw Failure.io }
            defer { close(fd) }
            guard fchmod(fd, item.mode) == 0 else { throw Failure.io }
            try fullSync(fd)
        }
        try fullSyncDirectory(state)
        try fullSync(root)
        return metadata
    }
}
