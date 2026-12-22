import AppKit
import KeelCore
import KeelUI

/// `Margin Outlook` Liquid Glass popover (`PLAN.md` A02, `portfolio-margin-outlook-dark.png`, `account.html` / `account.js` `marginPop`).
///
/// Anchors beneath `Excess liquidity` or `Buying power` (`320 pt` wide) displaying IB Look-Ahead excess liquidity,
/// Post-Expiration excess liquidity, Cushion (`ExcessLiquidity / NetLiquidation`), Day Trades Remaining today + next 4 days,
/// and IB's 3-minute refresh timestamp.
@MainActor
public final class MarginOutlookPopover: KeelFlippedView, KeelThemeable {
    public static let bodyWidth: CGFloat = 320

    public var viewModel: MarginOutlookPopoverViewModel {
        didSet {
            bodyContentView.viewModel = viewModel
            needsLayout = true
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            bodyContentView.localizer = localizer
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyContentView.theme = theme
            needsDisplay = true
        }
    }

    public var onClose: (() -> Void)? {
        didSet {
            popoverView.onCancel = onClose
        }
    }

    public let popoverView: KeelPopoverView
    private let bodyContentView: MarginOutlookBodyView

    public init(
        viewModel: MarginOutlookPopoverViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default,
        onClose: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.onClose = onClose
        self.bodyContentView = MarginOutlookBodyView(viewModel: viewModel, localizer: localizer, theme: theme)
        self.popoverView = KeelPopoverView(
            contentView: bodyContentView,
            contentInsets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14),
            theme: theme,
            onCancel: onClose
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        setAccessibilityLabel(localizer.string("portfolio.margin.title"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var preferredBodySize: CGSize {
        CGSize(width: Self.bodyWidth, height: bodyContentView.measuredHeight(forWidth: Self.bodyWidth - 28) + 24)
    }

    /// Places the popover relative to `anchor` within `containerBounds` (using `KeelPlacement` window-bounded flipping).
    @discardableResult
    public func place(at anchor: CGRect, within containerBounds: CGRect) -> KeelPlacedGeometry {
        frame = containerBounds
        return popoverView.place(
            at: anchor,
            bodySize: preferredBodySize,
            preferredSide: .bottom,
            alignment: .start,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onClose?()
        }
    }
}

@MainActor
private final class MarginOutlookBodyView: KeelFlippedView, KeelThemeable {
    var viewModel: MarginOutlookPopoverViewModel {
        didSet { needsDisplay = true }
    }

    var localizer: Localizer {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(viewModel: MarginOutlookPopoverViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let w = max(180, width)
        let laHelpH = wrappedSubHeight(viewModel.lookAheadHelpText, width: w)
        let peHelpH = wrappedSubHeight(viewModel.postExpirationHelpText, width: w)
        // Title (18) + gap(8) + LA(17 + 18 + laHelpH) + gap(10) + PE(17 + 18 + peHelpH) + gap(10) + Cushion(18) + gap(8) + Trades(18) + gap(6) + Next4(16) + gap(8) + Stamp(15)
        return 18 + 8 + (35 + laHelpH) + 10 + (35 + peHelpH) + 10 + 18 + 8 + 18 + 6 + 16 + 8 + 15
    }

    private func wrappedSubHeight(_ text: String, width: CGFloat) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attrs = KeelTypography.attributes(
            style: .subheadline,
            color: theme.glassSecondaryInk,
            tabularDigits: false,
            lineBreakMode: .byWordWrapping
        )
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return ceil(box.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 40 else { return }

        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let bodyBoldFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let numFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let subNumFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)

        var y: CGFloat = 0

        // Title: `Margin outlook`
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.margin.title"),
            in: CGRect(x: 0, y: y, width: w, height: 18),
            font: headFont,
            color: theme.glassInk,
            alignment: .left
        )
        y += 26

        // Block 1: Look-ahead
        KeelTypography.drawSingleLine(
            viewModel.lookAheadTitle,
            in: CGRect(x: 0, y: y, width: w, height: 17),
            font: bodyBoldFont,
            color: theme.glassInk,
            alignment: .left
        )
        y += 18

        let excessWhen = viewModel.lookAheadWhenText.isEmpty
            ? localizer.string("account.excessLiquidity")
            : localizer.format("portfolio.margin.excessAt", viewModel.lookAheadWhenText)
        drawKeyValueRow(
            leftText: excessWhen,
            leftFont: bodyFont,
            leftColor: theme.glassSecondaryInk,
            rightText: viewModel.lookAheadExcessLiquidityText,
            rightFont: numFont,
            rightColor: theme.glassInk,
            y: y,
            width: w
        )
        y += 19

        let laUsed = KeelTypography.drawWrapped(
            viewModel.lookAheadHelpText,
            in: CGRect(x: 0, y: y, width: w, height: 90),
            style: .subheadline,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        y += laUsed + 10

        // Block 2: Post-Expiration
        KeelTypography.drawSingleLine(
            viewModel.postExpirationTitle,
            in: CGRect(x: 0, y: y, width: w, height: 17),
            font: bodyBoldFont,
            color: theme.glassInk,
            alignment: .left
        )
        y += 18

        drawKeyValueRow(
            leftText: localizer.string("portfolio.margin.excessThen"),
            leftFont: bodyFont,
            leftColor: theme.glassSecondaryInk,
            rightText: viewModel.postExpirationExcessLiquidityText,
            rightFont: numFont,
            rightColor: theme.glassInk,
            y: y,
            width: w
        )
        y += 19

        let peUsed = KeelTypography.drawWrapped(
            viewModel.postExpirationHelpText,
            in: CGRect(x: 0, y: y, width: w, height: 90),
            style: .subheadline,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        y += peUsed + 10

        // Cushion row
        drawKeyValueRow(
            leftText: localizer.string("portfolio.margin.cushion"),
            leftFont: bodyBoldFont,
            leftColor: theme.glassInk,
            rightText: viewModel.cushionText,
            rightFont: numFont,
            rightColor: theme.glassInk,
            y: y,
            width: w
        )
        y += 26

        // Day trades left today
        drawKeyValueRow(
            leftText: localizer.string("portfolio.margin.dayTradesLeft"),
            leftFont: bodyBoldFont,
            leftColor: theme.glassInk,
            rightText: viewModel.dayTradesLeftText,
            rightFont: numFont,
            rightColor: theme.glassInk,
            y: y,
            width: w
        )
        y += 24

        // The next four days (`Mon 3  Tue 3  Wed 3  Thu 3`)
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.margin.nextFourDays"),
            in: CGRect(x: 0, y: y, width: w * 0.48, height: 16),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        var rightCursor = w
        for item in viewModel.upcomingDayTrades.reversed() {
            let nW = KeelTypography.measureSingleLine(item.countText, font: subNumFont).width
            let dW = KeelTypography.measureSingleLine(item.dayLabel, font: subFont).width
            rightCursor -= nW
            KeelTypography.drawSingleLine(
                item.countText,
                in: CGRect(x: rightCursor, y: y, width: nW + 2, height: 16),
                font: subNumFont,
                color: theme.glassInk,
                alignment: .right
            )
            rightCursor -= (dW + 3)
            KeelTypography.drawSingleLine(
                item.dayLabel,
                in: CGRect(x: rightCursor, y: y, width: dW + 2, height: 16),
                font: subFont,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            rightCursor -= 9
        }
        y += 24

        // Freshness stamp
        KeelTypography.drawSingleLine(
            viewModel.freshnessStamp,
            in: CGRect(x: 0, y: y, width: w, height: 15),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
    }

    private func drawKeyValueRow(
        leftText: String,
        leftFont: NSFont,
        leftColor: NSColor,
        rightText: String,
        rightFont: NSFont,
        rightColor: NSColor,
        y: CGFloat,
        width: CGFloat
    ) {
        let rightW = KeelTypography.measureSingleLine(rightText, font: rightFont).width + 6
        KeelTypography.drawSingleLine(
            leftText,
            in: CGRect(x: 0, y: y, width: max(0, width - rightW - 6), height: 17),
            font: leftFont,
            color: leftColor,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            rightText,
            in: CGRect(x: max(0, width - rightW), y: y, width: rightW, height: 17),
            font: rightFont,
            color: rightColor,
            alignment: .right
        )
    }
}
