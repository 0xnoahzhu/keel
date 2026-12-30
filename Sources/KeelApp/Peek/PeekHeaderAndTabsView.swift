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

    /// The icon that the preview was given by name, as large as its place.
    static func drawIcon(named name: String, in rect: CGRect, color: NSColor) {
        guard let icon = KeelIcon.named(name) else { return }
        KeelDrawing.drawIcon(icon, box: min(rect.width, rect.height), in: rect, color: color)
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
    /// Single height constant shared by both the left tabs and the right range/picture capsule (`TEXT-SIZES.md` §3, `design/docs/LIQUID-GLASS-RULES.md`, section 0).
    public static let tabAndRangeBarHeight: CGFloat = KeelMetrics.controlHeightLarge

    /// When `false` (Alert preview, `A164`), only the `52 pt` title bar is drawn and the body begins immediately below it.
    public var showsHead: Bool = true {
        didSet {
            guard showsHead != oldValue else { return }
            recomputeHitRects()
            syncGlassControls(openChanged: true, tabsChanged: true, rangeChanged: true)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var titleBar: PeekTitleBarViewModel {
        didSet {
            guard titleBar != oldValue else { return }
            let onlyDragTooltipChanged = titleBar.glyphName == oldValue.glyphName
                && titleBar.glyphTone == oldValue.glyphTone
                && titleBar.title == oldValue.title
                && titleBar.kindLabel == oldValue.kindLabel
                && titleBar.hasOpenButton == oldValue.hasOpenButton
                && titleBar.openTooltip == oldValue.openTooltip
            if onlyDragTooltipChanged {
                if hoveredPart == .titleBar {
                    toolTip = tooltipForPart(.titleBar)
                }
                return
            }
            recomputeHitRects()
            syncGlassControls(openChanged: true)
            setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: Self.titleBarHeight))
        }
    }

    public var head: PeekHeadViewModel {
        didSet {
            guard head != oldValue else { return }
            dilutedCostPlace = placeDilutedCost(leftWidth: headLeftWidth ?? (bounds.width - 2 * CGFloat(PeekPanelMetrics.contentInsetX)) * 0.6)
            setNeedsDisplay(CGRect(x: 0, y: Self.titleBarHeight, width: bounds.width, height: Self.headHeight))
        }
    }

    public var tabRow: PeekTabRowViewModel {
        didSet {
            guard tabRow != oldValue else { return }
            recomputeHitRects()
            syncGlassControls(tabsChanged: true, rangeChanged: true)
            setNeedsDisplay(CGRect(x: 0, y: Self.titleBarHeight + Self.headHeight, width: bounds.width, height: Self.tabRowHeight))
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer != oldValue else { return }
            closeButton.spokenTitle = localizer.string("panel.close")
            recomputeHitRects()
            syncGlassControls(openChanged: true, tabsChanged: true, rangeChanged: true)
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            let choiceTheme = theme.onChoiceSurface
            closeButton.theme = theme
            openBody.theme = theme
            tabBarBody.theme = choiceTheme
            tabBarBody.tint = choiceTheme.choiceGround
            tabBarBody.tintsPlainFill = false
            tabBarBody.plainFill = Self.tabBarPlainFill(theme: choiceTheme)
            tabLens.theme = theme
            rangeBarBody.theme = choiceTheme
            rangeBarBody.tint = choiceTheme.choiceGround
            rangeBarBody.tintsPlainFill = false
            rangeBarBody.plainFill = Self.tabBarPlainFill(theme: choiceTheme)
            rangeLens.theme = theme
            updateRangeColors()
            syncGlassControls(openChanged: true, tabsChanged: true, rangeChanged: true)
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
    /// Most recently drawn answer figure point size and pill visibility (for layout verification tests).
    internal private(set) var lastDrawnAnswerSize: CGFloat = 30.0
    internal private(set) var lastDrawnAnswerShowsPill: Bool = false
    /// Whether the most recently drawn title bar had to drop `· Kind` or truncate the title text (`A164`).
    public private(set) var lastTitleBarIncludedKindLabel: Bool = true
    public private(set) var isTitleBarTruncated: Bool = false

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
    internal private(set) var isDraggingTitleBar = false
    private var dragStartScreenPoint: CGPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    // Persistent Liquid Glass bodies and lenses: kept across refreshes so glass never flickers and lenses glide cleanly.
    let openBody: KeelGlassBody
    let tabBarBody: KeelGlassBody
    let tabLens: KeelGlassLens
    private let tabWordsOverlay = PeekPaintOverlayView()

    let rangeBarBody: KeelGlassBody
    private let rangeContainer = PeekPaintOverlayView()
    let rangeLens: KeelGlassLens
    private let rangeWordsView = PeekPaintOverlayView()

    private var lastTabIds: [PeekTabId] = []
    private var lastSelectedTabId: PeekTabId?
    private var lastTabRowWidth: CGFloat = 0

    private var lastRangeIds: [String] = []
    private var lastSelectedRangeId: String?
    private var lastRangeTrackFrame: CGRect = .zero
    private var lastSyncedOffscreen: Bool?
    private var lastLaidOutWidth: CGFloat = -1
    private var isRangeHeld = false
    private var rangeDrag: (startX: CGFloat, startIndex: Int, dx: CGFloat, moved: Bool, isFar: Bool)?
    private var rangeLivePlace: KeelDropWay.Place?

    private static let tabAndRangeAir: CGFloat = KeelMetrics.segmentLensInset(forCapsuleHeight: tabAndRangeBarHeight)
    private static let titleBarEdgeInset: CGFloat = 14

    private static func tabBarPlainFill(theme: KeelTheme) -> NSColor {
        theme.onChoiceSurface.plainChoiceGround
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
        let choiceTheme = theme.onChoiceSurface
        closeButton = KeelPanelCloseButton(spokenTitle: localizer.string("panel.close"), theme: theme)
        openBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        tabBarBody = KeelGlassBody(cornerRadius: nil, tint: choiceTheme.choiceGround, isInteractive: false, theme: choiceTheme)
        tabBarBody.tintsPlainFill = false
        tabBarBody.plainFill = Self.tabBarPlainFill(theme: choiceTheme)
        tabLens = KeelGlassLens(theme: theme)
        rangeBarBody = KeelGlassBody(cornerRadius: nil, tint: choiceTheme.choiceGround, isInteractive: false, theme: choiceTheme)
        rangeBarBody.tintsPlainFill = false
        rangeBarBody.plainFill = Self.tabBarPlainFill(theme: choiceTheme)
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

        addSubview(rangeBarBody)
        configureRangeViews()
        addSubview(rangeContainer)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerAndDragState(clearHover: clearHover) }
    }

    private func configureRangeViews() {
        rangeContainer.wantsLayer = true
        rangeWordsView.wantsLayer = true
        rangeWordsView.onDraw = { [weak self] rect in self?.drawRangeWords(in: rect) }
        rangeContainer.addSubview(rangeLens)
        rangeContainer.addSubview(rangeWordsView)
        updateRangeColors()
    }

    private func updateRangeColors() {
        rangeBarBody.needsDisplay = true
        rangeLens.theme = theme
        rangeWordsView.needsDisplay = true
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
        if KeelPointer.isReparentingBetweenWindows { return }
        updateRangeColors()
        syncGlassControls()
    }

    @discardableResult
    private func cancelRangeDragOnly() -> Bool {
        guard rangeDrag != nil || isRangeHeld else { return false }
        rangeDrag = nil
        rangeLivePlace = nil
        pressedPart = .none
        isRangeHeld = false
        KeelPointer.cancelDrag = nil
        if let selectedSeg = tabRow.rightSegments.first(where: \.isSelected),
           let selectedHit = rightSegmentHitRects.first(where: { $0.id == selectedSeg.id }) {
            let track = rangeTrackRect
            let localRect = selectedHit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
            rangeLens.put(.init(middle: localRect.midX, width: localRect.width), y: Self.tabAndRangeAir, height: localRect.height)
        }
        syncGlassControls()
        needsDisplay = true
        return true
    }

    internal func cancelTitleBarDragIfActive() {
        guard isDraggingTitleBar else { return }
        cancelPointerAndDragState(clearHover: false)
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

        if showsHead {
            let top = Self.titleBarHeight
            let quote = head.rightColumnMode == .none ? nil : head.quoteColumn
            let leftWidth = quote == nil ? width : (width * 0.6).rounded()
            parts += [
                .text(
                    [head.eyebrowBold, head.eyebrowMuted].filter { !$0.isEmpty }.joined(separator: " "),
                    rect: CGRect(x: inset, y: top + 10, width: leftWidth, height: 16)
                ),
                .text(
                    PeekSpokenPart.joined([head.answerValue, head.answerWord].filter { !$0.isEmpty }.joined(separator: " "), head.pillText),
                    rect: CGRect(x: inset, y: top + 28, width: leftWidth, height: 36)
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
        Self.titleBarHeight
            + (showsHead ? Self.headHeight : 0)
            + (showsHead && tabRow.isVisible ? Self.tabRowHeight : 0)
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
            if sentenceWidth + costWidth + chevron > leftWidth, size > KeelTypography.minimumPointSize {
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
            let openH = KeelMetrics.controlHeightMedium
            let openInset = Self.titleBarEdgeInset
            let barRightEdge = max(insetX + 80, bounds.width - openInset)
            openButtonRect = CGRect(
                x: barRightEdge - openW,
                y: (Self.titleBarHeight - openH) * 0.5,
                width: openW,
                height: openH
            )
        } else {
            openButtonRect = .zero
        }

        // 3. Tab Row (`y = 150..180`, plus `8 pt` bottom margin to `188`)
        tabHitRects.removeAll()
        rightSegmentHitRects.removeAll()

        guard showsHead, tabRow.isVisible else { return }
        let rowTop = Self.titleBarHeight + Self.headHeight
        let air = Self.tabAndRangeAir
        let cellH = Self.tabAndRangeBarHeight - air * 2.0
        // Measure at semibold (600) so selecting a tab or range never shifts neighboring labels.
        let measureFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        // Reserve the right capsule's place even on non-chart tabs (`isRightControlHiddenKeepingPlace`) so tab widths never jump.
        let rightCellWidths: [CGFloat] = tabRow.rightControlKind == .none
            ? []
            : tabRow.rightSegments.map { rangeCellWidth($0.title, font: measureFont) }
        let rightCapsuleWidth = rightCellWidths.reduce(0, +)
        let rightReserve: CGFloat = rightCapsuleWidth > 0 ? (rightCapsuleWidth + 12.0) : 0.0

        if tabRow.hasMultipleTabs, !tabRow.tabs.isEmpty {
            // `qp-tabs`: a capsule of 30 pt with tabs of one width where there is room, 3 pt between them and 3 pt air.
            let widths = tabRow.tabs.map { KeelTypography.measureSingleLine($0.title, font: measureFont).width }
            let count = CGFloat(widths.count), gaps = air * (count - 1) + air * 2
            let even = max(62, ceil((widths.max() ?? 0) + 20))
            let room = max(0, rightEdge - insetX - rightReserve - gaps)
            // Where even tabs do not fit beside the range, each takes what its own name needs while keeping >= 12 pt between capsules.
            let totalTextW = widths.reduce(0, +)
            let spare = max(0, min(20, (room - totalTextW) / count))
            let shrink = totalTextW > 0 && totalTextW > room ? (room / totalTextW) : 1.0
            var cursorX = insetX + air
            for (place, tab) in tabRow.tabs.enumerated() {
                let width: CGFloat
                if even * count <= room {
                    width = even
                } else if shrink < 1.0 {
                    width = floor(widths[place] * shrink)
                } else {
                    width = floor(widths[place] + spare)
                }
                tabHitRects.append((tab.id, CGRect(x: cursorX, y: rowTop + air, width: width, height: cellH)))
                cursorX += width + air
            }
        }

        if tabRow.rightControlKind != .none,
           !tabRow.isRightControlHiddenKeepingPlace,
           !tabRow.rightSegments.isEmpty {
            var cellX = rightEdge - rightCapsuleWidth
            for (idx, seg) in tabRow.rightSegments.enumerated() {
                let cellW = rightCellWidths[idx]
                let lensRect = CGRect(x: cellX + air, y: rowTop + air, width: cellW - air * 2.0, height: cellH)
                rightSegmentHitRects.append((seg.id, lensRect))
                cellX += cellW
            }
        }
    }

    private func rangeCellWidth(_ title: String, font: NSFont) -> CGFloat {
        // `glass.css`: `.seg > .seg-i { min-width: calc(1.5 * var(--sh)) }` (`1.5 * 30 = 45 pt`),
        // with `tabAndRangeAir` (3 pt) on each side of the lens (`39 × 24` inside a `180 × 30` capsule for `1D 5D 1M 1Y`).
        let minCellWidth = Self.tabAndRangeBarHeight * 1.5
        let textWidth = ceil(KeelTypography.measureSingleLine(title, font: font).width)
        return max(minCellWidth, textWidth + 16.0 + Self.tabAndRangeAir * 2.0)
    }

    override public func layout() {
        super.layout()
        let resized = bounds.width != lastLaidOutWidth
        lastLaidOutWidth = bounds.width
        recomputeHitRects()
        syncGlassControls(openChanged: resized, tabsChanged: resized, rangeChanged: resized)
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if lastSyncedOffscreen != OffscreenRenderer.isRenderingOffscreen {
            recomputeHitRects()
            syncGlassControls(openChanged: true, tabsChanged: true, rangeChanged: true)
        }
    }

    private func syncGlassControls(openChanged: Bool = false, tabsChanged: Bool = false, rangeChanged: Bool = false) {
        let offscreen = OffscreenRenderer.isRenderingOffscreen
        let offscreenChanged = lastSyncedOffscreen != offscreen
        lastSyncedOffscreen = offscreen

        // 1. Open capsule button
        let openHidden = !titleBar.hasOpenButton || openButtonRect.isEmpty
        if openBody.isHidden != openHidden { openBody.isHidden = openHidden }
        if !openHidden {
            let resized = openBody.frame != openButtonRect
            if resized { openBody.frame = openButtonRect }
            if openChanged || offscreenChanged || resized { openBody.needsDisplay = true }
        }

        // 2. Tabs bar + clear glass lens + words overlay
        if tabRow.isVisible, let first = tabHitRects.first, let last = tabHitRects.last {
            let track = first.rect.union(last.rect).insetBy(dx: -3, dy: -3)
            let wasHidden = tabBarBody.isHidden
            if tabBarBody.isHidden { tabBarBody.isHidden = false }
            if tabLens.isHidden { tabLens.isHidden = false }
            if tabWordsOverlay.isHidden { tabWordsOverlay.isHidden = false }
            let trackChanged = tabBarBody.frame != track
            if trackChanged { tabBarBody.frame = track }
            if tabWordsOverlay.frame != track { tabWordsOverlay.frame = track }

            let ids = tabHitRects.map(\.id)
            var selectionChanged = false
            if let selectedItem = tabRow.tabs.first(where: \.isSelected),
               let selectedHit = tabHitRects.first(where: { $0.id == selectedItem.id }) {
                let target = KeelDropWay.Place(middle: selectedHit.rect.midX, width: selectedHit.rect.width)
                let sameSet = ids == lastTabIds && abs(lastTabRowWidth - bounds.width) <= 0.5
                if !sameSet || lastSelectedTabId == nil {
                    tabLens.put(target, y: selectedHit.rect.minY, height: selectedHit.rect.height)
                    selectionChanged = true
                } else if selectedItem.id != lastSelectedTabId {
                    tabLens.glide(to: target, low: first.rect.minX, high: last.rect.maxX)
                    selectionChanged = true
                }
                lastTabIds = ids
                lastSelectedTabId = selectedItem.id
                lastTabRowWidth = bounds.width
            }
            if tabsChanged || wasHidden || trackChanged || selectionChanged || offscreenChanged {
                tabBarBody.needsDisplay = true
                tabWordsOverlay.needsDisplay = true
            }
        } else {
            if !tabBarBody.isHidden { tabBarBody.isHidden = true }
            if !tabLens.isHidden { tabLens.isHidden = true }
            if !tabWordsOverlay.isHidden { tabWordsOverlay.isHidden = true }
            lastTabIds = []
            lastSelectedTabId = nil
        }

        // 3. Right segmented control (1D / 5D / 1M / 1Y or Payoff | Price): 30 pt glass capsule with 3 pt air and the grey lens.
        if tabRow.isVisible, !rightSegmentHitRects.isEmpty {
            let air = Self.tabAndRangeAir
            let track = rangeTrackRect
            let wasHidden = rangeBarBody.isHidden || rangeContainer.isHidden
            if rangeBarBody.isHidden { rangeBarBody.isHidden = false }
            if rangeContainer.isHidden { rangeContainer.isHidden = false }
            if rangeLens.isHidden { rangeLens.isHidden = false }
            if rangeWordsView.isHidden { rangeWordsView.isHidden = false }
            let trackChanged = rangeBarBody.frame != track || rangeContainer.frame != track
            if rangeBarBody.frame != track { rangeBarBody.frame = track }
            if rangeContainer.frame != track { rangeContainer.frame = track }
            let localBounds = rangeContainer.bounds
            if rangeWordsView.frame != localBounds { rangeWordsView.frame = localBounds }

            let ids = rightSegmentHitRects.map(\.id)
            var selectionChanged = false
            if rangeDrag == nil,
               let selectedSeg = tabRow.rightSegments.first(where: \.isSelected),
               let selectedHit = rightSegmentHitRects.first(where: { $0.id == selectedSeg.id }) {
                let localRect = selectedHit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
                let target = KeelDropWay.Place(middle: localRect.midX, width: localRect.width)
                let sameTrack = ids == lastRangeIds && lastRangeTrackFrame == track
                if !sameTrack || lastSelectedRangeId == nil {
                    rangeLens.put(target, y: air, height: localRect.height)
                    selectionChanged = true
                } else if selectedSeg.id != lastSelectedRangeId {
                    let from = rangeLivePlace
                    rangeLivePlace = nil
                    rangeLens.glide(to: target, from: from, low: air, high: localBounds.width - air)
                    selectionChanged = true
                }
                lastRangeIds = ids
                lastSelectedRangeId = selectedSeg.id
                lastRangeTrackFrame = track
            }
            if rangeChanged || wasHidden || trackChanged || selectionChanged || offscreenChanged {
                rangeBarBody.needsDisplay = true
                rangeWordsView.needsDisplay = true
            }
        } else {
            if !rangeBarBody.isHidden { rangeBarBody.isHidden = true }
            if !rangeContainer.isHidden { rangeContainer.isHidden = true }
            rangeDrag = nil
            rangeLivePlace = nil
            isRangeHeld = false
            lastRangeIds = []
            lastSelectedRangeId = nil
            lastRangeTrackFrame = .zero
        }
    }

    private var rangeTrackRect: CGRect {
        guard let first = rightSegmentHitRects.first, let last = rightSegmentHitRects.last else { return .zero }
        return first.rect.union(last.rect).insetBy(dx: -Self.tabAndRangeAir, dy: -Self.tabAndRangeAir)
    }

    private func setRangeHeld(_ on: Bool) {
        isRangeHeld = on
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
        rangeLens.hold(at: place)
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
        guard showsHead else { return .none }
        if sessionBadgeRect.width > 0 && sessionBadgeRect.contains(point) {
            return .sessionBadge
        }
        if dilutedCostPlace?.buttonRect.contains(point) == true {
            return .dilutedCost
        }
        for (id, rect) in tabHitRects where rect.contains(point) {
            return .tab(id)
        }
        for (id, rect) in rightSegmentHitRects where rect.insetBy(dx: -Self.tabAndRangeAir, dy: -Self.tabAndRangeAir).contains(point) {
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
            return isTitleBarTruncated ? titleBar.title : titleBar.dragTooltip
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
            return
        } else if case .rightSegment(let segId) = hit,
                  let selectedIdx = tabRow.rightSegments.firstIndex(where: \.isSelected),
                  let hitIdx = rightSegmentHitRects.firstIndex(where: { $0.id == segId }) {
            let track = rangeTrackRect
            let cells = localRangeCells()
            let localX = pt.x - track.minX
            let dx = hitIdx == selectedIdx ? cells[selectedIdx].midX - localX : 0
            rangeDrag = (startX: pt.x, startIndex: selectedIdx, dx: dx, moved: false, isFar: false)
            KeelPointer.cancelDrag = { [weak self] in self?.cancelRangeDragOnly() ?? false }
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
                    rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: from, low: Self.tabAndRangeAir, high: rangeContainer.bounds.width - Self.tabAndRangeAir)
                } else if let live = rangeLivePlace,
                          let nearestIdx = cells.indices.min(by: { abs(cells[$0].midX - live.middle) < abs(cells[$1].midX - live.middle) }),
                          nearestIdx < rightSegmentHitRects.count {
                    let chosenId = rightSegmentHitRects[nearestIdx].id
                    let target = KeelDropWay.Place(middle: cells[nearestIdx].midX, width: cells[nearestIdx].width)
                    if chosenId == lastSelectedRangeId {
                        rangeLivePlace = nil
                        rangeLens.glide(to: target, from: live, low: Self.tabAndRangeAir, high: rangeContainer.bounds.width - Self.tabAndRangeAir)
                    } else {
                        chooseSegment(chosenId)
                    }
                }
            } else if case .rightSegment(let segId) = nowHit, wasPressed == nowHit {
                if segId == lastSelectedRangeId, let live = rangeLivePlace, drag.startIndex < cells.count {
                    let home = cells[drag.startIndex]
                    rangeLivePlace = nil
                    rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: live, low: Self.tabAndRangeAir, high: rangeContainer.bounds.width - Self.tabAndRangeAir)
                } else {
                    chooseSegment(segId)
                }
            } else if let live = rangeLivePlace, drag.startIndex < cells.count {
                let home = cells[drag.startIndex]
                rangeLivePlace = nil
                rangeLens.glide(to: .init(middle: home.midX, width: home.width), from: live, low: Self.tabAndRangeAir, high: rangeContainer.bounds.width - Self.tabAndRangeAir)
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
        sessionBadgeRect = .zero
        drawTitleBar()
        if showsHead {
            drawHead()
        }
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
            color: glyphColors.foreground
        )

        // 2. `Open` capsule button (`qp-open`, height 24, radius 12) lives on `openBody`
        var titleMaxX = rightEdge
        if titleBar.hasOpenButton {
            titleMaxX = openButtonRect.minX - 10.0
        }

        // 3. Title (`NVDA · Position`: 18 pt semibold `title2` + 13 pt muted kind label on baseline).
        // When space is tight (`A164`), drop `· Kind` first before truncating the title and put the full title in the tooltip.
        let titleStartX = glyphRect.maxX + 8.0
        let titleWidth = max(0, titleMaxX - titleStartX)
        lastTitleBarIncludedKindLabel = !titleBar.kindLabel.isEmpty
        isTitleBarTruncated = false
        if titleWidth > 12 {
            let titleFont = KeelTypography.font(.title2, tabularDigits: false)
            let mutedFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail

            let titleOnly = NSAttributedString(
                string: titleBar.title,
                attributes: [
                    .font: titleFont,
                    .foregroundColor: theme.text,
                    .paragraphStyle: paragraph
                ]
            )
            let attributed = NSMutableAttributedString(attributedString: titleOnly)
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

            let combinedSize = attributed.size()
            let titleOnlySize = titleOnly.size()
            let drawn: NSAttributedString
            let textSize: CGSize
            if !titleBar.kindLabel.isEmpty && combinedSize.width > titleWidth + 0.5 {
                drawn = titleOnly
                textSize = titleOnlySize
                lastTitleBarIncludedKindLabel = false
                isTitleBarTruncated = titleOnlySize.width > titleWidth + 0.5
            } else {
                drawn = attributed
                textSize = combinedSize
                lastTitleBarIncludedKindLabel = !titleBar.kindLabel.isEmpty
                isTitleBarTruncated = combinedSize.width > titleWidth + 0.5
            }

            let drawRect = CGRect(
                x: titleStartX,
                y: (barH - textSize.height) * 0.5,
                width: titleWidth,
                height: ceil(textSize.height)
            )
            DrawnTextRecorder.note(DrawnText(text: drawn.string, availableSize: drawRect.size, neededSize: textSize, isWrapped: false, frame: drawRect))
            drawn.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawHead() {
        let topY = Self.titleBarHeight
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 120, bounds.width - insetX)

        // Right Column (`qp-hr`: `.quote` or `.side`)
        var rightColumnMinX = rightEdge
        var quoteAnswerRowMinX = rightEdge
        if let q = head.quoteColumn, head.rightColumnMode != .none {
            switch head.rightColumnMode {
            case .quote:
                let cols = drawHeadStandardQuoteColumn(q, topY: topY, rightEdge: rightEdge)
                rightColumnMinX = cols.overallMinX
                quoteAnswerRowMinX = cols.answerRowMinX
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

        // 1. Eyebrow (`qp-eye`, y = topY + 10, height 16)
        let eyeY = topY + 10.0
        let eyeBoldFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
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

        // 2. Answer line (`qp-ans`, y = topY + 28, height 36): beside `.quote`, rows 1 & 2 (`last` + `change`) sit on this band,
        // while row 3 (`[Session] bid × ask`) sits below on `sayY`, so the answer line uses the full room up to 16 pt before rows 1 & 2.
        let ansY = topY + 28.0
        let answerMaxX: CGFloat = (head.rightColumnMode == .quote)
            ? max(insetX + 140.0, min(rightEdge, quoteAnswerRowMinX - 16.0))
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
            KeelDrawing.drawIcon(.chevronRight, box: 11, in: place.chevronRect, color: theme.muted)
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
        // Large answer starts at 30 pt on 36 pt (Menlo for figures/orders, system font for pure words).
        // Giving-way order: figure and word shrink together down to (20, 11), then the pill yields,
        // and only then the figure shrinks further to 17 at the least (`A155`).
        let useMenlo = PeekStageBuilder.isNumericAnswer(head.answerValue)
        let lineH: CGFloat = 36.0
        let availW = max(0.0, maxX - minX)
        let pillFont: NSFont = {
            if let pill = head.pillText, PeekStageBuilder.isFigureText(pill) {
                return KeelTypography.figures(ofSize: 12, weight: .bold)
            }
            return KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        }()
        let pillReserve: CGFloat = head.pillText.flatMap {
            $0.isEmpty ? nil : (8.0 + ceil(KeelTypography.measureSingleLine($0, font: pillFont).width + 14.0))
        } ?? 0.0

        func fonts(val: CGFloat, word: CGFloat) -> (value: NSFont, word: NSFont) {
            let valFont = useMenlo
                ? KeelTypography.figures(ofSize: val, weight: .bold)
                : KeelTypography.systemFont(ofSize: val, weight: .semibold, tabularDigits: false)
            let wordFont = KeelTypography.systemFont(ofSize: word, weight: .regular, tabularDigits: false)
            return (valFont, wordFont)
        }
        func neededWidth(val: CGFloat, word: CGFloat, includePill: Bool) -> CGFloat {
            let f = fonts(val: val, word: word)
            let vW = ceil((head.answerValue as NSString).size(withAttributes: [.font: f.value]).width) + 1.0
            let wW = head.answerWord.isEmpty
                ? 0.0
                : (8.0 + ceil((head.answerWord as NSString).size(withAttributes: [.font: f.word]).width) + 1.0)
            let pW = includePill ? pillReserve : 0.0
            return vW + wW + pW
        }

        var valueSize: CGFloat = 30.0
        var wordSize: CGFloat = 13.0
        var showPill = !(head.pillText ?? "").isEmpty

        // Stage 1: shrink figure and word together down to (20, 11) while keeping the pill.
        while neededWidth(val: valueSize, word: wordSize, includePill: showPill) > availW, valueSize > 20.0 {
            valueSize = max(20.0, valueSize - 1.0)
            wordSize = max(KeelTypography.minimumPointSize, 13.0 - (30.0 - valueSize) * 0.2)
        }
        // Stage 2: if it still does not fit at (20, 11), drop the pill.
        if showPill, neededWidth(val: valueSize, word: wordSize, includePill: true) > availW {
            showPill = false
        }
        // Stage 3: without the pill, shrink figure down to 17 at the least (word stays 11).
        while neededWidth(val: valueSize, word: wordSize, includePill: false) > availW, valueSize > 17.0 {
            valueSize = max(17.0, valueSize - 1.0)
        }

        lastDrawnAnswerSize = valueSize
        lastDrawnAnswerShowsPill = showPill
        let (valFont, wordFont) = fonts(val: valueSize, word: wordSize)

        // Beside the side column the answer is the price itself.
        let isFrozen = head.isAnswerStanding || head.rightColumnMode == .side && head.quoteColumn?.isFrozen == true
        let valColor = PeekThemePalette.foreground(
            for: head.answerTone,
            colorRole: head.answerColorRole,
            theme: theme
        ).withAlphaComponent(isFrozen ? Self.frozenAlpha : 1)
        let valSize = (head.answerValue as NSString).size(withAttributes: [.font: valFont])
        let valDrawW = min(availW, ceil(valSize.width) + 1.0)
        let valDrawY = ansY + (lineH - valSize.height) * 0.5
        KeelTypography.drawSingleLine(
            head.answerValue,
            in: CGRect(x: minX, y: ansY, width: valDrawW, height: lineH),
            font: valFont,
            color: valColor
        )

        // Match word baseline to the answer figure (`display: flex; align-items: baseline`)
        let valBaselineY = valDrawY + valFont.ascender
        var cursorX = minX + min(availW, ceil(valSize.width))

        if !head.answerWord.isEmpty {
            cursorX += 8.0
            let wordColor = PeekThemePalette.foreground(
                for: head.answerWordTone,
                colorRole: head.answerWordColorRole,
                theme: theme
            ).withAlphaComponent(isFrozen ? Self.frozenAlpha : 1)
            let wordSizeBox = (head.answerWord as NSString).size(withAttributes: [.font: wordFont])
            let wordW = min(max(0, maxX - cursorX), ceil(wordSizeBox.width) + 1.0)
            if wordW > 4.0 {
                let wordTopY = valBaselineY - wordFont.ascender
                let wordRect = CGRect(x: cursorX, y: wordTopY, width: wordW, height: ceil(wordSizeBox.height))
                DrawnTextRecorder.note(DrawnText(text: head.answerWord, availableSize: wordRect.size, neededSize: wordSizeBox, isWrapped: false))
                (head.answerWord as NSString).draw(
                    with: wordRect,
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: [
                        .font: wordFont,
                        .foregroundColor: wordColor
                    ]
                )
                cursorX += min(wordW, ceil(wordSizeBox.width))
            }
        }

        if showPill, let pillText = head.pillText, !pillText.isEmpty {
            cursorX += 8.0
            let textW = KeelTypography.measureSingleLine(pillText, font: pillFont).width
            let pillW = ceil(textW + 14.0)
            if cursorX + pillW <= maxX + 2.0 {
                let pillRect = CGRect(x: cursorX, y: ansY + (lineH - 20.0) * 0.5, width: pillW, height: 20.0)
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
    ) -> (overallMinX: CGFloat, answerRowMinX: CGFloat) {
        let lastFont = KeelTypography.figures(ofSize: 20, weight: .bold)
        let qSymFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let chgFont = KeelTypography.figures(ofSize: 12, weight: .regular)
        let baFont = PeekStageBuilder.isFigureText(q.bidAskOrReplayText)
            ? KeelTypography.figures(ofSize: 12, weight: .regular)
            : KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let sessFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

        var minColX = rightEdge
        var answerRowMinX = rightEdge

        // Row 1 (`y = topY + 24`, height 24): optional muted symbol prefix + 20 pt Menlo last price
        let row1Y = topY + 24.0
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
        answerRowMinX = min(answerRowMinX, lastX)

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
            answerRowMinX = min(answerRowMinX, symX)
        }

        // Row 2 (`y = topY + 50`, height 16): signed change & percent
        // With the symbol before it the line of the price is a little higher.
        let lower: CGFloat = q.hasSymbolPrefix && !q.symbol.isEmpty ? 2.5 : 0
        let row2Y = topY + 50.0 + lower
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
        answerRowMinX = min(answerRowMinX, chgX)

        // Row 3 (`y = topY + 68`, height 18): `[Session]` pill + `bid × ask`
        let row3Y = topY + 68.0 + lower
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

        return (minColX, answerRowMinX)
    }

    private func drawHeadSideColumn(
        _ q: PeekHeadQuoteColumnViewModel,
        topY: CGFloat,
        rightEdge: CGFloat
    ) -> CGFloat {
        let keyFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let timeFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let sessFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

        var minColX = rightEdge
        var cursorY = topY + 22.0

        for row in q.sideRows {
            let valFont = PeekStageBuilder.isFigureText(row.value)
                ? KeelTypography.figures(ofSize: 12, weight: .regular)
                : KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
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
        let air = Self.tabAndRangeAir
        let origin = first.rect.union(last.rect).insetBy(dx: -air, dy: -air).origin
        let regularFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let selectedFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let ink = theme.glassInk
        for item in tabRow.tabs {
            guard let hit = tabHitRects.first(where: { $0.id == item.id }) else { continue }
            let localRect = hit.rect.offsetBy(dx: -origin.x, dy: -origin.y)
            if !item.isSelected, hoveredPart == .tab(item.id), !theme.isWindowInactive {
                KeelDrawing.fillRoundedRect(localRect, radius: localRect.height * 0.5, color: theme.glassHover)
            }
            KeelTypography.drawSingleLine(item.title, in: localRect, font: item.isSelected ? selectedFont : regularFont, color: ink, alignment: .center)
        }
    }

    private func drawRangeWords(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let track = rangeTrackRect
        let regularFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let selectedFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let ink = theme.glassInk
        for seg in tabRow.rightSegments {
            guard let hit = rightSegmentHitRects.first(where: { $0.id == seg.id }) else { continue }
            let local = hit.rect.offsetBy(dx: -track.minX, dy: -track.minY)
            let pillRadius = local.height * 0.5
            if !theme.isWindowInactive, rangeDrag == nil || rangeLens.isPlain {
                if pressedPart == .rightSegment(seg.id), rangeLens.isPlain {
                    KeelDrawing.fillRoundedRect(local, radius: pillRadius, color: theme.glassPress)
                } else if !seg.isSelected, !isRangeHeld, hoveredPart == .rightSegment(seg.id) {
                    KeelDrawing.fillRoundedRect(local, radius: pillRadius, color: theme.glassHover)
                }
            }
            if seg.isSelected, !isRangeHeld, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = local.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, pillRadius - 0.5), color: edge)
                }
            }
            KeelTypography.drawSingleLine(seg.title, in: local, font: seg.isSelected ? selectedFont : regularFont, color: ink, alignment: .center)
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
