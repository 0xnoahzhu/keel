import AppKit
import KeelCore
import KeelUI

/// Places a page's own popovers and menus in the root view of the window (`LIQUID-GLASS-RULES.md` §8).
///
/// The shell draws only its own popovers (`MainWindowController.popoversOfTheShell`). A page puts the views of its own ids
/// in the same place, always below the lock cover.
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
        if let window = view.window { KeelKeyboard.of(window).offer(to: view) }
    }

    /// Adds `overlay` to `root` above the page and below the lock cover, over the whole window.
    static func attach(_ overlay: NSView, to root: NSView) {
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

/// The plate of a popover that opens under its button without an arrow.
@MainActor
final class PagePopoverCard: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            for child in subviews where child !== surface { child.applyKeelTheme(theme.onGlass) }
            needsLayout = true
        }
    }
    var onCancel: (() -> Void)?

    /// Blurs what lies below: the figures of the page must not be read through it.
    private let surface: KeelLayerSurfaceView
    private var hasToOpen = false

    init(theme: KeelTheme) {
        self.theme = theme
        self.surface = KeelLayerSurfaceView(kind: .popover, theme: theme)
        super.init(frame: .zero)
        addSubview(surface)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        takesKeyboard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 53 else { return super.keyDown(with: event) }
        // Asked after the store, which hears the key too: Esc closes one thing.
        Task { @MainActor in onCancel?() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = window != nil
    }

    private static func hasPageTheme(_ view: NSView) -> Bool {
        if let themeable = view as? any KeelThemeable, !themeable.theme.isOnGlass { return true }
        return view.subviews.contains(where: hasPageTheme)
    }

    override func layout() {
        super.layout()
        for child in subviews where child !== surface && Self.hasPageTheme(child) {
            child.applyKeelTheme(theme.onGlass)
        }
        surface.place(in: bounds, card: bounds, radius: KeelMetrics.popoverCornerRadius, theme: theme)
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            KeelLayerMotion.opens(self, from: CGPoint(x: 24, y: 0), theme: theme)
        }
    }
}

/// A pull-down or right-click menu of a page: headings, check marks and dimmed items with their reason, closed by a
/// choice, Escape or a click outside.
@MainActor
final class PageMenuOverlayView: KeelFlippedView, KeelThemeable {
    let menuView: KeelMenuView

    var theme: KeelTheme {
        didSet {
            menuView.theme = theme
        }
    }

    var onSelect: ((String) -> Void)? {
        didSet { menuView.onSelectItem = { [weak self] id in self?.onSelect?(id) } }
    }

    /// A click outside. In the main window Escape is answered by the store, which closes one layer at a time.
    var onDismiss: (() -> Void)?

    init(theme: KeelTheme = .default) {
        self.theme = theme
        self.menuView = KeelMenuView(rows: [], theme: theme)
        super.init(frame: .zero)
        addSubview(menuView)
        menuView.onDismiss = { [weak self] in self?.onDismiss?() }
        takesKeyboard(first: { [weak self] in self?.menuView })
    }

    /// The menu keeps its keys also when the keyboard is somewhere else.
    override func keyDown(with event: NSEvent) { menuView.keyboardView.keyDown(with: event) }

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
        if menuView.rows != rows {
            menuView.rows = rows
        }
        PageOverlaySupport.attach(self, to: root)
        let availableBounds = root.bounds.insetBy(dx: 8, dy: 8)
        let rawSize = menuView.intrinsicContentSize
        let fittedSize = CGSize(
            width: min(rawSize.width, max(96, availableBounds.width)),
            height: min(rawSize.height, max(80, availableBounds.height))
        )
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: fittedSize,
            preferredSide: .bottom,
            alignment: alignment,
            gap: 3,
            bounds: availableBounds
        )
        menuView.frame = placed.frame
    }

    /// Moves an already-open menu when its host view resizes or lays out again (`A186`).
    func reposition(
        at anchor: CGRect,
        alignment: KeelPopoverAlignment = .start,
        in root: NSView
    ) {
        guard superview === root else { return }
        frame = root.bounds
        let availableBounds = root.bounds.insetBy(dx: 8, dy: 8)
        let rawSize = menuView.intrinsicContentSize
        let fittedSize = CGSize(
            width: min(rawSize.width, max(96, availableBounds.width)),
            height: min(rawSize.height, max(80, availableBounds.height))
        )
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: fittedSize,
            preferredSide: .bottom,
            alignment: alignment,
            gap: 3,
            bounds: availableBounds
        )
        menuView.frame = placed.frame
    }

    func hide() {
        guard superview != nil else { return }
        menuView.closeSubmenu()
        menuView.highlightedRowIndex = nil
        removeFromSuperview()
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
