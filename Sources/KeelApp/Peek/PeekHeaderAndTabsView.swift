import AppKit
import KeelCore
import KeelDomain
import KeelUI

// MARK: - Shared Peek Visual Palette & Crisp Glyph Renderer (`panel.css`, `PANEL.md` §2)

@MainActor
internal enum PeekThemePalette {
    static func isDarkCurrentAppearance() -> Bool {
        let current = NSAppearance.currentDrawing()
        let match = current.bestMatch(from: [
            .accessibilityHighContrastDarkAqua,
            .darkAqua,
            .accessibilityHighContrastAqua,
            .aqua
        ])
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    static func onAccentColor() -> NSColor {
        isDarkCurrentAppearance()
            ? KeelTheme.srgb(0x11, 0x18, 0x24)
            : KeelTheme.srgb(0xFF, 0xFF, 0xFF)
    }

    /// The colour of a line or a dot, which stands for itself: words are darker in the light appearance.
    static func mark(for tone: PeekSemanticTone, theme: KeelTheme) -> NSColor {
        switch tone {
        case .up: theme.riseFill
        case .down: theme.fallFill
        case .accent: theme.accent
        case .warn: theme.warningFill
        case .muted, .plain: foreground(for: tone, theme: theme)
        }
    }

    static func foreground(
        for tone: PeekSemanticTone,
        colorRole: SemanticColorRole? = nil,
        theme: KeelTheme
    ) -> NSColor {
        if let colorRole {
            switch colorRole {
            case .green:
                return theme.baseGreen
            case .red:
                return theme.danger
            case .amber:
                return theme.warning
            case .neutral:
                break
            }
        }
        switch tone {
        case .up:
            return theme.rise
        case .down:
            return theme.fall
        case .warn:
            return theme.warning
        case .accent:
            return theme.accentInk
        case .muted:
            return theme.muted
        case .plain:
            return theme.text
        }
    }

    static func pillColors(
        for tone: PeekSemanticTone,
        colorRole: SemanticColorRole? = nil,
        theme: KeelTheme
    ) -> (fill: NSColor, foreground: NSColor) {
        if let colorRole {
            switch colorRole {
            case .green:
                return (theme.baseGreenSoft, theme.baseGreen)
            case .red:
                return (theme.dangerSoft, theme.danger)
            case .amber:
                return (theme.warningSoft, theme.warning)
            case .neutral:
                break
            }
        }
        switch tone {
        case .up:
            return (theme.riseSoft, theme.rise)
        case .down:
            return (theme.fallSoft, theme.fall)
        case .warn:
            return (theme.warningSoft, theme.warning)
        case .accent:
            return (theme.accentSoft, theme.accentInk)
        case .plain, .muted:
            return (theme.controlSubtleFill, theme.text)
        }
    }

    static func glyphBadgeColors(
        for tone: PeekSemanticTone,
        theme: KeelTheme
    ) -> (fill: NSColor, foreground: NSColor) {
        switch tone {
        case .up:
            return (theme.riseSoft, theme.rise)
        case .down:
            return (theme.fallSoft, theme.fall)
        case .warn:
            return (theme.warningSoft, theme.warning)
        case .plain, .muted, .accent:
            return (theme.accentSoft, theme.accentInk)
        }
    }

    static func railColor(for tone: PeekRailTone, theme: KeelTheme) -> NSColor {
        switch tone {
        case .last:
            return theme.accent
        case .up:
            return theme.riseFill
        case .down:
            return theme.fallFill
        case .warn:
            return theme.warningFill
        case .avg, .plain:
            return theme.muted
        }
    }

    static func drawLineStyleSwatch(
        _ style: PeekPlotLineStyle,
        in rect: CGRect,
        theme: KeelTheme
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let midY = rect.midY
        ctx.saveGState()
        ctx.setLineCap(.round)
        switch style {
        case .line1, .payoffGain:
            ctx.setStrokeColor(theme.accent.cgColor)
            ctx.setLineWidth(1.6)
        case .line2:
            ctx.setStrokeColor(theme.text.cgColor)
            ctx.setLineWidth(1.6)
            ctx.setLineDash(phase: 0, lengths: [4.5, 2.5])
        case .line3, .payoffLoss:
            ctx.setStrokeColor(theme.muted.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineDash(phase: 0, lengths: [1.5, 3.0])
        case .rejectedStopGapBracket:
            ctx.setStrokeColor(theme.warningFill.cgColor)
            ctx.setLineWidth(1.5)
        }
        ctx.move(to: CGPoint(x: rect.minX + 1.0, y: midY))
        ctx.addLine(to: CGPoint(x: rect.maxX - 1.0, y: midY))
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawIcon(
        named rawName: String,
        in rect: CGRect,
        pointSize: CGFloat = 12,
        color: NSColor
    ) {
        if !PeekIcons.draw(rawName, in: rect, size: min(rect.width, rect.height), color: color) {
            KeelDrawing.drawSymbol(named: rawName, in: rect, pointSize: pointSize, color: color)
        }
    }
}

// MARK: - PeekHeaderAndTabsView (`PANEL.md` §2 Regions 1, 2, 3)

/// Renders the top three regions of the `520 pt` Peek panel (`PANEL.md` §2 regions 1–3, `panel-bar.html`,
/// `panel-head.html`, `panel-tabs.html`):
/// 1. `52 pt` Title Bar (the 14 pt round glass close button at 19/19, kind glyph 8 pt beside it, bold title + `· Kind`, `Open` button 14 pt from the right centered in 52, title-bar drag to float & double-click home `R2`).
/// 2. `94 pt` Head (eyebrow, `26 pt` answer figure + word + capsule pill, kind sentence, and `.quote` / `.side` / `.none` right column).
/// 3. `36 pt` Tab Row (`Overview / Book / News / Details` left tabs and `1D · 5D · 1M · 1Y` or `Payoff | Price` right glass row, both 28 pt high,
///    preserving exact positions across tab switches `R9`).
@MainActor
public final class PeekHeaderAndTabsView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public static let titleBarHeight: CGFloat = KeelPanelCloseButton.headHeight
    public static let headHeight: CGFloat = CGFloat(PeekPanelMetrics.headHeight)
    public static let tabRowHeight: CGFloat = CGFloat(PeekPanelMetrics.tabRowHeight)

    public var titleBar: PeekTitleBarViewModel {
        didSet {
            recomputeHitRects()
            syncGlassControls()
            needsDisplay = true
        }
    }

    public var head: PeekHeadViewModel {
        didSet {
            recomputeHitRects()
            syncGlassControls()
            needsDisplay = true
        }
    }

    public var tabRow: PeekTabRowViewModel {
        didSet {
            recomputeHitRects()
            syncGlassControls()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            closeButton.spokenTitle = localizer.string("panel.close")
            recomputeHitRects()
            syncGlassControls()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            closeButton.theme = theme
            openBody.theme = theme
            tabBarBody.theme = theme
            tabBarBody.tint = theme.glassBar
            tabBarBody.plainFill = Self.tabBarPlainFill(theme: theme)
            tabLens.theme = theme
            rangeBarBody.theme = theme
            rangeBarBody.tint = theme.glassBar
            rangeBarBody.plainFill = Self.tabBarPlainFill(theme: theme)
            rangeLens.theme = theme
            updateRangeColors()
            syncGlassControls()
            needsDisplay = true
        }
    }

    // Callbacks wired by `PeekContainerController`
    public var onClose: (() -> Void)?
    public var onOpen: (() -> Void)?
    public var onSelectTab: ((PeekTabId) -> Void)?
    /// A figure of the head with a section of its own in `Details`.
    var onShowSection: ((String) -> Void)?
    public var onSelectRange: ((PeekChartRange) -> Void)?
    public var onSelectPictureMode: ((PeekContractPictureMode) -> Void)?
    public var onBeginTitleDrag: (() -> Void)?
    public var onUpdateTitleDrag: ((CGFloat, CGFloat) -> Void)?
    public var onEndTitleDrag: (() -> Void)?
    public var onDoubleClickTitleBar: (() -> Void)?
    public var onBackgroundInteraction: (() -> Void)?

    // Exposed hit rects for deterministic unit-test verification
    /// The disc of the button that hides the panel; it hears clicks in a larger area around it.
    public private(set) var closeButtonRect: CGRect = .zero
    let closeButton: KeelPanelCloseButton
    public private(set) var openButtonRect: CGRect = .zero
    public private(set) var tabHitRects: [(id: PeekTabId, rect: CGRect)] = []
    public private(set) var rightSegmentHitRects: [(id: String, rect: CGRect)] = []

    private enum HoverPart: Equatable {
        case none
        case open
        case titleBar
        case tab(PeekTabId)
        case rightSegment(String)
        case sessionBadge
        case dilutedCost
    }

    /// `Held 600 @ 176.20 · Diluted cost 145.46 ›`: the sentence and the button after it, which leads to the rounds in Details.
    private struct DilutedCostPlace {
        let sentence: String
        let sentenceFont: NSFont
        let sentenceRect: CGRect
        let costFont: NSFont
        let buttonRect: CGRect
        let textRect: CGRect
        let chevronRect: CGRect
    }

    private var dilutedCostPlace: DilutedCostPlace?
    /// What the prices on the right leave of the head, once it was drawn.
    private var headLeftWidth: CGFloat?
    private var hoveredPart: HoverPart = .none
    private var pressedPart: HoverPart = .none
    private var sessionBadgeRect: CGRect = .zero
    private var isDraggingTitleBar = false
    private var dragStartScreenPoint: CGPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    // Persistent Liquid Glass bodies and lenses: kept across refreshes so glass never flickers and lenses glide cleanly.
    let openBody: KeelGlassBody
    let tabBarBody: KeelGlassBody
    let tabLens: KeelGlassLens
    private let tabWordsOverlay = PeekPaintOverlayView()

    let rangeBarBody: KeelGlassBody
    private let rangeContainer = PeekPaintOverlayView()
    private let rangeWordsView = PeekPaintOverlayView()
    let rangeThumbBody: KeelGlassBody
    let rangeLens: KeelGlassLens
    private let rangeOverWordsView = PeekPaintOverlayView()
    private let rangeBrightWordsView = PeekPaintOverlayView()
    private let rangeBrightMaskLayer = CALayer()

    private var lastTabIds: [PeekTabId] = []
    private var lastSelectedTabId: PeekTabId?
    private var lastTabRowWidth: CGFloat = 0

    private var lastRangeIds: [String] = []
    private var lastSelectedRangeId: String?
    private var lastRangeTrackFrame: CGRect = .zero
    private var isRangeHeld = false
    private var rangeDrag: (startX: CGFloat, startIndex: Int, dx: CGFloat, moved: Bool, isFar: Bool)?
    private var rangeLivePlace: KeelDropWay.Place?

    private static let rangeAir: CGFloat = 2
    private static let titleBarEdgeInset: CGFloat = 14

    private static func tabBarPlainFill(theme: KeelTheme) -> NSColor {
        // On light, `glassBar` already supplies the 6% dark well; on dark, `glassBar` is clear.
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            return isDark ? theme.glassWell : .clear
        }
    }

    public init(
        titleBar: PeekTitleBarViewModel,
        head: PeekHeadViewModel,
        tabRow: PeekTabRowViewModel,
        localizer: Localizer,
        theme: KeelTheme = .default
    ) {
        self.titleBar = titleBar
        self.head = head
        self.tabRow = tabRow
        self.localizer = localizer
        self.theme = theme
        closeButton = KeelPanelCloseButton(spokenTitle: localizer.string("panel.close"), theme: theme)
        openBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        tabBarBody = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        tabBarBody.plainFill = Self.tabBarPlainFill(theme: theme)
        tabLens = KeelGlassLens(theme: theme)
        rangeBarBody = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        rangeBarBody.plainFill = Self.tabBarPlainFill(theme: theme)
        rangeThumbBody = KeelGlassBody(cornerRadius: nil, tint: theme.isWindowInactive ? nil : theme.tint, isInteractive: false, theme: theme)
        rangeThumbBody.tintsPlainFill = false
        rangeLens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        closeButton.onClose = { [weak self] in self?.onClose?() }
        addSubview(closeButton)

        openBody.onDraw = { [weak self] rect in self?.drawOpenButtonContent(in: rect) }
        addSubview(openBody)

        tabWordsOverlay.onDraw = { [weak self] rect in self?.drawTabWords(in: rect) }
        addSubview(tabBarBody)
        addSubview(tabLens)
        addSubview(tabWordsOverlay)

        rangeBarBody.onDraw = { [weak self] rect in self?.drawRangeOffscreenIfNeeded(in: rect) }
        addSubview(rangeBarBody)
        configureRangeViews()
        addSubview(rangeContainer)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerAndDragState(clearHover: clearHover) }
    }

