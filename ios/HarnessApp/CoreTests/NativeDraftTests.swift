import Foundation
import XCTest
import HarnessCore

final class NativeDraftTests: XCTestCase {
    func testWorkbenchRecoveryRefusesUnreadableOrOccupiedNativeTextAndKeepsBothCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workbench = WorkbenchDrafts(root: root)
        let entry = try XCTUnwrap(workbench.update(session: "s", text: "recover 👋").entries.first)
        let native = NativeDraft(root: root)
        let file = root.appendingPathComponent("native-draft.txt")
        for bytes in [Data([0xff, 0x00]), Data("arrived during recovery".utf8)] {
            try bytes.write(to: file)
            XCTAssertThrowsError(try workbench.restore(entry, into: native))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(try workbench.read().entries, [entry])
        }
        try native.save("")
        XCTAssertTrue(try workbench.restore(entry, into: native).entries.isEmpty)
        XCTAssertEqual(try native.read(), entry.text)
    }

    func testWorkbenchRecoveryRejectsAnEntryEditedOrDisabledSinceTheListOpened() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workbench = WorkbenchDrafts(root: root)
        let native = NativeDraft(root: root)
        let first = try XCTUnwrap(workbench.update(session: "s", text: "first").entries.first)
        let latest = try XCTUnwrap(workbench.update(session: "s", text: "updated").entries.first)
        XCTAssertThrowsError(try workbench.restore(first, into: native))
        XCTAssertEqual(try workbench.read().entries, [latest])
        _ = try workbench.setEnabled(false)
        XCTAssertThrowsError(try workbench.restore(latest, into: native))
        XCTAssertEqual(try native.read(), "")
    }

    func testRecentWorkbenchCopiesFollowTheirConversationAndIgnoreStaleDeletes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = WorkbenchDrafts(root: root)
        for i in 1...6 { _ = try drafts.update(session: "s\(i)", text: "消息 \(i)") }
        let recent = try drafts.read().entries
        XCTAssertEqual(recent.map(\.id), ["s6", "s5", "s4", "s3", "s2"])
        let latest = "继续 👋\n\n  e\u{301}"
        _ = try drafts.update(session: "s2", text: latest)
        _ = try drafts.remove(recent[4])
        _ = try drafts.update(session: "s6", text: "")
        let reopened = try WorkbenchDrafts(root: root).read().entries
        XCTAssertEqual(reopened.map(\.id), ["s2", "s5", "s4", "s3"])
        XCTAssertEqual(Array(try XCTUnwrap(reopened.first).text.utf8), Array(latest.utf8))
    }

    func testAnOversizeEditKeepsTheLastCompleteCopyAndCanStillBeCleared() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let drafts = WorkbenchDrafts(root: root)
        let text = String(repeating: "😀", count: 16384)
        _ = try drafts.update(session: "editing", text: text)
        XCTAssertThrowsError(try drafts.update(session: "editing", text: text + "!"))
        XCTAssertEqual(try drafts.read().entries.first?.text.utf8.count, 65536)
        XCTAssertTrue(try drafts.update(session: "editing", text: "").entries.isEmpty)
    }

    func testTurningOffWorkbenchRecoveryErasesCopiesAndStaysOffAfterRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let before = WorkbenchDrafts(root: root)
        _ = try before.update(session: "first", text: "unsent")
        _ = try before.setEnabled(false)
        let after = WorkbenchDrafts(root: root)
        XCTAssertFalse(try after.read().enabled)
        XCTAssertEqual(try after.update(session: "second", text: "private").entries, [])
        _ = try after.setEnabled(true)
        XCTAssertTrue(try before.read().entries.isEmpty)
        XCTAssertEqual(try after.update(session: "first", text: "new").entries.map(\.text), ["new"])
    }

    func testDraftSurvivesRestartAndLateAcknowledgementCannotClearNewEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = NativeDraft(root: root)
        XCTAssertEqual(try first.read(), "")
        let text = "你好 🐳\n\n  缩进\n"
        try first.save(text)
        let reopened = NativeDraft(root: root)
        XCTAssertEqual(try reopened.read(), text)
        try reopened.save(text + "继续")
        XCTAssertFalse(try reopened.clear(ifUnchanged: text))
        XCTAssertEqual(try reopened.read(), text + "继续")
        XCTAssertTrue(try reopened.clear(ifUnchanged: text + "继续"))
        XCTAssertEqual(try NativeDraft(root: root).read(), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("projects").path))
    }

    func testTransferredCopyCanBeRestoredAfterRestartWithoutOverwritingEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = NativeDraft(root: root)
        let submitted = "第一段\nSecond 🐬"
        try editor.save(submitted)
        XCTAssertTrue(try editor.archive(ifUnchanged: submitted))
        let reopened = NativeDraft(root: root)
        XCTAssertEqual(try reopened.read(), "")
        XCTAssertEqual(try reopened.lastTransfer(), submitted)
        try reopened.save("later")
        XCTAssertFalse(try reopened.archive(ifUnchanged: submitted))
        XCTAssertEqual(try reopened.read(), "later")
        XCTAssertTrue(try reopened.archive(ifUnchanged: "later"))
        XCTAssertEqual(try reopened.lastTransfer(), "later")
        try reopened.forgetTransfer()
        XCTAssertNil(try editor.lastTransfer())
    }
}
