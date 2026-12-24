import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Right-split `340 pt` Multi-Leg Strategy Builder hosting 6 strategy templates (incl. held-stock `Covered Call` &
/// `Protective Put`), 1–4+ leg editor, `StrategyPayoffCanvasView`, 9 risk/greek tiles, naked-call/DTE warnings,
/// per-unit net limit price (`Bid | Mid | Ask`, `DAY | GTC`, IB model IV), Undo note bar, `Clear`, and `Review…`
/// (`PLAN.md` A07, `FEATURE-SPEC.md` §6, `options.html` `builder`).
@MainActor
public final class StrategyBuilderView: KeelFlippedView, KeelThemeable {
    public static let paneWidth: CGFloat = 340

    public private(set) var builder: StrategyBuilderViewModel

    public var inlineNote: InlineNote? {
        didSet {
            syncNoteBar()
            relayoutDocument()
        }
    }

    public var localizer: Localizer {
        didSet {
            refreshAllControls()
        }
    }

    public var undoButtonTitle: String {
        didSet {
            syncNoteBar()
        }
    }

    public var dismissAccessibilityLabel: String {
        didSet {
            syncNoteBar()
        }
    }

    public var theme: KeelTheme {
        didSet {
            documentView.theme = theme
            footView.theme = theme
            noteBarView?.theme = theme
            payoffCanvasView.theme = theme
            pricePickControl.theme = theme
            tifControl.theme = theme
            clearButton.theme = theme
            reviewButton.theme = theme
            netInputField.applyTheme(theme)
            relayoutDocument()
            needsDisplay = true
        }
    }

    // Callbacks
    public var onSelectTemplate: ((StrategyTemplateId) -> Void)?
    public var onFlipLeg: ((String) -> Void)?
    public var onIncreaseLeg: ((String) -> Void)?
    public var onDecreaseLeg: ((String) -> Void)?
    public var onRemoveLeg: ((String) -> Void)?
    public var onHoverPayoffX: ((Double?, ChartBox) -> Void)?
    public var onNetTextChanged: ((String) -> Void)?
    public var onNetTextCommitted: (() -> Void)?
    public var onNetKeyEvent: ((KeyInputEvent) -> Void)?
    public var onPickPrice: ((StrategyPricePick) -> Void)?
    public var onSelectTimeInForce: ((TimeInForce) -> Void)?
    public var onClear: (() -> Void)?
    public var onReview: (() -> Void)?
    public var onUndoNote: ((InlineNote) -> Void)?
    public var onDismissNote: ((InlineNote) -> Void)?

    // Exposed Controls & Views
    public let payoffCanvasView: StrategyPayoffCanvasView
    public let pricePickControl: KeelSegmentedControl
    public let tifControl: KeelSegmentedControl
    public let clearButton: KeelButton
    public let reviewButton: KeelButton
    public private(set) var noteBarView: KeelNoteBarView?

    private let scrollView = KeelScrollView()
    private let documentView: StrategyDocumentView
    /// The order part: price, time in force, Clear and Review. It stands at the foot of the pane, so that another leg does not move it
    /// (`REH-V28`); in a pane too low for both it comes at the end of what scrolls.
    private let footView: StrategyDocumentView
    /// What the legs and the payoff keep at least before the order part gives up its place at the foot.
    private static let leastScrolledHeight: CGFloat = 200
    private let netInputField: NetLimitFieldView
    /// What the user typed last, before the model read it.
    private var typedNetText = ""

    public init(
        builder: StrategyBuilderViewModel,
        localizer: Localizer = .english,
        undoButtonTitle: String = Localizer.english.string("phrase.undo"),
        dismissAccessibilityLabel: String = Localizer.english.string("a11y.dismiss"),
        theme: KeelTheme = .default
    ) {
        self.builder = builder
        self.localizer = localizer
        self.undoButtonTitle = undoButtonTitle
        self.dismissAccessibilityLabel = dismissAccessibilityLabel
        self.theme = theme

        self.payoffCanvasView = StrategyPayoffCanvasView(
            expectedMoveLegendText: localizer.string("options.ui.expectedMoveLegend"),
            theme: theme
        )
        self.pricePickControl = KeelSegmentedControl(
            segments: [],
            visualStyle: .content,
            size: .small,
            theme: theme
        )
        self.tifControl = KeelSegmentedControl(
            segments: [],
            visualStyle: .content,
            size: .small,
            theme: theme
        )
        self.clearButton = KeelButton(
            title: localizer.string("options.ui.clear"),
            role: .standard,
            size: .medium,
            theme: theme
        )
        self.reviewButton = KeelButton(
            title: localizer.string("options.ui.review"),
            role: .primary,
            size: .medium,
            theme: theme
        )
        self.netInputField = NetLimitFieldView(theme: theme)
        self.documentView = StrategyDocumentView(theme: theme)
        self.footView = StrategyDocumentView(theme: theme)

        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        addSubview(scrollView)

        documentView.addSubview(payoffCanvasView)
        addSubview(footView)
        footView.addSubview(netInputField)
        footView.addSubview(pricePickControl)
        footView.addSubview(tifControl)
        footView.addSubview(clearButton)
        footView.addSubview(reviewButton)

        wireInternalCallbacks()
        refreshAllControls()

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("options.ui.strategy"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func update(builder nextBuilder: StrategyBuilderViewModel, localizer nextLocalizer: Localizer? = nil) {
        // The strategy first: new words draw the controls at once, and they must not show the strategy of before.
        self.builder = nextBuilder
        if let nextLocalizer {
            self.localizer = nextLocalizer
        } else {
            refreshAllControls()
        }
    }

    // MARK: - Programmatic Test Helpers

    @discardableResult
    public func selectTemplate(_ id: StrategyTemplateId) -> Bool {
        guard let chip = builder.templates.first(where: { $0.id == id }),
              chip.disabledReason == nil else {
            return false
        }
        onSelectTemplate?(id)
        return true
    }

    public func setNetLimitText(_ text: String, commit: Bool = true) {
        netInputField.stringValue = text
        onNetTextChanged?(text)
        if commit {
            onNetTextCommitted?()
        }
    }

    // MARK: - Internal Wiring & Refresh

    private func wireInternalCallbacks() {
        documentView.onSelectTemplate = { [weak self] id in
            self?.onSelectTemplate?(id)
        }
        documentView.onFlipLeg = { [weak self] id in
            self?.onFlipLeg?(id)
        }
        documentView.onIncreaseLeg = { [weak self] id in
            self?.onIncreaseLeg?(id)
        }
        documentView.onDecreaseLeg = { [weak self] id in
            self?.onDecreaseLeg?(id)
        }
        documentView.onRemoveLeg = { [weak self] id in
            self?.onRemoveLeg?(id)
        }

        payoffCanvasView.onHoverPlotX = { [weak self] x, box in
            self?.onHoverPayoffX?(x, box)
        }

        netInputField.onTextChanged = { [weak self] text in
            self?.typedNetText = text
            self?.onNetTextChanged?(text)
        }
        netInputField.onCommit = { [weak self] in
            self?.onNetTextCommitted?()
        }
        netInputField.onSpecialKey = { [weak self] event in
            self?.onNetKeyEvent?(event)
        }

        pricePickControl.onSelect = { [weak self] raw in
            if let pick = StrategyPricePick(rawValue: raw) {
                self?.onPickPrice?(pick)
            }
        }
        tifControl.onSelect = { [weak self] raw in
            if let tif = TimeInForce(rawValue: raw) {
                self?.onSelectTimeInForce?(tif)
            }
        }

        clearButton.onAction = { [weak self] in
            self?.onClear?()
        }
        reviewButton.onAction = { [weak self] in
            self?.onReview?()
        }
    }

    private func syncNoteBar() {
        guard let note = inlineNote else {
            noteBarView?.removeFromSuperview()
            noteBarView = nil
            return
        }
        let tone: KeelNoteTone
        switch note.kind {
        case .info: tone = .neutral
        case .warning: tone = .warning
        case .error: tone = .error
        }
        let model = KeelNoteBarModel(
            text: note.text,
            tone: tone,
            leadingSymbolName: note.kind == .warning ? "exclamationmark.triangle" : nil,
            undoTitle: note.canUndo ? undoButtonTitle : nil,
            dismissAccessibilityLabel: dismissAccessibilityLabel
        )
        if let existing = noteBarView {
            existing.model = model
            existing.onUndo = { [weak self] in self?.onUndoNote?(note) }
            existing.onDismiss = { [weak self] in self?.onDismissNote?(note) }
        } else {
            let bar = KeelNoteBarView(
                model: model,
                theme: theme,
                onUndo: { [weak self] in self?.onUndoNote?(note) },
                onDismiss: { [weak self] in self?.onDismissNote?(note) }
            )
            (builder.hasLegs ? footView : documentView).addSubview(bar)
            noteBarView = bar
        }
    }

    private func refreshAllControls() {
        setAccessibilityLabel(localizer.string("options.ui.strategy"))
        payoffCanvasView.expectedMoveLegendText = localizer.string("options.ui.expectedMoveLegend")

        let hasLegs = builder.hasLegs
        payoffCanvasView.isHidden = !hasLegs
        netInputField.isHidden = !hasLegs
        pricePickControl.isHidden = !hasLegs
        tifControl.isHidden = !hasLegs
        clearButton.isHidden = !hasLegs
        reviewButton.isHidden = !hasLegs

        clearButton.title = localizer.string("options.ui.clear")
        clearButton.isEnabled = (builder.clearDisabledReason == nil)
        clearButton.disabledReason = builder.clearDisabledReason

        reviewButton.title = localizer.string("options.ui.review")
        reviewButton.isEnabled = (builder.reviewDisabledReason == nil)
        reviewButton.disabledReason = builder.reviewDisabledReason

        if hasLegs {
            let netSec = builder.net
            netInputField.accessibilityTitle = localizer.string("options.ui.netPriceLabel")
            netInputField.hasError = (netSec.problem != nil)
            if netInputField.isEditing {
                if builder.draft.netText != typedNetText { netInputField.replaceTyped(with: netSec.fieldText) }
            } else {
                netInputField.stringValue = netSec.fieldText
            }

            pricePickControl.setAccessibilityLabel(localizer.string("a11y.group.pricePick"))
            pricePickControl.segments = netSec.buttons.map { btn in
                KeelSegmentItem(
                    id: btn.id.rawValue,
                    title: btn.title,
                    toolTip: btn.help,
                    isEnabled: btn.disabledReason == nil,
                    disabledReason: btn.disabledReason
                )
            }
            pricePickControl.selectedId = netSec.buttons.first(where: \.isSelected)?.id.rawValue

            tifControl.setAccessibilityLabel(localizer.string("options.ui.timeInForce"))
            tifControl.segments = netSec.timesInForce.map { opt in
                KeelSegmentItem(
                    id: opt.id,
                    title: opt.title,
                    toolTip: builder.timeInForceHelp(opt.id),
                    isEnabled: opt.disabledReason == nil,
                    disabledReason: opt.disabledReason
                )
            }
            tifControl.selectedId = netSec.timesInForce.first(where: \.isSelected)?.id
        }

        documentView.configure(
            builder: builder,
            localizer: localizer
        )
        footView.configure(builder: builder, localizer: localizer)
        relayoutDocument()
    }

    override public func layout() {
        super.layout()
        relayoutDocument()
    }

    private func relayoutDocument() {
        let hasLegs = builder.hasLegs
        footView.isHidden = !hasLegs
        let paneW = bounds.width > 0 ? bounds.width : Self.paneWidth
        let footH = hasLegs ? layOutFoot(width: paneW) : 0
        // Above the order part: what comes and goes there moves no + and no - of a leg from under the pointer (`PRF-strategies-2`, A122).
        if let noteBarView, noteBarView.superview !== (hasLegs ? footView : documentView) { (hasLegs ? footView : documentView).addSubview(noteBarView) }
        let isPinned = hasLegs && bounds.height - footH >= Self.leastScrolledHeight
        let place: NSView = isPinned || !hasLegs ? self : documentView
        if footView.superview !== place { place.addSubview(footView) }
        footView.hasTopLine = isPinned
        scrollView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - (isPinned ? footH : 0))
        if isPinned { footView.frame = CGRect(x: 0, y: bounds.height - footH, width: paneW, height: footH) }
        scrollView.fitDocument { offered in
            let width = offered > 0 ? offered : Self.paneWidth
            let end = layOutDocument(width: width)
            guard hasLegs, !isPinned else { return end }
            let height = layOutFoot(width: width)
            footView.frame = CGRect(x: 0, y: end, width: width, height: height)
            return end + height
        }
    }

    /// Places everything in `width` and returns the height it needs.
    private func layOutDocument(width: CGFloat) -> CGFloat {
        // Cards stand 10 from the edges, everything else 12.
        let padX: CGFloat = 10
        let cardW = width - padX * 2
        let sideX: CGFloat = 12
        let sideW = width - sideX * 2
        let gap: CGFloat = 6
        let cardGap: CGFloat = 16
        var y: CGFloat = 8

        // 1. Header (`Strategy` + name + leg count)
        let headerRect = CGRect(x: 14, y: y, width: width - 28, height: 24)
        y += 24 + gap

        // 2. Inline Undo note (`options.<sym>`), as wide as the pane; beside legs it stands in the foot
        if let noteBar = noteBarView, !builder.hasLegs {
            noteBar.frame = CGRect(x: 0, y: y, width: width, height: 28)
            y += 28 + gap
        }

        // 3. 6 Template chips (flow-wrapped)
        var chipX = sideX
        var chipY = y
        let chipH: CGFloat = 22
        let chipGap: CGFloat = 6
        var templateRects: [(chip: StrategyTemplateChip, rect: CGRect)] = []
        for tpl in builder.templates {
            let w = min(sideW, ceil(KeelTypography.measureSingleLine(tpl.title, font: StrategyDocumentView.chipFont).width + 18))
            if chipX + w > sideX + sideW && chipX > sideX {
                chipX = sideX
                chipY += chipH + chipGap
            }
            let r = CGRect(x: chipX, y: chipY, width: w, height: chipH)
            templateRects.append((tpl, r))
            chipX += w + chipGap
        }
        if !templateRects.isEmpty {
            y = chipY + chipH + gap
        }

        guard builder.hasLegs else {
            let emptyRect = CGRect(
                x: 16, y: y + 10, width: width - 32,
                height: OptionsLook.height(of: builder.emptyText, .sentence, width: width - 32)
            )
            documentView.applyLayout(
                StrategyDocumentView.LayoutSnapshot(
                    headerRect: headerRect,
                    templateRects: templateRects,
                    emptyTextRect: emptyRect,
                    legsCardRect: nil,
                    legRowLayouts: [],
                    heldSharesRect: nil,
                    figuresCardRect: nil,
                    figureTiles: [],
                    warningBoxes: [],
                    netCardRect: nil,
                    netLayout: nil,
                    blockedReasonRect: nil
                )
            )
            return emptyRect.maxY + 16
        }

        // 4. Legs Card (`.gbox.op-legs`)
        let legRows = builder.legRows
        let legRowH: CGFloat = 28
        var legCursorY = y + 2
        var legLayouts: [StrategyDocumentView.LegRowLayout] = []
        let legFont = StrategyDocumentView.legFont

        for leg in legRows {
            let rowR = CGRect(x: padX, y: legCursorY, width: cardW, height: legRowH)
            let sideW = max(36, ceil(KeelTypography.measureSingleLine(leg.sideTitle, font: OptionsLook.buttonFont).width + 10))
            let sideR = CGRect(x: rowR.minX + 8, y: rowR.midY - 10, width: sideW, height: 20)
            let minusR = CGRect(x: sideR.maxX + 5, y: rowR.midY - 10, width: 20, height: 20)
            let qtyW = max(22, ceil(KeelTypography.measureSingleLine(leg.quantityText, font: legFont).width))
            let qtyR = CGRect(x: minusR.maxX + 2, y: rowR.minY, width: qtyW, height: rowR.height)
            let plusR = CGRect(x: qtyR.maxX + 2, y: rowR.midY - 10, width: 20, height: 20)
            let removeR = CGRect(x: rowR.maxX - 26, y: rowR.midY - 10, width: 20, height: 20)
            let priceW = max(34, ceil(KeelTypography.measureSingleLine(leg.priceText, font: legFont).width + 1))
            let priceR = CGRect(x: removeR.minX - 5 - priceW, y: rowR.minY, width: priceW, height: rowR.height)
            let nameX = plusR.maxX + 5
            let tagW = leg.isDelayed ? OptionsLook.tagWidth(StrategyDocumentView.delayedTag) + 4 : 0
            let nameR = CGRect(x: nameX, y: rowR.minY, width: max(20, priceR.minX - 5 - tagW - nameX), height: rowR.height)

            legLayouts.append(
                StrategyDocumentView.LegRowLayout(
                    leg: leg,
                    rowRect: rowR,
                    sideButtonRect: sideR,
                    minusButtonRect: minusR,
                    quantityRect: qtyR,
                    plusButtonRect: plusR,
                    nameRect: nameR,
                    shownName: Self.name(of: leg, room: nameR.width),
                    priceRect: priceR,
                    removeButtonRect: removeR
                )
            )
            legCursorY += legRowH
        }

        var heldRect: CGRect?
        if let held = builder.heldSharesText, !held.isEmpty {
            let hr = CGRect(x: padX + 10, y: legCursorY + 2, width: cardW - 20, height: 16)
            heldRect = hr
            legCursorY = hr.maxY + 4
        }
        let legsCardRect = CGRect(x: padX, y: y, width: cardW, height: legCursorY + 2 - y)
        y = legsCardRect.maxY + cardGap

        // 5. Payoff Canvas Card (`.gbox.op-pay`)
        payoffCanvasView.frame = CGRect(x: padX, y: y, width: cardW, height: StrategyPayoffCanvasView.preferredHeight)
        payoffCanvasView.section = builder.payoff(in: payoffCanvasView.currentPlotBox)
        y = payoffCanvasView.frame.maxY + cardGap

        // 6. 9 Risk / Greek Figures Grid (`.gbox.op-figs`, 3 columns)
        let figs = builder.figures
        let colGap: CGFloat = 6
        let figInnerW = cardW - 20
        let colW = floor((figInnerW - colGap * 2) / 3.0)
        var figY = y + 6
        var figureTiles: [(figure: StrategyFigure, labelRect: CGRect, valueRect: CGRect)] = []

        // A row is as high as its highest figure; every value stands right under its own name.
        for rowStart in stride(from: 0, to: figs.count, by: 3) {
            var rowH: CGFloat = 0
            for (col, figure) in figs[rowStart..<min(rowStart + 3, figs.count)].enumerated() {
                let fx = padX + 10 + CGFloat(col) * (colW + colGap)
                let nameH = OptionsLook.height(of: figure.label, .name, width: colW)
                let valueH = OptionsLook.height(of: figure.value, .value, width: colW)
                figureTiles.append((
                    figure, CGRect(x: fx, y: figY, width: colW, height: nameH),
                    CGRect(x: fx, y: figY + nameH + 1, width: colW, height: valueH)
                ))
                rowH = max(rowH, nameH + 1 + valueH)
            }
            figY += rowH + 6
        }
        let figuresCardRect = CGRect(x: padX, y: y, width: cardW, height: max(36, figY - y))
        y = figuresCardRect.maxY

        // 7. Warnings (`.op-warns`)
        var warningBoxes: [(text: String, boxRect: CGRect, textRect: CGRect)] = []
        for warn in builder.warnings {
            let textW = max(60, sideW - 35)
            let th = OptionsLook.height(of: warn, .note, width: textW)
            let boxR = CGRect(x: sideX, y: y + (warningBoxes.isEmpty ? gap : 4), width: sideW, height: th + 10)
            warningBoxes.append((warn, boxR, CGRect(x: sideX + 27, y: boxR.minY + 5, width: textW, height: th)))
            y = boxR.maxY
        }
        y += cardGap

        documentView.applyLayout(
            StrategyDocumentView.LayoutSnapshot(
                headerRect: headerRect,
                templateRects: templateRects,
                emptyTextRect: nil,
                legsCardRect: legsCardRect,
                legRowLayouts: legLayouts,
                heldSharesRect: heldRect,
                figuresCardRect: figuresCardRect,
                figureTiles: figureTiles,
                warningBoxes: warningBoxes,
                netCardRect: nil,
                netLayout: nil,
                blockedReasonRect: nil
            )
        )
        return y
    }

    /// Places the order part in `width` and returns the height it needs. What is said about the order comes and goes, and it stands above
    /// the controls: measured from the foot, these are always in the same place.
    private func layOutFoot(width: CGFloat) -> CGFloat {
        let padX: CGFloat = 10
        let cardW = width - padX * 2
        let sideX: CGFloat = 12
        let sideW = width - sideX * 2
        let gap: CGFloat = 6
        var y: CGFloat = 10
        if let noteBarView {
            noteBarView.frame = CGRect(x: 0, y: 4, width: width, height: 28)
            y = noteBarView.frame.maxY + gap
        }

        var blockedRect: CGRect?
        if !builder.environment.gate.isAllowed {
            let bh = OptionsLook.height(of: builder.environment.gate.reason, .note, width: sideW)
            let rect = CGRect(x: sideX, y: y, width: sideW, height: bh)
            blockedRect = rect
            y = rect.maxY + gap
        }

        // 8. Net Price, Bid|Mid|Ask, Model IV, TIF, Hours, Margin (`.gbox.op-net`)
        let netSec = builder.net
        let netStartY = y
        var ny = netStartY + 6

        let innerX = padX + 10, innerW = cardW - 20, lineGap: CGFloat = 5
        let picks = pricePickControl.intrinsicContentSize
        // Longer words beside a scroller that always shows: the names of the lines give way before a price is cut off.
        let namesW = [netSec.label, localizer.string("options.ui.timeInForce")]
            .map { ceil(KeelTypography.measureSingleLine($0, font: StrategyDocumentView.labelFont).width) + 1 }.max() ?? 86
        let labelColW = max(min(86, namesW), min(86, innerW - 8 - 72 - 8 - picks.width))

        /// The next line of the card, as high as its text needs.
        func line(_ text: String?, height: CGFloat? = nil) -> CGRect? {
            guard let text, !text.isEmpty else { return nil }
            let rect = CGRect(x: innerX, y: ny, width: innerW, height: height ?? OptionsLook.height(of: text, .note, width: innerW))
            ny = rect.maxY + lineGap
            return rect
        }
        let markRect = netSec.mark.map { text in
            let rect = CGRect(x: innerX, y: ny, width: min(innerW, OptionsLook.tagWidth(text)), height: OptionsLook.tagHeight)
            ny = rect.maxY + lineGap
            return rect
        }
        let unitsRect = line(netSec.unitsText)
        let modelRect = line(netSec.modelText) ?? .zero
        let impliedRect = line(netSec.impliedText)
        let hoursRect = line(builder.hoursText) ?? .zero
        let marginRect = line(builder.marginText) ?? .zero
        let problemRect = line(netSec.problem, height: 14)
        ny += 2

        let netLabelRect = CGRect(x: innerX, y: ny, width: labelColW, height: 24)
        netInputField.frame = CGRect(x: netLabelRect.maxX + 8, y: ny, width: 72, height: 24)
            .insetBy(dx: -NetLimitFieldView.ringRoom, dy: -NetLimitFieldView.ringRoom)
        let picksX = netLabelRect.maxX + 8 + 72 + 8
        pricePickControl.frame = CGRect(
            x: picksX, y: ny + (24 - picks.height) * 0.5, width: min(picks.width, padX + cardW - 10 - picksX), height: picks.height
        )
        ny += 24 + lineGap

        let tifLabelRect = CGRect(x: innerX, y: ny, width: labelColW, height: 24)
        let tifs = tifControl.intrinsicContentSize
        tifControl.frame = CGRect(x: tifLabelRect.maxX + 8, y: ny + (24 - tifs.height) * 0.5, width: tifs.width, height: tifs.height)
        ny += 24 + 6

        let netCardRect = CGRect(x: padX, y: netStartY, width: cardW, height: ny - netStartY)
        y = netCardRect.maxY + gap

        // 9. Footer (`Clear` / `Review…`)
        let clearSize = clearButton.intrinsicContentSize
        let reviewSize = reviewButton.intrinsicContentSize
        clearButton.frame = CGRect(x: sideX, y: y, width: max(58, clearSize.width), height: clearSize.height)
        let rvW = max(78, reviewSize.width)
        reviewButton.frame = CGRect(x: sideX + sideW - rvW, y: y, width: rvW, height: reviewSize.height)
        y += clearSize.height

        footView.applyLayout(
            StrategyDocumentView.LayoutSnapshot(
                headerRect: nil,
                templateRects: [],
                emptyTextRect: nil,
                legsCardRect: nil,
                legRowLayouts: [],
                heldSharesRect: nil,
                figuresCardRect: nil,
                figureTiles: [],
                warningBoxes: [],
                netCardRect: netCardRect,
                netLayout: StrategyDocumentView.NetCardLayout(
                    netLabel: netSec.label,
                    netLabelRect: netLabelRect,
                    problemText: netSec.problem,
                    problemRect: problemRect,
                    mark: netSec.mark,
                    markHelp: netSec.markHelp,
                    markRect: markRect,
                    unitsText: netSec.unitsText,
                    unitsRect: unitsRect,
                    modelText: netSec.modelText,
                    modelRect: modelRect,
                    impliedText: netSec.impliedText,
                    impliedRect: impliedRect,
                    tifLabel: localizer.string("options.ui.timeInForce"),
                    tifLabelRect: tifLabelRect,
                    hoursText: builder.hoursText,
                    hoursHelp: builder.hoursHelp,
                    hoursRect: hoursRect,
                    marginText: builder.marginText,
                    marginRect: marginRect
                ),
                blockedReasonRect: blockedRect
            )
        )

        return y + 12
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        // The hairline between the chain and the pane (`.op-side { box-shadow: inset .5px 0 0 var(--line) }`)
        let borderX: CGFloat = 0
        theme.line.setFill()
        CGRect(x: borderX, y: 0, width: 0.5, height: bounds.height).fill()
    }
}

// MARK: - Compact Net Price Field (`72 × 24 pt`)

@MainActor
private final class NetLimitFieldView: KeelFlippedView, NSTextFieldDelegate {
    /// Room around the field of 72 x 24 for the ring that shows the keyboard.
    static let ringRoom: CGFloat = 3

    var hasError: Bool = false {
        didSet { needsDisplay = true }
    }

    var accessibilityTitle: String = "" {
        didSet { textField.setSpokenName(accessibilityTitle) }
    }

    var stringValue: String {
        get { textField.stringValue }
        set {
            if textField.stringValue != newValue {
                textField.stringValue = newValue
                needsDisplay = true
            }
        }
    }

    var isEditing: Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.delegate as AnyObject? === textField
    }

    var onTextChanged: ((String) -> Void)?
    var onCommit: (() -> Void)?
    var onSpecialKey: ((KeyInputEvent) -> Void)?

    private var theme: KeelTheme
    private let textField = FocusReportingTextField()

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)

        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.usesSingleLineMode = true
        textField.alignment = .right
        textField.delegate = self
        addSubview(textField)

        textField.onFocus = { [weak self] in self?.needsDisplay = true }
        applyTheme(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func applyTheme(_ next: KeelTheme) {
        self.theme = next
        textField.font = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        textField.textColor = next.text
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let field = bounds.insetBy(dx: Self.ringRoom, dy: Self.ringRoom)
        guard field.width > 14, field.height > 8 else {
            textField.frame = .zero
            return
        }
        textField.frame = field.insetBy(dx: 5, dy: 4)
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(textField.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        needsDisplay = true
        onCommit?()
    }

    /// Up and Down change the price by a cent, with Shift by ten; Return opens the review. The field asks its delegate.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let key: ShortcutKey
        var modifiers: KeyModifiers = []
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)): key = .arrowUp
        case #selector(NSResponder.moveDown(_:)): key = .arrowDown
        case #selector(NSResponder.moveUpAndModifySelection(_:)): (key, modifiers) = (.arrowUp, [.shift])
        case #selector(NSResponder.moveDownAndModifySelection(_:)): (key, modifiers) = (.arrowDown, [.shift])
        case #selector(NSResponder.insertNewline(_:)): key = .return
        default: return false
        }
        onSpecialKey?(KeyInputEvent(key: key, modifiers: modifiers, isEditingText: true))
        return true
    }

    /// The model changed the text that is being typed: a word became its price, or a key moved it.
    func replaceTyped(with text: String) {
        guard textField.stringValue != text else { return }
        textField.stringValue = text
        textField.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    override func draw(_ dirtyRect: NSRect) {
        let field = bounds.insetBy(dx: Self.ringRoom, dy: Self.ringRoom)
        if isEditing {
            KeelDrawing.strokeRoundedRect(bounds, radius: 6 + Self.ringRoom, lineWidth: Self.ringRoom, color: theme.focusRing)
        }
        KeelDrawing.fillRoundedRect(field, radius: 6, color: theme.controlSubtleFill)
        if hasError {
            KeelDrawing.strokeRoundedRect(field, radius: 6, lineWidth: 1, color: theme.dangerFill)
        } else {
            OptionsLook.drawEdge(of: field, radius: 6, theme: theme)
        }
    }
}

