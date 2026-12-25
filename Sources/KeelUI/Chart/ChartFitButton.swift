import AppKit

/// `Auto`, under the axis of the prices: it stands there only while the prices are not fitted to the candles in view (`PLAN.md` A119).
/// Glass capsule on Trade (`.full`); stays plain on chart tiles, Order Window, and New Alert.
@MainActor
final class ChartFitButton: NSButton {
    var onPress: (() -> Void)?
    private var shownTheme: KeelTheme?
    private var currentTheme: KeelTheme = .default
    private var usesGlass = false
    private var glassBody: KeelGlassBody?
    private var focusOverlay: KeelPaintView?
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        focusRingType = .exterior
        refusesFirstResponder = false
        target = self
        action = #selector(pressed)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let had = self.isPressed || (clearHover && self.isHovered)
            self.isPressed = false
            if clearHover { self.isHovered = false }
            if had { self.glassBody?.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }

    private static let font = KeelTypography.systemFont(ofSize: 11, weight: .medium)
    private static let focusPad: CGFloat = 6

    var widthNeeded: CGFloat { ceil(KeelTypography.measureSingleLine(title, font: Self.font).width) + 12 }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        syncGlassMode()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        glassBody?.frame = bounds
        focusOverlay?.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
    }

    override func layout() {
        super.layout()
        glassBody?.frame = bounds
        focusOverlay?.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        glassBody?.needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        glassBody?.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if usesGlass {
            isPressed = true
            glassBody?.needsDisplay = true
            defer {
                isPressed = false
                glassBody?.needsDisplay = true
            }
            super.mouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override var acceptsFirstResponder: Bool { isEnabled && !isHidden }

    override func becomeFirstResponder() -> Bool {
        focusOverlay?.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        focusOverlay?.needsDisplay = true
        return super.resignFirstResponder()
    }

    private func syncGlassMode() {
        let shouldUseGlass = (superview as? ChartCanvasView)?.style == .full
        if shouldUseGlass == usesGlass, (!shouldUseGlass || glassBody != nil) { return }
        usesGlass = shouldUseGlass
        if usesGlass {
            clipsToBounds = false
            layer?.masksToBounds = false
            layer?.backgroundColor = nil
            layer?.borderWidth = 0
            layer?.cornerRadius = 0
            focusRingType = .none
            if glassBody == nil {
                let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: currentTheme)
                body.plainFill = currentTheme.panel
                body.onDraw = { [weak self] rect in self?.drawOnGlass(in: rect) }
                let focus = KeelPaintView()
                focus.onDraw = { [weak self] rect in self?.drawGlassFocus(in: rect) }
                addSubview(body)
                addSubview(focus)
                glassBody = body
                focusOverlay = focus
                body.frame = bounds
                focus.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
            }
        } else {
            glassBody?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            focusOverlay = nil
            layer?.cornerRadius = 4
            layer?.borderWidth = 1
            focusRingType = .exterior
        }
        shownTheme = nil
    }

    func show(title: String, toolTip: String?, theme: KeelTheme) {
        currentTheme = theme
        syncGlassMode()
        if self.toolTip != toolTip { self.toolTip = toolTip }
        guard self.title != title || shownTheme != theme else { return }
        shownTheme = theme
        if usesGlass {
            self.title = title
            glassBody?.theme = theme
            glassBody?.plainFill = theme.panel
            glassBody?.isUsable = isEnabled
            glassBody?.needsDisplay = true
            focusOverlay?.needsDisplay = true
        } else {
            attributedTitle = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: theme.text])
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = theme.panel.cgColor
                layer?.borderColor = theme.separator.cgColor
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !usesGlass else { return }
        super.draw(dirtyRect)
    }

    private func drawOnGlass(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isEnabled, !currentTheme.isWindowInactive, isHovered || isPressed {
            let color = isPressed && glassBody?.isPlain == true ? currentTheme.pressOverlay : currentTheme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: color)
        }
        KeelTypography.drawSingleLine(title, in: rect, font: Self.font, color: currentTheme.glassInk, alignment: .center)
    }

    private func drawGlassFocus(in rect: CGRect) {
        guard window?.firstResponder === self && isEnabled else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: currentTheme.focusRing)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shownTheme = nil
        glassBody?.needsDisplay = true
        superview?.needsDisplay = true
    }

    @objc private func pressed() { onPress?() }
}
