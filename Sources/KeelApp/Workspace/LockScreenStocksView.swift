import AppKit
import KeelCore
import KeelUI

/// `Settings › Privacy and Security › Lock Screen Stocks` editable symbol group and `+` 400 ms search popover
/// (`PLAN.md` A09, `r13/LOCK-SYMBOLS.md`, `locklist.html` / `locklist.css` / `locklist.js`).
@MainActor
public final class LockScreenStocksView: KeelFlippedView, KeelThemeable {
    public let viewModel: LockStocksViewModel

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            listBoxView.theme = theme
            plusButton.theme = theme
            minusButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onOpenAddPopover: ((_ anchorInSelf: CGRect) -> Void)?
    public var onUserActivity: (() -> Void)?

    public let listBoxView: LockStocksListBoxView
    public let plusButton: KeelIconButton
    public let minusButton: KeelIconButton

    public init(viewModel: LockStocksViewModel, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.theme = theme
        self.listBoxView = LockStocksListBoxView(viewModel: viewModel, theme: theme)
        self.plusButton = KeelIconButton(
            symbolName: "plus",
            accessibilityTitle: viewModel.addTooltip,
            sizeStyle: .regular24,
            isEnabled: viewModel.canAdd,
            toolTipText: viewModel.addTooltip,
            theme: theme
        )
        self.minusButton = KeelIconButton(
            symbolName: "minus",
            accessibilityTitle: viewModel.removeTooltip,
            sizeStyle: .regular24,
            isEnabled: viewModel.canRemove,
            toolTipText: viewModel.removeTooltip,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        listBoxView.onUserActivity = { [weak self] in
            self?.onUserActivity?()
        }

        plusButton.onAction = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            if self.viewModel.isSearchOpen {
                self.viewModel.closeSearch()
            } else {
                self.viewModel.openSearch()
                if self.viewModel.isSearchOpen {
                    self.onOpenAddPopover?(self.plusButton.frame)
                }
            }
        }

        minusButton.onAction = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            Task { @MainActor in
                await self.viewModel.removeSelected()
            }
        }

        addSubview(listBoxView)
        addSubview(plusButton)
        addSubview(minusButton)
        reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func reloadFromViewModel() {
        plusButton.isEnabled = viewModel.canAdd
        plusButton.isToggled = viewModel.isSearchOpen
        plusButton.accessibilityTitle = viewModel.addTooltip
        plusButton.toolTip = viewModel.addTooltip

        minusButton.isEnabled = viewModel.canRemove
        minusButton.accessibilityTitle = viewModel.removeTooltip
        minusButton.toolTip = viewModel.removeTooltip

        listBoxView.reloadFromViewModel()
        needsLayout = true
        needsDisplay = true
    }

    /// The built-in stocks, the count, why nothing can be added and the line below are drawn; VoiceOver reads them here.
    override public func accessibilityChildren() -> [Any]? {
        let w = max(0, bounds.width - 24)
        let bar = builtInSectionHeight + ownHeaderHeight + listBoxView.preferredHeight
        var texts = [
            KeelChoiceElement.text(viewModel.builtInTitle, value: viewModel.builtInText, rect: CGRect(x: 12, y: 9, width: w, height: 34), in: self),
            KeelChoiceElement.text(viewModel.countText, rect: CGRect(x: max(80, bounds.width - 152), y: bar + 2, width: 140, height: 24), in: self)
        ]
        if let line = viewModel.line {
            texts.append(KeelChoiceElement.text(line, rect: CGRect(x: 12, y: bar + bottomBarHeight + 8, width: w, height: 18), in: self))
        }
        texts.append(KeelChoiceElement.text(viewModel.footer, rect: CGRect(x: 10, y: cardHeight + 6, width: w, height: 15), in: self))
        return texts + (super.accessibilityChildren() ?? [])
    }

    private var builtInSectionHeight: CGFloat { 52 }
    private var ownHeaderHeight: CGFloat { 32 }
    private var bottomBarHeight: CGFloat { 32 }

    private var statusLineHeight: CGFloat {
        viewModel.line == nil ? 0 : 34
    }

    private var footerHeight: CGFloat { 22 }

    private var cardHeight: CGFloat {
        builtInSectionHeight + ownHeaderHeight + listBoxView.preferredHeight + bottomBarHeight + statusLineHeight
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        _ = width
        return cardHeight + footerHeight
    }

    /// Returns the `+` button anchor rectangle in `targetView` coordinates for placing the add-symbol popover.
    public func plusButtonAnchor(in targetView: NSView) -> CGRect {
        convert(plusButton.frame, to: targetView)
    }