    private func configureRangeViews() {
        rangeContainer.wantsLayer = true
        rangeThumbBody.wantsLayer = true

        rangeLens.alphaValue = 0
        rangeBrightMaskLayer.backgroundColor = NSColor.black.cgColor
        rangeBrightMaskLayer.cornerRadius = 12
        rangeBrightWordsView.wantsLayer = true
        rangeBrightWordsView.layer?.mask = rangeBrightMaskLayer
        rangeOverWordsView.wantsLayer = true
        rangeOverWordsView.alphaValue = 0
        rangeWordsView.wantsLayer = true

        rangeWordsView.onDraw = { [weak self] rect in self?.drawRangeWords(in: rect, color: self?.theme.glassInk ?? .labelColor, drawsHover: true) }
        rangeOverWordsView.onDraw = { [weak self] rect in self?.drawRangeWords(in: rect, color: self?.theme.glassInk ?? .labelColor, drawsHover: false) }
        rangeBrightWordsView.onDraw = { [weak self] rect in self?.drawRangeWords(in: rect, color: self?.theme.onTint ?? .white, drawsHover: false) }

        for view in [rangeWordsView, rangeThumbBody, rangeLens, rangeOverWordsView, rangeBrightWordsView] as [NSView] {
            rangeContainer.addSubview(view)
        }
        rangeLens.companions = (rangeThumbBody.layer.map { [$0] } ?? []) + [rangeBrightMaskLayer]
        updateRangeColors()
    }