/// A text field that tells when the keyboard comes to it, so that its ring is drawn before the first letter.
@MainActor
private final class FocusReportingTextField: NSTextField {
    var onFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}

// MARK: - Strategy Builder Scroll Document Canvas

extension StrategyBuilderView {
    /// The name of a leg, short where the whole one would lose its last word: call or put (`PRF-chain-6`).
    static func name(of leg: StrategyLegRow, room: CGFloat) -> String {
        KeelTypography.measureSingleLine(leg.nameText, font: StrategyDocumentView.legFont).width <= room ? leg.nameText : leg.shortNameText
    }
}

@MainActor
private final class StrategyDocumentView: KeelFlippedView, KeelThemeable {
    struct LegRowLayout {
        let leg: StrategyLegRow
        let rowRect: CGRect
        let sideButtonRect: CGRect
        let minusButtonRect: CGRect
        let quantityRect: CGRect
        let plusButtonRect: CGRect
        let nameRect: CGRect
        /// The whole name, or the short one where the whole one would lose its last word: call or put.
        let shownName: String
        let priceRect: CGRect
        let removeButtonRect: CGRect
    }

    /// The short tag that the lists have for a delayed price.
    static let delayedTag = "D"

    struct NetCardLayout {
        let netLabel: String
        let netLabelRect: CGRect
        let problemText: String?
        let problemRect: CGRect?
        let mark: String?
        let markHelp: String?
        let markRect: CGRect?
        let unitsText: String?
        let unitsRect: CGRect?
        let modelText: String
        let modelRect: CGRect
        let impliedText: String?
        let impliedRect: CGRect?
        let tifLabel: String
        let tifLabelRect: CGRect
        let hoursText: String
        let hoursHelp: String
        let hoursRect: CGRect
        let marginText: String
        let marginRect: CGRect
    }

