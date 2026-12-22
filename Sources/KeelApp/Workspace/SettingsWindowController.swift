import AppKit
import KeelCore
import KeelUI

/// Six-pane `Settings` auxiliary window (`⌘,`; `PLAN.md` "Working at the same time", filled by `A09`).
///
/// Never allocates or orders an on-screen `NSWindow` during headless tests or `--snapshot` runs (Rule 15);
/// exposes `embeddedCardView` (`720 × 520`) for off-screen rendering over the inactive main window (`GLASS-KIT.md` R7).
@MainActor
public final class SettingsWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(width: 720, height: 520)

    public let store: KeelStore
    public let embeddedCardView: NSView

    public var theme: KeelTheme {
        didSet {
            var activeWindowTheme = theme
            activeWindowTheme.isWindowInactive = false
            cardSurface.theme = activeWindowTheme
        }
    }

    private let cardSurface: SettingsPlaceholderCardView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        self.theme = theme
        let surface = SettingsPlaceholderCardView(theme: activeTheme)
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
private final class SettingsPlaceholderCardView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: SettingsWindowController.preferredWindowSize))
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("SettingsWindowController")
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
            "SettingsWindowController",
            in: rect.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
