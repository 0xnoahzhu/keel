import AppKit
import KeelCore
import KeelUI

/// Toolbar Bell Liquid Glass popover (`380 × 520`, `Notifications | Alerts`; `PLAN.md` "Working at the same time", filled by `A08`).
@MainActor
public final class BellPopoverController: NSViewController {
    public static let preferredBodySize = CGSize(width: 380, height: 520)

    public let store: KeelStore
    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
            hostView.theme = theme
            popoverView.theme = theme
            bodyView.theme = theme
        }
    }

    private let hostView: BellPopoverHostView
    private let bodyView: BellPopoverBodyPlaceholderView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let body = BellPopoverBodyPlaceholderView(theme: theme)
        self.bodyView = body
        let pop = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 10, left: 8, bottom: 8, right: 8),
            theme: theme
        )
        self.popoverView = pop
        self.hostView = BellPopoverHostView(popoverView: pop, theme: theme)
        super.init(nibName: nil, bundle: nil)

        let closeAction: () -> Void = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.handleEscape()
            }
        }
        pop.onCancel = closeAction
        hostView.onDismissOutside = closeAction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = hostView
    }

    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        hostView.frame = windowBounds
        let placementBounds = CGRect(
            x: 8,
            y: 8,
            width: max(280, windowBounds.width - 16),
            height: max(280, windowBounds.height - 16)
        )
        _ = popoverView.place(
            at: anchor,
            bodySize: Self.preferredBodySize,
            preferredSide: .bottom,
            alignment: .center,
            bounds: placementBounds
        )
    }
}

@MainActor
private final class BellPopoverHostView: KeelFlippedView, KeelThemeable {
    let popoverView: KeelPopoverView
    var theme: KeelTheme {
        didSet { userInterfaceLayoutDirection = theme.appKitLayoutDirection }
    }
    var onDismissOutside: (() -> Void)?

    init(popoverView: KeelPopoverView, theme: KeelTheme) {
        self.popoverView = popoverView
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onDismissOutside?()
        }
    }
}

@MainActor
private final class BellPopoverBodyPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("BellPopoverController")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            "BellPopoverController",
            in: bounds.insetBy(dx: 16, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.glassSecondaryInk,
            alignment: .center
        )
    }
}
