import AppKit

/// Standard macOS 27 control size tiers (`LIQUID-GLASS-RULES.md` §10, `MACOS27-MEASURED.md` §5).
///
/// Mini, small, and medium controls are rounded rectangles; large and extra-large controls are capsules.
public enum KeelControlSize: String, Sendable, Hashable, Codable, CaseIterable {
    case mini
    case small
    case medium
    case largeCapsule
    case extraLargeCapsule

    public var height: CGFloat {
        switch self {
        case .mini: return KeelMetrics.controlHeightMini
        case .small: return KeelMetrics.controlHeightSmall
        case .medium: return KeelMetrics.controlHeightMedium
        case .largeCapsule: return KeelMetrics.controlHeightLarge
        case .extraLargeCapsule: return KeelMetrics.controlHeightXL
        }
    }

    public var cornerRadius: CGFloat {
        switch self {
        case .mini: return KeelMetrics.controlRadiusMini
        case .small: return KeelMetrics.controlRadiusSmall
        case .medium: return KeelMetrics.controlRadiusMedium
        case .largeCapsule: return height * 0.5
        case .extraLargeCapsule: return height * 0.5
        }
    }

    public var horizontalPadding: CGFloat {
        switch self {
        case .mini: return 7
        case .small: return 9
        case .medium: return 13
        case .largeCapsule: return 15
        case .extraLargeCapsule: return 20
        }
    }

    public var fontSize: CGFloat {
        switch self {
        case .mini: return 12
        case .small: return 13
        case .medium: return 13
        case .largeCapsule: return 13
        case .extraLargeCapsule: return 13
        }
    }
}

/// Measured macOS 27 layout, spacing, corner radius, and motion constants (`MACOS27-MEASURED.md`, `ANSWERS.md`).
public enum KeelMetrics {
    // Window & Chrome
    public static let windowDefaultSize = CGSize(width: 1440, height: 900)
    public static let windowCornerRadius: CGFloat = 16.5
    public static let menuBarHeight: CGFloat = 24
    public static let toolbarHeight: CGFloat = 52
    public static let toolbarGroupHeight: CGFloat = 36
    public static let toolbarButtonSize: CGFloat = 28
    public static let toolbarGroupInset: CGFloat = 4
    public static let toolbarGroupGap: CGFloat = 8
    public static let stickyPocketHeight: CGFloat = 80

    // Panes & Sheets
    public static let sidebarDefaultWidth: CGFloat = 296
    public static let sidebarMinWidth: CGFloat = 244
    public static let sidebarMaxWidth: CGFloat = 380
    public static let inspectorDefaultWidth: CGFloat = 270
    public static let peekPanelWidth: CGFloat = 560
    public static let peekFloatingHeight: CGFloat = 610
    public static let orderWindowSize = CGSize(width: 1060, height: 706)
    public static let alertWindowSize = CGSize(width: 1180, height: 636)

    // Controls
    public static let controlHeightMini: CGFloat = 18
    public static let controlHeightSmall: CGFloat = 24
    public static let controlHeightMedium: CGFloat = 26
    public static let controlHeightLarge: CGFloat = 30
    public static let controlHeightXL: CGFloat = 38

    public static let controlRadiusMini: CGFloat = 4
    public static let controlRadiusSmall: CGFloat = 5
    public static let controlRadiusMedium: CGFloat = 6

    /// Inset of the chosen lens inside a segmented/choice capsule (`3 pt` for `>= 24 pt`, `2 pt` below `24 pt`).
    public static func segmentLensInset(forCapsuleHeight height: CGFloat) -> CGFloat {
        height >= 24 ? 3 : 2
    }

    /// Inset of the chosen grey lens inside a single-piece small chip or tile (`KeelChip`, `AlertKindGridView`, `ChartIntervalPopover`).
    public static let chipLensInset: CGFloat = 2

    /// Corner radius of a Good Till Date calendar day cell (`12 pt`).
    public static let dayCellCornerRadius: CGFloat = 12