    override public func layout() {
        super.layout()
        let w = bounds.width
        guard w > 0 else { return }

        let listY = builtInSectionHeight + ownHeaderHeight
        let listH = listBoxView.preferredHeight
        listBoxView.frame = CGRect(x: 6, y: listY, width: max(0, w - 12), height: listH)

        let barY = listY + listH
        let isRTL = (theme.layoutDirection == .rightToLeft)
        if isRTL {
            plusButton.frame = CGRect(x: w - 6 - 26, y: barY + 2, width: 26, height: 24)
            minusButton.frame = CGRect(x: w - 6 - 26 - 5 - 26, y: barY + 2, width: 26, height: 24)
        } else {
            plusButton.frame = CGRect(x: 6, y: barY + 2, width: 26, height: 24)
            minusButton.frame = CGRect(x: 6 + 26 + 5, y: barY + 2, width: 26, height: 24)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0 else { return }

        let cardRect = CGRect(x: 0, y: 0, width: w, height: cardHeight)
        let r = KeelMetrics.cardCornerRadius
        KeelDrawing.fillRoundedRect(cardRect, radius: r, color: theme.panel)
        KeelDrawing.strokeRoundedRect(cardRect, radius: r, lineWidth: 0.75, color: theme.line)

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left

        // 1. Built-in row
        KeelTypography.drawSingleLine(
            viewModel.builtInTitle,
            in: CGRect(x: 12, y: 9, width: max(0, w - 24), height: 16),
            font: KeelTypography.font(.body, tabularDigits: false),
            color: theme.text,
            alignment: align
        )
        KeelTypography.drawSingleLine(
            viewModel.builtInText,
            in: CGRect(x: 12, y: 28, width: max(0, w - 24), height: 15),
            font: KeelTypography.font(.callout),
            color: theme.glassSecondaryInk,
            alignment: align
        )

        // Hairline between Built-in and Added by You
        let sep1 = NSBezierPath()
        sep1.lineWidth = 1.0
        sep1.move(to: CGPoint(x: 10, y: builtInSectionHeight + 0.5))
        sep1.line(to: CGPoint(x: w - 10, y: builtInSectionHeight + 0.5))
        theme.separator.setStroke()
        sep1.stroke()

        // 2. Added by You header
        KeelTypography.drawSingleLine(
            viewModel.ownTitle,
            in: CGRect(x: 12, y: builtInSectionHeight + 10, width: max(0, w - 24), height: 16),
            font: KeelTypography.font(.body, tabularDigits: false),
            color: theme.text,
            alignment: align
        )

        // 3. Bottom `+ | −` bar divider and `2 of 20` count
        let barY = builtInSectionHeight + ownHeaderHeight + listBoxView.preferredHeight
        let divX: CGFloat = isRTL ? (w - 6 - 26 - 2.5) : (6 + 26 + 2.5)
        let barDiv = NSBezierPath()
        barDiv.lineWidth = 1.0
        barDiv.move(to: CGPoint(x: divX, y: barY + 7))
        barDiv.line(to: CGPoint(x: divX, y: barY + 21))
        theme.line.setStroke()
        barDiv.stroke()

        let countRect: CGRect = isRTL
            ? CGRect(x: 12, y: barY + 2, width: 140, height: 24)
            : CGRect(x: max(80, w - 152), y: barY + 2, width: 140, height: 24)
        KeelTypography.drawSingleLine(
            viewModel.countText,
            in: countRect,
            font: KeelTypography.font(.callout),
            color: theme.glassSecondaryInk,
            alignment: isRTL ? .left : .right
        )

        // 4. Optional offline / 20-symbol limit status line
        if let statusLine = viewModel.line {
            let lineTop = barY + bottomBarHeight
            let sep2 = NSBezierPath()
            sep2.lineWidth = 1.0
            sep2.move(to: CGPoint(x: 10, y: lineTop + 0.5))
            sep2.line(to: CGPoint(x: w - 10, y: lineTop + 0.5))
            theme.separator.setStroke()
            sep2.stroke()

            KeelTypography.drawSingleLine(
                statusLine,
                in: CGRect(x: 12, y: lineTop + 8, width: max(0, w - 24), height: 18),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.text,
                alignment: align
            )
        }

        // 5. Group footnote below the card
        KeelTypography.drawSingleLine(
            viewModel.footer,
            in: CGRect(x: 10, y: cardHeight + 6, width: max(0, w - 20), height: 15),
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: theme.muted,
            alignment: align
        )
    }
}

/// Focusable `Added by You` list rows inside `LockScreenStocksView` (`locklist.css` `.ll-list`).
@MainActor
public final class LockStocksListBoxView: KeelFlippedView, KeelThemeable {
    public let viewModel: LockStocksViewModel

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onUserActivity: (() -> Void)?

