import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Anchored Liquid Glass popovers for the Order Window (`TICKET.md`, `ticket.html` `tk-cond-pop` & `tk-gtd-pop`, `PLAN.md` A06):
/// 1. `OrderConditionsPopover`: edits an IB price condition (`Send Only When` or `Cancel If` `<symbol>` is `Above` / `Below` `<price>`).
/// 2. `OrderGoodTillDatePopover`: picks one of the next 10 trading days for a `GTD` order.
@MainActor
public final class OrderConditionsPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 300

    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
            matchesView?.theme = theme
            matchRows.theme = theme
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

    // MARK: The Matches Below the Symbol

    /// The search that every field for a symbol has (`A120`). It opens with the first letter that is typed, not with the editor.
    public var symbolSearch: SymbolSearchViewModel? {
        didSet {
            symbolSearch?.onChange = { [weak self] in self?.showMatches() }
            bodyView.symbolSearch = symbolSearch
        }
    }

    private(set) var matchesView: KeelPopoverView?
    /// Matches stand below the field: what is typed is no symbol yet, and the line below does not call it unknown.
    private(set) var isChoosing = false { didSet { bodyView.isChoosing = isChoosing } }
    private let matchRows: SymbolSearchRowsView
    private let matchScroll = KeelScrollView()

    override public var isHidden: Bool {
        didSet { if isHidden { symbolSearch?.close() } }
    }

    private func showMatches() {
        isChoosing = symbolSearch?.isOpen == true && symbolSearch?.state.rows.isEmpty == false
        guard let symbolSearch, symbolSearch.isOpen else {
            matchesView?.removeFromSuperview()
            matchesView = nil
            return
        }
        matchRows.state = symbolSearch.state
        let popover = matchesView ?? KeelPopoverView(
            contentView: matchScroll, contentInsets: NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6), leavesKeyboard: true, theme: theme
        )
        if popover.superview !== self {
            popover.setAccessibilityLabel(symbolSearch.title)
            addSubview(popover)
            matchesView = popover
        }
        placeMatches()
        if let index = symbolSearch.state.rows.firstIndex(where: \.isHighlighted) { matchRows.scrollToVisible(matchRows.rowRect(index)) }
    }

    private func placeMatches() {
        guard let matchesView, let state = symbolSearch?.state else { return }
        let size = CGSize(width: CGFloat(SymbolSearchViewModel.width) - 40, height: SymbolSearchRowsView.visibleHeight(of: state) + 12)
        _ = matchesView.place(
            at: bodyView.symbolAnchor(in: self), bodySize: size, preferredSide: .bottom, alignment: .end, gap: 2, bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        matchesView.layoutSubtreeIfNeeded()
        matchScroll.fitDocument { _ in max(28, SymbolSearchRowsView.height(of: state)) }
    }

    public init(localizer: Localizer = .english, theme: KeelTheme = .default) {
        self.theme = theme
        let body = ConditionEditorBodyView(localizer: localizer, theme: theme)
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12),
            theme: theme
        )
        matchRows = SymbolSearchRowsView(theme: theme)
        super.init(frame: .zero)
        addSubview(popoverView)
        matchScroll.drawsBackground = false
        matchScroll.borderType = .noBorder
        matchScroll.hasVerticalScroller = true
        matchScroll.autohidesScrollers = true
        matchScroll.documentView = matchRows
        matchRows.onHoverSymbol = { [weak self] symbol in self?.symbolSearch?.pointAt(symbol) }
        matchRows.onPickSymbol = { [weak self] symbol in
            Task { @MainActor in _ = await self?.symbolSearch?.add(symbol) }
        }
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
        CGSize(width: max(Self.preferredWidth, bodyView.preferredWidth + 24), height: bodyView.preferredHeight + 24)
    }

    func symbolFieldAnchor(in targetView: NSView) -> CGRect {
        bodyView.symbolAnchor(in: targetView)
    }

    public func place(at anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        _ = popoverView.place(
            at: anchorRect,
            bodySize: preferredBodySize,
            preferredSide: .left,
            alignment: .start,
            gap: 8,
            bounds: windowBounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.layoutSubtreeIfNeeded()
        placeMatches()
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onCancel?()
        }
    }

    override public func scrollWheel(with event: NSEvent) {
        // Swallow scroll events outside the symbol matches list so they never leak to the Order Form underneath.
    }
}

