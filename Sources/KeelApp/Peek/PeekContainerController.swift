import AppKit
import KeelCore
import KeelUI

/// `520 pt` opaque Space Quick Look (`Peek`) preview panel (`Space` / `⌘Y`; `PLAN.md` "Working at the same time", filled by `A05`).
@MainActor
public final class PeekContainerController: NSViewController {
    public static let dockedWidth: CGFloat = KeelMetrics.peekPanelWidth
    public static let floatingHeight: CGFloat = 540

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
        }
    }

    private let surfaceView: PeekPlaceholderView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.surfaceView = PeekPlaceholderView(theme: theme)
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
private final class PeekPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("PeekContainerController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        KeelDrawing.fillRoundedRect(rect, radius: 12, color: theme.background)
        KeelDrawing.strokeRoundedRect(rect, radius: 12, lineWidth: 1.0, color: theme.line)

        KeelTypography.drawSingleLine(
            "PeekContainerController",
            in: rect.insetBy(dx: 16, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
