import Darwin
import Foundation
import XCTest
import NativeWorkspace

final class WorkspaceStoreTests: XCTestCase {
    var root = "", workspace = "", state = ""

    override func setUpWithError() throws {
        root = NSTemporaryDirectory() + "native-workspace-tests-" + UUID().uuidString
        workspace = root + "/workspace"; state = root + "/state"
        try FileManager.default.createDirectory(atPath: workspace + "/src", withIntermediateDirectories: true)
        try put("notes.md", "base-notes"); try put("src/app.js", "base-app")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: root) }

    func put(_ path: String, _ text: String) throws { try text.write(toFile: workspace + "/" + path, atomically: false, encoding: .utf8) }
    func disk(_ path: String) -> String? { try? String(contentsOfFile: workspace + "/" + path, encoding: .utf8) }
    func store() throws -> WorkspaceStore { try WorkspaceStore(workspace: workspace, state: state) }
    func p(_ text: String) -> RelativePath { RelativePath(text) }

    func testFileAndSymlinkVersionsStayCompatibleAcrossReopen() throws {
        try put("src/app.js", "abc")
        XCTAssertEqual(chmod(workspace + "/src/app.js", 0o640), 0)
        XCTAssertEqual(symlink("src/app.js", workspace + "/link"), 0)

        // Existing workspaces and pending drafts use these exact version tokens.
        let file = "0:F:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad:640"
        let link = "0:L:7372632f6170702e6a73"
        for _ in 0..<2 {
            let opened = try store()
            XCTAssertEqual(opened.version(p("src/app.js")), file)
            XCTAssertEqual(opened.version(p("link")), link)
            XCTAssertEqual(opened.recovery.externalChanges, [])
        }
    }

    func testReopenFindsSameSizeChangesAcrossPackagesAndQuarantinesOnlyTemporaries() throws {
        let manager = FileManager.default
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        let packages = (0..<32).map { "modules/pkg-\($0)" }
        let unchangedPrefix = String(repeating: "x", count: 65_536)
        func writePackage(_ name: String, _ text: String) throws {
            let file = name + "/index.js"
            try put(file, unchangedPrefix + text)
            try manager.setAttributes([.modificationDate: stamp], ofItemAtPath: workspace + "/" + file)
        }
        for name in packages {
            try manager.createDirectory(atPath: workspace + "/" + name, withIntermediateDirectories: true)
            try writePackage(name, "old")
        }
        for index in 0..<24 { try put("root-\(index).js", "old") }
        let original = try store()
        XCTAssertEqual(original.generation, 0)
        for name in packages { XCTAssertNotNil(original.version(p(name + "/index.js"))) }

        for index in [2, 14, 28] { try writePackage(packages[index], "new") }
        try put("root-23.js", "new")
        try put(packages[0] + "/.dsh-tmp-left", "interrupted")
        try put(packages[31] + "/.dsh-tmp-right", "interrupted")
        let reopened = try store()
        XCTAssertEqual(reopened.generation, 1)
        XCTAssertEqual(reopened.recovery.externalChanges, [
            p("modules/pkg-14/index.js"), p("modules/pkg-2/index.js"), p("modules/pkg-28/index.js"), p("root-23.js")
        ])
        XCTAssertEqual(reopened.recovery.quarantined.count, 2)
        XCTAssertEqual(try reopened.audit(), [])
        XCTAssertTrue(try store().recovery.externalChanges.isEmpty)
    }

    func testReopenDetectsExternalChangesWithAndWithoutNestedTemporaryFiles() throws {
        for withTemporary in [false, true] {
            let before = try store()
            let old = before.generation
            let names = ["notes.md", "src/app.js", "src/extra.txt"]
            try put("notes.md", withTemporary ? "changed-again" : "changed")
            try put("src/app.js", withTemporary ? "again" : "new")
            if withTemporary {
                try FileManager.default.removeItem(atPath: workspace + "/src/extra.txt")
                try put("src/.dsh-tmp-interrupted", "not project content")
            } else {
                try put("src/extra.txt", "another file")
            }
            let reopened = try store()
            XCTAssertEqual(reopened.recovery.externalChanges, names.map(p))
            XCTAssertEqual(reopened.generation, old + 1)
            XCTAssertEqual(reopened.recovery.quarantined.count, withTemporary ? 1 : 0)
            XCTAssertNil(disk("src/.dsh-tmp-interrupted"))
            XCTAssertEqual(try reopened.audit(), [])
            let again = try store()
            XCTAssertTrue(again.recovery.externalChanges.isEmpty)
            XCTAssertTrue(again.recovery.quarantined.isEmpty)
            XCTAssertEqual(again.generation, old + 1)
        }
    }

    func testNativeWriteIsDurableAcrossReopen() throws {
        let first = try store()
        guard case .read(let text, let version) = try first.nativeRead(p("notes.md")) else { return XCTFail("read") }
        XCTAssertEqual(text, Data("base-notes".utf8))
        guard case .written(let written) = try first.nativeWrite(p("notes.md"), Data("原生修改".utf8), base: version) else {
            return XCTFail("write")
        }
        XCTAssertNotEqual(written, version)
        let reopened = try store()
        XCTAssertEqual(reopened.recovery.anomalies, [])
        XCTAssertEqual(reopened.version(p("notes.md")), written)
        XCTAssertEqual(reopened.generation, 1)
        XCTAssertEqual(disk("notes.md"), "原生修改")
    }

    func testStaleBaseKeepsDraftAndBypassingWriterBecomesConflict() throws {
        let store = try store()
        guard case .read(_, let version) = try store.nativeRead(p("notes.md")) else { return XCTFail("read") }
        try put("notes.md", "same-uid bypass")
        guard case .conflict(let draft, let current) = try store.nativeWrite(p("notes.md"), Data("mine".utf8), base: version) else {
            return XCTFail("conflict expected")
        }
        XCTAssertNotEqual(current, version)
        XCTAssertEqual(disk("notes.md"), "same-uid bypass")
        XCTAssertEqual(store.generation, 1)
        XCTAssertEqual(store.changes(since: 0).map(\.origin), ["external"])
        let reopened = try self.store()
        XCTAssertEqual(reopened.draftList.map(\.status), [.conflict])
        XCTAssertEqual(try reopened.draftData(draft), Data("mine".utf8))
        XCTAssertEqual(try reopened.audit(), [])
    }

    func testCreateNeedsAbsentBaseAndRefusesReservedPaths() throws {
        let store = try store()
        guard case .written = try store.nativeWrite(p("new/dir/file.txt"), Data("x".utf8), base: nil) else { return XCTFail("create") }
        XCTAssertEqual(disk("new/dir/file.txt"), "x")
        guard case .conflict = try store.nativeWrite(p("new/dir/file.txt"), Data("y".utf8), base: nil) else { return XCTFail("cas") }
        XCTAssertEqual(try store.nativeWrite(p("../escape"), Data(), base: nil), .refused("PATH_REFUSED"))
        XCTAssertEqual(try store.nativeWrite(p(".dsh-tmp-x"), Data(), base: nil), .refused("PATH_RESERVED"))
        for reserved in [".plan500-identity", ".dsh-mount-check"] {
            XCTAssertEqual(try store.nativeWrite(p(reserved), Data(), base: nil), .refused("PATH_RESERVED"))
        }
        guard case .written = try store.nativeWrite(p("src/.dsh-mount-check"), Data("x".utf8), base: nil) else {
            return XCTFail("only the workspace root reserves these names")
        }
        XCTAssertEqual(try store.audit(), [])
    }

    func testRestartDuringLinuxLeaseKeepsWriterUnknownAndHeldDraftBytes() throws {
        let first = try store()
        guard case .read(_, let notes) = try first.nativeRead(p("notes.md")) else { return XCTFail("read") }
        guard case .read(_, let app) = try first.nativeRead(p("src/app.js")) else { return XCTFail("read") }
        guard case .granted(let lease) = try first.acquireLease("npm test") else { return XCTFail("lease") }
        XCTAssertEqual(try first.nativeRead(p("notes.md")), .leaseBusy)
        let bytes = Data([0xE8, 0x8D, 0x89, 0x00, 0xFF, 0x0A])
        guard case .draftHeld(let held) = try first.nativeWrite(p("notes.md"), bytes, base: notes) else { return XCTFail("held") }
        guard case .draftHeld(let other) = try first.nativeWrite(p("src/app.js"), Data("native app".utf8), base: app) else {
            return XCTFail("held")
        }
        try put("src/app.js", "linux wrote this")

        let restarted = try store()
        XCTAssertEqual(restarted.recovery.writerUnknown?.fence, lease.fence)
        XCTAssertEqual(restarted.lease?.state, .writerUnknown)
        XCTAssertEqual(restarted.recovery.externalChanges, [])
        XCTAssertEqual(try restarted.draftData(held), bytes)
        XCTAssertEqual(restarted.draftList.map(\.status), [.held, .held])
        XCTAssertEqual(disk("src/app.js"), "linux wrote this")
        guard case .busy = try restarted.acquireLease("again") else { return XCTFail("lease must stay held") }

        let again = try store()
        XCTAssertEqual(again.lease?.fence, lease.fence)
        guard let release = try again.releaseLease(fence: lease.fence, reason: .guestTerminated) else { return XCTFail("release") }
        XCTAssertEqual(release.changed, [p("src/app.js")])
        XCTAssertEqual(release.drafts.map(\.id), [held, other])
        XCTAssertEqual(release.drafts.map(\.status), [.applied, .conflict])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: workspace + "/notes.md")), bytes)
        XCTAssertEqual(disk("src/app.js"), "linux wrote this")
        XCTAssertEqual(again.epoch, 2)
        XCTAssertNil(try again.releaseLease(fence: lease.fence, reason: .completed))
        XCTAssertEqual(try self.store().audit(), [])
    }

    func testSessionRestoresLastCheckpointAndMarksUnfinishedToolsUnknown() throws {
        let first = try store()
        XCTAssertNil(try first.restoreSession())
        _ = try first.checkpointSession(Data("/dsh/home v1".utf8))
        try first.toolStarted("call-write")
        guard case .read(_, let version) = try first.nativeRead(p("notes.md")),
              case .written = try first.nativeWrite(p("notes.md"), Data("tool wrote".utf8), base: version)
        else { return XCTFail("write") }
        try first.toolFinished("call-write", outcome: "ok")
        guard case .granted(let lease) = try first.acquireLease("tool"),
              case .draftHeld(let draft) = try first.nativeWrite(p("src/app.js"), Data("draft".utf8), base: nil)
        else { return XCTFail("draft") }
        _ = try first.releaseLease(fence: lease.fence, reason: .completed)
        try first.toolStarted("call-lost")

        let restarted = try store()
        XCTAssertEqual(restarted.recovery.unknownToolCalls, ["call-lost"])
        let restore = try XCTUnwrap(try restarted.restoreSession())
        XCTAssertEqual(restore.snapshot, Data("/dsh/home v1".utf8))
        XCTAssertEqual(restore.checkpointGeneration, 0)
        XCTAssertEqual(restore.workspaceGeneration, 1)
        XCTAssertTrue(restore.workspaceChanged)
        XCTAssertEqual(restore.unknownToolCalls, ["call-lost"])
        XCTAssertEqual(restore.completedAfterCheckpoint, ["call-write"])
        XCTAssertEqual(restore.drafts.map(\.id), [draft])
        XCTAssertEqual(restore.drafts.map(\.status), [.conflict])
        XCTAssertEqual(try restarted.draftData(draft), Data("draft".utf8))
        XCTAssertEqual(disk("notes.md"), "tool wrote", "tool writes after the checkpoint are not rolled back")

        _ = try restarted.checkpointSession(Data("/dsh/home v2".utf8))
        let again = try XCTUnwrap(try self.store().restoreSession())
        XCTAssertEqual(again.snapshot, Data("/dsh/home v2".utf8))
        XCTAssertFalse(again.workspaceChanged)
        XCTAssertEqual(again.unknownToolCalls, [])
        XCTAssertEqual(again.completedAfterCheckpoint, [])
    }

    func testCompactionPreservesStateAcrossReopen() throws {
        let first = try store()
        first.compactionThreshold = 5
        guard case .granted(let lease) = try first.acquireLease("hold"),
              case .draftHeld(let draft) = try first.nativeWrite(p("src/app.js"), Data("kept".utf8), base: nil)
        else { return XCTFail("draft") }
        _ = try first.releaseLease(fence: lease.fence, reason: .completed)
        var last = ""
        for index in 1...12 {
            guard case .read(_, let version) = try first.nativeRead(p("notes.md")),
                  case .written(let written) = try first.nativeWrite(p("notes.md"), Data("v\(index)".utf8), base: version)
            else { return XCTFail("write \(index)") }
            last = written
        }
        let reopened = try store()
        XCTAssertEqual(reopened.recovery.anomalies, [])
        XCTAssertEqual(reopened.generation, 12)
        XCTAssertEqual(reopened.version(p("notes.md")), last)
        XCTAssertEqual(try reopened.draftData(draft), Data("kept".utf8))
        XCTAssertEqual(reopened.changes(since: 10).map(\.generation), [11, 12])
        XCTAssertEqual(try reopened.audit(), [])
    }

    func testNativeVersionMatchesReadAndRecordsExternalChangesWithoutTrackingDirectories() throws {
        let store = try store()
        guard case .read(_, let read) = try store.nativeRead(p("notes.md")) else { return XCTFail("read") }
        XCTAssertEqual(try store.nativeVersion(p("notes.md")), .entry(read))
        XCTAssertEqual(try store.nativeVersion(p("src")), .directory)
        XCTAssertEqual(try store.nativeVersion(p("missing.txt")), .absent)
        XCTAssertEqual(try store.nativeVersion(p("../x")), .refused("PATH_REFUSED"))
        try put("notes.md", "bypass")
        guard case .entry(let changed) = try store.nativeVersion(p("notes.md")) else { return XCTFail("version") }
        XCTAssertNotEqual(changed, read)
        XCTAssertEqual(store.changes(since: 0).map(\.origin), ["external"])
        // A file replaced by a directory is recorded as gone, never as a tracked directory.
        try FileManager.default.removeItem(atPath: workspace + "/notes.md")
        try FileManager.default.createDirectory(atPath: workspace + "/notes.md", withIntermediateDirectories: false)
        XCTAssertEqual(try store.nativeVersion(p("notes.md")), .directory)
        XCTAssertNil(store.version(p("notes.md")))
        guard case .granted = try store.acquireLease("probe") else { return XCTFail("lease") }
        XCTAssertEqual(try store.nativeVersion(p("src/app.js")), .leaseBusy)
        XCTAssertEqual(try self.store().audit(), [])
    }

    func testNativeReadHonoursTheCallerLimit() throws {
        let store = try store()
        XCTAssertEqual(try store.nativeRead(p("notes.md"), limit: 4), .refused("READ_TOO_LARGE"))
        guard case .read = try store.nativeRead(p("notes.md"), limit: 10) else { return XCTFail("exact limit") }
    }
}
