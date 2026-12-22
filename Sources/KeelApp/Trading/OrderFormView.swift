import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Shared 5-segment trade-date coverage bar renderer (`HOURS-SPEC.md` §2, `hours.css` `.hr-mini` & `.hr-big`).
@MainActor
enum OrderCoverageBarRenderer {
    /// Draws the `96 × 6 pt` mini coverage bar beside a `Trading hours` radio row.
    static func drawMini(
        _ bar: TicketCoverageBar,
        in rect: CGRect,
        isDimmed: Bool,
        theme: KeelTheme
    ) {
        guard rect.width > 4, rect.height > 2, !bar.segments.isEmpty else { return }
        let alphaFactor: CGFloat = isDimmed ? 0.60 : 1.0

        for (idx, seg) in bar.segments.enumerated() {
            let isLast = (idx == bar.segments.count - 1)
            let x0 = rect.minX + CGFloat(seg.from) * rect.width
            let x1 = rect.minX + CGFloat(seg.to) * rect.width - (isLast ? 0 : 1)
            let segRect = CGRect(x: x0, y: rect.minY, width: max(1, x1 - x0), height: rect.height)

            if seg.kind == .closed {
                KeelDrawing.fillRoundedRect(
                    segRect,
                    radius: 2,
                    color: theme.text.withAlphaComponent(0.16 * alphaFactor)
                )
            } else if seg.isCovered {
                let fill = isDimmed
                    ? theme.text.withAlphaComponent(0.34 * alphaFactor)
                    : theme.accent
                KeelDrawing.fillRoundedRect(segRect, radius: 2, color: fill)
            } else {
                KeelDrawing.fillRoundedRect(
                    segRect,
                    radius: 2,
                    color: theme.text.withAlphaComponent(0.08 * alphaFactor)
                )
                KeelDrawing.strokeRoundedRect(
                    segRect,
                    radius: 2,
                    lineWidth: 1.0,
                    color: theme.text.withAlphaComponent(0.26 * alphaFactor)
                )
            }
        }

        if let now = bar.nowPosition, now.isFinite {
            let clamped = min(1.0, max(0.0, CGFloat(now)))
            let nx = rect.minX + clamped * rect.width
            let needle = CGRect(x: nx - 1.0, y: rect.minY - 2.0, width: 2.0, height: rect.height + 4.0)
            KeelDrawing.fillRoundedRect(needle.insetBy(dx: -0.75, dy: -0.5), radius: 1.2, color: theme.panel)
            KeelDrawing.fillRoundedRect(needle, radius: 1.0, color: theme.text.withAlphaComponent(alphaFactor))
        }
    }

    /// Total height consumed by `drawLarge` (`13 pt` Now label + `10 pt` bar + `3 pt` gap + `13 pt` ticks = `39 pt`).
    static let largeBarTotalHeight: CGFloat = 39

    /// Draws the large `10 pt` 5-segment trade-date coverage bar with `"Now"` needle and session ticks (`8 PM`, `4 AM`, `9:30`, `4 PM`, `8 PM`).
    static func drawLarge(
        _ bar: TicketCoverageBar,
        in rect: CGRect,
        theme: KeelTheme
    ) {
        guard rect.width > 12, !bar.segments.isEmpty else { return }

        let barRect = CGRect(x: rect.minX, y: rect.minY + 13, width: rect.width, height: 10)

        for (idx, seg) in bar.segments.enumerated() {
            let isLast = (idx == bar.segments.count - 1)
            let x0 = barRect.minX + CGFloat(seg.from) * barRect.width
            let x1 = barRect.minX + CGFloat(seg.to) * barRect.width - (isLast ? 0 : 1.5)
            let segRect = CGRect(x: x0, y: barRect.minY, width: max(1, x1 - x0), height: barRect.height)

            if seg.kind == .closed {
                KeelDrawing.fillRoundedRect(segRect, radius: 3, color: theme.text.withAlphaComponent(0.16))
            } else if seg.isCovered {
                KeelDrawing.fillRoundedRect(segRect, radius: 3, color: theme.accent)
            } else {
                KeelDrawing.fillRoundedRect(segRect, radius: 3, color: theme.text.withAlphaComponent(0.08))
                KeelDrawing.strokeRoundedRect(
                    segRect,
                    radius: 3,
                    lineWidth: 1.0,
                    color: theme.text.withAlphaComponent(0.26)
                )
            }
        }

        if let now = bar.nowPosition, now.isFinite {
            let clamped = min(1.0, max(0.0, CGFloat(now)))
            let nx = barRect.minX + clamped * barRect.width
            let needle = CGRect(x: nx - 1.0, y: barRect.minY - 3.0, width: 2.0, height: barRect.height + 6.0)
            KeelDrawing.fillRoundedRect(needle.insetBy(dx: -0.75, dy: -0.5), radius: 1.2, color: theme.panel)
            KeelDrawing.fillRoundedRect(needle, radius: 1.0, color: theme.text)

            if !bar.nowLabel.isEmpty {
                let nowFont = KeelTypography.systemFont(ofSize: 9.5, weight: .semibold, tabularDigits: false)
                let tw = KeelTypography.measureSingleLine(bar.nowLabel, font: nowFont).width + 4
                let tx = min(max(rect.minX, nx - tw * 0.5), max(rect.minX, rect.maxX - tw))
                KeelTypography.drawSingleLine(
                    bar.nowLabel,
                    in: CGRect(x: tx, y: rect.minY, width: tw, height: 12),
                    font: nowFont,
                    color: theme.text,
                    alignment: .center
                )
            }
        }

        var visibleTicks: [CoverageTick] = []
        for (idx, tick) in bar.ticks.enumerated() {
            let isLast = (idx == bar.ticks.count - 1)
            if let prev = visibleTicks.last, !isLast, (tick.position - prev.position) < 0.10 {
                continue
            }
            if isLast, let prev = visibleTicks.last, (tick.position - prev.position) < 0.08, visibleTicks.count > 1 {
                visibleTicks.removeLast()
            }
            visibleTicks.append(tick)
        }
        let tickFont = KeelTypography.systemFont(ofSize: 9.5, weight: .regular, tabularDigits: true)
        let tickY = barRect.maxY + 3

        for (idx, tick) in visibleTicks.enumerated() {
            let tx = barRect.minX + CGFloat(tick.position) * barRect.width
            let tw = KeelTypography.measureSingleLine(tick.label, font: tickFont).width + 4
            let drawX: CGFloat
            let align: NSTextAlignment
            if idx == 0 {
                drawX = barRect.minX
                align = .left
            } else if idx == visibleTicks.count - 1 {
                drawX = max(barRect.minX, barRect.maxX - tw)
                align = .right
            } else {
                drawX = min(max(barRect.minX, tx - tw * 0.5), max(barRect.minX, barRect.maxX - tw))
                align = .center
            }
            KeelTypography.drawSingleLine(
                tick.label,
                in: CGRect(x: drawX, y: tickY, width: tw, height: 12),
                font: tickFont,
                color: theme.faint,
                alignment: align
            )
        }
    }
}

// MARK: - Right-Side 2-Column Order Form (`600 × 512 pt`, `Q-Peek.src.html` `.tw-form`, `PLAN.md` A06)

