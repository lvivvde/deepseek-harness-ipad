import Foundation
import HarnessCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import WebKit

/// The official frontend and Worker in one WKWebView. Every native call the Worker's bridge makes is
/// answered by `AppHost` with one JSON string; the Worker never sees the key or the workspace.
@MainActor
final class WebHost: NSObject, WKScriptMessageHandlerWithReply, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let host: AppHost
    let assets: AssetServer
    let view: WKWebView
    #if os(iOS)
    /// The terminal key row; the layout places it above the soft keyboard.
    private(set) var keys: TerminalKeyRow!
    typealias KeyboardLayout = HarnessCore.KeyboardLayout
    var onKeyboardLayout: ((KeyboardLayout) -> Void)?
    var onEditorFocus: ((Bool) -> Void)?
    var onWorkbenchDraft: ((String, String?) -> Void)?
    private var keyboard = KeyboardLayout.Tracker() {
        didSet {
            if oldValue.editorFocused != keyboard.editorFocused { onEditorFocus?(keyboard.editorFocused) }
            if oldValue.layout != keyboard.layout { onKeyboardLayout?(keyboard.layout) }
        }
    }
    #endif
    private let logs: URL
    private let opening: Task<WorkspaceLaunch, Error>
    /// The latest Worker event name, for the status line.
    var onEvent: ((String) -> Void)?
    /// Native calls can block (a Linux command, a model read); they never run on the main thread.
    private let calls = DispatchQueue(label: "app.native", qos: .userInitiated, attributes: .concurrent)
    private var started = false
    /// The asset server's origin. Only this page may navigate the view or call the handlers; any other
    /// page (a link in model output, a redirect) would otherwise inherit the project tools and the key.
    private var origin: URL?
    private static let logLimit = 8 << 20

    init(host: AppHost, webRoot: URL, logs: URL, opening: Task<WorkspaceLaunch, Error>) {
        self.opening = opening
        self.host = host; assets = AssetServer(root: webRoot); self.logs = logs
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // A covered or minimised window must not stall the Worker's long timers (model retry backoff,
        // checkpoints). KVC reaches WebKit's `_set…` preference setters.
        // KVC on a key WebKit no longer has raises an Objective-C exception, so each setter is checked first.
        for key in ["hiddenPageDOMTimerThrottlingEnabled", "hiddenPageDOMTimerThrottlingAutoIncreases",
                    "pageVisibilityBasedProcessSuppressionEnabled"]
        where config.preferences.responds(to: NSSelectorFromString("_set\(key.prefix(1).uppercased() + key.dropFirst()):")) {
            config.preferences.setValue(false, forKey: key)
        }
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "native")
        config.userContentController.add(self, name: "log")
        #if os(iOS)
        view.scrollView.delegate = self
        view.scrollView.keyboardDismissMode = .interactive
        keys = TerminalKeyRow(page: view)
        for event in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification,
                      UIResponder.keyboardDidHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: event, object: nil)
        }
        config.userContentController.add(self, name: "terminalState")
        config.userContentController.addUserScript(WKUserScript(source: TerminalKeyRow.bridgeScript,
                                                                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: Self.sidebarStyle,
                                                                injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        #endif
    }

    #if os(iOS)
    /// Only expose this bridge while local recovery is enabled.
    func setDraftMirroring(_ enabled: Bool) {
        let controller = view.configuration.userContentController
        controller.removeScriptMessageHandler(forName: "workbenchDraft")
        if enabled { controller.add(self, name: "workbenchDraft") }
    }
    #endif

    /// Loads the page once; later project opens are forwarded with `projectOpened`.
    func start(_ failed: @escaping (String) -> Void) {
        guard !started else { return }
        started = true
        do {
            try assets.start { [weak self] answer in
                DispatchQueue.main.async {
                    switch answer {
                    case .success(let url): self?.origin = url; self?.view.load(URLRequest(url: url))
                    case .failure:
                        self?.started = false
                        failed("ASSET_SERVER_FAILED")
                    }
                }
            }
        } catch {
            started = false
            failed("ASSET_SERVER_FAILED")
        }
    }

    func reload(_ failed: @escaping (String) -> Void) {
        guard let origin else { start(failed); return }
        view.load(URLRequest(url: origin))
    }

    /// A project the user opened natively after the page loaded becomes a workspace in the Worker. A
    /// page that has not installed yet picks it up from the `projects` call instead.
    func projectOpened(_ project: [String: Any]) {
        guard started, let data = try? JSONSerialization.data(withJSONObject: project) else { return }
        view.evaluateJavaScript("window.candidateProjectOpened?.(\(String(decoding: data, as: UTF8.self)))")
    }

    func saveSession() {
        guard started else { return }
        view.evaluateJavaScript("window.candidateSave?.()")
    }

    /// Pass data as a structured argument, never as interpolated JavaScript. Only the
    /// current official document can receive an explicit transfer from the native editor.
    func writeDraft(_ text: String) async -> String {
        guard trusted(view.url) else { return "unavailable" }
        do {
            let reply = try await view.callAsyncJavaScript("return window.candidateWriteDraft?.(text)",
                                                            arguments: ["text": text], in: nil, contentWorld: .page)
            return reply as? String ?? "unavailable"
        } catch { return "unconfirmed" }
    }

    private func trusted(_ url: URL?) -> Bool {
        guard let origin, let url else { return false }
        return url.scheme == origin.scheme && url.host == origin.host && url.port == origin.port
    }

    private func trusted(_ frame: WKFrameInfo) -> Bool {
        let source = frame.securityOrigin
        return frame.isMainFrame && source.protocol == origin?.scheme && source.host == origin?.host && source.port == origin?.port
    }

    /// The view stays on the asset origin. A link the user follows opens in their browser instead.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // Frames below the page cannot reach the handlers, so only the page itself is held to the origin.
        if action.targetFrame?.isMainFrame == false || trusted(action.request.url) { return .allow }
        openExternally(action)
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        openExternally(action)
        return nil
    }

    /// The system can end the page's process in the background (memory pressure), taking the Worker with
    /// it. The page is loaded again from the asset origin, and the Worker restores from the last checkpoint
    /// as at any start; work after that checkpoint is not kept.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let origin else { return }
        #if os(iOS)
        keys.reset()
        keyboard.editorFocused = false
        #endif
        append(Data(#"{"event":"webcontent-terminated"}"#.utf8))
        onEvent?("webcontent-terminated")
        webView.load(URLRequest(url: origin))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { onEvent?("page-failed") }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { onEvent?("page-failed") }
    }

    private func openExternally(_ action: WKNavigationAction) {
        guard action.navigationType == .linkActivated || action.targetFrame == nil, let url = action.request.url,
              url.scheme == "https" || url.scheme == "http" else { return }
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard trusted(message.frameInfo), let body = message.body as? [String: Any] else {
            replyHandler(nil, "REQUEST_REFUSED"); return
        }
        Task { @MainActor in
            do { _ = try await opening.value }
            catch { replyHandler(nil, "WORKSPACE_OPEN_FAILED"); return }
            handle(body, replyHandler: replyHandler)
        }
    }

    private func handle(_ body: [String: Any], replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        let host = self.host
        nonisolated(unsafe) let request = body
        calls.async {
            let result = host.handle(request)
            let text = JSONSerialization.isValidJSONObject(result)
                ? (try? JSONSerialization.data(withJSONObject: result)).map { String(decoding: $0, as: UTF8.self) } : nil
            Task { @MainActor in
                if let text { replyHandler(text, nil) } else { replyHandler(nil, "REPLY_REFUSED") }
            }
        }
    }

    /// Worker diagnostics: each entry and the file are bounded, appended to the private log directory,
    /// never shown with their details. A full log rolls over to `worker-private.1.log`.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        #if os(iOS)
        // Never pass editor text to the diagnostics handler below.
        if message.name == "workbenchDraft" {
            guard trusted(message.frameInfo), let body = message.body as? [String: Any],
                  let session = body["session"] as? String else { return }
            if let text = body["text"] as? String { onWorkbenchDraft?(session, text) }
            else if body["tooLarge"] as? Bool == true { onWorkbenchDraft?(session, nil) }
            return
        }
        if message.name == "terminalState" {
            if trusted(message.frameInfo), let state = message.body as? [String: Any] {
                keys.update(state)
                keyboard.editorFocused = state["editing"] as? Bool == true
            }
            return
        }
        #endif
        guard trusted(message.frameInfo), let body = message.body as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: body), data.count <= 65536 else { return }
        let event = (body["event"] as? String).map { String($0.prefix(64)) } ?? "log"
        append(data)
        onEvent?(event)
    }

    private func append(_ line: Data) {
        let url = logs.appendingPathComponent("worker-private.log")
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size >= Self.logLimit {
            let previous = logs.appendingPathComponent("worker-private.1.log")
            try? FileManager.default.removeItem(at: previous)
            try? FileManager.default.moveItem(at: url, to: previous)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + Data("\n".utf8))
    }
}

