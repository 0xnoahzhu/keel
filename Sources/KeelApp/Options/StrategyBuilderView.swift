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
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            documentView.theme = theme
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

    private let scrollView = OptionsScrollView()
    private let documentView: StrategyDocumentView
    private let netInputField: NetLimitFieldView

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

        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        addSubview(scrollView)

        documentView.addSubview(payoffCanvasView)
        documentView.addSubview(netInputField)
        documentView.addSubview(pricePickControl)
        documentView.addSubview(tifControl)
        documentView.addSubview(clearButton)
        documentView.addSubview(reviewButton)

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
        if let nextLocalizer {
            self.localizer = nextLocalizer
        }
        self.builder = nextBuilder
        refreshAllControls()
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
            documentView.addSubview(bar)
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
            if !netInputField.isEditing {
                netInputField.stringValue = netSec.fieldText
            }

            pricePickControl.setAccessibilityLabel(localizer.string("a11y.group.pricePick"))
            pricePickControl.segments = netSec.buttons.map { btn in
                KeelSegmentItem(
                    id: btn.id.rawValue,
                    title: btn.title,
                    toolTip: "\(btn.title): \(btn.priceText)"
                )
            }
            pricePickControl.selectedId = netSec.buttons.first(where: \.isSelected)?.id.rawValue

            tifControl.setAccessibilityLabel(localizer.string("options.ui.timeInForce"))
            tifControl.segments = netSec.timesInForce.map { opt in
                KeelSegmentItem(
                    id: opt.id,
                    title: opt.title,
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
        relayoutDocument()
    }

    override public func layout() {
        super.layout()
        scrollView.frame = bounds
        relayoutDocument()
    }

    private func relayoutDocument() {
        let width = max(260, bounds.width > 0 ? bounds.width : Self.paneWidth)
        let padX: CGFloat = 12
        let cardW = width - padX * 2
        var y: CGFloat = 8

        // 1. Header (`Strategy` + name + leg count)
        let headerRect = CGRect(x: 14, y: y, width: width - 28, height: 24)
        y += 24 + 4

        // 2. Inline Undo note (`options.<sym>`)
        if let noteBar = noteBarView {
            noteBar.frame = CGRect(x: padX, y: y, width: cardW, height: 28)
            y += 28 + 6
        }

        // 3. 6 Template chips (flow-wrapped)
        let chipFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        var chipX = padX
        var chipY = y
        let chipH: CGFloat = 24
        let chipGap: CGFloat = 6
        var templateRects: [(chip: StrategyTemplateChip, rect: CGRect)] = []
        for tpl in builder.templates {
            let w = min(cardW, ceil(KeelTypography.measureSingleLine(tpl.title, font: chipFont).width + 20))
            if chipX + w > width - padX && chipX > padX {
                chipX = padX
                chipY += chipH + chipGap
            }
            let r = CGRect(x: chipX, y: chipY, width: w, height: chipH)
            templateRects.append((tpl, r))
            chipX += w + chipGap
        }
        if !templateRects.isEmpty {
            y = chipY + chipH + 8
        }

        guard builder.hasLegs else {
            let emptyRect = CGRect(x: 16, y: y + 4, width: width - 32, height: 64)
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
            let docH = max(bounds.height, emptyRect.maxY + 16)
            documentView.frame = CGRect(x: 0, y: 0, width: width, height: docH)
            return
        }

        // 4. Legs Card (`.gbox.op-legs`)
        let legRows = builder.legRows
        let legRowH: CGFloat = 28
        var legCursorY = y + 3
        var legLayouts: [StrategyDocumentView.LegRowLayout] = []
        let qtyFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)
        let sideFont = KeelTypography.systemFont(ofSize: 11.5, weight: .semibold, tabularDigits: false)

        for leg in legRows {
            let rowR = CGRect(x: padX, y: legCursorY, width: cardW, height: legRowH)
            let sideW = max(38, ceil(KeelTypography.measureSingleLine(leg.sideTitle, font: sideFont).width + 12))
            let sideR = CGRect(x: rowR.minX + 8, y: rowR.midY - 10, width: sideW, height: 20)
            let minusR = CGRect(x: sideR.maxX + 5, y: rowR.midY - 10, width: 20, height: 20)
            let qtyW = max(24, ceil(KeelTypography.measureSingleLine(leg.quantityText, font: qtyFont).width + 6))
            let qtyR = CGRect(x: minusR.maxX + 2, y: rowR.minY, width: qtyW, height: rowR.height)
            let plusR = CGRect(x: qtyR.maxX + 2, y: rowR.midY - 10, width: 20, height: 20)
            let removeR = CGRect(x: rowR.maxX - 24, y: rowR.midY - 10, width: 20, height: 20)
            let priceW = max(30, ceil(KeelTypography.measureSingleLine(leg.priceText, font: qtyFont).width + 4))
            let priceR = CGRect(x: removeR.minX - 4 - priceW, y: rowR.minY, width: priceW, height: rowR.height)
            let nameX = plusR.maxX + 6
            let nameR = CGRect(x: nameX, y: rowR.minY, width: max(20, priceR.minX - 4 - nameX), height: rowR.height)

            legLayouts.append(
                StrategyDocumentView.LegRowLayout(
                    leg: leg,
                    rowRect: rowR,
                    sideButtonRect: sideR,
                    minusButtonRect: minusR,
                    quantityRect: qtyR,
                    plusButtonRect: plusR,
                    nameRect: nameR,
                    priceRect: priceR,
                    removeButtonRect: removeR
                )
            )
            legCursorY += legRowH
        }

        var heldRect: CGRect?
        if let held = builder.heldSharesText, !held.isEmpty {
            let hr = CGRect(x: padX + 10, y: legCursorY + 1, width: cardW - 20, height: 18)
            heldRect = hr
            legCursorY = hr.maxY + 4
        } else {
            legCursorY += 3
        }
        let legsCardRect = CGRect(x: padX, y: y, width: cardW, height: legCursorY - y)
        y = legsCardRect.maxY + 6

        // 5. Payoff Canvas Card (`.gbox.op-pay`)
        payoffCanvasView.frame = CGRect(x: padX, y: y, width: cardW, height: StrategyPayoffCanvasView.preferredHeight)
        payoffCanvasView.section = builder.payoff(in: payoffCanvasView.currentPlotBox)
        y = payoffCanvasView.frame.maxY + 6

        // 6. 9 Risk / Greek Figures Grid (`.gbox.op-figs`, 3 columns)
        let figs = builder.figures
        let colGap: CGFloat = 6
        let figInnerW = cardW - 20
        let colW = floor((figInnerW - colGap * 2) / 3.0)
        let labelAttrs = KeelTypography.attributes(style: .subheadline, color: theme.muted, lineBreakMode: .byWordWrapping)
        let valAttrs = KeelTypography.attributes(
            style: .body,
            color: theme.text,
            emphasized: true,
            tabularDigits: true,
            lineBreakMode: .byWordWrapping
        )
        var figY = y + 6
        var figureTiles: [(figure: StrategyFigure, labelRect: CGRect, valueRect: CGRect)] = []

        var rowStart = 0
        while rowStart < figs.count {
            let rowEnd = min(rowStart + 3, figs.count)
            var maxLabelH: CGFloat = 14
            var maxValH: CGFloat = 17
            for idx in rowStart..<rowEnd {
                let bound = (figs[idx].label as NSString).boundingRect(
                    with: CGSize(width: max(40, colW), height: 60),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: labelAttrs
                )
                maxLabelH = max(maxLabelH, ceil(bound.height))

                let valBound = (figs[idx].value as NSString).boundingRect(
                    with: CGSize(width: max(40, colW), height: 60),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: valAttrs
                )
                maxValH = max(maxValH, ceil(valBound.height))
            }
            for idx in rowStart..<rowEnd {
                let col = idx - rowStart
                let fx = padX + 10 + CGFloat(col) * (colW + colGap)
                let lr = CGRect(x: fx, y: figY, width: colW, height: maxLabelH)
                let vr = CGRect(x: fx, y: figY + maxLabelH + 1, width: colW, height: maxValH)
                figureTiles.append((figs[idx], lr, vr))
            }
            figY += maxLabelH + 1 + maxValH + 6
            rowStart = rowEnd
        }
        let figuresCardRect = CGRect(x: padX, y: y, width: cardW, height: max(36, figY - y))
        y = figuresCardRect.maxY + 6

        // 7. Warnings (`.op-warns`)
        var warningBoxes: [(text: String, boxRect: CGRect, textRect: CGRect)] = []
        let warnAttrs = KeelTypography.attributes(style: .callout, color: theme.warning, lineBreakMode: .byWordWrapping)
        for warn in builder.warnings {
            let textW = max(60, cardW - 34)
            let bound = (warn as NSString).boundingRect(
                with: CGSize(width: textW, height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: warnAttrs
            )
            let th = max(15, ceil(bound.height))
            let boxR = CGRect(x: padX, y: y, width: cardW, height: th + 10)
            let txtR = CGRect(x: padX + 26, y: y + 5, width: textW, height: th)
            warningBoxes.append((warn, boxR, txtR))
            y = boxR.maxY + 4
        }
        if !warningBoxes.isEmpty {
            y += 2
        }

        // 8. Net Price, Bid|Mid|Ask, Model IV, TIF, Hours, Margin (`.gbox.op-net`)
        let netSec = builder.net
        let netStartY = y
        var ny = netStartY + 6
        let labelColW: CGFloat = 86

        let netLabelRect = CGRect(x: padX + 10, y: ny, width: labelColW, height: 24)
        netInputField.frame = CGRect(x: netLabelRect.maxX + 6, y: ny, width: 72, height: 24)
        let picksX = netInputField.frame.maxX + 6
        let picksW = max(84, padX + cardW - 10 - picksX)
        pricePickControl.frame = CGRect(x: picksX, y: ny + 1, width: picksW, height: 22)
        ny += 24 + 4

        var problemRect: CGRect?
        if let problem = netSec.problem, !problem.isEmpty {
            let pr = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: 16)
            problemRect = pr
            ny += 18
        }

        var unitsRect: CGRect?
        if let units = netSec.unitsText, !units.isEmpty {
            let ur = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: 15)
            unitsRect = ur
            ny += 17
        }

        let modelRect = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: 16)
        ny += 18

        var impliedRect: CGRect?
        if let imp = netSec.impliedText, !imp.isEmpty {
            let ir = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: 16)
            impliedRect = ir
            ny += 18
        }

        let tifLabelRect = CGRect(x: padX + 10, y: ny, width: labelColW, height: 24)
        let tifSegW = min(116, max(84, tifControl.intrinsicContentSize.width))
        tifControl.frame = CGRect(x: tifLabelRect.maxX + 6, y: ny + 1, width: tifSegW, height: 22)
        ny += 24 + 4

        let hoursRect = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: 16)
        ny += 19

        let marginAttrs = KeelTypography.attributes(style: .callout, color: theme.muted, lineBreakMode: .byWordWrapping)
        let marginBound = (builder.marginText as NSString).boundingRect(
            with: CGSize(width: max(80, cardW - 20), height: 120),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: marginAttrs
        )
        let marginH = max(15, ceil(marginBound.height))
        let marginRect = CGRect(x: padX + 10, y: ny, width: cardW - 20, height: marginH)
        ny += marginH + 7

        let netCardRect = CGRect(x: padX, y: netStartY, width: cardW, height: ny - netStartY)
        y = netCardRect.maxY + 8

        // 9. Footer (`Clear` / `Review…`)
        let clearSize = clearButton.intrinsicContentSize
        let reviewSize = reviewButton.intrinsicContentSize
        clearButton.frame = CGRect(x: padX, y: y, width: max(58, clearSize.width), height: 26)
        let rvW = max(84, reviewSize.width)
        reviewButton.frame = CGRect(x: padX + cardW - rvW, y: y, width: rvW, height: 26)
        y += 30

        var blockedRect: CGRect?
        if !builder.environment.gate.isAllowed {
            let reason = builder.environment.gate.reason
            let bound = (reason as NSString).boundingRect(
                with: CGSize(width: max(80, cardW - 4), height: 80),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: warnAttrs
            )
            let bh = max(15, ceil(bound.height))
            blockedRect = CGRect(x: 14, y: y + 2, width: width - 28, height: bh)
            y += bh + 6
        }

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
                netCardRect: netCardRect,
                netLayout: StrategyDocumentView.NetCardLayout(
                    netLabel: netSec.label,
                    netLabelRect: netLabelRect,
                    problemText: netSec.problem,
                    problemRect: problemRect,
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

        let docH = max(bounds.height, y + 14)
        documentView.frame = CGRect(x: 0, y: 0, width: width, height: docH)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        // Leading 1 pt vertical pane divider (`.op-side { box-shadow: inset .5px 0 0 var(--line) }`)
        let borderX: CGFloat = (theme.layoutDirection == .rightToLeft) ? (bounds.width - 1) : 0
        theme.line.setFill()
        CGRect(x: borderX, y: 0, width: 1, height: bounds.height).fill()
    }
}

