import Foundation
import HarnessCore
import NativeWorkspace
import XCTest

final class FileDraftTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func conflict(_ bytes: Data) throws -> (AppHost, AppProject) {
        let registry = try ProjectRegistry(root: root.path)
        let project = try registry.create(name: "原件", pluginEnabled: false)
        let store = try WorkspaceStore(workspace: registry.workspace(project), state: registry.state(project))
        let path = RelativePath("src/说明.txt")
        guard case .written = try store.nativeWrite(path, Data("原文".utf8), base: nil),
              case .conflict = try store.nativeWrite(path, bytes, base: nil) else {
            throw AppError("EXPECTED_CONFLICT")
        }
        return (AppHost(registry: registry, machine: AppHostTests.FakeMachine(), gitScripts: []), project)
    }

    func testRestoredDraftOffersOriginalBytesWithoutReplacingTheWorkingFile() throws {
        let text = "冲突草稿\r\nCafe\u{301}！"
        let (app, original) = try conflict(Data(text.utf8))
        try app.openWorkspaces()
        let backup = try app.backupProject(original.id)
        let restored = try app.registry.restoreBackup(from: backup.url, as: "副本")
        try app.openWorkspaces()
        let files = try app.documents(for: restored.id)
        let item = try XCTUnwrap(files.fileDrafts().first)
        XCTAssertEqual(item.path, "src/说明.txt")
        XCTAssertEqual(item.status, .conflict)
        let copy = try files.readDraft(item)
        XCTAssertEqual(copy.preview, .text(text))
        XCTAssertEqual(copy.bytes, Data(text.utf8))
        XCTAssertEqual(try files.read(item.path).text, "原文")
        XCTAssertEqual(files.fileDrafts().map(\.id), [item.id])
    }

    func testReplacedOrMissingBytesCannotBePreviewedOrExported() throws {
        let (app, project) = try conflict(Data("draft".utf8))
        try app.openWorkspaces()
        let files = try app.documents(for: project.id)
        let item = try XCTUnwrap(files.fileDrafts().first)
        let blob = URL(fileURLWithPath: app.registry.state(project) + "/drafts/" + item.id)
        try Data("other".utf8).write(to: blob)
        XCTAssertThrowsError(try files.readDraft(item)) {
            XCTAssertEqual($0 as? AppError, AppError("DRAFT_UNAVAILABLE"))
        }
        try FileManager.default.removeItem(at: blob)
        XCTAssertThrowsError(try files.readDraft(item)) {
            XCTAssertEqual($0 as? AppError, AppError("DRAFT_UNAVAILABLE"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: blob.path))
        XCTAssertEqual(try files.read(item.path).text, "原文")
    }

    func testBinaryDraftCanBeCopiedWithoutDecodingOrReencoding() throws {
        let bytes = Data([0xff, 0, 0x0d, 0x0a])
        let (app, project) = try conflict(bytes)
        try app.openWorkspaces()
        let files = try app.documents(for: project.id)
        let copy = try files.readDraft(XCTUnwrap(files.fileDrafts().first))
        XCTAssertEqual(copy.bytes, bytes)
        XCTAssertEqual(copy.preview, .binary)
    }

    func testLargeDraftHasNoTextPreviewButExportsEveryByteUpToTheBackupLimit() throws {
        let bytes = Data(repeating: 65, count: 16 << 20)
        let (app, project) = try conflict(bytes)
        try app.openWorkspaces()
        let files = try app.documents(for: project.id)
        let item = try XCTUnwrap(files.fileDrafts().first)
        let copy = try files.readDraft(item)
        XCTAssertEqual(copy.preview, .tooLarge)
        XCTAssertEqual(copy.bytes, bytes)

        let blob = URL(fileURLWithPath: app.registry.state(project) + "/drafts/" + item.id)
        try (bytes + Data([66])).write(to: blob)
        XCTAssertThrowsError(try files.readDraft(item)) {
            XCTAssertEqual($0 as? AppError, AppError("FS_TOO_LARGE"))
        }
    }

    func testSwitchingProjectsRejectsEvenAnIdenticalDraftID() throws {
        let (app, original) = try conflict(Data("同一份草稿".utf8))
        let registry = app.registry
        let clone = try registry.create(name: "克隆", pluginEnabled: false)
        try FileManager.default.removeItem(atPath: registry.state(clone))
        try FileManager.default.copyItem(atPath: registry.state(original), toPath: registry.state(clone))
        try app.openWorkspaces()
        let selected = try XCTUnwrap(app.documents(for: original.id).fileDrafts().first)
        let other = try app.documents(for: clone.id)
        XCTAssertEqual(other.fileDrafts().first?.id, selected.id)
        XCTAssertThrowsError(try other.readDraft(selected)) {
            XCTAssertEqual($0 as? AppError, AppError("PROJECT_MISMATCH"))
        }
    }

    func testInterruptedWriteExportsWithItsOriginalFilenameWithoutReplaying() throws {
        let source = root.appendingPathComponent("source")
        let interrupted = root.appendingPathComponent("interrupted")
        let registry = try ProjectRegistry(root: source.path)
        let project = try registry.create(name: "新项目", pluginEnabled: false)
        // Capture the on-disk state between the durable temp file and its rename.
        let store = try WorkspaceStore(workspace: registry.workspace(project), state: registry.state(project), fault: { point in
            if point == FaultPoint(.workspace, .beforeRename) {
                try FileManager.default.copyItem(at: source, to: interrupted)
            }
        })
        let bytes = Data("尚未写入".utf8)
        _ = try store.nativeWrite(RelativePath("src/中断.md"), bytes, base: nil)
        let restarted = try ProjectRegistry(root: interrupted.path)
        let app = AppHost(registry: restarted, machine: AppHostTests.FakeMachine(), gitScripts: [])
        try app.openWorkspaces()
        let files = try app.documents(for: project.id)
        let item = try XCTUnwrap(files.fileDrafts().first)
        XCTAssertEqual(item.status, .recovered)
        XCTAssertEqual(item.exportName, "草稿-\(item.id.prefix(8))-中断.md")
        XCTAssertEqual(try files.readDraft(item).bytes, bytes)
        XCTAssertTrue(try files.list("src").isEmpty)
    }
}
