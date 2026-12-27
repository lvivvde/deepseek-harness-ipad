import Foundation
import HarnessCore
import XCTest

final class BackupListingTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let files = FileManager.default

    override func tearDownWithError() throws {
        if files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
    }

    private func launch() throws -> AppHost {
        let registry = try ProjectRegistry(root: root.path)
        return AppHost(registry: registry, machine: AppHostTests.FakeMachine(), availability: .available, gitScripts: [])
    }

    func testMalformedSiblingDoesNotPreventExportOrRestoreOfAHealthyBackup() throws {
        let app = try launch()
        let project = try app.registry.create(name: "笔记", pluginEnabled: false)
        try app.openWorkspaces()
        _ = try app.documents(for: project.id).create("notes", text: "preserved")
        let saved = try app.backupProject(project.id)
        let malformed = saved.url.deletingLastPathComponent().appendingPathComponent("异常.dshbackup")
        try files.createDirectory(at: malformed, withIntermediateDirectories: false)

        let reopened = try launch()
        let copies = try reopened.registry.backups()
        XCTAssertEqual(copies.map(\.id), [saved.id])
        XCTAssertEqual(try reopened.registry.backupListing().unreadableCount, 1)
        let selected = try XCTUnwrap(copies.first)
        let exported = root.appendingPathComponent("export.dshbackup")
        try files.copyItem(at: selected.url, to: exported)
        let restored = try reopened.registry.restoreBackup(from: exported, as: "副本")
        try reopened.openWorkspaces()
        XCTAssertEqual(try reopened.documents(for: restored.id).read("notes").text, "preserved")
        XCTAssertTrue(files.fileExists(atPath: malformed.path))
    }

    func testUnreadableDirectoryDoesNotHideBackupsInOtherDirectories() throws {
        let app = try launch()
        let project = try app.registry.create(name: "可用", pluginEnabled: false)
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)
        let locked = root.appendingPathComponent("backups/" + UUID().uuidString)
        try files.createDirectory(at: locked, withIntermediateDirectories: false)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        try XCTSkipIf(files.isReadableFile(atPath: locked.path), "This account can read mode 000 directories")
        XCTAssertEqual(try app.registry.backups().map(\.id), [saved.id])
        XCTAssertEqual(try app.registry.backupListing().unreadableCount, 1)
    }

    func testEachUnreadableItemIsReportedWithoutFollowingLinksOrCountingStagingFiles() throws {
        let app = try launch()
        let backups = root.appendingPathComponent("backups")
        let folder = backups.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.createDirectory(at: backups.appendingPathComponent(".building-" + UUID().uuidString),
                                  withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent(".DS_Store"))
        let unrelated = root.appendingPathComponent("private.dshbackup")
        try Data([1, 2]).write(to: unrelated)
        try files.createSymbolicLink(at: folder.appendingPathComponent("alias.dshbackup"), withDestinationURL: unrelated)
        try files.createSymbolicLink(at: backups.appendingPathComponent(UUID().uuidString), withDestinationURL: root)
        try Data().write(to: backups.appendingPathComponent(UUID().uuidString))
        try files.createDirectory(at: folder.appendingPathComponent("bad.dshbackup"), withIntermediateDirectories: false)

        let listing = try app.registry.backupListing()
        XCTAssertTrue(listing.copies.isEmpty)
        XCTAssertEqual(listing.unreadableCount, 4)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([1, 2]))
    }

    func testMissingBackupRootIsEmptyButLinksAndFilesAreErrors() throws {
        let app = try launch()
        let backups = root.appendingPathComponent("backups")
        let initial = try app.registry.backupListing()
        XCTAssertTrue(initial.copies.isEmpty)
        XCTAssertEqual(initial.unreadableCount, 0)

        let destination = root.appendingPathComponent("elsewhere")
        try files.createSymbolicLink(at: backups, withDestinationURL: destination)
        XCTAssertThrowsError(try app.registry.backupListing())
        try files.createDirectory(at: destination, withIntermediateDirectories: false)
        XCTAssertThrowsError(try app.registry.backups())
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: backups.path), destination.path)
        try files.removeItem(at: backups)
        try Data([42]).write(to: backups)
        XCTAssertThrowsError(try app.registry.backupListing())
        XCTAssertEqual(try Data(contentsOf: backups), Data([42]))
    }

    func testUnreadableBackupRootFailsAndCanBeRetried() throws {
        let app = try launch()
        let project = try app.registry.create(name: "本机备份", pluginEnabled: false)
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)
        let backups = root.appendingPathComponent("backups")
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: backups.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path) }
        try XCTSkipIf(files.isReadableFile(atPath: backups.path), "This account can read mode 000 directories")
        XCTAssertThrowsError(try app.registry.backupListing())
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backups.path)
        XCTAssertEqual(try app.registry.backupListing().copies.map(\.id), [saved.id])
    }

    func testUnreadableFileIsReportedAndBecomesAvailableWhenReadableAgain() throws {
        let app = try launch()
        let project = try app.registry.create(name: "暂时不可读", pluginEnabled: false)
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: saved.url.path)
        try XCTSkipIf(files.isReadableFile(atPath: saved.url.path), "This account can read mode 000 files")

        let blocked = try app.registry.backupListing()
        XCTAssertTrue(blocked.copies.isEmpty)
        XCTAssertEqual(blocked.unreadableCount, 1)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: saved.url.path)
        let available = try app.registry.backupListing()
        XCTAssertEqual(available.copies.map(\.id), [saved.id])
        XCTAssertEqual(available.unreadableCount, 0)
    }

    func testTwoBackupsInOneUUIDDirectoryRemainIndividuallyDeletable() throws {
        let app = try launch()
        let project = try app.registry.create(name: "原件", pluginEnabled: false)
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)
        let sibling = saved.url.deletingLastPathComponent().appendingPathComponent("另一份.dshbackup")
        try files.copyItem(at: saved.url, to: sibling)

        let listing = try app.registry.backupListing()
        XCTAssertEqual(listing.unreadableCount, 0)
        XCTAssertEqual(Set(listing.copies.map(\.url)), [saved.url, sibling])
        let selected = try XCTUnwrap(listing.copies.first { $0.url == sibling })
        XCTAssertNotEqual(selected.id, saved.id)
        XCTAssertEqual(try launch().registry.backups().first { $0.url == sibling }?.id, selected.id)
        try app.registry.deleteBackup(selected)
        let remaining = try app.registry.backups()
        XCTAssertEqual(remaining.map(\.url), [saved.url])
        let retained = try XCTUnwrap(remaining.first)
        _ = try app.registry.restoreBackup(from: retained.url, as: "恢复")
        try app.registry.deleteBackup(retained)
        XCTAssertTrue(try app.registry.backups().isEmpty)
    }

    func testReloadedBackupCanBeDeletedWhenAnAncestorOfTheRegistryIsAnAlias() throws {
        // Like /var and /private/var, only the caller's parent path has an alias.
        let storage = root.appendingPathComponent("storage")
        let alias = root.appendingPathComponent("alias")
        try files.createDirectory(at: storage, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: storage)
        let path = alias.appendingPathComponent("app").path
        let registry = try ProjectRegistry(root: path)
        let app = AppHost(registry: registry, machine: AppHostTests.FakeMachine(), availability: .available, gitScripts: [])
        let project = try registry.create(name: "保留路径", pluginEnabled: false)
        try app.openWorkspaces()
        let saved = try app.backupProject(project.id)

        let reopened = try ProjectRegistry(root: path)
        let selected = try XCTUnwrap(reopened.backups().first)
        XCTAssertEqual(selected.url, saved.url)
        try reopened.deleteBackup(selected)
        XCTAssertFalse(files.fileExists(atPath: saved.url.path))
    }
}