    public private(set) var rows: [LockStockRow] = []

    public init(viewModel: LockStocksViewModel, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(viewModel.ownTitle)
        reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    /// The rows are drawn; VoiceOver reads each one, and selects it as a click does.
    override public func accessibilityChildren() -> [Any]? {
        guard !rows.isEmpty else { return [KeelChoiceElement.text(viewModel.emptyText, rect: bounds, in: self)] }
        return rows.enumerated().map { index, row in
            KeelChoiceElement.make(
                label: [row.symbol, row.name, row.exchange].filter { !$0.isEmpty }.joined(separator: ", "),
                role: .button,
                rect: rowRect(at: index),
                in: self,
                isSelected: row.isSelected
            ) { [weak self] in
                self?.onUserActivity?()
                Task { @MainActor in await self?.viewModel.select(row.symbol) }
            }
        }
    }

    public func reloadFromViewModel() {
        setAccessibilityLabel(viewModel.ownTitle)
        rows = viewModel.rows
        needsDisplay = true
    }

    public var preferredHeight: CGFloat {
        if rows.isEmpty {
            return 56
        }
        let rowH: CGFloat = 28
        let gap: CGFloat = 2
        return 6 + CGFloat(rows.count) * rowH + CGFloat(max(0, rows.count - 1)) * gap
    }

    private func rowRect(at index: Int) -> CGRect {
        let y: CGFloat = 2 + CGFloat(index) * 30
        return CGRect(x: 0, y: y, width: bounds.width, height: 28)
    }

    override public func mouseDown(with event: NSEvent) {
        onUserActivity?()
        takeKeyboard()
        let pt = convert(event.locationInWindow, from: nil)
        for idx in rows.indices where rowRect(at: idx).contains(pt) {
            let sym = rows[idx].symbol
            Task { @MainActor in
                await viewModel.select(sym)
            }
            break
        }
        needsDisplay = true
    }

    override public func keyDown(with event: NSEvent) {
        onUserActivity?()
        // Esc and Tab are the window's.
        guard let keyInput = MainWindowController.convertKeyEvent(event, in: window),
              [.arrowUp, .arrowDown, .delete, .forwardDelete].contains(keyInput.key) else {
            super.keyDown(with: event)
            return
        }
        answer(event, in: viewModel.store.keyAnswers) { await self.viewModel.handleListKey(keyInput) }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let hasFocus = (window?.firstResponder === self)

        if rows.isEmpty {
            KeelTypography.drawSingleLine(
                viewModel.emptyText,
                in: rect.insetBy(dx: 8, dy: 0),
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: .center
            )
            if hasFocus {
                KeelDrawing.drawFocusRing(rect, radius: 8, color: theme.focusRing)
            }
            return
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold)
        let nameFont = KeelTypography.font(.body, tabularDigits: false)
        let exFont = KeelTypography.font(.callout, tabularDigits: false)

        for (idx, row) in rows.enumerated() {
            let rRect = rowRect(at: idx)
            let symColor: NSColor
            let secondaryColor: NSColor

            if row.isSelected {
                if hasFocus {
                    KeelDrawing.fillRoundedRect(rRect, radius: 6, color: theme.selectedRowFocused)
                    symColor = theme.onTint
                    secondaryColor = theme.onTint
                } else {
                    // `LOCK-SYMBOLS.md` §5.5: on unfocused grey selection, name and exchange take primary text ink (>= 8.3:1 contrast)
                    KeelDrawing.fillRoundedRect(rRect, radius: 6, color: theme.selectedRowOverlay)
                    symColor = theme.text
                    secondaryColor = theme.text
                }
            } else {
                symColor = theme.text
                secondaryColor = theme.glassSecondaryInk
            }

            let exW = ceil(KeelTypography.measureSingleLine(row.exchange, font: exFont).width) + 4
            if isRTL {
                let symRect = CGRect(x: rRect.maxX - 8 - 58, y: rRect.minY, width: 58, height: rRect.height)
                let exRect = CGRect(x: rRect.minX + 8, y: rRect.minY, width: exW, height: rRect.height)
                let nameRect = CGRect(
                    x: exRect.maxX + 10,
                    y: rRect.minY,
                    width: max(0, symRect.minX - 10 - (exRect.maxX + 10)),
                    height: rRect.height
                )
                KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .right)
                KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secondaryColor, alignment: .right)
                KeelTypography.drawSingleLine(row.exchange, in: exRect, font: exFont, color: secondaryColor, alignment: .left)
            } else {
                let symRect = CGRect(x: rRect.minX + 8, y: rRect.minY, width: 58, height: rRect.height)
                let exRect = CGRect(x: rRect.maxX - 8 - exW, y: rRect.minY, width: exW, height: rRect.height)
                let nameRect = CGRect(
                    x: symRect.maxX + 8,
                    y: rRect.minY,
                    width: max(0, exRect.minX - 10 - (symRect.maxX + 8)),
                    height: rRect.height
                )
                KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .left)
                KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secondaryColor, alignment: .left)
                KeelTypography.drawSingleLine(row.exchange, in: exRect, font: exFont, color: secondaryColor, alignment: .right)
            }
        }
    }
}