#if os(iOS)
extension WebHost: UIScrollViewDelegate {
    // On touch, revealing controls on hover can consume the first tap in WebKit.
    // Keep the row stable and let the workbench handle clicks, menus and renaming.
    private static let sidebarStyle = """
    (() => {
      const style = document.createElement('style');
      const session = '[role="treeitem"][data-row-key^="session:"][aria-selected]';
      const workspace = '[role="treeitem"][data-row-key^="workspace:"][aria-expanded]';
      const actions = `:is(${session}, ${workspace}) > [class$="_rowActions"]`;
      style.textContent = `
        ${actions} { display: inline-flex; gap: 4px; height: 28px; }
        ${actions} button[class$="_iconButton"] { width: 28px; height: 28px; }
        ${session} > [class$="_rowActions"] { margin-inline-start: 6px; }
        ${session} > [class$="_time"] { display: block; }
        ${session} > [class$="_pinIndicator"] { display: inline-flex; }
        ${workspace} > [class*="_folder"] { display: inline-flex; }
        ${workspace} > [class$="_chevron"] { display: none; }
      `;
      document.head.appendChild(style);
    })()
    """

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        keyboard.editorFocused = false
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard let window = view.window else { return }
        let didHide = notification.name == UIResponder.keyboardDidHideNotification
        let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        guard didHide || frame != nil else { return }
        let localFrame = window.convert(frame ?? .zero, from: window.screen.coordinateSpace)
        let wasDocked = keyboard.layout == .docked
        keyboard.update(frame: localFrame, in: window.bounds, didHide: didHide,
                        bottomSafeArea: window.safeAreaInsets.bottom)
        let docked = keyboard.layout == .docked
        guard docked != wasDocked else { return }
        keys.setKeyboardVisible(docked)