    struct LayoutSnapshot {
        let headerRect: CGRect?
        let templateRects: [(chip: StrategyTemplateChip, rect: CGRect)]
        let emptyTextRect: CGRect?
        let legsCardRect: CGRect?
        let legRowLayouts: [LegRowLayout]
        let heldSharesRect: CGRect?
        let figuresCardRect: CGRect?
        let figureTiles: [(figure: StrategyFigure, labelRect: CGRect, valueRect: CGRect)]
        let warningBoxes: [(text: String, boxRect: CGRect, textRect: CGRect)]
        let netCardRect: CGRect?
        let netLayout: NetCardLayout?
        let blockedReasonRect: CGRect?
    }

    enum HoverTarget: Equatable {
        case template(StrategyTemplateId)
        case legSide(String)
        case legMinus(String)
        case legPlus(String)
        case legRemove(String)
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }
    /// The hairline above the part that stands at the foot.
    var hasTopLine = false {
        didSet { needsDisplay = true }
    }

    var onSelectTemplate: ((StrategyTemplateId) -> Void)?
    var onFlipLeg: ((String) -> Void)?
    var onIncreaseLeg: ((String) -> Void)?
    var onDecreaseLeg: ((String) -> Void)?
    var onRemoveLeg: ((String) -> Void)?

