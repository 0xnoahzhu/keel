import AppKit
import KeelCore
import KeelUI

/// Inline `Modify…` Liquid Glass popover driven by `PortfolioModifyFieldSpec` (`MODK`, `PLAN.md` A02,
/// `portfolio-modify-popover-dark.png`, `portfolio.html` / `portfolio.css` / `portfolio.js` `modPop`).
///
/// Nothing changes at IBKR from this popover: `Review…` transitions into Order Review.
@MainActor
public final class ModifyOrderPopover: KeelFlippedView, KeelThemeable {
    public static let bodyWidth: CGFloat = 280

    public var viewModel: PortfolioModifyPopoverViewModel {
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

    public var onPriceTextChanged: ((String) -> Void)? {
        didSet { bodyContentView.onPriceTextChanged = onPriceTextChanged }
    }
    public var onQuantityTextChanged: ((String) -> Void)? {
        didSet { bodyContentView.onQuantityTextChanged = onQuantityTextChanged }
    }
    public var onNudgePrice: ((_ direction: Int, _ isShift: Bool) -> Void)? {
        didSet { bodyContentView.onNudgePrice = onNudgePrice }
    }
    public var onNudgeQuantity: ((_ direction: Int, _ isShift: Bool) -> Void)? {
        didSet { bodyContentView.onNudgeQuantity = onNudgeQuantity }
    }
    public var onReview: (() -> Void)? {
        didSet { bodyContentView.onReview = onReview }
    }
    public var onCancel: (() -> Void)? {
        didSet {
            popoverView.onCancel = onCancel
            bodyContentView.onCancel = onCancel
        }
    }

    public let popoverView: KeelPopoverView
    private let bodyContentView: ModifyOrderBodyView

    public init(
        viewModel: PortfolioModifyPopoverViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default,
        onCancel: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.onCancel = onCancel
        self.bodyContentView = ModifyOrderBodyView(viewModel: viewModel, localizer: localizer, theme: theme)
        self.popoverView = KeelPopoverView(
            contentView: bodyContentView,
            contentInsets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14),
            theme: theme,
            onCancel: onCancel
        )
        super.init(frame: .zero)
        bodyContentView.onCancel = onCancel
        addSubview(popoverView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        setAccessibilityLabel(viewModel.titleText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var priceField: KeelTextField {
        bodyContentView.priceField
    }

    public var quantityField: KeelTextField {
        bodyContentView.quantityField
    }

    public var reviewButton: KeelButton {
        bodyContentView.reviewButton
    }

    public var preferredBodySize: CGSize {
        CGSize(width: Self.bodyWidth, height: bodyContentView.preferredHeight + 24)
    }

    @discardableResult
    public func place(at anchor: CGRect, within containerBounds: CGRect) -> KeelPlacedGeometry {
        frame = containerBounds
        return popoverView.place(
            at: anchor,
            bodySize: preferredBodySize,
            preferredSide: .bottom,
            alignment: .end,
            gap: 6,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onCancel?()
        }
    }
}

@MainActor
private final class ModifyOrderBodyView: KeelFlippedView, KeelThemeable {
    var viewModel: PortfolioModifyPopoverViewModel {
        didSet { syncFromViewModel() }
    }

    var localizer: Localizer {
        didSet {
            cancelButton.title = localizer.string("portfolio.modify.cancel")
            reviewButton.title = localizer.string("portfolio.modify.review")
            needsLayout = true
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            priceField.theme = theme
            quantityField.theme = theme
            cancelButton.theme = theme
            reviewButton.theme = theme
            needsDisplay = true
        }
    }

    var onPriceTextChanged: ((String) -> Void)?
    var onQuantityTextChanged: ((String) -> Void)?
    var onNudgePrice: ((_ direction: Int, _ isShift: Bool) -> Void)?
    var onNudgeQuantity: ((_ direction: Int, _ isShift: Bool) -> Void)?
    var onReview: (() -> Void)?
    var onCancel: (() -> Void)?

    let priceField: KeelTextField
    let quantityField: KeelTextField
    let cancelButton: KeelButton
    let reviewButton: KeelButton
    private var showsInitialPriceHighlight: Bool = true
    /// Between two rows, and the first row that can be typed in.
    private static let gap: CGFloat = 8
    private var firstRow: CGFloat { 16 + Self.gap + detailHeight + Self.gap }
    /// The order in one line, in two when it has a time, conditions and more.
    private var detailHeight: CGFloat {
        let width = bounds.width > 40 ? bounds.width : ModifyOrderPopover.bodyWidth - 28
        let font = KeelTypography.font(.callout, tabularDigits: true)
        return KeelTypography.measureSingleLine(viewModel.detailText, font: font).width > width ? 30 : 15
    }
    private static let marketNoteHeight: CGFloat = 30
    private var rowHeight: CGFloat { KeelControlSize.small.height }

    init(viewModel: PortfolioModifyPopoverViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.priceField = KeelTextField(
            text: viewModel.priceInputText,
            accessibilityLabel: viewModel.priceFieldLabel,
            size: .small,
            alignment: .right,
            theme: theme
        )
        self.priceField.usesFiguresFont = true
        self.quantityField = KeelTextField(
            text: viewModel.quantityInputText,
            accessibilityLabel: localizer.string("portfolio.modify.quantity"),
            size: .small,
            alignment: .right,
            theme: theme
        )
        self.quantityField.usesFiguresFont = true
        self.cancelButton = KeelButton(
            title: localizer.string("portfolio.modify.cancel"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.reviewButton = KeelButton(
            title: localizer.string("portfolio.modify.review"),
            role: .primary,
            size: .small,
            isEnabled: viewModel.canReviewChange,
            disabledReason: viewModel.disabledReason,
            theme: theme
        )
        super.init(frame: .zero)

        addSubview(priceField)
        addSubview(quantityField)
        addSubview(cancelButton)
        addSubview(reviewButton)

        priceField.onTextChanged = { [weak self] text in
            self?.showsInitialPriceHighlight = false
            self?.onPriceTextChanged?(text)
        }
        priceField.onCommit = { [weak self] _ in
            if self?.viewModel.canReviewChange == true {
                self?.onReview?()
            }
        }
        priceField.onStep = { [weak self] direction, isLarge in
            self?.showsInitialPriceHighlight = false
            self?.onNudgePrice?(direction, isLarge)
        }
        priceField.onCancel = { [weak self] in self?.onCancel?() }

        quantityField.onTextChanged = { [weak self] text in
            self?.showsInitialPriceHighlight = false
            self?.onQuantityTextChanged?(text)
        }
        quantityField.onCommit = { [weak self] _ in
            if self?.viewModel.canReviewChange == true {
                self?.onReview?()
            }
        }
        quantityField.onStep = { [weak self] direction, isLarge in
            self?.showsInitialPriceHighlight = false
            self?.onNudgeQuantity?(direction, isLarge)
        }
        quantityField.onCancel = { [weak self] in self?.onCancel?() }

        cancelButton.onAction = { [weak self] in self?.onCancel?() }
        reviewButton.onAction = { [weak self] in self?.onReview?() }

        syncFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        let priceRow = viewModel.showsPriceField ? rowHeight : Self.marketNoteHeight
        return firstRow + priceRow + Self.gap + rowHeight + Self.gap + textsHeight + Self.gap + rowHeight
    }

    /// What is wrong with the typed value, or how it was read, above the sentence that nothing is sent yet.
    private var texts: [(text: String, isRefusal: Bool)] {
        let footer = (text: viewModel.footerLine, isRefusal: false)
        guard let note = viewModel.fieldNote, !note.text.isEmpty else { return [footer] }
        let first = (text: note.text, isRefusal: note.isRefusal)
        return height(of: note.text) + Self.noteGap + height(of: footer.text) > textsHeight ? [first] : [first, footer]
    }

    private static let noteGap: CGFloat = 4

    /// The room of both from the start, so that the buttons stay where they are while somebody types (`REH-O35`): one line for the note,
    /// and a longer note takes the place of the sentence.
    private var textsHeight: CGFloat { max(28, height(of: "0") + Self.noteGap + height(of: viewModel.footerLine)) }

    private func height(of text: String) -> CGFloat {
        let width = bounds.width > 40 ? bounds.width : ModifyOrderPopover.bodyWidth - 28
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .subheadline, color: theme.glassInk, lineBreakMode: .byWordWrapping)
        )
        return ceil(box.height)
    }

    private func syncFromViewModel() {
        priceField.isHidden = !viewModel.showsPriceField
        // The popover is made before it knows its order: only the order says what its price is called.
        priceField.setAccessibilityLabel(viewModel.priceFieldLabel)
        if priceField.text != viewModel.priceInputText {
            priceField.text = viewModel.priceInputText
        }
        if quantityField.text != viewModel.quantityInputText {
            quantityField.text = viewModel.quantityInputText
        }
        reviewButton.isEnabled = viewModel.canReviewChange
        reviewButton.disabledReason = viewModel.disabledReason
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let fieldW: CGFloat = 125
        var y = firstRow

        if viewModel.showsPriceField {
            priceField.frame = CGRect(x: w - fieldW, y: y, width: fieldW, height: rowHeight)
            y += rowHeight + Self.gap
        } else {
            y += Self.marketNoteHeight + Self.gap
        }

        quantityField.frame = CGRect(x: w - fieldW, y: y, width: fieldW, height: rowHeight)

        let revSize = reviewButton.intrinsicContentSize
        let canSize = cancelButton.intrinsicContentSize
        let btnY = bounds.height - rowHeight
        reviewButton.frame = CGRect(x: w - revSize.width, y: btnY, width: revSize.width, height: rowHeight)
        cancelButton.frame = CGRect(x: reviewButton.frame.minX - Self.gap - canSize.width, y: btnY, width: canSize.width, height: rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let calloutFont = KeelTypography.font(.callout, tabularDigits: true)
        let bodyFont = KeelTypography.font(.body, tabularDigits: false)

        KeelTypography.drawSingleLine(
            viewModel.titleText,
            in: CGRect(x: 0, y: 0, width: w, height: 16),
            font: headFont,
            color: theme.glassInk,
            alignment: .left
        )
        if detailHeight > 15 {
            KeelTypography.drawWrapped(
                viewModel.detailText,
                in: CGRect(x: 0, y: 16 + Self.gap, width: w, height: detailHeight + 2),
                style: .callout,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
        } else {
            KeelTypography.drawSingleLine(
                viewModel.detailText,
                in: CGRect(x: 0, y: 16 + Self.gap, width: w, height: 15),
                font: calloutFont,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
        }

        var y = firstRow
        if viewModel.showsPriceField {
            KeelTypography.drawSingleLine(
                viewModel.priceFieldLabel,
                in: CGRect(x: 0, y: y, width: max(0, priceField.frame.minX - 8), height: rowHeight),
                font: bodyFont,
                color: theme.glassInk,
                alignment: .left
            )
            // In a picture nobody has the keyboard: the ring stands for the field that gets it (`portfolio.js` line 326,
            // `portfolio-modify-popover-dark.png`). In a window the field with the keyboard draws it.
            if showsInitialPriceHighlight, window == nil || OffscreenRenderer.isRenderingOffscreen {
                KeelDrawing.drawFocusRing(priceField.frame, radius: priceField.frame.height * 0.5, color: theme.focusRing)
            }
            y += rowHeight + Self.gap
        } else if let marketNote = viewModel.marketPriceOnlyNote {
            KeelTypography.drawWrapped(
                marketNote,
                in: CGRect(x: 0, y: y, width: w, height: Self.marketNoteHeight + 2),
                style: .callout,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            y += Self.marketNoteHeight + Self.gap
        }

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.modify.quantity"),
            in: CGRect(x: 0, y: y, width: max(0, quantityField.frame.minX - 8), height: rowHeight),
            font: bodyFont,
            color: theme.glassInk,
            alignment: .left
        )
        y += rowHeight + Self.gap

        for (text, isRefusal) in texts {
            let height = height(of: text)
            KeelTypography.drawWrapped(
                text,
                in: CGRect(x: 0, y: y, width: w, height: height + 2),
                style: .subheadline,
                color: isRefusal ? theme.danger : theme.glassSecondaryInk,
                alignment: .left
            )
            y += height + Self.noteGap
        }
    }
}
