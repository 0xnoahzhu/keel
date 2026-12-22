import AppKit
import KeelCore
import KeelUI

/// Centered `1180 × 744` opaque `New Alert` / `Edit Alert` sheet over dimmed scrim (`⌥⌘A`; `PLAN.md` "Working at the same time", filled by `A08`).
@MainActor
public final class AlertWindowSheetController: NSViewController {
    public static let preferredSheetSize = KeelMetrics.alertWindowSize

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            sheetOverlayView.theme = theme
        }
    }

    private let bodyView: AlertWindowBodyPlaceholderView
    private let sheetOverlayView: KeelSheetOverlayView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let body = AlertWindowBodyPlaceholderView(theme: theme)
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
private final class AlertWindowBodyPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("AlertWindowSheetController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            "AlertWindowSheetController",
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
