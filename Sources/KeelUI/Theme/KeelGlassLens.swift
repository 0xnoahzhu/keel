import AppKit
import QuartzCore

/// The way of a drop: the middle runs on a spring; the faster it is, the longer and thinner the drop; on arrival it is round again.
/// The same function and the same numbers as in the prototype.
public struct KeelDropWay: Sendable {
    public static let duration = 0.46
    /// How much higher the lens is in the middle of its way.
    public static let lift: CGFloat = 0.13

    private static let speed = 15.2
    private static let damping = 0.8
    private static let damped = 15.2 * 0.6

    /// Where the lens is: its middle, its width, and its height as a share of the height at rest.
    public struct Place: Equatable, Sendable {
        public var middle: CGFloat
        public var width: CGFloat
        public var height: CGFloat

        public init(middle: CGFloat, width: CGFloat, height: CGFloat = 1) {
            self.middle = middle
            self.width = width
            self.height = height
        }
    }

    public let from: Place
    public let to: Place
    /// The lens stays between these two edges, those of the first and the last cell.
    public let low: CGFloat
    public let high: CGFloat

    public init(from: Place, to: Place, low: CGFloat, high: CGFloat) {
        self.from = from
        self.to = to
        self.low = low
        self.high = high
    }

    public func place(after seconds: Double) -> Place {
        guard seconds > 0 else { return from }
        guard seconds < Self.duration else { return to }
        let fade = exp(-Self.damping * Self.speed * seconds)
        let share = 1 - fade * (cos(Self.damped * seconds) + Self.damping * Self.speed / Self.damped * sin(Self.damped * seconds))
        let velocity = Self.speed * Self.speed / Self.damped * fade * sin(Self.damped * seconds)
        let way = to.middle - from.middle
        let width = from.width + (to.width - from.width) * min(max(share, 0), 1)
        let stretch = min(abs(way) * velocity * 0.045, width * 0.5)
        let left = max(from.middle + way * share - (width + stretch) / 2, min(low, from.middle - from.width / 2))
        let right = min(from.middle + way * share + (width + stretch) / 2, max(high, from.middle + from.width / 2))
        let swell = sin(.pi * min(1, seconds / Self.duration))
        return Place(
            middle: (left + right) / 2,
            width: max(4, right - left),
            height: 1 + (from.height - 1) * fade + Self.lift * swell * swell - 0.2 * stretch / max(width, 1)
        )
    }
}

/// Clear glass that lies under the chosen word and glides to the next one like a drop. Only this carrier is moved and stretched on the
/// way: the glass never changes its size, the window server runs the key frames, and the main thread is free.
///
/// Where there can be no glass (`KeelGlassBody` says when) a plain pill lies here and glides all the same. With Reduce Motion it is set
/// down at its new place at once.
public final class KeelGlassLens: NSView, KeelThemeable {
    /// Layers that go the same way in the same moments.
    public var companions: [CALayer] = []