/// Two-column (`300 pt + 300 pt`) programmatic AppKit Order Form binding every control of `OrderTicketViewModel`
/// (`TICKET.md`, `ORDER-WINDOW-TYPES.md` §2, `ticket-stock-limit-bracket-dark.png`, `ticket-trailing-and-more-dark.png`).
@MainActor
public final class OrderFormView: KeelFlippedView, KeelThemeable {
    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            col1DocumentView.applyKeelTheme(theme)
            col2DocumentView.applyKeelTheme(theme)
            needsLayout = true
            needsDisplay = true
        }
    }

    // MARK: - Intent Callbacks (Zero Direct Broker Calls)

    public var onChooseSide: ((OrderSide) -> Void)?
    public var onChooseSizeMode: ((OrderSizeMode) -> Void)?
    public var onAddStop: (() -> Void)?
    public var onOpenTypeMenu: ((_ anchorInForm: CGRect) -> Void)?
    public var onTypeSelectOrderType: ((_ characters: String, _ timestamp: TimeInterval) -> Void)?
    public var onStepOrderType: ((_ delta: Int) -> Void)?
    public var onFocusField: ((OrderTicketField?) -> Void)?
    public var onTypeField: ((String, OrderTicketField) -> Void)?
    public var onCommitField: ((OrderTicketField) -> Void)?
    public var onStepField: ((OrderTicketField, Int, Bool) -> Void)?
    public var onPickQuickOption: ((String, OrderTicketField) -> Void)?
    public var onChooseTrailingUnit: ((OrderOffsetMode) -> Void)?
    public var onChooseOffsetUnit: ((OrderOffsetMode) -> Void)?
    public var onToggleBracket: ((Bool) -> Void)?
    public var onChooseTimeInForce: ((TimeInForce) -> Void)?
    public var onOpenGoodTillDatePopover: ((_ anchorInForm: CGRect) -> Void)?
    public var onChooseHours: ((TradingHoursChoice) -> Void)?
    public var onToggleMoreFromIB: (() -> Void)?
    public var onToggleAdaptive: ((Bool) -> Void)?
    public var onChooseAdaptivePriority: ((AdaptivePriority) -> Void)?
    public var onOpenConditionPopover: ((_ anchorInForm: CGRect) -> Void)?
    public var onRemoveCondition: (() -> Void)?
    public var onUndoDraftNote: (() -> Void)?
    public var onDismissDraftNote: (() -> Void)?

    private let col1ScrollView = OrderOverlayScrollView()
    private let col2ScrollView = OrderOverlayScrollView()
    private let col1DocumentView = KeelFlippedView()
    private let col2DocumentView = KeelFlippedView()

    private var activeOrderTypeButton: OrderTypePopUpTriggerView?
    private var activeGtdButton: KeelPopUpButton?
    private var activeConditionEditButton: KeelButton?
    private var fieldInputById: [OrderTicketField: OrderStepperFieldControl] = [:]

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        for (scroll, doc) in [(col1ScrollView, col1DocumentView), (col2ScrollView, col2DocumentView)] {
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = false
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = doc
            addSubview(scroll)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Anchor & Field Inspection Helpers

    /// Returns the `Order type` pop-up button's frame in `targetView` coordinates for anchoring `OrderTypeMenuView`.
    public func orderTypeAnchor(in targetView: NSView) -> CGRect {
        guard let btn = activeOrderTypeButton else {
            return CGRect(x: 200, y: 180, width: 196, height: 24)
        }
        return btn.convert(btn.bounds, to: targetView)
    }

    /// Returns the `Condition Edit…` button's frame in `targetView` coordinates for anchoring `OrderConditionsPopover`.
    public func conditionEditAnchor(in targetView: NSView) -> CGRect {
        guard let btn = activeConditionEditButton else {
            return CGRect(x: 480, y: 340, width: 64, height: 22)
        }
        return btn.convert(btn.bounds, to: targetView)
    }

    /// Returns the `Good till` button's frame in `targetView` coordinates for anchoring `OrderGoodTillDatePopover`.
    public func goodTillDateAnchor(in targetView: NSView) -> CGRect {
        guard let btn = activeGtdButton else {
            return CGRect(x: 480, y: 100, width: 110, height: 22)
        }
        return btn.convert(btn.bounds, to: targetView)
    }

    /// Current displayed string value in the text control for `field` (for unit testing chart <-> field synchronization).
    public func displayedText(for field: OrderTicketField) -> String? {
        fieldInputById[field]?.text
    }

    // MARK: - Configuration From `OrderTicketViewModel`

    public func configure(
        ticket: OrderTicketViewModel,
        draftNote: InlineNote?,
        undoLabel: String?,
        localizer: Localizer
    ) {
        // Avoid rebuilding while a text editor inside this form is actively first responder with the exact same text
        rebuildColumns(ticket: ticket, draftNote: draftNote, undoLabel: undoLabel, localizer: localizer)
    }

    private func rebuildColumns(
        ticket: OrderTicketViewModel,
        draftNote: InlineNote?,
        undoLabel: String?,
        localizer: Localizer
    ) {
        for sub in col1DocumentView.subviews { sub.removeFromSuperview() }
        for sub in col2DocumentView.subviews { sub.removeFromSuperview() }
        fieldInputById.removeAll()
        activeOrderTypeButton = nil
        activeGtdButton = nil
        activeConditionEditButton = nil

        let totalW = bounds.width > 40 ? bounds.width : 600
        let halfW = floor(totalW * 0.5)
        let padX: CGFloat = 14
        let colContentW = max(180, halfW - padX * 2)
        let isRTL = (theme.layoutDirection == .rightToLeft)

        let col1Height = populateColumn1(
            in: col1DocumentView,
            ticket: ticket,
            localizer: localizer,
            padX: padX,
            width: colContentW,
            isRTL: isRTL
        )
        let col2Height = populateColumn2(
            in: col2DocumentView,
            ticket: ticket,
            draftNote: draftNote,
            undoLabel: undoLabel,
            localizer: localizer,
            padX: padX,
            width: colContentW,
            isRTL: isRTL
        )

        let minH = max(100, bounds.height)
        col1DocumentView.frame = CGRect(x: 0, y: 0, width: halfW, height: max(minH, col1Height))
        col2DocumentView.frame = CGRect(x: 0, y: 0, width: totalW - halfW, height: max(minH, col2Height))
        needsLayout = true
        needsDisplay = true
    }

    // MARK: - Column 1 (`Side`, `Size`, `Order type`, `Prices`, `Stop and target`)

    private func populateColumn1(
        in container: NSView,
        ticket: OrderTicketViewModel,
        localizer: Localizer,
        padX: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var y: CGFloat = 9

        // 1. Side
        let sideSec = ticket.side
        let sideSeg = KeelSegmentedControl(
            segments: sideSec.options.map { opt in
                KeelSegmentItem(
                    id: opt.id,
                    title: opt.title,
                    isEnabled: opt.isEnabled,
                    disabledReason: opt.disabledReason
                )
            },
            selectedId: sideSec.options.first(where: \.isSelected)?.id,
            size: .small,
            accessibilityLabel: localizer.string("ticket.ui.side"),
            theme: theme,
            onSelect: { [weak self] raw in
                if let side = OrderSide(rawValue: raw) {
                    self?.onChooseSide?(side)
                }
            }
        )
        let sideSegW = min(108, max(80, sideSeg.intrinsicContentSize.width))
        let sideSegX = isRTL ? padX : (padX + width - sideSegW)
        sideSeg.frame = CGRect(x: sideSegX, y: y, width: sideSegW, height: 22)
        container.addSubview(sideSeg)

        let activeSideTitle = sideSec.options.first(where: \.isSelected)?.title ?? ""
        let sideWordColor = (ticket.draft.side == .buy) ? theme.rise : theme.fall
        let sideRowLabel = FormInlineRowLabelView(
            leadingText: localizer.string("ticket.ui.side"),
            trailingAccentText: activeSideTitle,
            trailingAccentColor: sideWordColor,
            theme: theme
        )
        let sideLabelX = isRTL ? (sideSeg.frame.maxX + 8) : padX
        let sideLabelW = max(0, width - sideSegW - 8)
        sideRowLabel.frame = CGRect(x: sideLabelX, y: y, width: sideLabelW, height: 22)
        container.addSubview(sideRowLabel)
        y += 26

        y = addWrappedNote(
            sideSec.positionLine,
            in: container,
            x: padX,
            y: y,
            width: width,
            style: .subheadline,
            color: theme.muted
        )
        y = addGroupDivider(in: container, x: padX, y: y + 7, width: width)

        // 2. Size
        let sizeSec = ticket.size
        if !sizeSec.modes.isEmpty {
            let modeSeg = KeelSegmentedControl(
                segments: sizeSec.modes.map { opt in
                    KeelSegmentItem(
                        id: opt.id,
                        title: opt.title,
                        isEnabled: opt.isEnabled,
                        disabledReason: opt.disabledReason
                    )
                },
                selectedId: sizeSec.modes.first(where: \.isSelected)?.id,
                size: .small,
                accessibilityLabel: localizer.string("ticket.ui.sizeIn"),
                theme: theme,
                onSelect: { [weak self] raw in
                    if let mode = OrderSizeMode(rawValue: raw) {
                        self?.onChooseSizeMode?(mode)
                    }
                }
            )
            let modeW = min(168, max(124, modeSeg.intrinsicContentSize.width))
            let modeX = isRTL ? padX : (padX + width - modeW)
            modeSeg.frame = CGRect(x: modeX, y: y, width: modeW, height: 22)
            container.addSubview(modeSeg)

            let sizeInLabel = FormStaticTextView(
                text: localizer.string("ticket.ui.sizeIn"),
                style: .body,
                color: theme.text,
                theme: theme
            )
            let lblX = isRTL ? (modeSeg.frame.maxX + 6) : padX
            sizeInLabel.frame = CGRect(x: lblX, y: y, width: max(0, width - modeW - 6), height: 22)
            container.addSubview(sizeInLabel)
            y += 28
        }

        y = addFieldRow(
            sizeSec.field,
            labelOverride: nil,
            in: container,
            x: padX,
            y: y,
            width: width,
            localizer: localizer,
            isRTL: isRTL
        )

        if let line = sizeSec.line, !line.text.isEmpty {
            y = addWrappedNote(
                line.text,
                in: container,
                x: padX,
                y: y + 1,
                width: width,
                style: .subheadline,
                color: line.isRefusal ? theme.danger : theme.muted
            )
        }

        if let addStopTitle = sizeSec.addStopTitle, !addStopTitle.isEmpty {
            let btn = KeelButton(
                title: addStopTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onAddStop?() }
            )
            let bs = btn.intrinsicContentSize
            let bx = isRTL ? (padX + width - bs.width) : padX
            btn.frame = CGRect(x: bx, y: y + 4, width: bs.width, height: 22)
            container.addSubview(btn)
            y += 28
        }

        if !sizeSec.field.quickPicks.isEmpty {
            y = addQuickPicksRow(
                sizeSec.field.quickPicks,
                for: .size,
                in: container,
                x: padX,
                y: y + 4,
                width: width,
                isRTL: isRTL
            )
        }
        y = addGroupDivider(in: container, x: padX, y: y + 7, width: width)

        // 3. Order type
        let typeSec = ticket.type
        let popW: CGFloat = min(192, max(156, width - 82))
        let popX = isRTL ? padX : (padX + width - popW)
        let popBtn = OrderTypePopUpTriggerView(
            title: typeSec.title,
            accessibilityLabel: "\(localizer.string("ticket.ui.orderType")): \(typeSec.title)",
            isEnabled: !ticket.isModifying,
            disabledReason: ticket.isModifying ? localizer.string("ticket.fact.workingKeepsType") : nil,
            theme: theme
        )
        popBtn.frame = CGRect(x: popX, y: y, width: popW, height: 24)
        popBtn.onOpenMenu = { [weak self, weak popBtn] in
            guard let self, let popBtn else { return }
            let anchor = popBtn.convert(popBtn.bounds, to: self)
            self.onOpenTypeMenu?(anchor)
        }
        popBtn.onTypeSelect = { [weak self] chars, ts in
            self?.onTypeSelectOrderType?(chars, ts)
        }
        popBtn.onStepType = { [weak self] delta in
            self?.onStepOrderType?(delta)
        }
        container.addSubview(popBtn)
        activeOrderTypeButton = popBtn

        let typeLabel = FormStaticTextView(
            text: localizer.string("ticket.ui.orderType"),
            style: .body,
            color: theme.text,
            theme: theme
        )
        let typeLblX = isRTL ? (popBtn.frame.maxX + 6) : padX
        typeLabel.frame = CGRect(x: typeLblX, y: y, width: max(0, width - popW - 6), height: 24)
        container.addSubview(typeLabel)
        y += 28

        for note in typeSec.notes where !note.isEmpty {
            y = addWrappedNote(
                note,
                in: container,
                x: padX,
                y: y,
                width: width,
                style: .subheadline,
                color: theme.muted
            )
            y += 2
        }

        if let msg = typeSec.message, !msg.text.isEmpty {
            y = addWrappedNote(
                msg.text,
                in: container,
                x: padX,
                y: y + 1,
                width: width,
                style: .subheadline,
                color: msg.isRefusal ? theme.danger : theme.muted
            )
        }
        y = addGroupDivider(in: container, x: padX, y: y + 6, width: width)

        // 4. Prices
        let priceSec = ticket.prices
        for (fIdx, field) in priceSec.fields.enumerated() {
            if fIdx > 0 { y += 6 }
            if !field.units.isEmpty {
                let unitTitleKey = (field.id == .trailing) ? "ticket.ui.trailBy" : "ticket.ui.offsetIn"
                let unitSeg = KeelSegmentedControl(
                    segments: field.units.map { opt in
                        KeelSegmentItem(id: opt.id, title: opt.title, isEnabled: opt.isEnabled)
                    },
                    selectedId: field.units.first(where: \.isSelected)?.id,
                    size: .small,
                    accessibilityLabel: localizer.string(unitTitleKey),
                    theme: theme,
                    onSelect: { [weak self] raw in
                        guard let mode = OrderOffsetMode(rawValue: raw) else { return }
                        if field.id == .trailing {
                            self?.onChooseTrailingUnit?(mode)
                        } else {
                            self?.onChooseOffsetUnit?(mode)
                        }
                    }
                )
                let uw = min(84, max(64, unitSeg.intrinsicContentSize.width))
                let ux = isRTL ? padX : (padX + width - uw)
                unitSeg.frame = CGRect(x: ux, y: y, width: uw, height: 22)
                container.addSubview(unitSeg)

                let unitLbl = FormStaticTextView(
                    text: localizer.string(unitTitleKey),
                    style: .body,
                    color: theme.text,
                    theme: theme
                )
                let ulx = isRTL ? (unitSeg.frame.maxX + 6) : padX
                unitLbl.frame = CGRect(x: ulx, y: y, width: max(0, width - uw - 6), height: 22)
                container.addSubview(unitLbl)
                y += 28
            }

            let primaryOverride: String?
            switch field.id {
            case .limitPrice: primaryOverride = localizer.string("ticket.change.limitPrice")
            case .stopPrice: primaryOverride = localizer.string("ticket.change.stopPrice")
            case .triggerPrice: primaryOverride = localizer.string("ticket.change.triggerPrice")
            default: primaryOverride = nil
            }

            let quickBeforeHelp = !field.quickPicks.isEmpty
            y = addFieldRow(
                field,
                labelOverride: primaryOverride,
                suppressHelpLine: quickBeforeHelp,
                in: container,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )

            if quickBeforeHelp {
                y = addQuickPicksRow(
                    field.quickPicks,
                    for: field.id,
                    in: container,
                    x: padX,
                    y: y + 3,
                    width: width,
                    isRTL: isRTL
                )
                if !field.help.isEmpty {
                    y = addWrappedNote(
                        field.help,
                        in: container,
                        x: padX,
                        y: y + 4,
                        width: width,
                        style: .subheadline,
                        color: theme.muted
                    )
                }
            }
        }

        if !priceSec.summary.isEmpty {
            y = addWrappedNote(
                priceSec.summary,
                in: container,
                x: padX,
                y: y + 3,
                width: width,
                style: .subheadline,
                color: theme.muted
            )
        }

        if !priceSec.priceStepText.isEmpty {
            y = addWrappedNote(
                priceSec.priceStepText,
                in: container,
                x: padX,
                y: y + 3,
                width: width,
                style: .subheadline,
                color: theme.muted
            )
        }

        // 5. Stop and target (shown on fresh stock/ETF orders per `ticket.html` `ticket.fresh` & `ticket-option-dark.png`)
        if !ticket.isModifying && !ticket.isOption {
            y = addGroupDivider(in: container, x: padX, y: y + 7, width: width)
            let brk = ticket.bracket
            let isSwitchEnabled = (brk.disabledReason == nil)
            let sw = KeelSwitch(
                isOn: brk.isOn,
                accessibilityLabel: brk.title,
                isEnabled: isSwitchEnabled,
                theme: theme,
                onToggle: { [weak self] next in
                    self?.onToggleBracket?(next)
                }
            )
            sw.toolTip = brk.disabledReason
            let swW = KeelMetrics.switchSize.width
            let swX = isRTL ? padX : (padX + width - swW)
            sw.frame = CGRect(x: swX, y: y + 2, width: swW, height: 20)
            container.addSubview(sw)

            let brkLbl = FormStaticTextView(
                text: brk.title,
                style: .body,
                color: isSwitchEnabled ? theme.text : theme.muted.withAlphaComponent(0.55),
                theme: theme
            )
            brkLbl.toolTip = brk.disabledReason
            let blx = isRTL ? (sw.frame.maxX + 6) : padX
            brkLbl.frame = CGRect(x: blx, y: y, width: max(0, width - swW - 6), height: 24)
            container.addSubview(brkLbl)
            y += 27

            if let why = brk.disabledReason, !why.isEmpty {
                y = addWrappedNote(
                    why,
                    in: container,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            if brk.isOn {
                for (bIdx, bf) in brk.fields.enumerated() {
                    if bIdx > 0 { y += 5 }
                    y = addFieldRow(
                        bf,
                        labelOverride: nil,
                        in: container,
                        x: padX,
                        y: y + 2,
                        width: width,
                        localizer: localizer,
                        isRTL: isRTL
                    )
                }
                if !brk.outcomeText.isEmpty {
                    y = addWrappedNote(
                        brk.outcomeText,
                        in: container,
                        x: padX,
                        y: y + 4,
                        width: width,
                        style: .body,
                        emphasized: true,
                        color: theme.text
                    )
                }
                if !brk.linkText.isEmpty {
                    y = addWrappedNote(
                        brk.linkText,
                        in: container,
                        x: padX,
                        y: y + 3,
                        width: width,
                        style: .subheadline,
                        color: theme.muted
                    )
                }
            }
        }

        return y + 12
    }

    // MARK: - Column 2 (`Time in force`, `Trading hours`, `More from IB`, Warnings, Note Bar)

    private func populateColumn2(
        in container: NSView,
        ticket: OrderTicketViewModel,
        draftNote: InlineNote?,
        undoLabel: String?,
        localizer: Localizer,
        padX: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var y: CGFloat = 9

        // 1. Time in force
        let tifSec = ticket.timeInForce
        let tifTitle = FormStaticTextView(
            text: localizer.string("ticket.change.tif"),
            style: .body,
            color: theme.text,
            theme: theme
        )
        tifTitle.frame = CGRect(x: padX, y: y, width: width, height: 20)
        container.addSubview(tifTitle)
        y += 23

        if ticket.draft.tif == .opg {
            let roPill = FormReadOnlyPillView(text: tifSec.note, theme: theme)
            roPill.frame = CGRect(x: padX, y: y, width: width, height: 24)
            container.addSubview(roPill)
            y += 26
        } else {
            let tifSeg = KeelSegmentedControl(
                segments: tifSec.options.map { opt in
                    KeelSegmentItem(
                        id: opt.id,
                        title: opt.title,
                        isEnabled: opt.isEnabled,
                        disabledReason: opt.disabledReason
                    )
                },
                selectedId: tifSec.options.first(where: \.isSelected)?.id,
                size: .small,
                accessibilityLabel: localizer.string("ticket.change.tif"),
                theme: theme,
                onSelect: { [weak self] raw in
                    if let tif = TimeInForce(rawValue: raw) {
                        self?.onChooseTimeInForce?(tif)
                    }
                }
            )
            tifSeg.frame = CGRect(x: padX, y: y, width: width, height: 22)
            container.addSubview(tifSeg)
            y += 26

            if ticket.draft.tif == .gtd && !tifSec.dates.isEmpty {
                let gtdChoices = tifSec.dates.map { d in
                    KeelMenuChoiceOption(id: d.id, title: d.title, isEnabled: true)
                }
                let selectedGtdId = tifSec.dates.first(where: \.isSelected)?.id ?? tifSec.dates.first?.id
                let gtdPop = KeelPopUpButton(
                    options: gtdChoices,
                    selectedId: selectedGtdId,
                    size: .small,
                    accessibilityLabel: localizer.string("ticket.change.goodTillDate"),
                    theme: theme
                )
                gtdPop.onOpenCustomMenu = { [weak self, weak gtdPop] _ in
                    guard let self, let gtdPop else { return }
                    let anchor = gtdPop.convert(gtdPop.bounds, to: self)
                    self.onOpenGoodTillDatePopover?(anchor)
                }
                let gtdW = min(148, max(108, gtdPop.intrinsicContentSize.width))
                let gtdX = isRTL ? padX : (padX + width - gtdW)
                gtdPop.frame = CGRect(x: gtdX, y: y, width: gtdW, height: 22)
                container.addSubview(gtdPop)
                activeGtdButton = gtdPop

                let gtdLbl = FormStaticTextView(
                    text: localizer.string("ticket.change.goodTillDate"),
                    style: .body,
                    color: theme.text,
                    theme: theme
                )
                let glx = isRTL ? (gtdPop.frame.maxX + 6) : padX
                gtdLbl.frame = CGRect(x: glx, y: y, width: max(0, width - gtdW - 6), height: 22)
                container.addSubview(gtdLbl)
                y += 26
            }

            if !tifSec.note.isEmpty {
                y = addWrappedNote(
                    tifSec.note,
                    in: container,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
        }
        y = addGroupDivider(in: container, x: padX, y: y + 7, width: width)

        // 2. Trading hours
        let hoursSec = ticket.hours
        let hoursHeader = FormHoursHeaderView(
            titleText: hoursSec.title,
            tradeDateText: hoursSec.tradeDateText,
            theme: theme
        )
        hoursHeader.frame = CGRect(x: padX, y: y, width: width, height: 16)
        container.addSubview(hoursHeader)
        y += 19

        let showsMiniBars = (hoursSec.bar != nil)
        for row in hoursSec.rows {
            let rowView = FormHoursRadioRowView(
                row: row,
                showsMiniBar: showsMiniBars,
                theme: theme,
                onSelect: { [weak self] choice in
                    self?.onChooseHours?(choice)
                }
            )
            rowView.frame = CGRect(x: padX - 4, y: y, width: width + 8, height: 24)
            container.addSubview(rowView)
            y += 24

            if !row.isEnabled && !row.detail.isEmpty {
                let indent: CGFloat = 20
                y = addWrappedNote(
                    row.detail,
                    in: container,
                    x: isRTL ? padX : (padX + indent),
                    y: y,
                    width: max(60, width - indent),
                    style: .subheadline,
                    color: theme.muted
                )
                y += 3
            }
        }

        if let largeBar = hoursSec.bar {
            y += 6
            let barView = FormLargeCoverageBarView(bar: largeBar, theme: theme)
            barView.frame = CGRect(x: padX, y: y, width: width, height: OrderCoverageBarRenderer.largeBarTotalHeight)
            container.addSubview(barView)
            y += OrderCoverageBarRenderer.largeBarTotalHeight + 4
        } else {
            y += 3
        }

        if !hoursSec.status.isEmpty {
            y = addWrappedNote(
                hoursSec.status,
                in: container,
                x: padX,
                y: y,
                width: width,
                style: .callout,
                color: theme.text
            )
        }

        for notice in hoursSec.notices where !notice.text.isEmpty {
            y = addWrappedNote(
                notice.text,
                in: container,
                x: padX,
                y: y + 3,
                width: width,
                style: .subheadline,
                color: notice.isRefusal ? theme.danger : theme.muted
            )
        }
        y = addGroupDivider(in: container, x: padX, y: y + 8, width: width)

        // 3. More from IB
        let moreSec = ticket.more
        let disclosureRow = FormDisclosureHeaderView(
            title: moreSec.header,
            isOpen: moreSec.isOpen,
            theme: theme,
            onToggle: { [weak self] in
                self?.onToggleMoreFromIB?()
            }
        )
        disclosureRow.frame = CGRect(x: padX - 4, y: y, width: width + 8, height: 24)
        container.addSubview(disclosureRow)
        y += 26

        if !moreSec.isOpen {
            var misfits: [String] = []
            if moreSec.adaptiveIsOn, let ar = moreSec.adaptiveReason { misfits.append(ar) }
            if let cr = moreSec.conditionReason { misfits.append(cr) }
            if let ge = moreSec.goodAfter.error { misfits.append(ge) }
            if let de = moreSec.displaySize.error { misfits.append(de) }
            for adj in moreSec.adjustment {
                if let ae = adj.error { misfits.append(ae) }
            }
            for misfit in misfits {
                y = addWrappedNote(
                    misfit,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.danger
                )
            }
        } else {
            if ticket.isModifying {
                y = addWrappedNote(
                    localizer.string("ticket.more.lockedWhileWorking"),
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3a. IB Adaptive + Priority
            let adaptiveInvalid = moreSec.adaptiveIsOn && moreSec.adaptiveReason != nil
            let adaptiveEnabled = !ticket.isModifying && (moreSec.adaptiveIsOn || moreSec.adaptiveReason == nil)
            let adaptiveSw = KeelSwitch(
                isOn: moreSec.adaptiveIsOn,
                accessibilityLabel: localizer.string("ticket.ui.ibAdaptive"),
                isInvalidWhenOn: adaptiveInvalid,
                isEnabled: adaptiveEnabled,
                theme: theme,
                onToggle: { [weak self] next in
                    self?.onToggleAdaptive?(next)
                }
            )
            adaptiveSw.toolTip = moreSec.adaptiveReason
            let swW = KeelMetrics.switchSize.width
            let swX = isRTL ? padX : (padX + width - swW)
            adaptiveSw.frame = CGRect(x: swX, y: y + 4, width: swW, height: 20)
            container.addSubview(adaptiveSw)

            let adaptiveLbl = FormStaticTextView(
                text: localizer.string("ticket.ui.ibAdaptive"),
                style: .body,
                color: adaptiveEnabled ? theme.text : theme.muted.withAlphaComponent(0.55),
                theme: theme
            )
            let alx = isRTL ? (adaptiveSw.frame.maxX + 6) : padX
            adaptiveLbl.frame = CGRect(x: alx, y: y + 2, width: max(0, width - swW - 6), height: 24)
            container.addSubview(adaptiveLbl)
            y += 28

            if !moreSec.priorities.isEmpty {
                let prioSeg = KeelSegmentedControl(
                    segments: moreSec.priorities.map { opt in
                        KeelSegmentItem(id: opt.id, title: opt.title, isEnabled: opt.isEnabled)
                    },
                    selectedId: moreSec.priorities.first(where: \.isSelected)?.id,
                    size: .small,
                    accessibilityLabel: localizer.string("ticket.ui.priority"),
                    theme: theme,
                    onSelect: { [weak self] raw in
                        if let prio = AdaptivePriority(rawValue: raw) {
                            self?.onChooseAdaptivePriority?(prio)
                        }
                    }
                )
                let pw = min(176, max(132, prioSeg.intrinsicContentSize.width))
                let px = isRTL ? padX : (padX + width - pw)
                prioSeg.frame = CGRect(x: px, y: y, width: pw, height: 22)
                container.addSubview(prioSeg)

                let prioLbl = FormStaticTextView(
                    text: localizer.string("ticket.ui.priority"),
                    style: .subheadline,
                    color: theme.muted,
                    theme: theme
                )
                let plx = isRTL ? (prioSeg.frame.maxX + 6) : padX
                prioLbl.frame = CGRect(x: plx, y: y, width: max(0, width - pw - 6), height: 22)
                container.addSubview(prioLbl)
                y += 26
            }

            if let reason = moreSec.adaptiveReason, !reason.isEmpty {
                y = addWrappedNote(
                    reason,
                    in: container,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: adaptiveInvalid ? theme.danger : theme.muted
                )
            }

            // 3b. Condition
            y = addSubtleDivider(in: container, x: padX, y: y + 6, width: width)
            let canEditCondition = !ticket.isModifying
                && (moreSec.hasCondition || ticket.metrics.validation.inert.sendCondition == nil)
            let editDisabledReason: String? = ticket.isModifying
                ? localizer.string("ticket.more.lockedWhileWorking")
                : ticket.metrics.validation.inert.sendCondition.map { ticket.environment.phrases.text($0) }

            let editBtn = KeelButton(
                title: localizer.string("ticket.ui.edit"),
                role: .standard,
                size: .small,
                isEnabled: canEditCondition,
                disabledReason: editDisabledReason,
                theme: theme
            )
            editBtn.onAction = { [weak self, weak editBtn] in
                guard let self, let editBtn else { return }
                let anchor = editBtn.convert(editBtn.bounds, to: self)
                self.onOpenConditionPopover?(anchor)
            }
            let editW = max(54, editBtn.intrinsicContentSize.width)
            var trailingUsed = editW
            let editX = isRTL ? padX : (padX + width - editW)
            editBtn.frame = CGRect(x: editX, y: y, width: editW, height: 22)
            container.addSubview(editBtn)
            activeConditionEditButton = editBtn

            if moreSec.hasCondition && !ticket.isModifying {
                let remBtn = KeelButton(
                    title: localizer.string("ticket.ui.remove"),
                    role: .standard,
                    size: .small,
                    theme: theme,
                    onAction: { [weak self] in
                        self?.onRemoveCondition?()
                    }
                )
                let remW = max(58, remBtn.intrinsicContentSize.width)
                let remX = isRTL ? (editBtn.frame.maxX + 6) : (editBtn.frame.minX - 6 - remW)
                remBtn.frame = CGRect(x: remX, y: y, width: remW, height: 22)
                container.addSubview(remBtn)
                trailingUsed += 6 + remW
            }

            let condLbl = FormStaticTextView(
                text: localizer.string("ticket.ui.condition"),
                style: .body,
                color: theme.text,
                theme: theme
            )
            let clx = isRTL ? (padX + trailingUsed + 6) : padX
            condLbl.frame = CGRect(x: clx, y: y, width: max(0, width - trailingUsed - 6), height: 22)
            container.addSubview(condLbl)
            y += 26

            y = addWrappedNote(
                moreSec.conditionText,
                in: container,
                x: padX,
                y: y,
                width: width,
                style: moreSec.hasCondition ? .callout : .subheadline,
                emphasized: moreSec.hasCondition,
                color: moreSec.hasCondition ? theme.text : theme.muted
            )

            if !moreSec.conditionNote.isEmpty {
                y = addWrappedNote(
                    moreSec.conditionNote,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
            if let condErr = moreSec.conditionReason, !condErr.isEmpty {
                y = addWrappedNote(
                    condErr,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.danger
                )
            } else if !canEditCondition, let editWhy = editDisabledReason, !editWhy.isEmpty {
                y = addWrappedNote(
                    editWhy,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3c. Good after
            y = addSubtleDivider(in: container, x: padX, y: y + 6, width: width)
            y = addFieldRow(
                moreSec.goodAfter,
                labelOverride: nil,
                in: container,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )
            if let locked = moreSec.goodAfter.lockedReason, moreSec.goodAfter.text.isEmpty {
                y = addWrappedNote(
                    locked,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3d. Show only (Iceberg)
            y = addSubtleDivider(in: container, x: padX, y: y + 6, width: width)
            y = addFieldRow(
                moreSec.displaySize,
                labelOverride: nil,
                in: container,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )
            if let locked = moreSec.displaySize.lockedReason, moreSec.displaySize.text.isEmpty {
                y = addWrappedNote(
                    locked,
                    in: container,
                    x: padX,
                    y: y + 2,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3e. One-time adjustable stop
            y = addSubtleDivider(in: container, x: padX, y: y + 6, width: width)
            let firstAdj = moreSec.adjustment.first
            let adjLockedAndEmpty = (firstAdj?.lockedReason != nil)
                && moreSec.adjustment.allSatisfy { $0.text.isEmpty }
            if adjLockedAndEmpty, let adjWhy = firstAdj?.lockedReason {
                y = addWrappedNote(
                    adjWhy,
                    in: container,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            } else {
                for (aIdx, adjField) in moreSec.adjustment.enumerated() {
                    if aIdx > 0 { y += 5 }
                    y = addFieldRow(
                        adjField,
                        labelOverride: nil,
                        in: container,
                        x: padX,
                        y: y,
                        width: width,
                        localizer: localizer,
                        isRTL: isRTL
                    )
                }
                if !moreSec.adjustmentNote.isEmpty {
                    y = addWrappedNote(
                        moreSec.adjustmentNote,
                        in: container,
                        x: padX,
                        y: y + 3,
                        width: width,
                        style: .subheadline,
                        color: theme.muted
                    )
                }
            }

            // 3f. Trigger method note
            if let trig = moreSec.triggerText, !trig.isEmpty {
                y = addSubtleDivider(in: container, x: padX, y: y + 6, width: width)
                y = addWrappedNote(
                    trig,
                    in: container,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
        }

        // 4. Non-refusal warnings (e.g. W10 extended hours / large order / market notice)
        let nonRefusalNotices = ticket.footer.notices.filter { !$0.isRefusal }
        if !nonRefusalNotices.isEmpty {
            y += 8
            for warn in nonRefusalNotices {
                let pill = FormWarningBannerView(text: warn.text, theme: theme)
                let h = pill.measuredHeight(forWidth: width)
                pill.frame = CGRect(x: padX, y: y, width: width, height: h)
                container.addSubview(pill)
                y += h + 4
            }
        }

        // 5. Persistent Draft Undo Note Bar (e.g. "Cleared the NVDA ticket. [Undo]")
        let keptText = localizer.string("ticket.draft.kept")
        if let draftNote, draftNote.text != keptText {
            y += 8
            let tone: KeelNoteTone = (draftNote.kind == .warning) ? .warning : .neutral
            let noteModel = KeelNoteBarModel(
                text: draftNote.text,
                tone: tone,
                undoTitle: undoLabel,
                dismissAccessibilityLabel: localizer.string("phrase.dismiss"),
                showsDismissButton: true
            )
            let noteView = KeelNoteBarView(
                model: noteModel,
                theme: theme,
                onUndo: { [weak self] in self?.onUndoDraftNote?() },
                onDismiss: { [weak self] in self?.onDismissDraftNote?() }
            )
            noteView.frame = CGRect(x: padX, y: y, width: width, height: 28)
            container.addSubview(noteView)
            y += 30
        }

        return y + 12
    }

    // MARK: - Shared Form Row Builders

    private func addFieldRow(
        _ field: TicketFieldState,
        labelOverride: String?,
        suppressHelpLine: Bool = false,
        in container: NSView,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        localizer: Localizer,
        isRTL: Bool
    ) -> CGFloat {
        let displayLabel = labelOverride ?? field.label
        let isEnabled = (field.lockedReason == nil)
        let ctlW: CGFloat = 140
        let ctlX = isRTL ? x : (x + width - ctlW)

        let fieldCtl = OrderStepperFieldControl(
            fieldId: field.id,
            text: field.text,
            placeholder: field.placeholder,
            hasError: field.error != nil,
            isEnabled: isEnabled,
            accessibilityLabel: displayLabel,
            decreaseTooltip: localizer.format("ticket.ui.stepDown", displayLabel),
            increaseTooltip: localizer.format("ticket.ui.stepUp", displayLabel),
            disabledTooltip: field.lockedReason,
            theme: theme
        )
        fieldCtl.frame = CGRect(x: ctlX, y: y, width: ctlW, height: 24)
        fieldCtl.onFocus = { [weak self] fid in
            self?.onFocusField?(fid)
        }
        fieldCtl.onTextChanged = { [weak self] text, fid in
            self?.onTypeField?(text, fid)
        }
        fieldCtl.onCommit = { [weak self] fid in
            self?.onCommitField?(fid)
        }
        fieldCtl.onStep = { [weak self] fid, dir, isLarge in
            self?.onStepField?(fid, dir, isLarge)
        }
        container.addSubview(fieldCtl)
        fieldInputById[field.id] = fieldCtl

        let lbl = FormStaticTextView(
            text: displayLabel,
            style: .body,
            color: isEnabled ? theme.text : theme.muted.withAlphaComponent(0.55),
            theme: theme
        )
        lbl.toolTip = field.lockedReason
        let lx = isRTL ? (fieldCtl.frame.maxX + 6) : x
        lbl.frame = CGRect(x: lx, y: y, width: max(0, width - ctlW - 6), height: 24)
        container.addSubview(lbl)

        var nextY = y + 26
        if let err = field.error, !err.isEmpty {
            nextY = addWrappedNote(
                err,
                in: container,
                x: x,
                y: nextY,
                width: width,
                style: .subheadline,
                color: theme.danger
            )
        }
        if !suppressHelpLine && !field.help.isEmpty {
            nextY = addWrappedNote(
                field.help,
                in: container,
                x: x,
                y: nextY + 1,
                width: width,
                style: .subheadline,
                color: theme.muted
            )
        }
        return nextY
    }

    private func addQuickPicksRow(
        _ options: [TicketOption],
        for field: OrderTicketField,
        in container: NSView,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var cursorX = isRTL ? x : (x + width)
        let iter = isRTL ? options : Array(options.reversed())
        for opt in iter {
            let optId = opt.id
            let btn = KeelButton(
                title: opt.title,
                role: .standard,
                size: .small,
                isEnabled: opt.isEnabled,
                disabledReason: opt.disabledReason,
                theme: theme,
                onAction: { [weak self] in
                    self?.onPickQuickOption?(optId, field)
                }
            )
            let bw = max(44, btn.intrinsicContentSize.width)
            if isRTL {
                btn.frame = CGRect(x: cursorX, y: y, width: bw, height: 22)
                cursorX += bw + 4
            } else {
                cursorX -= bw
                btn.frame = CGRect(x: cursorX, y: y, width: bw, height: 22)
                cursorX -= 4
            }
            container.addSubview(btn)
        }
        return y + 24
    }

    private func addWrappedNote(
        _ text: String,
        in container: NSView,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        style: KeelTextStyle,
        emphasized: Bool = false,
        color: NSColor
    ) -> CGFloat {
        guard !text.isEmpty else { return y }
        let view = FormWrappedTextView(
            text: text,
            style: style,
            emphasized: emphasized,
            color: color,
            theme: theme
        )
        let h = view.measuredHeight(forWidth: width)
        view.frame = CGRect(x: x, y: y, width: width, height: h)
        container.addSubview(view)
        return y + h
    }

    private func addGroupDivider(in container: NSView, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let sep = FormHairlineView(theme: theme)
        sep.frame = CGRect(x: x, y: y, width: width, height: 1)
        container.addSubview(sep)
        return y + 9
    }

    private func addSubtleDivider(in container: NSView, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let sep = FormHairlineView(theme: theme)
        sep.frame = CGRect(x: x, y: y, width: width, height: 1)
        container.addSubview(sep)
        return y + 7
    }

    // MARK: - Layout & Column Divider

    override public func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let halfW = floor(w * 0.5)
        if theme.layoutDirection == .rightToLeft {
            col1ScrollView.frame = CGRect(x: w - halfW, y: 0, width: halfW, height: h)
            col2ScrollView.frame = CGRect(x: 0, y: 0, width: w - halfW, height: h)
        } else {
            col1ScrollView.frame = CGRect(x: 0, y: 0, width: halfW, height: h)
            col2ScrollView.frame = CGRect(x: halfW, y: 0, width: w - halfW, height: h)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let halfW = floor(bounds.width * 0.5)
        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: halfW + 0.5, y: 0))
        sep.line(to: CGPoint(x: halfW + 0.5, y: bounds.height))
        theme.separator.setStroke()
        sep.stroke()
    }
}

// MARK: - Internal Form Controls & Subviews

@MainActor
private final class OrderOverlayScrollView: NSScrollView {
    override func tile() {
        scrollerStyle = .overlay
        verticalScroller?.scrollerStyle = .overlay
        super.tile()
    }
}

@MainActor
private final class OrderFieldEmbeddedInput: NSTextField {
    var onFocusIn: (() -> Void)?
    var onVerticalStep: ((Int, Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusIn?() }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 126 {
            onVerticalStep?(1, event.modifierFlags.contains(.shift))
            return
        }
        if event.keyCode == 125 {
            onVerticalStep?(-1, event.modifierFlags.contains(.shift))
            return
        }
        super.keyDown(with: event)
    }
}

/// Right-aligned `96 pt` tabular text field + adjacent `20 × 24` `−` and `+` steppers bound directly to `OrderTicketField`.
@MainActor
private final class OrderStepperFieldControl: KeelFlippedView, NSTextFieldDelegate, KeelThemeable {
    let fieldId: OrderTicketField
    var hasError: Bool
    var isEnabled: Bool

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateInputStyle()
            needsDisplay = true
        }
    }

    var onFocus: ((OrderTicketField) -> Void)?
    var onTextChanged: ((String, OrderTicketField) -> Void)?
    var onCommit: ((OrderTicketField) -> Void)?
    var onStep: ((OrderTicketField, Int, Bool) -> Void)?

    private let input = OrderFieldEmbeddedInput()

    var text: String {
        input.stringValue
    }

    init(
        fieldId: OrderTicketField,
        text: String,
        placeholder: String,
        hasError: Bool,
        isEnabled: Bool,
        accessibilityLabel: String,
        decreaseTooltip: String,
        increaseTooltip: String,
        disabledTooltip: String?,
        theme: KeelTheme
    ) {
        self.fieldId = fieldId
        self.hasError = hasError
        self.isEnabled = isEnabled
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        toolTip = disabledTooltip

        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.usesSingleLineMode = true
        input.alignment = .right
        input.stringValue = text
        input.placeholderString = placeholder
        input.isEnabled = isEnabled
        input.isEditable = isEnabled
        input.delegate = self
        input.setAccessibilityLabel(accessibilityLabel)
        input.onFocusIn = { [weak self] in
            guard let self else { return }
            self.onFocus?(self.fieldId)
        }
        input.onVerticalStep = { [weak self] dir, isLarge in
            guard let self, self.isEnabled else { return }
            self.onStep?(self.fieldId, dir, isLarge)
        }
        addSubview(input)
        updateInputStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func updateInputStyle() {
        input.font = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: true)
        input.textColor = isEnabled ? theme.text : theme.muted
    }

    private var boxRect: CGRect {
        CGRect(x: 0, y: 0, width: max(48, bounds.width - 45), height: bounds.height)
    }

    private var minusRect: CGRect {
        CGRect(x: boxRect.maxX + 3, y: 0, width: 20, height: bounds.height)
    }

    private var plusRect: CGRect {
        CGRect(x: minusRect.maxX + 2, y: 0, width: 20, height: bounds.height)
    }

    override func layout() {
        super.layout()
        let box = boxRect
        input.frame = CGRect(x: box.minX + 6, y: 3, width: max(0, box.width - 12), height: max(14, box.height - 6))
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let isLarge = event.modifierFlags.contains(.shift)
        if minusRect.contains(pt) {
            onStep?(fieldId, -1, isLarge)
        } else if plusRect.contains(pt) {
            onStep?(fieldId, 1, isLarge)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(input.stringValue, fieldId)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        onCommit?(fieldId)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onCommit?(fieldId)
            return true
        }
        return false
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = boxRect
        KeelDrawing.fillRoundedRect(box, radius: 6, color: isEnabled ? theme.sunk : theme.controlSubtleFill)
        let border = hasError ? theme.danger : theme.line
        KeelDrawing.strokeRoundedRect(box, radius: 6, lineWidth: hasError ? 1.25 : 1.0, color: border)

        if let editor = input.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: 6, color: hasError ? theme.danger : theme.focusRing)
        }

        let btnFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold)
        let btnFg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.45)
        for (rect, glyph) in [(minusRect, KeelFormat.minusSign), (plusRect, KeelFormat.plusSign)] {
            KeelDrawing.fillRoundedRect(rect, radius: 5, color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
            KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 1.0, color: theme.line)
            KeelTypography.drawSingleLine(glyph, in: rect, font: btnFont, color: btnFg, alignment: .center)
        }
    }
}

@MainActor
private final class OrderTypePopUpTriggerView: KeelFlippedView, KeelThemeable {
    let title: String
    let isEnabled: Bool

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onOpenMenu: (() -> Void)?
    var onTypeSelect: ((String, TimeInterval) -> Void)?
    var onStepType: ((Int) -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        title: String,
        accessibilityLabel: String,
        isEnabled: Bool,
        disabledReason: String?,
        theme: KeelTheme
    ) {
        self.title = title
        self.isEnabled = isEnabled
        self.theme = theme
        super.init(frame: .zero)
        toolTip = disabledReason
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onOpenMenu?()
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 49, 36, 76: // Space or Return
            onOpenMenu?()
        case 125: // Down arrow
            onStepType?(1)
        case 126: // Up arrow
            onStepType?(-1)
        default:
            if let chars = event.charactersIgnoringModifiers,
               !chars.isEmpty,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                onTypeSelect?(chars, event.timestamp)
                return
            }
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onOpenMenu?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        KeelDrawing.fillRoundedRect(rect, radius: 6, color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
        if isHovered && isEnabled {
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 1.0, color: theme.line)
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: 6, color: theme.focusRing)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.50)
        let textX: CGFloat = isRTL ? 24 : 9
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: textX, y: 0, width: max(0, rect.width - 33), height: rect.height),
            font: KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false),
            color: fg,
            alignment: isRTL ? .right : .left
        )
        let chevX = isRTL ? 4 : (rect.width - 20)
        KeelDrawing.drawChevron(
            direction: .upDown,
            in: CGRect(x: chevX, y: rect.midY - 8, width: 16, height: 16),
            lineWidth: 1.3,
            color: isEnabled ? theme.muted : fg
        )
    }
}

@MainActor
private final class FormHoursRadioRowView: KeelFlippedView, KeelThemeable {
    let row: TicketHoursRow
    let showsMiniBar: Bool
    var theme: KeelTheme { didSet { needsDisplay = true } }
    let onSelect: (TradingHoursChoice) -> Void

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        row: TicketHoursRow,
        showsMiniBar: Bool,
        theme: KeelTheme,
        onSelect: @escaping (TradingHoursChoice) -> Void
    ) {
        self.row = row
        self.showsMiniBar = showsMiniBar
        self.theme = theme
        self.onSelect = onSelect
        super.init(frame: .zero)
        toolTip = row.help
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(row.title)
        setAccessibilityValue(row.isSelected ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        if row.isEnabled {
            isHovered = true
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        onSelect(row.id)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect(row.id)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        if isHovered && row.isEnabled {
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let radioSize: CGFloat = 14
        let radioX: CGFloat = isRTL ? (rect.width - 4 - radioSize) : 4
        let radioRect = CGRect(x: radioX, y: rect.midY - radioSize * 0.5, width: radioSize, height: radioSize)

        if row.isSelected {
            KeelDrawing.fillRoundedRect(radioRect, radius: radioSize * 0.5, color: theme.tint)
            let dot = radioRect.insetBy(dx: 4.2, dy: 4.2)
            KeelDrawing.fillRoundedRect(dot, radius: dot.width * 0.5, color: theme.onTint)
        } else {
            let alpha: CGFloat = row.isEnabled ? 1.0 : 0.42
            KeelDrawing.fillRoundedRect(radioRect, radius: radioSize * 0.5, color: theme.controlFill.withAlphaComponent(alpha))
            KeelDrawing.strokeRoundedRect(
                radioRect,
                radius: radioSize * 0.5,
                lineWidth: 1.0,
                color: theme.muted.withAlphaComponent(0.55 * alpha)
            )
        }

        var trailingReserved: CGFloat = 4
        if showsMiniBar {
            let miniW: CGFloat = 96
            let miniX: CGFloat = isRTL ? 4 : (rect.width - 4 - miniW)
            let miniRect = CGRect(x: miniX, y: rect.midY - 3, width: miniW, height: 6)
            OrderCoverageBarRenderer.drawMini(row.bar, in: miniRect, isDimmed: !row.isEnabled, theme: theme)
            trailingReserved = miniW + 12
        } else if !row.detail.isEmpty && row.isEnabled {
            let spanFont = KeelTypography.systemFont(ofSize: 11.5, weight: .regular, tabularDigits: true)
            let spanW = KeelTypography.measureSingleLine(row.detail, font: spanFont).width + 2
            let spanX: CGFloat = isRTL ? 4 : (rect.width - 4 - spanW)
            KeelTypography.drawSingleLine(
                row.detail,
                in: CGRect(x: spanX, y: 0, width: spanW, height: rect.height),
                font: spanFont,
                color: theme.muted,
                alignment: isRTL ? .left : .right
            )
            trailingReserved = spanW + 10
        }

        let nameColor = row.isEnabled ? theme.text : theme.faint
        let nameFont = KeelTypography.systemFont(
            ofSize: 13,
            weight: row.isSelected ? .semibold : .regular,
            tabularDigits: false
        )
        let nameX: CGFloat = isRTL ? trailingReserved : (radioRect.maxX + 8)
        let nameW = max(0, rect.width - trailingReserved - (radioSize + 12))
        KeelTypography.drawSingleLine(
            row.title,
            in: CGRect(x: nameX, y: 0, width: nameW, height: rect.height),
            font: nameFont,
            color: nameColor,
            alignment: isRTL ? .right : .left
        )
    }
}

@MainActor
private final class FormLargeCoverageBarView: KeelFlippedView, KeelThemeable {
    let bar: TicketCoverageBar
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(bar: TicketCoverageBar, theme: KeelTheme) {
        self.bar = bar
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        OrderCoverageBarRenderer.drawLarge(bar, in: bounds, theme: theme)
    }
}

@MainActor
private final class FormHoursHeaderView: KeelFlippedView, KeelThemeable {
    let titleText: String
    let tradeDateText: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(titleText: String, tradeDateText: String, theme: KeelTheme) {
        self.titleText = titleText
        self.tradeDateText = tradeDateText
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        KeelTypography.drawSingleLine(
            titleText,
            in: bounds,
            font: KeelTypography.font(.subheadline),
            color: theme.muted,
            alignment: isRTL ? .right : .left
        )
        KeelTypography.drawSingleLine(
            tradeDateText,
            in: bounds,
            font: KeelTypography.font(.footnote),
            color: theme.faint,
            alignment: isRTL ? .left : .right
        )
    }
}

@MainActor
private final class FormDisclosureHeaderView: KeelFlippedView, KeelThemeable {
    let title: String
    let isOpen: Bool
    var theme: KeelTheme { didSet { needsDisplay = true } }
    let onToggle: () -> Void

    init(title: String, isOpen: Bool, theme: KeelTheme, onToggle: @escaping () -> Void) {
        self.title = title
        self.isOpen = isOpen
        self.theme = theme
        self.onToggle = onToggle
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.disclosureTriangle)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        onToggle()
    }

    override func accessibilityPerformPress() -> Bool {
        onToggle()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let chevDir: KeelDrawing.ChevronDirection = isOpen ? .down : (isRTL ? .left : .right)
        let chevX: CGFloat = isRTL ? (bounds.width - 16) : 4
        KeelDrawing.drawChevron(
            direction: chevDir,
            in: CGRect(x: chevX, y: bounds.midY - 6, width: 12, height: 12),
            lineWidth: 1.4,
            color: theme.muted
        )
        let textX: CGFloat = isRTL ? 4 : 20
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: textX, y: 0, width: max(0, bounds.width - 24), height: bounds.height),
            font: KeelTypography.font(.body),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )
    }
}

@MainActor
private final class FormInlineRowLabelView: KeelFlippedView, KeelThemeable {
    let leadingText: String
    let trailingAccentText: String
    let trailingAccentColor: NSColor
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(leadingText: String, trailingAccentText: String, trailingAccentColor: NSColor, theme: KeelTheme) {
        self.leadingText = leadingText
        self.trailingAccentText = trailingAccentText
        self.trailingAccentColor = trailingAccentColor
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        KeelTypography.drawSingleLine(
            leadingText,
            in: bounds,
            font: KeelTypography.font(.body, emphasized: false, tabularDigits: false),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )
        if !trailingAccentText.isEmpty {
            KeelTypography.drawSingleLine(
                trailingAccentText,
                in: bounds,
                font: KeelTypography.font(.body, emphasized: true, tabularDigits: false),
                color: trailingAccentColor,
                alignment: isRTL ? .left : .right
            )
        }
    }
}

@MainActor
private final class FormStaticTextView: KeelFlippedView, KeelThemeable {
    let text: String
    let style: KeelTextStyle
    let color: NSColor
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, style: KeelTextStyle, color: NSColor, theme: KeelTheme) {
        self.text = text
        self.style = style
        self.color = color
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawSingleLine(
            text,
            in: bounds,
            font: KeelTypography.font(style),
            color: color,
            alignment: align
        )
    }
}

@MainActor
private final class FormWrappedTextView: KeelFlippedView, KeelThemeable {
    let text: String
    let style: KeelTextStyle
    let emphasized: Bool
    let color: NSColor
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, style: KeelTextStyle, emphasized: Bool = false, color: NSColor, theme: KeelTheme) {
        self.text = text
        self.style = style
        self.emphasized = emphasized
        self.color = color
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(
            style: style,
            color: color,
            emphasized: emphasized,
            lineBreakMode: .byWordWrapping
        )
        let box = (text as NSString).boundingRect(
            with: CGSize(width: max(40, width), height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(style.lineHeight, ceil(box.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawWrapped(
            text,
            in: bounds,
            style: style,
            color: color,
            emphasized: emphasized,
            alignment: align
        )
    }
}

@MainActor
private final class FormReadOnlyPillView: KeelFlippedView, KeelThemeable {
    let text: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, theme: KeelTheme) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawSingleLine(
            text,
            in: bounds.insetBy(dx: 8, dy: 0),
            font: KeelTypography.font(.callout),
            color: theme.text,
            alignment: align
        )
    }
}

@MainActor
private final class FormWarningBannerView: KeelFlippedView, KeelThemeable {
    let text: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, theme: KeelTheme) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(
            style: .subheadline,
            color: theme.warning,
            lineBreakMode: .byWordWrapping
        )
        let box = (text as NSString).boundingRect(
            with: CGSize(width: max(40, width - 16), height: 240),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(22, ceil(box.height) + 8)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.warningSoft)
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawWrapped(
            text,
            in: bounds.insetBy(dx: 8, dy: 4),
            style: .subheadline,
            color: theme.warning,
            alignment: align
        )
    }
}

@MainActor
private final class FormHairlineView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.separator.setFill()
        bounds.fill()
    }
}
