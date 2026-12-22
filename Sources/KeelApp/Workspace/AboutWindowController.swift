import AppKit
import KeelCore
import KeelUI

/// `Keel › About Keel` auxiliary window (`360 × 300`; `PLAN.md` "Working at the same time", filled by `A09`).
@MainActor
public final class AboutWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(width: 360, height: 300)

    public let store: KeelStore
    public let embeddedCardView: NSView

    public var theme: KeelTheme {
        didSet {
            var activeWindowTheme = theme
            activeWindowTheme.isWindowInactive = false
            cardSurface.theme = activeWindowTheme
        }
    }

    private let cardSurface: AboutPlaceholderCardView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        self.theme = theme
        let surface = AboutPlaceholderCardView(theme: activeTheme)
        self.cardSurface = surface
        self.embeddedCardView = surface
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }
}

@MainActor
private final class AboutPlaceholderCardView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: AboutWindowController.preferredWindowSize))
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("AboutWindowController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        KeelDrawing.fillRoundedRect(rect, radius: KeelMetrics.windowCornerRadius, color: theme.panel)
        KeelDrawing.strokeRoundedRect(rect, radius: KeelMetrics.windowCornerRadius, lineWidth: 1.0, color: theme.line)

        KeelTypography.drawSingleLine(
            "AboutWindowController",
            in: rect.insetBy(dx: 20, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
