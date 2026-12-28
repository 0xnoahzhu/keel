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
        drawIcon(isPlus ? .plus : .minus, box: 13, in: rect, color: isEnabled ? theme.text : theme.faint.faded(by: strength))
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

    /// Icon box side for a standalone icon in a segmented piece or a round button beside it (`0.3 * H + 7.5`).
    public static func capsuleIconBox(forHeight height: CGFloat) -> CGFloat {
        0.3 * height + 7.5
    }
}