// MARK: - Condition Editor Body

@MainActor
private final class ConditionEditorBodyView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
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
    var symbolSearch: SymbolSearchViewModel?
    var isChoosing = false { didSet { if isChoosing != oldValue { needsDisplay = true } } }

    func symbolAnchor(in view: NSView) -> CGRect { symbolField.convert(symbolField.bounds, to: view) }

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
        self.kindSegmented = KeelSegmentedControl(segments: [], size: .small, fitsTitles: false, theme: theme)
        self.symbolField = KeelTextField(size: .medium, alignment: .left, theme: theme)
        self.operatorSegmented = KeelSegmentedControl(segments: [], size: .small, theme: theme)
        self.priceField = KeelTextField(size: .medium, alignment: .right, theme: theme)
        self.priceField.usesFiguresFont = true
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
            self?.symbolSearch?.open()
            self?.symbolSearch?.type(text)
        }
        symbolField.onCommit = { [weak self] text in
            guard let search = self?.symbolSearch, search.isOpen else { self?.onSymbolChanged?(text); return }
            search.store.keyAnswers.answer { _ = await search.handleKey(KeyInputEvent(key: .return)) }
        }
        symbolField.onMoveInResults = { [weak self] step in
            guard let search = self?.symbolSearch, search.isOpen else { return false }
            search.store.keyAnswers.answer { _ = await search.handleKey(KeyInputEvent(key: step > 0 ? .arrowDown : .arrowUp)) }
            return true
        }
        symbolField.onLeave = { [weak self] _ in self?.symbolSearch?.close() }
        // Esc closes the matches first, then the editor.
        symbolField.onCancel = { [weak self] in
            if let search = self?.symbolSearch, search.isOpen { search.close() } else { self?.onCancel?() }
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

    private static let fieldWidth: CGFloat = 108
    private var fieldHeight: CGFloat { KeelMetrics.controlHeightMedium }

    /// The rows stand 8 apart. The last-price line and the sentence keep their room while there is nothing to say, so that neither a row nor
    /// a button moves while the user types (`REH-O35`).
    private var rows: (symbol: CGFloat, price: CGFloat, note: CGFloat, preview: CGFloat, buttons: CGFloat) {
        let symbol = KeelControlSize.small.height + 8
        let price = symbol + fieldHeight + 8
        let note = price + fieldHeight + 8
        let preview = note + 14 + 8
        let previewH = previewHeight
        return (symbol, price, note, preview, preview + previewH + 8)
    }

    private var previewHeight: CGFloat {
        guard !previewText.isEmpty else { return 16 }
        let width = max(120, bounds.width > 0 ? bounds.width : OrderConditionsPopover.preferredWidth - 24)
        let box = (previewText as NSString).boundingRect(
            with: CGSize(width: width, height: 120),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .body, color: theme.glassInk, emphasized: true, lineBreakMode: .byWordWrapping)
        )
        return max(16, ceil(box.height))
    }

    var preferredWidth: CGFloat {
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let priceLblW = ceil(KeelTypography.measureSingleLine(localizer.string("ticket.ui.priceIs"), font: labelFont).width)
        let symLblW = ceil(KeelTypography.measureSingleLine(localizer.string("settings.strip.field"), font: labelFont).width)
        let opW = operatorSegmented.intrinsicContentSize.width
        return max(276, max(priceLblW + 8 + opW + 8 + Self.fieldWidth, symLblW + 8 + Self.fieldWidth))
    }

    var preferredHeight: CGFloat { rows.buttons + KeelControlSize.small.height }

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
        doneButton.isEnabled = section.commitReason == nil
        doneButton.disabledReason = section.commitReason

        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width

        let rows = rows
        let controlH = KeelControlSize.small.height
        let fieldH = fieldHeight
        kindSegmented.frame = CGRect(x: 0, y: 0, width: w, height: controlH)

        let fieldW = Self.fieldWidth
        let fieldX: CGFloat = max(0, w - fieldW)
        symbolField.frame = CGRect(x: fieldX, y: rows.symbol, width: fieldW, height: fieldH)
        priceField.frame = CGRect(x: fieldX, y: rows.price, width: fieldW, height: fieldH)
        let opW = operatorSegmented.intrinsicContentSize.width
        operatorSegmented.frame = CGRect(
            x: max(0, w - fieldW - 8 - opW), y: rows.price + ((fieldH - controlH) / 2).rounded(), width: opW, height: controlH
        )

        let doneW = doneButton.intrinsicContentSize.width
        let cancelW = cancelButton.intrinsicContentSize.width
        doneButton.frame = CGRect(x: max(0, w - doneW), y: rows.buttons, width: doneW, height: controlH)
        cancelButton.frame = CGRect(x: max(0, w - doneW - 6 - cancelW), y: rows.buttons, width: cancelW, height: controlH)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let rows = rows
        let fieldH = fieldHeight

        // "Symbol" row label
        let symLabelRect = CGRect(x: 0, y: rows.symbol, width: max(0, symbolField.frame.minX - 8), height: fieldH)
        KeelTypography.drawSingleLine(
            localizer.string("settings.strip.field"),
            in: symLabelRect,
            font: labelFont,
            color: theme.glassInk,
            alignment: .left
        )

        // "Price is" row label
        let priceLabelRect = CGRect(x: 0, y: rows.price, width: max(0, operatorSegmented.frame.minX - 8), height: fieldH)
        KeelTypography.drawSingleLine(
            localizer.string("ticket.ui.priceIs"),
            in: priceLabelRect,
            font: labelFont,
            color: theme.glassInk,
            alignment: .left
        )

        // Quote / validation note
        if !note.text.isEmpty, !(isChoosing && note.isRefusal) {
            let noteColor = note.isRefusal ? theme.danger : theme.glassSecondaryInk
            KeelTypography.drawSingleLine(
                note.text,
                in: CGRect(x: 0, y: rows.note, width: w, height: 14),
                font: KeelTypography.font(.subheadline),
                color: noteColor,
                alignment: .left
            )
        }

        // Bold condition preview sentence
        if !previewText.isEmpty {
            KeelTypography.drawWrapped(
                previewText,
                in: CGRect(x: 0, y: rows.preview, width: w, height: previewHeight),
                style: .body,
                color: theme.glassInk,
                emphasized: true,
                alignment: .left
            )
        }
    }
}

