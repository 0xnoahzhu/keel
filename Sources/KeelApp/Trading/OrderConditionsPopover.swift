import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Anchored Liquid Glass popovers for the Order Window (`TICKET.md`, `ticket.html` `tk-cond-pop` & `tk-gtd-pop`, `PLAN.md` A06):
/// 1. `OrderConditionsPopover`: edits an IB price condition (`Send Only When` or `Cancel If` `<symbol>` is `Above` / `Below` `<price>`).
/// 2. `OrderGoodTillDatePopover`: picks one of the next 10 trading days for a `GTD` order.
@MainActor
public final class OrderConditionsPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 292

    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyView.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectKind: ((TicketConditionEditor.Kind) -> Void)? {
        get { bodyView.onSelectKind }
        set { bodyView.onSelectKind = newValue }
    }

    public var onSymbolChanged: ((String) -> Void)? {
        get { bodyView.onSymbolChanged }
        set { bodyView.onSymbolChanged = newValue }
    }

    public var onSelectOperator: ((OrderConditionOperator) -> Void)? {
        get { bodyView.onSelectOperator }
        set { bodyView.onSelectOperator = newValue }
    }

    public var onPriceChanged: ((String) -> Void)? {
        get { bodyView.onPriceChanged }
        set { bodyView.onPriceChanged = newValue }
    }

    public var onCommit: (() -> Void)? {
        get { bodyView.onCommit }
        set { bodyView.onCommit = newValue }
    }

    public var onCancel: (() -> Void)? {
        didSet {
            bodyView.onCancel = onCancel
            popoverView.onCancel = onCancel
        }
    }

    private let bodyView: ConditionEditorBodyView

    public init(localizer: Localizer = .english, theme: KeelTheme = .default) {
        self.theme = theme
        let body = ConditionEditorBodyView(localizer: localizer, theme: theme)
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func configure(
        section: TicketConditionEditorSection,
        previewText: String,
        localizer: Localizer
    ) {
        bodyView.configure(section: section, previewText: previewText, localizer: localizer)
    }

    public var preferredBodySize: CGSize {
        CGSize(width: Self.preferredWidth, height: bodyView.preferredHeight + 24)
    }

    public func place(at anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        _ = popoverView.place(
            at: anchorRect,
            bodySize: preferredBodySize,
            preferredSide: .bottom,
            alignment: .end,
            bounds: windowBounds.insetBy(dx: 8, dy: 8)
        )
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onCancel?()
        }
    }
}

// MARK: - Condition Editor Body