/// Anchored `+` search popover content view for `Lock Screen Stocks` (`360 pt` wide, 400 ms debounced search, `"In the list"` rows).
@MainActor
public final class LockStocksSearchPopoverContentView: KeelFlippedView, KeelThemeable {
    public let viewModel: LockStocksViewModel

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            searchField.theme = theme
            resultsView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUserActivity: (() -> Void)?
    /// A stock was added, and the search has closed.
    var onAdded: (() -> Void)?

    public let searchField: KeelSearchField
    private let scrollView = NSScrollView()
    private let resultsView: SearchResultsDocumentView

    public init(viewModel: LockStocksViewModel, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.theme = theme
        self.searchField = KeelSearchField(
            text: viewModel.searchText,
            placeholder: viewModel.searchPlaceholder,
            accessibilityLabel: viewModel.searchPlaceholder,
            surfaceStyle: .content,
            theme: theme
        )
        self.resultsView = SearchResultsDocumentView(theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        searchField.onTextChanged = { [weak self] text in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.type(text)
        }
        searchField.onSubmit = { [weak self] _ in
            guard let self else { return }
            self.onUserActivity?()
            Task { @MainActor in
                _ = await self.viewModel.handleSearchKey(KeyInputEvent(key: .return))
                if !self.viewModel.isSearchOpen { self.onAdded?() }
            }
        }
        searchField.onMoveInResults = { [weak self] step in
            Task { @MainActor in
                _ = await self?.viewModel.handleSearchKey(KeyInputEvent(key: step > 0 ? .arrowDown : .arrowUp))
            }
            return true
        }
        searchField.cancelsAtOnce = true
        searchField.onCancel = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.closeSearch()
        }

        resultsView.onHoverSymbol = { [weak self] sym in
            self?.viewModel.pointAt(sym)
        }
        resultsView.onPickSymbol = { [weak self] sym in
            guard let self else { return }
            self.onUserActivity?()
            Task { @MainActor in
                if await self.viewModel.add(sym) { self.onAdded?() }
            }
        }

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = resultsView

        addSubview(searchField)
        addSubview(scrollView)
        reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func reloadFromViewModel() {
        if searchField.text != viewModel.searchText {
            searchField.text = viewModel.searchText
        }
        searchField.placeholder = viewModel.searchPlaceholder
        resultsView.state = viewModel.searchState
        needsLayout = true
        needsDisplay = true
    }

    public var preferredBodySize: CGSize {
        let w = CGFloat(LockStocksViewModel.popoverWidth)
        let rowH = CGFloat(LockStocksViewModel.rowHeight)
        let listH: CGFloat
        switch viewModel.searchState {
        case .hint, .searching, .message:
            listH = 30
        case .results(let rows):
            let vis = min(LockStocksViewModel.visibleResults, max(1, rows.count))
            listH = CGFloat(vis) * rowH
        }
        return CGSize(width: w, height: 10 + 28 + 8 + listH + 10)
    }

    override public func layout() {
        super.layout()
        let w = bounds.width
        searchField.frame = CGRect(x: 0, y: 0, width: w, height: 28)
        let listY: CGFloat = 36
        let listH = max(0, bounds.height - listY)
        scrollView.frame = CGRect(x: 0, y: listY, width: w, height: listH)

        let docH: CGFloat
        switch viewModel.searchState {
        case .hint, .searching, .message:
            docH = max(28, listH)
        case .results(let rows):
            docH = CGFloat(rows.count) * CGFloat(LockStocksViewModel.rowHeight)
        }
        scrollView.fitDocument { _ in docH }
    }
}

@MainActor
private final class SearchResultsDocumentView: KeelFlippedView, KeelThemeable {
    var state: LockStockSearchState = .hint("") {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onHoverSymbol: ((String) -> Void)?
    var onPickSymbol: ((String) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        switch state {
        case .hint(let text), .searching(let text), .message(let text):
            return [KeelChoiceElement.text(text, rect: CGRect(x: 7, y: 4, width: max(0, bounds.width - 14), height: 20), in: self)]
        case .results(let rows):
            let height = CGFloat(LockStocksViewModel.rowHeight)
            return rows.enumerated().map { index, row in
                KeelChoiceElement.make(
                    label: [row.symbol, row.name, row.trailingText].filter { !$0.isEmpty }.joined(separator: ", "),
                    help: row.tooltip,
                    role: .button,
                    rect: CGRect(x: 0, y: CGFloat(index) * height, width: bounds.width, height: height),
                    in: self,
                    isSelected: row.isHighlighted,
                    isEnabled: row.canAdd
                ) { [weak self] in self?.onPickSymbol?(row.symbol) }
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard case .results(let rows) = state else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / CGFloat(LockStocksViewModel.rowHeight))
        if rows.indices.contains(idx), rows[idx].canAdd {
            onHoverSymbol?(rows[idx].symbol)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard case .results(let rows) = state else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / CGFloat(LockStocksViewModel.rowHeight))
        if rows.indices.contains(idx), rows[idx].canAdd {
            onPickSymbol?(rows[idx].symbol)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0 else { return }
        let isRTL = (theme.layoutDirection == .rightToLeft)

        switch state {
        case .hint(let msg), .searching(let msg), .message(let msg):
            KeelTypography.drawSingleLine(
                msg,
                in: CGRect(x: 7, y: 4, width: max(0, w - 14), height: 20),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: isRTL ? .right : .left
            )

        case .results(let rows):
            let rowH = CGFloat(LockStocksViewModel.rowHeight)
            for (idx, row) in rows.enumerated() {
                let rRect = CGRect(x: 0, y: CGFloat(idx) * rowH, width: w, height: rowH)
                let symFont = KeelTypography.systemFont(ofSize: 13, weight: row.canAdd ? .semibold : .medium)
                let nameFont = KeelTypography.font(.body, tabularDigits: false)
                let trailFont = KeelTypography.font(.callout, tabularDigits: false)

                let symColor: NSColor
                let secColor: NSColor
                if row.isHighlighted && row.canAdd {
                    KeelDrawing.fillRoundedRect(rRect, radius: 6, color: theme.tint)
                    symColor = theme.onTint
                    secColor = theme.onTint
                } else if !row.canAdd {
                    symColor = theme.glassSecondaryInk
                    secColor = theme.glassSecondaryInk
                } else {
                    symColor = theme.glassInk
                    secColor = theme.glassSecondaryInk
                }

                let trailW = ceil(KeelTypography.measureSingleLine(row.trailingText, font: trailFont).width) + 4
                if isRTL {
                    let symRect = CGRect(x: rRect.maxX - 8 - 54, y: rRect.minY, width: 54, height: rowH)
                    let trailRect = CGRect(x: rRect.minX + 8, y: rRect.minY, width: trailW, height: rowH)
                    let nameRect = CGRect(
                        x: trailRect.maxX + 8,
                        y: rRect.minY,
                        width: max(0, symRect.minX - 8 - (trailRect.maxX + 8)),
                        height: rowH
                    )
                    KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .right)
                    KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secColor, alignment: .right)
                    KeelTypography.drawSingleLine(row.trailingText, in: trailRect, font: trailFont, color: secColor, alignment: .left)
                } else {
                    let symRect = CGRect(x: rRect.minX + 8, y: rRect.minY, width: 54, height: rowH)
                    let trailRect = CGRect(x: rRect.maxX - 8 - trailW, y: rRect.minY, width: trailW, height: rowH)
                    let nameRect = CGRect(
                        x: symRect.maxX + 8,
                        y: rRect.minY,
                        width: max(0, trailRect.minX - 8 - (symRect.maxX + 8)),
                        height: rowH
                    )
                    KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .left)
                    KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secColor, alignment: .left)
                    KeelTypography.drawSingleLine(row.trailingText, in: trailRect, font: trailFont, color: secColor, alignment: .right)
                }
            }
        }
    }
}
