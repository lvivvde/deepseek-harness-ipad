import CoreGraphics

public enum KeyboardLayout: Equatable, Sendable {
    case hidden, shortcuts, floating, docked
    case liftedShortcuts(bottom: CGFloat)
    private static let shortcutHeight: CGFloat = 90

    public var occupiesBottom: Bool { self == .docked || self == .shortcuts }

    public enum Toolbar: Equatable, Sendable {
        case standard, sides(width: CGFloat), split(width: CGFloat), raised(bottom: CGFloat)
    }

    /// iPad can keep a centered shortcut strip over the focused editor's tools
    /// even when it reports an empty keyboard frame. Leave its center clear.
    public func toolbar(width: CGFloat, editorFocused: Bool) -> Toolbar {
        if case .liftedShortcuts(let bottom) = self {
            return editorFocused ? .raised(bottom: bottom) : .standard
        }
        guard self == .shortcuts || (self == .hidden && editorFocused) else { return .standard }
        let side = ((width - 400) / 2).rounded(.down)
        // Five 44-point targets, 4-point gaps, and a margin at either edge.
        if side >= 260 { return .sides(width: side) }
        // A portrait mini can fit the hint and two icons on the left and
        // three icons on the right without taking any height from the page.
        let compactSide = ((width - 376) / 2).rounded(.down)
        return compactSide >= 180 ? .split(width: compactSide) : .raised(bottom: 72)
    }

    /// The keyboard frame and window bounds must be in the same coordinate space.
    public init(frame: CGRect, in window: CGRect) {
        let overlap = window.intersection(frame)
        if overlap.isEmpty {
            self = .hidden
        } else if overlap.width >= window.width - 1 && overlap.maxY >= window.maxY - 1 {
            // A full keyboard can overlap just a thin strip of a multitasking window.
            self = frame.height <= Self.shortcutHeight ? .shortcuts : .docked
        } else {
            self = .floating
        }
    }

    /// Undocking can deliver both hide notifications and a final pair of
    /// zero-height frames while the same editor keeps its floating keyboard.
    public struct Tracker {
        public init() {}
        public var editorFocused = false {
            didSet {
                if !editorFocused {
                    floatingWhileEditing = false
                    bottomStrip = nil
                    if case .liftedShortcuts = reported { reported = .hidden }
                }
            }
        }
        private var reported = KeyboardLayout.hidden
        private var floatingWhileEditing = false
        private var bottomStrip: (size: CGSize, visibleHeight: CGFloat)?
        public var layout: KeyboardLayout { floatingWhileEditing ? .floating : reported }

        public mutating func update(frame: CGRect, in window: CGRect, didHide: Bool = false,
                                    bottomSafeArea: CGFloat = 0) {
            let next = KeyboardLayout(frame: frame, in: window)
            // With uncommitted Pinyin the reported frame can move up while a
            // full-width touch region stays at the bottom. Match the entire
            // frame, but clear only the part visible in this window.
            if next == .floating, let bottomStrip,
               window.intersection(frame).width >= window.width - 1,
               abs(frame.width - bottomStrip.size.width) <= 1, abs(frame.height - bottomStrip.size.height) <= 1 {
                reported = .liftedShortcuts(bottom: max(0, bottomStrip.visibleHeight + 4 - bottomSafeArea))
                return
            }
            bottomStrip = editorFocused && next == .shortcuts ? (frame.size, window.intersection(frame).height) : nil
            if frame.height > 0 {
                floatingWhileEditing = editorFocused && next == .floating && frame.height > KeyboardLayout.shortcutHeight
                    && (!didHide || floatingWhileEditing)
            }
            reported = didHide && next != .shortcuts ? .hidden : next
        }
    }
}
