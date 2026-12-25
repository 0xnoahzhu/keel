import AppKit

/// One piece of macOS's own Liquid Glass (`NSGlassEffectView`) under a control. The control keeps its mouse, its keyboard, its name for
/// VoiceOver and its drawing; what it drew into itself it draws into `onDraw` now, which lies on the glass.
///
/// The click has to land on something inside the content of the glass: only then does the glass light up under a press and give a
/// little (macOS 27 listens on the holder of the content). So the content takes the click and hands it up: a view that does not
/// answer `mouseDown` passes it to the views above it, and one of them is the control.
///
/// Where there can be no glass a plain ground of the same shape stands here: without a window, in a picture of `OffscreenRenderer`
/// (`cacheDisplay` draws no glass), on glass, with Reduce Transparency or Increase Contrast, and while the control cannot be used.
public final class KeelGlassBody: NSView, KeelThemeable {
    /// Draws words, symbol and the light under the pointer, in the coordinates of the body (flipped).
    public var onDraw: ((CGRect) -> Void)? {
        didSet { content.onDraw = onDraw }
    }

    /// Nil: a capsule.
    public var cornerRadius: CGFloat? {
        didSet { if cornerRadius != oldValue { placeAll() } }
    }

    /// A colour in the glass: in full for the one main button of a window, a breath of it for a meaning (`KeelTheme.glassDanger`).
    public var tint: NSColor? {
        didSet { updateLook() }
    }

    /// The ground where the body is not glass. Nil: the well of `KeelTheme.glassWell`.
    public var plainFill: NSColor? {
        didSet { flat.needsDisplay = true }
    }

    /// Whether `tint` is also painted over `plainFill` when plain. Turn off when `plainFill` already carries the tone.
    public var tintsPlainFill = true {
        didSet { if tintsPlainFill != oldValue { flat.needsDisplay = true } }
    }

    /// Off for a bar that only carries others: the glass does not answer a press then.
    public var isInteractive: Bool {
        didSet { glass.effectIsInteractive = isInteractive }
    }

    /// A control that cannot be used has no glass.
    public var isUsable = true {
        didSet { if isUsable != oldValue { updateLook() } }
    }

    /// On for a control that can be used and stays a plain ground all the same: the main button of a window behind.
    public var isFlat = false {
        didSet { if isFlat != oldValue { updateLook() } }
    }

    /// Off while another glass carries this control (for example, a message capsule growing out of the bell): hides the body's
    /// own glass and plain ground without hiding what lies on it.
    public var showsSurface = true {
        didSet { if showsSurface != oldValue { updateLook() } }
    }

    public var theme: KeelTheme {
        didSet { updateLook() }
    }

    /// What lies on the glass: controls that carry child views put them here so clicks still reach the glass content.
    public var contentView: NSView { content }

    /// Margin around tinted glass so `clipsToBounds` keeps the full glass shadow while preventing macOS 27's tinted `NSGlassEffectView`
    /// from blanking out `cacheDisplay(in:)` on unrelated subrects of ancestor views.
    private static let clipPad: CGFloat = 24

    private let glassClip = KeelFlippedView()
    private let glass = NSGlassEffectView()
    private let flat = KeelPaintView()
    private let content = KeelGlassContentView()

