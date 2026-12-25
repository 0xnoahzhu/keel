import AppKit

/// A hairline on a ground, in the coordinates of the view.
public struct KeelGroundLine {
    public let place: CGRect
    public let color: NSColor

    public init(_ place: CGRect, _ color: NSColor) {
        self.place = place
        self.color = color
    }
}

/// The ground of a page, of a pane or of everything behind a sheet: one colour, a hairline here and there, and little else.
///
/// The colour lies in the layer. A view that fills itself in `draw(_:)` gets a picture as large as itself from macOS, and two or three of
/// them while it changes: 56 MB each for a window of 2560 x 1424 points, for nothing but a colour. What a ground writes or draws besides,
/// `paint(_:)`, goes into views that are only as large as `paintedParts` says.
open class KeelGroundView: KeelFlippedView {
    /// The colour of all of the view.
    open var ground: NSColor { .clear }

    /// They lie below everything that the view holds.
    open var lines: [KeelGroundLine] { [] }

    /// Where `paint(_:)` draws; what it draws elsewhere is not seen.
    open var paintedParts: [CGRect] { [] }

    /// Everything that is shown besides the ground and its lines, in the coordinates of the view. Called for each part.
    open func paint(_ dirtyRect: CGRect) {}

    private var lineLayers: [CALayer] = []
    private var parts: [KeelGroundPart] = []
    /// Parts added during `viewWillDraw()` while in a window, which macOS will not visit in the current `cacheDisplay` pass.
    private var unvisitedParts: [CGRect] = []
    /// The ground itself is to be shown anew. macOS also tells it when only something that lies on it is.
    private var isStale = true

    /// `false` while a picture is made of the view (`cacheDisplay`), the only time that macOS asks with a context at hand: the shadows of
    /// all that lies right on a view with a layer of its own would fall upwards there.
    override open var wantsUpdateLayer: Bool { NSGraphicsContext.current == nil }

    override open func updateLayer() {
        guard let layer else { return }
        let lines = lines
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer.backgroundColor = ground.cgColor
            layer.contents = nil
            while lineLayers.count < lines.count { lineLayers.append(CALayer()) }
            for (index, line) in lineLayers.enumerated() {
                line.isHidden = index >= lines.count
                guard index < lines.count else { continue }
                if line.superlayer !== layer {
                    line.zPosition = -1
                    layer.addSublayer(line)
                }
                line.frame = lines[index].place
                line.backgroundColor = lines[index].color.cgColor
            }
        }
        unvisitedParts = []
        CATransaction.commit()
    }

    /// In a picture (`cacheDisplay`). The ground and hairlines are drawn here; each `KeelGroundPart`
    /// paints its own slice once. Only parts added during `viewWillDraw()` while in a window (too late
    /// for macOS to visit in this pass) are painted directly here.
    override open func draw(_ dirtyRect: NSRect) {
        drawGround()
        guard !unvisitedParts.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        for place in unvisitedParts where place.intersects(dirtyRect) {
            context.saveGState()
            context.clip(to: place)
            paint(dirtyRect.intersection(place))
            context.restoreGState()
        }
        // `cacheDisplay` draws twice: into a context without a size first, and only then into the picture.
        if context.width > 0 { unvisitedParts = [] }
    }

    private func drawGround() {
        ground.setFill()
        bounds.fill()
        for line in lines {
            line.color.setFill()
            line.place.fill(using: .sourceOver)
        }
    }

    private func resolvedParts() -> [CGRect] {
        paintedParts.map { $0.integral.intersection(bounds) }.filter { !$0.isEmpty }
    }

    /// Where the parts lie is known only when the view that inherits this has placed what it holds. That they are there has to be
    /// settled now: macOS draws the views that it found when it began, and one that came later would be missing in the first picture.
    override open func layout() {
        super.layout()
        unvisitedParts = []
        haveParts(paintedParts.count)
    }

    override open func viewWillDraw() {
        let places = resolvedParts()
        if isStale || !partsMatch(places) { placeParts(places) }
        isStale = false
        super.viewWillDraw()
    }

    private func partsMatch(_ places: [CGRect]) -> Bool {
        var visible = 0
        for part in parts where !part.isHidden {
            guard visible < places.count, part.frame == places[visible] else { return false }
            visible += 1
        }
        return visible == places.count
    }

    private func haveParts(_ count: Int) {
        while parts.count < count { parts.append(KeelGroundPart()) }
        for part in parts where part.superview !== self { addSubview(part, positioned: .below, relativeTo: nil) }
    }

    private func placeParts(_ places: [CGRect]) {
        let existing = parts.count
        haveParts(places.count)
        if window != nil && places.count > existing {
            unvisitedParts = Array(places[existing...])
        }
        for (index, part) in parts.enumerated() {
            part.isHidden = index >= places.count
            guard index < places.count else { continue }
            if part.frame != places[index] { part.frame = places[index] }
            part.needsDisplay = true
        }
    }

    override open var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            if newValue {
                isStale = true
                if NSGraphicsContext.current == nil { haveParts(paintedParts.count) }
            }
            super.needsDisplay = newValue
        }
    }

    override open func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        if changed { isStale = true }
        super.setFrameSize(newSize)
        if changed { super.needsDisplay = true }
    }

    override open func viewDidChangeEffectiveAppearance() {
        isStale = true
        super.viewDidChangeEffectiveAppearance()
        super.needsDisplay = true
    }

    /// The ground is the same everywhere: a place on it concerns only what is painted there.
    override open func setNeedsDisplay(_ invalidRect: NSRect) {
        guard !parts.isEmpty, !isStale, !invalidRect.contains(bounds) else {
            isStale = true
            return super.setNeedsDisplay(invalidRect)
        }
        for part in parts where !part.isHidden && part.frame.intersects(invalidRect) {
            part.setNeedsDisplay(invalidRect.offsetBy(dx: -part.frame.minX, dy: -part.frame.minY).intersection(part.bounds))
        }
    }

    fileprivate func draw(_ part: KeelGroundPart, _ dirtyRect: CGRect) {
        unvisitedParts = []
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: part.bounds)
        context.translateBy(x: -part.frame.minX, y: -part.frame.minY)
        // Letters keep the look they have on a ground. What lies on a veil, such as the card of a sheet, has the veil below it once.
        if ground.cgColor.alpha == 1 { drawGround() }
        paint(dirtyRect.intersection(part.bounds).offsetBy(dx: part.frame.minX, dy: part.frame.minY))
    }
}

/// A piece of a ground that shows more than its colour. It lies below everything else on it and takes no clicks.
final class KeelGroundPart: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { (superview as? KeelGroundView)?.draw(self, dirtyRect) }
}
