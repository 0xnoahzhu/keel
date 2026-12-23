import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Market Strip symbol editor and drag-to-reorder box in `Settings › General`
/// (`PLAN.md` A09, `ANSWERS.md`, `settings.html` / `settings.css` / `settings.js`).
///
/// Supports:
/// - Multi-line flow layout via `MarketStripChipLayout` (`6 pt` gap, `48 pt` outside-cancel margin).
/// - Pointer drag reorder (`>= 4 pt` threshold, neighbor room shift, `Esc` cancel, 1 drop = 1 undo step).
/// - Keyboard focus walk (`←`/`→`), keyboard reorder (`⌘←`/`⌘→`), and `Delete` removal.
/// - Forgiving symbol entry field (`Symbol`) + `Add` button with disabled tooltip reason.
@MainActor
public final class MarketStripReorderView: KeelFlippedView, KeelThemeable, KeelKeyStopping {
    public var keyStop: KeelKeyStop { .itselfAndContents }

    public let viewModel: SettingsViewModel

    public var sectionTitle: String {
        didSet { needsDisplay = true }
    }

    public var isHighlightedSection: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            for chip in chipViews { chip.theme = theme }
            symbolField.theme = theme
            addButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUserActivity: (() -> Void)?

    public private(set) var chipViews: [KeelChip] = []
    public let symbolField: KeelTextField
    public let addButton: KeelButton

    private var currentEditor: MarketStripEditor
    private var restingChipFrames: [CGRect] = []
    private var restingFieldFrame: CGRect = .zero
    private var restingAddFrame: CGRect = .zero

    private struct ActivePress {
        let sourceIndex: Int
        let startPoint: CGPoint
        let layout: MarketStripChipLayout
        var didCrossThreshold: Bool
        var currentDelta: CGPoint
    }

    private var activePress: ActivePress?

    public init(
        viewModel: SettingsViewModel,
        sectionTitle: String,
        isHighlightedSection: Bool = false,
        theme: KeelTheme = .default
    ) {
        self.viewModel = viewModel
        self.sectionTitle = sectionTitle
        self.isHighlightedSection = isHighlightedSection
        self.theme = theme
        let editor = viewModel.marketStrip
        self.currentEditor = editor

        self.symbolField = KeelTextField(
            text: editor.fieldText,
            placeholder: editor.fieldPlaceholder,
            accessibilityLabel: editor.fieldPlaceholder,
            size: .small,
            theme: theme
        )
        self.addButton = KeelButton(
            title: editor.addTitle,
            role: .standard,
            size: .small,
            isEnabled: editor.addOffReason == nil,
            disabledReason: editor.addOffReason,
            theme: theme
        )

        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(sectionTitle)

        symbolField.onTextChanged = { [weak self] typed in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.typeStripSymbol(typed)
        }
        symbolField.onCommit = { [weak self] _ in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.store.keyAnswers.answer {
                _ = await self.viewModel.addStripSymbol()
            }
        }
        symbolField.onCancel = { [weak self] in
            guard let self else { return }
            self.viewModel.typeStripSymbol("")
        }

        addButton.onAction = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            Task { @MainActor in
                _ = await self.viewModel.addStripSymbol()
            }
        }

        addSubview(symbolField)
        addSubview(addButton)
        rebuildChips(from: editor)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    public func reload(sectionTitle: String, isHighlightedSection: Bool) {
        self.sectionTitle = sectionTitle
        setAccessibilityLabel(sectionTitle)
        self.isHighlightedSection = isHighlightedSection
        let next = viewModel.marketStrip
        currentEditor = next

        // The model has the symbol in capitals. What is being typed stays as it was typed, or Undo could not take it back.
        if symbolField.text.uppercased() != next.fieldText {
            symbolField.text = next.fieldText
        }
        symbolField.placeholder = next.fieldPlaceholder
        symbolField.setAccessibilityLabel(next.fieldPlaceholder)
        addButton.title = next.addTitle
        addButton.isEnabled = (next.addOffReason == nil)
        addButton.disabledReason = next.addOffReason

        let existingSymbols = chipViews.map(\.title)
        let nextSymbols = next.chips.map(\.symbol)
        if existingSymbols != nextSymbols {
            rebuildChips(from: next)
        } else {
            for (idx, model) in next.chips.enumerated() where idx < chipViews.count {
                let chip = chipViews[idx]
                chip.isLifted = model.isLifted
                chip.isSelected = model.isTabStop && (window?.firstResponder === self || viewModel.focusedStripSymbol == model.symbol)
                chip.setAccessibilityLabel(model.accessibilityLabel)
                chip.removeAccessibilityLabel = model.removeTooltip
                chip.toolTip = model.removeTooltip
            }
        }
        needsLayout = true
        needsDisplay = true
    }

