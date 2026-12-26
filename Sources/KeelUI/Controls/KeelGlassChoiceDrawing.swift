import AppKit

// MARK: - Drawn Liquid Glass Surfaces for Switches, Sliders, Tick Boxes, and Radio Circles (`design/docs/LIQUID-GLASS-RULES.md`, section 0)

extension KeelDrawing {
    private static func isDarkDrawingAppearance() -> Bool {
        let match = NSAppearance.currentDrawing().bestMatch(from: [
            .accessibilityHighContrastDarkAqua,
            .darkAqua,
            .accessibilityHighContrastAqua,
            .aqua
        ])
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    /// Draws an outer shadow strictly outside `path` using an even-odd clip so translucent fills never pick up interior darkening.
    private static func drawOuterShadow(
        around rect: CGRect,
        radius: CGFloat,
        offsetY: CGFloat,
        blur: CGFloat,
        color: NSColor
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return }
        let clamped = min(radius, min(rect.width, rect.height) * 0.5)
        let path = CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
        let pad = blur * 2 + abs(offsetY) + 4
        ctx.saveGState()
        ctx.addRect(rect.insetBy(dx: -pad, dy: -pad))
        ctx.addPath(path)
        ctx.clip(using: .evenOdd)
        ctx.setShadow(offset: CGSize(width: 0, height: offsetY), blur: blur, color: color.cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// Draws the thin inner light rim and subtle outer shadow/hairline shared by switch tracks, tick boxes, and radio circles.
    @MainActor
    static func drawGlassRimAndShadow(
        in rect: CGRect,
        radius: CGFloat,
        isTinted: Bool,
        theme: KeelTheme
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let clamped = min(radius, min(rect.width, rect.height) * 0.5)
        if theme.increaseContrast {
            strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: theme.glassBorderRing)
            return
        }
        if theme.reduceTransparency {
            if let edge = theme.controlEdge {
                strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: edge)
            }
            return
        }

        let isDark = isDarkDrawingAppearance()
        if !isTinted {
            let shadowColor = isDark
                ? NSColor.black.withAlphaComponent(0.28)
                : KeelTheme.srgb(30, 46, 74, alpha: 0.11)
            drawOuterShadow(around: rect, radius: clamped, offsetY: -1.5, blur: 3.5, color: shadowColor)
        } else {
            let shadowColor = isDark
                ? NSColor.black.withAlphaComponent(0.22)
                : KeelTheme.srgb(24, 52, 96, alpha: 0.14)
            drawOuterShadow(around: rect, radius: clamped, offsetY: -1.0, blur: 2.0, color: shadowColor)
        }

        // Inner specular rim clipped to the shape.
        if let ctx = NSGraphicsContext.current?.cgContext {
            let clipPath = CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()

            if isTinted {
                strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: NSColor.white.withAlphaComponent(isDark ? 0.10 : 0.14))
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: 1.0, color: NSColor.white.withAlphaComponent(isDark ? 0.34 : 0.45), in: ctx)
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: -0.75, color: NSColor.white.withAlphaComponent(isDark ? 0.12 : 0.16), in: ctx)
            } else if isDark {
                strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: NSColor.white.withAlphaComponent(0.06))
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: 1.0, color: NSColor.white.withAlphaComponent(0.20), in: ctx)
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: -0.75, color: NSColor.white.withAlphaComponent(0.09), in: ctx)
            } else {
                strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: NSColor.white.withAlphaComponent(0.80))
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: 1.5, color: KeelTheme.srgb(30, 46, 74, alpha: 0.07), in: ctx)
                fillEdgeHighlight(in: rect, radius: clamped, shiftY: -1.0, color: NSColor.white.withAlphaComponent(0.90), in: ctx)
            }
            ctx.restoreGState()
        }

        // Crisp 0.5 pt outer hairline.
        let hairline: NSColor
        if isTinted {
            hairline = NSColor.black.withAlphaComponent(0.20)
        } else {
            hairline = isDark
                ? NSColor.black.withAlphaComponent(0.45)
                : KeelTheme.srgb(30, 46, 74, alpha: 0.16)
        }
        strokeRoundedRect(rect.insetBy(dx: -0.25, dy: -0.25), radius: clamped + 0.25, lineWidth: 0.5, color: hairline)

        if let edge = theme.controlEdge {
            strokeRoundedRect(rect, radius: clamped, lineWidth: 1.0, color: edge)
        }
    }

    private static func fillEdgeHighlight(
        in rect: CGRect,
        radius: CGFloat,
        shiftY: CGFloat,
        color: NSColor,
        in ctx: CGContext
    ) {
        let outer = CGPath(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerWidth: radius + 2, cornerHeight: radius + 2, transform: nil)
        let shifted = CGPath(roundedRect: rect.offsetBy(dx: 0, dy: shiftY), cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.addPath(outer)
        ctx.addPath(shifted)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// Draws the milky Liquid Glass knob of a switch or slider at rest (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
    /// Under Reduce Transparency or Increase Contrast, draws a plain white knob with a crisp edge.
    @MainActor
    public static func drawGlassKnob(in rect: CGRect, theme: KeelTheme) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = min(rect.width, rect.height) * 0.5

        if theme.isGlassPlain {
            fillRoundedRect(rect, radius: radius, color: .white)
            if theme.increaseContrast {
                strokeRoundedRect(
                    rect,
                    radius: radius,
                    lineWidth: 0.75,
                    color: NSColor.black.withAlphaComponent(isDarkDrawingAppearance() ? 0.55 : 0.65)
                )
            } else {
                strokeRoundedRect(
                    rect,
                    radius: radius,
                    lineWidth: 0.5,
                    color: KeelTheme.srgb(20, 30, 50, alpha: 0.20)
                )
            }
            return
        }

        // 1. Soft outer drop shadow (`0 1px 3px rgba(0,0,0,0.32)`), strictly outside the translucent body.
        drawOuterShadow(
            around: rect,
            radius: radius,
            offsetY: -1.0,
            blur: 3.0,
            color: NSColor.black.withAlphaComponent(0.32)
        )

        // 2. Milky glass diagonal gradient (`160deg`: white -> 70% white at 55% -> 90% white at 100%) + lower inner shade + white inner rim.
        if let ctx = NSGraphicsContext.current?.cgContext,
           let space = CGColorSpace(name: CGColorSpace.sRGB) {
            let clipPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()

            let colors: [CGColor] = [
                NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1.0).cgColor,
                NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.70).cgColor,
                NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90).cgColor
            ]
            let locations: [CGFloat] = [0.0, 0.55, 1.0]
            if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) {
                let start = CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY)
                let end = CGPoint(x: rect.maxX - rect.width * 0.28, y: rect.maxY)
                ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }

            // Subtle lower inner shade (`inset 0 -2px 2.5px -.5px rgba(20,30,50,0.20)`).
            let shadeColors: [CGColor] = [
                KeelTheme.srgb(20, 30, 50, alpha: 0.0).cgColor,
                KeelTheme.srgb(20, 30, 50, alpha: 0.20).cgColor
            ]
            if let shade = CGGradient(colorsSpace: space, colors: shadeColors as CFArray, locations: [0.0, 1.0]) {
                let shadeTop = max(rect.minY, rect.maxY - 3.0)
                ctx.drawLinearGradient(
                    shade,
                    start: CGPoint(x: rect.midX, y: shadeTop),
                    end: CGPoint(x: rect.midX, y: rect.maxY),
                    options: []
                )
            }

            // Crisp 0.5 pt pure white inner rim (`inset 0 0 0 .5px #fff`).
            strokeRoundedRect(rect, radius: radius, lineWidth: 0.75, color: NSColor.white.withAlphaComponent(0.95))
            ctx.restoreGState()
        }

        // 3. Outer 0.5 pt hairline (`0 0 0 .5px rgba(20,30,50,0.20)`).
        strokeRoundedRect(
            rect.insetBy(dx: -0.25, dy: -0.25),
            radius: radius + 0.25,
            lineWidth: 0.5,
            color: KeelTheme.srgb(20, 30, 50, alpha: 0.20)
        )
    }

    /// Draws the solid switch track with thin inner glass rim and subtle shadow (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
    @MainActor
    public static func drawGlassSwitchTrack(
        in rect: CGRect,
        isOn: Bool,
        isInvalid: Bool = false,
        theme: KeelTheme
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        let fill: NSColor
        if isOn {
            fill = isInvalid ? theme.dangerFill : theme.tint
        } else {
            fill = theme.text.withAlphaComponent(0.17)
        }
        fillRoundedRect(rect, radius: radius, color: fill)
        drawGlassRimAndShadow(in: rect, radius: radius, isTinted: isOn, theme: theme)
    }

    /// Draws a 16 × 16 glass tick box (`KeelCheckbox`, order review warning checkboxes, column chooser checkboxes; `design/docs/LIQUID-GLASS-RULES.md`, section 0).
    @MainActor
    public static func drawGlassTickBox(
        in rect: CGRect,
        state: KeelCheckboxState,
        isPressed: Bool = false,
        isEnabled: Bool = true,
        theme: KeelTheme
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = KeelMetrics.checkboxRadius
        drawFaded(by: isEnabled ? 1 : 0.4) {
            let isChosen = state != .off
            let fill: NSColor
            if isChosen {
                fill = theme.tint
            } else if theme.increaseContrast {
                fill = theme.glassRowBody
            } else {
                fill = theme.glassWell
            }
            fillRoundedRect(rect, radius: radius, color: fill)
            drawGlassRimAndShadow(in: rect, radius: radius, isTinted: isChosen, theme: theme)
            if !isChosen, !theme.increaseContrast {
                strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.text.withAlphaComponent(0.26))
            }
            switch state {
            case .off:
                break
            case .on:
                drawCheckmark(in: rect, lineWidth: 1.7, color: theme.onTint)
            case .mixed:
                let dash = CGRect(x: rect.midX - 4, y: rect.midY - 0.9, width: 8, height: 1.8)
                fillRoundedRect(dash, radius: 0.9, color: theme.onTint)
            }
            if isPressed {
                fillRoundedRect(rect, radius: radius, color: .black.withAlphaComponent(0.12))
            }
        }
    }

    /// Draws a 16 × 16 glass radio circle (`FormHoursRadioRowView` and any standalone round choice; `design/docs/LIQUID-GLASS-RULES.md`, section 0).
    @MainActor
    public static func drawGlassRadioCircle(
        in rect: CGRect,
        isSelected: Bool,
        isEnabled: Bool = true,
        theme: KeelTheme
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = min(rect.width, rect.height) * 0.5
        drawFaded(by: isEnabled ? 1 : 0.4) {
            let fill: NSColor
            if isSelected {
                fill = theme.tint
            } else if theme.increaseContrast {
                fill = theme.glassRowBody
            } else {
                fill = theme.glassWell
            }
            fillRoundedRect(rect, radius: radius, color: fill)
            drawGlassRimAndShadow(in: rect, radius: radius, isTinted: isSelected, theme: theme)
            if isSelected {
                let inset = max(3.5, rect.width * 0.3125)
                let dot = rect.insetBy(dx: inset, dy: inset)
                fillRoundedRect(dot, radius: dot.height * 0.5, color: theme.onTint)
            } else if !theme.increaseContrast {
                strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.text.withAlphaComponent(0.26))
            }
        }
    }
}

