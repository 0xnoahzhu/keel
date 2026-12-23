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
        case .up: theme.rise
        case .down: theme.fall
        case .accent: theme.accent
        case .warn, .muted, .plain: foreground(for: tone, theme: theme)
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
                return theme.baseGreenInk
            case .red:
                return theme.dangerInk
            case .amber:
                return theme.warning
            case .neutral:
                break
            }
        }
        switch tone {
        case .up:
            return theme.riseInk
        case .down:
            return theme.fallInk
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
                return (theme.baseGreenSoft, theme.baseGreenInk)
            case .red:
                return (theme.dangerSoft, theme.dangerInk)
            case .amber:
                return (theme.warningSoft, theme.warning)
            case .neutral:
                break
            }
        }
        switch tone {
        case .up:
            return (theme.riseSoft, theme.riseInk)
        case .down:
            return (theme.fallSoft, theme.fallInk)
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
            return (theme.riseSoft, theme.riseInk)
        case .down:
            return (theme.fallSoft, theme.fallInk)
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
            return theme.rise
        case .down:
            return theme.fall
        case .warn:
            return theme.warning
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
            ctx.setStrokeColor(theme.warning.cgColor)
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
        switch rawName {
        case "candles":
            drawCandlesGlyph(in: rect, color: color)
        case "options":
            drawPayoffGlyph(in: rect, color: color)
        case "check":
            KeelDrawing.drawCheckmark(in: rect, lineWidth: 1.7, color: color)
        case "xmark":
            KeelDrawing.drawCross(in: rect, radius: 3.4, lineWidth: 1.5, color: color)
        case "arrow-down-right":
            drawDiagonalArrow(in: rect, pointingDown: true, color: color)
        case "arrow-up-right":
            drawDiagonalArrow(in: rect, pointingDown: false, color: color)
        case "briefcase":
            KeelDrawing.drawSymbol(named: "briefcase", in: rect, pointSize: pointSize, color: color)
        case "chart-line":
            KeelDrawing.drawSymbol(named: "chart.line.uptrend.xyaxis", in: rect, pointSize: pointSize, color: color)
        case "clock":
            KeelDrawing.drawSymbol(named: "clock", in: rect, pointSize: pointSize, color: color)
        case "calendar":
            KeelDrawing.drawSymbol(named: "calendar", in: rect, pointSize: pointSize, color: color)
        case "layers":
            KeelDrawing.drawSymbol(named: "square.3.layers.3d", in: rect, pointSize: pointSize, color: color)
        case "bell":
            KeelDrawing.drawSymbol(named: "bell", in: rect, pointSize: pointSize, color: color)
        case "info":
            KeelDrawing.drawSymbol(named: "info.circle", in: rect, pointSize: pointSize, color: color)
        case "warning":
            KeelDrawing.drawSymbol(named: "exclamationmark.triangle", in: rect, pointSize: pointSize, color: color)
        case "error":
            KeelDrawing.drawSymbol(named: "xmark.circle", in: rect, pointSize: pointSize, color: color)
        case "list":
            KeelDrawing.drawSymbol(named: "list.bullet", in: rect, pointSize: pointSize, color: color)
        case "wifi-off":
            KeelDrawing.drawSymbol(named: "wifi.slash", in: rect, pointSize: pointSize, color: color)
        case "refresh":
            KeelDrawing.drawSymbol(named: "arrow.clockwise", in: rect, pointSize: pointSize, color: color)
        default:
            KeelDrawing.drawSymbol(named: rawName, in: rect, pointSize: pointSize, color: color)
        }
    }

    private static func drawCandlesGlyph(in rect: CGRect, color: NSColor) {
        let cx1 = rect.midX - 2.6
        let cx2 = rect.midX + 2.6
        let wick = NSBezierPath()
        wick.lineWidth = 1.2
        wick.lineCapStyle = .round
        wick.move(to: CGPoint(x: cx1, y: rect.midY - 4.8))
        wick.line(to: CGPoint(x: cx1, y: rect.midY + 4.8))
        wick.move(to: CGPoint(x: cx2, y: rect.midY - 4.2))
        wick.line(to: CGPoint(x: cx2, y: rect.midY + 4.6))
        color.setStroke()
        wick.stroke()

        KeelDrawing.fillRoundedRect(
            CGRect(x: cx1 - 1.5, y: rect.midY - 1.8, width: 3.0, height: 4.8),
            radius: 0.8,
            color: color
        )
        KeelDrawing.fillRoundedRect(
            CGRect(x: cx2 - 1.5, y: rect.midY - 3.0, width: 3.0, height: 5.2),
            radius: 0.8,
            color: color
        )
    }

    private static func drawPayoffGlyph(in rect: CGRect, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: CGPoint(x: rect.midX - 5.0, y: rect.midY + 3.2))
        path.line(to: CGPoint(x: rect.midX - 0.5, y: rect.midY + 3.2))
        path.line(to: CGPoint(x: rect.midX + 4.8, y: rect.midY - 3.6))
        color.setStroke()
        path.stroke()
    }

    private static func drawDiagonalArrow(in rect: CGRect, pointingDown: Bool, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let x0 = rect.midX - 3.2
        let x1 = rect.midX + 3.2
        let y0 = pointingDown ? (rect.midY - 3.2) : (rect.midY + 3.2)
        let y1 = pointingDown ? (rect.midY + 3.2) : (rect.midY - 3.2)
        path.move(to: CGPoint(x: x0, y: y0))
        path.line(to: CGPoint(x: x1, y: y1))
        path.move(to: CGPoint(x: x1 - 3.6, y: y1))
        path.line(to: CGPoint(x: x1, y: y1))
        path.line(to: CGPoint(x: x1, y: pointingDown ? (y1 - 3.6) : (y1 + 3.6)))
        color.setStroke()
        path.stroke()
    }
}

