import XCTest

/// Standalone XCUITest target for an installed, development-signed build. No model calls.
@MainActor
final class AcceptanceUITests: XCTestCase {
    private func isolated() throws -> XCUIApplication {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let root = try XCTUnwrap(env["HARNESS_TEST_ROOT"])
        #if targetEnvironment(simulator)
        let prefix = #"^/Users/[^/]+/Library/Developer/CoreSimulator/Devices/[A-Fa-f0-9-]{36}/data"#
        #else
        let prefix = #"^(/private)?/var/mobile"#
        #endif
        let pattern = prefix + #"/Containers/Data/Application/[A-Fa-f0-9-]{36}/tmp/[A-Za-z0-9_-]+/test-native$"#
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

    private func revealSetting(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["完成"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<3 where !element.exists || !element.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.66))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.37))
            start.press(forDuration: 0.08, thenDragTo: end)
        }
        XCTAssertTrue(element.waitForExistence(timeout: 4))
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

    private func workbench(_ app: XCUIApplication) -> XCUIElement {
        let page = app.webViews.firstMatch
        XCTAssertTrue(app.buttons["native.compose"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(page.buttons["继续"].firstMatch.waitForExistence(timeout: 10))
        skipIntro(page)
        XCTAssertTrue(page.textViews.firstMatch.waitForExistence(timeout: 5))
        return page
    }

    /// The isolated app starts without an in-memory key. Its local refusal
    /// should explain how to configure one, even after the AUTH redaction.
    func testWorkbenchMissingKey() throws {
        let device = XCUIDevice.shared
        let orientation = device.orientation
        defer {
            if (orientation.isPortrait || orientation.isLandscape) && orientation != device.orientation {
                device.orientation = orientation
            }
        }
        device.orientation = .portrait
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        editor.tap()
        editor.typeText("test")
        let send = page.buttons["发送消息"].firstMatch
        enabled(send)
        send.tap()
        let hint = page.staticTexts.matching(NSPredicate(format: "label CONTAINS '设置 → 模型'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 10))
        XCTAssertFalse(page.staticTexts["API 密钥无效"].exists)
        let trajectory = page.descendants(matching: .any).matching(NSPredicate(format: "label == '轨迹'")).firstMatch
        XCTAssertTrue(trajectory.waitForExistence(timeout: 5))
        trajectory.tap()
        let request = page.switches["请求 #1"].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 5))
        request.tap()
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        // The portrait inspector has a single narrow line for the error.
        XCTAssertTrue(hint.isHittable)
        XCTAssertEqual(hint.label, "未填密钥（设置 → 模型）")
        launch(app)
        XCTAssertTrue(app.buttons["native.compose"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["native.recover"].firstMatch.exists)
    }

    private func hideDockedKeyboard(_ keyboard: XCUIElement) {
        // iPad's hide-keyboard key is in the bottom right of the docked keyboard.
        keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.90)).tap()
    }

    private func workbenchTools(in app: XCUIApplication) -> [String] {
        var names = ["native.compose", "native.files", "native.command", "native.status"]
        if app.buttons["native.recover"].firstMatch.exists { names.append("native.recover") }
        return names
    }

    private func checkWorkbenchTools(_ app: XCUIApplication, page: XCUIElement,
                                     avoiding controls: [XCUIElement] = [], waitForTools: Bool = true) {
        let obstacles = controls.map { $0.frame }
        for name in workbenchTools(in: app) {
            let tool = app.buttons[name].firstMatch
            XCTAssertTrue(tool.exists || (waitForTools && tool.waitForExistence(timeout: 5)), name)
            XCTAssertTrue(tool.isHittable, name)
            let frame = tool.frame
            XCTAssertFalse(frame.intersects(page.frame), "\(name) covers workbench content")
            for obstacle in obstacles { XCTAssertFalse(frame.intersects(obstacle), name) }
        }
    }

    // A keyboard element can survive at zero height, or expose only shortcuts.
    @discardableResult
    private func checkDockedKeyboard(_ keyboard: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        let letter = keyboard.keys.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        XCTAssertTrue(letter.wait(for: \.isHittable, toEqual: true, timeout: 5), "Expected a visible letter key")
        let keys = keyboard.frame, window = app.frame
        XCTAssertGreaterThan(keys.height, 90)
        XCTAssertEqual(keys.width, window.width, accuracy: 1)
        // The docked key area ends 3 pt above the window edge in both orientations.
        XCTAssertEqual(keys.maxY, window.maxY, accuracy: 3)
        return letter
    }

    /// Use the on-screen keyboard. typeText simulates hardware input and can hide it.
    func testWorkbenchDockedKeyboard() throws {
        let device = XCUIDevice.shared
        let orientation = device.orientation
        defer {
            if (orientation.isPortrait || orientation.isLandscape) && orientation != device.orientation {
                device.orientation = orientation
            }
        }
        device.orientation = .landscapeLeft
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        let settings = page.otherElements["设置"].firstMatch
        let send = page.buttons["发送消息"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let margin = page.frame.maxY - settings.frame.maxY
        let keyboard = app.keyboards.firstMatch
        let hint = app.staticTexts["native.keyboardHint"].firstMatch
        @discardableResult func checkDocked() -> XCUIElement {
            let key = checkDockedKeyboard(keyboard, in: app)
            XCTAssertFalse(hint.exists)
            XCTAssertTrue(editor.isHittable)
            return key
        }
        func typeLetter(_ key: XCUIElement) {
            let previous = editor.value as? String
            key.tap()
            let entered = editor.value as? String
            XCTAssertNotEqual(entered, previous)
            XCTAssertTrue(entered?.lowercased().contains("a") == true)
        }
        @discardableResult func checkLayout() -> XCUIElement {
            let key = checkDocked()
            XCTAssertTrue(page.frame.contains(editor.frame))
            XCTAssertLessThanOrEqual(page.frame.maxY, keyboard.frame.minY + 1)
            XCTAssertEqual(page.frame.maxY - settings.frame.maxY, margin, accuracy: 3)
            XCTAssertTrue(send.exists)
            XCTAssertTrue(page.frame.contains(send.frame))
            XCTAssertLessThanOrEqual(page.frame.maxY - send.frame.maxY, 60)
            for name in workbenchTools(in: app) {
                let tool = app.buttons[name].firstMatch
                if tool.exists {
                    XCTAssertFalse(tool.frame.intersects(send.frame), "\(name) covers Send")
                }
            }
            return key
        }
        checkWorkbenchTools(app, page: page)
        XCTAssertFalse(hint.exists)
        editor.tap()
        typeLetter(checkLayout())
        checkLayout()
        device.orientation = .portrait
        checkDocked()
        device.orientation = .landscapeLeft
        checkLayout()
        hideDockedKeyboard(keyboard)
        checkWorkbenchTools(app, page: page)
        XCTAssertFalse(keyboard.exists && keyboard.frame.height > 90)
        // A single tap must bring back a usable keyboard without a recovery gesture.
        editor.tap()
        typeLetter(checkLayout())
    }

    #if !targetEnvironment(simulator)
    /// Start with the docked Pinyin keyboard enabled. Leave its candidate uncommitted.
    func testWorkbenchPinyinShortcutClearance() throws {
        let device = XCUIDevice.shared
        let orientation = device.orientation
        defer {
            if (orientation.isPortrait || orientation.isLandscape) && orientation != device.orientation {
                device.orientation = orientation
            }
        }
        device.orientation = .landscapeLeft
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        let keyboard = app.keyboards.firstMatch
        let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        func docked() -> Bool {
            key.waitForExistence(timeout: 5) && key.isHittable && keyboard.frame.height > 120
                && abs(keyboard.frame.width - app.frame.width) <= 1
        }
        editor.tap()
        guard docked() else { throw XCTSkip("请先在 iPad 上展开停靠的拼音全键盘。") }
        key.tap()
        let elements = app.descendants(matching: .any)
        let candidate = elements.matching(NSPredicate(format: "label IN %@", ["啊", "阿", "吖"])).firstMatch
        let pinyin = keyboard.keys.matching(NSPredicate(format: "label CONTAINS '拼'")).firstMatch
        guard (candidate.waitForExistence(timeout: 2) && candidate.frame.midY >= page.frame.maxY - 3)
                || pinyin.exists else { throw XCTSkip("未识别到拼音候选或拼音键。") }
        XCTAssertTrue((editor.value as? String)?.lowercased().contains("a") == true)
        device.orientation = .portrait
        guard app.frame.height > app.frame.width, docked() else { throw XCTSkip("未能切到竖屏全键盘。") }
        device.orientation = .landscapeLeft
        guard app.frame.width > app.frame.height, docked() else { throw XCTSkip("未能恢复横屏全键盘。") }
        // A zero-height keyboard element can outlive its keys. Look for the system shortcut itself.
        let shortcut = elements.matching(NSPredicate(format: "label IN %@", ["Keyboard", "键盘", "拼"])).firstMatch
        let hint = elements.matching(identifier: "native.keyboardHint").firstMatch
        func shortcutsOnly() -> Bool {
            guard shortcut.exists else { return false }
            let frame = shortcut.frame
            return frame.midY > app.frame.maxY - 104 && !frame.isEmpty && frame.width < 82 && frame.height < 82
                && !(keyboard.exists && keyboard.frame.height > 90) && !(key.exists && key.isHittable)
        }
        func checkShortcuts() {
            XCTAssertTrue(hint.exists)
            XCTAssertTrue(hint.label.contains("显示键盘"))
            XCTAssertTrue(!hint.frame.isEmpty && app.frame.contains(hint.frame))
            XCTAssertTrue(shortcut.isHittable)
            XCTAssertFalse(hint.frame.intersects(shortcut.frame))
            checkWorkbenchTools(app, page: page, avoiding: [hint, shortcut], waitForTools: false)
        }
        hideDockedKeyboard(keyboard)
        let dismissed = ProcessInfo.processInfo.systemUptime
        func elapsed() -> TimeInterval { ProcessInfo.processInfo.systemUptime - dismissed }
        guard shortcutsOnly() || (shortcut.waitForExistence(timeout: 5) && shortcutsOnly()) else {
            throw XCTSkip("收起全键盘后未复现仅保留系统快捷栏的状态。")
        }
        for second in [0, 1, 3, 6] {
            let delay = Double(second) - elapsed()
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            if second > 0 { XCTAssertTrue(shortcutsOnly()) }
            print("HARNESS_SAFE shortcut target_s", second, "sample_ms", Int(elapsed() * 1000))
            checkShortcuts()
        }
        XCTAssertTrue(editor.isHittable)
        editor.tap()
        Thread.sleep(forTimeInterval: 1)
        print("HARNESS_SAFE shortcut refocus_since_hide_ms", Int(elapsed() * 1000))
        if shortcutsOnly() {
            checkShortcuts()
            let draft = app.textViews["native.draft"].firstMatch
            let compose = app.buttons["native.compose"].firstMatch
            XCTAssertFalse(draft.exists)
            XCTAssertTrue(compose.isEnabled && compose.isHittable)
            compose.tap()
            XCTAssertTrue(draft.waitForExistence(timeout: 5))
            print("HARNESS_SAFE shortcut refocus draft_opened")
        } else {
            XCTAssertTrue(docked())
            print("HARNESS_SAFE shortcut refocus docked")
        }
    }
    #endif

    #if targetEnvironment(simulator)
    /// Simulated hardware keystrokes must not be inserted into the draft.
    func testNativeKeyboardShortcuts() throws {
        let app = try isolated()
        _ = workbench(app)
        app.typeKey("e", modifierFlags: [.command, .shift])
        let draft = app.textViews["native.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("editing")
        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.buttons["files.new"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["files.close"].firstMatch.tap()
        app.typeKey("k", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.textViews["command.input"].waitForExistence(timeout: 5))
        app.buttons["完成"].firstMatch.tap()
        app.typeKey("i", modifierFlags: [.command, .shift])
        let help = app.buttons["native.keyboardHelp"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        for hint in ["显示键盘", "点工作台空白处", "浮动键盘"] {
            let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", hint)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 3), hint)
        }
        app.navigationBars["键盘与快捷键"].buttons.firstMatch.tap()
        app.buttons["完成"].firstMatch.tap()
        XCTAssertEqual(draft.value as? String, "editing")
    }

    private func sidebarTitle(_ text: String, in page: XCUIElement, before divider: CGFloat) throws -> XCUIElement {
        let titles = page.staticTexts.matching(NSPredicate(format: "label ==[c] %@", text))
        let sidebar = titles.allElementsBoundByAccessibilityElement.filter { $0.frame.maxX < divider }
        XCTAssertEqual(sidebar.count, 1, text)
        let title = try XCTUnwrap(sidebar.first)
        XCTAssertTrue(title.isHittable && page.frame.contains(title.frame), text)
        return title
    }

    private func checkRowActions(_ labels: [String], after title: XCUIElement, in page: XCUIElement) throws {
        let titleFrame = title.frame
        let settings = page.otherElements["设置"].firstMatch
        XCTAssertTrue(settings.isHittable)
        let bottom = settings.frame.minY
        var right = titleFrame.maxX
        for label in labels {
            // Archive and Pin have the same labels in every session.
            let buttons = page.buttons.matching(NSPredicate(format: "label == %@", label))
            let aligned = buttons.allElementsBoundByAccessibilityElement.filter {
                abs($0.frame.midY - titleFrame.midY) <= 2
            }
            XCTAssertEqual(aligned.count, 1, "\(title.label) – \(label)")
            let button = try XCTUnwrap(aligned.first)
            XCTAssertTrue(button.isEnabled && button.isHittable, label)
            let frame = button.frame
            XCTAssertTrue(page.frame.contains(frame), label)
            XCTAssertGreaterThanOrEqual(frame.minX, right, label)
            XCTAssertLessThanOrEqual(frame.maxY, bottom, label)
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 24, label)
            right = frame.maxX
        }
    }

    private func withLandscapeWorkbench(_ test: @MainActor (XCUIApplication, XCUIElement) throws -> Void) throws {
        let device = XCUIDevice.shared
        let original = device.orientation
        defer {
            if (original.isPortrait || original.isLandscape) && original != device.orientation {
                device.orientation = original
            }
        }
        device.orientation = .landscapeLeft
        let app = try isolated()
        try test(app, workbench(app))
    }

    private func newSessionButton(in page: XCUIElement) throws -> XCUIElement {
        // Taller windows also show a brand button above New Session with the same label.
        let buttons = page.buttons.matching(NSPredicate(format: "label == '新建会话'"))
        return try XCTUnwrap(buttons.allElementsBoundByAccessibilityElement.max { $0.frame.midY < $1.frame.midY })
    }

    /// Two local refusals give us distinct histories without a key or network call.
    func testWorkbenchHistoryOpensOnFirstTap() throws {
        try withLandscapeWorkbench { app, page in
            let first = "acorn", second = "cedarbrookextendednotes"
            let settings = page.otherElements["设置"].firstMatch
            let collapse = page.buttons["收起侧边栏"].firstMatch
            let divider = collapse.frame.maxX
            let margin = page.frame.maxY - settings.frame.maxY
            let editor = page.textViews.firstMatch
            let send = page.buttons["发送消息"].firstMatch
            let hint = page.staticTexts.matching(NSPredicate(format: "label CONTAINS '设置 → 模型'")).firstMatch
            @MainActor func startHistory(_ message: String) {
                XCTAssertFalse(hint.exists)
                editor.tap()
                editor.typeText(message)
                enabled(send)
                send.tap()
                XCTAssertTrue(hint.waitForExistence(timeout: 10))
            }

            startHistory(first)
            try newSessionButton(in: page).tap()
            let later = page.buttons["稍后配置"].firstMatch
            if later.waitForExistence(timeout: 3) { later.tap() }
            XCTAssertTrue(page.staticTexts["新会话"].firstMatch.waitForExistence(timeout: 5))
            startHistory(second)

            // Two sessions must fit above Settings even in the short landscape window.
            editor.tap()
            let keyboard = app.keyboards.firstMatch
            checkDockedKeyboard(keyboard, in: app)
            for message in [first, second] {
                let title = try sidebarTitle(message, in: page, before: divider)
                try checkRowActions(["会话“\(title.label)”的操作", "归档会话", "置顶会话"], after: title, in: page)
            }

            let tabs = page.descendants(matching: .any).matching(NSPredicate(format: "label == '轨迹'")).firstMatch
            @MainActor func checkDraft(_ draft: String) {
                expectation(for: NSPredicate(format: "value ==[c] %@", draft), evaluatedWith: editor)
                waitForExpectations(timeout: 5)
            }
            @MainActor func checkTranscript(_ message: String) throws {
                let matches = page.staticTexts.matching(NSPredicate(format: "label ==[c] %@", message))
                XCTAssertTrue(matches.element(boundBy: 2).waitForExistence(timeout: 5), message)
                XCTAssertEqual(page.frame.maxY - settings.frame.maxY, margin, accuracy: 3, message)
                XCTAssertTrue(page.frame.contains(collapse.frame) && collapse.isHittable, message)

                // A clipped message can remain in the accessibility tree above the heading.
                let main = matches.allElementsBoundByAccessibilityElement.filter { $0.frame.minX > divider }
                XCTAssertEqual(main.count, 2, message)
                let heading = try XCTUnwrap(main.min { $0.frame.minX < $1.frame.minX })
                let body = try XCTUnwrap(main.max { $0.frame.minX < $1.frame.minX })
                XCTAssertTrue(page.frame.contains(heading.frame) && heading.isHittable, message)
                XCTAssertTrue(tabs.isHittable)
                XCTAssertGreaterThanOrEqual(body.frame.minY, tabs.frame.maxY, message)
                XCTAssertLessThanOrEqual(body.frame.maxY, hint.frame.minY, message)
                XCTAssertTrue(page.frame.contains(body.frame) && body.isHittable, message)
                XCTAssertTrue(hint.isHittable && hint.frame.minX > divider, message)
            }
            @MainActor func open(_ message: String, restoring draft: String? = nil) throws {
                try sidebarTitle(message, in: page, before: divider).tap()
                try checkTranscript(message)
                if let draft { checkDraft(draft) }
                checkDockedKeyboard(keyboard, in: app)
            }

            let sessions = [(first, "blueorchid"), (second, "yellowrose")]
            for (message, draft) in sessions {
                try open(message)
                XCTAssertFalse(send.isEnabled, "Expected a fresh composer for \(message)")
                if !editor.hasFocus { editor.tap() }
                editor.typeText(draft)
                checkDraft(draft)
                try checkTranscript(message)
                checkDockedKeyboard(keyboard, in: app)
            }
            for (message, draft) in sessions {
                try open(message, restoring: draft)
            }

            let (current, draft) = try XCTUnwrap(sessions.last)
            hideDockedKeyboard(keyboard)
            checkWorkbenchTools(app, page: page)
            XCTAssertFalse(keyboard.exists && keyboard.frame.height > 90)
            checkDraft(draft)
            try checkTranscript(current)
        }
    }

    func testWorkbenchWorkspaceTogglesOnFirstTap() throws {
        try withLandscapeWorkbench { _, page in
            let session = page.staticTexts["新会话"].firstMatch
            XCTAssertTrue(session.wait(for: \.isHittable, toEqual: true, timeout: 5))

            // The composer also names the active workspace. Only tap the sidebar title.
            let divider = page.buttons["收起侧边栏"].firstMatch.frame.maxX
            @MainActor func tapWorkspace() throws {
                let title = try sidebarTitle("默认工作区", in: page, before: divider)
                try checkRowActions(["工作区“默认工作区”的操作", "在“默认工作区”中新建会话"], after: title, in: page)
                title.tap()
            }
            try tapWorkspace()
            XCTAssertTrue(session.waitForNonExistence(timeout: 5), "One tap should collapse the workspace")
            try tapWorkspace()
            XCTAssertTrue(session.wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "One tap should reopen the workspace")
        }
    }

    func testWorkbenchSessionSearchWithDockedKeyboard() throws {
        try withLandscapeWorkbench { app, page in
            let search = page.buttons["搜索会话"].firstMatch
            // The existing session is the text below search, distinct from the New Session button.
            let session = page.staticTexts["新会话"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertTrue(session.waitForExistence(timeout: 5))
            XCTAssertTrue(session.isHittable)
            XCTAssertGreaterThan(session.frame.minY, search.frame.maxY)
            let iconWidth = search.frame.width
            search.tap()

            let keyboard = app.keyboards.firstMatch
            let key = checkDockedKeyboard(keyboard, in: app)
            let field = page.textFields["搜索会话名称"].firstMatch
            XCTAssertTrue(field.isHittable)
            XCTAssertGreaterThan(field.frame.width, iconWidth)
            XCTAssertTrue(session.wait(for: \.isHittable, toEqual: true, timeout: 5),
                          "The current session must remain reachable while searching with the keyboard open")
            XCTAssertGreaterThan(session.frame.minY, field.frame.maxY)
            XCTAssertLessThanOrEqual(session.frame.maxY, keyboard.frame.minY)

            let create = try newSessionButton(in: page)
            let collapse = page.buttons["收起侧边栏"].firstMatch
            let plugins = page.buttons["插件"].firstMatch
            let settings = page.otherElements["设置"].firstMatch
            for control in [create, collapse, plugins, settings] {
                XCTAssertTrue(control.isHittable, control.label)
                XCTAssertTrue(page.frame.contains(control.frame), control.label)
            }
            XCTAssertFalse(create.frame.intersects(collapse.frame))
            XCTAssertLessThanOrEqual(max(create.frame.maxY, collapse.frame.maxY), plugins.frame.minY)
            XCTAssertLessThanOrEqual(session.frame.maxY, settings.frame.minY)

            hideDockedKeyboard(keyboard)
            XCTAssertTrue(key.waitForNonExistence(timeout: 5))
            checkWorkbenchTools(app, page: page)
            XCTAssertTrue(session.isHittable)
            XCTAssertTrue(settings.isHittable)
        }
    }

    /// A pinch in a landscape simulator can type Backspace before undocking.
    /// Start the gesture in portrait and rotate with the keyboard floating.
    func testWorkbenchFloatingKeyboard() throws {
        let device = XCUIDevice.shared
        let orientation = device.orientation
        defer {
            if (orientation.isPortrait || orientation.isLandscape) && orientation != device.orientation {
                device.orientation = orientation
            }
        }
        device.orientation = .portrait
        let app = try isolated()
        let page = workbench(app)
        let bottom = app.frame.maxY - page.frame.maxY
        let editor = page.textViews.firstMatch
        editor.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertEqual(keyboard.frame.width, app.frame.width, accuracy: 1)
        let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 3))
        key.tap()
        let space = keyboard.keys.matching(
            NSPredicate(format: "label IN %@", ["空格", "空格键", "space", "Space"])).firstMatch
        if space.exists { space.tap() }
        let entered = try XCTUnwrap(editor.value as? String)
        XCTAssertFalse(entered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        enabled(page.buttons["发送消息"].firstMatch)
        keyboard.pinch(withScale: 0.43, velocity: -1.8)
        let tools = app.buttons["native.compose"].firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout: 5))

        func checkFloating() {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertLessThan(keyboard.frame.width, app.frame.width * 0.75)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "native.keyboardHint").firstMatch.exists)
            XCTAssertTrue(editor.isHittable)
            XCTAssertTrue(page.frame.contains(editor.frame))
            XCTAssertEqual(editor.value as? String, entered)
            XCTAssertEqual(app.frame.maxY - page.frame.maxY, bottom, accuracy: 3)
        }
        checkFloating()
        device.orientation = .landscapeLeft
        checkFloating()
        device.orientation = .portrait
        checkFloating()

        // Use the system keyboard handle, outside the accessibility keys frame.
        let handle = keyboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.15))
        handle.tap()
        let full = app.buttons.matching(NSPredicate(format: "label IN %@",
            ["Full", "全屏", "全尺寸", "全尺寸键盘", "完整键盘"])).firstMatch
        if full.waitForExistence(timeout: 2) {
            full.tap()
        } else {
            handle.press(forDuration: 0.25, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        }
        XCTAssertTrue(tools.waitForNonExistence(timeout: 5))
        XCTAssertEqual(keyboard.frame.width, app.frame.width, accuracy: 1)
        XCTAssertLessThanOrEqual(page.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertTrue(page.frame.contains(editor.frame))
        XCTAssertEqual(editor.value as? String, entered)
    }
    #endif

    private func restartAfterEditing(_ app: XCUIApplication, expectingCopy: Bool = true) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 3) || app.state == .runningBackgroundSuspended)
        launch(app)
        XCTAssertTrue(app.buttons["native.compose"].firstMatch.waitForExistence(timeout: 15))
        let recover = app.buttons["native.recover"].firstMatch
        if expectingCopy { XCTAssertTrue(recover.waitForExistence(timeout: 5)) }
        else { XCTAssertFalse(recover.exists) }
    }

    func testWorkbenchDraftRecovery() throws {
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        let message = "still editing 712"
        editor.tap()
        editor.typeText(message)
        XCTAssertTrue(page.debugDescription.contains(message))
        restartAfterEditing(app)
        let recover = app.buttons["native.recover"].firstMatch
        XCTAssertFalse(page.debugDescription.contains(message))
        XCTAssertTrue(recover.isHittable)
        XCTAssertFalse(recover.frame.intersects(page.frame), "Recovery must not intercept workbench taps")
        recover.tap()
        app.buttons["drafts.restore"].firstMatch.tap()
        let input = app.textViews["native.draft"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "value == %@", message), evaluatedWith: input)
        waitForExpectations(timeout: 5)
        launch(app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, message)
        XCTAssertFalse(recover.exists)
    }

    func testWorkbenchDraftErased() throws {
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        let send = page.buttons["发送消息"].firstMatch
        editor.tap()
        editor.typeText("x")
        enabled(send)
        XCTAssertEqual(editor.value as? String, "x")
        // Tapping the editor a second time can put the caret before the letter.
        editor.typeText(XCUIKeyboardKey.delete.rawValue)
        expectation(for: NSPredicate(format: "isEnabled == false"), evaluatedWith: send)
        waitForExpectations(timeout: 5)
        // An empty contenteditable paragraph can expose its trailing line break to XCTest.
        let cleared = try XCTUnwrap(editor.value as? String)
        XCTAssertTrue(cleared.isEmpty || cleared == "\n")
        restartAfterEditing(app, expectingCopy: false)
    }

    private func toggleRecovery(_ app: XCUIApplication) {
        app.buttons["native.status"].firstMatch.tap()
        let toggle = app.switches["drafts.enabled"].firstMatch
        revealSetting(toggle, in: app)
        // SwiftUI can expose the whole row as a switch containing the actual control.
        let control = toggle.switches.firstMatch
        (control.exists ? control : toggle).tap()
    }

    func testWorkbenchDraftRecoveryOptOut() throws {
        let app = try isolated()
        let page = workbench(app)
        let editor = page.textViews.firstMatch
        editor.tap()
        editor.typeText("one local copy")
        restartAfterEditing(app)
        let recover = app.buttons["native.recover"].firstMatch
        toggleRecovery(app)
        let confirm = app.buttons["关闭并删除副本"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(recover.waitForNonExistence(timeout: 5))
        launch(app)
        XCTAssertTrue(app.buttons["native.compose"].firstMatch.waitForExistence(timeout: 15))
        skipIntro(page)
        editor.tap()
        editor.typeText("no new copy")
        restartAfterEditing(app, expectingCopy: false)
        toggleRecovery(app)
        app.buttons["完成"].firstMatch.tap()
        skipIntro(page)
        editor.tap()
        editor.typeText("new copy after enabling")
        restartAfterEditing(app)
    }

    func testWorkbenchDraftDoesNotReplaceNative() throws {
        let app = try isolated()
        let editor = workbench(app).textViews.firstMatch
        editor.tap()
        editor.typeText("keep in workbench")
        restartAfterEditing(app)
        let compose = app.buttons["native.compose"].firstMatch
        compose.tap()
        let input = app.textViews["native.draft"]
        input.tap()
        input.typeText("keep this native draft")
        app.buttons["native.recover"].firstMatch.tap()
        let restore = app.buttons["drafts.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertFalse(restore.isEnabled)
        app.buttons["drafts.delete"].firstMatch.tap()
        app.buttons["删除这条草稿"].firstMatch.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        launch(app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "keep this native draft")
        XCTAssertFalse(app.buttons["native.recover"].firstMatch.exists)
    }

    #if targetEnvironment(simulator)
    // Only the isolated simulator test container is shared with the test runner.
    // Seed these edge cases without touching the clipboard or a user's files.
    private func seedNativeDraft(_ data: Data, in app: XCUIApplication) throws -> URL {
        app.terminate()
        let root = try XCTUnwrap(app.launchEnvironment["HARNESS_CANDIDATE_ROOT"])
        let folder = URL(fileURLWithPath: root)
        XCTAssertNotNil(UUID(uuidString: folder.lastPathComponent))
        XCTAssertEqual(folder.deletingLastPathComponent().lastPathComponent, "test-native")
        let file = folder.appendingPathComponent("native-draft.txt")
        try data.write(to: file, options: .withoutOverwriting)
        launch(app)
        return file
    }

    func testUnreadableNativeDraftBlocksRecovery() throws {
        let app = try isolated()
        let editor = workbench(app).textViews.firstMatch
        editor.tap()
        editor.typeText("pending web draft")
        restartAfterEditing(app)
        let bytes = Data([0xff, 0x00])
        let file = try seedNativeDraft(bytes, in: app)
        XCTAssertTrue(app.buttons["native.retryDraft"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews["native.draft"].firstMatch.isEnabled)
        app.buttons["native.recover"].firstMatch.tap()
        let restore = app.buttons["drafts.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertFalse(restore.isEnabled)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testOversizeDraftWarningWhileEditing() throws {
        let device = XCUIDevice.shared
        let orientation = device.orientation
        defer {
            if orientation.isPortrait || orientation.isLandscape { device.orientation = orientation }
        }
        device.orientation = .portrait
        let app = try isolated()
        _ = try seedNativeDraft(Data(repeating: 0x78, count: 65537), in: app)
        let transfer = app.buttons["native.transfer"].firstMatch
        enabled(transfer)
        transfer.tap()
        let page = app.webViews.firstMatch
        skipIntro(page)
        let editor = page.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let warning = app.descendants(matching: .any)["drafts.warning"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        let send = page.buttons["发送消息"].firstMatch
        func checkLayout() {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertTrue(warning.isHittable)
            XCTAssertTrue(send.isHittable)
            XCTAssertTrue(page.frame.contains(send.frame))
            XCTAssertLessThanOrEqual(page.frame.maxY - send.frame.maxY, 60)
            XCTAssertLessThanOrEqual(page.frame.maxY, keyboard.frame.minY + 1)
            XCTAssertTrue(editor.isHittable)
        }
        for direction in [UIDeviceOrientation.portrait, .landscapeLeft] {
            device.orientation = direction
            checkLayout()
        }
        let key = keyboard.keys.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 3))
        key.tap()
        XCTAssertTrue((editor.value as? String)?.lowercased().contains("a") == true)
        checkLayout()
    }
    #endif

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

    private func fillNewFile(_ filename: String, text: String, in app: XCUIApplication) {
        let name = app.textFields["files.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(filename)
        XCTAssertEqual(name.value as? String, filename)

        // Typing the name can hide and then reopen the software keyboard.
        // Wait for the text area to stay put before tapping it once.
        let editor = app.textViews["files.editor"]
        var previous = CGRect.null
        expectation(for: NSPredicate(format: "exists == true AND isHittable == true"), evaluatedWith: editor) {
            let frame = editor.frame
            defer { previous = frame }
            return !frame.isEmpty && frame == previous
        }
        waitForExpectations(timeout: 5)
        editor.tap()
        editor.typeText(text)
        XCTAssertEqual(editor.value as? String, text)
    }

    private func openFile(_ filename: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", filename)).firstMatch
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5), filename)
        row.tap()
        XCTAssertTrue(app.textViews["files.editor"].waitForExistence(timeout: 5))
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
        browse()
        app.buttons["files.new"].tap()
        fillNewFile(filename, text: "hello", in: app)
        app.buttons["files.save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        openFile(filename, in: app)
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
        openFile(filename, in: app)
        XCTAssertTrue(app.buttons["files.export"].exists)
        XCTAssertEqual(editor.value as? String, updated)
        print("HARNESS_SAFE:filesCreated=true,saved=true,reopened=true")
    }

    func testNetworkStatusSeparatesTheModelWebAndLinuxWithoutStartingACheck() throws {
        let app = try isolated()
        app.buttons["native.status"].firstMatch.tap()
        let entry = app.buttons["native.network"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        enabled(entry)
        entry.tap()
        XCTAssertTrue(app.staticTexts["本次运行未配置密钥"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["尚未检查网页连接"].firstMatch.exists)
        XCTAssertTrue(app.buttons["network.check"].firstMatch.isEnabled)
        XCTAssertTrue(app.staticTexts["Git 拉取"].firstMatch.exists)
    }

    /// Keep this test in the app's private directory. Provider pickers are checked separately.
    func testProjectBackup() throws {
        let app = try isolated()
        try roundTripBackup(in: app) {}
    }

    #if targetEnvironment(simulator)
    func testRestoreBackupWhenTheOnlyProjectCannotOpen() throws {
        try restoreWithUnavailableProject("state")
    }

    func testRestoreBackupWhenTheProjectRecordCannotBeRead() throws {
        try restoreWithUnavailableProject("project.json")
    }

    private func restoreWithUnavailableProject(_ component: String) throws {
        let app = try isolated()
        let root = URL(fileURLWithPath: try XCTUnwrap(app.launchEnvironment["HARNESS_CANDIDATE_ROOT"]))
        XCTAssertNotNil(UUID(uuidString: root.lastPathComponent))
        XCTAssertEqual(root.deletingLastPathComponent().lastPathComponent, "test-native")
        let projects = root.appendingPathComponent("projects")
        let files = FileManager.default
        let placeholder = Data("unavailable".utf8)
        var blocked: URL?
        try roundTripBackup(in: app) {
            app.terminate()
            let entries = try files.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)
            XCTAssertEqual(entries.count, 1)
            let original = try XCTUnwrap(entries.first)
            XCTAssertNotNil(UUID(uuidString: original.lastPathComponent))
            let unavailable = original.appendingPathComponent(component)
            try files.moveItem(at: unavailable, to: original.appendingPathComponent("preserved-original"))
            try placeholder.write(to: unavailable, options: .withoutOverwriting)
            blocked = unavailable
        }
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(blocked)), placeholder)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: projects.path).count, 2)
    }
    #endif

    private func roundTripBackup(in app: XCUIApplication, beforeRestart: () throws -> Void) throws {
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), id)
            enabled(button)
            button.tap()
        }
        tap("native.files")
        tap("files.new")
        let editor = app.textViews["files.editor"]
        fillNewFile("saved.txt", text: "draft version", in: app)
        tap("files.save")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        tap("files.backups")
        tap("backup.create")
        XCTAssertTrue(app.buttons["backup.restore"].firstMatch.waitForExistence(timeout: 10))
        try beforeRestart()
        launch(app)
        tap("native.files")
        tap("files.backups")
        XCTAssertTrue(app.buttons["backup.import"].firstMatch.exists)
        XCTAssertTrue(app.buttons["backup.export"].firstMatch.exists)
        tap("backup.restore")
        let name = app.textFields["backup.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let newName = try XCTUnwrap(name.value as? String)
        XCTAssertFalse(newName.isEmpty)
        tap("backup.confirm")
        XCTAssertTrue(app.buttons["backup.confirm"].firstMatch.waitForNonExistence(timeout: 10))
        let active = app.buttons["files.project"].firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 10))
        XCTAssertTrue(active.label.contains(newName))
        openFile("saved.txt", in: app)
        XCTAssertEqual(editor.value as? String, "draft version")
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
        // Send the UTF-8 bytes for 你 independently of the runner's keyboard language.
        command(#"printf '%s\n' "Hello -- Git..." && pwd && node --version && git --version && bash -c 's=$(printf "\344\275\240"); echo chars=${#s}'"#, in: app)
        XCTAssertTrue(app.staticTexts["command.result"].waitForExistence(timeout: 20))
        let output = app.staticTexts["command.output"].label
        for expected in ["Hello -- Git...", "/workspace", "v24.21.0", "git version", "chars=1"] {
            XCTAssertTrue(output.contains(expected))
        }
        print("HARNESS_SAFE:quotedText=true,pwd=true,node=true,git=true,utf8=true")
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
        revealSetting(notices, in: app)
        notices.tap()
        let find = app.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        find.tap()
        // Submit the search before tapping. The keyboard can otherwise move the
        // sheet between XCTest locating the result and delivering its tap.
        find.typeText("QEMU\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'QEMU'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        item.tap()
        let text = app.textViews["notices.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        XCTAssertTrue((text.value as? String)?.contains("GNU GENERAL PUBLIC LICENSE") ?? false)
        print("HARNESS_SAFE:offlineLicense=true")
    }
}