// MARK: - Compact Net Price Field (`72 × 24 pt`)

@MainActor
private final class NetLimitFieldView: KeelFlippedView, NSTextFieldDelegate {
    var hasError: Bool = false {
        didSet { needsDisplay = true }
    }

    var accessibilityTitle: String = "" {
        didSet { textField.setAccessibilityLabel(accessibilityTitle) }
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
    private let textField = KeyForwardingNSTextField()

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

        textField.onSpecialKey = { [weak self] event in
            self?.onSpecialKey?(event)
        }
        applyTheme(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func applyTheme(_ next: KeelTheme) {
        self.theme = next
        textField.font = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)
        textField.textColor = next.text
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        guard bounds.width > 12, bounds.height > 6 else {
            textField.frame = .zero
            return
        }
        textField.frame = bounds.insetBy(dx: 6, dy: 3)
    }

    func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(textField.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        onCommit?()
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 5, color: theme.sunk)
        let borderColor = hasError ? theme.danger : (isEditing ? theme.focusRing : theme.line)
        KeelDrawing.strokeRoundedRect(bounds, radius: 5, lineWidth: isEditing ? 1.5 : 1.0, color: borderColor)
    }
}

@MainActor
private final class KeyForwardingNSTextField: NSTextField {
    var onSpecialKey: ((KeyInputEvent) -> Void)?

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let flags = NSApp?.currentEvent?.modifierFlags ?? []
        let shift: KeyModifiers = flags.contains(.shift) ? [.shift] : []
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            onSpecialKey?(KeyInputEvent(key: .arrowUp, modifiers: shift, isEditingText: true))
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            onSpecialKey?(KeyInputEvent(key: .arrowDown, modifiers: shift, isEditingText: true))
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSpecialKey?(KeyInputEvent(key: .return, modifiers: [], isEditingText: true))
            return true
        }
        return false
    }
}

