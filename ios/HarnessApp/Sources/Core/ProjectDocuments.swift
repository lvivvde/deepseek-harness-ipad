import Darwin
import Foundation
import NativeTools
import NativeWorkspace

/// A small text editor over the same store as ctx.fs. No second copy of the workspace,
/// absolute paths, raw filesystem writes, or last-writer-wins saves.
public struct ProjectDocuments: Sendable {
    public struct Entry: Hashable, Identifiable, Sendable {
        public enum Kind: Sendable { case folder, file, other }
        public let path, name: String
        public let kind: Kind
        public let size: Int?
        public var id: String { path }
    }

    public struct Document: Sendable, Identifiable {
        public let path, text: String
        fileprivate let project, version: String
        public var id: String { path }
    }

    public struct FileDraft: Sendable, Identifiable {
        public let id: String
        public let status: Draft.Status
        fileprivate let source: RelativePath
        fileprivate let project: String

        public var path: String { source.description }
        public var exportName: String {
            let prefix = "草稿-\(id.prefix(8))"
            guard let leaf = source.components.last, let name = RelativePath(bytes: leaf).text,
                  !name.isEmpty, !name.unicodeScalars.contains(":"),
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  prefix.utf8.count + 1 + leaf.count <= 255 else { return prefix }
            return prefix + "-" + name
        }
    }

    public struct DraftCopy: Sendable {
        public enum Preview: Equatable, Sendable { case text(String), binary, tooLarge }
        public let bytes: Data
        public let preview: Preview
    }

    public static let limit = 512 * 1024
    let id: String
    let tools: ProjectTools

    public func list(_ directory: String = "") throws -> [Entry] {
        try tools.withFiles { files in
            let path = directory.isEmpty ? files.mountPoint : try checked(directory, files)
            return try files.list(path).map { item in
                let child = directory.isEmpty ? item.name : directory + "/" + item.name
                let kind: Entry.Kind
                if !item.target.utf8.elementsEqual((files.mountPoint + "/" + child).utf8) { kind = .other }
                else if item.type == .directory { kind = .folder }
                else { kind = item.type == .file ? .file : .other }
                return Entry(path: child, name: item.name, kind: kind, size: item.size)
            }.sorted { lhs, rhs in
                if (lhs.kind == .folder) != (rhs.kind == .folder) { return lhs.kind == .folder }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    public func read(_ path: String) throws -> Document {
        try tools.withFiles { files in
            let (bytes, version) = try files.read(checked(path, files), limit: Self.limit)
            return try Document(path: path, text: Self.decode(bytes), project: id, version: version)
        }
    }

    /// Metadata only, newest first. A held write may still be applied by the lease owner.
    public func fileDrafts() -> [FileDraft] {
        let drafts = tools.gateway.withStore { $0.draftList }
        return drafts.reversed().compactMap { draft in
            guard draft.status == .conflict || draft.status == .recovered else { return nil }
            return FileDraft(id: draft.id, status: draft.status, source: draft.path, project: id)
        }
    }

    public func readDraft(_ draft: FileDraft) throws -> DraftCopy {
        guard draft.project == id else { throw AppError("PROJECT_MISMATCH") }
        let bytes: Data
        do { bytes = try tools.gateway.withStore { try $0.draftCopy(draft.id) } }
        catch WorkspaceError.pathRefused("READ_TOO_LARGE") { throw AppError("FS_TOO_LARGE") }
        catch { throw AppError("DRAFT_UNAVAILABLE") }
        guard bytes.count <= 64 << 10 else { return DraftCopy(bytes: bytes, preview: .tooLarge) }
        let preview = (try? Self.decode(bytes)).map(DraftCopy.Preview.text) ?? .binary
        return DraftCopy(bytes: bytes, preview: preview)
    }

    private static func decode(_ bytes: Data) throws -> String {
        guard !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) else { throw AppError("TEXT_ONLY") }
        return text
    }

    /// Read a user-picked local document for review. The caller coordinates the provider's access.
    /// Import never writes through the URL or commits anything to a workspace.
    public static func importText(from url: URL) throws -> String {
        guard url.isFileURL else { throw AppError("TEXT_ONLY") }
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW) } ?? -1
        }
        guard descriptor >= 0 else { throw AppError("FS_IO_ERROR") }
        let reader = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? reader.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw AppError("TEXT_ONLY") }
        guard info.st_size <= limit else { throw AppError("FS_TOO_LARGE") }
        var data = Data()
        while let part = try reader.read(upToCount: limit + 1 - data.count), !part.isEmpty {
            data.append(part)
            guard data.count <= limit else { throw AppError("FS_TOO_LARGE") }
        }
        guard data.count == info.st_size else { throw AppError("FS_IO_ERROR") }
        return try decode(data)
    }

    public func create(_ name: String, in directory: String = "", text: String = "") throws -> Document {
        guard !name.contains("/"), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError("INVALID_FILE_NAME")
        }
        return try write(directory.isEmpty ? name : directory + "/" + name, text: text, expected: .createIfAbsent)
    }

    public func save(_ document: Document, text: String) throws -> Document {
        guard document.project == id else { throw AppError("PROJECT_MISMATCH") }
        return try write(document.path, text: text, expected: .replaceIfVersion(document.version))
    }

    private func write(_ path: String, text: String, expected: WriteExpectation) throws -> Document {
        guard text.utf8.count <= Self.limit else { throw AppError("FS_TOO_LARGE") }
        guard !text.utf8.contains(0) else { throw AppError("TEXT_ONLY") }
        return try tools.withFiles { files in
            let saved = try files.write(checked(path, files), Data(text.utf8), expected: expected, beforeLimit: 0)
            return Document(path: path, text: text, project: id, version: saved.version)
        }
    }

    private func checked(_ path: String, _ files: NativeFileService) throws -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }),
              path.rangeOfCharacter(from: .controlCharacters) == nil else { throw AppError("INVALID_FILE_NAME") }
        let absolute = files.mountPoint + "/" + path
        guard try files.realpath(absolute).utf8.elementsEqual(absolute.utf8) else { throw AppError("FS_LINK_REFUSED") }
        return absolute
    }
}