    public init(cornerRadius: CGFloat? = nil, tint: NSColor? = nil, isInteractive: Bool = true, theme: KeelTheme = .default) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.isInteractive = isInteractive
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        for view in [glassClip, glass, flat, content] as [NSView] { view.autoresizingMask = [.width, .height] }
        glass.effectIsInteractive = isInteractive
        glassClip.addSubview(glass)
        flat.onDraw = { [weak self] rect in self?.drawPlainGround(in: rect) }
        addSubview(flat)
        updateLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }
    override public func accessibilityChildren() -> [Any]? {
        content.subviews.isEmpty ? [] : NSAccessibility.unignoredChildren(from: content.subviews)
    }

    /// Whether a plain ground stands here in place of the glass.
    public var isPlain: Bool {
        window == nil || OffscreenRenderer.isRenderingOffscreen || !isUsable || isFlat || theme.isGlassPlain
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeAll()
    }

    override public func layout() {
        super.layout()
        let wantsGlass = showsSurface && !isPlain
        if (glassClip.superview === self) != wantsGlass {
            updateLook()
        } else {
            placeAll()
        }
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLook()
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        glass.tintColor = isUsable ? tint : nil
        flat.needsDisplay = true
        content.needsDisplay = true
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            content.needsDisplay = true
            flat.needsDisplay = true
        }
    }

    private var radius: CGFloat { min(cornerRadius ?? .infinity, min(bounds.width, bounds.height) * 0.5) }

    private func placeAll() {
        if glassClip.superview === self {
            placeGlass()
        } else {
            content.translatesAutoresizingMaskIntoConstraints = true
            content.autoresizingMask = [.width, .height]
            content.frame = bounds
        }
        flat.frame = bounds
        flat.needsDisplay = true
    }

    private func placeGlass() {
        let pad = tint == nil ? 0 : Self.clipPad
        glassClip.frame = bounds.isEmpty ? .zero : bounds.insetBy(dx: -pad, dy: -pad)
        glass.frame = bounds.isEmpty ? .zero : CGRect(origin: CGPoint(x: pad, y: pad), size: bounds.size)
        glass.cornerRadius = radius
        glass.needsLayout = true
    }

    /// Glass or plain ground. What lies on it moves from the one to the other.
    private func updateLook() {
        let plain = isPlain
        let wantsGlass = showsSurface && !plain
        flat.isHidden = !showsSurface || !plain
        glass.tintColor = isUsable ? tint : nil
        glass.effectIsInteractive = isInteractive
        glassClip.clipsToBounds = tint != nil
        if !wantsGlass, content.superview !== self {
            glass.contentView = nil
            glassClip.removeFromSuperview()
            content.translatesAutoresizingMaskIntoConstraints = true
            content.autoresizingMask = [.width, .height]
            content.frame = bounds
            addSubview(content)
        } else if wantsGlass, glassClip.superview !== self {
            content.removeFromSuperview()
            placeGlass()
            addSubview(glassClip)
            content.translatesAutoresizingMaskIntoConstraints = true
            content.autoresizingMask = [.width, .height]
            content.frame = bounds
            glass.contentView = content
        }
        placeAll()
        content.needsDisplay = true
    }

    /// A picture is drawn while the view hangs in a window too: then the glass cannot be seen, and the ground is drawn below the words.
    fileprivate func drawGroundOfPicture(in rect: CGRect) {
        if showsSurface, OffscreenRenderer.isRenderingOffscreen, glassClip.superview === self { drawPlainGround(in: rect) }
    }

    private func drawPlainGround(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: plainFill ?? theme.glassWell)
        if isUsable, tintsPlainFill, let tint { KeelDrawing.fillRoundedRect(rect, radius: radius, color: tint) }
        if let edge = theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, color: isUsable ? edge : edge.faded(by: 0.6))
        }
    }
}

/// What lies on the glass: it takes the click for the control below which the glass lies, and draws what the control says.
private final class KeelGlassContentView: NSView {
    var onDraw: ((CGRect) -> Void)? {
        didSet { needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        var above = superview
        while let view = above, !(view is KeelGlassBody) { above = view.superview }
        return above?.superview?.acceptsFirstMouse(for: event) ?? super.acceptsFirstMouse(for: event)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { view in
            var above = view.superview
            while let current = above, !(current is KeelGlassBody) { above = current.superview }
            if let owner = above?.superview as? any KeelAccessibilityHitContainer,
               let hit = owner.keelAccessibilityChild(at: point) {
                return hit
            }
            if let owner = above?.superview, owner.isAccessibilityElement() {
                return owner
            }
            return nil
        } ?? super.accessibilityHitTest(point)
    }
    /// Without this a click on a control in the title bar would move the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        var above = superview
        while let view = above, !(view is KeelGlassBody) { above = view.superview }
        (above as? KeelGlassBody)?.drawGroundOfPicture(in: bounds)
        onDraw?(bounds)
    }
}