    private func updateRangeColors() {
        rangeThumbBody.theme = theme
        rangeThumbBody.isFlat = theme.isWindowInactive
        rangeThumbBody.tint = theme.isWindowInactive ? nil : theme.tint
        rangeThumbBody.plainFill = theme.tint
        rangeThumbBody.needsDisplay = true
        rangeBarBody.needsDisplay = true
        for view in [rangeWordsView, rangeOverWordsView, rangeBrightWordsView] {
            view.needsDisplay = true
        }
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRangeColors()
        tabWordsOverlay.needsDisplay = true
        openBody.needsDisplay = true
    }

    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.canBecomeKey == false || super.acceptsFirstMouse(for: event)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateRangeColors()
        syncGlassControls()
    }

    private func syncRangeThumbCompanion(enabled: Bool) {
        if enabled, let thumbLayer = rangeThumbBody.layer {
            rangeLens.companions = [thumbLayer, rangeBrightMaskLayer]
        } else {
            rangeLens.companions = [rangeBrightMaskLayer]
        }
    }

    @discardableResult
    private func cancelRangeDragOnly() -> Bool {
        guard rangeDrag != nil || isRangeHeld else { return false }
        rangeDrag = nil
        rangeLivePlace = nil
        pressedPart = .none
        KeelPointer.cancelDrag = nil
        syncRangeThumbCompanion(enabled: true)
        setRangeHeld(false)
        if let selectedSeg = tabRow.rightSegments.first(where: \.isSelected),
           let selectedHit = rightSegmentHitRects.first(where: { $0.id == selectedSeg.id }) {
            let track = rangeTrackRect
            let localRect = selectedHit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
            rangeThumbBody.frame = localRect
            rangeThumbBody.layoutSubtreeIfNeeded()
            rangeLens.put(.init(middle: localRect.midX, width: localRect.width), y: Self.rangeAir, height: localRect.height)
        }
        syncGlassControls()
        needsDisplay = true
        return true
    }

    private func cancelPointerAndDragState(clearHover: Bool) {
        let hadDrag = cancelRangeDragOnly()
        let hadTitle = isDraggingTitleBar
        if isDraggingTitleBar {
            isDraggingTitleBar = false
            onEndTitleDrag?()
        }
        let hadPress = pressedPart != .none
        pressedPart = .none
        var hadHover = false
        if clearHover, hoveredPart != .none {
            hoveredPart = .none
            toolTip = nil
            hadHover = true
        }
        if hadDrag || hadTitle || hadPress || hadHover {
            openBody.needsDisplay = true
            tabWordsOverlay.needsDisplay = true
            rangeWordsView.needsDisplay = true
            rangeBarBody.needsDisplay = true
            needsDisplay = true
        }
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? PeekHeaderAndTabsView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at point: NSPoint) -> Any? {
        if closeButton.accessibilityFrame().contains(point) { return closeButton }
        guard let kids = accessibilityChildren() else { return nil }
        for child in kids.reversed() {
            if let el = child as? NSAccessibilityElement, el.accessibilityFrame().contains(point) { return el }
            if let sub = child as? NSView, sub.accessibilityFrame().contains(point) { return sub.accessibilityHitTest(point) ?? sub }
        }
        return nil
    }

    /// The kind glyph badge (`qp-glyph`, 22 × 22), 8 pt to the right of the round close circle.
    var kindGlyphRect: CGRect {
        CGRect(x: closeButtonRect.maxX + 8.0, y: (Self.titleBarHeight - 22.0) * 0.5, width: 22.0, height: 22.0)
    }

    override public func accessibilityChildren() -> [Any]? {
        recomputeHitRects()
        let loc = localizer
        let inset = CGFloat(PeekPanelMetrics.contentInsetX)
        let width = max(0, bounds.width - 2 * inset)
        let titleX = kindGlyphRect.maxX + 8.0
        let titleEnd = titleBar.hasOpenButton ? openButtonRect.minX - 10 : bounds.width - inset
        var parts: [PeekSpokenPart] = [
            .text(
                titleBar.kindLabel.isEmpty ? titleBar.title : "\(titleBar.title) \u{00B7} \(titleBar.kindLabel)",
                rect: CGRect(x: titleX, y: 0, width: max(0, titleEnd - titleX), height: Self.titleBarHeight)
            )
        ]
        if titleBar.hasOpenButton {
            parts.append(.button(loc.string("peek.bar.open"), rect: openButtonRect, help: tooltipForPart(.open)) { [weak self] in self?.onOpen?() })
        }

        let top = Self.titleBarHeight
        let quote = head.rightColumnMode == .none ? nil : head.quoteColumn
        let leftWidth = quote == nil ? width : (width * 0.6).rounded()
        parts += [
            .text(
                [head.eyebrowBold, head.eyebrowMuted].filter { !$0.isEmpty }.joined(separator: " "),
                rect: CGRect(x: inset, y: top + 12, width: leftWidth, height: 16)
            ),
            .text(
                PeekSpokenPart.joined([head.answerValue, head.answerWord].filter { !$0.isEmpty }.joined(separator: " "), head.pillText),
                rect: CGRect(x: inset, y: top + 32, width: leftWidth, height: 32)
            ),
            .text(head.sentence, rect: dilutedCostPlace?.sentenceRect ?? CGRect(x: inset, y: top + 68, width: leftWidth, height: 18))
        ]
        if let place = dilutedCostPlace, let cost = head.dilutedCost {
            parts.append(.button(cost.spoken, rect: place.buttonRect, help: dilutedCostHelp) { [weak self] in
                self?.onShowSection?(PeekDetailsScrollView.dilutedCostSection)
            })
        }
        if let quote {
            parts += spokenQuote(quote, x: inset + leftWidth, width: width - leftWidth, top: top)
        }

        var children: [Any] = [closeButton] + parts.compactMap { $0.element(in: self) }
        for (id, rect) in tabHitRects {
            guard let tab = tabRow.tabs.first(where: { $0.id == id }) else { continue }
            children.append(KeelChoiceElement.make(label: tab.title, rect: rect, in: self, isSelected: tab.isSelected) { [weak self] in
                self?.onSelectTab?(id)
            })
        }
        for (id, rect) in rightSegmentHitRects {
            guard let segment = tabRow.rightSegments.first(where: { $0.id == id }) else { continue }
            children.append(KeelChoiceElement.make(
                label: segment.title, help: segment.tooltip, rect: rect, in: self, isSelected: segment.isSelected
            ) { [weak self] in self?.chooseSegment(id) })
        }
        return children
    }

    private func spokenQuote(_ quote: PeekHeadQuoteColumnViewModel, x: CGFloat, width: CGFloat, top: CGFloat) -> [PeekSpokenPart] {
        func line(_ y: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: x, y: top + y, width: width, height: height) }
        if head.rightColumnMode == .side {
            var parts = quote.sideRows.enumerated().map { index, row in
                PeekSpokenPart.text(row.label, row.value, rect: line(24 + CGFloat(index) * 20, 20))
            }
            let foot = PeekSpokenPart.joined(quote.sessionLabel, quote.timeText)
            parts.append(.text(foot, rect: line(24 + CGFloat(quote.sideRows.count) * 20, 18), help: quote.sessionTooltip))
            return parts
        }
        return [
            .text(quote.symbol, PeekSpokenPart.joined(quote.lastText, quote.changeText), rect: line(25, 42)),
            .text(PeekSpokenPart.joined(quote.sessionLabel, quote.bidAskOrReplayText), rect: line(70, 18), help: quote.sessionTooltip)
        ]
    }

    private func chooseSegment(_ id: String) {
        switch tabRow.rightControlKind {
        case .chartRange: PeekChartRange(rawValue: id).map { onSelectRange?($0) }
        case .contractPicture: PeekContractPictureMode(rawValue: id).map { onSelectPictureMode?($0) }
        case .none: break
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var preferredHeight: CGFloat {
        Self.titleBarHeight + Self.headHeight + (tabRow.isVisible ? Self.tabRowHeight : 0)
    }

    // MARK: - Geometry Computation

    private func placeDilutedCost(leftWidth: CGFloat) -> DilutedCostPlace? {
        guard let cost = head.dilutedCost else { return nil }
        let sentence = head.sentence + " \u{00B7} "
        let x = CGFloat(PeekPanelMetrics.contentInsetX), y = Self.titleBarHeight + 68
        let chevron: CGFloat = 13
        var size: CGFloat = 13
        while true {
            let sentenceFont = KeelTypography.systemFont(ofSize: size, weight: .regular, tabularDigits: true)
            let costFont = KeelTypography.systemFont(ofSize: size, weight: .medium, tabularDigits: true)
            let sentenceWidth = KeelTypography.measureSingleLine(sentence, font: sentenceFont).width
            let costWidth = ceil(KeelTypography.measureSingleLine(cost.headText, font: costFont).width) + 1
            // The panel keeps its width: a long line is a little smaller, not cut off.
            if sentenceWidth + costWidth + chevron > leftWidth, size > 10 {
                size -= 0.5
                continue
            }
            let textX = x + sentenceWidth
            return DilutedCostPlace(
                sentence: sentence, sentenceFont: sentenceFont,
                sentenceRect: CGRect(x: x, y: y, width: ceil(sentenceWidth) + 1, height: 18), costFont: costFont,
                buttonRect: CGRect(x: textX - 4, y: y, width: costWidth + chevron + 6, height: 18),
                textRect: CGRect(x: textX, y: y, width: costWidth, height: 18),
                chevronRect: CGRect(x: textX + costWidth + 2, y: y + 5, width: 8, height: 8)
            )
        }
    }

    private func recomputeHitRects() {
        dilutedCostPlace = placeDilutedCost(leftWidth: headLeftWidth ?? (bounds.width - 2 * CGFloat(PeekPanelMetrics.contentInsetX)) * 0.6)
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 80, bounds.width - insetX)

        // 1. Title Bar (`y = 0..52`): 14 pt round glass close at 19/19, and Open 14 pt from the right centered in 52 (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
        closeButton.placeInHead()
        closeButtonRect = CGRect(
            x: KeelPanelCloseButton.edgeInset,
            y: KeelPanelCloseButton.edgeInset,
            width: KeelPanelCloseButton.discSize,
            height: KeelPanelCloseButton.discSize
        )

        if titleBar.hasOpenButton {
            let openLabel = localizer.string("peek.bar.open")
            let openFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
            let openW = max(54.0, ceil(KeelTypography.measureSingleLine(openLabel, font: openFont).width + 24.0))
            let openInset = Self.titleBarEdgeInset
            let barRightEdge = max(insetX + 80, bounds.width - openInset)
            openButtonRect = CGRect(
                x: barRightEdge - openW,
                y: (Self.titleBarHeight - 24.0) * 0.5,
                width: openW,
                height: 24.0
            )
        } else {
            openButtonRect = .zero
        }

        // 3. Tab Row (`y = 134..162`, plus `8 pt` bottom margin to `170`)
        tabHitRects.removeAll()
        rightSegmentHitRects.removeAll()

        guard tabRow.isVisible else { return }
        let rowTop = Self.titleBarHeight + Self.headHeight
        let tabFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let segmentFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let rightWidth = tabRow.rightControlKind == .none || tabRow.isRightControlHiddenKeepingPlace ? 0
            : tabRow.rightSegments.reduce(12 + Self.rangeAir * 2) { $0 + segmentWidth($1.title, font: segmentFont) }

        if tabRow.hasMultipleTabs, !tabRow.tabs.isEmpty {
            // `qp-tabs`: a capsule of 28 pt with tabs of one width, 3 pt between them.
            let widths = tabRow.tabs.map { KeelTypography.measureSingleLine($0.title, font: tabFont).width }
            let count = CGFloat(widths.count), gaps = 3 * (count - 1) + 6
            let even = max(62, (widths.max() ?? 0) + 20), room = rightEdge - insetX - rightWidth - gaps
            // Where they do not fit beside the range each takes what its own name needs.
            let spare = max(4, min(20, (room - widths.reduce(0, +)) / count))
            var cursorX = insetX + 3
            for (place, tab) in tabRow.tabs.enumerated() {
                let width = even * count <= room ? even : widths[place] + spare
                tabHitRects.append((tab.id, CGRect(x: cursorX, y: rowTop + 3, width: width, height: 22)))
                cursorX += width + 3
            }
        }

        if tabRow.rightControlKind != .none,
           !tabRow.isRightControlHiddenKeepingPlace,
           !tabRow.rightSegments.isEmpty {
            var widths: [CGFloat] = []
            for seg in tabRow.rightSegments {
                widths.append(segmentWidth(seg.title, font: segmentFont))
            }
            let totalInnerW = widths.reduce(0, +)
            let cellH = 28.0 - Self.rangeAir * 2.0
            var cursorX = rightEdge - Self.rangeAir - totalInnerW
            for (idx, seg) in tabRow.rightSegments.enumerated() {
                let w = widths[idx]
                let rect = CGRect(x: cursorX, y: rowTop + Self.rangeAir, width: w, height: cellH)
                rightSegmentHitRects.append((seg.id, rect))
                cursorX += w
            }
        }
    }

    private func segmentWidth(_ title: String, font: NSFont) -> CGFloat {
        max(tabRow.rightSegments.count <= 2 ? 52 : 34, ceil(KeelTypography.measureSingleLine(title, font: font).width + 16))
    }

    override public func layout() {
        super.layout()
        recomputeHitRects()
        syncGlassControls()
    }

    private func syncGlassControls() {
        // 1. Open capsule button
        openBody.isHidden = !titleBar.hasOpenButton || openButtonRect.isEmpty
        if !openBody.isHidden {
            if openBody.frame != openButtonRect { openBody.frame = openButtonRect }
            openBody.needsDisplay = true
        }

        // 2. Tabs bar + clear glass lens + words overlay
        if tabRow.isVisible, let first = tabHitRects.first, let last = tabHitRects.last {
            let track = first.rect.union(last.rect).insetBy(dx: -3, dy: -3)
            tabBarBody.isHidden = false
            tabLens.isHidden = false
            tabWordsOverlay.isHidden = false
            if tabBarBody.frame != track { tabBarBody.frame = track }
            if tabWordsOverlay.frame != track { tabWordsOverlay.frame = track }

            let ids = tabHitRects.map(\.id)
            if let selectedItem = tabRow.tabs.first(where: \.isSelected),
               let selectedHit = tabHitRects.first(where: { $0.id == selectedItem.id }) {
                let target = KeelDropWay.Place(middle: selectedHit.rect.midX, width: selectedHit.rect.width)
                let sameSet = ids == lastTabIds && abs(lastTabRowWidth - bounds.width) <= 0.5
                if !sameSet || lastSelectedTabId == nil {
                    tabLens.put(target, y: selectedHit.rect.minY, height: selectedHit.rect.height)
                } else if selectedItem.id != lastSelectedTabId {
                    tabLens.glide(to: target, low: first.rect.minX, high: last.rect.maxX)
                }
                lastTabIds = ids
                lastSelectedTabId = selectedItem.id
                lastTabRowWidth = bounds.width
            }
            tabBarBody.needsDisplay = true
            tabWordsOverlay.needsDisplay = true
        } else {
            tabBarBody.isHidden = true
            tabLens.isHidden = true
            tabWordsOverlay.isHidden = true
            lastTabIds = []
            lastSelectedTabId = nil
        }

        // 3. Right segmented control (1D / 5D / 1M / 1Y or Payoff | Price): 28 pt glass capsule with 2 pt air
        if tabRow.isVisible, let first = rightSegmentHitRects.first, let last = rightSegmentHitRects.last {
            let track = first.rect.union(last.rect).insetBy(dx: -Self.rangeAir, dy: -Self.rangeAir)
            rangeBarBody.isHidden = false
            rangeContainer.isHidden = false
            if rangeBarBody.frame != track { rangeBarBody.frame = track }
            if rangeContainer.frame != track { rangeContainer.frame = track }
            let localBounds = rangeContainer.bounds
            for view in [rangeWordsView, rangeOverWordsView, rangeBrightWordsView] where view.frame != localBounds {
                view.frame = localBounds
            }
            let offscreen = OffscreenRenderer.isRenderingOffscreen
            rangeWordsView.isHidden = offscreen
            rangeThumbBody.isHidden = offscreen
            rangeLens.isHidden = offscreen
            rangeOverWordsView.isHidden = offscreen
            rangeBrightWordsView.isHidden = offscreen
            rangeBrightMaskLayer.cornerRadius = max(2, (localBounds.height - Self.rangeAir * 2) * 0.5)

            let ids = rightSegmentHitRects.map(\.id)
            if rangeDrag == nil,
               let selectedSeg = tabRow.rightSegments.first(where: \.isSelected),
               let selectedHit = rightSegmentHitRects.first(where: { $0.id == selectedSeg.id }) {
                let localRect = selectedHit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
                let target = KeelDropWay.Place(middle: localRect.midX, width: localRect.width)
                let sameTrack = ids == lastRangeIds && lastRangeTrackFrame == track
                syncRangeThumbCompanion(enabled: true)
                if !sameTrack || lastSelectedRangeId == nil {
                    rangeThumbBody.frame = localRect
                    rangeThumbBody.layoutSubtreeIfNeeded()
                    rangeLens.put(target, y: Self.rangeAir, height: localRect.height)
                } else if selectedSeg.id != lastSelectedRangeId {
                    let from = rangeLivePlace
                    rangeLivePlace = nil
                    rangeThumbBody.frame = localRect
                    rangeThumbBody.layoutSubtreeIfNeeded()
                    rangeLens.glide(to: target, from: from, low: Self.rangeAir, high: localBounds.width - Self.rangeAir)
                }
                lastRangeIds = ids
                lastSelectedRangeId = selectedSeg.id
                lastRangeTrackFrame = track
            }
            rangeBarBody.needsDisplay = true
            rangeThumbBody.needsDisplay = true
            for view in [rangeWordsView, rangeOverWordsView, rangeBrightWordsView] {
                view.needsDisplay = true
            }
        } else {
            rangeBarBody.isHidden = true
            rangeContainer.isHidden = true
            rangeDrag = nil
            rangeLivePlace = nil
            if isRangeHeld { setRangeHeld(false) }
            lastRangeIds = []
            lastSelectedRangeId = nil
            lastRangeTrackFrame = .zero
        }
    }

    private var rangeTrackRect: CGRect {
        guard let first = rightSegmentHitRects.first, let last = rightSegmentHitRects.last else { return .zero }
        return first.rect.union(last.rect).insetBy(dx: -Self.rangeAir, dy: -Self.rangeAir)
    }

    private func setRangeHeld(_ on: Bool) {
        isRangeHeld = on
        let useGlass = !rangeLens.isPlain
        let duration: CFTimeInterval = theme.reduceMotion ? 0 : (on ? 0.12 : 0.28)
        let timing = CAMediaTimingFunction(name: on ? .easeOut : .easeInEaseOut)
        func animate(_ layer: CALayer?, _ key: String, _ to: CGFloat) {
            guard let layer else { return }
            if duration > 0 {
                let anim = CABasicAnimation(keyPath: key)
                anim.fromValue = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
                anim.toValue = to
                anim.duration = duration
                anim.timingFunction = timing
                layer.setValue(to, forKeyPath: key)
                layer.add(anim, forKey: key)
            } else {
                layer.removeAnimation(forKey: key)
                layer.setValue(to, forKeyPath: key)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animate(rangeLens.layer, "opacity", on && useGlass ? 1 : 0)
        animate(rangeThumbBody.layer, "opacity", on && useGlass ? 0 : 1)
        animate(rangeBrightWordsView.layer, "opacity", on && useGlass ? 0 : 1)
        animate(rangeWordsView.layer, "opacity", on && useGlass ? 0 : 1)
        animate(rangeOverWordsView.layer, "opacity", on && useGlass ? 1 : 0)
        CATransaction.commit()
        rangeWordsView.needsDisplay = true
    }

    private func localRangeCells() -> [CGRect] {
        let track = rangeTrackRect
        return rightSegmentHitRects.map { $0.rect.offsetBy(dx: -track.minX, dy: -track.minY) }
    }

    private func followRangeDrag(localX: CGFloat, isFar: Bool, startIndex: Int) {
        let cells = localRangeCells()
        guard !cells.isEmpty, cells.indices.contains(startIndex) else { return }
        let useSwell = !rangeLens.isPlain && !theme.reduceMotion
        let extraW: CGFloat = useSwell ? 6 : 0
        let heightScale: CGFloat = useSwell ? 1.3 : 1
        let place: KeelDropWay.Place
        if isFar {
            let home = cells[startIndex]
            place = KeelDropWay.Place(middle: home.midX, width: home.width + extraW, height: heightScale)
        } else {
            let clamped = min(max(localX, cells[0].midX), cells[cells.count - 1].midX)
            let k = cells.lastIndex { $0.midX <= clamped } ?? 0
            let next = min(k + 1, cells.count - 1)
            let share = next == k ? 0 : (clamped - cells[k].midX) / max(1, cells[next].midX - cells[k].midX)
            let width = cells[k].width + (cells[next].width - cells[k].width) * share + extraW
            place = KeelDropWay.Place(middle: clamped, width: width, height: heightScale)
        }
        rangeLivePlace = place
        // Keep `rangeThumbBody` (an NSView) untouched while hidden under the glass lens; move it directly only when plain.
        syncRangeThumbCompanion(enabled: false)
        rangeLens.hold(at: place)
        if rangeLens.isPlain {
            let cellH = max(4, rangeContainer.bounds.height - Self.rangeAir * 2)
            rangeThumbBody.frame = CGRect(x: place.middle - place.width * 0.5, y: Self.rangeAir, width: place.width, height: cellH)
            rangeThumbBody.layoutSubtreeIfNeeded()
        }
    }

    // MARK: - Pointer & Title-Bar Drag / Double-Click (`PANEL.md` R2)

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func partAt(_ point: CGPoint) -> HoverPart {
        if titleBar.hasOpenButton && openButtonRect.contains(point) {
            return .open
        }
        if point.y >= 0 && point.y <= Self.titleBarHeight {
            return .titleBar
        }
        if sessionBadgeRect.width > 0 && sessionBadgeRect.contains(point) {
            return .sessionBadge
        }
        if dilutedCostPlace?.buttonRect.contains(point) == true {
            return .dilutedCost
        }
        for (id, rect) in tabHitRects where rect.contains(point) {
            return .tab(id)
        }
        for (id, rect) in rightSegmentHitRects where rect.contains(point) {
            return .rightSegment(id)
        }
        return .none
    }

    /// The reason of a dash, else where the click leads.
    private var dilutedCostHelp: String? {
        head.dilutedCost.map { $0.reason ?? localizer.string("dilutedCost.open.tip") }
    }

    private func tooltipForPart(_ part: HoverPart) -> String? {
        switch part {
        case .open:
            return titleBar.openTooltip.isEmpty ? nil : "\(titleBar.openTooltip) (Return)"
        case .titleBar:
            return titleBar.dragTooltip
        case .sessionBadge:
            return head.quoteColumn?.sessionTooltip
        case .dilutedCost:
            return dilutedCostHelp
        case .tab:
            return nil
        case .rightSegment(let segId):
            return tabRow.rightSegments.first(where: { $0.id == segId })?.tooltip
        case .none:
            return nil
        }
    }

    override public func mouseMoved(with event: NSEvent) {
        recomputeHitRects()
        let pt = convert(event.locationInWindow, from: nil)
        let hit = partAt(pt)
        if hit != hoveredPart {
            hoveredPart = hit
            toolTip = tooltipForPart(hit)
            openBody.needsDisplay = true
            tabWordsOverlay.needsDisplay = true
            rangeWordsView.needsDisplay = true
            rangeBarBody.needsDisplay = true
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredPart != .none {
            hoveredPart = .none
            toolTip = nil
            openBody.needsDisplay = true
            tabWordsOverlay.needsDisplay = true
            rangeWordsView.needsDisplay = true
            rangeBarBody.needsDisplay = true
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        recomputeHitRects()
        let pt = convert(event.locationInWindow, from: nil)
        let hit = partAt(pt)
        pressedPart = hit
        isDraggingTitleBar = false
        rangeDrag = nil

        if hit == .titleBar {
            if event.clickCount >= 2 {
                pressedPart = .none
                onDoubleClickTitleBar?()
                return
            }
            isDraggingTitleBar = true
            dragStartScreenPoint = NSEvent.mouseLocation
            onBeginTitleDrag?()
        } else if case .rightSegment(let segId) = hit,
                  let selectedIdx = tabRow.rightSegments.firstIndex(where: \.isSelected),
                  let hitIdx = rightSegmentHitRects.firstIndex(where: { $0.id == segId }) {
            let track = rangeTrackRect
            let cells = localRangeCells()
            let localX = pt.x - track.minX
            let dx = hitIdx == selectedIdx ? cells[selectedIdx].midX - localX : 0
            rangeDrag = (startX: pt.x, startIndex: selectedIdx, dx: dx, moved: false, isFar: false)
            KeelPointer.cancelDrag = { [weak self] in self?.cancelRangeDragOnly() ?? false }
            syncRangeThumbCompanion(enabled: false)
            setRangeHeld(true)
            if hitIdx == selectedIdx, !rangeLens.isPlain, !theme.reduceMotion {
                let home = cells[selectedIdx]
                let lifted = KeelDropWay.Place(middle: home.midX, width: home.width + 6, height: 1.3)
                rangeLivePlace = lifted
                rangeLens.hold(at: lifted)
            }
        }
        openBody.needsDisplay = true
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        if isDraggingTitleBar {
            let currentScreen = NSEvent.mouseLocation
            let dx = currentScreen.x - dragStartScreenPoint.x
            // Screen Y grows upward; workspace flipped Y grows downward.
            let dy = dragStartScreenPoint.y - currentScreen.y
            onUpdateTitleDrag?(dx, dy)
            return
        }
        guard var drag = rangeDrag else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !drag.moved, abs(pt.x - drag.startX) < 3 { return }
        drag.moved = true
        let track = rangeTrackRect
        drag.isFar = pt.y < track.minY - 32 || pt.y > track.maxY + 32
        rangeDrag = drag
        followRangeDrag(localX: pt.x - track.minX + drag.dx, isFar: drag.isFar, startIndex: drag.startIndex)
    }

    override public func mouseUp(with event: NSEvent) {
        if isDraggingTitleBar {
            isDraggingTitleBar = false
            pressedPart = .none
            onEndTitleDrag?()
            needsDisplay = true
            return
        }

        if let drag = rangeDrag {
            rangeDrag = nil
            KeelPointer.cancelDrag = nil
            let wasPressed = pressedPart
            pressedPart = .none
            recomputeHitRects()
            let pt = convert(event.locationInWindow, from: nil)
            let nowHit = partAt(pt)
            let cells = localRangeCells()

            if drag.moved {
                if cells.isEmpty {
                    rangeLivePlace = nil
                } else if drag.isFar {
                    let home = cells[min(drag.startIndex, cells.count - 1)]
                    let from = rangeLivePlace
                    rangeLivePlace = nil
                    syncRangeThumbCompanion(enabled: true)
                    rangeThumbBody.frame = home
                    rangeThumbBody.layoutSubtreeIfNeeded()
                    rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: from, low: Self.rangeAir, high: rangeContainer.bounds.width - Self.rangeAir)
                } else if let live = rangeLivePlace,
                          let nearestIdx = cells.indices.min(by: { abs(cells[$0].midX - live.middle) < abs(cells[$1].midX - live.middle) }),
                          nearestIdx < rightSegmentHitRects.count {
                    let chosenId = rightSegmentHitRects[nearestIdx].id
                    let target = KeelDropWay.Place(middle: cells[nearestIdx].midX, width: cells[nearestIdx].width)
                    if chosenId == lastSelectedRangeId {
                        rangeLivePlace = nil
                        syncRangeThumbCompanion(enabled: true)
                        rangeThumbBody.frame = cells[nearestIdx]
                        rangeThumbBody.layoutSubtreeIfNeeded()
                        rangeLens.glide(to: target, from: live, low: Self.rangeAir, high: rangeContainer.bounds.width - Self.rangeAir)
                    } else {
                        syncRangeThumbCompanion(enabled: true)
                        chooseSegment(chosenId)
                    }
                }
            } else if case .rightSegment(let segId) = nowHit, wasPressed == nowHit {
                syncRangeThumbCompanion(enabled: true)
                if segId == lastSelectedRangeId, let live = rangeLivePlace, drag.startIndex < cells.count {
                    let home = cells[drag.startIndex]
                    rangeLivePlace = nil
                    rangeThumbBody.frame = home
                    rangeThumbBody.layoutSubtreeIfNeeded()
                    rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: live, low: Self.rangeAir, high: rangeContainer.bounds.width - Self.rangeAir)
                } else {
                    chooseSegment(segId)
                }
            } else if let live = rangeLivePlace, drag.startIndex < cells.count {
                let home = cells[drag.startIndex]
                rangeLivePlace = nil
                syncRangeThumbCompanion(enabled: true)
                rangeThumbBody.frame = home
                rangeThumbBody.layoutSubtreeIfNeeded()
                rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: live, low: Self.rangeAir, high: rangeContainer.bounds.width - Self.rangeAir)
            } else {
                syncRangeThumbCompanion(enabled: true)
            }
            setRangeHeld(false)
            needsDisplay = true
            return
        }

        let wasPressed = pressedPart
        pressedPart = .none
        recomputeHitRects()
        let pt = convert(event.locationInWindow, from: nil)
        let nowHit = partAt(pt)
        openBody.needsDisplay = true
        needsDisplay = true

        guard wasPressed == nowHit else { return }
        switch nowHit {
        case .open:
            onOpen?()
        case .tab(let tabId):
            onSelectTab?(tabId)
        case .rightSegment(let segId):
            chooseSegment(segId)
        case .dilutedCost:
            onShowSection?(PeekDetailsScrollView.dilutedCostSection)
        case .titleBar, .sessionBadge, .none:
            break
        }
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        recomputeHitRects()
        syncGlassControls()
        sessionBadgeRect = .zero
        drawTitleBar()
        drawHead()
    }

    private func drawTitleBar() {
        let barH = Self.titleBarHeight
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 80, bounds.width - insetX)

        // Bottom hairline separator (`box-shadow: inset 0 -1px 0 var(--sep)`)
        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: 0, y: barH - 0.5))
        sep.line(to: CGPoint(x: bounds.width, y: barH - 0.5))
        theme.separator.setStroke()
        sep.stroke()

        // 1. Kind glyph badge (`qp-glyph`, 22 × 22, radius 7), 8 pt after the round close circle
        let glyphRect = kindGlyphRect
        let glyphColors = PeekThemePalette.glyphBadgeColors(for: titleBar.glyphTone, theme: theme)
        KeelDrawing.fillRoundedRect(glyphRect, radius: 7.0, color: glyphColors.fill)
        PeekThemePalette.drawIcon(
            named: titleBar.glyphName,
            in: glyphRect.insetBy(dx: 4.5, dy: 4.5),
            pointSize: 11.5,
            color: glyphColors.foreground
        )

        // 2. `Open` capsule button (`qp-open`, height 24, radius 12) lives on `openBody`
        var titleMaxX = rightEdge
        if titleBar.hasOpenButton {
            titleMaxX = openButtonRect.minX - 10.0
        }

        // 3. Title (`**NVDA** · Position`, 13 pt)
        let titleStartX = glyphRect.maxX + 8.0
        let titleWidth = max(0, titleMaxX - titleStartX)
        if titleWidth > 12 {
            let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
            let mutedFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail

            let attributed = NSMutableAttributedString(
                string: titleBar.title,
                attributes: [
                    .font: boldFont,
                    .foregroundColor: theme.muted,
                    .paragraphStyle: paragraph
                ]
            )
            if !titleBar.kindLabel.isEmpty {
                attributed.append(
                    NSAttributedString(
                        string: " \u{00B7} \(titleBar.kindLabel)",
                        attributes: [
                            .font: mutedFont,
                            .foregroundColor: theme.muted,
                            .paragraphStyle: paragraph
                        ]
                    )
                )
            }
            let textSize = attributed.size()
            let drawRect = CGRect(
                x: titleStartX,
                y: (barH - textSize.height) * 0.5,
                width: titleWidth,
                height: ceil(textSize.height)
            )
            attributed.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawHead() {
        let topY = Self.titleBarHeight
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 120, bounds.width - insetX)

        // Right Column (`qp-hr`: `.quote` or `.side`)
        var rightColumnMinX = rightEdge
        if let q = head.quoteColumn, head.rightColumnMode != .none {
            switch head.rightColumnMode {
            case .quote:
                rightColumnMinX = drawHeadStandardQuoteColumn(q, topY: topY, rightEdge: rightEdge)
            case .side:
                rightColumnMinX = drawHeadSideColumn(q, topY: topY, rightEdge: rightEdge)
            case .none:
                break
            }
        }

        let leftColMaxX: CGFloat = (head.rightColumnMode == .none)
            ? rightEdge
            : max(insetX + 140.0, rightColumnMinX - 16.0)
        let leftColWidth = max(40.0, leftColMaxX - insetX)

        // 1. Eyebrow (`qp-eye`, y = topY + 12, height 16)
        let eyeY = topY + 12.0
        let eyeBoldFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let eyeMutedFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let boldW = min(leftColWidth, KeelTypography.measureSingleLine(head.eyebrowBold, font: eyeBoldFont).width + 1.0)
        KeelTypography.drawSingleLine(
            head.eyebrowBold,
            in: CGRect(x: insetX, y: eyeY, width: boldW, height: 16.0),
            font: eyeBoldFont,
            color: theme.muted
        )
        let mutedStartX = insetX + boldW + 5.0
        if !head.eyebrowMuted.isEmpty && leftColMaxX > mutedStartX + 8.0 {
            KeelTypography.drawSingleLine(
                head.eyebrowMuted,
                in: CGRect(x: mutedStartX, y: eyeY, width: leftColMaxX - mutedStartX, height: 16.0),
                font: eyeMutedFont,
                color: theme.muted
            )
        }

        // 2. Answer line (`qp-ans`, y = topY + 32, height 32; beside `.quote` may extend 56 pt into the change line gap per `panel.css` line 57)
        let ansY = topY + 32.0
        let answerMaxX: CGFloat = (head.rightColumnMode == .quote)
            ? min(rightEdge, leftColMaxX + 56.0)
            : leftColMaxX
        drawAnswerLine(atY: ansY, minX: insetX, maxX: answerMaxX)

        // 3. Kind sentence (`qp-say`, y = topY + 68, height 18)
        let sayY = topY + 68.0
        headLeftWidth = leftColWidth
        dilutedCostPlace = placeDilutedCost(leftWidth: leftColWidth)
        if let place = dilutedCostPlace, let cost = head.dilutedCost {
            if hoveredPart == .dilutedCost || pressedPart == .dilutedCost {
                KeelDrawing.fillRoundedRect(place.buttonRect, radius: 5, color: theme.text.withAlphaComponent(pressedPart == .dilutedCost ? 0.16 : 0.09))
            }
            KeelTypography.drawSingleLine(place.sentence, in: place.sentenceRect, font: place.sentenceFont, color: theme.muted)
            KeelTypography.drawSingleLine(cost.headText, in: place.textRect, font: place.costFont, color: theme.text)
            KeelDrawing.drawChevron(direction: .right, in: place.chevronRect, lineWidth: 1, color: theme.muted)
            return
        }
        let sayFont = PeekFittingText.font(for: head.sentence, size: 13, smallest: 11, width: leftColWidth)
        KeelTypography.drawSingleLine(
            head.sentence,
            in: CGRect(x: insetX, y: sayY, width: leftColWidth, height: 18.0),
            font: sayFont,
            color: theme.muted
        )
    }

    private func drawAnswerLine(atY ansY: CGFloat, minX: CGFloat, maxX: CGFloat) {
        // `Bought 1,200.5 @ 177.20 Sep 15 9:31 AM` stands there whole, and smaller where it has to be.
        var sizes: (value: CGFloat, word: CGFloat) = (26, 13)
        func fonts() -> (value: NSFont, word: NSFont) {
            (KeelTypography.systemFont(ofSize: sizes.value, weight: .semibold, tabularDigits: true),
             KeelTypography.systemFont(ofSize: sizes.word, weight: .regular, tabularDigits: true))
        }
        func fits() -> Bool {
            let fonts = fonts(), word = head.answerWord.isEmpty ? 0 : 9 + ceil((head.answerWord as NSString).size(withAttributes: [.font: fonts.word]).width)
            return ceil((head.answerValue as NSString).size(withAttributes: [.font: fonts.value]).width) + word <= maxX - minX
        }
        while !fits(), sizes.value > 17 {
            sizes = (sizes.value - 1, max(11, sizes.word - 0.5))
        }
        let (valFont, wordFont) = fonts()
        let pillFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)

        // Beside the side column the answer is the price itself.
        let isFrozen = head.isAnswerStanding || head.rightColumnMode == .side && head.quoteColumn?.isFrozen == true
        let valColor = PeekThemePalette.foreground(
            for: head.answerTone,
            colorRole: head.answerColorRole,
            theme: theme
        ).withAlphaComponent(isFrozen ? Self.frozenAlpha : 1)
        let valSize = (head.answerValue as NSString).size(withAttributes: [.font: valFont])
        let valDrawW = min(max(0, maxX - minX), ceil(valSize.width))
        let valDrawY = ansY + (32.0 - valSize.height) * 0.5
        KeelTypography.drawSingleLine(
            head.answerValue,
            in: CGRect(x: minX, y: ansY, width: valDrawW, height: 32.0),
            font: valFont,
            color: valColor
        )

        // Match word baseline to the 26 pt answer figure (`display: flex; align-items: baseline`)
        let valBaselineY = valDrawY + valFont.ascender
        var cursorX = minX + valDrawW

        if !head.answerWord.isEmpty {
            cursorX += 8.0
            let wordColor = PeekThemePalette.foreground(
                for: head.answerWordTone,
                colorRole: head.answerWordColorRole,
                theme: theme
            ).withAlphaComponent(isFrozen ? Self.frozenAlpha : 1)
            let wordSize = (head.answerWord as NSString).size(withAttributes: [.font: wordFont])
            let wordW = min(max(0, maxX - cursorX), ceil(wordSize.width) + 1.0)
            if wordW > 4.0 {
                let wordTopY = valBaselineY - wordFont.ascender
                (head.answerWord as NSString).draw(
                    with: CGRect(x: cursorX, y: wordTopY, width: wordW, height: ceil(wordSize.height)),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: wordFont,
                        .foregroundColor: wordColor
                    ]
                )
                cursorX += min(wordW, ceil(wordSize.width))
            }
        }

        if let pillText = head.pillText, !pillText.isEmpty {
            cursorX += 8.0
            let textW = KeelTypography.measureSingleLine(pillText, font: pillFont).width
            let pillW = ceil(textW + 14.0)
            if cursorX + pillW <= maxX + 2.0 {
                let pillRect = CGRect(x: cursorX, y: ansY + 6.0, width: pillW, height: 20.0)
                let colors = PeekThemePalette.pillColors(
                    for: head.pillTone,
                    colorRole: head.pillColorRole,
                    theme: theme
                )
                KeelDrawing.fillRoundedRect(pillRect, radius: 10.0, color: colors.fill)
                KeelTypography.drawSingleLine(
                    pillText,
                    in: pillRect,
                    font: pillFont,
                    color: head.isAnswerStanding ? colors.foreground.withAlphaComponent(Self.frozenAlpha) : colors.foreground,
                    alignment: .center
                )
            }
        }
    }

    /// How pale a price is drawn that stands still, as in the tiles of Charts.
    private static let frozenAlpha: CGFloat = 0.55

    private func drawHeadStandardQuoteColumn(
        _ q: PeekHeadQuoteColumnViewModel,
        topY: CGFloat,
        rightEdge: CGFloat
    ) -> CGFloat {
        let lastFont = KeelTypography.systemFont(ofSize: 20, weight: .semibold, tabularDigits: true)
        let qSymFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let chgFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
        let baFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let sessFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

        var minColX = rightEdge

        // Row 1 (`y = topY + 25`, height 24): optional muted symbol prefix + 20 pt last price
        let row1Y = topY + 25.0
        let lastSize = (q.lastText as NSString).size(withAttributes: [.font: lastFont])
        let lastW = ceil(lastSize.width) + 1.0
        let lastX = rightEdge - lastW
        KeelTypography.drawSingleLine(
            q.lastText,
            in: CGRect(x: lastX, y: row1Y, width: lastW, height: 24.0),
            font: lastFont,
            color: theme.text.withAlphaComponent(q.isFrozen ? Self.frozenAlpha : 1),
            alignment: .right
        )
        minColX = min(minColX, lastX)

        if q.hasSymbolPrefix && !q.symbol.isEmpty {
            let symSize = (q.symbol as NSString).size(withAttributes: [.font: qSymFont])
            let symW = ceil(symSize.width) + 1.0
            let symX = lastX - 3.0 - symW
            let lastBaseline = row1Y + (24.0 - lastSize.height) * 0.5 + lastFont.ascender
            let symTopY = lastBaseline - qSymFont.ascender - 1.5
            (q.symbol as NSString).draw(
                at: CGPoint(x: symX, y: symTopY),
                withAttributes: [.font: qSymFont, .foregroundColor: theme.muted]
            )
            minColX = min(minColX, symX)
        }

        // Row 2 (`y = topY + 51`, height 16): signed change & percent
        // With the symbol before it the line of the price is a little higher.
        let lower: CGFloat = q.hasSymbolPrefix && !q.symbol.isEmpty ? 2.5 : 0
        let row2Y = topY + 51.0 + lower
        let chgW = KeelTypography.measureSingleLine(q.changeText, font: chgFont).width + 2.0
        let chgX = rightEdge - chgW
        let chgColor = PeekThemePalette.foreground(
            for: q.changeTone,
            colorRole: q.changeColorRole,
            theme: theme
        ).withAlphaComponent(q.isFrozen ? Self.frozenAlpha : 1)
        KeelTypography.drawSingleLine(
            q.changeText,
            in: CGRect(x: chgX, y: row2Y, width: chgW, height: 16.0),
            font: chgFont,
            color: chgColor,
            alignment: .right
        )
        minColX = min(minColX, chgX)

        // Row 3 (`y = topY + 70`, height 18): `[Session]` pill + `bid × ask`
        let row3Y = topY + 70.0 + lower
        let baW = KeelTypography.measureSingleLine(q.bidAskOrReplayText, font: baFont).width + 1.0
        let baX = rightEdge - baW
        KeelTypography.drawSingleLine(
            q.bidAskOrReplayText,
            in: CGRect(x: baX, y: row3Y, width: baW, height: 18.0),
            font: baFont,
            color: theme.muted,
            alignment: .right
        )
        minColX = min(minColX, baX)

        if !q.sessionLabel.isEmpty {
            let sessW = ceil(KeelTypography.measureSingleLine(q.sessionLabel, font: sessFont).width + 14.0)
            let sessRect = CGRect(x: baX - (q.bidAskOrReplayText.isEmpty ? 0 : 6.0) - sessW, y: row3Y, width: sessW, height: 18.0)
            sessionBadgeRect = sessRect
            KeelDrawing.fillRoundedRect(sessRect, radius: 9.0, color: q.isHalted ? theme.dangerSoft : q.isFrozen ? theme.warningSoft : theme.accentSoft)
            KeelTypography.drawSingleLine(
                q.sessionLabel,
                in: sessRect,
                font: sessFont,
                color: q.isHalted ? theme.danger : q.isFrozen ? theme.warning : theme.accentInk,
                alignment: .center
            )
            minColX = min(minColX, sessRect.minX)
        }

        return minColX
    }

    private func drawHeadSideColumn(
        _ q: PeekHeadQuoteColumnViewModel,
        topY: CGFloat,
        rightEdge: CGFloat
    ) -> CGFloat {
        let keyFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let timeFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let sessFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

        var minColX = rightEdge
        var cursorY = topY + 24.0

        for row in q.sideRows {
            let valW = KeelTypography.measureSingleLine(row.value, font: valFont).width + 1.0
            let valX = rightEdge - valW
            KeelTypography.drawSingleLine(
                row.value,
                in: CGRect(x: valX, y: cursorY, width: valW, height: 20.0),
                font: valFont,
                color: theme.muted.withAlphaComponent(q.isFrozen ? Self.frozenAlpha : 1),
                alignment: .right
            )

            let keyW = KeelTypography.measureSingleLine(row.label, font: keyFont).width + 1.0
            let keyX = valX - 8.0 - keyW
            KeelTypography.drawSingleLine(
                row.label,
                in: CGRect(x: keyX, y: cursorY, width: keyW, height: 20.0),
                font: keyFont,
                color: theme.muted,
                alignment: .right
            )
            minColX = min(minColX, keyX)
            cursorY += 20.0
        }

        let sessionRowY = cursorY + 6.0
        let timeW = KeelTypography.measureSingleLine(q.timeText, font: timeFont).width + 1.0
        let timeX = rightEdge - timeW
        KeelTypography.drawSingleLine(
            q.timeText,
            in: CGRect(x: timeX, y: sessionRowY, width: timeW, height: 18.0),
            font: timeFont,
            color: theme.muted,
            alignment: .right
        )
        minColX = min(minColX, timeX)

        if !q.sessionLabel.isEmpty {
            let sessW = ceil(KeelTypography.measureSingleLine(q.sessionLabel, font: sessFont).width + 14.0)
            let sessRect = CGRect(x: timeX - (q.timeText.isEmpty ? 0 : 6.0) - sessW, y: sessionRowY, width: sessW, height: 18.0)
            sessionBadgeRect = sessRect
            KeelDrawing.fillRoundedRect(sessRect, radius: 9.0, color: q.isHalted ? theme.dangerSoft : q.isFrozen ? theme.warningSoft : theme.accentSoft)
            KeelTypography.drawSingleLine(
                q.sessionLabel,
                in: sessRect,
                font: sessFont,
                color: q.isHalted ? theme.danger : q.isFrozen ? theme.warning : theme.accentInk,
                alignment: .center
            )
            minColX = min(minColX, sessRect.minX)
        }

        return minColX
    }

    private func drawOpenButtonContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if !theme.isWindowInactive, pressedPart == .open || hoveredPart == .open {
            let glow = pressedPart == .open && openBody.isPlain ? theme.glassPress : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
        }
        let openFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        KeelTypography.drawSingleLine(
            localizer.string("peek.bar.open"),
            in: rect.insetBy(dx: 8, dy: 0),
            font: openFont,
            color: theme.glassInk,
            alignment: .center
        )
    }

    private func drawTabWords(in rect: CGRect) {
        guard let first = tabHitRects.first, let last = tabHitRects.last else { return }
        let origin = first.rect.union(last.rect).insetBy(dx: -3, dy: -3).origin
        let font = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let ink = theme.glassInk
        for item in tabRow.tabs {
            guard let hit = tabHitRects.first(where: { $0.id == item.id }) else { continue }
            let localRect = hit.rect.offsetBy(dx: -origin.x, dy: -origin.y)
            if !item.isSelected, hoveredPart == .tab(item.id), !theme.isWindowInactive {
                KeelDrawing.fillRoundedRect(localRect, radius: localRect.height * 0.5, color: theme.glassHover)
            }
            KeelTypography.drawSingleLine(item.title, in: localRect, font: font, color: ink, alignment: .center)
        }
    }

    private func drawRangeOffscreenIfNeeded(in rect: CGRect) {
        guard OffscreenRenderer.isRenderingOffscreen, rect.width > 0, rect.height > 0 else { return }
        let track = rangeTrackRect
        let font = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        for seg in tabRow.rightSegments {
            guard let hit = rightSegmentHitRects.first(where: { $0.id == seg.id }) else { continue }
            let local = hit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
            let pillRadius = local.height * 0.5
            if seg.isSelected {
                KeelDrawing.fillRoundedRect(local, radius: pillRadius, color: theme.tint)
                if let edge = theme.controlEdge {
                    KeelDrawing.strokeRoundedRect(local, radius: pillRadius, color: edge)
                }
            } else if hoveredPart == .rightSegment(seg.id), !theme.isWindowInactive {
                KeelDrawing.fillRoundedRect(local, radius: pillRadius, color: theme.glassHover)
            }
            KeelTypography.drawSingleLine(
                seg.title, in: local, font: font, color: seg.isSelected ? theme.onTint : theme.glassInk, alignment: .center
            )
        }
    }

    private func drawRangeWords(in rect: CGRect, color: NSColor, drawsHover: Bool) {
        guard rect.width > 0, rect.height > 0 else { return }
        let track = rangeTrackRect
        let font = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        for seg in tabRow.rightSegments {
            guard let hit = rightSegmentHitRects.first(where: { $0.id == seg.id }) else { continue }
            let local = hit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
            if drawsHover, !seg.isSelected, !isRangeHeld, hoveredPart == .rightSegment(seg.id), !theme.isWindowInactive {
                KeelDrawing.fillRoundedRect(local, radius: local.height * 0.5, color: theme.glassHover)
            }
            KeelTypography.drawSingleLine(seg.title, in: local, font: font, color: color, alignment: .center)
        }
    }
}

/// Transparent paint overlay inside `PeekHeaderAndTabsView`: draws above glass/lenses and passes every click through.
@MainActor
private final class PeekPaintOverlayView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}
