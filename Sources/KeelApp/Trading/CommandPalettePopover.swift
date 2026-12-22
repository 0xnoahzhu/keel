import AppKit
import KeelCore
import KeelUI

/// `⌘K` Command Palette Liquid Glass popover (`640 × 360`; `PLAN.md` "Working at the same time", filled by `A06`).
@MainActor
public final class CommandPalettePopover: KeelFlippedView, KeelThemeable {
    public static let preferredBodySize = CGSize(width: 640, height: 360)

    public let store: KeelStore
    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyView.theme = theme
            needsDisplay = true
        }
    }

    private let bodyView: CommandPaletteBodyPlaceholderView

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let body = CommandPaletteBodyPlaceholderView(theme: theme)
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)

        popoverView.onCancel = { [weak self] in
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

    /// Places the `640 × 360` Command Palette glass popover relative to `anchor` within `windowBounds`.
    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        let placementBounds = CGRect(
            x: 8,
            y: 8,
            width: max(320, windowBounds.width - 16),
            height: max(240, windowBounds.height - 16)
        )
        _ = popoverView.place(
            at: anchor,
            bodySize: Self.preferredBodySize,
            preferredSide: .bottom,
            alignment: .end,
            bounds: placementBounds
        )
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            Task { @MainActor in
                _ = await store.handleEscape()
            }
        }
    }
}

@MainActor
private final class CommandPaletteBodyPlaceholderView: KeelFlippedView, KeelThemeable {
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
        setAccessibilityLabel("CommandPalettePopover")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            "CommandPalettePopover",
            in: bounds.insetBy(dx: 16, dy: 0),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.glassSecondaryInk,
            alignment: .center
        )
    }
}
