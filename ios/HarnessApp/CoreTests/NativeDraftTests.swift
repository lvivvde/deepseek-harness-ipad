import Foundation
import XCTest
import HarnessCore

final class NativeDraftTests: XCTestCase {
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
