import XCTest

/// Standalone XCUITest target for an installed, development-signed build. No model calls.
@MainActor
final class AcceptanceUITests: XCTestCase {
    private func isolated() throws -> XCUIApplication {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let root = try XCTUnwrap(env["HARNESS_TEST_ROOT"])
        let pattern = #"^(/private)?/var/mobile/Containers/Data/Application/[A-Fa-f0-9-]{36}/tmp/[A-Za-z0-9_-]+/test-native$"#
        guard root.range(of: pattern, options: .regularExpression) != nil else {
            throw NSError(domain: "TestRootRefused", code: 1)
        }
        let app = XCUIApplication(bundleIdentifier: env["HARNESS_TEST_BUNDLE_ID"] ?? "org.lvivvde.harness.candidate")
        app.launchEnvironment["HARNESS_CANDIDATE_ROOT"] = root + "/" + UUID().uuidString
        launch(app)
        return app
    }

    private func launch(_ app: XCUIApplication) {
        if app.state != .notRunning { app.terminate() }
        app.launch()
        XCTAssertTrue(app.buttons["native.status"].firstMatch.waitForExistence(timeout: 10))
    }

    private func enabled(_ button: XCUIElement, timeout: TimeInterval = 20) {
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: button)
        waitForExpectations(timeout: timeout)
    }

    private func skipIntro(_ page: XCUIElement) {
        for label in ["继续", "稍后配置", "继续", "稍后配置"] {
            let button = page.buttons[label].firstMatch
            if button.exists && button.isHittable {
                button.tap()
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }

    func testNativeDraft() throws {
        let app = try isolated()
        let message = "swift draft 712"
        let input = app.textViews["native.draft"]
        XCTAssertTrue(app.buttons["native.compose"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["native.compose"].firstMatch.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(message)
        XCTAssertEqual(input.value as? String, message)
        Thread.sleep(forTimeInterval: 0.5)
        launch(app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, message)
        let transfer = app.buttons["native.transfer"]
        enabled(transfer)
        transfer.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        let page = app.webViews.firstMatch
        skipIntro(page)
        XCTAssertTrue(page.debugDescription.contains(message))
        launch(app)
        let compose = app.buttons["native.compose"].firstMatch
        XCTAssertTrue(compose.waitForExistence(timeout: 10))
        compose.tap()
        let history = app.buttons["native.history"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        app.buttons["恢复上次放入的草稿"].firstMatch.tap()
        XCTAssertEqual(input.value as? String, message)
        print("HARNESS_SAFE:restored=true,transferred=true,backup=true")
    }

    func testNativeFiles() throws {
        let app = try isolated()
        let filename = "readme.md"
        let editor = app.textViews["files.editor"]
        func browse() {
            app.buttons["native.files"].firstMatch.tap()
            XCTAssertTrue(app.buttons["files.new"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["files.import"].exists)
        }
        func read() {
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
        }
        browse()
        app.buttons["files.new"].tap()
        let name = app.textFields["files.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(filename)
        editor.tap()
        editor.typeText("hello")
        app.buttons["files.save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        read()
        XCTAssertEqual(editor.value as? String, "hello")
        editor.tap()
        editor.typeText(" world")
        let updated = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(updated.contains("world") && updated.contains("hello"))
        let save = app.buttons["files.save"]
        enabled(save)
        save.tap()
        let dismissed = editor.waitForNonExistence(timeout: 5)
        if !dismissed {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "save-failed"
            add(screenshot)
        }
        XCTAssertTrue(dismissed)
        launch(app)
        browse()
        read()
        XCTAssertTrue(app.buttons["files.export"].exists)
        XCTAssertEqual(editor.value as? String, updated)
        print("HARNESS_SAFE:filesCreated=true,saved=true,reopened=true")
    }

    private func command(_ line: String, in app: XCUIApplication) {
        app.buttons["native.command"].firstMatch.tap()
        let field = app.textViews["command.input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(line)
        XCTAssertEqual(field.value as? String, line)
        let run = app.buttons["command.run"]
        enabled(run, timeout: 45)
        run.tap()
    }

    func testNativeCommands() throws {
        let app = try isolated()
        command(#"printf '%s\n' "Hello -- Git..." && pwd && node --version && git --version"#, in: app)
        XCTAssertTrue(app.staticTexts["command.result"].waitForExistence(timeout: 20))
        let output = app.staticTexts["command.output"].label
        for expected in ["Hello -- Git...", "/workspace", "v24.21.0", "git version"] {
            XCTAssertTrue(output.contains(expected))
        }
        print("HARNESS_SAFE:quotedText=true,pwd=true,node=true,git=true")
    }

    // A slow project operation must not be killed at the guest's former 60-second limit.
    // Stay offline so a failed assertion cannot be due to a slow or unavailable remote.
    func testNativeCommandSurvivesOneMinute() throws {
        let app = try isolated()
        command("sleep 63 && git --version", in: app)
        XCTAssertTrue(app.staticTexts["command.result"].waitForExistence(timeout: 100))
        XCTAssertTrue(app.staticTexts["command.output"].label.contains("git version"))
    }

    func testNativeStop() throws {
        let app = try isolated()
        command("sleep 100", in: app)
        let stop = app.buttons["command.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        let result = app.staticTexts["command.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 12))
        XCTAssertTrue(result.label.contains("已取消"))
        print("HARNESS_SAFE:commandCancelled=true")
    }

    func testNativeNotices() throws {
        let app = try isolated()
        app.buttons["native.status"].firstMatch.tap()
        let notices = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'native.notices' OR label == '开源许可'")).firstMatch
        for _ in 0..<3 where !notices.exists || !notices.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37))
            start.press(forDuration: 0.08, thenDragTo: end)
        }
        XCTAssertTrue(notices.waitForExistence(timeout: 4))
        notices.tap()
        let find = app.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        find.typeText("QEMU")
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'QEMU'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        let text = app.textViews["notices.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        XCTAssertTrue((text.value as? String)?.contains("GNU GENERAL PUBLIC LICENSE") ?? false)
        print("HARNESS_SAFE:offlineLicense=true")
    }
}
