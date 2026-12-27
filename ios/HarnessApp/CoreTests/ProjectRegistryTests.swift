import Foundation
import XCTest
@testable import HarnessCore

/// App projects: each one a native workspace with its own durable state, mounted in the Worker
/// at `/dsh/workspace/<name>`.
final class ProjectRegistryTests: XCTestCase {
    var root = ""

    override func setUpWithError() throws { root = NSTemporaryDirectory() + "app-registry-" + UUID().uuidString }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: root) }

    func code(_ work: () throws -> Any) -> String? {
        do { _ = try work(); return nil } catch let error as AppError { return error.code } catch { return "\(error)" }
    }

    func testCreatedProjectsSurviveReopenWithTheirOwnDirectories() throws {
        let registry = try ProjectRegistry(root: root)
        let demo = try registry.create(name: "演示", pluginEnabled: true)
        let notes = try registry.create(name: "notes", pluginEnabled: false)
        XCTAssertEqual(demo.mount, "/dsh/workspace/演示")
        XCTAssertNotEqual(demo.id, notes.id)
        XCTAssertNotNil(UUID(uuidString: demo.id))
        for project in [demo, notes] {
            var directory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: registry.workspace(project), isDirectory: &directory) && directory.boolValue)
            XCTAssertNotEqual(registry.workspace(project), registry.state(project))
        }
        let reopened = try ProjectRegistry(root: root)
        XCTAssertEqual(reopened.projects, [notes, demo].sorted { $0.name < $1.name })
    }

    func testAppCanListHealthyRecordsWithoutRewritingAnUnreadableProject() throws {
        let registry = try ProjectRegistry(root: root)
        let original = try registry.create(name: "原件", pluginEnabled: true)
        let healthy = try registry.create(name: "完好项目", pluginEnabled: false)
        try registry.preferLinux(original.id)
        let url = URL(fileURLWithPath: registry.directory(original) + "/project.json")
        let metadata = try Data(contentsOf: url)
        let invalid = Data("unreadable".utf8)
        try invalid.write(to: url)
        XCTAssertThrowsError(try ProjectRegistry(root: root))
        let partial = try ProjectRegistry(root: root, skipUnreadableRecords: true)
        XCTAssertEqual(partial.projects, [healthy])
        XCTAssertEqual(partial.unreadableProjectCount, 1)
        XCTAssertNil(partial.preferredLinux)
        XCTAssertEqual(try Data(contentsOf: url), invalid)
        try metadata.write(to: url)
        let reopened = try ProjectRegistry(root: root)
        XCTAssertEqual(reopened.preferredLinux, original.id)
        XCTAssertEqual(reopened.unreadableProjectCount, 0)
    }

    func testNamesAreSingleSafeComponentsAndUnique() throws {
        let registry = try ProjectRegistry(root: root)
        _ = try registry.create(name: "app", pluginEnabled: false)
        XCTAssertEqual(code { try registry.create(name: "app", pluginEnabled: true) }, "PROJECT_NAME_TAKEN")
        for bad in ["", ".", "..", ".hidden", ".\u{301}note", "a/b", "a/\u{301}b", "a\u{0}b", "line\nbreak",
                    String(repeating: "x", count: 65)] {
            XCTAssertEqual(code { try registry.create(name: bad, pluginEnabled: false) }, "PROJECT_NAME_REFUSED", bad)
        }
        XCTAssertEqual(registry.projects.map(\.name), ["app"])
    }

    func testNewProjectNeverTakesAnUnreadableProjectsMountEvenAfterRepeatedLaunches() throws {
        let registry = try ProjectRegistry(root: root)
        let old = try registry.create(name: "café", pluginEnabled: true)
        try registry.preferLinux(old.id)
        let record = URL(fileURLWithPath: registry.directory(old) + "/project.json")
        let data = try Data(contentsOf: record)
        try FileManager.default.removeItem(at: record)
        let partial = try ProjectRegistry(root: root, skipUnreadableRecords: true)
        let created = try partial.create(name: "cafe\u{301}", pluginEnabled: false)
        XCTAssertNotEqual(old.mount, created.mount)
        XCTAssertNotEqual(old.name, created.name)
        XCTAssertTrue(created.name.contains(old.name))
        XCTAssertEqual(created.mount, "/dsh/workspace/" + created.name)
        XCTAssertEqual(code { try partial.create(name: created.name, pluginEnabled: false) }, "PROJECT_NAME_TAKEN")
        let long = try partial.create(name: String(repeating: "目录", count: 10), pluginEnabled: false)
        XCTAssertLessThanOrEqual(long.name.utf8.count, 64)
        XCTAssertTrue(long.name.hasPrefix("目录"))
        let next = try ProjectRegistry(root: root, skipUnreadableRecords: true)
        XCTAssertEqual(next.projects, [created, long])
        XCTAssertNil(next.preferredLinux)
        XCTAssertEqual(next.unreadableProjectCount, 1)

        try data.write(to: record)
        let repaired = try ProjectRegistry(root: root)
        XCTAssertEqual(repaired.project(old.id), old)
        XCTAssertEqual(repaired.project(created.id), created)
        XCTAssertEqual(repaired.preferredLinux, old.id)
        XCTAssertEqual(try repaired.create(name: "normal", pluginEnabled: false).mount, "/dsh/workspace/normal")
    }

    func testEveryConflictingMountIsWithheldWithoutHidingHealthyProjectsOrReassigningTheName() throws {
        let registry = try ProjectRegistry(root: root)
        let first = try registry.create(name: "café", pluginEnabled: true)
        let second = try registry.create(name: "second", pluginEnabled: true)
        let healthy = try registry.create(name: "safe", pluginEnabled: false)
        try registry.preferLinux(second.id)
        let url = URL(fileURLWithPath: registry.directory(second) + "/project.json")
        let original = try Data(contentsOf: url)
        let duplicate = try JSONSerialization.data(withJSONObject: [
            "id": second.id, "name": "cafe\u{301}", "pluginEnabled": true
        ])
        try duplicate.write(to: url)

        XCTAssertThrowsError(try ProjectRegistry(root: root))
        let partial = try ProjectRegistry(root: root, skipUnreadableRecords: true)
        XCTAssertEqual(partial.unreadableProjectCount, 2)
        XCTAssertEqual(partial.projects, [healthy])
        XCTAssertNil(partial.preferredLinux)
        XCTAssertNil(partial.project(first.id))
        XCTAssertNil(partial.project(second.id))
        XCTAssertEqual(code { try partial.create(name: first.name, pluginEnabled: false) }, "PROJECT_NAME_TAKEN")
        let host = AppHost(registry: partial, machine: AppHostTests.FakeMachine(), gitScripts: [])
        try host.openWorkspaces()
        XCTAssertEqual(host.handle(["operation": "projects"])["initialMount"] as? String, healthy.mount)
        XCTAssertNil(host.handle(["operation": "fs", "method": "list", "args": ["path": first.mount]])["value"])
        XCTAssertEqual(try Data(contentsOf: url), duplicate)

        try original.write(to: url)
        let repaired = try ProjectRegistry(root: root)
        XCTAssertEqual(repaired.projects.count, 3)
        XCTAssertEqual(repaired.preferredLinux, second.id)
    }

    func testMigrationCanResumeItsOwnDirectoryButCannotReplaceADamagedRecord() throws {
        let id = UUID().uuidString
        let directory = root + "/projects/" + id
        let workspace = directory + "/workspace"
        try FileManager.default.createDirectory(atPath: workspace, withIntermediateDirectories: true)
        let note = URL(fileURLWithPath: workspace + "/note")
        try Data("existing".utf8).write(to: note)
        let migration = try ProjectRegistry(root: root)
        try migration.adopt(id: id, name: "notes", workspace: root + "/already-moved")
        XCTAssertEqual(migration.unreadableProjectCount, 0)
        XCTAssertEqual(try ProjectRegistry(root: root).project(id)?.mount, "/dsh/workspace/notes")

        let record = URL(fileURLWithPath: directory + "/project.json")
        let invalid = Data("damaged".utf8)
        try invalid.write(to: record)
        let partial = try ProjectRegistry(root: root, skipUnreadableRecords: true)
        XCTAssertThrowsError(try partial.adopt(id: id, name: "replacement", workspace: root + "/other"))
        XCTAssertEqual(try Data(contentsOf: record), invalid)
        XCTAssertEqual(try Data(contentsOf: note), Data("existing".utf8))
    }

    func testOnlyLinuxWorkspaceIsTraversableWithinAPrivateProject() throws {
        let registry = try ProjectRegistry(root: root)
        let linux = try registry.create(name: "linux", pluginEnabled: true)
        let native = try registry.create(name: "native", pluginEnabled: false)
        func mode(_ path: String) throws -> Int {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue
        }
        for project in [linux, native] {
            XCTAssertEqual(try mode(registry.directory(project)), 0o700)
        }
        XCTAssertEqual(try mode(registry.workspace(linux)), 0o755)
        XCTAssertEqual(try mode(registry.workspace(native)), 0o700)
    }
}
