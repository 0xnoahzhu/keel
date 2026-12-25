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
            gap: 6,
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
final class MarginOutlookBodyView: KeelFlippedView, KeelThemeable {
    var viewModel: MarginOutlookPopoverViewModel {
        didSet { needsDisplay = true; needsLayout = true }
    }

    var localizer: Localizer {
        didSet { needsDisplay = true; needsLayout = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    /// The days with their numbers; none when all of them have IBKR's word for "as many as you like": that word stands once then, four
    /// times it runs over the label and out of the popover (A111).
    static func shownDays(_ days: [MarginDayTradeForecastItem], unlimited: String) -> [MarginDayTradeForecastItem] {
        days.allSatisfy { $0.countText == unlimited } ? [] : days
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
        let postExpiryH = hasPostExpiration ? 36 + wrappedSubHeight(viewModel.postExpirationHelpText, width: w) + 8 : 0
        // Lines of 16, 2 apart inside a part and 8 between the parts; the two last ones are 14 high.
        return 24 + (36 + laHelpH) + 8 + postExpiryH + 24 + 24 + 22 + 14
    }

    private var hasPostExpiration: Bool { !viewModel.postExpirationTitle.isEmpty }

    private func wrappedSubHeight(_ text: String, width: CGFloat) -> CGFloat {
        PortfolioLook.wrappedHeight(text, style: .subheadline, width: width)
    }

    /// The two rows with a figure and no words about it: the pointer finds the explanation, and so does VoiceOver.
    private lazy var explainedRows: [NSView] = (0..<2).map { _ in
        let view = NSView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        addSubview(view)
        return view
    }

    override func layout() {
        super.layout()
        // The last lines of the popover, as `measuredHeight` counts them.
        let end = measuredHeight(forWidth: bounds.width)
        let rows = [
            (explainedRows[0], end - 84, "portfolio.margin.cushion", viewModel.cushionText, viewModel.cushionHelpText),
            (explainedRows[1], end - 60, "portfolio.margin.dayTradesLeft", viewModel.dayTradesLeftText, viewModel.dayTradesHelpText)
        ]
        for (view, y, key, value, help) in rows {
            view.frame = CGRect(x: 0, y: y - 4, width: bounds.width, height: 24)
            // Set again with every price it would close under the pointer.
            if view.toolTip != help { view.toolTip = help }
            view.setAccessibilityLabel(localizer.string(key))
            view.setAccessibilityValue(value)
            view.setAccessibilityHelp(help)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 40 else { return }

        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let numFont = KeelTypography.figures(ofSize: 13)
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let subWordFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let subNumFont = KeelTypography.figures(ofSize: 12)

        var y: CGFloat = 0

        // Title: `Margin outlook`
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.margin.title"),
            in: CGRect(x: 0, y: y, width: w, height: 16),
            font: headFont,
            color: theme.glassInk,
            alignment: .left
        )
        y += 24

        // Block 1: Look-ahead
        KeelTypography.drawSingleLine(
            viewModel.lookAheadTitle,
            in: CGRect(x: 0, y: y, width: w, height: 16),
            font: bodyFont,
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
        y += 18

        KeelTypography.drawWrapped(
            viewModel.lookAheadHelpText,
            in: CGRect(x: 0, y: y, width: w, height: 90),
            style: .subheadline,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        y += wrappedSubHeight(viewModel.lookAheadHelpText, width: w) + 8

        // Block 2: Post-Expiration, only with an option that expires
        if hasPostExpiration {
            KeelTypography.drawSingleLine(
                viewModel.postExpirationTitle,
                in: CGRect(x: 0, y: y, width: w, height: 16),
                font: bodyFont,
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
            y += 18

            KeelTypography.drawWrapped(
                viewModel.postExpirationHelpText,
                in: CGRect(x: 0, y: y, width: w, height: 90),
                style: .subheadline,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            y += wrappedSubHeight(viewModel.postExpirationHelpText, width: w) + 8
        }

        // Cushion row
        drawKeyValueRow(
            leftText: localizer.string("portfolio.margin.cushion"),
            leftFont: bodyFont,
            leftColor: theme.glassInk,
            rightText: viewModel.cushionText,
            rightFont: numFont,
            rightColor: theme.glassInk,
            y: y,
            width: w
        )
        // Whose figure that is, quietly behind its name.
        let nameWidth = KeelTypography.measureSingleLine(localizer.string("portfolio.margin.cushion"), font: bodyFont).width
        let figureWidth = KeelTypography.measureSingleLine(viewModel.cushionText, font: numFont).width
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.margin.cushionSource"),
            in: CGRect(x: nameWidth + 4, y: y, width: max(0, w - figureWidth - nameWidth - 16), height: 16),
            font: bodyFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        y += 24

        // Day trades left today
        drawKeyValueRow(
            leftText: localizer.string("portfolio.margin.dayTradesLeft"),
            leftFont: bodyFont,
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
            in: CGRect(x: 0, y: y, width: w * 0.48, height: 14),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
        var rightCursor = w
        let days = Self.shownDays(viewModel.upcomingDayTrades, unlimited: localizer.string("account.dayTrades.unlimited"))
        if days.isEmpty, let word = viewModel.upcomingDayTrades.first?.countText {
            KeelTypography.drawSingleLine(
                word, in: CGRect(x: w * 0.48, y: y, width: w * 0.52, height: 14), font: subWordFont, color: theme.glassInk, alignment: .right
            )
        }
        for item in days.reversed() {
            let nW = KeelTypography.measureSingleLine(item.countText, font: subNumFont).width
            let dW = KeelTypography.measureSingleLine(item.dayLabel, font: subFont).width
            rightCursor -= nW
            KeelTypography.drawSingleLine(
                item.countText,
                in: CGRect(x: rightCursor, y: y, width: nW + 2, height: 14),
                font: subNumFont,
                color: theme.glassInk,
                alignment: .left
            )
            rightCursor -= (dW + 3)
            KeelTypography.drawSingleLine(
                item.dayLabel,
                in: CGRect(x: rightCursor, y: y, width: dW + 2, height: 14),
                font: subFont,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            rightCursor -= 10
        }
        y += 22

        // Freshness stamp
        KeelTypography.drawSingleLine(
            viewModel.freshnessStamp,
            in: CGRect(x: 0, y: y, width: w, height: 14),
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
            in: CGRect(x: 0, y: y, width: max(0, width - rightW - 6), height: 16),
            font: leftFont,
            color: leftColor,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            rightText,
            in: CGRect(x: max(0, width - rightW), y: y, width: rightW, height: 16),
            font: rightFont,
            color: rightColor,
            alignment: .right
        )
    }
}