    private func rebuildChips(from editor: MarketStripEditor) {
        for chip in chipViews { chip.removeFromSuperview() }
        chipViews.removeAll()

        for chipModel in editor.chips {
            let sym = chipModel.symbol
            let chip = KeelChip(
                title: sym,
                isSelected: viewModel.focusedStripSymbol == sym,
                showsRemoveButton: true,
                accessibilityLabel: chipModel.accessibilityLabel,
                removeAccessibilityLabel: chipModel.removeTooltip,
                theme: theme,
                onSelect: { [weak self] in
                    guard let self else { return }
                    self.onUserActivity?()
                    self.viewModel.focusStripSymbol(sym)
                    self.takeKeyboard()
                },
                onRemove: { [weak self] in
                    guard let self else { return }
                    self.onUserActivity?()
                    Task { @MainActor in
                        await self.viewModel.removeStripSymbol(sym)
                    }
                }
            )
            chip.isLifted = chipModel.isLifted
            chip.toolTip = chipModel.removeTooltip
            addSubview(chip)
            chipViews.append(chip)
        }
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let computed = computeFlowFrames(forWidth: width)
        return max(84, ceil(computed.totalHeight))
    }

    private func computeFlowFrames(forWidth totalWidth: CGFloat) -> (
        chips: [CGRect],
        field: CGRect,
        add: CGRect,
        layout: MarketStripChipLayout,
        totalHeight: CGFloat
    ) {
        let padX: CGFloat = 10
        let topY: CGFloat = 46
        let lineH: CGFloat = 24
        let availW = max(120, totalWidth - padX * 2)

        let chipWidths = chipViews.map { Double($0.intrinsicContentSize.width) }
        let fieldW: Double = 90
        let addW = Double(max(46, addButton.intrinsicContentSize.width))
        let allWidths = chipWidths + [fieldW, addW]

        let layoutModel = MarketStripChipLayout(
            widths: allWidths,
            height: Double(lineH),
            availableWidth: Double(availW)
        )
        let positions = layoutModel.positions(order: Array(allWidths.indices))
        let isRTL = (theme.layoutDirection == .rightToLeft)

        func rect(at index: Int, itemH: CGFloat) -> CGRect {
            let pt = positions[index]
            let w = CGFloat(allWidths[index])
            let x: CGFloat = isRTL ? (totalWidth - padX - CGFloat(pt.x) - w) : (padX + CGFloat(pt.x))
            let y = topY + CGFloat(pt.y) + (lineH - itemH) * 0.5
            return CGRect(x: x, y: y, width: w, height: itemH)
        }

        let chipRects = chipViews.indices.map { rect(at: $0, itemH: 24) }
        let fieldRect = rect(at: chipViews.count, itemH: KeelControlSize.small.height)
        let addRect = rect(at: chipViews.count + 1, itemH: KeelControlSize.small.height)

        let maxBottom = ([topY + lineH] + chipRects.map(\.maxY) + [fieldRect.maxY, addRect.maxY]).max() ?? (topY + lineH)
        return (chipRects, fieldRect, addRect, layoutModel, maxBottom + 10)
    }

    override public func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        let computed = computeFlowFrames(forWidth: bounds.width)
        restingChipFrames = computed.chips
        restingFieldFrame = computed.field
        restingAddFrame = computed.add

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let dirSign: CGFloat = isRTL ? -1 : 1

