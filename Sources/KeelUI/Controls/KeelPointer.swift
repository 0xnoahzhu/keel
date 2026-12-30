import AppKit

/// What the pointer does at this moment, as far as the keyboard has to know it (`PLAN.md` A25).
@MainActor
public enum KeelPointer {
    /// The view under a click while the window delivers it.
    fileprivate private(set) static weak var clicked: NSView?

    /// Drops what is being dragged where it came from; true when something was. Esc asks this first, whoever has the keyboard.
    public static var cancelDrag: (() -> Bool)?

    /// Whether the left button is down at this moment, whatever events Keel has seen of it. A test has no real button and answers for its own.
    public static var isButtonDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 == 1 }

    /// A button that repeats asks this before every further step: the hand is still down, and no release waits in the queue of events.
    /// While the main thread stands still a release only waits, and a repeat that trusts `mouseUp` alone steps once more after it (`PLAN.md` A168).
    public static var isStillHeld: Bool {
        isButtonDown() && NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: false) == nil
    }

    /// The window delivers a press of the mouse button through here.
    public static func deliverClick(_ event: NSEvent, in window: NSWindow, _ send: () -> Void) {
        let content = window.contentView
        clicked = content?.superview.flatMap { frame in frame.hitTest(frame.convert(event.locationInWindow, from: nil)) }
        send()
        clicked = nil
    }

    private static var userScrollDepth = 0
    private static var reparentingDepth = 0

    /// True while a live view subtree is moving directly between two windows (e.g. docked Peek card entering or leaving
    /// `PeekFloatingPanel`), so transient `window == nil` transitions do not cancel an active drag or tear down Liquid Glass (`A235`).
    public static var isReparentingBetweenWindows: Bool { reparentingDepth > 0 }

    /// Runs `body` while marking transient `window == nil` transitions as an intentional cross-window move (`A235`).
    public static func withWindowReparenting<T>(_ body: () -> T) -> T {
        reparentingDepth += 1
        defer { reparentingDepth = max(0, reparentingDepth - 1) }
        return body()
    }

    /// True while the window is delivering a real user scroll-wheel or scroller event (`PLAN.md` A182).
    public static var isDeliveringUserScroll: Bool { userScrollDepth > 0 }

    /// Marks window scroll-wheel or scroller delivery as user-initiated so any `KeelPointerGuard` surface
    /// can distinguish the person's own scrolling from a programmatic scroll or content shift (`PLAN.md` A182).
    public static func withUserScroll(_ run: () -> Void) {
        userScrollDepth += 1
        defer { userScrollDepth = max(0, userScrollDepth - 1) }
        run()
    }

    /// True when `view` is visible and no sheet, popover, menu, or lock cover lies above it at `windowPoint`.
    public static func isExposedAt(_ windowPoint: NSPoint, in view: NSView) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor else { return false }
        guard let window = view.window, let contentView = window.contentView else { return true }
        let hitPoint = contentView.superview.map { $0.convert(windowPoint, from: nil) }
            ?? contentView.convert(windowPoint, from: nil)
        guard let hit = contentView.hitTest(hitPoint) else { return false }
        return hit === view || hit.isDescendant(of: view)
    }
}

/// Watches a control's window, hiding, window key loss, and modal covers (`KeelPointerCover`), calling `onEnd` so the control
/// lets go cleanly instead of keeping a stuck press, drag, or hover look (`PLAN.md` A137).
@MainActor
public final class KeelPressEnd: NSView {
    /// `clearHover` is `true` when the control left the window, hid, or was covered; `false` when the window only lost key focus.
    public var onEnd: (_ clearHover: Bool) -> Void
    private weak var observedWindow: NSWindow?
    private static let watchers = NSHashTable<KeelPressEnd>.weakObjects()

    public init(onEnd: @escaping (_ clearHover: Bool) -> Void) {
        self.onEnd = onEnd
        super.init(frame: .zero)
        setAccessibilityElement(false)
        Self.watchers.add(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Attaches a `KeelPressEnd` watcher to `view`.
    @discardableResult
    public static func watch(_ view: NSView, onEnd: @escaping (_ clearHover: Bool) -> Void) -> KeelPressEnd {
        let watcher = KeelPressEnd(onEnd: onEnd)
        view.addSubview(watcher)
        return watcher
    }

    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if let old = observedWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: old)
            observedWindow = nil
        }
        if newWindow == nil, !KeelPointer.isReparentingBetweenWindows { onEnd(true) }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            observedWindow = window
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: window
            )
        } else if !KeelPointer.isReparentingBetweenWindows {
            onEnd(true)
        }
    }

    override public func viewDidHide() {
        super.viewDidHide()
        onEnd(true)
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        onEnd(false)
    }

    /// Ends presses, drags, and hover on every watched control now standing behind `cover` in that window.
    static func cancelCovered(by cover: KeelPointerCover) {
        for watcher in watchers.allObjects
            where (watcher.window?.contentView as? any KeelPointerCovering)?.pointerCover === cover
            && cover.isBehind(watcher) {
            watcher.onEnd(true)
        }
    }
}

extension NSView {
    /// A button, a segment, a tab or a column head acts on a click and leaves the keyboard where it was; Tab still reaches it.
    public var isBeingClicked: Bool { KeelPointer.clicked?.isDescendant(of: self) == true }
}
