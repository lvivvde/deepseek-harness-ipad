import CoreGraphics

public enum KeyboardLayout: Sendable {
    case hidden, shortcuts, floating, docked

    public var occupiesBottom: Bool { self == .docked || self == .shortcuts }

    public enum Toolbar: Equatable, Sendable {
        case standard, sides(width: CGFloat), raised(bottom: CGFloat)
    }

    /// iPad can keep a centered shortcut strip over the focused editor's tools
    /// even when it reports an empty keyboard frame. Leave its center clear.
    public func toolbar(width: CGFloat, editorFocused: Bool) -> Toolbar {
        guard self == .shortcuts || (self == .hidden && editorFocused) else { return .standard }
        let side = ((width - 400) / 2).rounded(.down)
        // Five 44-point targets, 4-point gaps, and a margin at either edge.
        return side >= 260 ? .sides(width: side) : .raised(bottom: 72)
    }

    /// The keyboard frame and window bounds must be in the same coordinate space.
    public init(frame: CGRect, in window: CGRect) {
        let overlap = window.intersection(frame)
        if overlap.isEmpty {
            self = .hidden
        } else if overlap.width >= window.width - 1 && overlap.maxY >= window.maxY - 1 {
            // A full keyboard can overlap just a thin strip of a multitasking window.
            self = frame.height <= 90 ? .shortcuts : .docked
        } else {
            self = .floating
        }
    }

    /// A hide can follow an undock. Keep the floating layout until the next
    /// frame notification instead of treating that transition as a shortcut bar.
    public func afterHide(frame: CGRect, in window: CGRect) -> KeyboardLayout {
        if KeyboardLayout(frame: frame, in: window) == .shortcuts { return .shortcuts }
        return self == .floating ? .floating : .hidden
    }
}