    static let chipFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
    static let labelFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
    static let legFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)

    private var builder: StrategyBuilderViewModel?
    private var localizer: Localizer = .english
    private var snapshot: LayoutSnapshot?
    private var hoverTarget: HoverTarget?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(builder: StrategyBuilderViewModel, localizer: Localizer) {
        self.builder = builder
        self.localizer = localizer
        needsDisplay = true
    }

    func applyLayout(_ snapshot: LayoutSnapshot) {
        self.snapshot = snapshot
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func hitTestInteractive(_ pt: CGPoint) -> (hover: HoverTarget?, tip: String?, action: (() -> Void)?) {
        guard let snap = snapshot else { return (nil, nil, nil) }

        for item in snap.templateRects where item.rect.contains(pt) {
            let chip = item.chip
            let enabled = (chip.disabledReason == nil)
            let tip = chip.disabledReason ?? chip.help
            return (
                enabled ? .template(chip.id) : nil,
                tip,
                enabled ? { [weak self] in self?.onSelectTemplate?(chip.id) } : nil
            )
        }

        for row in snap.legRowLayouts where row.rowRect.contains(pt) {
            let leg = row.leg
            if row.sideButtonRect.contains(pt) {
                let canFlip = (leg.flipDisabledReason == nil)
                let flipTip = leg.flipDisabledReason
                    ?? localizer.string(leg.side == .buy ? "options.ui.switchToSell" : "options.ui.switchToBuy")
                return (
                    canFlip ? .legSide(leg.id) : nil,
                    flipTip,
                    canFlip ? { [weak self] in self?.onFlipLeg?(leg.id) } : nil
                )
            }
            if row.minusButtonRect.contains(pt) {
                return (
                    .legMinus(leg.id),
                    localizer.string("options.ui.decreaseLeg"),
                    { [weak self] in self?.onDecreaseLeg?(leg.id) }
                )
            }
            if row.plusButtonRect.contains(pt) {
                let canPlus = (leg.increaseDisabledReason == nil)
                return (
                    canPlus ? .legPlus(leg.id) : nil,
                    leg.increaseDisabledReason ?? localizer.string("options.ui.increaseLeg"),
                    canPlus ? { [weak self] in self?.onIncreaseLeg?(leg.id) } : nil
                )
            }
            if row.removeButtonRect.contains(pt) {
                return (
                    .legRemove(leg.id),
                    localizer.string("options.ui.removeLeg"),
                    { [weak self] in self?.onRemoveLeg?(leg.id) }
                )
            }
            let marks = [leg.standingHelp, leg.isDelayed ? localizer.string("options.help.delayed") : nil].compactMap(\.self)
            if !marks.isEmpty { return (nil, marks.joined(separator: "\n"), nil) }
        }

        for tile in snap.figureTiles where tile.labelRect.union(tile.valueRect).contains(pt) {
            return (nil, tile.figure.help, nil)
        }
        if let netL = snap.netLayout, let builder {
            if netL.markRect?.contains(pt) == true { return (nil, netL.markHelp, nil) }
            if netL.hoursRect.contains(pt) { return (nil, netL.hoursHelp, nil) }
            if netL.modelRect.contains(pt) { return (nil, builder.modelHelp, nil) }
            if netL.marginRect.contains(pt) { return (nil, builder.marginHelp, nil) }
        }
        return (nil, nil, nil)
    }

    override func accessibilityChildren() -> [Any]? {
        var children = super.accessibilityChildren() ?? []
        guard let builder, let snap = snapshot else { return children }
        func help(at rect: CGRect) -> String {
            hitTestInteractive(CGPoint(x: rect.midX, y: rect.midY)).tip ?? ""
        }
        func element(_ label: String, _ rect: CGRect, value: String? = nil, isSelected: Bool = false) {
            guard !label.isEmpty else { return }
            var press: (@MainActor () -> Void)?
            if let action = hitTestInteractive(CGPoint(x: rect.midX, y: rect.midY)).action { press = { action() } }
            let made = PageAccessibilityElement.make(
                label: label, value: value, rect: rect, in: self, isSelected: isSelected, onPress: press
            )
            if press == nil { made.setAccessibilityHelp(help(at: rect)) }
            children.append(made)
        }
        if let headerRect = snap.headerRect {
            element([localizer.string("options.ui.strategy"), builder.name, builder.countText].filter { !$0.isEmpty }.spokenList(), headerRect)
        }
        for item in snap.templateRects {
            let reason = item.chip.disabledReason.map { ", \($0)" } ?? ""
            element(item.chip.title + reason, item.rect, isSelected: item.chip.isSelected)
        }
        for row in snap.legRowLayouts {
            let name = "\(row.leg.sideTitle) \(row.leg.quantityText) \(row.leg.nameText)"
            let marks = [row.leg.isDelayed ? localizer.string("phrase.delayed") : nil, row.leg.standingHelp].compactMap(\.self)
            element(([name, row.leg.priceText] + marks).spokenList(), row.nameRect)
            for rect in [row.sideButtonRect, row.minusButtonRect, row.plusButtonRect, row.removeButtonRect] {
                element([help(at: rect), name].spokenList(), rect)
            }
        }
        for tile in snap.figureTiles {
            element("\(tile.figure.label) \(tile.figure.value)", tile.labelRect.union(tile.valueRect))
        }
        for warning in snap.warningBoxes {
            element(warning.text, warning.boxRect)
        }
        if let net = snap.netLayout {
            element(net.problemText ?? "", net.problemRect ?? .zero)
            // The sentence begins with the mark, except for `Delayed`.
            let isSaid = net.mark.map { net.markHelp?.hasPrefix($0) == true } ?? true
            element([isSaid ? nil : net.mark, net.markHelp].compactMap(\.self).joined(separator: ", "), net.markRect ?? .zero)
            element(net.modelText, net.modelRect)
            element(net.impliedText ?? "", net.impliedRect ?? .zero)
            element(net.hoursText, net.hoursRect)
            element(net.marginText, net.marginRect)
        }
        return children
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestInteractive(pt)
        toolTip = hit.tip
        if hit.hover != hoverTarget {
            hoverTarget = hit.hover
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
        if hoverTarget != nil {
            hoverTarget = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestInteractive(pt)
        if let action = hit.action {
            action()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        // The hairline goes on inside the document, which covers it.
        let borderX: CGFloat = 0
        theme.line.setFill()
        CGRect(x: borderX, y: 0, width: 0.5, height: bounds.height).fill()

        if hasTopLine { CGRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill() }

        guard let builder, let snap = snapshot else { return }
        if let headerRect = snap.headerRect { drawHeader(of: builder, in: headerRect) }

        // 2. Template capsule chips (`.op-tpls`)
        for item in snap.templateRects {
            let chip = item.chip
            let r = item.rect
            let radius = r.height * 0.5
            let fill = chip.isSelected ? theme.selectionSoft
                : hoverTarget == .template(chip.id) ? theme.controlFill : theme.controlSubtleFill
            KeelDrawing.fillRoundedRect(r, radius: radius, color: fill)
            if chip.isSelected {
                KeelDrawing.strokeRoundedRect(r, radius: radius, lineWidth: 1, color: theme.accent.withAlphaComponent(0.55))
            } else {
                OptionsLook.drawEdge(of: r, radius: radius, theme: theme)
            }
            KeelTypography.drawSingleLine(
                chip.title,
                in: r.insetBy(dx: 8, dy: 0),
                font: Self.chipFont,
                color: theme.text.withAlphaComponent(chip.disabledReason == nil || chip.isSelected ? 1 : 0.45),
                alignment: .center
            )
        }

        // 3. Empty state
        if let emptyR = snap.emptyTextRect {
            OptionsLook.draw(builder.emptyText, .sentence, in: emptyR, color: theme.muted)
            return
        }

        // 4. Legs Card (`.gbox.op-legs`)
        if let legsCard = snap.legsCardRect {
            OptionsLook.drawCard(legsCard, theme: theme)
            let legFont = Self.legFont

            for row in snap.legRowLayouts {
                let leg = row.leg
                let canFlip = (leg.flipDisabledReason == nil)
                OptionsLook.drawButton(
                    leg.sideTitle, in: row.sideButtonRect, isHovered: hoverTarget == .legSide(leg.id),
                    ink: canFlip && leg.side == .sell ? theme.fall : theme.rise, theme: theme
                )

                // Minus stepper button
                OptionsLook.drawButton(nil, in: row.minusButtonRect, isHovered: hoverTarget == .legMinus(leg.id), theme: theme)
                drawMinusGlyph(in: row.minusButtonRect, color: theme.text)

                // Quantity
                KeelTypography.drawSingleLine(
                    leg.quantityText,
                    in: row.quantityRect,
                    font: legFont,
                    color: theme.text,
                    alignment: .center
                )

                // Plus stepper button
                let canPlus = (leg.increaseDisabledReason == nil)
                OptionsLook.drawButton(nil, in: row.plusButtonRect, isHovered: hoverTarget == .legPlus(leg.id), theme: theme)
                drawPlusGlyph(in: row.plusButtonRect, color: theme.text.withAlphaComponent(canPlus ? 1.0 : 0.40))

                // Name & Price
                KeelTypography.drawSingleLine(row.shownName, in: row.nameRect, font: legFont, color: theme.text, alignment: .left)
                KeelTypography.drawSingleLine(leg.priceText, in: row.priceRect, font: legFont, color: leg.standingHelp == nil ? theme.text : theme.muted, alignment: .right)

                if leg.isDelayed {
                    let width = OptionsLook.tagWidth(Self.delayedTag)
                    OptionsLook.drawTag(
                        Self.delayedTag,
                        in: CGRect(x: row.priceRect.minX - 4 - width, y: row.rowRect.midY - OptionsLook.tagHeight * 0.5, width: width, height: OptionsLook.tagHeight),
                        fill: theme.warningSoft, ink: theme.warning
                    )
                }

                // Remove × button
                if hoverTarget == .legRemove(leg.id) {
                    KeelDrawing.fillRoundedRect(row.removeButtonRect, radius: OptionsLook.buttonRadius, color: theme.hoverOverlay)
                }
                KeelDrawing.drawCross(
                    in: row.removeButtonRect,
                    radius: 3.5,
                    lineWidth: 1,
                    color: theme.text
                )
            }

            if let heldR = snap.heldSharesRect, let heldText = builder.heldSharesText {
                KeelTypography.drawSingleLine(
                    heldText,
                    in: heldR,
                    font: KeelTypography.font(.callout),
                    color: theme.muted,
                    alignment: .left
                )
            }
        }

        // 5. 9 Figures Card (`.gbox.op-figs`)
        if let figsCard = snap.figuresCardRect {
            OptionsLook.drawCard(figsCard, theme: theme)
            for tile in snap.figureTiles {
                OptionsLook.draw(tile.figure.label, .name, in: tile.labelRect, color: theme.muted)
                OptionsLook.draw(tile.figure.value, .value, in: tile.valueRect, color: tile.figure.isStanding ? theme.muted : theme.text)
            }
        }

        // 6. Warnings (`.op-warns`)
        for warn in snap.warningBoxes {
            KeelDrawing.fillRoundedRect(warn.boxRect, radius: 6, color: theme.warningSoft)
            if theme.showBorders || theme.increaseContrast {
                KeelDrawing.strokeRoundedRect(warn.boxRect, radius: 6, lineWidth: 0.75, color: theme.warningFill.withAlphaComponent(0.5))
            }
            let iconR = CGRect(x: warn.boxRect.minX + 8, y: warn.boxRect.minY + 6, width: 13, height: 13)
            KeelDrawing.drawSymbol(named: "exclamationmark.triangle", in: iconR, pointSize: 11, color: theme.warning)
            OptionsLook.draw(warn.text, .note, in: warn.textRect, color: theme.warning)
        }

        // 7. Net Price, Model IV, TIF, Hours, Margin Card (`.gbox.op-net`)
        if let netCard = snap.netCardRect, let netL = snap.netLayout {
            OptionsLook.drawCard(netCard, theme: theme)
            KeelTypography.drawSingleLine(netL.netLabel, in: netL.netLabelRect, font: Self.labelFont, color: theme.muted, alignment: .left)
            KeelTypography.drawSingleLine(netL.tifLabel, in: netL.tifLabelRect, font: Self.labelFont, color: theme.muted, alignment: .left)

            if let rect = netL.problemRect, let problem = netL.problemText {
                KeelTypography.drawSingleLine(
                    problem, in: rect, font: KeelTypography.font(.subheadline), color: theme.danger, alignment: .left
                )
            }
            if let rect = netL.markRect, let mark = netL.mark { OptionsLook.drawTag(mark, in: rect, fill: theme.warningSoft, ink: theme.warning) }
            if let rect = netL.unitsRect, let units = netL.unitsText { OptionsLook.draw(units, .note, in: rect, color: theme.muted) }
            OptionsLook.draw(netL.modelText, .note, in: netL.modelRect, color: theme.muted)
            if let rect = netL.impliedRect, let implied = netL.impliedText {
                OptionsLook.draw(implied, .note, in: rect, color: theme.text)
            }
            OptionsLook.draw(netL.hoursText, .note, in: netL.hoursRect, color: theme.text)
            OptionsLook.draw(netL.marginText, .note, in: netL.marginRect, color: theme.muted)
        }

        // 8. Blocked trade-gate footer caption
        if let blockedR = snap.blockedReasonRect {
            OptionsLook.draw(builder.environment.gate.reason, .note, in: blockedR, color: theme.warning)
        }
    }

    /// `Strategy`, its name and the number of legs.
    private func drawHeader(of builder: StrategyBuilderViewModel, in rect: CGRect) {
        let headTitle = localizer.string("options.ui.strategy")
        let headFont = KeelTypography.font(.headline)
        let nameFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let countFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)

        let headW = KeelTypography.measureSingleLine(headTitle, font: headFont).width
        KeelTypography.drawSingleLine(
            headTitle,
            in: CGRect(x: rect.minX, y: rect.minY, width: headW + 2, height: rect.height),
            font: headFont,
            color: theme.text,
            alignment: .left
        )

        let countW = builder.countText.isEmpty ? 0 : KeelTypography.measureSingleLine(builder.countText, font: countFont).width
        if countW > 0 {
            KeelTypography.drawSingleLine(
                builder.countText,
                in: CGRect(
                    x: rect.maxX - countW - 2,
                    y: rect.minY,
                    width: countW + 2,
                    height: rect.height
                ),
                font: countFont,
                color: theme.muted,
                alignment: .right
            )
        }

        if !builder.name.isEmpty {
            let nameX = rect.minX + headW + 8
            let nameMaxX = rect.maxX - (countW > 0 ? countW + 8 : 0)
            if nameMaxX > nameX {
                KeelTypography.drawSingleLine(
                    builder.name,
                    in: CGRect(x: nameX, y: rect.minY, width: nameMaxX - nameX, height: rect.height),
                    font: nameFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }

    private func drawMinusGlyph(in rect: CGRect, color: NSColor) {
        let p = NSBezierPath()
        p.lineWidth = 1
        p.lineCapStyle = .round
        p.move(to: CGPoint(x: rect.midX - 3.5, y: rect.midY))
        p.line(to: CGPoint(x: rect.midX + 3.5, y: rect.midY))
        color.setStroke()
        p.stroke()
    }

    private func drawPlusGlyph(in rect: CGRect, color: NSColor) {
        let p = NSBezierPath()
        p.lineWidth = 1
        p.lineCapStyle = .round
        p.move(to: CGPoint(x: rect.midX - 3.5, y: rect.midY))
        p.line(to: CGPoint(x: rect.midX + 3.5, y: rect.midY))
        p.move(to: CGPoint(x: rect.midX, y: rect.midY - 3.5))
        p.line(to: CGPoint(x: rect.midX, y: rect.midY + 3.5))
        color.setStroke()
        p.stroke()
    }
}
