import CoreGraphics
import HarnessCore
import XCTest

final class KeyboardLayoutTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 800, height: 600)

    func testFocusedEditorKeepsBothSidesClearOfTheUnreportedShortcutBar() {
        for width: CGFloat in [1376, 1032] {
            let screen = CGRect(x: 0, y: 0, width: width, height: 1032)
            var keyboard = KeyboardLayout.Tracker()
            keyboard.editorFocused = true
            keyboard.update(frame: CGRect(x: 0, y: 593, width: width, height: 440), in: screen)
            XCTAssertEqual(keyboard.layout, .docked)
            keyboard.update(frame: .zero, in: screen, didHide: true)
            XCTAssertEqual(keyboard.layout, .hidden)
            let toolbar = keyboard.layout.toolbar(width: width, editorFocused: keyboard.editorFocused)
            guard case .sides(let side) = toolbar else { return XCTFail("expected tools alongside the shortcut bar") }
            XCTAssertGreaterThanOrEqual(side, 236) // Five 44-point buttons with four 4-point gaps.
            XCTAssertGreaterThanOrEqual(width - 2 * side, 360)
            XCTAssertEqual(keyboard.layout.toolbar(width: width, editorFocused: false), .standard)
        }
    }

    func testHidingTheFullKeyboardCanLeaveAReportedShortcutBar() {
        let bar = CGRect(x: 0, y: 530, width: 800, height: 70)
        var keyboard = KeyboardLayout.Tracker()
        keyboard.editorFocused = true
        keyboard.update(frame: CGRect(x: 0, y: 300, width: 800, height: 300), in: window)
        keyboard.update(frame: bar, in: window, didHide: true)
        XCTAssertEqual(keyboard.layout, .shortcuts)
        keyboard.update(frame: bar.offsetBy(dx: 0, dy: 70), in: window, didHide: true)
        XCTAssertEqual(keyboard.layout, .hidden)
        let floating = CGRect(x: 200, y: 530, width: 320, height: 250)
        keyboard.update(frame: floating, in: window, didHide: true)
        XCTAssertEqual(keyboard.layout, .hidden)
    }

    func testNarrowWindowsRaiseToolsOnlyWhileThereCanBeAShortcutBar() {
        for width: CGFloat in [320, 640, 735] {
            for layout in [KeyboardLayout.hidden, .shortcuts] {
                let placement = layout.toolbar(width: width, editorFocused: true)
                guard case .raised(let bottom) = placement else { return XCTFail("tools must clear the shortcut bar") }
                XCTAssertGreaterThanOrEqual(bottom, 70)
            }
            XCTAssertEqual(KeyboardLayout.hidden.toolbar(width: width, editorFocused: false), .standard)
            XCTAssertEqual(KeyboardLayout.floating.toolbar(width: width, editorFocused: true), .standard)
        }
    }

    func testMiniKeepsFiveControlsBesideTheShortcutBarWithoutAnExtraInset() {
        for width: CGFloat in [736, 744, 900, 919] {
            for layout in [KeyboardLayout.hidden, .shortcuts] {
                let placement = layout.toolbar(width: width, editorFocused: true)
                guard case .split(let side) = placement else { return XCTFail("expected tools in one row") }
                XCTAssertGreaterThanOrEqual(side, 168) // 72-point hint and two 44-point targets with gaps.
                XCTAssertGreaterThanOrEqual(width - 2 * side, 376)
            }
            XCTAssertEqual(KeyboardLayout.hidden.toolbar(width: width, editorFocused: false), .standard)
            XCTAssertEqual(KeyboardLayout.floating.toolbar(width: width, editorFocused: true), .standard)
        }
    }

    func testUndockingDoesNotRaiseToolsWhenTheDockedKeyboardHides() {
        let frame = CGRect(x: 160, y: 100, width: 320, height: 250)
        var keyboard = KeyboardLayout.Tracker()
        keyboard.editorFocused = true
        keyboard.update(frame: frame, in: window)
        XCTAssertEqual(keyboard.layout, .floating)
        keyboard.update(frame: .zero, in: window, didHide: true)
        XCTAssertEqual(keyboard.layout.toolbar(width: window.width, editorFocused: true), .standard)
        keyboard.update(frame: CGRect(x: 0, y: 530, width: 800, height: 70), in: window)
        XCTAssertEqual(keyboard.layout, .shortcuts)
    }

    func testZeroHeightFramesAfterUndockingKeepTheFocusedEditorsFloatingKeyboard() {
        let mini = CGRect(x: 0, y: 0, width: 744, height: 1133)
        let floating = CGRect(x: 204, y: 620, width: 334, height: 350)
        let zero = CGRect(x: 0, y: 1133, width: 744, height: 0)
        var keyboard = KeyboardLayout.Tracker()
        keyboard.editorFocused = true
        for didHide in [false, true, false, true] {
            keyboard.update(frame: floating, in: mini, didHide: didHide)
            XCTAssertEqual(keyboard.layout, .floating)
        }
        for _ in 0..<2 {
            keyboard.update(frame: zero, in: mini)
            XCTAssertEqual(keyboard.layout, .floating)
            XCTAssertEqual(keyboard.layout.toolbar(width: mini.width, editorFocused: true), .standard)
        }
        keyboard.editorFocused = false
        XCTAssertEqual(keyboard.layout, .hidden)
        keyboard.editorFocused = true
        XCTAssertEqual(keyboard.layout, .hidden)
    }

    func testFloatingKeyboardClippingTopLeftCornerDoesNotSuggestShowingKeyboard() {
        let frame = CGRect(x: -250, y: -180, width: 320, height: 250)
        let layout = KeyboardLayout(frame: frame, in: window)
        XCTAssertEqual(layout, .floating)
        XCTAssertFalse(layout.occupiesBottom)
    }

    func testShortcutBarMustSpanTheBottomOfTheWindow() {
        let bar = CGRect(x: 0, y: 530, width: 800, height: 70)
        let layout = KeyboardLayout(frame: bar, in: window)
        XCTAssertEqual(layout, .shortcuts)
        XCTAssertTrue(layout.occupiesBottom)
        XCTAssertEqual(KeyboardLayout(frame: bar.offsetBy(dx: 0, dy: -530), in: window), .floating)
        XCTAssertEqual(KeyboardLayout(frame: bar.offsetBy(dx: -480, dy: 0), in: window), .floating)
    }

    func testNarrowWindowDistinguishesFullKeyboardAndBarWithIdenticalVisibleStrips() {
        let narrow = CGRect(x: 0, y: 0, width: 320, height: 600)
        let bar = CGRect(x: -480, y: 530, width: 800, height: 70)
        let full = CGRect(x: -480, y: 530, width: 800, height: 300)
        XCTAssertEqual(KeyboardLayout(frame: bar, in: narrow), .shortcuts)
        XCTAssertEqual(KeyboardLayout(frame: full, in: narrow), .docked)
    }

    func testFullKeyboardOnlyOccupiesBottomWhenDocked() {
        let frame = CGRect(x: 0, y: 300, width: 800, height: 300)
        let docked = KeyboardLayout(frame: frame.offsetBy(dx: 1, dy: -1), in: window)
        XCTAssertEqual(docked, .docked)
        XCTAssertTrue(docked.occupiesBottom)
        let floating = CGRect(x: 150, y: 200, width: 320, height: 250)
        XCTAssertEqual(KeyboardLayout(frame: floating, in: window), .floating)
        let hidden = KeyboardLayout(frame: frame.offsetBy(dx: 0, dy: 300), in: window)
        XCTAssertEqual(hidden, .hidden)
        XCTAssertFalse(hidden.occupiesBottom)
        XCTAssertEqual(KeyboardLayout(frame: .zero, in: window), .hidden)
    }
}
