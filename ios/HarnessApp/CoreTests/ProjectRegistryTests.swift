import Foundation
import XCTest
import HarnessCore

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
        for bad in ["", ".", "..", ".hidden", "a/b", "a\u{0}b", "line\nbreak", String(repeating: "x", count: 65)] {
            XCTAssertEqual(code { try registry.create(name: bad, pluginEnabled: false) }, "PROJECT_NAME_REFUSED", bad)
        }
        XCTAssertEqual(registry.projects.map(\.name), ["app"])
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