    /// Padding around a glass control's bounds so the outward 4 pt focus ring is never clipped.
    public static let focusRingPad: CGFloat = 6

    /// Hairline between `−` and `+` inside horizontal and vertical glass steppers (`KeelStepper`, order stepper, alert stepper).
    public static let stepperDividerThickness: CGFloat = 1
    public static let stepperHorizontalDividerInset: CGFloat = 5
    public static let stepperVerticalDividerInset: CGFloat = 3

    /// Distance between two buttons in a table row (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
    public static let tableRowButtonGap: CGFloat = 6

    /// Minimum width of a piece in a segmented/choice capsule so its lens is always at least `1.5×` as wide as high.
    public static func segmentMinPieceWidth(forCapsuleHeight height: CGFloat) -> CGFloat {
        max(0, 1.5 * height - 2)
    }

    public static let switchSize = CGSize(width: 36, height: 16)
    public static let checkboxSize: CGFloat = 16
    public static let checkboxRadius: CGFloat = 5
    public static let searchFieldSidebarHeight: CGFloat = 30
    public static let minClickableSize: CGFloat = 20
    public static let defaultClickableSize: CGFloat = 28

    // Tables & Lists
    public static let tableHeaderHeight: CGFloat = 32
    public static let tableRowHeight: CGFloat = 30
    public static let compactRowHeight: CGFloat = 26
    public static let sidebarRowHeight: CGFloat = 36
    public static let sidebarSectionHeaderHeight: CGFloat = 28
    public static let groupBannerHeight: CGFloat = 32
    public static let tableFooterHeight: CGFloat = 36
    public static let rowCornerRadius: CGFloat = 7
    public static let rowHorizontalInset: CGFloat = 4

    // Menus, Popovers, Sheets, Alerts, Tooltips
    public static let menuCornerRadius: CGFloat = 13
    public static let menuPadding: CGFloat = 5
    public static let menuItemHeight: CGFloat = 24
    public static let menuSeparatorHeight: CGFloat = 11
    public static let menuHeaderHeight: CGFloat = 20
    public static let menuHighlightRadius: CGFloat = 7

    public static let popoverCornerRadius: CGFloat = 14
    public static let popoverArrowWidth: CGFloat = 22
    public static let popoverArrowHeight: CGFloat = 9
    public static let sheetCornerRadius: CGFloat = 16
    public static let alertCornerRadius: CGFloat = 20
    public static let alertDefaultWidth: CGFloat = 300
    public static let cardCornerRadius: CGFloat = 10
    public static let tooltipCornerRadius: CGFloat = 5
    public static let tooltipMaxWidth: CGFloat = 300

    // Spacing Grid
    public static let spaceXXS: CGFloat = 2
    public static let spaceXS: CGFloat = 4
    public static let spaceSM: CGFloat = 6
    public static let spaceMD: CGFloat = 8
    public static let spaceLG: CGFloat = 12
    public static let spaceXL: CGFloat = 16
    public static let spaceXXL: CGFloat = 20

    // Interaction & Motion
    public static let dragActivationThreshold: CGFloat = 4.0
    public static let reorderAnimationDuration: TimeInterval = 0.16
    public static let tickFlashDuration: TimeInterval = 0.90
    public static let popoverAnimationDuration: TimeInterval = 0.14
    public static let sheetAnimationDuration: TimeInterval = 0.24
    public static let switchAnimationDuration: TimeInterval = 0.15
    /// How long the pointer rests on a control before its help tag shows.
    public static let tooltipDelay: TimeInterval = 0.6
}

/// Crisp vector drawing helpers shared across controls, tables, and layers.
public enum KeelDrawing {
    /// Fills a rounded rectangle path.
    public static func fillRoundedRect(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        let clamped = min(radius, min(rect.width, rect.height) * 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: clamped, yRadius: clamped)
        color.setFill()
        path.fill()
    }

