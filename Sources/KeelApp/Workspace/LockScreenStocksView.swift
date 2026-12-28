import AppKit
import KeelCore
import KeelUI

/// `Settings › Privacy and Security › Lock Screen Stocks` editable symbol group and `+` 400 ms search popover
/// (`PLAN.md` A09, `r13/LOCK-SYMBOLS.md`, `locklist.html` / `locklist.css` / `locklist.js`).
@MainActor
public final class LockScreenStocksView: KeelFlippedView, KeelThemeable {
    public let viewModel: LockStocksViewModel
    override public var mouseDownCanMoveWindow: Bool { false }

    public var theme: KeelTheme {
        didSet {
            listBoxView.theme = theme
            plusButton.theme = theme
            minusButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onOpenAddPopover: ((_ anchorInSelf: CGRect) -> Void)?
    public var onUserActivity: (() -> Void)?
    /// Opacity (0...1) of the brief grey highlight when opened from toolbar search (`A163`).
    public var searchHighlightAlpha: CGFloat = 0 {
        didSet { if searchHighlightAlpha != oldValue { needsDisplay = true } }
    }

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
        self.minusButton.isDestructive = true
        super.init(frame: .zero)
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
        let w = max(0, bounds.width - 20)
        let bar = builtInSectionHeight + ownHeaderHeight + listBoxView.preferredHeight
        var texts = [
            KeelChoiceElement.text(viewModel.builtInTitle, value: viewModel.builtInText, rect: CGRect(x: 10, y: 9, width: w, height: 34), in: self),
            KeelChoiceElement.text(viewModel.countText, rect: CGRect(x: max(80, bounds.width - 152), y: bar + 2, width: 140, height: 24), in: self)
        ]
        if let line = viewModel.line {
            texts.append(KeelChoiceElement.text(line, rect: CGRect(x: 10, y: bar + bottomBarHeight + 8, width: w, height: 16), in: self))
        }
        texts.append(KeelChoiceElement.text(viewModel.footer, rect: CGRect(x: 0, y: cardHeight + 8, width: bounds.width, height: 14), in: self))
        return texts + (super.accessibilityChildren() ?? [])
    }

    private func builtInTextHeight(forWidth width: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(style: .callout, color: theme.muted, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(15, PanelLook.height(of: viewModel.builtInText, attributes: attrs, width: max(120, width - 20)))
    }

    private func builtInSectionHeight(forWidth width: CGFloat) -> CGFloat {
        max(52, 28 + builtInTextHeight(forWidth: width) + 9)
    }

    private var builtInSectionHeight: CGFloat {
        builtInSectionHeight(forWidth: bounds.width > 0 ? bounds.width : 480)
    }

    private var ownHeaderHeight: CGFloat { 33 }
    private var bottomBarHeight: CGFloat { 32 }

    private func statusLineHeight(forWidth width: CGFloat) -> CGFloat {
        guard let line = viewModel.line, !line.isEmpty else { return 0 }
        let attrs = KeelTypography.attributes(style: .callout, color: theme.text, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(34, 16 + PanelLook.height(of: line, attributes: attrs, width: max(120, width - 20)))
    }

    private var statusLineHeight: CGFloat {
        statusLineHeight(forWidth: bounds.width > 0 ? bounds.width : 480)
    }

    private func footerHeight(forWidth width: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(style: .subheadline, color: theme.muted, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(22, 8 + PanelLook.height(of: viewModel.footer, attributes: attrs, width: max(120, width)))
    }

    private var footerHeight: CGFloat {
        footerHeight(forWidth: bounds.width > 0 ? bounds.width : 480)
    }

    private func cardHeight(forWidth width: CGFloat) -> CGFloat {
        builtInSectionHeight(forWidth: width) + ownHeaderHeight + listBoxView.preferredHeight + bottomBarHeight + statusLineHeight(forWidth: width)
    }

    private var cardHeight: CGFloat {
        cardHeight(forWidth: bounds.width > 0 ? bounds.width : 480)
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        cardHeight(forWidth: width) + footerHeight(forWidth: width)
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
        plusButton.frame = CGRect(x: 6, y: barY + 2, width: 26, height: 24)
        minusButton.frame = CGRect(x: 6 + 26 + 5, y: barY + 2, width: 26, height: 24)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0 else { return }

        let cardRect = CGRect(x: 0, y: 0, width: w, height: cardHeight)
        PanelLook.drawBox(cardRect, theme: theme)
        if searchHighlightAlpha > 0 {
            KeelDrawing.fillRoundedRect(cardRect, radius: PanelLook.boxRadius, color: theme.selectedRowOverlay.faded(by: searchHighlightAlpha))
        }

        // 1. Built-in row
        KeelTypography.drawSingleLine(
            viewModel.builtInTitle,
            in: CGRect(x: 10, y: 9, width: max(0, w - 20), height: 16),
            font: KeelTypography.font(.body, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )
        KeelTypography.drawWrapped(
            viewModel.builtInText,
            in: CGRect(x: 10, y: 28, width: max(0, w - 20), height: builtInTextHeight(forWidth: w)),
            style: .callout,
            color: theme.muted,
            alignment: .left
        )

        // Hairline between Built-in and Added by You
        PanelLook.drawSeparator(atY: builtInSectionHeight, width: w, theme: theme)

        // 2. Added by You header
        KeelTypography.drawSingleLine(
            viewModel.ownTitle,
            in: CGRect(x: 10, y: builtInSectionHeight + 11, width: max(0, w - 20), height: 16),
            font: KeelTypography.font(.body, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )

        // 3. Bottom `+ | −` bar divider and `2 of 20` count
        let barY = builtInSectionHeight + ownHeaderHeight + listBoxView.preferredHeight
        let divX: CGFloat = 6 + 26 + 2.5
        let barDiv = NSBezierPath()
        barDiv.lineWidth = 1.0
        barDiv.move(to: CGPoint(x: divX, y: barY + 7))
        barDiv.line(to: CGPoint(x: divX, y: barY + 21))
        theme.line.setStroke()
        barDiv.stroke()

        // While its list is open the plus lies on the grey of a row.
        if viewModel.isSearchOpen { KeelDrawing.fillRoundedRect(plusButton.frame, radius: plusButton.sizeStyle.cornerRadius, color: theme.hoverOverlay) }

        let countRect = CGRect(x: max(80, w - 152), y: barY + 2, width: 140, height: 24)
        KeelTypography.drawSingleLine(
            viewModel.countText,
            in: countRect,
            font: KeelTypography.font(.callout),
            color: theme.muted,
            alignment: .right
        )

        // 4. Optional offline / 20-symbol limit status line
        if let statusLine = viewModel.line {
            let lineTop = barY + bottomBarHeight
            PanelLook.drawSeparator(atY: lineTop, width: w, theme: theme)

            KeelTypography.drawWrapped(
                statusLine,
                in: CGRect(x: 10, y: lineTop + 8, width: max(0, w - 20), height: max(16, statusLineHeight(forWidth: w) - 16)),
                style: .callout,
                color: theme.text,
                alignment: .left
            )
        }

        // 5. Group footnote below the card
        KeelTypography.drawWrapped(
            viewModel.footer,
            in: CGRect(x: 0, y: cardHeight + 8, width: w, height: max(14, footerHeight(forWidth: w) - 8)),
            style: .subheadline,
            color: theme.muted,
            alignment: .left
        )
    }
}

/// Focusable `Added by You` list rows inside `LockScreenStocksView` (`locklist.css` `.ll-list`).
@MainActor
public final class LockStocksListBoxView: KeelFlippedView, KeelThemeable {
    public let viewModel: LockStocksViewModel
    override public var mouseDownCanMoveWindow: Bool { false }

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

    /// Around the empty list, and only when a key brought the keyboard here (`PLAN.md` A208); a chosen row is blue by itself.
    private var showsRing = false { didSet { if showsRing != oldValue { needsDisplay = true } } }

    override public func becomeFirstResponder() -> Bool {
        showsRing = NSApp.currentEvent?.type == .keyDown
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        showsRing = false
        return super.resignFirstResponder()
    }

    /// The rows are drawn; VoiceOver reads each one, and selects it as a click does.
    override public func accessibilityChildren() -> [Any]? {
        guard !rows.isEmpty else { return [KeelChoiceElement.text(viewModel.emptyText, rect: bounds, in: self)] }
        return rows.enumerated().map { index, row in
            KeelChoiceElement.make(
                label: [row.symbol, row.name, row.exchange].filter { !$0.isEmpty }.spokenList(),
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
        showsRing = false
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
        showsRing = true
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
                color: theme.muted,
                alignment: .center
            )
            if hasFocus, showsRing {
                KeelDrawing.drawFocusRing(rect, radius: 8, color: theme.focusRing)
            }
            return
        }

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
                secondaryColor = theme.muted
            }

            let exW = ceil(KeelTypography.measureSingleLine(row.exchange, font: exFont).width) + 4
            let symRect = CGRect(x: rRect.minX + 8, y: rRect.minY, width: 54, height: rRect.height)
            let exRect = CGRect(x: rRect.maxX - 8 - exW, y: rRect.minY, width: exW, height: rRect.height)
            let nameRect = CGRect(
                x: symRect.maxX + 10,
                y: rRect.minY,
                width: max(0, exRect.minX - 10 - (symRect.maxX + 10)),
                height: rRect.height
            )
            KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .left)
            KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secondaryColor, alignment: .left)
            KeelTypography.drawSingleLine(row.exchange, in: exRect, font: exFont, color: secondaryColor, alignment: .right)
        }
    }
}
