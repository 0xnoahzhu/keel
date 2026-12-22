import AppKit
import KeelCore
import KeelUI

/// Centered `1040 × 680` opaque Order Window & In-Window Review sheet over dimmed scrim (`B` / `S`; `PLAN.md` "Working at the same time", filled by `A06`).
@MainActor
public final class OrderWindowSheetController: NSViewController {
    public static let preferredSheetSize = KeelMetrics.orderWindowSize

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            sheetOverlayView.theme = theme
        }
    }

    private let bodyView: OrderWindowBodyPlaceholderView
    private let sheetOverlayView: KeelSheetOverlayView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let body = OrderWindowBodyPlaceholderView(theme: theme)
        self.bodyView = body
        self.sheetOverlayView = KeelSheetOverlayView(
            sheetTitle: nil,
            cardSize: Self.preferredSheetSize,
            contentView: body,
            theme: theme
        )
        super.init(nibName: nil, bundle: nil)

        sheetOverlayView.onCancel = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.handleEscape()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = sheetOverlayView
    }
}

@MainActor
private final class OrderWindowBodyPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("OrderWindowSheetController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            "OrderWindowSheetController",
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
