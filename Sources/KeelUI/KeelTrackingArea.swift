import AppKit

/// What lies in front of the rest of a window: a sheet, a question or the lock screen. The views behind it do not react to the
/// pointer, although AppKit tells every tracking area under the pointer about it, covered or not.
@MainActor
public final class KeelPointerCover {
    /// The surfaces that can be used while something covers the rest; `nil` when nothing does.
    public var reachable: [NSView]? {
        didSet {
            if reachable != nil {
                KeelPressEnd.cancelCovered(by: self)
            }
            for view in pointedAt.allObjects where isBehind(view) {
                pointedAt.remove(view)
                waiting.add(view)
                enterOrExit(.mouseExited, at: view).map(view.mouseExited)
            }
            for view in waiting.allObjects where !isBehind(view) {
                waiting.remove(view)
                pointedAt.add(view)
                enterOrExit(.mouseEntered, at: view).map(view.mouseEntered)
            }
        }
    }

    /// Views that were told that the pointer is on them.
    private let pointedAt = NSHashTable<NSView>.weakObjects()
    /// Views behind the cover that the pointer is on: they are told when the cover goes.
    private let waiting = NSHashTable<NSView>.weakObjects()

    public init() {}

    public func isBehind(_ view: NSView) -> Bool {
        guard let reachable else { return false }
        return !reachable.contains { view.isDescendant(of: $0) }
    }

    fileprivate func pointerEntered(_ view: NSView, with event: NSEvent) {
        if isBehind(view) {
            waiting.add(view)
        } else {
            pointedAt.add(view)
            view.mouseEntered(with: event)
        }
    }

    fileprivate func pointerExited(_ view: NSView, with event: NSEvent) {
        waiting.remove(view)
        pointedAt.remove(view)
        if !isBehind(view) { view.mouseExited(with: event) }
    }

    fileprivate func pointerMoved(_ view: NSView, with event: NSEvent) {
        guard !isBehind(view) else { return }
        pointedAt.add(view)
        view.mouseMoved(with: event)
    }

    private func enterOrExit(_ type: NSEvent.EventType, at view: NSView) -> NSEvent? {
        guard let window = view.window else { return nil }
        return NSEvent.enterExitEvent(
            with: type, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil
        )
    }
}

/// The root view of a window in which something can cover the rest.
@MainActor
public protocol KeelPointerCovering: NSView {
    var pointerCover: KeelPointerCover { get }
}

/// A tracking area whose view hears of the pointer only while nothing lies in front of it.
public final class KeelTrackingArea: NSTrackingArea {
    /// AppKit does not keep the owner of a tracking area.
    private let gate: Gate

    @MainActor
    public init(rect: NSRect, options: NSTrackingArea.Options, owner: NSView, userInfo: [AnyHashable: Any]? = nil) {
        let gate = Gate(view: owner)
        self.gate = gate
        super.init(rect: rect, options: options, owner: gate, userInfo: userInfo)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    @MainActor
    private final class Gate: NSResponder {
        private weak var view: NSView?

        init(view: NSView) {
            self.view = view
            super.init()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("Programmatic AppKit only")
        }

        private var cover: KeelPointerCover? {
            (view?.window?.contentView as? any KeelPointerCovering)?.pointerCover
        }

        override func mouseEntered(with event: NSEvent) {
            guard let view else { return }
            if let cover { cover.pointerEntered(view, with: event) } else { view.mouseEntered(with: event) }
        }

        override func mouseExited(with event: NSEvent) {
            guard let view else { return }
            if let cover { cover.pointerExited(view, with: event) } else { view.mouseExited(with: event) }
        }

        override func mouseMoved(with event: NSEvent) {
            guard let view else { return }
            if let cover { cover.pointerMoved(view, with: event) } else { view.mouseMoved(with: event) }
        }

        override func cursorUpdate(with event: NSEvent) {
            view?.cursorUpdate(with: event)
        }
    }
}