// MARK: - Good-Till-Date 10-Trading-Day Picker Popover (`tk-gtd-pop`)

/// Anchored Liquid Glass `5 × 2` trading-day picker popover for `Time in force = GTD` (`ticket.html` `tk-gtd-pop`).
@MainActor
public final class OrderGoodTillDatePopover: KeelFlippedView, KeelThemeable {
    public static let preferredBodySize = CGSize(width: 236, height: 160)
    /// The body, wider when the days of a language need more room than `Dec 11`.
    private var bodySize = OrderGoodTillDatePopover.preferredBodySize

    public let popoverView: KeelPopoverView

    public var theme: KeelTheme {
        didSet {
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
            contentInsets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12),
            theme: theme
        )
        super.init(frame: .zero)
        addSubview(popoverView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func configure(title: String, dates: [TicketDateOption], footnote: String) {
        bodyView.configure(title: title, dates: dates, footnote: footnote)
        bodySize.width = max(Self.preferredBodySize.width, bodyView.neededWidth + 24)
        bodySize.height = 24 + bodyView.height(forWidth: bodySize.width - 24)
    }

    public func place(at anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        _ = popoverView.place(
            at: anchorRect,
            bodySize: bodySize,
            preferredSide: .left,
            alignment: .start,
            gap: 8,
            bounds: windowBounds.insetBy(dx: 8, dy: 8)
        )
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onCancel?()
        }
    }

    override public func scrollWheel(with event: NSEvent) {
        // Swallow scroll events so scrolling over the GTD picker never leaks to the Order Form underneath.
    }
}

@MainActor
private final class GoodTillDateFocusOverlay: NSView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}

@MainActor
private final class GoodTillDateBodyView: KeelFlippedView, KeelThemeable, KeelKeyboardFirst, KeelAccessibilityHitContainer {
    private static let dayCornerRadius: CGFloat = KeelMetrics.dayCellCornerRadius
    private static let lensInset: CGFloat = KeelMetrics.segmentLensInset(forCapsuleHeight: cellHeight)

