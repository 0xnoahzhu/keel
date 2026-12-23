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

            NSGraphicsContext.saveGraphicsState()
            if seg.kind == .weekend { clipToCut(of: segRect) }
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
            NSGraphicsContext.restoreGraphicsState()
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

        let tickFont = KeelTypography.systemFont(ofSize: 9.5, weight: .regular, tabularDigits: true)
        for tick in placedTicks(bar.ticks, over: bar.segments.map(\.kind), width: barRect.width, font: tickFont) {
            KeelTypography.drawSingleLine(
                tick.label,
                in: CGRect(x: barRect.minX + tick.x, y: barRect.maxY + 3, width: tick.width, height: 12),
                font: tickFont,
                color: theme.faint,
                alignment: .center
            )
        }
    }

    /// The label of a tick where it is drawn, measured from the left end of the bar.
    struct PlacedTick: Equatable {
        let label: String
        let x: CGFloat
        let width: CGFloat
    }

    /// The labels that fit under a bar of `width`, from left to right. Of two that would touch one gives way: the two ends of the
    /// bar stay, then the regular session, then the evening after it.
    static func placedTicks(_ ticks: [CoverageTick], over sessions: [SessionKind], width: CGFloat, font: NSFont) -> [PlacedTick] {
        let gap: CGFloat = 4
        let last = ticks.count - 1
        func rank(_ index: Int) -> Int {
            if index == 0 || index == last { return 0 }
            guard index < sessions.count else { return 3 }
            if sessions[index] == .regular || sessions[index - 1] == .regular { return 1 }
            return sessions[index] == .weekend ? 2 : 3
        }
        var placed: [PlacedTick] = []
        for index in ticks.indices.sorted(by: { (rank($0), $0) < (rank($1), $1) }) {
            let tick = ticks[index]
            let labelWidth = ceil(KeelTypography.measureSingleLine(tick.label, font: font).width)
            let end = max(0, width - labelWidth)
            let x = index == 0 ? 0 : index == last ? end : min(end, max(0, CGFloat(tick.position) * width - labelWidth / 2))
            if placed.allSatisfy({ x >= $0.x + $0.width + gap || x + labelWidth + gap <= $0.x }) {
                placed.append(PlacedTick(label: tick.label, x: x, width: labelWidth))
            }
        }
        return placed.sorted { $0.x < $1.x }
    }

    /// The weekend is 49 hours drawn as seven: two slanted lines through its middle show the cut (`hours.css` `.hr-sg.wk`).
    static func clipToCut(of rect: CGRect) {
        let slant = rect.height * 0.4
        let path = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
        path.windingRule = .evenOdd
        for middle in [rect.midX - 2.7, rect.midX + 2.7] {
            path.move(to: CGPoint(x: middle - 1.1 + slant / 2, y: rect.minY - 1))
            path.line(to: CGPoint(x: middle + 1.1 + slant / 2, y: rect.minY - 1))
            path.line(to: CGPoint(x: middle + 1.1 - slant / 2, y: rect.maxY + 1))
            path.line(to: CGPoint(x: middle - 1.1 - slant / 2, y: rect.maxY + 1))
            path.close()
        }
        path.addClip()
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
    /// `byKey` is false for a click: the menu then marks nothing until the pointer or a key does.
    public var onOpenTypeMenu: ((_ anchorInForm: CGRect, _ byKey: Bool) -> Void)?
    public var onTypeSelectOrderType: ((_ characters: String, _ timestamp: TimeInterval) -> Void)?
    /// Whether a space goes on with the name that is being typed on the closed pop-up button.
    var isTypingOrderType: ((_ timestamp: TimeInterval) -> Bool)?
    public var onFocusField: ((OrderTicketField?) -> Void)?
    public var onTypeField: ((String, OrderTicketField) -> Void)?
    public var onCommitField: ((OrderTicketField) -> Void)?
    public var onReturnInField: ((OrderTicketField) -> Void)?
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

    private let col1ScrollView = FormScrollView()
    private let col2ScrollView = FormScrollView()
    private let col1DocumentView = KeelFlippedView()
    private let col2DocumentView = KeelFlippedView()

    private lazy var col1Rows = KeptViews(in: col1DocumentView)
    private lazy var col2Rows = KeptViews(in: col2DocumentView)
    /// Fills the columns with what `configure` showed last, for another width.
    private var fill: ((OrderFormView) -> Void)?
    private var filledWidths: [CGFloat] = []
    /// What the scroll bars leave of the two columns.
    private var freeWidths: [CGFloat] { [col1ScrollView.contentSize.width, col2ScrollView.contentSize.width] }

    private var activeOrderTypeButton: OrderTypePopUpTriggerView?
    private var activeGtdButton: KeelPopUpButton?
    private var activeConditionEditButton: KeelButton?
    private var fieldInputById: [OrderTicketField: OrderStepperFieldControl] = [:]
    /// The field that was typed in or stepped last.
    private var fieldInUse: OrderTicketField?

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

    /// Gives the keyboard to the pop-up button of the order type; false when it cannot be changed.
    func focusOrderType() -> Bool {
        guard let button = activeOrderTypeButton, let window = button.window, button.acceptsFirstResponder else { return false }
        return KeelKeyboard.of(window).give(to: button)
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
        fill = { form in
            form.fillColumns(ticket: ticket, draftNote: draftNote, undoLabel: undoLabel, localizer: localizer)
        }
        refill()
    }

    /// The rows stay as long as the ticket has them. A quote or a click changes their texts, states and places only.
    ///
    /// The field in use stays where it is on the screen when a text comes or goes above it: the next click meets it again.
    private func refill() {
        let field = fieldInUse.flatMap { fieldInputById[$0] }.flatMap { $0.visibleRect.isEmpty ? nil : $0 }
        let place = field?.frame.minY
        filledWidths = freeWidths
        fill?(self)
        guard let field, let place, let scroll = field.enclosingScrollView, field.frame.minY != place else { return }
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: field.frame.minY - place)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func fillColumns(
        ticket: OrderTicketViewModel,
        draftNote: InlineNote?,
        undoLabel: String?,
        localizer: Localizer
    ) {
        fieldInputById.removeAll()
        activeOrderTypeButton = nil
        activeGtdButton = nil
        activeConditionEditButton = nil

        let widths = filledWidths.map { $0 > 20 ? $0 : 300 }
        let padX: CGFloat = 14
        let isRTL = (theme.layoutDirection == .rightToLeft)

        let col1Height = col1Rows.refill {
            populateColumn1(
                in: col1Rows,
                ticket: ticket,
                localizer: localizer,
                padX: padX,
                width: max(180, widths[0] - padX * 2),
                isRTL: isRTL
            )
        }
        let col2Height = col2Rows.refill {
            populateColumn2(
                in: col2Rows,
                ticket: ticket,
                draftNote: draftNote,
                undoLabel: undoLabel,
                localizer: localizer,
                padX: padX,
                width: max(180, widths[1] - padX * 2),
                isRTL: isRTL
            )
        }

        let minH = max(100, bounds.height)
        col1DocumentView.frame = CGRect(x: 0, y: 0, width: widths[0], height: max(minH, col1Height))
        col2DocumentView.frame = CGRect(x: 0, y: 0, width: widths[1], height: max(minH, col2Height))
        needsLayout = true
        needsDisplay = true
    }

    // MARK: - Column 1 (`Side`, `Size`, `Order type`, `Prices`, `Stop and target`)

    private func populateColumn1(
        in rows: KeptViews,
        ticket: OrderTicketViewModel,
        localizer: Localizer,
        padX: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var y = Self.groupPadding
        let isLocked = ticket.isModifying

        // 1. Side
        let sideSec = ticket.side
        let sideSeg = rows.segmented(
            "side",
            segments: sideSec.options.map { opt in
                KeelSegmentItem(
                    id: opt.id,
                    title: opt.title,
                    toolTip: isLocked ? nil : localizer.string(opt.id == OrderSide.buy.rawValue ? "ticket.tip.sideBuy" : "ticket.tip.sideSell"),
                    isEnabled: opt.isEnabled,
                    disabledReason: opt.disabledReason
                )
            },
            selectedId: sideSec.options.first(where: \.isSelected)?.id,
            size: .small,
            isEnabled: !isLocked,
            accessibilityLabel: localizer.string("ticket.ui.side"),
            theme: theme,
            onSelect: { [weak self] raw in
                if let side = OrderSide(rawValue: raw) {
                    self?.onChooseSide?(side)
                }
            }
        )
        let controlH = sideSeg.intrinsicContentSize.height
        let sideSegW = sideSeg.intrinsicContentSize.width
        let sideSegX = isRTL ? padX : (padX + width - sideSegW)
        sideSeg.frame = CGRect(x: sideSegX, y: Self.top(of: controlH, inRowAt: y), width: sideSegW, height: controlH)

        let activeSideTitle = sideSec.options.first(where: \.isSelected)?.title ?? ""
        let sideWordColor = (ticket.draft.side == .buy) ? theme.rise : theme.fall
        let sideRowLabel = rows.inlineLabel(
            leadingText: localizer.string("ticket.ui.side"),
            trailingAccentText: activeSideTitle,
            trailingAccentColor: sideWordColor,
            theme: theme
        )
        let sideLabelX = isRTL ? (sideSeg.frame.maxX + 6) : padX
        let sideLabelW = max(0, width - sideSegW - 6)
        sideRowLabel.frame = CGRect(x: sideLabelX, y: y, width: sideLabelW, height: Self.rowHeight)
        y += Self.rowHeight + Self.gap

        y = addWrappedNote(
            sideSec.positionLine,
            in: rows,
            x: padX,
            y: y,
            width: width,
            style: .subheadline,
            color: theme.muted
        )
        y = addGroupDivider(in: rows, x: padX, y: y, width: width)

        // 2. Size
        let sizeSec = ticket.size
        if !sizeSec.modes.isEmpty {
            let modeSeg = rows.segmented(
                "sizeMode",
                segments: sizeSec.modes.map { opt in
                    KeelSegmentItem(
                        id: opt.id,
                        title: opt.title,
                        toolTip: localizer.string("ticket.tip.sizeMode.\(opt.id)"),
                        isEnabled: opt.isEnabled,
                        disabledReason: opt.disabledReason
                    )
                },
                selectedId: sizeSec.modes.first(where: \.isSelected)?.id,
                size: .small,
                isEnabled: !isLocked,
                fitsTitles: true,
                accessibilityLabel: localizer.string("ticket.ui.sizeIn"),
                theme: theme,
                onSelect: { [weak self] raw in
                    if let mode = OrderSizeMode(rawValue: raw) {
                        self?.onChooseSizeMode?(mode)
                    }
                }
            )
            let modeW = modeSeg.intrinsicContentSize.width
            let modeX = isRTL ? padX : (padX + width - modeW)
            modeSeg.frame = CGRect(x: modeX, y: Self.top(of: controlH, inRowAt: y), width: modeW, height: controlH)

            let sizeInLabel = rows.staticText(
                text: localizer.string("ticket.ui.sizeIn"),
                style: .body,
                color: theme.text,
                theme: theme
            )
            let lblX = isRTL ? (modeSeg.frame.maxX + 6) : padX
            sizeInLabel.frame = CGRect(x: lblX, y: y, width: max(0, width - modeW - 6), height: Self.rowHeight)
            y += Self.rowHeight + Self.gap
        }

        y = addFieldRow(
            sizeSec.field,
            labelOverride: nil,
            stepTips: Self.stepTips(for: .size, ticket: ticket, localizer: localizer),
            in: rows,
            x: padX,
            y: y,
            width: width,
            localizer: localizer,
            isRTL: isRTL
        )

        if let line = sizeSec.line, !line.text.isEmpty {
            y = addWrappedNote(
                line.text,
                in: rows,
                x: padX,
                y: y,
                width: width,
                style: .subheadline,
                color: line.isRefusal ? theme.danger : theme.muted
            )
        }

        if let addStopTitle = sizeSec.addStopTitle, !addStopTitle.isEmpty {
            let btn = rows.button(
                "size.addStop",
                title: addStopTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onAddStop?() }
            )
            btn.isPressedByReturn = false
            let bs = btn.intrinsicContentSize
            let bx = isRTL ? (padX + width - bs.width) : padX
            btn.frame = CGRect(x: bx, y: Self.top(of: bs.height, inRowAt: y), width: bs.width, height: bs.height)
            y += Self.rowHeight + Self.gap
        }

        if !sizeSec.field.quickPicks.isEmpty {
            y = addQuickPicksRow(
                sizeSec.field.quickPicks,
                for: .size,
                ticket: ticket,
                localizer: localizer,
                in: rows,
                x: padX,
                y: y,
                width: width,
                isRTL: isRTL
            )
        }
        y = addGroupDivider(in: rows, x: padX, y: y, width: width)

        // 3. Order type
        let typeSec = ticket.type
        let labelW = KeelTypography.measureSingleLine(localizer.string("ticket.ui.orderType"), font: KeelTypography.font(.body)).width.rounded(.up)
        // Neither the label nor the name of the type is cut. In the narrowest column the longest names stand under the label.
        let room = width - labelW - 6
        let isStacked = OrderTypePopUpTriggerView.width(for: typeSec.title, ofSize: OrderTypePopUpTriggerView.smallestSize) > room
        let popW = isStacked ? min(OrderTypePopUpTriggerView.usualWidth, width) : max(min(OrderTypePopUpTriggerView.usualWidth, room), min(OrderTypePopUpTriggerView.width(for: typeSec.title), room))
        let popX = isRTL ? padX : (padX + width - popW)
        let popBtn = rows.view("type") { OrderTypePopUpTriggerView(theme: theme) }
        popBtn.show(
            title: typeSec.title,
            accessibilityLabel: "\(localizer.string("ticket.ui.orderType")): \(typeSec.title)",
            isEnabled: !ticket.isModifying,
            help: localizer.string(ticket.isModifying ? "ticket.fact.workingKeepsType" : "ticket.tip.orderType")
        )
        let labelY = y
        if isStacked { y += Self.rowHeight }
        popBtn.frame = CGRect(x: popX, y: Self.top(of: controlH, inRowAt: y), width: popW, height: controlH)
        popBtn.onOpenMenu = { [weak self, weak popBtn] byKey in
            guard let self, let popBtn else { return }
            let anchor = popBtn.convert(popBtn.bounds, to: self)
            self.onOpenTypeMenu?(anchor, byKey)
        }
        popBtn.onTypeSelect = { [weak self] chars, ts in
            self?.onTypeSelectOrderType?(chars, ts)
        }
        popBtn.isTypingName = { [weak self] ts in self?.isTypingOrderType?(ts) ?? false }
        activeOrderTypeButton = popBtn

        let typeLabel = rows.staticText(
            text: localizer.string("ticket.ui.orderType"),
            style: .body,
            color: theme.text,
            theme: theme
        )
        let typeLblW = isStacked ? width : max(0, width - popW - 6)
        typeLabel.frame = CGRect(x: isRTL ? padX + width - typeLblW : padX, y: labelY, width: typeLblW, height: Self.rowHeight)
        y += Self.rowHeight + Self.gap

        for note in typeSec.notes where !note.isEmpty {
            y = addWrappedNote(
                note,
                in: rows,
                x: padX,
                y: y,
                width: width,
                style: .subheadline,
                color: theme.muted
            )
        }

        if let msg = typeSec.message, !msg.text.isEmpty {
            y = addWrappedNote(
                msg.text,
                in: rows,
                x: padX,
                y: y,
                width: width,
                style: .subheadline,
                color: msg.isRefusal ? theme.danger : theme.muted
            )
        }
        y = addGroupDivider(in: rows, x: padX, y: y, width: width)

        // 4. Prices
        let priceSec = ticket.prices
        for field in priceSec.fields {
            if !field.units.isEmpty {
                let unitTitleKey = (field.id == .trailing) ? "ticket.ui.trailBy" : "ticket.ui.offsetIn"
                let unitSeg = rows.segmented(
                    "units.\(field.id.rawValue)",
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
                let uw = unitSeg.intrinsicContentSize.width
                let ux = isRTL ? padX : (padX + width - uw)
                unitSeg.frame = CGRect(x: ux, y: Self.top(of: controlH, inRowAt: y), width: uw, height: controlH)

                let unitLbl = rows.staticText(
                    text: localizer.string(unitTitleKey),
                    style: .body,
                    color: theme.text,
                    theme: theme
                )
                let ulx = isRTL ? (unitSeg.frame.maxX + 6) : padX
                unitLbl.frame = CGRect(x: ulx, y: y, width: max(0, width - uw - 6), height: Self.rowHeight)
                y += Self.rowHeight + Self.gap
            }

            let primaryOverride: String?
            switch field.id {
            case .limitPrice: primaryOverride = localizer.string("ticket.change.limitPrice")
            case .stopPrice: primaryOverride = localizer.string("ticket.change.stopPrice")
            case .triggerPrice: primaryOverride = localizer.string("ticket.change.triggerPrice")
            default: primaryOverride = nil
            }

            y = addFieldRow(
                field,
                labelOverride: primaryOverride,
                suppressHelpLine: true,
                stepTips: Self.stepTips(for: field.id, ticket: ticket, localizer: localizer),
                in: rows,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )
            if !field.quickPicks.isEmpty {
                y = addQuickPicksRow(
                    field.quickPicks,
                    for: field.id,
                    ticket: ticket,
                    localizer: localizer,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    isRTL: isRTL
                )
            }
            y = addWrappedNote(field.help, in: rows, x: padX, y: y, width: width, style: .subheadline, color: theme.muted)
        }

        y = addWrappedNote(priceSec.summary, in: rows, x: padX, y: y, width: width, style: .subheadline, color: theme.muted)
        y = addWrappedNote(
            priceSec.priceStepText,
            in: rows,
            x: padX,
            y: y,
            width: width,
            style: .subheadline,
            color: theme.muted,
            toolTip: localizer.string("ticket.tip.priceStep")
        )

        // 5. Stop and target (shown on fresh stock/ETF orders per `ticket.html` `ticket.fresh` & `ticket-option-dark.png`)
        if !ticket.isModifying && !ticket.isOption {
            y = addGroupDivider(in: rows, x: padX, y: y, width: width)
            let brk = ticket.bracket
            let isSwitchEnabled = (brk.disabledReason == nil)
            let sw = rows.switchControl(
                "bracket",
                isOn: brk.isOn,
                accessibilityLabel: brk.title,
                isEnabled: isSwitchEnabled,
                theme: theme,
                onToggle: { [weak self] next in
                    self?.onToggleBracket?(next)
                }
            )
            let brkTip = brk.disabledReason ?? localizer.string(brk.isOn ? "ticket.tip.bracketOff" : "ticket.tip.bracketOn")
            sw.set(\.toolTip, brkTip)
            let swW = KeelMetrics.switchSize.width
            let swX = isRTL ? padX : (padX + width - swW)
            sw.frame = CGRect(x: swX, y: y + 2, width: swW, height: 20)

            let brkLbl = rows.staticText(
                text: brk.title,
                style: .body,
                color: isSwitchEnabled ? theme.text : theme.text.withAlphaComponent(Self.dimmed),
                theme: theme,
                toolTip: brkTip
            )
            let blx = isRTL ? (sw.frame.maxX + 6) : padX
            brkLbl.frame = CGRect(x: blx, y: y, width: max(0, width - swW - 6), height: Self.rowHeight)
            y += Self.rowHeight + Self.gap

            if let why = brk.disabledReason, !why.isEmpty {
                y = addWrappedNote(
                    why,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            if brk.isOn {
                for bf in brk.fields {
                    y = addFieldRow(
                        bf,
                        labelOverride: nil,
                        stepTips: Self.stepTips(for: bf.id, ticket: ticket, localizer: localizer),
                        in: rows,
                        x: padX,
                        y: y,
                        width: width,
                        localizer: localizer,
                        isRTL: isRTL
                    )
                }
                if !brk.outcomeText.isEmpty {
                    y = addWrappedNote(
                        brk.outcomeText,
                        in: rows,
                        x: padX,
                        y: y,
                        width: width,
                        style: .body,
                        color: theme.text
                    )
                }
                if !brk.linkText.isEmpty {
                    y = addWrappedNote(
                        brk.linkText,
                        in: rows,
                        x: padX,
                        y: y,
                        width: width,
                        style: .subheadline,
                        color: theme.muted
                    )
                }
            }
        }

        return y - Self.gap + Self.groupPadding + 10
    }

    // MARK: - Column 2 (`Time in force`, `Trading hours`, `More from IB`, Warnings, Note Bar)

    private func populateColumn2(
        in rows: KeptViews,
        ticket: OrderTicketViewModel,
        draftNote: InlineNote?,
        undoLabel: String?,
        localizer: Localizer,
        padX: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var y = Self.groupPadding
        let controlH = KeelControlSize.small.height

        // 1. Time in force
        let tifSec = ticket.timeInForce
        let tifTitle = rows.staticText(
            text: localizer.string("ticket.change.tif"),
            style: .body,
            color: theme.text,
            theme: theme
        )
        tifTitle.frame = CGRect(x: padX, y: y, width: width, height: Self.rowHeight)
        y += Self.rowHeight + Self.gap

        if ticket.draft.tif == .opg {
            let roPill = rows.pill(text: tifSec.note, theme: theme)
            roPill.frame = CGRect(x: padX, y: y, width: width, height: 22)
            y += 22 + Self.gap
        } else {
            let tifSeg = rows.segmented(
                "tif",
                segments: tifSec.options.map { opt in
                    KeelSegmentItem(
                        id: opt.id,
                        title: opt.title,
                        toolTip: localizer.string("ticket.tif.note.\(opt.id)"),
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
            tifSeg.frame = CGRect(x: padX, y: y, width: width, height: controlH)
            y += controlH + Self.gap

            if ticket.draft.tif == .gtd && !tifSec.dates.isEmpty {
                let phrases = ticket.environment.phrases
                let gtdChoices = tifSec.dates.map { d in
                    KeelMenuChoiceOption(id: d.id, title: phrases.shortDay(d.date), isEnabled: true)
                }
                let selectedGtdId = tifSec.dates.first(where: \.isSelected)?.id ?? tifSec.dates.first?.id
                let gtdPop = rows.view("goodTillDate") {
                    KeelPopUpButton(
                        options: gtdChoices,
                        selectedId: selectedGtdId,
                        size: .small,
                        accessibilityLabel: localizer.string("ticket.change.goodTillDate"),
                        theme: theme
                    )
                }
                gtdPop.set(\.options, gtdChoices)
                gtdPop.set(\.selectedId, selectedGtdId)
                gtdPop.set(\.toolTip, localizer.string("ticket.tip.goodTillDate"))
                gtdPop.onOpenCustomMenu = { [weak self, weak gtdPop] _ in
                    guard let self, let gtdPop else { return }
                    let anchor = gtdPop.convert(gtdPop.bounds, to: self)
                    self.onOpenGoodTillDatePopover?(anchor)
                }
                let gtdW = gtdPop.intrinsicContentSize.width
                let gtdX = isRTL ? padX : (padX + width - gtdW)
                gtdPop.frame = CGRect(x: gtdX, y: Self.top(of: controlH, inRowAt: y), width: gtdW, height: controlH)
                activeGtdButton = gtdPop

                let gtdLbl = rows.staticText(
                    text: localizer.string("ticket.change.goodTillDate"),
                    style: .body,
                    color: theme.text,
                    theme: theme
                )
                let glx = isRTL ? (gtdPop.frame.maxX + 6) : padX
                gtdLbl.frame = CGRect(x: glx, y: y, width: max(0, width - gtdW - 6), height: Self.rowHeight)
                y += Self.rowHeight + Self.gap
            }

            if !tifSec.note.isEmpty {
                y = addWrappedNote(
                    tifSec.note,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
        }
        y = addGroupDivider(in: rows, x: padX, y: y, width: width)

        // 2. Trading hours
        let hoursSec = ticket.hours
        let hoursHeader = rows.hoursHeader(
            titleText: hoursSec.title,
            tradeDateText: hoursSec.tradeDateText,
            theme: theme
        )
        hoursHeader.frame = CGRect(x: padX, y: y, width: width, height: 14)
        y += 17

        let showsMiniBars = (hoursSec.bar != nil)
        for row in hoursSec.rows {
            let rowView = rows.view("hours.\(row.id.rawValue)") {
                FormHoursRadioRowView(
                    row: row,
                    showsMiniBar: showsMiniBars,
                    theme: theme,
                    onSelect: { [weak self] choice in
                        self?.onChooseHours?(choice)
                    }
                )
            }
            rowView.set(\.row, row)
            rowView.set(\.showsMiniBar, showsMiniBars)
            rowView.set(\.isLocked, ticket.isModifying)
            rowView.frame = CGRect(x: padX - 6, y: y, width: width + 12, height: Self.rowHeight)
            y += Self.rowHeight

            if !row.isEnabled && !row.detail.isEmpty {
                let indent: CGFloat = 24
                y = addWrappedNote(
                    row.detail,
                    in: rows,
                    x: isRTL ? padX : (padX + indent),
                    y: y - 1,
                    width: max(60, width - indent),
                    style: .subheadline,
                    color: theme.muted
                )
                y += 5 - Self.gap
            }
        }

        if let largeBar = hoursSec.bar {
            y += 7
            let barView = rows.coverageBar(bar: largeBar, theme: theme)
            barView.frame = CGRect(x: padX, y: y, width: width, height: OrderCoverageBarRenderer.largeBarTotalHeight)
            y += OrderCoverageBarRenderer.largeBarTotalHeight
        }
        y += 5

        if !hoursSec.status.isEmpty {
            y = addWrappedNote(
                hoursSec.status,
                in: rows,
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
                in: rows,
                x: padX,
                y: y,
                width: width,
                style: .subheadline,
                color: notice.isRefusal ? theme.danger : theme.muted
            )
        }
        y = addGroupDivider(in: rows, x: padX, y: y, width: width, padding: 10)

        // 3. More from IB
        let moreSec = ticket.more
        let disclosureRow = rows.view("more") {
            FormDisclosureHeaderView(
                title: moreSec.header,
                isOpen: moreSec.isOpen,
                theme: theme,
                onToggle: { [weak self] in
                    self?.onToggleMoreFromIB?()
                }
            )
        }
        disclosureRow.set(\.title, moreSec.header)
        disclosureRow.set(\.isOpen, moreSec.isOpen)
        disclosureRow.frame = CGRect(x: padX - 6, y: y, width: width + 12, height: Self.rowHeight)
        y += Self.rowHeight + Self.gap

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
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.danger
                )
            }
        } else {
            y += 4
            if ticket.isModifying {
                y = 1 + addWrappedNote(
                    localizer.string("ticket.more.lockedWhileWorking"),
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3a. IB Adaptive + Priority
            let adaptiveInvalid = moreSec.adaptiveIsOn && moreSec.adaptiveReason != nil
            let adaptiveEnabled = !ticket.isModifying && (moreSec.adaptiveIsOn || moreSec.adaptiveReason == nil)
            let adaptiveSw = rows.switchControl(
                "adaptive",
                isOn: moreSec.adaptiveIsOn,
                accessibilityLabel: localizer.string("ticket.ui.ibAdaptive"),
                isInvalidWhenOn: adaptiveInvalid,
                isEnabled: adaptiveEnabled,
                theme: theme,
                onToggle: { [weak self] next in
                    self?.onToggleAdaptive?(next)
                }
            )
            let adaptiveTip = moreSec.adaptiveReason ?? localizer.string("ticket.tip.adaptive")
            adaptiveSw.set(\.toolTip, adaptiveTip)
            let swW = KeelMetrics.switchSize.width
            let swX = isRTL ? padX : (padX + width - swW)
            adaptiveSw.frame = CGRect(x: swX, y: y + 2, width: swW, height: 20)

            let adaptiveLbl = rows.staticText(
                text: localizer.string("ticket.ui.ibAdaptive"),
                style: .body,
                color: adaptiveEnabled ? theme.text : theme.text.withAlphaComponent(Self.dimmed),
                theme: theme,
                toolTip: adaptiveTip
            )
            let alx = isRTL ? (adaptiveSw.frame.maxX + 6) : padX
            adaptiveLbl.frame = CGRect(x: alx, y: y, width: max(0, width - swW - 6), height: Self.rowHeight)
            y += Self.rowHeight + 5

            if !moreSec.priorities.isEmpty {
                let prioSeg = rows.segmented(
                    "priority",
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
                let pw = prioSeg.intrinsicContentSize.width
                let px = isRTL ? padX : (padX + width - pw)
                prioSeg.frame = CGRect(x: px, y: Self.top(of: controlH, inRowAt: y), width: pw, height: controlH)

                let prioLbl = rows.staticText(
                    text: localizer.string("ticket.ui.priority"),
                    style: .subheadline,
                    color: theme.muted,
                    theme: theme
                )
                let plx = isRTL ? (prioSeg.frame.maxX + 6) : padX
                prioLbl.frame = CGRect(x: plx, y: y, width: max(0, width - pw - 6), height: Self.rowHeight)
                y += Self.rowHeight + 5
            }

            if let reason = moreSec.adaptiveReason, !reason.isEmpty {
                y = addWrappedNote(
                    reason,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: adaptiveInvalid ? theme.danger : theme.muted
                )
                y += 1
            }

            // 3b. Condition
            y = addSubtleDivider(in: rows, x: padX, y: y - 1, width: width)
            let canEditCondition = !ticket.isModifying
                && (moreSec.hasCondition || ticket.metrics.validation.inert.sendCondition == nil)
            let editDisabledReason: String? = ticket.isModifying
                ? localizer.string("ticket.more.lockedWhileWorking")
                : ticket.metrics.validation.inert.sendCondition.map { ticket.environment.phrases.text($0) }

            let editBtn = rows.button(
                "condition.edit",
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
            let editW = editBtn.intrinsicContentSize.width
            var trailingUsed = editW
            let editX = isRTL ? padX : (padX + width - editW)
            editBtn.frame = CGRect(x: editX, y: y, width: editW, height: controlH)
            activeConditionEditButton = editBtn

            if moreSec.hasCondition && !ticket.isModifying {
                let remBtn = rows.button(
                    "condition.remove",
                    title: localizer.string("ticket.ui.remove"),
                    role: .standard,
                    size: .small,
                    theme: theme,
                    onAction: { [weak self] in
                        self?.onRemoveCondition?()
                    }
                )
                remBtn.isPressedByReturn = false
                remBtn.customToolTip = localizer.string("ticket.tip.removeCondition")
                let remW = remBtn.intrinsicContentSize.width
                let remX = isRTL ? (editBtn.frame.maxX + 6) : (editBtn.frame.minX - 6 - remW)
                remBtn.frame = CGRect(x: remX, y: y, width: remW, height: controlH)
                trailingUsed += 6 + remW
            }

            let condLbl = rows.staticText(
                text: localizer.string("ticket.ui.condition"),
                style: .body,
                color: theme.text,
                theme: theme
            )
            let clx = isRTL ? (padX + trailingUsed + 6) : padX
            condLbl.frame = CGRect(x: clx, y: y, width: max(0, width - trailingUsed - 6), height: controlH)
            y += controlH + 5

            y = addWrappedNote(
                moreSec.conditionText,
                in: rows,
                x: padX,
                y: y,
                width: width,
                style: moreSec.hasCondition ? .body : .subheadline,
                emphasized: moreSec.hasCondition,
                color: moreSec.hasCondition ? theme.text : theme.muted
            )

            if !moreSec.conditionNote.isEmpty {
                y = addWrappedNote(
                    moreSec.conditionNote,
                    in: rows,
                    x: padX,
                    y: y + 1,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
            if let condErr = moreSec.conditionReason, !condErr.isEmpty {
                y = addWrappedNote(
                    condErr,
                    in: rows,
                    x: padX,
                    y: y + 1,
                    width: width,
                    style: .subheadline,
                    color: theme.danger
                )
            } else if !canEditCondition, let editWhy = editDisabledReason, !editWhy.isEmpty {
                y = addWrappedNote(
                    editWhy,
                    in: rows,
                    x: padX,
                    y: y + 1,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3c. Good after
            y = addSubtleDivider(in: rows, x: padX, y: y, width: width)
            y = addFieldRow(
                moreSec.goodAfter,
                labelOverride: nil,
                stepTips: Self.stepTips(for: moreSec.goodAfter.id, ticket: ticket, localizer: localizer),
                in: rows,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )
            if let locked = moreSec.goodAfter.lockedReason, moreSec.goodAfter.text.isEmpty {
                y = addWrappedNote(
                    locked,
                    in: rows,
                    x: padX,
                    y: y - 1,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3d. Show only (Iceberg)
            y = addSubtleDivider(in: rows, x: padX, y: y, width: width)
            y = addFieldRow(
                moreSec.displaySize,
                labelOverride: nil,
                stepTips: Self.stepTips(for: moreSec.displaySize.id, ticket: ticket, localizer: localizer),
                in: rows,
                x: padX,
                y: y,
                width: width,
                localizer: localizer,
                isRTL: isRTL
            )
            if let locked = moreSec.displaySize.lockedReason, moreSec.displaySize.text.isEmpty {
                y = addWrappedNote(
                    locked,
                    in: rows,
                    x: padX,
                    y: y - 1,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }

            // 3e. One-time adjustable stop
            y = addSubtleDivider(in: rows, x: padX, y: y, width: width)
            let firstAdj = moreSec.adjustment.first
            let adjLockedAndEmpty = (firstAdj?.lockedReason != nil)
                && moreSec.adjustment.allSatisfy { $0.text.isEmpty }
            if adjLockedAndEmpty, let adjWhy = firstAdj?.lockedReason {
                y = addWrappedNote(
                    adjWhy,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            } else {
                for (aIdx, adjField) in moreSec.adjustment.enumerated() {
                    if aIdx > 0 { y -= 1 }
                    y = addFieldRow(
                        adjField,
                        labelOverride: nil,
                        sharingWidthWith: moreSec.adjustment.map(\.label),
                        stepTips: Self.stepTips(for: adjField.id, ticket: ticket, localizer: localizer),
                        in: rows,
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
                        in: rows,
                        x: padX,
                        y: y - 1,
                        width: width,
                        style: .subheadline,
                        color: theme.muted
                    )
                }
            }

            // 3f. Trigger method note
            if let trig = moreSec.triggerText, !trig.isEmpty {
                y = addSubtleDivider(in: rows, x: padX, y: y, width: width)
                y = addWrappedNote(
                    trig,
                    in: rows,
                    x: padX,
                    y: y,
                    width: width,
                    style: .subheadline,
                    color: theme.muted
                )
            }
        }

        // 4. Non-refusal warnings (e.g. W10 extended hours / large order / market notice)
        // While an order is changed they stand in its review.
        let nonRefusalNotices = ticket.isModifying ? [] : ticket.footer.notices.filter { !$0.isRefusal }
        let keptText = localizer.string("ticket.draft.kept")
        let shownNote = draftNote.flatMap { $0.text == keptText ? nil : $0 }
        if nonRefusalNotices.isEmpty, shownNote == nil {
            y += Self.groupPadding - Self.gap
        } else {
            y = addGroupDivider(in: rows, x: padX, y: y, width: width)
        }
        if !nonRefusalNotices.isEmpty {
            for warn in nonRefusalNotices {
                let pill = rows.banner(text: warn.text, isInformation: warn.isInformation, theme: theme)
                let h = pill.measuredHeight(forWidth: width)
                pill.frame = CGRect(x: padX, y: y, width: width, height: h)
                y += h + Self.gap
            }
            y += Self.groupPadding - Self.gap
        }

        // 5. Persistent Draft Undo Note Bar (e.g. "Cleared the NVDA ticket. [Undo]")
        if let draftNote = shownNote {
            let tone: KeelNoteTone = (draftNote.kind == .warning) ? .warning : .neutral
            let noteModel = KeelNoteBarModel(
                text: draftNote.text,
                tone: tone,
                undoTitle: undoLabel,
                dismissAccessibilityLabel: localizer.string("phrase.dismiss"),
                showsDismissButton: true
            )
            let noteView = rows.noteBar(
                "draftNote",
                model: noteModel,
                theme: theme,
                onUndo: { [weak self] in self?.onUndoDraftNote?() },
                onDismiss: { [weak self] in self?.onDismissDraftNote?() }
            )
            noteView.frame = CGRect(x: padX, y: y, width: width, height: 28)
            y += 28
        }

        return y + 10
    }

    // MARK: - Shared Form Row Builders

    /// A row of the form: a name and its control. The controls stand in its middle.
    private static let rowHeight: CGFloat = 24
    /// How strong a name stands whose control cannot be used now.
    private static let dimmed: CGFloat = 0.4
    /// Between two rows of a group.
    private static let gap: CGFloat = 4
    /// Above the first and below the last row of a group.
    private static let groupPadding: CGFloat = 9

    private static func top(of height: CGFloat, inRowAt y: CGFloat) -> CGFloat {
        y + ((rowHeight - height) / 2).rounded()
    }

    private func addFieldRow(
        _ field: TicketFieldState,
        labelOverride: String?,
        sharingWidthWith: [String] = [],
        suppressHelpLine: Bool = false,
        stepTips: StepTips,
        in rows: KeptViews,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        localizer: Localizer,
        isRTL: Bool
    ) -> CGFloat {
        let displayLabel = labelOverride ?? field.label
        let isEnabled = (field.lockedReason == nil)
        // The name of a field is never cut: a long one takes its room from the box.
        let labelW = ([displayLabel] + sharingWidthWith).map {
            KeelTypography.measureSingleLine($0, font: KeelTypography.font(.body)).width.rounded(.up)
        }.max() ?? 0
        let ctlW = min(OrderStepperFieldControl.usualWidth, max(112, width - labelW - 12))
        let ctlX = isRTL ? x : (x + width - ctlW)

        let fieldCtl = rows.view("field.\(field.id.rawValue)") { OrderStepperFieldControl(fieldId: field.id, theme: theme) }
        fieldCtl.show(
            text: field.text,
            placeholder: field.placeholder,
            hasError: field.error != nil,
            isEnabled: isEnabled,
            accessibilityLabel: displayLabel,
            disabledTooltip: field.lockedReason,
            stepTips: stepTips
        )
        fieldCtl.frame = CGRect(x: ctlX, y: y, width: ctlW, height: 24)
        fieldCtl.onFocus = { [weak self] fid in
            if let fid { self?.fieldInUse = fid }
            self?.onFocusField?(fid)
        }
        fieldCtl.onTextChanged = { [weak self] text, fid in
            self?.onTypeField?(text, fid)
        }
        fieldCtl.onCommit = { [weak self] fid in
            self?.onCommitField?(fid)
        }
        fieldCtl.onReturn = { [weak self] fid in
            self?.onReturnInField?(fid)
        }
        fieldCtl.onStep = { [weak self] fid, dir, isLarge in
            self?.fieldInUse = fid
            self?.onStepField?(fid, dir, isLarge)
        }
        fieldInputById[field.id] = fieldCtl

        let lbl = rows.staticText(
            text: displayLabel,
            style: .body,
            color: isEnabled ? theme.text : theme.text.withAlphaComponent(Self.dimmed),
            theme: theme,
            toolTip: field.lockedReason
        )
        let lx = isRTL ? (fieldCtl.frame.maxX + 6) : x
        lbl.frame = CGRect(x: lx, y: y, width: max(0, width - ctlW - 6), height: 24)

        // What belongs to the field stands 3 below it.
        var nextY = y + Self.rowHeight + Self.gap
        if let err = field.error, !err.isEmpty {
            nextY = addWrappedNote(
                err,
                in: rows,
                x: x,
                y: nextY - 1,
                width: width,
                style: .subheadline,
                color: theme.danger
            )
        }
        if !suppressHelpLine && !field.help.isEmpty {
            nextY = addWrappedNote(
                field.help,
                in: rows,
                x: x,
                y: nextY - 1,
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
        ticket: OrderTicketViewModel,
        localizer: Localizer,
        in rows: KeptViews,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        isRTL: Bool
    ) -> CGFloat {
        var cursorX = isRTL ? x : (x + width)
        let iter = isRTL ? options : Array(options.reversed())
        for opt in iter {
            let optId = opt.id
            let btn = rows.button(
                "pick.\(field.rawValue).\(optId)",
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
            btn.isPressedByReturn = false
            btn.customToolTip = Self.quickPickTip(opt, for: field, ticket: ticket, localizer: localizer)
            let bw = max(44, btn.intrinsicContentSize.width)
            let bh = btn.intrinsicContentSize.height
            if isRTL {
                btn.frame = CGRect(x: cursorX, y: y, width: bw, height: bh)
                cursorX += bw + 4
            } else {
                cursorX -= bw
                btn.frame = CGRect(x: cursorX, y: y, width: bw, height: bh)
                cursorX -= 4
            }
        }
        return y + KeelControlSize.small.height + Self.gap
    }

    typealias StepTips = (down: String, up: String)

    /// What the two buttons beside a field do.
    private static func stepTips(for field: OrderTicketField, ticket: OrderTicketViewModel, localizer: Localizer) -> StepTips {
        let name = switch field {
        case .size: ticket.isOption ? "contract" : ticket.draft.sizeMode == .shares ? "share" : "hundred"
        case .trailing: "trail"
        case .limitOffset, .offset: "offset"
        case .goodAfterTime: "time"
        case .displaySize: "display"
        default: "price"
        }
        return (localizer.string("ticket.tip.step.\(name).down"), localizer.string("ticket.tip.step.\(name).up"))
    }

    private static func quickPickTip(
        _ option: TicketOption, for field: OrderTicketField, ticket: OrderTicketViewModel, localizer: Localizer
    ) -> String? {
        if field == .size {
            let held = KeelFormat.quantity(abs(ticket.environment.heldQuantity))
            let unit = ticket.isOption ? "Contracts" : "Shares"
            return option.id == "100"
                ? localizer.format("ticket.tip.sellAll\(unit)", held)
                : localizer.format("ticket.tip.sellPart\(unit)", option.title, held)
        }
        let quote = ticket.environment.quote
        let price = switch option.id {
        case "bid": quote?.bid
        case "mid": quote?.midpoint
        default: quote?.ask
        }
        return price.map { localizer.format("ticket.tip.use.\(option.id)", ticket.environment.phrases.price($0)) }
    }

    private func addWrappedNote(
        _ text: String,
        in rows: KeptViews,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        style: KeelTextStyle,
        emphasized: Bool = false,
        color: NSColor,
        toolTip: String? = nil
    ) -> CGFloat {
        guard !text.isEmpty else { return y }
        let view = rows.wrappedText(
            text: text,
            style: style,
            emphasized: emphasized,
            color: color,
            theme: theme
        )
        view.set(\.toolTip, toolTip)
        let h = view.measuredHeight(forWidth: width)
        view.frame = CGRect(x: x, y: y, width: width, height: h)
        return y + h + Self.gap
    }

    /// Ends a group whose next row would stand at `y`, and returns where the first row of the next one stands.
    private func addGroupDivider(in rows: KeptViews, x: CGFloat, y: CGFloat, width: CGFloat, padding: CGFloat = groupPadding) -> CGFloat {
        let end = y - Self.gap + padding
        rows.hairline(theme: theme).frame = CGRect(x: x, y: end - 0.5, width: width, height: 0.5)
        return end + Self.groupPadding
    }

    /// Parts the settings of `More from IB`, which stand 5 apart, with a line 6 above the next one.
    private func addSubtleDivider(in rows: KeptViews, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let start = y - Self.gap + 5
        rows.hairline(theme: theme).frame = CGRect(x: x, y: start, width: width, height: 0.5)
        return start + 6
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
        // A scroll bar takes a part of its column where macOS always shows it, and narrower texts are longer.
        for _ in 0..<2 {
            for scroll in [col1ScrollView, col2ScrollView] { scroll.tile() }
            if freeWidths != filledWidths { refill() }
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let halfW = floor(bounds.width * 0.5)
        theme.separator.setFill()
        CGRect(x: halfW, y: 0, width: 0.5, height: bounds.height).fill()
    }
}

// MARK: - Internal Form Controls & Subviews

@MainActor
private final class OrderFieldEmbeddedInput: NSTextField {
    var onFocusIn: (() -> Void)?

    private var startsEditing = false

    override func textDidChange(_ notification: Notification) {
        startsEditing = false
        super.textDidChange(notification)
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            startsEditing = true
            onFocusIn?()
        }
        return ok
    }

    /// The click that starts the editing selects the value, so that typing replaces it. A drag selects what it covers, and
    /// another click sets the cursor.
    override func mouseDown(with event: NSEvent) {
        // The window has given the field the keyboard before the click arrives here.
        let isFirstClick = startsEditing
        startsEditing = false
        super.mouseDown(with: event)
        if isFirstClick, let editor = currentEditor(), editor.selectedRange.length == 0 { editor.selectAll(nil) }
    }
}

/// `−` or `+` beside a field. It answers the pointer as every button does.
@MainActor
private final class OrderStepButton: KeelFlippedView, KeelThemeable {
    static let side: CGFloat = 20
    let glyph: String
    var theme: KeelTheme { didSet { needsDisplay = true } }
    var isEnabled = true { didSet { needsDisplay = true } }
    var onPress: ((_ isLarge: Bool) -> Void)?
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    private var pointerArea: NSTrackingArea?

    init(glyph: String, theme: KeelTheme) {
        self.glyph = glyph
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = KeelTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        onPress?(event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) { isPressed = false }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 5, color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
        if isEnabled, isPressed || isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 5, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        // The two signs are lines of the design's icons, 9 long.
        let sign = NSBezierPath()
        sign.lineWidth = 1.2
        sign.lineCapStyle = .round
        sign.move(to: CGPoint(x: bounds.midX - 4.5, y: bounds.midY))
        sign.line(to: CGPoint(x: bounds.midX + 4.5, y: bounds.midY))
        if glyph == KeelFormat.plusSign {
            sign.move(to: CGPoint(x: bounds.midX, y: bounds.midY - 4.5))
            sign.line(to: CGPoint(x: bounds.midX, y: bounds.midY + 4.5))
        }
        (isEnabled ? theme.text : theme.faint).setStroke()
        sign.stroke()
    }
}

/// A column of the form. Every turn of the wheel ends here, also one over the text that is being edited: the field that has the
/// keyboard is asked first.
private final class FormScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        var view = window?.firstResponder as? NSView
        while let one = view, one !== self {
            if let field = one as? OrderStepperFieldControl {
                if field.takesWheel(event) { return }
                break
            }
            view = one.superview
        }
        super.scrollWheel(with: event)
    }
}

/// Right-aligned tabular text field of `96 × 24` and the two buttons that step it, bound directly to `OrderTicketField`.
@MainActor
private final class OrderStepperFieldControl: KeelFlippedView, NSTextFieldDelegate, KeelThemeable, LeavingView {
    /// The box, 6 between, and two buttons that stand 2 apart.
    static let usualWidth: CGFloat = 96 + buttonsWidth
    private static let buttonsWidth: CGFloat = 6 + OrderStepButton.side * 2 + 2

    let fieldId: OrderTicketField
    private var hasError = false { didSet { needsDisplay = true } }
    private var isEnabled = true {
        didSet {
            input.isEnabled = isEnabled
            input.isEditable = isEnabled
            minus.isEnabled = isEnabled
            plus.isEnabled = isEnabled
            updateInputStyle()
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateInputStyle()
            minus.theme = theme
            plus.theme = theme
            needsDisplay = true
        }
    }

    var onFocus: ((OrderTicketField?) -> Void)?
    var onTextChanged: ((String, OrderTicketField) -> Void)?
    var onCommit: ((OrderTicketField) -> Void)?
    var onReturn: ((OrderTicketField) -> Void)?
    var onStep: ((OrderTicketField, Int, Bool) -> Void)?

    private let input = OrderFieldEmbeddedInput()
    private let minus: OrderStepButton
    private let plus: OrderStepButton
    /// How far the wheel was turned since the last step.
    private var turned: CGFloat = 0

    var text: String {
        input.currentEditor()?.string ?? input.stringValue
    }

    init(fieldId: OrderTicketField, theme: KeelTheme) {
        self.fieldId = fieldId
        self.theme = theme
        minus = OrderStepButton(glyph: KeelFormat.minusSign, theme: theme)
        plus = OrderStepButton(glyph: KeelFormat.plusSign, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.usesSingleLineMode = true
        input.cell?.isScrollable = true
        input.lineBreakMode = .byTruncatingTail
        input.alignment = .right
        input.delegate = self
        input.onFocusIn = { [weak self] in
            guard let self else { return }
            self.onFocus?(self.fieldId)
            self.needsDisplay = true
        }
        addSubview(input)
        for (button, direction) in [(minus, -1), (plus, 1)] {
            button.onPress = { [weak self] isLarge in
                guard let self else { return }
                onStep?(self.fieldId, direction, isLarge)
            }
            addSubview(button)
        }
        updateInputStyle()
    }

    /// Takes what the ticket says about the field. While it is being edited its text is what was typed: it is replaced only
    /// when the ticket itself wrote another one, by a step or a pick.
    func show(
        text: String,
        placeholder: String,
        hasError: Bool,
        isEnabled: Bool,
        accessibilityLabel: String,
        disabledTooltip: String?,
        stepTips: OrderFormView.StepTips
    ) {
        set(\.hasError, hasError)
        set(\.isEnabled, isEnabled)
        set(\.toolTip, disabledTooltip)
        minus.set(\.toolTip, disabledTooltip ?? stepTips.down)
        plus.set(\.toolTip, disabledTooltip ?? stepTips.up)
        input.set(\.placeholderString, placeholder)
        input.setSpokenName(accessibilityLabel)
        input.cell?.setAccessibilityLabel(accessibilityLabel)
        guard text != self.text else { return }
        if let editor = input.currentEditor() {
            editor.string = text
            editor.selectAll(nil)
        } else {
            input.stringValue = text
        }
    }

    func leave() {
        input.delegate = nil
        input.onFocusIn = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func updateInputStyle() {
        input.font = KeelTypography.systemFont(ofSize: 13, tabularDigits: true)
        input.textColor = isEnabled ? theme.text : theme.muted
    }

    private var boxRect: CGRect {
        CGRect(x: 0, y: 0, width: max(48, bounds.width - Self.buttonsWidth), height: bounds.height)
    }

    override func layout() {
        super.layout()
        let box = boxRect
        // The text of a field stands 2 inside of it.
        input.frame = CGRect(x: box.minX + 5, y: 4, width: max(0, box.width - 10), height: max(14, box.height - 8))
        let y = ((bounds.height - OrderStepButton.side) / 2).rounded()
        minus.frame = CGRect(x: box.maxX + 6, y: y, width: OrderStepButton.side, height: OrderStepButton.side)
        plus.frame = CGRect(x: minus.frame.maxX + 2, y: y, width: OrderStepButton.side, height: OrderStepButton.side)
    }

    /// The wheel over the box steps the field that has the keyboard, with Shift by ten; over any other field it scrolls the form.
    /// True: the turn was meant for this field.
    fileprivate func takesWheel(_ event: NSEvent) -> Bool {
        guard isEnabled, input.currentEditor() != nil, boxRect.contains(convert(event.locationInWindow, from: nil)) else {
            turned = 0
            return false
        }
        // What rolls on after the fingers left the trackpad changes nothing.
        guard event.momentumPhase.isEmpty else { return true }
        // macOS turns the wheel sideways while Shift is down.
        let turn = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
        turned += event.hasPreciseScrollingDeltas ? turn / 10 : turn.sign == .minus ? min(-1, turn) : turn == 0 ? 0 : max(1, turn)
        guard abs(turned) >= 1 else { return true }
        onStep?(fieldId, turned > 0 ? 1 : -1, event.modifierFlags.contains(.shift))
        turned = 0
        return true
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(input.stringValue, fieldId)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        onCommit?(fieldId)
        onFocus?(nil)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)): onReturn?(fieldId)
        case #selector(NSResponder.moveUp(_:)): onStep?(fieldId, 1, false)
        case #selector(NSResponder.moveDown(_:)): onStep?(fieldId, -1, false)
        case #selector(NSResponder.moveUpAndModifySelection(_:)): onStep?(fieldId, 1, true)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): onStep?(fieldId, -1, true)
        default: return false
        }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = boxRect
        KeelDrawing.fillRoundedRect(box, radius: 6, color: theme.controlSubtleFill)
        if hasError { KeelDrawing.strokeRoundedRect(box, radius: 6, lineWidth: 1, color: theme.danger) }

        if let editor = input.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: 6, color: hasError ? theme.danger : theme.focusRing)
        }
    }
}

@MainActor
private final class OrderTypePopUpTriggerView: KeelFlippedView, KeelThemeable {
    private var title = "" { didSet { needsDisplay = true } }
    private var isEnabled = true { didSet { needsDisplay = true } }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onOpenMenu: ((_ byKey: Bool) -> Void)?
    var onTypeSelect: ((String, TimeInterval) -> Void)?
    var isTypingName: ((TimeInterval) -> Bool)?

    private var isPressed = false { didSet { needsDisplay = true } }
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private static let insets: CGFloat = 31
    static let smallestSize: CGFloat = 10
    /// As wide as `Trailing Market if Touched` needs.
    static let usualWidth: CGFloat = 196

    /// The width at which the name of a type stands in its full size.
    static func width(for title: String, ofSize size: CGFloat = KeelControlSize.small.fontSize) -> CGFloat {
        KeelTypography.measureSingleLine(title, font: font(ofSize: size)).width.rounded(.up) + insets
    }

    /// The name of a type is never cut (`ORDER-WINDOW-TYPES.md` 1.1): beside a scroll bar the longest one is a little smaller.
    private static func font(for title: String, width: CGFloat) -> NSFont {
        let sizes: [CGFloat] = [KeelControlSize.small.fontSize, 10.5]
        return sizes.lazy.map(font(ofSize:)).first {
            KeelTypography.measureSingleLine(title, font: $0).width <= width - insets
        } ?? font(ofSize: smallestSize)
    }

    private static func font(ofSize size: CGFloat) -> NSFont {
        KeelTypography.systemFont(ofSize: size, tabularDigits: false)
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
    }

    func show(title: String, accessibilityLabel: String, isEnabled: Bool, help: String) {
        set(\.title, title)
        set(\.isEnabled, isEnabled)
        set(\.toolTip, help)
        setAccessibilityLabel(accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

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
        isPressed = true
        onOpenMenu?(false)
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 49 where isTypingName?(event.timestamp) == true: // the space in "Stop Limit"
            onTypeSelect?(" ", event.timestamp)
        case 49, 36, 76, 125, 126: // Space, Return and the arrows
            onOpenMenu?(true)
        case 48: // Tab is no letter of a type: it goes to the next control.
            super.keyDown(with: event)
        default:
            if let chars = event.charactersIgnoringModifiers,
               chars.first?.isLetter == true || chars.first?.isNumber == true,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                onTypeSelect?(chars, event.timestamp)
                return
            }
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onOpenMenu?(true)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let radius = KeelControlSize.small.cornerRadius
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill)
        if isEnabled, isPressed || isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: isRTL ? 24 : 7, y: 0, width: max(0, rect.width - Self.insets), height: rect.height),
            font: Self.font(for: title, width: rect.width),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )
        KeelDrawing.drawChevron(
            direction: .upDown,
            in: CGRect(x: isRTL ? 4 : (rect.width - 20), y: rect.midY - 8, width: 16, height: 16),
            lineWidth: 1.5,
            color: theme.text
        )
    }
}

@MainActor
private final class FormHoursRadioRowView: FormPressableRowView, KeelThemeable {
    var row: TicketHoursRow { didSet { showRow() } }
    var showsMiniBar: Bool { didSet { needsDisplay = true } }
    /// The hours of a working order: they are shown and cannot be changed.
    var isLocked = false { didSet { needsDisplay = true } }
    var theme: KeelTheme { didSet { needsDisplay = true } }
    let onSelect: (TradingHoursChoice) -> Void
    override var isPressedByReturn: Bool { false }
    /// The row lies this much wider than the rest of the form, for the light under the pointer.
    private static let padding: CGFloat = 6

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
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        showRow()
    }

    private func showRow() {
        set(\.toolTip, row.help)
        setAccessibilityLabel(row.title)
        setAccessibilityValue(row.isSelected ? 1 : 0)
        if !row.isEnabled { isHovered = false }
        needsDisplay = true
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

    override var isPressable: Bool { row.isEnabled && !isLocked }

    override func accessibilityPerformPress() -> Bool {
        onSelect(row.id)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        if isHovered && isPressable {
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let radioSize: CGFloat = 16
        let radioX: CGFloat = isRTL ? (rect.width - Self.padding - radioSize) : Self.padding
        let radioRect = CGRect(x: radioX, y: rect.midY - radioSize * 0.5, width: radioSize, height: radioSize)

        NSGraphicsContext.saveGraphicsState()
        if !isPressable { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
        KeelDrawing.fillRoundedRect(radioRect, radius: radioSize * 0.5, color: row.isSelected ? theme.tint : theme.controlFill)
        if row.isSelected {
            KeelDrawing.fillRoundedRect(radioRect.insetBy(dx: 5, dy: 5), radius: 3, color: theme.onTint)
        } else {
            KeelDrawing.strokeRoundedRect(radioRect, radius: radioSize * 0.5, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.2))
        }
        NSGraphicsContext.restoreGraphicsState()

        var trailingReserved = Self.padding
        if showsMiniBar {
            let miniW: CGFloat = 96
            let miniX: CGFloat = isRTL ? Self.padding : (rect.width - Self.padding - miniW)
            let miniRect = CGRect(x: miniX, y: rect.midY - 3, width: miniW, height: 6)
            OrderCoverageBarRenderer.drawMini(row.bar, in: miniRect, isDimmed: !row.isEnabled, theme: theme)
            trailingReserved = miniW + Self.padding + 8
        } else if !row.detail.isEmpty && row.isEnabled {
            let spanFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
            let spanW = KeelTypography.measureSingleLine(row.detail, font: spanFont).width + 2
            let spanX: CGFloat = isRTL ? Self.padding : (rect.width - Self.padding - spanW)
            KeelTypography.drawSingleLine(
                row.detail,
                in: CGRect(x: spanX, y: 0, width: spanW, height: rect.height),
                font: spanFont,
                color: theme.muted,
                alignment: isRTL ? .left : .right
            )
            trailingReserved = spanW + Self.padding + 8
        }

        let nameColor = row.isEnabled ? theme.text : theme.faint
        let nameFont = KeelTypography.systemFont(
            ofSize: 13,
            weight: row.isSelected ? .semibold : .regular,
            tabularDigits: false
        )
        let nameX: CGFloat = isRTL ? trailingReserved : (radioRect.maxX + 8)
        let nameW = max(0, rect.width - trailingReserved - (radioSize + Self.padding + 8))
        KeelTypography.drawSingleLine(
            row.title,
            in: CGRect(x: nameX, y: 0, width: nameW, height: rect.height),
            font: nameFont,
            color: nameColor,
            alignment: isRTL ? .right : .left
        )
        drawRingIfFocused(color: theme.focusRing)
    }
}

/// The large bar of trading hours, of the order window and of its review. Its tooltip names the session under the pointer.
@MainActor
final class FormLargeCoverageBarView: KeelFlippedView, KeelThemeable {
    var bar: TicketCoverageBar { didSet { needsDisplay = true } }
    var theme: KeelTheme { didSet { needsDisplay = true } }
    private var pointerArea: NSTrackingArea?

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = KeelTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let place = bounds.width > 0 ? Double(convert(event.locationInWindow, from: nil).x / bounds.width) : 0
        toolTip = bar.segments.last { place >= $0.from }?.help
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
    }
}

@MainActor
private final class FormHoursHeaderView: KeelFlippedView, KeelThemeable {
    var titleText: String { didSet { needsDisplay = true } }
    var tradeDateText: String { didSet { needsDisplay = true } }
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
            font: KeelTypography.systemFont(ofSize: 10, tabularDigits: true),
            color: theme.faint,
            alignment: isRTL ? .left : .right
        )
    }
}

@MainActor
private final class FormDisclosureHeaderView: FormPressableRowView, KeelThemeable {
    var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }
    var isOpen: Bool {
        didSet {
            guard isOpen != oldValue else { return }
            let next: CGFloat = isOpen ? 1 : 0
            guard window?.isVisible == true, theme.popoverAnimationDuration > 0 else {
                turning.stop()
                turned = next
                return
            }
            let first = turned
            turning.run(for: theme.popoverAnimationDuration) { [weak self] share in self?.turned = first + (next - first) * share }
        }
    }
    /// How far the arrow has turned from the right to the bottom, 0 to 1.
    private var turned: CGFloat = 0 { didSet { needsDisplay = true } }
    private let turning = EvenChange()
    var theme: KeelTheme { didSet { needsDisplay = true } }
    let onToggle: () -> Void

    init(title: String, isOpen: Bool, theme: KeelTheme, onToggle: @escaping () -> Void) {
        self.title = title
        self.isOpen = isOpen
        self.theme = theme
        self.onToggle = onToggle
        super.init(frame: .zero)
        turned = isOpen ? 1 : 0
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
        let size: CGFloat = 13
        let middle = CGPoint(x: isRTL ? bounds.width - 6 - size / 2 : 6 + size / 2, y: bounds.midY)
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext.current?.cgContext {
            context.translateBy(x: middle.x, y: middle.y)
            context.rotate(by: (isRTL ? -1 : 1) * turned * .pi / 2)
            KeelDrawing.drawChevron(
                direction: isRTL ? .left : .right,
                in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size),
                lineWidth: 1.4,
                color: theme.muted
            )
        }
        NSGraphicsContext.restoreGraphicsState()
        let textX: CGFloat = isRTL ? 6 : 23
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: textX, y: 0, width: max(0, bounds.width - 29), height: bounds.height),
            font: KeelTypography.font(.body),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )
        drawRingIfFocused(color: theme.focusRing)
    }
}

@MainActor
private final class FormInlineRowLabelView: KeelFlippedView, KeelThemeable {
    var leadingText: String { didSet { needsDisplay = true } }
    var trailingAccentText: String { didSet { needsDisplay = true } }
    var trailingAccentColor: NSColor { didSet { needsDisplay = true } }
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
    var text: String { didSet { needsDisplay = true } }
    var style: KeelTextStyle { didSet { needsDisplay = true } }
    var color: NSColor { didSet { needsDisplay = true } }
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
    var text: String { didSet { needsDisplay = true } }
    var style: KeelTextStyle { didSet { needsDisplay = true } }
    var emphasized: Bool { didSet { needsDisplay = true } }
    var color: NSColor { didSet { needsDisplay = true } }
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
    var text: String { didSet { needsDisplay = true } }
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
    var text: String { didSet { needsDisplay = true } }
    /// Says something about the order and warns of nothing: grey instead of amber.
    var isInformation = false { didSet { needsDisplay = true } }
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
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: isInformation ? theme.sunk : theme.warningSoft)
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawWrapped(
            text,
            in: bounds.insetBy(dx: 8, dy: 4),
            style: .subheadline,
            color: isInformation ? theme.muted : theme.warning,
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

// MARK: - Rows That Only Draw

private extension KeptViews {
    func staticText(text: String, style: KeelTextStyle, color: NSColor, theme: KeelTheme, toolTip: String? = nil) -> FormStaticTextView {
        let label = view { FormStaticTextView(text: text, style: style, color: color, theme: theme) }
        label.set(\.text, text)
        label.set(\.style, style)
        label.set(\.color, color)
        label.set(\.toolTip, toolTip)
        return label
    }

    func wrappedText(text: String, style: KeelTextStyle, emphasized: Bool, color: NSColor, theme: KeelTheme) -> FormWrappedTextView {
        let label = view { FormWrappedTextView(text: text, style: style, emphasized: emphasized, color: color, theme: theme) }
        label.set(\.text, text)
        label.set(\.style, style)
        label.set(\.emphasized, emphasized)
        label.set(\.color, color)
        return label
    }

    func inlineLabel(
        leadingText: String, trailingAccentText: String, trailingAccentColor: NSColor, theme: KeelTheme
    ) -> FormInlineRowLabelView {
        let label = view {
            FormInlineRowLabelView(
                leadingText: leadingText, trailingAccentText: trailingAccentText, trailingAccentColor: trailingAccentColor, theme: theme
            )
        }
        label.set(\.leadingText, leadingText)
        label.set(\.trailingAccentText, trailingAccentText)
        label.set(\.trailingAccentColor, trailingAccentColor)
        return label
    }

    func hoursHeader(titleText: String, tradeDateText: String, theme: KeelTheme) -> FormHoursHeaderView {
        let header = view { FormHoursHeaderView(titleText: titleText, tradeDateText: tradeDateText, theme: theme) }
        header.set(\.titleText, titleText)
        header.set(\.tradeDateText, tradeDateText)
        return header
    }

    func coverageBar(bar: TicketCoverageBar, theme: KeelTheme) -> FormLargeCoverageBarView {
        let coverage = view { FormLargeCoverageBarView(bar: bar, theme: theme) }
        coverage.set(\.bar, bar)
        return coverage
    }

    func pill(text: String, theme: KeelTheme) -> FormReadOnlyPillView {
        let pill = view { FormReadOnlyPillView(text: text, theme: theme) }
        pill.set(\.text, text)
        return pill
    }

    func banner(text: String, isInformation: Bool, theme: KeelTheme) -> FormWarningBannerView {
        let banner = view { FormWarningBannerView(text: text, theme: theme) }
        banner.set(\.text, text)
        banner.set(\.isInformation, isInformation)
        return banner
    }

    func hairline(theme: KeelTheme) -> FormHairlineView {
        view { FormHairlineView(theme: theme) }
    }
}

/// A row of the form that is pressed as a whole: Tab reaches it, and Space presses it, Return only where it opens something.
@MainActor
private class FormPressableRowView: KeelFlippedView {
    var isPressable: Bool { true }
    /// Off where the row chooses a value: Return goes on with the form, as it does in a field.
    var isPressedByReturn: Bool { true }

    override var acceptsFirstResponder: Bool {
        isPressable && window.map { KeelKeyboard.of($0).isMousePress } != true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: _ = accessibilityPerformPress()
        case 36 where isPressedByReturn, 76 where isPressedByReturn: _ = accessibilityPerformPress()
        default: super.keyDown(with: event)
        }
    }

    func drawRingIfFocused(color: NSColor) {
        if window?.firstResponder === self { KeelDrawing.drawFocusRing(bounds, radius: 6, color: color) }
    }
}
