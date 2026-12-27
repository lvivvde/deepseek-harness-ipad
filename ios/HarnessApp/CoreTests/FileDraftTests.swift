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

    func testProjectStatusCountsMissingAndViewableDraftsSeparatelyAcrossReopens() throws {
        let (app, project) = try conflict(Data("private proposal".utf8))
        let registry = app.registry
        let state = registry.state(project)
        do {
            let store = try WorkspaceStore(workspace: registry.workspace(project), state: state)
            let path = RelativePath("private-name")
            guard case .granted(let first) = try store.acquireLease("first"),
                  case .draftHeld = try store.nativeWrite(path, Data([1]), base: nil),
                  try store.releaseLease(fence: first.fence, reason: .completed)?.drafts.first?.status == .applied,
                  case .conflict(let lost, _) = try store.nativeWrite(path, Data([2]), base: nil),
                  case .granted = try store.acquireLease("second"),
                  case .draftHeld = try store.nativeWrite(path, Data([3]), base: nil) else {
                return XCTFail("expected applied, conflict and held writes")
            }
            try store.compact()
            try FileManager.default.removeItem(atPath: state + "/drafts/" + lost)
        }
        // The second launch must still report the missing record even though it was detected on the first.
        for operation in ["projects", "status"] {
            let host = AppHost(registry: registry, machine: AppHostTests.FakeMachine(), gitScripts: [])
            try host.openWorkspaces()
            let projects = try XCTUnwrap(host.handle(["operation": operation])["projects"] as? [[String: Any]])
            let row = try XCTUnwrap(projects.first)
            let recovery = try XCTUnwrap(row["recovery"] as? [String: Any])
            XCTAssertEqual(recovery["drafts"] as? Int, 4)
            XCTAssertEqual(recovery["missingDrafts"] as? Int, 1)
            XCTAssertEqual(recovery["viewableDrafts"] as? Int, 1)
            XCTAssertEqual(row["writerUnknown"] as? Bool, true)
            XCTAssertEqual(try host.documents(for: project.id).fileDrafts().map(\.status), [.conflict])
            let json = String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self)
            XCTAssertFalse(json.contains("private-name"))
            XCTAssertFalse(json.contains("private proposal"))
        }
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
        XCTAssertThrowsError(try app.backupProject(project.id)) {
            XCTAssertEqual($0 as? AppError, AppError("BACKUP_DRAFT_INCOMPLETE"))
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
        XCTAssertThrowsError(try app.backupProject(project.id)) {
            XCTAssertEqual($0 as? AppError, AppError("BACKUP_TOO_LARGE"))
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
        let projects = app.handle(["operation": "status"])["projects"] as? [[String: Any]]
        let recovery = projects?.first?["recovery"] as? [String: Any]
        XCTAssertEqual(recovery?["viewableDrafts"] as? Int, 1)
        XCTAssertEqual(recovery?["missingDrafts"] as? Int, 0)
        XCTAssertEqual(item.exportName, "草稿-\(item.id.prefix(8))-中断.md")
        XCTAssertEqual(try files.readDraft(item).bytes, bytes)
        XCTAssertTrue(try files.list("src").isEmpty)
    }

    func testBackupRetainsAppliedDraftsButOnlyOffersUnappliedCopiesForViewing() throws {
        let (app, project) = try conflict(Data("保留的冲突".utf8))
        let registry = app.registry
        do {
            let store = try WorkspaceStore(workspace: registry.workspace(project), state: registry.state(project))
            guard case .granted(let lease) = try store.acquireLease("write"),
                  case .draftHeld = try store.nativeWrite(RelativePath("notes"), Data("已写入".utf8), base: nil) else {
                return XCTFail("expected a held write")
            }
            _ = try store.releaseLease(fence: lease.fence, reason: .completed)
        }
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)
        let restored = try registry.restoreBackup(from: saved.url, as: "副本")
        let row = app.handle(["operation": "project-open", "id": restored.id])["project"] as? [String: Any]
        let recovery = try XCTUnwrap(row?["recovery"] as? [String: Any])
        XCTAssertEqual(recovery["drafts"] as? Int, 2)
        XCTAssertEqual(recovery["viewableDrafts"] as? Int, 1)
        let files = try app.documents(for: restored.id)
        XCTAssertEqual(files.fileDrafts().map(\.status), [.conflict])
        XCTAssertEqual(try files.read("notes").text, "已写入")
    }
}
