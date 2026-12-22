import AppKit
import KeelCore
import KeelUI

/// Opaque `Q-L6-Stock` Lock Screen cover (`⌘L`, toolbar Lock button; `PLAN.md` "Working at the same time", filled by `A09`).
@MainActor
public final class LockScreenCoverView: KeelFlippedView, KeelThemeable {
    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("LockScreenCoverView")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    override public func mouseDown(with event: NSEvent) {
        // Opaque lock barrier swallows pointer events from reaching underlying workspace views (`LOCK-SPEC.md`).
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        KeelTypography.drawSingleLine(
            "LockScreenCoverView",
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title2, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
