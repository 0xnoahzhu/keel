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
        case .mini: return 10
        case .small: return 11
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
    public static let sidebarDefaultWidth: CGFloat = 264
    public static let sidebarMinWidth: CGFloat = 212
    public static let sidebarMaxWidth: CGFloat = 340
    public static let inspectorDefaultWidth: CGFloat = 270
    public static let peekPanelWidth: CGFloat = 520
    public static let orderWindowSize = CGSize(width: 1040, height: 680)
    public static let alertWindowSize = CGSize(width: 1180, height: 744)

    // Controls
    public static let controlHeightMini: CGFloat = 16
    public static let controlHeightSmall: CGFloat = 20
    public static let controlHeightMedium: CGFloat = 24
    public static let controlHeightLarge: CGFloat = 28
    public static let controlHeightXL: CGFloat = 36

    public static let controlRadiusMini: CGFloat = 4
    public static let controlRadiusSmall: CGFloat = 5
    public static let controlRadiusMedium: CGFloat = 6

    public static let switchSize = CGSize(width: 36, height: 16)
    public static let checkboxSize: CGFloat = 16
    public static let checkboxRadius: CGFloat = 5
    public static let searchFieldSidebarHeight: CGFloat = 28
    public static let minClickableSize: CGFloat = 20
    public static let defaultClickableSize: CGFloat = 28

    // Tables & Lists
    public static let tableHeaderHeight: CGFloat = 28
    public static let tableRowHeight: CGFloat = 28
    public static let compactRowHeight: CGFloat = 24
    public static let sidebarRowHeight: CGFloat = 32
    public static let sidebarSectionHeaderHeight: CGFloat = 28
    public static let groupBannerHeight: CGFloat = 30
    public static let tableFooterHeight: CGFloat = 34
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
    public static let alertDefaultWidth: CGFloat = 268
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
            title, in: rect.insetBy(dx: 3, dy: 0), font: KeelTypography.systemFont(ofSize: 11),
            color: !isEnabled ? theme.faint : isDestructive ? theme.destructiveInk : theme.text, alignment: .center
        )
    }

    /// The box of a field: a soft fill without an edge, and a red line inside when what stands there is wrong.
    @MainActor
    public static func drawField(_ box: CGRect, radius: CGFloat, hasError: Bool = false, isEnabled: Bool = true, theme: KeelTheme) {
        let strength: CGFloat = isEnabled ? 1 : 0.4
        fillRoundedRect(box, radius: radius, color: theme.controlSubtleFill.faded(by: strength))
        if hasError {
            strokeRoundedRect(box, radius: radius, color: theme.dangerFill)
        } else if let edge = theme.controlEdge {
            strokeRoundedRect(box, radius: radius, color: edge.faded(by: strength))
        }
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
        (isEnabled ? theme.text : theme.faint.faded(by: strength)).setFill()
        CGRect(x: rect.midX - 4.5, y: rect.midY - 0.6, width: 9, height: 1.2).fill(using: .sourceOver)
        if isPlus { CGRect(x: rect.midX - 0.6, y: rect.midY - 4.5, width: 1.2, height: 9).fill(using: .sourceOver) }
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

    /// Draws a crisp vector chevron (`up`, `down`, `left`, `right`, or `upDown`).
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

        switch direction {
        case .down:
            path.move(to: CGPoint(x: cx - 3.5, y: cy - 1.5))
            path.line(to: CGPoint(x: cx, y: cy + 2.0))
            path.line(to: CGPoint(x: cx + 3.5, y: cy - 1.5))
        case .up:
            path.move(to: CGPoint(x: cx - 3.5, y: cy + 1.5))
            path.line(to: CGPoint(x: cx, y: cy - 2.0))
            path.line(to: CGPoint(x: cx + 3.5, y: cy + 1.5))
        case .left:
            path.move(to: CGPoint(x: cx + 1.5, y: cy - 3.5))
            path.line(to: CGPoint(x: cx - 2.0, y: cy))
            path.line(to: CGPoint(x: cx + 1.5, y: cy + 3.5))
        case .right:
            path.move(to: CGPoint(x: cx - 1.5, y: cy - 3.5))
            path.line(to: CGPoint(x: cx + 2.0, y: cy))
            path.line(to: CGPoint(x: cx - 1.5, y: cy + 3.5))
        case .upDown:
            path.move(to: CGPoint(x: cx - 2.8, y: cy - 1.6))
            path.line(to: CGPoint(x: cx, y: cy - 4.4))
            path.line(to: CGPoint(x: cx + 2.8, y: cy - 1.6))
            path.move(to: CGPoint(x: cx - 2.8, y: cy + 1.6))
            path.line(to: CGPoint(x: cx, y: cy + 4.4))
            path.line(to: CGPoint(x: cx + 2.8, y: cy + 1.6))
        }
        color.setStroke()
        path.stroke()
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
