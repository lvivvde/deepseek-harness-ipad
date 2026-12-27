#if os(iOS)
import UIKit
import WebKit

/// Terminal keys the soft keyboard lacks (#23), shown above it only while the official terminal has focus.
/// Keys write through the terminal pane's own input seam (`harnessTerminalInput`, added by prepare.mjs);
/// all of them pause while an input method is composing, and Ctrl is sticky for the next letter only.
@MainActor
final class TerminalKeyRow: UIView {
    weak var page: WKWebView?
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 44) }
    private var terminalFocused = false
    private var composing = false
    private var keyboardVisible = false
    private var sticky = false
    private var buttons: [UIButton] = []
    private var control: UIButton? { buttons.first { $0.title(for: .normal) == "Ctrl" } }

    init(page: WKWebView) {
        self.page = page
        super.init(frame: .zero)
        backgroundColor = .secondarySystemBackground
        let scroll = UIScrollView()
        let stack = UIStackView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.spacing = 4
        addSubview(scroll); scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let keys = [("Esc", "\u{1B}"), ("Tab", "\t"), ("Ctrl", ""), ("↑", "\u{1B}[A"), ("↓", "\u{1B}[B"),
                    ("←", "\u{1B}[D"), ("→", "\u{1B}[C"), ("|", "|"), ("~", "~"), ("/", "/"), ("-", "-")]
        for (title, data) in keys {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.widthAnchor.constraint(equalToConstant: 48).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.press(title: title, data: data) }, for: .touchUpInside)
            stack.addArrangedSubview(button)
            buttons.append(button)
        }
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The page's focus and composition report; a reload or terminated page reports nothing, so
    /// `reset` clears the row as well.
    func update(_ state: [String: Any]) {
        terminalFocused = state["focused"] as? Bool == true
        composing = state["composing"] as? Bool == true
        if state["sticky"] as? Bool == false || !terminalFocused || composing { sticky = false }
        for button in buttons { button.isEnabled = !composing }
        refresh()
    }

    func reset() { update([:]) }

    func setKeyboardVisible(_ visible: Bool) {
        keyboardVisible = visible
        refresh()
    }

    private func refresh() {
        let hide = !terminalFocused || !keyboardVisible
        if hide != isHidden { isHidden = hide }
        if hide && sticky {
            sticky = false
            page?.evaluateJavaScript("window.harnessStickyControl = false", completionHandler: nil)
        }
        control?.backgroundColor = sticky ? .systemBlue.withAlphaComponent(0.2) : .clear
    }

    private func press(title: String, data: String) {
        guard terminalFocused, keyboardVisible, !composing, let page else { return }
        if title == "Ctrl" {
            sticky.toggle()
            control?.backgroundColor = sticky ? .systemBlue.withAlphaComponent(0.2) : .clear
            page.evaluateJavaScript("window.harnessStickyControl = \(sticky ? "true" : "false")", completionHandler: nil)
            return
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject: [data]) else { return }
        page.evaluateJavaScript("window.harnessSendTerminal?.(\(String(decoding: encoded, as: UTF8.self))[0])", completionHandler: nil)
    }

    /// Reports focus and composition to the row and turns a sticky Ctrl plus the next typed letter into
    /// its control character. Text an input method commits is never rewritten.
    static let bridgeScript = """
    (() => {
      let composing = false;
      const terminal = () => document.activeElement?.closest('.xterm');
      const report = () => window.webkit.messageHandlers.terminalState.postMessage({
        editing: !!(document.activeElement?.isContentEditable || document.activeElement?.matches?.('textarea:read-write,input:read-write')),
        focused: !!terminal(), composing, sticky: !!window.harnessStickyControl
      });
      window.harnessSendTerminal = data => {
        const root = terminal();
        if (!root || composing || typeof root.harnessTerminalInput !== 'function') return false;
        root.harnessTerminalInput(data);
        window.harnessStickyControl = false;
        report(); return true;
      };
      document.addEventListener('focusin', report);
      document.addEventListener('focusout', () => setTimeout(report, 0));
      document.addEventListener('compositionstart', () => {
        composing = true; window.harnessStickyControl = false; report();
      }, true);
      document.addEventListener('compositionend', event => {
        // An iPad prediction can be followed by an extra empty end event.
        // xterm reads its textarea on every end and would send the word twice.
        if (!composing && event.data === '' && event.target.closest?.('.xterm')) {
          event.stopPropagation();
          return;
        }
        composing = false;
        report();
      }, true);
      const control = (event, value) => {
        if (!window.harnessStickyControl || composing || event.isComposing || !event.cancelable) return;
        if (typeof value !== 'string' || value.length !== 1 || value.charCodeAt(0) > 127) return;
        const code = value.toUpperCase().charCodeAt(0);
        if (code < 64 || code > 95) return;
        if (!window.harnessSendTerminal(String.fromCharCode(code & 31))) return;
        event.preventDefault();
        event.stopPropagation();
      };
      // xterm handles ordinary letters on keydown and can suppress beforeinput.
      // The first IME key (229) can arrive before compositionstart.
      document.addEventListener('keydown', event => {
        if (event.keyCode === 229 || event.ctrlKey || event.metaKey || event.altKey) return;
        control(event, event.key);
      }, true);
      document.addEventListener('beforeinput', event => {
        if (event.inputType === 'insertText') control(event, event.data);
      }, true);
    })();
    """
}
#endif
