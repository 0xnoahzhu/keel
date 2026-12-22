import AppKit
import KeelCore
import KeelUI

/// `⇧⌘N` 3-column `Notifications` reading page (`PLAN.md` "Working at the same time", filled by `A08`).
@MainActor
public final class NotificationsPageViewController: NSViewController {
    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
        }
    }

    private let surfaceView: NotificationsPagePlaceholderView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.surfaceView = NotificationsPagePlaceholderView(theme: theme)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = surfaceView
    }
}

@MainActor
private final class NotificationsPagePlaceholderView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("NotificationsPageViewController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let cardRect = bounds.insetBy(dx: 14, dy: 14)
        if cardRect.width > 40, cardRect.height > 40 {
            KeelDrawing.strokeRoundedRect(cardRect, radius: KeelMetrics.cardCornerRadius, lineWidth: 1.0, color: theme.line)
        }
        KeelTypography.drawSingleLine(
            "NotificationsPageViewController",
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
