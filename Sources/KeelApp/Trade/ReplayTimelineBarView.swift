import AppKit
import KeelCore
import KeelUI

/// Collapsible (`⇧⌘R`) 24-hour Day Replay timeline bar on the `Trade` page (`PLAN.md` "Working at the same time", filled by `A04`).
@MainActor
public final class ReplayTimelineBarView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("ReplayTimelineBarView")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: store.replayEngine.isCollapsed ? 28 : 40)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let topLine = NSBezierPath()
        topLine.lineWidth = 1.0
        topLine.move(to: CGPoint(x: 0, y: 0.5))
        topLine.line(to: CGPoint(x: bounds.width, y: 0.5))
        theme.line.setStroke()
        topLine.stroke()

        KeelTypography.drawSingleLine(
            "ReplayTimelineBarView",
            in: bounds.insetBy(dx: 14, dy: 0),
            font: KeelTypography.font(.callout, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