// MARK: - PeekHeaderAndTabsView (`PANEL.md` §2 Regions 1, 2, 3)

/// Renders the top three regions of the `520 pt` Peek panel (`PANEL.md` §2 regions 1–3, `panel-bar.html`,
/// `panel-head.html`, `panel-tabs.html`):
/// 1. `38 pt` Title Bar (close dot, kind glyph, bold title + `· Kind`, `Open` button, title-bar drag to float & double-click home `R2`).
/// 2. `94 pt` Head (eyebrow, `26 pt` answer figure + word + capsule pill, kind sentence, and `.quote` / `.side` / `.none` right column).
/// 3. `36 pt` Tab Row (`Overview / Book / News / Details` left tabs and `1D · 5D · 1M · 1Y` or `Payoff | Price` right control,
///    preserving exact positions across tab switches `R9`).
@MainActor
public final class PeekHeaderAndTabsView: KeelFlippedView, KeelThemeable {
    public static let titleBarHeight: CGFloat = CGFloat(PeekPanelMetrics.titleBarHeight)
    public static let headHeight: CGFloat = CGFloat(PeekPanelMetrics.headHeight)
    public static let tabRowHeight: CGFloat = CGFloat(PeekPanelMetrics.tabRowHeight)

    public var titleBar: PeekTitleBarViewModel {
        didSet {
            recomputeHitRects()
            needsDisplay = true
        }
    }

    public var head: PeekHeadViewModel {
        didSet {
            recomputeHitRects()
            needsDisplay = true
        }
    }