    private struct DayVisualKey: Equatable {
        let weekday: String
        let dayOfMonth: String
        let isSelected: Bool
        let isHovered: Bool
        let isPressed: Bool
        let theme: KeelTheme
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            selectedLens.theme = theme
            syncDayBodies()
            wordsOverlay.needsDisplay = true
            focusOverlay.needsDisplay = true
            needsDisplay = true
        }
    }

    var onSelectDate: ((TradeDate) -> Void)?

    private var titleText: String = ""
    private var dates: [TicketDateOption] = []
    private var footnoteText: String = ""
    private var dayBodies: [TradeDate: KeelGlassBody] = [:]
    private var dayVisualKeys: [TradeDate: DayVisualKey] = [:]
    private let selectedLens: KeelGlassLens
    private let wordsOverlay = GoodTillDateFocusOverlay()
    private let focusOverlay = GoodTillDateFocusOverlay()
    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { syncDayBodies() } }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        self.selectedLens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        selectedLens.customCornerRadius = Self.dayCornerRadius - Self.lensInset
        selectedLens.isHidden = true
        wordsOverlay.onDraw = { [weak self] _ in self?.drawAllDayLabels() }
        focusOverlay.onDraw = { [weak self] _ in self?.drawFocusRingOverlay() }
        addSubview(selectedLens)
        addSubview(wordsOverlay)
        addSubview(focusOverlay)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.pressedIndex = nil
            if clearHover { self.hovered = nil }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(title: String, dates: [TicketDateOption], footnote: String) {
        // Every quote of the ticket comes by here: the day that the arrow keys have reached stays.
        guard title != titleText || dates != self.dates || footnote != footnoteText else { return }
        self.titleText = title
        self.dates = dates
        self.footnoteText = footnote
        self.spokenDays = nil
        goToSelectedDay()
        syncDayBodies()
        focusOverlay.needsDisplay = true
        needsDisplay = true
    }

    private func goToSelectedDay() {
        focusedIndex = dates.firstIndex(where: \.isSelected) ?? max(0, min(focusedIndex, dates.count - 1))
    }

    override var acceptsFirstResponder: Bool { !dates.isEmpty }
    /// The days have the keyboard as soon as their popover opens.
    var firstForKeyboard: NSView? { self }

    private var focusedIndex: Int = 0 {
        didSet { if focusedIndex != oldValue { focusOverlay.needsDisplay = true } }
    }

    private var spokenDays: [KeelChoiceElement]?

    override func accessibilityChildren() -> [Any]? {
        let rects = dayCellRects()
        if let spokenDays, spokenDays.count == dates.count {
            for (idx, el) in spokenDays.enumerated() where idx < rects.count {
                el.place(at: rects[idx], in: self)
            }
            return spokenDays
        }
        let made = zip(dates, rects).map { item, rect in
            KeelChoiceElement.make(
                label: "\(item.weekday), \(item.title)",
                role: .button,
                rect: rect,
                in: self,
                isSelected: item.isSelected,
                isEnabled: true
            ) { [weak self] in
                self?.onSelectDate?(item.date)
            }
        }
        spokenDays = made
        return made
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) {
            ($0 as? GoodTillDateBodyView)?.keelAccessibilityChild(at: point)
        } ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        (accessibilityChildren() as? [KeelChoiceElement])?.first { $0.accessibilityFrame().contains(screenPoint) }
    }

    /// The ring belongs to the keyboard: opened with a click, the days show it with the first key.
    private var showsRing = false { didSet { if showsRing != oldValue { focusOverlay.needsDisplay = true } } }

    override func becomeFirstResponder() -> Bool {
        showsRing = NSApp.currentEvent?.type == .keyDown
        goToSelectedDay()
        focusOverlay.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        focusOverlay.needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard !dates.isEmpty else { super.keyDown(with: event); return }
        showsRing = true
        switch event.keyCode {
        case 123: // Left
            focusedIndex = (focusedIndex - 1 + dates.count) % dates.count
        case 124: // Right
            focusedIndex = (focusedIndex + 1) % dates.count
        case 126: // Up
            if focusedIndex >= Self.columns { focusedIndex -= Self.columns }
        case 125: // Down
            if focusedIndex / Self.columns < (dates.count - 1) / Self.columns {
                focusedIndex = min(dates.count - 1, focusedIndex + Self.columns)
            }
        case 36, 76, 49: // Return, Enter, Space
            if !event.isARepeat, dates.indices.contains(focusedIndex) {
                onSelectDate?(dates[focusedIndex].date)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        wordsOverlay.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -KeelMetrics.focusRingPad, dy: -KeelMetrics.focusRingPad)
        syncDayBodies()
    }

    override func layout() {
        super.layout()
        wordsOverlay.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -KeelMetrics.focusRingPad, dy: -KeelMetrics.focusRingPad)
        syncDayBodies()
    }

    private static let columns = 5
    private static var weekdayFont: NSFont { KeelTypography.systemFont(ofSize: 11, tabularDigits: false) }
    private static var dayNumberFont: NSFont { KeelTypography.figures(ofSize: 12, weight: .semibold) }
    private static let cellHeight: CGFloat = 38
    private static let gap: CGFloat = 6
    private static let firstRow: CGFloat = 16 + 8

    /// Room for five days in a row with nothing cut off.
    var neededWidth: CGFloat {
        let widest = dates.map { max(
            KeelTypography.measureSingleLine($0.weekday, font: Self.weekdayFont).width,
            KeelTypography.measureSingleLine($0.dayOfMonth, font: Self.dayNumberFont).width
        ) }.max() ?? 0
        return max(
            5 * (widest + 8) + 4 * Self.gap,
            KeelTypography.measureSingleLine(titleText, font: KeelTypography.font(.body, emphasized: true)).width
        )
    }

    private var footnoteTop: CGFloat {
        let lines = CGFloat((dates.count + Self.columns - 1) / Self.columns)
        return Self.firstRow + lines * Self.cellHeight + max(0, lines - 1) * Self.gap + 8
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let box = (footnoteText as NSString).boundingRect(
            with: CGSize(width: width, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .subheadline, color: theme.text, lineBreakMode: .byWordWrapping)
        )
        return footnoteTop + ceil(box.height)
    }

    private func dayCellRects() -> [CGRect] {
        let cols = Self.columns
        let gap = Self.gap
        let cellW = max(24, (bounds.width - CGFloat(cols - 1) * gap) / CGFloat(cols))
        let cellH = Self.cellHeight
        let startY = Self.firstRow

        return dates.enumerated().map { idx, _ in
            let row = idx / cols
            let col = idx % cols
            return CGRect(
                x: CGFloat(col) * (cellW + gap),
                y: startY + CGFloat(row) * (cellH + gap),
                width: cellW,
                height: cellH
            )
        }
    }

    /// The day under the pointer.
    private var hovered: Int? { didSet { if hovered != oldValue { syncDayBodies() } } }
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        )
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hovered = dayCellRects().firstIndex { $0.contains(point) }
    }

    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let rects = dayCellRects()
        if let idx = rects.firstIndex(where: { $0.contains(pt) }), idx < dates.count {
            pressedIndex = idx
            hovered = idx
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedIndex else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rects = dayCellRects()
        hovered = (rects.indices.contains(pressedIndex) && rects[pressedIndex].contains(pt)) ? pressedIndex : nil
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedIndex else { return }
        pressedIndex = nil
        let pt = convert(event.locationInWindow, from: nil)
        let rects = dayCellRects()
        let hit = rects.firstIndex { $0.contains(pt) }
        hovered = hit
        if hit == pressed, dates.indices.contains(pressed), !isHiddenOrHasHiddenAncestor {
            onSelectDate?(dates[pressed].date)
        }
    }

    private func syncDayBodies() {
        guard bounds.width > 0 else { return }
        let rects = dayCellRects()
        let wanted = Set(dates.map(\.date))
        for (date, body) in dayBodies where !wanted.contains(date) {
            body.removeFromSuperview()
            dayBodies[date] = nil
            dayVisualKeys[date] = nil
        }

        var selectedRect: CGRect?
        for (idx, item) in dates.enumerated() where idx < rects.count {
            let targetFrame = rects[idx]
            if item.isSelected { selectedRect = targetFrame }
            let body: KeelGlassBody
            let isNew: Bool
            if let existing = dayBodies[item.date] {
                body = existing
                isNew = false
            } else {
                let created = KeelGlassBody(cornerRadius: Self.dayCornerRadius, tint: theme.choiceGround, isInteractive: true, theme: theme)
                created.frame = targetFrame
                created.onDraw = nil
                addSubview(created, positioned: .below, relativeTo: selectedLens)
                dayBodies[item.date] = created
                body = created
                isNew = true
            }

            if isNew || body.frame != targetFrame {
                body.frame = targetFrame
            }

            let key = DayVisualKey(
                weekday: item.weekday,
                dayOfMonth: item.dayOfMonth,
                isSelected: item.isSelected,
                isHovered: hovered == idx,
                isPressed: pressedIndex == idx && hovered == idx,
                theme: theme
            )
            if isNew || dayVisualKeys[item.date] != key {
                dayVisualKeys[item.date] = key
                body.theme = theme
                body.isUsable = true
                body.isFlat = false
                body.tint = theme.choiceGround
                body.tintsPlainFill = false
                body.plainFill = theme.plainChoiceGround
                body.needsDisplay = true
            }
        }
        if let selectedRect {
            let lensRect = selectedRect.insetBy(dx: Self.lensInset, dy: Self.lensInset)
            selectedLens.isHidden = false
            selectedLens.put(KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width), y: lensRect.minY, height: lensRect.height)
        } else {
            selectedLens.isHidden = true
        }
        wordsOverlay.needsDisplay = true
    }

    private func drawAllDayLabels() {
        let rects = dayCellRects()
        for (idx, item) in dates.enumerated() where idx < rects.count {
            let r = rects[idx]
            guard r.width > 0, r.height > 0, let key = dayVisualKeys[item.date] else { continue }
            let isPlain = dayBodies[item.date]?.isPlain == true
            if !key.theme.isWindowInactive, key.isHovered || key.isPressed {
                let glow = key.theme.glassPointerOverlay(isPressed: key.isPressed, isPlain: isPlain)
                let pill = key.isSelected ? r.insetBy(dx: Self.lensInset, dy: Self.lensInset) : r
                KeelDrawing.fillRoundedRect(pill, radius: key.isSelected ? Self.dayCornerRadius - Self.lensInset : Self.dayCornerRadius, color: glow)
            }
            if key.isSelected, key.theme.increaseContrast, let edge = key.theme.controlEdge {
                let pill = r.insetBy(dx: Self.lensInset, dy: Self.lensInset)
                KeelDrawing.strokeRoundedRect(pill, radius: Self.dayCornerRadius - Self.lensInset, color: edge)
            }
            let weekdayInk = key.isSelected ? key.theme.glassInk : key.theme.glassSecondaryInk
            let dayInk = key.theme.glassInk
            let numFont = key.isSelected ? Self.dayNumberFont : KeelTypography.figures(ofSize: 12, weight: .regular)
            KeelTypography.drawSingleLine(
                key.weekday,
                in: CGRect(x: r.minX + 2, y: r.minY + 4, width: r.width - 4, height: 14),
                font: Self.weekdayFont,
                color: weekdayInk,
                alignment: .center
            )
            KeelTypography.drawSingleLine(
                key.dayOfMonth,
                in: CGRect(x: r.minX + 2, y: r.minY + 18, width: r.width - 4, height: 16),
                font: numFont,
                color: dayInk,
                alignment: .center
            )
        }
    }

    private func drawFocusRingOverlay() {
        guard showsRing, window?.firstResponder === self else { return }
        let rects = dayCellRects()
        guard rects.indices.contains(focusedIndex) else { return }
        let shifted = rects[focusedIndex].offsetBy(dx: KeelMetrics.focusRingPad, dy: KeelMetrics.focusRingPad)
        KeelDrawing.drawFocusRing(shifted, radius: Self.dayCornerRadius, color: theme.focusRing)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            titleText,
            in: CGRect(x: 0, y: 0, width: bounds.width, height: 16),
            font: KeelTypography.font(.body, emphasized: true, tabularDigits: false),
            color: theme.glassInk,
            alignment: .left
        )

        KeelTypography.drawWrapped(
            footnoteText,
            in: CGRect(x: 0, y: footnoteTop, width: bounds.width, height: max(0, bounds.height - footnoteTop)),
            style: .subheadline,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
    }
}

