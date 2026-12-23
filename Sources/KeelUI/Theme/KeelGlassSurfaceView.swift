import AppKit

/// Glass behind the side bar, a menu or a group of the toolbar (`GLASS-KIT-SPEC.md` `lg`, `MACOS27-MEASURED.md`).
///
/// In a window an `NSVisualEffectView` blurs the page and the tint of the design lies on it. Without a window
/// (`OffscreenRenderer`), or when `reduceTransparency` / `increaseContrast` is active, a plain fill of the same tone stands there.
/// The groups of the toolbar are flat wells: a translucent fill and nothing else.
public final class KeelGlassSurfaceView: NSView, KeelThemeable {
    public var kind: KeelGlassKind {
        didSet { updateEffectConfiguration() }
    }

    public var cornerRadius: CGFloat {
        didSet { updateEffectConfiguration() }
    }

    public var drawsRimAndBorder: Bool {
        didSet { paint.needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { updateEffectConfiguration() }
    }

    private let effectView = NSVisualEffectView()
    /// Above the blur: a view cannot draw over its own subviews.
    private let paint = KeelPaintView()

    public init(
        kind: KeelGlassKind = .capsule,
        cornerRadius: CGFloat = KeelMetrics.toolbarGroupHeight * 0.5,
        drawsRimAndBorder: Bool = true,
        theme: KeelTheme = .default
    ) {
        self.kind = kind
        self.cornerRadius = cornerRadius
        self.drawsRimAndBorder = drawsRimAndBorder
        self.theme = theme
        super.init(frame: .zero)
        effectView.blendingMode = .withinWindow
        effectView.wantsLayer = true
        paint.onDraw = { [weak self] rect in self?.drawSurface(in: rect) }
        for view in [effectView, paint] {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        updateEffectConfiguration()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private var isFlat: Bool {
        switch kind {
        case .capsule, .floatingPanel, .chip, .tintedPrimary, .tintedRise, .tintedFall: true
        case .sidebarPane, .inspectorPane, .menu, .popover, .alert: false
        }
    }

    private var usesPlainFill: Bool {
        isFlat || window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency || theme.increaseContrast
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateEffectConfiguration()
    }

    override public func layout() {
        super.layout()
        effectView.frame = bounds
        paint.frame = bounds
    }

    private func updateEffectConfiguration() {
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        effectView.isHidden = usesPlainFill
        effectView.material = theme.visualEffectMaterial(for: kind)
        effectView.state = theme.isWindowInactive ? .inactive : .active
        effectView.layer?.cornerRadius = max(0, cornerRadius)
        effectView.layer?.masksToBounds = true
        needsLayout = true
        paint.needsDisplay = true
    }

    private func drawSurface(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        effectView.isHidden = usesPlainFill
        let radius = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        let fill = theme.glassFill(for: kind, isOffscreen: usesPlainFill)
        guard !isFlat else {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
            return
        }
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        if drawsRimAndBorder { KeelLayerCard.drawEdges(rect, radius: radius, theme: theme) }
    }
}

/// Draws what its owner says, and lets every click through.
final class KeelPaintView: NSView {
    var onDraw: ((CGRect) -> Void)?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}