    /// A disabled control's lens has no glass and no shadow.
    public var isUsable = true {
        didSet { if isUsable != oldValue { updateLook() } }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateLook()
        }
    }

    /// Optional fixed corner radius when the lens sits inside a rounded-square tile (e.g. GTD day picker); `nil` draws a capsule.
    public var customCornerRadius: CGFloat? {
        didSet {
            guard customCornerRadius != oldValue else { return }
            needsLayout = true
            updateLook()
        }
    }

    private let glass = NSGlassEffectView()
    private var rest = KeelDropWay.Place(middle: 0, width: 10)
    private var row: (y: CGFloat, height: CGFloat) = (0, 10)
    private var way: (drop: KeelDropWay, begin: CFTimeInterval)?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        glass.style = .clear
        glass.autoresizingMask = [.width, .height]
        updateLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
    override public func accessibilityChildren() -> [Any]? { [] }

    public var isPlain: Bool {
        window == nil || OffscreenRenderer.isRenderingOffscreen || !isUsable || theme.isWindowInactive || theme.isGlassPlain
    }

    /// The place at rest: where the lens lies or will lie when it has arrived.
    public var place: KeelDropWay.Place { rest }

    /// Where the lens is seen at this moment, on its way too: a new way begins there.
    public var placeNow: KeelDropWay.Place {
        guard let way else { return rest }
        let gone = CACurrentMediaTime() - way.begin
        return gone < KeelDropWay.duration ? way.drop.place(after: gone) : rest
    }

    private var resolvedCornerRadius: CGFloat {
        min(customCornerRadius ?? (bounds.height / 2), min(bounds.width, bounds.height) / 2)
    }

    override public func layout() {
        super.layout()
        if (glass.superview === self) == isPlain { updateLook() }
        let r = resolvedCornerRadius
        if glass.superview === self {
            if glass.frame != bounds { glass.frame = bounds }
            if glass.cornerRadius != r { glass.cornerRadius = r }
        }
        if layer?.cornerRadius != r { layer?.cornerRadius = r }
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, KeelPointer.isReparentingBetweenWindows { return }
        updateLook()
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLook()
    }

    /// Sets the lens down in this row, without a way: the first time, after a new layout, or when another view shows the same row.
    public func put(_ place: KeelDropWay.Place, y: CGFloat, height: CGFloat) {
        guard place.middle.isFinite, place.width.isFinite, place.height.isFinite, y.isFinite, height.isFinite, height > 0 else { return }
        row = (y, height)
        rest = KeelDropWay.Place(middle: place.middle, width: max(0, place.width))
        way = nil
        carried.forEach { $0.removeAnimation(forKey: Self.key) }
        settle()
    }

    /// Lets the lens glide to this place, from where it is seen now or from `start`.
    public func glide(to place: KeelDropWay.Place, from start: KeelDropWay.Place? = nil, low: CGFloat, high: CGFloat) {
        guard place.middle.isFinite, place.width.isFinite, place.height.isFinite, low.isFinite, high.isFinite else { return }
        let from = start ?? placeNow
        guard !theme.reduceMotion, window != nil, !OffscreenRenderer.isRenderingOffscreen else {
            put(place, y: row.y, height: row.height)
            return
        }
        rest = KeelDropWay.Place(middle: place.middle, width: max(0, place.width))
        settle()
        let drop = KeelDropWay(from: from, to: rest, low: low, high: high)
        let begin = CACurrentMediaTime()
        way = (drop, begin)
        let steps = 46
        let places = (0...steps).map { drop.place(after: KeelDropWay.duration * Double($0) / Double(steps)) }
        for layer in carried {
            let animation = CAKeyframeAnimation(keyPath: "transform")
            animation.values = places.map { NSValue(caTransform3D: transform(to: $0, of: layer)) }
            animation.calculationMode = .linear
            animation.duration = KeelDropWay.duration
            animation.beginTime = layer.convertTime(begin, from: nil)
            animation.fillMode = .backwards
            layer.add(animation, forKey: Self.key)
        }
    }

    /// Holds the lens at this place without a way: under a finger that drags it.
    public func hold(at place: KeelDropWay.Place) {
        guard place.middle.isFinite, place.width.isFinite, place.height.isFinite else { return }
        way = nil
        rest = place
        carried.forEach { $0.removeAnimation(forKey: Self.key) }
        settle()
    }

    private static let key = "keel.drop"
    private var carried: [CALayer] { (layer.map { [$0] } ?? []) + companions }

    private var restBox: CGRect {
        let height = row.height * rest.height
        return CGRect(x: rest.middle - rest.width / 2, y: row.y + (row.height - height) / 2, width: rest.width, height: height)
    }

    private func settle() {
        let box = restBox
        guard box.origin.x.isFinite, box.origin.y.isFinite, box.size.width.isFinite, box.size.height.isFinite else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        carried.forEach { $0.transform = CATransform3DIdentity }
        if frame != box { frame = box }
        companions.forEach { if $0.frame != box { $0.frame = box } }
        let r = resolvedCornerRadius
        if glass.superview === self {
            if glass.frame != bounds { glass.frame = bounds }
            if glass.cornerRadius != r { glass.cornerRadius = r }
        }
        if layer?.cornerRadius != r { layer?.cornerRadius = r }
        CATransaction.commit()
    }

    private func updateLook() {
        let plain = isPlain
        let r = resolvedCornerRadius
        // Hidden is not enough: `cacheDisplay` draws hidden glass too, as a black or white shape.
        if plain {
            glass.removeFromSuperview()
        } else if glass.superview !== self {
            glass.frame = bounds
            glass.cornerRadius = r
            addSubview(glass)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let baseFill: NSColor
            if theme.isWindowInactive, !theme.isGlassPlain {
                // Flat inactive lens (`glass.css` `.win.inactive --lq-lens`): readable contrast >= 4.5:1 with dimmed `glassInk`.
                baseFill = theme.dynamicColor(
                    dark: KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.11),
                    light: KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.62)
                )
            } else {
                baseFill = theme.glassPlainLens
            }
            let fill = isUsable ? baseFill : baseFill.faded(by: 0.6)
            layer?.backgroundColor = plain ? fill.cgColor : nil
            if plain, let edge = theme.controlEdge {
                layer?.borderWidth = 1
                layer?.borderColor = (isUsable ? edge : edge.faded(by: 0.6)).cgColor
            } else {
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
        }
        layer?.cornerRadius = r
    }

    /// Turns the box at rest into the box of this place, around the middle of the lens.
    private func transform(to place: KeelDropWay.Place, of layer: CALayer) -> CATransform3D {
        let wide = place.width / max(rest.width, 1)
        let high = place.height / max(rest.height, 0.001)
        let box = layer.bounds.size
        let half = CGPoint(x: (0.5 - layer.anchorPoint.x) * box.width, y: (0.5 - layer.anchorPoint.y) * box.height)
        let move = CATransform3DMakeTranslation(place.middle - rest.middle + half.x * (1 - wide), half.y * (1 - high), 0)
        return CATransform3DScale(move, wide, high, 1)
    }
}
