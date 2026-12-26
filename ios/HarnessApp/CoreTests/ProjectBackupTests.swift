import Foundation
import HarnessCore
import NativeWorkspace
import XCTest

/// Use the same native entry points as Files, without a VM or a live project.
final class ProjectBackupTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func launch(_ folder: String = "source") throws -> AppHost {
        let registry = try ProjectRegistry(root: root.appendingPathComponent(folder).path)
        return AppHost(registry: registry, machine: AppHostTests.FakeMachine(), availability: .available, gitScripts: [])
    }

    func testOldSessionCannotReadOrWriteASameNamedRestoreWhileTheOriginalRecordIsUnreadable() throws {
        let app = try launch()
        let original = try app.registry.create(name: "café", pluginEnabled: false)
        try app.openWorkspaces()
        let files = try app.documents(for: original.id)
        let text = try files.create("note", text: "saved")
        let archive = try app.backupProject(original.id)
        _ = try files.save(text, text: "uncommitted")
        let record = URL(fileURLWithPath: app.registry.directory(original) + "/project.json")
        let bytes = try Data(contentsOf: record)
        let broken = Data("unavailable".utf8)
        try broken.write(to: record)

        let registry = try ProjectRegistry(root: app.registry.root, skipUnreadableRecords: true)
        let restored = try registry.restoreBackup(from: archive.url, as: original.name)
        let isolated = AppHost(registry: registry, machine: AppHostTests.FakeMachine(), gitScripts: [])
        try isolated.openWorkspaces()
        func read(_ host: AppHost, _ mount: String) -> String? {
            let reply = host.handle(["operation": "path", "method": "readFile", "args": ["path": mount + "/note"]])
            return reply["value"] as? String
        }
        XCTAssertNil(read(isolated, original.mount))
        XCTAssertNotEqual(restored.mount, original.mount)
        XCTAssertEqual(read(isolated, restored.mount), Data("saved".utf8).base64EncodedString())
        let attempt = isolated.handle(["operation": "fs", "method": "write",
                                       "args": ["path": original.mount + "/note", "data": "eA=="]])
        XCTAssertEqual((attempt["failure"] as? [String: Any])?["code"] as? String, "FS_NOT_FOUND")
        XCTAssertEqual(try isolated.documents(for: restored.id).read("note").text, "saved")
        XCTAssertEqual(try Data(contentsOf: record), broken)

        try bytes.write(to: record)
        let repaired = try launch()
        try repaired.openWorkspaces()
        XCTAssertEqual(repaired.registry.project(restored.id), restored)
        XCTAssertNotEqual(repaired.registry.project(restored.id)?.name, original.name)
        XCTAssertEqual(read(repaired, original.mount), Data("uncommitted".utf8).base64EncodedString())
        XCTAssertEqual(read(repaired, restored.mount), Data("saved".utf8).base64EncodedString())
    }

    func testSyncFailureAfterPublishKeepsOneVisibleProjectAndReportsTheUnconfirmedSave() throws {
        let app = try launch()
        let source = try app.registry.create(name: "原件", pluginEnabled: false)
        try app.openWorkspaces()
        _ = try app.documents(for: source.id).create("notes", text: "one")
        let saved = try app.backupProject(source.id)
        let path = root.appendingPathComponent("second").path
        let target = try ProjectRegistry(root: path, archiveFault: { point in
            if point.stage == .afterRename { throw WorkspaceError.io("directory sync", EIO) }
        })
        do {
            _ = try target.restoreBackup(from: saved.url, as: "新项目")
            XCTFail("The final directory sync failed")
        } catch BackupSyncWarning.restored(let restored) {
            XCTAssertEqual(target.projects, [restored])
            let reopened = try launch("second")
            XCTAssertEqual(reopened.registry.projects, [restored])
            try reopened.openWorkspaces()
            XCTAssertEqual(try reopened.documents(for: restored.id).read("notes").text, "one")
            XCTAssertThrowsError(try target.restoreBackup(from: saved.url, as: "新项目")) {
                XCTAssertEqual($0 as? AppError, AppError("PROJECT_NAME_TAKEN"))
            }
        }
    }

    func testLocalBackupReflectsPublishedCopyWhenDirectorySyncFails() throws {
        let path = root.appendingPathComponent("source").path
        let registry = try ProjectRegistry(root: path, archiveFault: { point in
            if point.stage == .afterRename { throw WorkspaceError.io("directory sync", EIO) }
        })
        let app = AppHost(registry: registry, machine: AppHostTests.FakeMachine(), availability: .available, gitScripts: [])
        let project = try registry.create(name: "要备份的项目", pluginEnabled: false)
        try app.openWorkspaces()
        _ = try app.documents(for: project.id).create("original", text: "preserved")
        XCTAssertThrowsError(try app.backupProject(project.id)) { error in
            XCTAssertTrue(error is BackupSyncWarning)
        }
        let next = try launch()
        let copies = try next.registry.backups()
        XCTAssertEqual(copies.count, 1)
        let saved = try XCTUnwrap(copies.first)
        let copy = try next.registry.restoreBackup(from: saved.url, as: "可读的副本")
        try next.openWorkspaces()
        XCTAssertEqual(try next.documents(for: copy.id).read("original").text, "preserved")
    }

    func testRestoreToANewProjectKeepsUncommittedFilesWithoutChangingTheOriginal() throws {
        let app = try launch()
        let source = try app.registry.create(name: "随手记", pluginEnabled: false)
        try app.openWorkspaces()
        let files = try app.documents(for: source.id)
        let original = try files.create("未提交.txt", text: "第一版\n")
        let saved = try app.backupProject(source.id)
        _ = try files.save(original, text: "第二版")
        let reopened = try launch()
        let backup = try XCTUnwrap(reopened.registry.backups().first)
        XCTAssertEqual(saved.id, backup.id)
        XCTAssertEqual(backup.name, "随手记")
        let restored = try reopened.registry.restoreBackup(from: backup.url, as: "恢复副本")
        XCTAssertNotEqual(restored.id, source.id)
        XCTAssertFalse(restored.pluginEnabled)
        let next = try launch()
        try next.openWorkspaces()
        XCTAssertEqual(try next.documents(for: restored.id).read("未提交.txt").text, "第一版\n")
        XCTAssertEqual(try next.documents(for: source.id).read("未提交.txt").text, "第二版")
    }

    func testMigrationIncludesHiddenFilesEmptyFoldersExecutableAndLargeBinary() throws {
        let source = try launch()
        let project = try source.registry.create(name: "示例", pluginEnabled: true)
        let files = FileManager.default
        let dir = URL(fileURLWithPath: source.registry.workspace(project))
        try files.createDirectory(at: dir.appendingPathComponent(".git/objects/pack"), withIntermediateDirectories: true)
        try Data("ref: refs/heads/main\n".utf8).write(to: dir.appendingPathComponent(".git/HEAD"))
        let payload = Data(repeating: 0xa3, count: 9 * 1024 * 1024 + 3)
        try payload.write(to: dir.appendingPathComponent("图形.bin"))
        try Data("exit 0".utf8).write(to: dir.appendingPathComponent("run"))
        try files.setAttributes([.posixPermissions: 0o751], ofItemAtPath: dir.path + "/run")
        // Cross several sync batches and leave a partial one at the end.
        for number in 0..<70 {
            try Data([UInt8(number)]).write(to: dir.appendingPathComponent("part-\(number)"))
        }
        try source.openWorkspaces()
        let archive = try source.backupProject(project.id)
        let target = try launch("second")
        let copy = try target.registry.restoreBackup(from: archive.url, as: "迁入")
        XCTAssertTrue(copy.pluginEnabled)
        let path = target.registry.workspace(copy)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: path + "/.git/objects/pack"), [])
        XCTAssertEqual(try String(contentsOfFile: path + "/.git/HEAD", encoding: .utf8), "ref: refs/heads/main\n")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path + "/图形.bin")), payload)
        XCTAssertEqual(try files.attributesOfItem(atPath: path + "/run")[.posixPermissions] as? Int, 0o751)
        for number in 0..<70 {
            let part = URL(fileURLWithPath: path + "/part-\(number)")
            XCTAssertEqual(try Data(contentsOf: part), Data([UInt8(number)]))
        }
        XCTAssertEqual(try files.attributesOfItem(atPath: path)[.posixPermissions] as? Int, 0o755)
        XCTAssertFalse(files.fileExists(atPath: path + "/.plan500-identity"))
    }

    func testInternalPackageLinksSurviveWithoutCopyingTheLinkedFile() throws {
        let source = try launch()
        let project = try source.registry.create(name: "demo", pluginEnabled: false)
        let path = source.registry.workspace(project)
        let files = FileManager.default
        try files.createDirectory(atPath: path + "/node_modules/.bin", withIntermediateDirectories: true)
        try files.createDirectory(atPath: path + "/node_modules/lib", withIntermediateDirectories: true)
        try Data("script".utf8).write(to: URL(fileURLWithPath: path + "/node_modules/lib/run"))
        try files.createSymbolicLink(atPath: path + "/node_modules/.bin/start", withDestinationPath: "../lib/run")
        try files.createSymbolicLink(atPath: path + "/later", withDestinationPath: "not-here-yet")
        try source.openWorkspaces()
        let archive = try source.backupProject(project.id)
        let copy = try source.registry.restoreBackup(from: archive.url, as: "demo-copy")
        let restored = source.registry.workspace(copy)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: restored + "/node_modules/.bin/start"), "../lib/run")
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: restored + "/later"), "not-here-yet")
    }

    func testConflictDraftRemainsSeparateAndCannotOverwriteCommittedText() throws {
        let host = try launch()
        let registry = host.registry
        let p = try registry.create(name: "origin", pluginEnabled: false)
        let path = RelativePath("src/说明.txt")
        do {
            let store = try WorkspaceStore(workspace: registry.workspace(p), state: registry.state(p))
            guard case .written = try store.nativeWrite(path, Data("working".utf8), base: nil),
                  case .conflict = try store.nativeWrite(path, Data("proposal".utf8), base: nil) else {
                return XCTFail("expected both copies")
            }
        }
        try host.openWorkspaces()
        let backup = try host.backupProject(p.id)
        let copy = try registry.restoreBackup(from: backup.url, as: "recovered")
        let opened = try WorkspaceStore(workspace: registry.workspace(copy), state: registry.state(copy))
        guard case .read(let working, _) = try opened.nativeRead(path) else { return XCTFail("expected working file") }
        XCTAssertEqual(working, Data("working".utf8))
        let saved = try XCTUnwrap(opened.draftList.first)
        XCTAssertEqual(saved.status, .conflict)
        XCTAssertEqual(saved.path, path)
        XCTAssertEqual(try opened.draftData(saved.id), Data("proposal".utf8))
        XCTAssertNil(opened.lease)
        XCTAssertEqual(try opened.audit(), [])
    }

    func testDeletingABackupReportsUnconfirmedRemovalWithoutLosingOtherCopies() throws {
        let app = try launch()
        let source = try app.registry.create(name: "原项目", pluginEnabled: false)
        try app.openWorkspaces()
        let first = try app.backupProject(source.id)
        let retained = try app.backupProject(source.id)
        let registry = try ProjectRegistry(root: app.registry.root, archiveFault: { point in
            if point.stage == .beforeSync { throw WorkspaceError.io("directory sync", EIO) }
        })
        XCTAssertThrowsError(try registry.deleteBackup(first)) { error in
            XCTAssertTrue(error is BackupSyncWarning)
        }
        XCTAssertEqual(try registry.backups().map(\.id), [retained.id])
        XCTAssertEqual(registry.projects, [source])
    }

    func testCleanupReclaimsOnlyAbandonedArchiveTreesEvenDuringBackupAndRestore() throws {
        let previous = try launch()
        let path = URL(fileURLWithPath: previous.registry.root)
        let files = FileManager.default
        let source = try previous.registry.create(name: "原项目", pluginEnabled: false)
        try previous.openWorkspaces()
        _ = try previous.documents(for: source.id).create("original", text: "untouched")
        let saved = try previous.backupProject(source.id)
        let building = path.appendingPathComponent("backups/.building-" + UUID().uuidString)
        let restoring = path.appendingPathComponent("projects/.restore-" + UUID().uuidString)
        let unrelated = path.appendingPathComponent("projects/.restore-something")
        for folder in [building, restoring, unrelated] {
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data([7]).write(to: folder.appendingPathComponent("partial"))
        }
        let link = path.appendingPathComponent("backups/.building-" + UUID().uuidString)
        try files.createSymbolicLink(at: link, withDestinationURL: unrelated)

        let concurrent = try ProjectRegistry(root: path.path, archiveFault: { point in
            if point.stage == .beforeRename { previous.registry.discardInterruptedBackups() }
        })
        let app = AppHost(registry: concurrent, machine: AppHostTests.FakeMachine(), availability: .available, gitScripts: [])
        try app.openWorkspaces()
        let active = try app.backupProject(source.id)
        let new = try concurrent.restoreBackup(from: active.url, as: "恢复")
        XCTAssertFalse(files.fileExists(atPath: building.path))
        XCTAssertFalse(files.fileExists(atPath: restoring.path))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: link.path), unrelated.path)
        XCTAssertEqual(try Data(contentsOf: unrelated.appendingPathComponent("partial")), Data([7]))
        XCTAssertEqual(try Set(concurrent.backups().map(\.id)), [saved.id, active.id])
        let reopened = try launch()
        try reopened.openWorkspaces()
        for project in [new, source] {
            XCTAssertEqual(try reopened.documents(for: project.id).read("original").text, "untouched")
        }
    }

    func testDeleteRemovesOnlyThatLocalBackupAndRetainsTheProjectAndExport() throws {
        let app = try launch()
        let p = try app.registry.create(name: "multiple", pluginEnabled: false)
        try app.openWorkspaces()
        let first = try app.backupProject(p.id)
        let exported = root.appendingPathComponent("copy.dshbackup")
        try FileManager.default.copyItem(at: first.url, to: exported)
        let second = try app.backupProject(p.id)
        try app.registry.deleteBackup(first)
        XCTAssertEqual(try app.registry.backups().map(\.id), [second.id])
        XCTAssertEqual(app.registry.projects, [p])
        let moved = try launch("moved")
        XCTAssertNoThrow(try moved.registry.restoreBackup(from: exported, as: "copy"))
        XCTAssertThrowsError(try moved.registry.deleteBackup(second))
        XCTAssertEqual(try app.registry.backups().count, 1)
    }

    func testUnknownWriterCannotBeSilentlyReleasedByBackup() throws {
        let host = try launch()
        let p = try host.registry.create(name: "locked", pluginEnabled: false)
        do {
            let store = try WorkspaceStore(workspace: host.registry.workspace(p), state: host.registry.state(p))
            guard case .granted = try store.acquireLease("unfinished") else { return XCTFail("expected lease") }
        }
        try host.openWorkspaces()
        XCTAssertThrowsError(try host.backupProject(p.id)) {
            XCTAssertEqual(($0 as? AppError)?.code, "WRITER_UNKNOWN")
        }
        XCTAssertTrue(try host.registry.backups().isEmpty)
        let info = try XCTUnwrap(host.handle(["operation": "projects"])["projects"] as? [[String: Any]])
        XCTAssertEqual(info.first?["writerUnknown"] as? Bool, true)
        XCTAssertEqual(host.bootCount, 0)
    }

    func testDamagedAndDuplicateImportsNeverPublishPartialProjects() throws {
        let app = try launch()
        let p = try app.registry.create(name: "original", pluginEnabled: false)
        try app.openWorkspaces()
        _ = try app.documents(for: p.id).create("a.txt", text: "original file")
        let saved = try app.backupProject(p.id)
        let data = try Data(contentsOf: saved.url)
        let bad = root.appendingPathComponent("damaged.dshbackup")
        var flipped = data
        flipped[data.count / 2] ^= 0x40
        for bytes in [flipped, Data(data.dropLast()), data + Data([0x01])] {
            try bytes.write(to: bad)
            XCTAssertThrowsError(try app.registry.restoreBackup(from: bad, as: "copy")) {
                XCTAssertEqual(($0 as? AppError)?.code, "BACKUP_INVALID")
            }
            XCTAssertEqual(try launch().registry.projects, [p])
        }
        XCTAssertThrowsError(try app.registry.restoreBackup(from: saved.url, as: p.name)) {
            XCTAssertEqual(($0 as? AppError)?.code, "PROJECT_NAME_TAKEN")
        }
        XCTAssertEqual(try app.documents(for: p.id).read("a.txt").text, "original file")
        XCTAssertEqual(try launch().registry.projects, [p])
    }

    func testCancelBeforeCommitDoesNotCreateAnArchiveOrWorkspace() async throws {
        let app = try launch()
        let p = try app.registry.create(name: "original", pluginEnabled: false)
        try app.openWorkspaces()
        let original = try app.backupProject(p.id)
        let operation = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try app.backupProject(p.id)) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertThrowsError(try app.registry.restoreBackup(from: original.url, as: "cancelled")) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        try await operation.value
        XCTAssertEqual(try app.registry.backups().map(\.id), [original.id])
        XCTAssertEqual(try launch().registry.projects, [p])
    }

    func testBackupsStayPrivateAndExcludeAppDraftsOtherProjectsAndMountMarkers() throws {
        let app = try launch()
        let p = try app.registry.create(name: "first", pluginEnabled: false)
        let another = try app.registry.create(name: "other", pluginEnabled: false)
        try app.openWorkspaces()
        try NativeDraft(root: URL(fileURLWithPath: app.registry.root)).save("excluded-native-sample")
        _ = try app.documents(for: another.id).create("other.txt", text: "excluded-project-sample")
        let directory = URL(fileURLWithPath: app.registry.workspace(p))
        try Data("excluded-mount-sample".utf8).write(to: directory.appendingPathComponent(".dsh-mount-check"))
        let saved = try app.backupProject(p.id)
        let exported = try Data(contentsOf: saved.url)
        for excluded in ["excluded-native-sample", "excluded-project-sample", "excluded-mount-sample"] {
            XCTAssertNil(exported.range(of: Data(excluded.utf8)))
        }
        let files = FileManager.default
        XCTAssertEqual(try files.attributesOfItem(atPath: saved.url.path)[.posixPermissions] as? Int, 0o600)
        let parent = saved.url.deletingLastPathComponent()
        XCTAssertEqual(try files.attributesOfItem(atPath: parent.path)[.posixPermissions] as? Int, 0o700)
        // Provider metadata next to an archive should not hide a previous backup.
        try Data().write(to: parent.appendingPathComponent(".DS_Store"))
        XCTAssertEqual(try app.registry.backups().map(\.id), [saved.id])
    }

    func testUnsupportedEntriesAbortRatherThanReturningAnIncompleteBackup() throws {
        let app = try launch()
        let p = try app.registry.create(name: "sample", pluginEnabled: false)
        try app.openWorkspaces()
        let dir = URL(fileURLWithPath: app.registry.workspace(p))
        let files = FileManager.default
        for relative in ["../outside", "/absolute"] {
            try files.createSymbolicLink(atPath: dir.path + "/link", withDestinationPath: relative)
            XCTAssertThrowsError(try app.backupProject(p.id)) {
                XCTAssertEqual(($0 as? AppError)?.code, "BACKUP_UNSUPPORTED")
            }
            try files.removeItem(at: dir.appendingPathComponent("link"))
        }
        let deep = Array(repeating: "d", count: 129).joined(separator: "/")
        try files.createDirectory(at: dir.appendingPathComponent(deep), withIntermediateDirectories: true)
        XCTAssertThrowsError(try app.backupProject(p.id)) {
            XCTAssertEqual(($0 as? AppError)?.code, "BACKUP_TOO_LARGE")
        }
        XCTAssertTrue(try app.registry.backups().isEmpty)
    }
}
