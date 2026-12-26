import CoreGraphics
import HarnessCore
import XCTest

final class KeyboardLayoutTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 800, height: 600)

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