    public var tabRow: PeekTabRowViewModel {
        didSet {
            recomputeHitRects()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            recomputeHitRects()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    // Callbacks wired by `PeekContainerController`
    public var onClose: (() -> Void)?
    public var onOpen: (() -> Void)?
    public var onSelectTab: ((PeekTabId) -> Void)?
    public var onSelectRange: ((PeekChartRange) -> Void)?
    public var onSelectPictureMode: ((PeekContractPictureMode) -> Void)?
    public var onBeginTitleDrag: (() -> Void)?
    public var onUpdateTitleDrag: ((CGFloat, CGFloat) -> Void)?
    public var onEndTitleDrag: (() -> Void)?
    public var onDoubleClickTitleBar: (() -> Void)?
    public var onBackgroundInteraction: (() -> Void)?

    // Exposed hit rects for deterministic unit-test verification
    public private(set) var closeButtonRect: CGRect = .zero
    public private(set) var openButtonRect: CGRect = .zero
    public private(set) var tabHitRects: [(id: PeekTabId, rect: CGRect)] = []
    public private(set) var rightSegmentHitRects: [(id: String, rect: CGRect)] = []

    private enum HoverPart: Equatable {
        case none
        case close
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
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    override public func accessibilityChildren() -> [Any]? {
        recomputeHitRects()
        let loc = localizer
        let inset = CGFloat(PeekPanelMetrics.contentInsetX)
        let width = max(0, bounds.width - 2 * inset)
        let titleX = closeButtonRect.maxX + 42
        let titleEnd = titleBar.hasOpenButton ? openButtonRect.minX - 10 : bounds.width - inset
        var parts: [PeekSpokenPart] = [
            .button(loc.string("peek.bar.close"), rect: closeButtonRect, help: loc.string("peek.bar.closeTip")) { [weak self] in self?.onClose?() },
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
            parts.append(.button(cost.spoken, rect: place.buttonRect, help: dilutedCostHelp) { [weak self] in self?.onSelectTab?(.details) })
        }
        if let quote {
            parts += spokenQuote(quote, x: inset + leftWidth, width: width - leftWidth, top: top)
        }

        var children: [Any] = parts.compactMap { $0.element(in: self) }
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
                chevronRect: CGRect(x: textX + costWidth + 1, y: y + 3.5, width: 11, height: 11)
            )
        }
    }

    private func recomputeHitRects() {
        dilutedCostPlace = placeDilutedCost(leftWidth: headLeftWidth ?? (bounds.width - 2 * CGFloat(PeekPanelMetrics.contentInsetX)) * 0.6)
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 80, bounds.width - insetX)

        // 1. Title Bar (`y = 0..38`)
        closeButtonRect = CGRect(x: insetX, y: (Self.titleBarHeight - 14.0) * 0.5, width: 14.0, height: 14.0)

        if titleBar.hasOpenButton {
            let openLabel = localizer.string("peek.bar.open")
            let openFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
            let openW = max(54.0, ceil(KeelTypography.measureSingleLine(openLabel, font: openFont).width + 24.0))
            openButtonRect = CGRect(
                x: rightEdge - openW,
                y: (Self.titleBarHeight - 24.0) * 0.5,
                width: openW,
                height: 24.0
            )
        } else {
            openButtonRect = .zero
        }

        // 3. Tab Row (`y = 132..160`, plus `8 pt` bottom margin to `168`)
        tabHitRects.removeAll()
        rightSegmentHitRects.removeAll()

        guard tabRow.isVisible else { return }
        let rowTop = Self.titleBarHeight + Self.headHeight
        let tabFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
        let segmentFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        let rightWidth = tabRow.rightControlKind == .none || tabRow.isRightControlHiddenKeepingPlace ? 0
            : tabRow.rightSegments.reduce(12) { $0 + segmentWidth($1.title, font: segmentFont) }

        if tabRow.hasMultipleTabs, !tabRow.tabs.isEmpty {
            // `qp-tabs`: a capsule of 28 pt with tabs of one width, 3 pt between them.
            let widths = tabRow.tabs.map { KeelTypography.measureSingleLine($0.title, font: tabFont).width }
            let count = CGFloat(widths.count), gaps = 3 * (count - 1) + 5
            let even = max(62, ceil((widths.max() ?? 0) + 18)), room = rightEdge - insetX - rightWidth - gaps
            // Where they do not fit beside the range each takes what its own name needs.
            let spare = max(4, min(20, (room - widths.reduce(0, +)) / count))
            var cursorX = insetX + 2.5
            for (place, tab) in tabRow.tabs.enumerated() {
                let width = even * count <= room ? even : widths[place] + spare
                tabHitRects.append((tab.id, CGRect(x: cursorX, y: rowTop + 2.5, width: width, height: 23)))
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
            var cursorX = rightEdge - totalInnerW
            for (idx, seg) in tabRow.rightSegments.enumerated() {
                let w = widths[idx]
                let rect = CGRect(x: cursorX, y: rowTop + 2, width: w, height: 24)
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
        if closeButtonRect.insetBy(dx: -3, dy: -3).contains(point) {
            return .close
        }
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
        case .close:
            return localizer.string("peek.bar.closeTip")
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
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredPart != .none {
            hoveredPart = .none
            toolTip = nil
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

        if hit == .titleBar {
            if event.clickCount >= 2 {
                pressedPart = .none
                onDoubleClickTitleBar?()
                return
            }
            isDraggingTitleBar = true
            dragStartScreenPoint = NSEvent.mouseLocation
            onBeginTitleDrag?()
        }
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isDraggingTitleBar else { return }
        let currentScreen = NSEvent.mouseLocation
        let dx = currentScreen.x - dragStartScreenPoint.x
        // Screen Y grows upward; workspace flipped Y grows downward.
        let dy = dragStartScreenPoint.y - currentScreen.y
        onUpdateTitleDrag?(dx, dy)
    }

    override public func mouseUp(with event: NSEvent) {
        if isDraggingTitleBar {
            isDraggingTitleBar = false
            pressedPart = .none
            onEndTitleDrag?()
            needsDisplay = true
            return
        }

        let wasPressed = pressedPart
        pressedPart = .none
        recomputeHitRects()
        let pt = convert(event.locationInWindow, from: nil)
        let nowHit = partAt(pt)
        needsDisplay = true

        guard wasPressed == nowHit else { return }
        switch nowHit {
        case .close:
            onClose?()
        case .open:
            onOpen?()
        case .tab(let tabId):
            onSelectTab?(tabId)
        case .rightSegment(let segId):
            chooseSegment(segId)
        case .dilutedCost:
            onSelectTab?(.details)
        case .titleBar, .sessionBadge, .none:
            break
        }
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        recomputeHitRects()
        sessionBadgeRect = .zero
        drawTitleBar()
        drawHead()
        if tabRow.isVisible {
            drawTabRow()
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

        // 1. Red window close dot (`qp-close`, 14 × 14)
        let closeFill: NSColor
        if theme.isWindowInactive {
            closeFill = theme.muted.withAlphaComponent(0.38)
        } else if pressedPart == .close {
            closeFill = KeelTheme.srgb(0xC9, 0x47, 0x40)
        } else {
            closeFill = KeelTheme.srgb(0xF2, 0x5C, 0x54)
        }
        KeelDrawing.fillRoundedRect(closeButtonRect, radius: 7.0, color: closeFill)
        KeelDrawing.strokeRoundedRect(
            closeButtonRect,
            radius: 7.0,
            lineWidth: 0.75,
            color: NSColor.black.withAlphaComponent(0.14)
        )
        if hoveredPart == .close || pressedPart == .close {
            KeelDrawing.drawCross(
                in: closeButtonRect,
                radius: 2.6,
                lineWidth: 1.3,
                color: NSColor.black.withAlphaComponent(0.62)
            )
        }

        // 2. Kind glyph badge (`qp-glyph`, 22 × 22, radius 7, `x = 16 + 14 + 12 = 42`)
        let glyphRect = CGRect(
            x: closeButtonRect.maxX + 12.0,
            y: (barH - 22.0) * 0.5,
            width: 22.0,
            height: 22.0
        )
        let glyphColors = PeekThemePalette.glyphBadgeColors(for: titleBar.glyphTone, theme: theme)
        KeelDrawing.fillRoundedRect(glyphRect, radius: 7.0, color: glyphColors.fill)
        PeekThemePalette.drawIcon(
            named: titleBar.glyphName,
            in: glyphRect.insetBy(dx: 4.5, dy: 4.5),
            pointSize: 11.5,
            color: glyphColors.foreground
        )

        // 3. `Open` capsule button (`qp-open`, height 24, radius 12)
        var titleMaxX = rightEdge
        if titleBar.hasOpenButton {
            KeelDrawing.fillRoundedRect(openButtonRect, radius: 12.0, color: theme.buttonGround)
            if pressedPart == .open {
                KeelDrawing.fillRoundedRect(openButtonRect, radius: 12.0, color: theme.pressOverlay)
            } else if hoveredPart == .open {
                KeelDrawing.fillRoundedRect(openButtonRect, radius: 12.0, color: theme.hoverOverlay)
            }
            if theme.drawsButtonEdges { KeelDrawing.strokeRoundedRect(openButtonRect, radius: 12.0, lineWidth: 1.0, color: theme.line) }
            let openFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
            KeelTypography.drawSingleLine(
                localizer.string("peek.bar.open"),
                in: openButtonRect.insetBy(dx: 8, dy: 0),
                font: openFont,
                color: theme.text,
                alignment: .center
            )
            titleMaxX = openButtonRect.minX - 10.0
        }

        // 4. Title (`**NVDA** · Position`, 13 pt)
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
                    .foregroundColor: theme.text,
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
            color: theme.text
        )
        let mutedStartX = insetX + boldW + 4.0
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
            KeelDrawing.drawChevron(direction: .right, in: place.chevronRect, lineWidth: 1.2, color: theme.muted)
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
        let valFont = KeelTypography.systemFont(ofSize: 26, weight: .semibold, tabularDigits: true)
        let wordFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let pillFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)

        // Beside the side column the answer is the price itself.
        let isFrozen = head.rightColumnMode == .side && head.quoteColumn?.isFrozen == true
        let valColor = PeekThemePalette.foreground(
            for: head.answerTone,
            colorRole: head.answerColorRole,
            theme: theme
        ).withAlphaComponent(isFrozen ? Self.frozenAlpha : 1)
        let valSize = (head.answerValue as NSString).size(withAttributes: [.font: valFont])
        let valDrawW = min(max(0, maxX - minX), ceil(valSize.width) + 1.0)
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
                cursorX += wordW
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
                    color: colors.foreground,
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
            let symX = lastX - 6.0 - symW
            let lastBaseline = row1Y + (24.0 - lastSize.height) * 0.5 + lastFont.ascender
            let symTopY = lastBaseline - qSymFont.ascender
            (q.symbol as NSString).draw(
                at: CGPoint(x: symX, y: symTopY),
                withAttributes: [.font: qSymFont, .foregroundColor: theme.muted]
            )
            minColX = min(minColX, symX)
        }

        // Row 2 (`y = topY + 51`, height 16): signed change & percent
        let row2Y = topY + 51.0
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
        let row3Y = topY + 70.0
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
            let sessRect = CGRect(x: baX - 7.0 - sessW, y: row3Y, width: sessW, height: 18.0)
            sessionBadgeRect = sessRect
            KeelDrawing.fillRoundedRect(sessRect, radius: 9.0, color: q.isFrozen ? theme.warningSoft : theme.accentSoft)
            KeelTypography.drawSingleLine(
                q.sessionLabel,
                in: sessRect,
                font: sessFont,
                color: q.isFrozen ? theme.warning : theme.accentInk,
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
        let valFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: true)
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
                color: theme.text.withAlphaComponent(q.isFrozen ? Self.frozenAlpha : 1),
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
            let sessRect = CGRect(x: timeX - 7.0 - sessW, y: sessionRowY, width: sessW, height: 18.0)
            sessionBadgeRect = sessRect
            KeelDrawing.fillRoundedRect(sessRect, radius: 9.0, color: q.isFrozen ? theme.warningSoft : theme.accentSoft)
            KeelTypography.drawSingleLine(
                q.sessionLabel,
                in: sessRect,
                font: sessFont,
                color: q.isFrozen ? theme.warning : theme.accentInk,
                alignment: .center
            )
            minColX = min(minColX, sessRect.minX)
        }

        return minColX
    }

    private func drawTabRow() {
        let ink = theme.glassInk

        // 1. The tabs (`tabs sm qp-tabs`)
        if let first = tabHitRects.first, let last = tabHitRects.last {
            let font = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
            let track = first.rect.union(last.rect).insetBy(dx: -2.5, dy: -2.5)
            KeelDrawing.fillRoundedRect(track, radius: 14, color: theme.tabsGround)
            if theme.drawsButtonEdges { KeelDrawing.strokeRoundedRect(track, radius: 14, lineWidth: 1, color: theme.line) }
            for item in tabRow.tabs {
                guard let hit = tabHitRects.first(where: { $0.id == item.id }) else { continue }
                if item.isSelected {
                    KeelDrawing.fillRoundedRect(hit.rect, radius: 11.5, color: theme.chosenTabGround)
                    if theme.drawsButtonEdges { KeelDrawing.strokeRoundedRect(hit.rect, radius: 11.5, lineWidth: 1, color: theme.line) }
                } else if hoveredPart == .tab(item.id) {
                    KeelDrawing.fillRoundedRect(hit.rect, radius: 11.5, color: theme.hoverOverlay)
                }
                KeelTypography.drawSingleLine(item.title, in: hit.rect, font: font, color: ink, alignment: .center)
            }
        }

        // 2. The range of the chart (`seg qp-range`)
        if let first = rightSegmentHitRects.first, let last = rightSegmentHitRects.last {
            let font = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
            let track = first.rect.union(last.rect)
            KeelDrawing.fillRoundedRect(track, radius: 6, color: theme.buttonGround)
            if theme.drawsButtonEdges { KeelDrawing.strokeRoundedRect(track, radius: 6, lineWidth: 1, color: theme.line) }
            for seg in tabRow.rightSegments {
                guard let hit = rightSegmentHitRects.first(where: { $0.id == seg.id }) else { continue }
                if seg.isSelected {
                    KeelDrawing.fillRoundedRect(hit.rect, radius: 6, color: theme.tint)
                } else if hoveredPart == .rightSegment(seg.id) {
                    KeelDrawing.fillRoundedRect(hit.rect, radius: 6, color: theme.hoverOverlay)
                }
                KeelTypography.drawSingleLine(
                    seg.title, in: hit.rect, font: font, color: seg.isSelected ? theme.onTint : theme.text, alignment: .center
                )
            }
        }
    }
}