@MainActor
private final class ConditionEditorBodyView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            kindSegmented.theme = theme
            symbolField.theme = theme
            operatorSegmented.theme = theme
            priceField.theme = theme
            cancelButton.theme = theme
            doneButton.theme = theme
            needsDisplay = true
        }
    }

    var onSelectKind: ((TicketConditionEditor.Kind) -> Void)?
    var onSymbolChanged: ((String) -> Void)?
    var onSelectOperator: ((OrderConditionOperator) -> Void)?
    var onPriceChanged: ((String) -> Void)?
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    private var localizer: Localizer
    private var note: TicketNotice = TicketNotice("")
    private var previewText: String = ""

    private let kindSegmented: KeelSegmentedControl
    private let symbolField: KeelTextField
    private let operatorSegmented: KeelSegmentedControl
    private let priceField: KeelTextField
    private let cancelButton: KeelButton
    private let doneButton: KeelButton

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        self.kindSegmented = KeelSegmentedControl(segments: [], size: .small, theme: theme)
        self.symbolField = KeelTextField(size: .small, alignment: .left, theme: theme)
        self.operatorSegmented = KeelSegmentedControl(segments: [], size: .small, theme: theme)
        self.priceField = KeelTextField(size: .small, alignment: .right, theme: theme)
        self.cancelButton = KeelButton(
            title: localizer.string("settings.cancel"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.doneButton = KeelButton(
            title: localizer.string("ticket.ui.done"),
            role: .primary,
            size: .small,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        addSubview(kindSegmented)
        addSubview(symbolField)
        addSubview(operatorSegmented)
        addSubview(priceField)
        addSubview(cancelButton)
        addSubview(doneButton)

        kindSegmented.onSelect = { [weak self] raw in
            if let kind = TicketConditionEditor.Kind(rawValue: raw) {
                self?.onSelectKind?(kind)
            }
        }
        symbolField.onTextChanged = { [weak self] text in
            self?.onSymbolChanged?(text)
        }
        symbolField.onCommit = { [weak self] text in
            self?.onSymbolChanged?(text)
        }
        symbolField.onCancel = { [weak self] in
            self?.onCancel?()
        }
        operatorSegmented.onSelect = { [weak self] raw in
            if let op = OrderConditionOperator(rawValue: raw) {
                self?.onSelectOperator?(op)
            }
        }
        priceField.onTextChanged = { [weak self] text in
            self?.onPriceChanged?(text)
        }
        priceField.onCommit = { [weak self] text in
            self?.onPriceChanged?(text)
            if self?.doneButton.isEnabled == true {
                self?.onCommit?()
            }
        }
        priceField.onCancel = { [weak self] in
            self?.onCancel?()
        }
        cancelButton.onAction = { [weak self] in
            self?.onCancel?()
        }
        doneButton.onAction = { [weak self] in
            self?.onCommit?()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        var h: CGFloat = 22 + 8 + 24 + 8 + 24 + 6 + 16
        if !previewText.isEmpty {
            h += 22
        }
        h += 10 + 24
        return h
    }

    func configure(
        section: TicketConditionEditorSection,
        previewText: String,
        localizer: Localizer
    ) {
        self.localizer = localizer
        self.note = section.note
        self.previewText = previewText

        kindSegmented.setAccessibilityLabel(localizer.string("ticket.ui.condition"))
        kindSegmented.segments = section.kinds.map { opt in
            KeelSegmentItem(
                id: opt.id,
                title: opt.title,
                isEnabled: opt.isEnabled,
                disabledReason: opt.disabledReason
            )
        }
        kindSegmented.selectedId = section.kinds.first(where: \.isSelected)?.id

        if symbolField.text != section.symbolText {
            symbolField.text = section.symbolText
        }
        symbolField.placeholder = "SPY"

        symbolField.setAccessibilityLabel(localizer.string("portfolio.col.symbol"))
        operatorSegmented.setAccessibilityLabel(localizer.string("a11y.group.priceSide"))
        priceField.setAccessibilityLabel(localizer.string("portfolio.col.price"))
        operatorSegmented.segments = section.operators.map { opt in
            KeelSegmentItem(
                id: opt.id,
                title: opt.title,
                isEnabled: opt.isEnabled,
                disabledReason: opt.disabledReason
            )
        }
        operatorSegmented.selectedId = section.operators.first(where: \.isSelected)?.id

        if priceField.text != section.priceText {
            priceField.text = section.priceText
        }

        cancelButton.title = localizer.string("settings.cancel")
        doneButton.title = localizer.string("ticket.ui.done")
        doneButton.isEnabled = section.canCommit
        doneButton.disabledReason = section.note.isRefusal ? section.note.text : nil

        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let isRTL = (theme.layoutDirection == .rightToLeft)

        kindSegmented.frame = CGRect(x: 0, y: 0, width: w, height: 22)

        let symW: CGFloat = 84
        let symX: CGFloat = isRTL ? 0 : max(0, w - symW)
        symbolField.frame = CGRect(x: symX, y: 30, width: symW, height: 22)

        let pxW: CGFloat = 78
        let opSize = operatorSegmented.intrinsicContentSize
        let opW = min(124, max(96, opSize.width))
        if isRTL {
            priceField.frame = CGRect(x: 0, y: 62, width: pxW, height: 22)
            operatorSegmented.frame = CGRect(x: pxW + 6, y: 62, width: opW, height: 22)
        } else {
            priceField.frame = CGRect(x: max(0, w - pxW), y: 62, width: pxW, height: 22)
            operatorSegmented.frame = CGRect(x: max(0, w - pxW - 6 - opW), y: 62, width: opW, height: 22)
        }

        let btnY = bounds.height - 22
        let doneW = max(56, doneButton.intrinsicContentSize.width)
        let cancelW = max(58, cancelButton.intrinsicContentSize.width)
        if isRTL {
            doneButton.frame = CGRect(x: 0, y: btnY, width: doneW, height: 22)
            cancelButton.frame = CGRect(x: doneW + 6, y: btnY, width: cancelW, height: 22)
        } else {
            doneButton.frame = CGRect(x: max(0, w - doneW), y: btnY, width: doneW, height: 22)
            cancelButton.frame = CGRect(x: max(0, w - doneW - 6 - cancelW), y: btnY, width: cancelW, height: 22)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)

        // "Symbol" row label
        let symLabelRect: CGRect = isRTL
            ? CGRect(x: 90, y: 30, width: max(0, w - 90), height: 22)
            : CGRect(x: 0, y: 30, width: max(0, symbolField.frame.minX - 8), height: 22)
        KeelTypography.drawSingleLine(
            localizer.string("settings.strip.field"),
            in: symLabelRect,
            font: labelFont,
            color: theme.glassInk,
            alignment: align
        )

        // "Price is" row label
        let priceLabelRect: CGRect = isRTL
            ? CGRect(x: operatorSegmented.frame.maxX + 8, y: 62, width: max(0, w - operatorSegmented.frame.maxX - 8), height: 22)
            : CGRect(x: 0, y: 62, width: max(0, operatorSegmented.frame.minX - 8), height: 22)
        KeelTypography.drawSingleLine(
            localizer.string("ticket.ui.priceIs"),
            in: priceLabelRect,
            font: labelFont,
            color: theme.glassInk,
            alignment: align
        )

        // Quote / validation note
        if !note.text.isEmpty {
            let noteColor = note.isRefusal ? theme.danger : theme.glassSecondaryInk
            KeelTypography.drawSingleLine(
                note.text,
                in: CGRect(x: 0, y: 90, width: w, height: 15),
                font: KeelTypography.font(.subheadline),
                color: noteColor,
                alignment: align
            )
        }

        // Bold condition preview sentence
        if !previewText.isEmpty {
            KeelTypography.drawSingleLine(
                previewText,
                in: CGRect(x: 0, y: 110, width: w, height: 18),
                font: KeelTypography.font(.callout, emphasized: true),
                color: theme.glassInk,
                alignment: align
            )
        }
    }
}

// MARK: - Good-Till-Date 10-Trading-Day Picker Popover (`tk-gtd-pop`)

/// Anchored Liquid Glass `5 × 2` trading-day picker popover for `Time in force = GTD` (`ticket.html` `tk-gtd-pop`).
@MainActor
public final class OrderGoodTillDatePopover: KeelFlippedView, KeelThemeable {
    public static let preferredBodySize = CGSize(width: 276, height: 138)
    /// The body, wider when the days of a language need more room than `Dec 11`.
    private var bodySize = OrderGoodTillDatePopover.preferredBodySize

    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyView.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectDate: ((TradeDate) -> Void)? {
        get { bodyView.onSelectDate }
        set { bodyView.onSelectDate = newValue }
    }

    public var onCancel: (() -> Void)? {
        didSet { popoverView.onCancel = onCancel }
    }

    private let bodyView: GoodTillDateBodyView

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        let body = GoodTillDateBodyView(theme: theme)
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func configure(title: String, dates: [TicketDateOption], footnote: String) {
        bodyView.configure(title: title, dates: dates, footnote: footnote)
        bodySize.width = max(Self.preferredBodySize.width, bodyView.neededWidth + 20)
    }

    public func place(at anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        _ = popoverView.place(
            at: anchorRect,
            bodySize: bodySize,
            preferredSide: .bottom,
            alignment: .end,
            bounds: windowBounds.insetBy(dx: 8, dy: 8)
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
private final class GoodTillDateBodyView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onSelectDate: ((TradeDate) -> Void)?

    private var titleText: String = ""
    private var dates: [TicketDateOption] = []
    private var footnoteText: String = ""

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(title: String, dates: [TicketDateOption], footnote: String) {
        self.titleText = title
        self.dates = dates
        self.footnoteText = footnote
        needsDisplay = true
    }

    /// The weekday above, the date below: `Fri, Dec 11` in English, the date first and a space in Chinese.
    private static func lines(of title: String) -> (weekday: String, date: String)? {
        let isDateFirst = !title.contains(",")
        let parts = title.split(separator: isDateFirst ? " " : ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        return isDateFirst ? (parts[1], parts[0]) : (parts[0], parts[1])
    }

    /// Room for five days in a row with nothing cut off.
    var neededWidth: CGFloat {
        let font = KeelTypography.font(.callout, emphasized: true, tabularDigits: true)
        let widest = dates.compactMap { Self.lines(of: $0.title)?.date }
            .map { KeelTypography.measureSingleLine($0, font: font).width }.max() ?? 0
        return 5 * (widest + 4) + 4 * 4
    }

    private func dayCellRects() -> [CGRect] {
        let cols = 5
        let gap: CGFloat = 4
        let totalW = bounds.width
        let cellW = max(24, floor((totalW - CGFloat(cols - 1) * gap) / CGFloat(cols)))
        let cellH: CGFloat = 34
        let startY: CGFloat = 22

        return dates.enumerated().map { idx, _ in
            let row = idx / cols
            let col = idx % cols
            let visualCol = (theme.layoutDirection == .rightToLeft) ? (cols - 1 - col) : col
            return CGRect(
                x: CGFloat(visualCol) * (cellW + gap),
                y: startY + CGFloat(row) * (cellH + gap),
                width: cellW,
                height: cellH
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let rects = dayCellRects()
        if let idx = rects.firstIndex(where: { $0.contains(pt) }), idx < dates.count {
            onSelectDate?(dates[idx].date)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left

        KeelTypography.drawSingleLine(
            titleText,
            in: CGRect(x: 0, y: 0, width: bounds.width, height: 16),
            font: KeelTypography.font(.callout, emphasized: true, tabularDigits: false),
            color: theme.glassInk,
            alignment: align
        )

        let rects = dayCellRects()
        for (idx, item) in dates.enumerated() where idx < rects.count {
            let r = rects[idx]
            let fill = item.isSelected ? theme.tint : theme.controlFill
            let fg = item.isSelected ? theme.onTint : theme.text
            let subFg = item.isSelected ? theme.onTint.withAlphaComponent(0.85) : theme.muted

            KeelDrawing.fillRoundedRect(r, radius: 6, color: fill)
            if !item.isSelected {
                KeelDrawing.strokeRoundedRect(r, radius: 6, lineWidth: 0.75, color: theme.line)
            }

            if let lines = Self.lines(of: item.title) {
                KeelTypography.drawSingleLine(
                    lines.weekday,
                    in: CGRect(x: r.minX + 2, y: r.minY + 3, width: r.width - 4, height: 13),
                    font: KeelTypography.font(.footnote, emphasized: false, tabularDigits: false),
                    color: subFg,
                    alignment: .center
                )
                KeelTypography.drawSingleLine(
                    lines.date,
                    in: CGRect(x: r.minX + 2, y: r.minY + 16, width: r.width - 4, height: 15),
                    font: KeelTypography.font(.callout, emphasized: item.isSelected, tabularDigits: true),
                    color: fg,
                    alignment: .center
                )
            } else {
                KeelTypography.drawSingleLine(
                    item.title,
                    in: r.insetBy(dx: 2, dy: 0),
                    font: KeelTypography.font(.subheadline, emphasized: item.isSelected, tabularDigits: true),
                    color: fg,
                    alignment: .center
                )
            }
        }

        KeelTypography.drawSingleLine(
            footnoteText,
            in: CGRect(x: 0, y: bounds.height - 15, width: bounds.width, height: 15),
            font: KeelTypography.font(.subheadline, emphasized: false, tabularDigits: false),
            color: theme.glassSecondaryInk,
            alignment: align
        )
    }
}