// MARK: - Slider With Milky Glass Knob at Rest and Clear Lens While Held (`design/docs/LIQUID-GLASS-RULES.md`, section 0)

/// `NSSlider` subclass keeping the system slider track, behavior, `neutralValue`, and accessibility,
/// while drawing the milky Liquid Glass knob at rest (zero glass views at rest) and mounting a clear `KeelGlassLens` while held.
public final class KeelSlider: NSSlider, KeelThemeable {
    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            sliderCell?.theme = theme
            trackFillColor = theme.tint
            knobLens.theme = theme
            syncLens()
            needsDisplay = true
        }
    }

    let knobLens: KeelGlassLens
    private var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            syncLens()
            needsDisplay = true
        }
    }

    private var sliderCell: KeelSliderCell? { cell as? KeelSliderCell }

    override public static var cellClass: AnyClass? {
        get { KeelSliderCell.self }
        set { super.cellClass = newValue }
    }

    public init(
        value: Double,
        minValue: Double,
        maxValue: Double,
        theme: KeelTheme = .default
    ) {
        self.theme = theme
        self.knobLens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        let customCell = KeelSliderCell()
        customCell.minValue = minValue
        customCell.maxValue = maxValue
        customCell.doubleValue = value
        customCell.theme = theme
        self.cell = customCell
        self.doubleValue = value
        self.trackFillColor = theme.tint
        self.isContinuous = true
        wantsLayer = true
        clipsToBounds = false
        knobLens.isHidden = true
        KeelPressEnd.watch(self) { [weak self] _ in self?.isHeld = false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var isHeldWithLens: Bool {
        isHeld && isEnabled && window != nil && !OffscreenRenderer.isRenderingOffscreen && !theme.isGlassPlain
    }

    /// Toggles the held lens programmatically (for tests and 3x `GlassCamera` captures).
    public func setHeldForPreview(_ held: Bool) {
        isHeld = held
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { isHeld = false }
        syncLens()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if OffscreenRenderer.isRenderingOffscreen, knobLens.superview != nil {
            knobLens.isHidden = true
            knobLens.removeFromSuperview()
            sliderCell?.hidesDrawnKnob = false
        }
    }

    override public func layout() {
        super.layout()
        if isHeldWithLens { placeKnobLens() }
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isHeld = true
        defer { isHeld = false }
        super.mouseDown(with: event)
    }

    override public func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        if isHeldWithLens { placeKnobLens() }
        return super.sendAction(action, to: target)
    }

    private func syncLens() {
        let show = isHeldWithLens
        sliderCell?.hidesDrawnKnob = show
        if show {
            if knobLens.superview !== self { addSubview(knobLens) }
            knobLens.isHidden = false
            placeKnobLens()
        } else {
            knobLens.isHidden = true
            knobLens.removeFromSuperview()
        }
    }

    private func placeKnobLens() {
        guard let cell = sliderCell else { return }
        let rect = cell.visualKnobRect(from: cell.knobRect(flipped: isFlipped))
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let widthScale: CGFloat = theme.reduceMotion ? 1.0 : 1.22
        let heightScale: CGFloat = theme.reduceMotion ? 1.0 : 1.30
        let place = KeelDropWay.Place(middle: rect.midX, width: rect.width * widthScale)
        knobLens.put(place, y: rect.minY, height: rect.height)
        knobLens.hold(at: KeelDropWay.Place(middle: rect.midX, width: rect.width * widthScale, height: heightScale))
    }
}

private final class KeelSliderCell: NSSliderCell {
    var theme: KeelTheme = .default
    var hidesDrawnKnob = false

    func visualKnobRect(from knobRect: NSRect) -> CGRect {
        let w = min(max(knobRect.width, 18), 22)
        let h = min(max(knobRect.height, 14), 16)
        return CGRect(
            x: (knobRect.midX - w * 0.5).rounded(),
            y: (knobRect.midY - h * 0.5).rounded(),
            width: w,
            height: h
        )
    }

    override func drawKnob(_ knobRect: NSRect) {
        guard !hidesDrawnKnob else { return }
        let rect = visualKnobRect(from: knobRect)
        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) {
            KeelDrawing.drawGlassKnob(in: rect, theme: theme)
        }
    }

    override func continueTracking(last lastPoint: NSPoint, current currentPoint: NSPoint, in controlView: NSView) -> Bool {
        let ok = super.continueTracking(last: lastPoint, current: currentPoint, in: controlView)
        if let slider = controlView as? KeelSlider {
            slider.needsLayout = true
            slider.layoutSubtreeIfNeeded()
        }
        return ok
    }
}
