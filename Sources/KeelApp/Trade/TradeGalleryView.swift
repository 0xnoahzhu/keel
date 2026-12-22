import AppKit
import KeelCore
import KeelUI

/// `Gallery` tile surface of the `Trade` page (`⌥⌘2`; `PLAN.md` "Working at the same time", filled by `A04`).
@MainActor
public final class TradeGalleryView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("TradeGalleryView")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let box = bounds.insetBy(dx: 14, dy: 14)
        if box.width > 40, box.height > 40 {
            KeelDrawing.strokeRoundedRect(box, radius: KeelMetrics.cardCornerRadius, lineWidth: 1.0, color: theme.line)
        }
        KeelTypography.drawSingleLine(
            "TradeGalleryView",
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
