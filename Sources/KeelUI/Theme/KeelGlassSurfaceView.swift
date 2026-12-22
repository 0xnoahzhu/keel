import AppKit

/// Reusable Liquid Glass surface view (`GLASS-KIT-SPEC.md` `lg`, `MACOS27-MEASURED.md`).
///
/// In a live window with standard transparency, hosts an internal `NSVisualEffectView` behind its rim and border.
/// When rendered offscreen without a window (`OffscreenRenderer`), or when `reduceTransparency` / `increaseContrast`
/// is active, draws the measured plain Graphite tone fill so glass controls remain crisp and legible.
public final class KeelGlassSurfaceView: NSView, KeelThemeable {
    public var kind: KeelGlassKind {
        didSet { updateEffectConfiguration() }
    }

    public var cornerRadius: CGFloat {
        didSet { updateEffectConfiguration() }
    }

    public var drawsRimAndBorder: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { updateEffectConfiguration() }
    }

    private let effectView = NSVisualEffectView()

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
        setupEffectView()
        updateEffectConfiguration()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private var usesPlainFill: Bool {
        window == nil
            || OffscreenRenderer.isRenderingOffscreen
            || theme.reduceTransparency
            || theme.increaseContrast
            || kind == .tintedPrimary
            || kind == .tintedRise
            || kind == .tintedFall
    }

    private func setupEffectView() {
        effectView.blendingMode = .withinWindow
        effectView.wantsLayer = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateEffectConfiguration()
    }

    private func updateEffectConfiguration() {
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        let plain = usesPlainFill
        effectView.isHidden = plain
        effectView.material = theme.visualEffectMaterial(for: kind)
        effectView.state = theme.isWindowInactive ? .inactive : .active
        let clampedRadius = max(0, cornerRadius)
        effectView.layer?.cornerRadius = clampedRadius
        effectView.layer?.masksToBounds = true
        needsDisplay = true
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = min(cornerRadius, min(rect.width, rect.height) * 0.5)

        if usesPlainFill {
            effectView.isHidden = true
            let fill = theme.glassFill(for: kind, isOffscreen: true)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        } else {
            effectView.isHidden = false
            let tintOverlay = theme.glassFill(for: kind, isOffscreen: false)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: tintOverlay)
        }

        guard drawsRimAndBorder else { return }

        // Specular top rim (`--g-rim-hi`, suppressed on inactive windows and tinted fills)
        if !theme.isWindowInactive,
           kind != .tintedPrimary,
           kind != .tintedRise,
           kind != .tintedFall,
           rect.height >= 8 {
            NSGraphicsContext.current?.saveGraphicsState()
            let clip = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, radius - 0.5), yRadius: max(0, radius - 0.5))
            clip.addClip()
            let rimPath = NSBezierPath()
            rimPath.lineWidth = 1.0
            rimPath.move(to: CGPoint(x: rect.minX + radius * 0.4, y: rect.minY + 1.0))
            rimPath.line(to: CGPoint(x: rect.maxX - radius * 0.4, y: rect.minY + 1.0))
            theme.glassTopRim.setStroke()
            rimPath.stroke()
            NSGraphicsContext.current?.restoreGraphicsState()
        }

        let borderWidth: CGFloat = (theme.showBorders || theme.increaseContrast) ? 1.25 : 0.75
        KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: borderWidth, color: theme.glassBorderRing)
    }
}
