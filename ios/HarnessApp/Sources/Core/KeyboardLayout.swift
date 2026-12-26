import CoreGraphics

public enum KeyboardLayout: Sendable {
    case hidden, shortcuts, floating, docked

    public var occupiesBottom: Bool { self == .docked || self == .shortcuts }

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
}