        guard trusted(view.url) else { return }
        view.evaluateJavaScript("""
        (() => {
          const id = 'harness-docked-keyboard';
          document.getElementById(id)?.remove();
          if (!\(docked)) return;
          const style = document.createElement('style');
          style.id = id;
          const sidebar = 'div:has(> [data-shell-overlay]):not([data-sidebar-collapsed]) > :first-child ';
          const sidebarHeader = sidebar + '[data-window-drag]:has(> button + button):has(+ button)';
          const searchHeader = sidebar + '[class$="_sectionHeader"]:has(input[class$="_searchInput"])';
          const chat = '[data-content-phase="active"] > [data-conversation-scroll]';
          const flow = '[data-chat-flow]:not([data-step-process-content])';
          const user = `${chat} ${flow} > [data-chat-flow-kind="user"]`;
          style.textContent = `
            /* Limit the scrollable text, leaving room for the header, controls
               and Send even when the keyboard and a warning share a short view. */
            [data-conversation-scroll] > [data-composer-seat]:focus-within {
              --dsh-composer-text-max-height: clamp(48px, 100dvh - 168px, 336px);
            }
            /* Only the empty session is centered. Keep its own bottom padding. */
            [data-content-phase="hero"] > [data-conversation-scroll] > [data-composer-seat]:focus-within {
              margin-block-start: auto;
            }
            @media (max-height: 360px) {
              /* Keep a short turn visible between the tabs and sticky composer.
                 Let the time and Copy wrap below wide messages. */
              header[data-window-drag]:has([data-conversation-tabs]) { min-height: 0; padding-top: 2px; }
              [data-conversation-tabs] { margin-top: 0; }
              ${chat} div:has(> ${flow} > [data-chat-flow-kind="user"]) { padding-block: 2px; }
              ${user} div:has(> [data-clock="start"]) {
                flex-flow: row-reverse wrap;
                align-items: center;
              }
              ${user} [class$="_bubble"] { padding-block: 4px; }
              ${chat} ${flow} > :is([data-chat-flow-kind="turn-process"], [data-chat-flow-kind="turn-error"]) {
                --dsh-chat-flow-gap: 4px !important;
              }
              ${chat} [data-composer-card] { gap: 4px; }

              /* The brand duplicates New Session. Share its 38px row with the
                 sidebar toggle so a search result still fits above Settings. */
              ${sidebarHeader} > button:first-child { display: none; }
              ${sidebarHeader} {
                align-self: flex-end;
                height: 38px;
                margin-bottom: -38px;
                padding: 0;
              }
              ${sidebarHeader} + button { margin-inline-end: 38px; margin-bottom: 4px; }
              /* Leave two full session rows above Settings. The normal
                 bottom fade would obscure the second row's actions. */
              ${searchHeader} { height: 30px; margin-block: 0; }
              ${searchHeader} + [class$="_listArea"] [class$="_fade"] { display: none; }
              ${searchHeader} + [class$="_listArea"] [class$="_list"] { padding-bottom: 4px; }
            }
          `;
          document.head.appendChild(style);
        })()
        """)
    }

    // OfficialPage already fits above the keyboard. WebKit can also pan the entire
    // full-height page to reveal the caret at its old position. After rotation
    // the bottom inset may already be zero while a docked keyboard is visible.
    // Leave the editor, history and terminal to scroll independently.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.contentOffset.y > 0,
              scrollView.zoomScale == 1, !scrollView.isZooming else { return }
        let inset = scrollView.adjustedContentInset
        if keyboard.layout != .docked && inset.bottom <= 0 {
            // A delayed caret pan can outlive the keyboard inset. Only undo it
            // on a fitted page while the editor still owns focus.
            guard keyboard.editorFocused, keyboard.layout != .floating,
                  !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating,
                  inset.top == 0, scrollView.contentSize.height > 0,
                  scrollView.contentSize.height <= scrollView.bounds.height + 1 else { return }
        }
        scrollView.contentOffset.y = 0
    }
}
#endif
