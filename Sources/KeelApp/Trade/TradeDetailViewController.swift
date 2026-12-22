import AppKit
import KeelCore
import KeelUI

/// Lower detail half of the `Trade` page (`Book`, `News`, `Facts`, `Activity`; `PLAN.md` "Working at the same time", filled by `A04`).
@MainActor
public final class TradeDetailViewController: NSViewController {
    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
        }
    }

    private let surfaceView: TradeDetailPlaceholderView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.surfaceView = TradeDetailPlaceholderView(theme: theme)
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
private final class TradeDetailPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("TradeDetailViewController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let topLine = NSBezierPath()
        topLine.lineWidth = 1.0
        topLine.move(to: CGPoint(x: 0, y: 0.5))
        topLine.line(to: CGPoint(x: bounds.width, y: 0.5))
        theme.line.setStroke()
        topLine.stroke()

        KeelTypography.drawSingleLine(
            "TradeDetailViewController",
            in: bounds.insetBy(dx: 16, dy: 0),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
