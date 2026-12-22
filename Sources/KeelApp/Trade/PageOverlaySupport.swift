import AppKit
import KeelCore
import KeelUI

/// Places a page's own popovers and menus in the root view of the window (`LIQUID-GLASS-RULES.md` §8).
///
/// The shell draws a placeholder card for every popover id it does not know. A page that fills one of these ids hides
/// that card and puts its own view in the same place, always below the lock cover.
@MainActor
enum PageOverlaySupport {
    /// The window's content view, or the off-screen root of a snapshot or a test.
    static func rootView(of view: NSView) -> NSView {
        if let content = view.window?.contentView, view.isDescendant(of: content) {
            return content
        }
        var current = view
        while let parent = current.superview {
            current = parent
        }
        return current
    }

    /// `rect` of `view` in the coordinates of the window's root view.
    static func anchor(for rect: CGRect, of view: NSView) -> OverlayAnchorRect {
        let converted = rootView(of: view).convert(rect, from: view)
        return OverlayAnchorRect(
            x: Double(converted.minX),
            y: Double(converted.minY),
            width: Double(converted.width),
            height: Double(converted.height)
        )
    }

    static func rect(of anchor: OverlayAnchorRect?) -> CGRect? {
        guard let anchor, anchor.width > 0, anchor.height > 0 else { return nil }
        return CGRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height)
    }

    /// Gives `view` the keyboard when nothing on show has it, so that the arrow keys work as soon as its page opens.
    static func offerKeyboard(to view: NSView) {
        guard let window = view.window, !view.isHiddenOrHasHiddenAncestor else { return }
        if let current = window.firstResponder as? NSView,
           current !== window.contentView,
           current.window === window,
           !current.isHiddenOrHasHiddenAncestor {
            return
        }
        window.makeFirstResponder(view)
    }

    /// Hides the shell's placeholder card for a popover id that a page fills itself.
    static func hideShellPlaceholder(in root: NSView) {
        for sub in root.subviews where String(describing: type(of: sub)) == "GenericPopoverOverlayHostView" {
            sub.isHidden = true
        }
    }

    /// Adds `overlay` to `root` above the page and below the lock cover, over the whole window.
    static func attach(_ overlay: NSView, to root: NSView) {
        hideShellPlaceholder(in: root)
        if overlay.superview !== root {
            overlay.removeFromSuperview()
            if let cover = root.subviews.first(where: { $0 is LockScreenCoverView }) {
                root.addSubview(overlay, positioned: .below, relativeTo: cover)
            } else {
                root.addSubview(overlay)
            }
        }
        overlay.frame = root.bounds
    }
}

/// A pull-down or right-click menu of a page: headings, check marks and dimmed items with their reason, closed by a
/// choice, Escape or a click outside.
@MainActor
final class PageMenuOverlayView: KeelFlippedView, KeelThemeable {
    let menuView: KeelMenuView

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            menuView.theme = theme
        }
    }

    var onSelect: ((String) -> Void)? {
        didSet { menuView.onSelectItem = { [weak self] id in self?.onSelect?(id) } }
    }

    /// A click outside. In the main window Escape is answered by the store, which closes one layer at a time.
    var onDismiss: (() -> Void)?

    /// True in a window of its own, where no store answers Escape.
    var closesOnEscape = false {
        didSet {
            let dismiss: () -> Void = { [weak self] in
                if self?.closesOnEscape == true { self?.onDismiss?() }
            }
            menuView.onDismiss = dismiss
        }
    }

    private weak var responderBeforeMenu: NSResponder?

    init(theme: KeelTheme = .default) {
        self.theme = theme
        self.menuView = KeelMenuView(rows: [], theme: theme)
        super.init(frame: .zero)
        addSubview(menuView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Shows `rows` below `anchor` (in the coordinates of `root`), or above it when there is no room.
    func show(
        rows: [KeelMenuView.Row],
        at anchor: CGRect,
        alignment: KeelPopoverAlignment = .start,
        in root: NSView
    ) {
        let isNew = (superview !== root)
        if menuView.rows != rows {
            menuView.rows = rows
        }
        PageOverlaySupport.attach(self, to: root)
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: menuView.intrinsicContentSize,
            preferredSide: .bottom,
            alignment: alignment,
            gap: 3,
            bounds: root.bounds.insetBy(dx: 8, dy: 8)
        )
        menuView.frame = placed.frame
        if isNew, let window {
            responderBeforeMenu = window.firstResponder
            window.makeFirstResponder(menuView)
        }
    }

    func hide() {
        guard superview != nil else { return }
        let previous = responderBeforeMenu
        let hostWindow = window
        responderBeforeMenu = nil
        menuView.closeSubmenu()
        menuView.highlightedRowIndex = nil
        removeFromSuperview()
        if let previous, let hostWindow {
            hostWindow.makeFirstResponder(previous)
        }
    }

    override func mouseDown(with event: NSEvent) {
        closeWhenOutside(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        closeWhenOutside(event)
    }

    private func closeWhenOutside(_ event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !menuView.containsPointInHierarchy(pt) {
            onDismiss?()
        }
    }
}
