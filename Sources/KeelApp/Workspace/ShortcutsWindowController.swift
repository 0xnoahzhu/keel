import AppKit
import KeelCore
import KeelUI

/// `Help › Keyboard Shortcuts` (`?`) 4-column auxiliary window (`1080 × 620`; `PLAN.md` "Working at the same time", filled by `A09`).
@MainActor
public final class ShortcutsWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(width: 1080, height: 620)

    public let store: KeelStore
    public let embeddedCardView: NSView

    public var theme: KeelTheme {
        didSet {
            var activeWindowTheme = theme
            activeWindowTheme.isWindowInactive = false
            cardSurface.theme = activeWindowTheme
        }
    }

    private let cardSurface: ShortcutsPlaceholderCardView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        self.theme = theme
        let surface = ShortcutsPlaceholderCardView(theme: activeTheme)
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
private final class ShortcutsPlaceholderCardView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: ShortcutsWindowController.preferredWindowSize))
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("ShortcutsWindowController")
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
            "ShortcutsWindowController",
            in: rect.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