// MARK: - Strategy Builder Scroll Document Canvas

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
        let priceRect: CGRect
        let removeButtonRect: CGRect
    }

    struct NetCardLayout {
        let netLabel: String
        let netLabelRect: CGRect
        let problemText: String?
        let problemRect: CGRect?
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
        let headerRect: CGRect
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

    var onSelectTemplate: ((StrategyTemplateId) -> Void)?
    var onFlipLeg: ((String) -> Void)?
    var onIncreaseLeg: ((String) -> Void)?
    var onDecreaseLeg: ((String) -> Void)?
    var onRemoveLeg: ((String) -> Void)?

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
        }

        if let netL = snap.netLayout, netL.hoursRect.contains(pt) {
            return (nil, netL.hoursHelp, nil)
        }
        return (nil, nil, nil)
    }

    override func accessibilityChildren() -> [Any]? {
        var children = super.accessibilityChildren() ?? []
        guard let builder, let snap = snapshot else { return children }
        func element(_ label: String, _ rect: CGRect, value: String? = nil, isSelected: Bool = false) {
            guard !label.isEmpty else { return }
            var press: (@MainActor () -> Void)?
            if let action = hitTestInteractive(CGPoint(x: rect.midX, y: rect.midY)).action { press = { action() } }
            children.append(PageAccessibilityElement.make(
                label: label, value: value, rect: rect, in: self, isSelected: isSelected, onPress: press
            ))
        }
        func help(at rect: CGRect) -> String {
            hitTestInteractive(CGPoint(x: rect.midX, y: rect.midY)).tip ?? ""
        }
        element(
            [localizer.string("options.ui.strategy"), builder.name, builder.countText].filter { !$0.isEmpty }.joined(separator: ", "),
            snap.headerRect
        )
        for item in snap.templateRects {
            let reason = item.chip.disabledReason.map { ", \($0)" } ?? ""
            element(item.chip.title + reason, item.rect, isSelected: item.chip.isSelected)
        }
        for row in snap.legRowLayouts {
            let name = "\(row.leg.sideTitle) \(row.leg.quantityText) \(row.leg.nameText)"
            element("\(name), \(row.leg.priceText)", row.nameRect)
            for rect in [row.sideButtonRect, row.minusButtonRect, row.plusButtonRect, row.removeButtonRect] {
                element("\(help(at: rect)), \(name)", rect)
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

        // Preserve the leading 1 pt separator line inside scroll document
        let borderX: CGFloat = (theme.layoutDirection == .rightToLeft) ? (bounds.width - 1) : 0
        theme.line.setFill()
        CGRect(x: borderX, y: 0, width: 1, height: bounds.height).fill()

        guard let builder, let snap = snapshot else { return }

        // 1. Header (`Strategy` + name + leg count)
        let headTitle = localizer.string("options.ui.strategy")
        let headFont = KeelTypography.font(.headline)
        let nameFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let countFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)

        let headW = KeelTypography.measureSingleLine(headTitle, font: headFont).width
        KeelTypography.drawSingleLine(
            headTitle,
            in: CGRect(x: snap.headerRect.minX, y: snap.headerRect.minY, width: headW + 2, height: snap.headerRect.height),
            font: headFont,
            color: theme.text,
            alignment: .left
        )

        let countW = builder.countText.isEmpty ? 0 : KeelTypography.measureSingleLine(builder.countText, font: countFont).width
        if countW > 0 {
            KeelTypography.drawSingleLine(
                builder.countText,
                in: CGRect(
                    x: snap.headerRect.maxX - countW - 2,
                    y: snap.headerRect.minY,
                    width: countW + 2,
                    height: snap.headerRect.height
                ),
                font: countFont,
                color: theme.muted,
                alignment: .right
            )
        }

        if !builder.name.isEmpty {
            let nameX = snap.headerRect.minX + headW + 8
            let nameMaxX = snap.headerRect.maxX - (countW > 0 ? countW + 8 : 0)
            if nameMaxX > nameX {
                KeelTypography.drawSingleLine(
                    builder.name,
                    in: CGRect(x: nameX, y: snap.headerRect.minY, width: nameMaxX - nameX, height: snap.headerRect.height),
                    font: nameFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }

        // 2. Template capsule chips (`.op-tpls`)
        let chipFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        for item in snap.templateRects {
            let chip = item.chip
            let r = item.rect
            let enabled = (chip.disabledReason == nil)
            let fill: NSColor
            let border: NSColor
            if chip.isSelected {
                fill = theme.selectionSoft
                border = theme.accent.withAlphaComponent(0.60)
            } else if hoverTarget == .template(chip.id) {
                fill = theme.controlFill
                border = theme.line
            } else {
                fill = theme.controlSubtleFill
                border = theme.line
            }
            KeelDrawing.fillRoundedRect(r, radius: r.height * 0.5, color: fill)
            KeelDrawing.strokeRoundedRect(r, radius: r.height * 0.5, lineWidth: 1.0, color: border)
            KeelTypography.drawSingleLine(
                chip.title,
                in: r.insetBy(dx: 8, dy: 0),
                font: chipFont,
                color: theme.text.withAlphaComponent(enabled ? 1.0 : 0.45),
                alignment: .center
            )
        }

        // 3. Empty state
        if let emptyR = snap.emptyTextRect {
            KeelTypography.drawWrapped(
                builder.emptyText,
                in: emptyR,
                style: .body,
                color: theme.muted,
                alignment: .left
            )
            return
        }

        // 4. Legs Card (`.gbox.op-legs`)
        if let legsCard = snap.legsCardRect {
            KeelDrawing.fillRoundedRect(legsCard, radius: 8, color: theme.panel)
            KeelDrawing.strokeRoundedRect(legsCard, radius: 8, lineWidth: 1.0, color: theme.line)

            let sideFont = KeelTypography.systemFont(ofSize: 11.5, weight: .semibold, tabularDigits: false)
            let legFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)

            for row in snap.legRowLayouts {
                let leg = row.leg
                let canFlip = (leg.flipDisabledReason == nil)
                let sideFill = (hoverTarget == .legSide(leg.id)) ? theme.controlFill : theme.controlSubtleFill
                KeelDrawing.fillRoundedRect(row.sideButtonRect, radius: 5, color: sideFill)
                KeelDrawing.strokeRoundedRect(row.sideButtonRect, radius: 5, lineWidth: 1.0, color: theme.line)

                let sideColor: NSColor = !canFlip
                    ? theme.rise
                    : (leg.side == .buy ? theme.rise : theme.fall)
                KeelTypography.drawSingleLine(
                    leg.sideTitle,
                    in: row.sideButtonRect,
                    font: sideFont,
                    color: sideColor,
                    alignment: .center
                )

                // Minus stepper button
                let minusFill = (hoverTarget == .legMinus(leg.id)) ? theme.controlFill : theme.controlSubtleFill
                KeelDrawing.fillRoundedRect(row.minusButtonRect, radius: 4.5, color: minusFill)
                KeelDrawing.strokeRoundedRect(row.minusButtonRect, radius: 4.5, lineWidth: 0.85, color: theme.line)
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
                let plusFill = (hoverTarget == .legPlus(leg.id)) ? theme.controlFill : theme.controlSubtleFill
                KeelDrawing.fillRoundedRect(row.plusButtonRect, radius: 4.5, color: plusFill)
                KeelDrawing.strokeRoundedRect(row.plusButtonRect, radius: 4.5, lineWidth: 0.85, color: theme.line)
                drawPlusGlyph(in: row.plusButtonRect, color: theme.text.withAlphaComponent(canPlus ? 1.0 : 0.40))

                // Name & Price
                KeelTypography.drawSingleLine(leg.nameText, in: row.nameRect, font: legFont, color: theme.text, alignment: .left)
                KeelTypography.drawSingleLine(leg.priceText, in: row.priceRect, font: legFont, color: theme.text, alignment: .right)

                // Remove × button
                if hoverTarget == .legRemove(leg.id) {
                    KeelDrawing.fillRoundedRect(row.removeButtonRect, radius: 4.5, color: theme.hoverOverlay)
                }
                KeelDrawing.drawCross(
                    in: row.removeButtonRect,
                    radius: 3.1,
                    lineWidth: 1.35,
                    color: hoverTarget == .legRemove(leg.id) ? theme.text : theme.muted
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
            KeelDrawing.fillRoundedRect(figsCard, radius: 8, color: theme.panel)
            KeelDrawing.strokeRoundedRect(figsCard, radius: 8, lineWidth: 1.0, color: theme.line)

            for tile in snap.figureTiles {
                KeelTypography.drawWrapped(
                    tile.figure.label,
                    in: tile.labelRect,
                    style: .subheadline,
                    color: theme.muted,
                    alignment: .left
                )
                KeelTypography.drawWrapped(
                    tile.figure.value,
                    in: tile.valueRect,
                    style: .body,
                    color: theme.text,
                    emphasized: true,
                    alignment: .left
                )
            }
        }

        // 6. Warnings (`.op-warns`)
        for warn in snap.warningBoxes {
            KeelDrawing.fillRoundedRect(warn.boxRect, radius: 6, color: theme.warningSoft)
            if theme.showBorders || theme.increaseContrast {
                KeelDrawing.strokeRoundedRect(warn.boxRect, radius: 6, lineWidth: 0.75, color: theme.warning.withAlphaComponent(0.5))
            }
            let iconR = CGRect(x: warn.boxRect.minX + 8, y: warn.boxRect.minY + 6, width: 13, height: 13)
            KeelDrawing.drawSymbol(named: "exclamationmark.triangle", in: iconR, pointSize: 12, color: theme.warning)
            KeelTypography.drawWrapped(warn.text, in: warn.textRect, style: .callout, color: theme.warning, alignment: .left)
        }

        // 7. Net Price, Model IV, TIF, Hours, Margin Card (`.gbox.op-net`)
        if let netCard = snap.netCardRect, let netL = snap.netLayout {
            KeelDrawing.fillRoundedRect(netCard, radius: 8, color: theme.panel)
            KeelDrawing.strokeRoundedRect(netCard, radius: 8, lineWidth: 1.0, color: theme.line)

            let labelFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: false)
            let infoFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

            KeelTypography.drawSingleLine(netL.netLabel, in: netL.netLabelRect, font: labelFont, color: theme.muted, alignment: .left)

            if let probR = netL.problemRect, let prob = netL.problemText {
                KeelTypography.drawSingleLine(prob, in: probR, font: infoFont, color: theme.danger, alignment: .left)
            }
            if let unitR = netL.unitsRect, let units = netL.unitsText {
                KeelTypography.drawSingleLine(units, in: unitR, font: infoFont, color: theme.muted, alignment: .left)
            }

            KeelTypography.drawSingleLine(netL.modelText, in: netL.modelRect, font: infoFont, color: theme.muted, alignment: .left)

            if let impR = netL.impliedRect, let imp = netL.impliedText {
                KeelTypography.drawSingleLine(imp, in: impR, font: infoFont, color: theme.text, alignment: .left)
            }

            KeelTypography.drawSingleLine(netL.tifLabel, in: netL.tifLabelRect, font: labelFont, color: theme.muted, alignment: .left)
            KeelTypography.drawSingleLine(netL.hoursText, in: netL.hoursRect, font: infoFont, color: theme.text, alignment: .left)
            KeelTypography.drawWrapped(netL.marginText, in: netL.marginRect, style: .callout, color: theme.muted, alignment: .left)
        }

        // 8. Blocked trade-gate footer caption
        if let blockedR = snap.blockedReasonRect {
            KeelTypography.drawWrapped(
                builder.environment.gate.reason,
                in: blockedR,
                style: .callout,
                color: theme.warning,
                alignment: .left
            )
        }
    }

    private func drawMinusGlyph(in rect: CGRect, color: NSColor) {
        let p = NSBezierPath()
        p.lineWidth = 1.4
        p.lineCapStyle = .round
        p.move(to: CGPoint(x: rect.midX - 3.5, y: rect.midY))
        p.line(to: CGPoint(x: rect.midX + 3.5, y: rect.midY))
        color.setStroke()
        p.stroke()
    }

    private func drawPlusGlyph(in rect: CGRect, color: NSColor) {
        let p = NSBezierPath()
        p.lineWidth = 1.4
        p.lineCapStyle = .round
        p.move(to: CGPoint(x: rect.midX - 3.5, y: rect.midY))
        p.line(to: CGPoint(x: rect.midX + 3.5, y: rect.midY))
        p.move(to: CGPoint(x: rect.midX, y: rect.midY - 3.5))
        p.line(to: CGPoint(x: rect.midX, y: rect.midY + 3.5))
        color.setStroke()
        p.stroke()
    }
}