        if let drag = viewModel.stripDrag, computed.chips.indices.contains(drag.from) {
            let shifts = computed.layout.offsets(from: drag.from, to: drag.to)
            for (idx, chip) in chipViews.enumerated() where idx < computed.chips.count {
                if idx == drag.from, let press = activePress, press.didCrossThreshold {
                    chip.isLifted = true
                    chip.alphaValue = drag.isOutside ? 0.55 : 1.0
                    chip.frame = computed.chips[idx].offsetBy(dx: press.currentDelta.x, dy: press.currentDelta.y)
                    addSubview(chip, positioned: .above, relativeTo: nil)
                } else {
                    chip.isLifted = (idx == drag.from)
                    chip.alphaValue = 1.0
                    let shift = shifts[idx]
                    chip.frame = computed.chips[idx].offsetBy(dx: CGFloat(shift.x) * dirSign, dy: CGFloat(shift.y))
                }
            }
            let fieldShift = shifts[chipViews.count]
            let addShift = shifts[chipViews.count + 1]
            symbolField.frame = computed.field.offsetBy(dx: CGFloat(fieldShift.x) * dirSign, dy: CGFloat(fieldShift.y))
            addButton.frame = computed.add.offsetBy(dx: CGFloat(addShift.x) * dirSign, dy: CGFloat(addShift.y))
        } else {
            for (idx, chip) in chipViews.enumerated() where idx < computed.chips.count {
                chip.isLifted = false
                chip.alphaValue = 1.0
                chip.frame = computed.chips[idx]
            }
            symbolField.frame = computed.field
            addButton.frame = computed.add
        }
    }

    // MARK: - The Line Below the Title

    private var hintRect: CGRect { CGRect(x: 12, y: 26, width: max(0, bounds.width - 24), height: 14) }

    /// How the symbols are moved, or why the typed one cannot be added.
    private var hintLine: String {
        currentEditor.fieldText.isEmpty ? currentEditor.hint : currentEditor.addOffReason ?? currentEditor.hint
    }

    private var isTypedSymbolRefused: Bool {
        !currentEditor.fieldText.isEmpty && currentEditor.addOffReason != nil && !currentEditor.isSearching
    }

    override public func accessibilityChildren() -> [Any]? {
        let count = CGRect(x: 12, y: 9, width: max(0, bounds.width - 24), height: 16)
        return [
            KeelChoiceElement.text(sectionTitle, value: currentEditor.countText, rect: count, in: self),
            KeelChoiceElement.text(hintLine, rect: hintRect, in: self)
        ] + (super.accessibilityChildren() ?? [])
    }

    // MARK: - Pointer & Keyboard Reorder

    override public func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview != nil ? convert(point, from: superview) : point
        guard bounds.contains(local) else { return nil }

        let inField = symbolField.convert(local, from: self)
        if symbolField.bounds.contains(inField) {
            return symbolField.hitTest(local) ?? symbolField
        }
        let inAdd = addButton.convert(local, from: self)
        if addButton.bounds.contains(inAdd) {
            return addButton
        }
        for chip in chipViews {
            let inChip = chip.convert(local, from: self)
            if chip.showsRemoveButton && chip.removeHitRect.contains(inChip) {
                return chip
            }
        }
        return self
    }

    override public func mouseDown(with event: NSEvent) {
        onUserActivity?()
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = restingChipFrames.firstIndex(where: { $0.contains(pt) }),
              idx < currentEditor.chips.count else {
            return
        }
        takeKeyboard()
        let sym = currentEditor.chips[idx].symbol
        viewModel.focusStripSymbol(sym)

        let chipWidthsOnly = chipViews.map { Double($0.intrinsicContentSize.width) }
        let chipLayout = MarketStripChipLayout(
            widths: chipWidthsOnly,
            height: 24,
            availableWidth: Double(max(120, bounds.width - 20))
        )
        activePress = ActivePress(
            sourceIndex: idx,
            startPoint: pt,
            layout: chipLayout,
            didCrossThreshold: false,
            currentDelta: .zero
        )
    }

    override public func mouseDragged(with event: NSEvent) {
        guard var press = activePress else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - press.startPoint.x
        let dy = pt.y - press.startPoint.y
        if !press.didCrossThreshold {
            guard hypot(dx, dy) >= KeelMetrics.dragActivationThreshold else { return }
            press.didCrossThreshold = true
        }
        press.currentDelta = CGPoint(x: dx, y: dy)
        activePress = press

        let readingDX = (theme.layoutDirection == .rightToLeft) ? -Double(dx) : Double(dx)
        let box = ChartBox(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height))
        let outside = MarketStripChipLayout.isOutside(pointer: ChartPoint(x: Double(pt.x), y: Double(pt.y)), box: box)
        viewModel.dragStripChip(
            from: press.sourceIndex,
            dx: readingDX,
            dy: Double(dy),
            layout: press.layout,
            isOutside: outside
        )
        needsLayout = true
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        guard let press = activePress else { return }
        activePress = nil
        if press.didCrossThreshold {
            Task { @MainActor in
                await viewModel.dropStripChip()
                needsLayout = true
                needsDisplay = true
            }
        }
    }

    /// Programmatic pointer-drag reorder helper for unit tests (`ANSWERS.md`: `>= 4 pt` lift, 1 drop = 1 undo step).
    public func simulateDragChip(from sourceIndex: Int, to targetIndex: Int) async {
        layoutSubtreeIfNeeded()
        guard restingChipFrames.indices.contains(sourceIndex),
              restingChipFrames.indices.contains(targetIndex) else {
            return
        }
        let start = CGPoint(x: restingChipFrames[sourceIndex].midX, y: restingChipFrames[sourceIndex].midY)
        let end = CGPoint(x: restingChipFrames[targetIndex].midX, y: restingChipFrames[targetIndex].midY)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let chipWidthsOnly = chipViews.map { Double($0.intrinsicContentSize.width) }
        let chipLayout = MarketStripChipLayout(
            widths: chipWidthsOnly,
            height: 24,
            availableWidth: Double(max(120, bounds.width - 20))
        )
        let readingDX = (theme.layoutDirection == .rightToLeft) ? -Double(dx) : Double(dx)
        viewModel.dragStripChip(from: sourceIndex, dx: readingDX, dy: Double(dy), layout: chipLayout, isOutside: false)
        await viewModel.dropStripChip()
    }

    /// Routes keyboard events (`←`/`→`, `⌘←`/`⌘→`, `Delete`, `Esc`) for the focused Market Strip chip.
    @discardableResult
    public func handleChipKey(_ event: KeyInputEvent, symbol: String? = nil) async -> MarketStripKeyOutcome {
        onUserActivity?()
        if event.key == .escape, viewModel.stripDrag != nil {
            activePress = nil
            viewModel.cancelStripDrag()
            return .ignored
        }
        let activeSym = symbol
            ?? viewModel.focusedStripSymbol
            ?? currentEditor.chips.first(where: \.isTabStop)?.symbol
            ?? currentEditor.chips.first?.symbol
        guard let activeSym else { return .ignored }
        let outcome = await viewModel.handleStripKey(event, on: activeSym)
        if outcome == .focusField {
            symbolField.takeKeyboard()
        }
        return outcome
    }

    override public func keyDown(with event: NSEvent) {
        onUserActivity?()
        if event.keyCode == 53, viewModel.stripDrag != nil {
            activePress = nil
            viewModel.cancelStripDrag()
            needsLayout = true
            needsDisplay = true
            return
        }
        if let keyInput = MainWindowController.convertKeyEvent(event, in: window) {
            answer(event, in: viewModel.store.keyAnswers) { await self.handleChipKey(keyInput) != .ignored }
            return
        }
        super.keyDown(with: event)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let r = KeelMetrics.cardCornerRadius
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.panel)
        if isHighlightedSection {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 2.0, color: theme.tint)
        } else {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 0.75, color: theme.line)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let titleFont = KeelTypography.font(.body)
        let countFont = KeelTypography.font(.body)
        let titleW = KeelTypography.measureSingleLine(sectionTitle, font: titleFont).width
        let countW = KeelTypography.measureSingleLine(currentEditor.countText, font: countFont).width

        if isRTL {
            let titleRect = CGRect(x: rect.maxX - 12 - titleW, y: 9, width: titleW, height: 16)
            KeelTypography.drawSingleLine(sectionTitle, in: titleRect, font: titleFont, color: theme.text, alignment: .right)
            let countRect = CGRect(x: titleRect.minX - 6 - countW, y: 9, width: countW, height: 16)
            KeelTypography.drawSingleLine(currentEditor.countText, in: countRect, font: countFont, color: theme.muted, alignment: .right)
        } else {
            let titleRect = CGRect(x: 12, y: 9, width: titleW, height: 16)
            KeelTypography.drawSingleLine(sectionTitle, in: titleRect, font: titleFont, color: theme.text, alignment: .left)
            let countRect = CGRect(x: titleRect.maxX + 6, y: 9, width: countW, height: 16)
            KeelTypography.drawSingleLine(currentEditor.countText, in: countRect, font: countFont, color: theme.muted, alignment: .left)
        }

        KeelTypography.drawSingleLine(
            hintLine,
            in: hintRect,
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: isTypedSymbolRefused ? theme.danger : theme.muted,
            alignment: isRTL ? .right : .left
        )
    }
}
