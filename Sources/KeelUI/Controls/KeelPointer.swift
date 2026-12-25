import AppKit

/// What the pointer does at this moment, as far as the keyboard has to know it (`PLAN.md` A25).
@MainActor
public enum KeelPointer {
    /// The view under a click while the window delivers it.
    fileprivate private(set) static weak var clicked: NSView?

    /// Drops what is being dragged where it came from; true when something was. Esc asks this first, whoever has the keyboard.
    public static var cancelDrag: (() -> Bool)?

    /// The window delivers a press of the mouse button through here.
    public static func deliverClick(_ event: NSEvent, in window: NSWindow, _ send: () -> Void) {
        let content = window.contentView
        clicked = content?.superview.flatMap { frame in frame.hitTest(frame.convert(event.locationInWindow, from: nil)) }
        send()
        clicked = nil
    }
}

extension NSView {
    /// A button, a segment, a tab or a column head acts on a click and leaves the keyboard where it was; Tab still reaches it.
    public var isBeingClicked: Bool { KeelPointer.clicked?.isDescendant(of: self) == true }
}