    /// The flat ground of a control in the toolbar and in the top row of the lock screen: one quiet fill, no rim, no shadow (A60).
    public static func drawFlatWell(_ rect: CGRect, theme: KeelTheme, isHovered: Bool = false) {
        fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.toolbarWell)
        if isHovered { fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.hoverOverlay) }
        // Whoever asks for more contrast, or for borders, gets the edge back.
        if theme.increaseContrast || theme.showBorders {
            strokeRoundedRect(rect, radius: rect.height * 0.5, lineWidth: 1.0, color: theme.line)
        }
    }

    /// Strokes an inset hairline rounded rectangle border so strokes never clip outside `rect`.
    public static func strokeRoundedRect(
        _ rect: CGRect,
        radius: CGFloat,
        lineWidth: CGFloat = 1.0,
        color: NSColor
    ) {
        guard rect.width > lineWidth, rect.height > lineWidth else { return }
        let insetRect = rect.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
        let clamped = max(0, min(radius - lineWidth * 0.5, min(insetRect.width, insetRect.height) * 0.5))
        let path = NSBezierPath(roundedRect: insetRect, xRadius: clamped, yRadius: clamped)
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()
    }

    /// A button at the end of a row. On the chosen row it is a card of the page, so that it does not sink into the colour of the choice.
    @MainActor
    public static func drawRowButton(
        _ title: String, in rect: CGRect, isOnChosenRow: Bool, isPointedAt: Bool, isPressed: Bool = false,
        isDestructive: Bool = false, isEnabled: Bool = true, theme: KeelTheme
    ) {
        fillRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: isOnChosenRow ? theme.panel : theme.controlFill)
        if isEnabled, isPressed || isPointedAt {
            fillRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        if let edge = theme.controlEdge { strokeRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: edge) }
        KeelTypography.drawSingleLine(
            title, in: rect.insetBy(dx: 3, dy: 0), font: KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize),
            color: !isEnabled ? theme.faint : isDestructive ? theme.destructiveInk : theme.text, alignment: .center
        )
    }

    /// A level: its fill ends straight, only the track has round corners.
    @MainActor
    public static func drawMeter(_ track: CGRect, fraction: CGFloat, tone: KeelMeterTone = .normal, theme: KeelTheme) {
        let radius = min(2.5, track.height * 0.5)
        fillRoundedRect(track, radius: radius, color: theme.controlTrack)
        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).addClip()
        let fill = switch tone {
        case .critical: theme.dangerFill
        case .warning: theme.warningFill
        case .normal, .automatic: theme.tint
        }
        fill.setFill()
        CGRect(x: track.minX, y: track.minY, width: track.width * min(1, max(0, fraction)), height: track.height).fill(using: .sourceOver)
        NSGraphicsContext.current?.restoreGraphicsState()
        if let edge = theme.controlEdge { strokeRoundedRect(track, radius: radius, color: edge) }
    }

    /// The button that takes a number one step down or up.
    @MainActor
    public static func drawStepButton(_ rect: CGRect, isPlus: Bool, isPressed: Bool = false, isEnabled: Bool = true, theme: KeelTheme) {
        let strength: CGFloat = isEnabled ? 1 : 0.6
        fillRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: (isEnabled ? theme.controlFill : theme.controlSubtleFill).faded(by: strength))
        if isPressed { fillRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: theme.pressOverlay) }
        if let edge = theme.controlEdge { strokeRoundedRect(rect, radius: KeelMetrics.controlRadiusSmall, color: edge.faded(by: strength)) }
        drawStepSign(in: rect, isPlus: isPlus, color: isEnabled ? theme.text : theme.faint.faded(by: strength))
    }

    /// The minus or the plus of a step button, in its middle.
    public static func drawStepSign(in rect: CGRect, isPlus: Bool, color: NSColor) {
        let path = NSBezierPath(), arm: CGFloat = 3.75
        path.lineWidth = 0.975
        path.lineCapStyle = .round
        path.move(to: CGPoint(x: rect.midX - arm, y: rect.midY))
        path.line(to: CGPoint(x: rect.midX + arm, y: rect.midY))
        if isPlus {
            path.move(to: CGPoint(x: rect.midX, y: rect.midY - arm))
            path.line(to: CGPoint(x: rect.midX, y: rect.midY + arm))
        }
        color.setStroke()
        path.stroke()
    }

    /// Draws something as a whole and lays it down `strength` as strong as it is, as a control that cannot be used is drawn: its parts
    /// cover each other as always, and the white word on a chosen part or the white knob of a switch can still be seen.
    public static func drawFaded(by strength: CGFloat, _ draw: () -> Void) {
        guard strength < 1, let context = NSGraphicsContext.current?.cgContext else {
            draw()
            return
        }
        context.saveGState()
        context.setAlpha(strength)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The surface of something that is carried with the pointer: above its neighbours, with a shadow and a thin line around it.
    @MainActor
    public static func drawLifted(_ rect: CGRect, radius: CGFloat, theme: KeelTheme) {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGraphicsContext.current?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.36 : 0.18)
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.set()
        fillRoundedRect(rect, radius: radius, color: theme.liftedSurface)
        NSGraphicsContext.current?.restoreGraphicsState()
        strokeRoundedRect(
            rect.insetBy(dx: -0.5, dy: -0.5), radius: radius + 0.5, lineWidth: 0.5, color: theme.text.withAlphaComponent(isDark ? 0.18 : 0.12)
        )
    }

    /// Draws the ring of the keyboard around a control: 3 points wide, one point outside of `rect`. A view may draw beyond its bounds.
    public static func drawFocusRing(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        strokeRoundedRect(rect.insetBy(dx: -4, dy: -4), radius: radius + 4, lineWidth: 3.0, color: color)
    }

    /// The ring of a row, a heading or an entry of a list: inside, because the neighbours leave no room for it.
    public static func drawInnerFocusRing(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        strokeRoundedRect(rect, radius: radius, lineWidth: 2.0, color: color)
    }

    /// Name for `drawSymbol` of the one icon that Apple's symbols do not have: three candles, the icon of the Trade page.
    public static let candlesSymbolName = "keel.candles"

    /// Name for `drawSymbol` of a pencil in outline; the one of Apple is a single slanted stroke at the size of a small button.
    public static let pencilSymbolName = "keel.pencil"

    /// Name for `drawSymbol` of the result card icon (a card with a line of prices, `account.html` line 3).
    public static let cardSymbolName = "keel.card"

    /// Icon box side for a standalone icon in a segmented piece or a round button beside it (`0.3 * H + 7.5`).
    public static func capsuleIconBox(forHeight height: CGFloat) -> CGFloat {
        0.3 * height + 7.5
    }

    /// The point size at which a symbol of Apple is as large as the icon of the design in a box of `box` points: 13 in a small button,
    /// 16 in a usual one, 22 in the toolbar. Apple's symbols fill their size very differently, so each has its own share.
    public static func symbolPointSize(for symbolName: String, box: CGFloat) -> CGFloat? {
        let onGrid: CGFloat? = switch symbolName {
        case "xmark": 14.1
        case "plus", "minus": 16
        case "chevron.left", "chevron.right": 14.3
        case "chevron.down", "chevron.up": 14
        case "trash": 14.2
        case "eye": 11.6
        // Only in the bell's popover, where it stands larger in its small button.
        case "gearshape": 17.6
        case "sidebar.left": 13.4
        case "checkmark": 14.6
        case "arrow.up.right": 14.4
        case "list.bullet": 14.5
        case "square.grid.2x2": 16.5
        case "macwindow.on.rectangle": 12.2
        case "play.fill": 15
        case pencilSymbolName: 20
        case cardSymbolName: 20
        default: nil
        }
        return onGrid.map { $0 * box / 20 }
    }

    /// The result card icon on a 20-point grid (`account.html` line 3); `pointSize` is the side of the grid as it is drawn.
    private static func drawCard(in rect: CGRect, pointSize: CGFloat, color: NSColor) {
        let scale = pointSize / 20, isFlipped = NSGraphicsContext.current?.isFlipped ?? true
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 10) * scale, y: rect.midY + (y - 10) * scale * (isFlipped ? 1 : -1))
        }
        let topLeft = at(4.25, 2.75), bottomRight = at(15.75, 17.25)
        let cardFrame = CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
        let card = NSBezierPath(roundedRect: cardFrame, xRadius: 2.25 * scale, yRadius: 2.25 * scale)
        card.lineWidth = 1.5 * scale
        card.lineCapStyle = .round
        card.lineJoinStyle = .round
        color.setStroke()
        card.stroke()

        let lines = NSBezierPath()
        lines.lineWidth = 1.5 * scale
        lines.lineCapStyle = .round
        lines.lineJoinStyle = .round
        lines.move(to: at(6.75, 10.5))
        lines.line(to: at(9, 8.25))
        lines.line(to: at(10.75, 9.75))
        lines.line(to: at(13.25, 6.75))
        lines.move(to: at(7, 13.75))
        lines.line(to: at(13, 13.75))
        lines.stroke()
    }

    /// Resolution-independent template picture of one of Keel's own icons, sharp at 1x and 2x.
    public static func templateImage(named symbolName: String, size: CGSize) -> NSImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let pointSize = min(size.width, size.height)
        guard symbolName == cardSymbolName || symbolName == pencilSymbolName || symbolName == candlesSymbolName else { return nil }
        let image = NSImage(size: size, flipped: true) { bounds in
            switch symbolName {
            case cardSymbolName:
                drawCard(in: bounds, pointSize: pointSize, color: .black)
            case pencilSymbolName:
                drawPencil(in: bounds, pointSize: pointSize, color: .black)
            case candlesSymbolName:
                drawCandles(in: bounds, pointSize: pointSize, color: .black)
            default:
                return false
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The pencil on a 20-point grid; `pointSize` is the side of the grid as it is drawn.
    private static func drawPencil(in rect: CGRect, pointSize: CGFloat, color: NSColor) {
        let scale = pointSize / 20, isFlipped = NSGraphicsContext.current?.isFlipped ?? true
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - 10) * scale, y: rect.midY + (y - 10) * scale * (isFlipped ? 1 : -1))
        }
        let path = NSBezierPath()
        path.lineWidth = 1.5 * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: at(13.75, 3.5))
        path.curve(to: at(16.5, 6.25), controlPoint1: at(15.35, 1.95), controlPoint2: at(18.05, 4.65))
        path.line(to: at(6.9, 15.85))
        path.line(to: at(3.25, 16.75))
        path.line(to: at(4.15, 13.1))
        path.close()
        path.move(to: at(12, 5.25))
        path.line(to: at(14.75, 8))
        color.setStroke()
        path.stroke()
    }

    /// Three candles on a 20-point grid, scaled so that they look as large as a symbol of `pointSize`.
    private static func drawCandles(in rect: CGRect, pointSize: CGFloat, color: NSColor) {
        let scale = pointSize * 1.4 / 20
        // Each candle: its middle, the ends of its wick, and its body, measured from the top as in the design.
        let candles: [(x: CGFloat, wick: ClosedRange<CGFloat>, body: ClosedRange<CGFloat>)] = [
            (5, 7...16.75, 9.25...14.5), (10, 3.25...13, 5.5...10.75), (15, 5.5...15, 8...12),
        ]
        let isFlipped = NSGraphicsContext.current?.isFlipped ?? true
        func y(_ value: CGFloat) -> CGFloat { rect.midY + (value - 10) * scale * (isFlipped ? 1 : -1) }
        color.setFill()
        color.setStroke()
        for candle in candles {
            let x = rect.midX + (candle.x - 10) * scale
            let wick = NSBezierPath()
            wick.lineWidth = 1.5 * scale
            wick.lineCapStyle = .round
            wick.move(to: CGPoint(x: x, y: y(candle.wick.lowerBound)))
            wick.line(to: CGPoint(x: x, y: y(candle.wick.upperBound)))
            wick.stroke()
            let ends = [y(candle.body.lowerBound), y(candle.body.upperBound)].sorted()
            let body = CGRect(x: x - 1.5 * scale, y: ends[0] - 0.5 * scale, width: 3 * scale, height: ends[1] - ends[0] + scale)
            NSBezierPath(roundedRect: body, xRadius: 0.5 * scale, yRadius: 0.5 * scale).fill()
        }
    }

    /// Draws an SF Symbol tinted with `color` centered in `rect`, falling back to a crisp vector glyph if unavailable.
    public static func drawSymbol(
        named symbolName: String,
        in rect: CGRect,
        pointSize: CGFloat = 13,
        weight: NSFont.Weight = .regular,
        color: NSColor
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        if symbolName == candlesSymbolName {
            drawCandles(in: rect, pointSize: pointSize, color: color)
            return
        }
        if symbolName == pencilSymbolName {
            drawPencil(in: rect, pointSize: pointSize, color: color)
            return
        }
        if symbolName == cardSymbolName {
            if let image = templateImage(named: cardSymbolName, size: CGSize(width: pointSize, height: pointSize)),
               let ctx = NSGraphicsContext.current?.cgContext {
                let target = CGRect(
                    x: rect.midX - pointSize * 0.5,
                    y: rect.midY - pointSize * 0.5,
                    width: pointSize,
                    height: pointSize
                )
                var imgRect = target
                if let cgImage = image.cgImage(forProposedRect: &imgRect, context: NSGraphicsContext.current, hints: nil) {
                    ctx.saveGState()
                    if NSGraphicsContext.current?.isFlipped ?? true {
                        ctx.translateBy(x: target.minX, y: target.maxY)
                        ctx.scaleBy(x: 1, y: -1)
                    } else {
                        ctx.translateBy(x: target.minX, y: target.minY)
                    }
                    let localRect = CGRect(origin: .zero, size: target.size)
                    ctx.clip(to: localRect, mask: cgImage)
                    color.setFill()
                    ctx.fill(localRect)
                    ctx.restoreGState()
                    return
                }
            }
            drawCard(in: rect, pointSize: pointSize, color: color)
            return
        }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        if let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil),
           let configured = base.withSymbolConfiguration(config) {
            let size = configured.size
            let target = CGRect(
                x: rect.midX - size.width * 0.5,
                y: rect.midY - size.height * 0.5,
                width: size.width,
                height: size.height
            )
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                var imgRect = target
                if let cgImage = configured.cgImage(forProposedRect: &imgRect, context: NSGraphicsContext.current, hints: nil) {
                    // Note: in flipped NSView coordinates, CGContext mask drawing flips vertically unless adjusted.
                    ctx.translateBy(x: target.minX, y: target.maxY)
                    ctx.scaleBy(x: 1, y: -1)
                    let localRect = CGRect(origin: .zero, size: target.size)
                    ctx.clip(to: localRect, mask: cgImage)
                    color.setFill()
                    ctx.fill(localRect)
                    ctx.restoreGState()
                    return
                }
                ctx.restoreGState()
            }
        }
        drawFallbackGlyph(named: symbolName, in: rect, color: color)
    }

    /// Draws a chevron (`up`, `down`, `left`, `right`, or `upDown`) that is as large as its box asks for: in the box of 16 of a pop-up
    /// button it is 8 wide and 4 high, in a box of 13 it is 6.5 wide, in one of 10 it is 5.
    public static func drawChevron(
        direction: ChevronDirection,
        in rect: CGRect,
        lineWidth: CGFloat = 1.4,
        color: NSColor
    ) {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let cx = rect.midX
        let cy = rect.midY
        let side = min(rect.width, rect.height)
        let arm = side / 4, tip = side / 8

        switch direction {
        case .down:
            path.move(to: CGPoint(x: cx - arm, y: cy - tip))
            path.line(to: CGPoint(x: cx, y: cy + tip))
            path.line(to: CGPoint(x: cx + arm, y: cy - tip))
        case .up:
            path.move(to: CGPoint(x: cx - arm, y: cy + tip))
            path.line(to: CGPoint(x: cx, y: cy - tip))
            path.line(to: CGPoint(x: cx + arm, y: cy + tip))
        case .left:
            path.move(to: CGPoint(x: cx + tip, y: cy - arm))
            path.line(to: CGPoint(x: cx - tip, y: cy))
            path.line(to: CGPoint(x: cx + tip, y: cy + arm))
        case .right:
            path.move(to: CGPoint(x: cx - tip, y: cy - arm))
            path.line(to: CGPoint(x: cx + tip, y: cy))
            path.line(to: CGPoint(x: cx - tip, y: cy + arm))
        case .upDown:
            let half = side * 3 / 16, near = side * 1.5 / 16, far = side * 4.5 / 16
            path.move(to: CGPoint(x: cx - half, y: cy - near))
            path.line(to: CGPoint(x: cx, y: cy - far))
            path.line(to: CGPoint(x: cx + half, y: cy - near))
            path.move(to: CGPoint(x: cx - half, y: cy + near))
            path.line(to: CGPoint(x: cx, y: cy + far))
            path.line(to: CGPoint(x: cx + half, y: cy + near))
        }
        color.setStroke()
        path.stroke()
    }

    /// The larger arrow that opens a group or stands at an entry with a submenu (`--i-rt`): it fills more than two thirds of its box.
    public static func drawDisclosure(_ direction: ChevronDirection, in box: CGRect, color: NSColor) {
        drawChevron(direction: direction, in: box.insetBy(dx: -box.width * 0.19, dy: -box.height * 0.19), lineWidth: box.width * 0.1125, color: color)
    }

    public enum ChevronDirection: Sendable {
        case up
        case down
        case left
        case right
        case upDown
    }

    /// Draws a crisp checkmark centered in `rect`.
    public static func drawCheckmark(in rect: CGRect, lineWidth: CGFloat = 1.7, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let cx = rect.midX
        let cy = rect.midY
        path.move(to: CGPoint(x: cx - 3.8, y: cy + 0.2))
        path.line(to: CGPoint(x: cx - 1.1, y: cy + 3.0))
        path.line(to: CGPoint(x: cx + 4.0, y: cy - 2.8))
        color.setStroke()
        path.stroke()
    }

    /// Draws a crisp `×` close/remove mark centered in `rect`.
    public static func drawCross(in rect: CGRect, radius: CGFloat = 3.2, lineWidth: CGFloat = 1.4, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        let cx = rect.midX
        let cy = rect.midY
        path.move(to: CGPoint(x: cx - radius, y: cy - radius))
        path.line(to: CGPoint(x: cx + radius, y: cy + radius))
        path.move(to: CGPoint(x: cx + radius, y: cy - radius))
        path.line(to: CGPoint(x: cx - radius, y: cy + radius))
        color.setStroke()
        path.stroke()
    }

    private static func drawFallbackGlyph(named name: String, in rect: CGRect, color: NSColor) {
        switch name {
        case "xmark":
            drawCross(in: rect, color: color)
        case "checkmark":
            drawCheckmark(in: rect, color: color)
        case "chevron.down":
            drawChevron(direction: .down, in: rect, color: color)
        case "chevron.up":
            drawChevron(direction: .up, in: rect, color: color)
        case "chevron.left":
            drawChevron(direction: .left, in: rect, color: color)
        case "chevron.right":
            drawChevron(direction: .right, in: rect, color: color)
        default:
            let dotRect = CGRect(x: rect.midX - 3, y: rect.midY - 3, width: 6, height: 6)
            fillRoundedRect(dotRect, radius: 3, color: color)
        }
    }
}
