import AppKit
import QuartzCore

// MARK: - Segmented Control (`seg`)

/// Single segment item inside `KeelSegmentedControl`.
public struct KeelSegmentItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let symbolName: String?
    public let accessibilityLabel: String?
    public let toolTip: String?
    public let isEnabled: Bool
    public let disabledReason: String?

    public init(
        id: String,
        title: String = "",
        symbolName: String? = nil,
        accessibilityLabel: String? = nil,
        toolTip: String? = nil,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
        self.accessibilityLabel = accessibilityLabel
        self.toolTip = toolTip
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

/// Value-selection segmented control (`GLASS-KIT.md` §4.3 `seg`, `GLASS-KIT-SPEC.md`, `A142`).
///
/// On the content layer (`.content`), the row is one capsule of glass (`glassBar`) and the chosen piece is a capsule of tinted
/// glass (`selectedBody`) with 2 points of air around it; while held or dragged the thumb becomes a clear glass lens (`lens`)
/// that follows the pointer and settles on the nearest segment on release (or goes home when released more than 32 pt above or
/// below). Inside a toolbar (`.toolbarGlass`), draws a glass capsule with dividers and a monochrome selected pill.
public final class KeelSegmentedControl: NSView, KeelThemeable {
    public enum VisualStyle: Sendable, Hashable {
        case content
        case toolbarGlass
    }

    public var segments: [KeelSegmentItem] {
        didSet {
            guard segments != oldValue else { return }
            let structureChanged = segments.map(\.id) != oldValue.map(\.id) || segments.map(\.title) != oldValue.map(\.title)
            if structureChanged {
                invalidateIntrinsicContentSize()
                needsLayout = true
                if grip != nil { cancelGrip() }
            }
            if grip == nil {
                syncLensAfterStateChange(glide: false)
            }
            redrawContent()
        }
    }

    public var selectedId: String? {
        didSet {
            guard selectedId != oldValue else { return }
            if grip == nil {
                syncLensAfterStateChange(glide: true)
            }
            redrawContent()
        }
    }

    public var visualStyle: VisualStyle {
        didSet {
            guard visualStyle != oldValue else { return }
            invalidateIntrinsicContentSize()
            syncStyleHierarchy()
            needsLayout = true
            syncLensAfterStateChange(glide: false)
            redrawContent()
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncLensAfterStateChange(glide: false)
            redrawContent()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelGrip() }
            syncGlassBodies()
            syncThumbAppearance()
            redrawContent()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBodies()
            lens.theme = theme
            syncThumbAppearance()
            redrawContent()
        }
    }

    public var onSelect: ((String) -> Void)?

    /// Every segment is as wide as its own title needs. Off where the design stretches them to equal widths.
    public let fitsTitles: Bool

    /// The size of the titles where it is not that of the control: 12 in the choices of the order window.
    public var titleSize: CGFloat? {
        didSet {
            guard titleSize != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            redrawContent()
        }
    }

    private struct Grip {
        let pressedIndex: Int
        let startX: CGFloat
        let offset: CGFloat
        var moved: Bool
        var isFar: Bool
        var liveCenterX: CGFloat
    }

    let glassBar: KeelGlassBody
    let selectedBody: KeelGlassBody
    let lens: KeelGlassLens
    private let trackView = KeelPaintView()
    private let wordsView = KeelPaintView()
    private let thumbHost = KeelPaintView()
    private let thumbLayer = CALayer()
    private let overView = KeelPaintView()
    private let brightView = KeelPaintView()
    private let openingLayer = CALayer()
    private let focusView = KeelPaintView()

    private static let focusPad: CGFloat = 6

    private var hoveredIndex: Int?
    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { redrawContent() } }
    }
    private var grip: Grip?
    private(set) var isHeld = false
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var trackingAreaRef: NSTrackingArea?

    public init(
        segments: [KeelSegmentItem],
        selectedId: String? = nil,
        visualStyle: VisualStyle = .content,
        size: KeelControlSize = .medium,
        fitsTitles: Bool = true,
        accessibilityLabel: String? = nil,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onSelect: ((String) -> Void)? = nil
    ) {
        self.segments = segments
        self.selectedId = selectedId ?? segments.first?.id
        self.visualStyle = visualStyle
        self.controlSize = size
        self.fitsTitles = fitsTitles
        self.isEnabled = isEnabled
        self.theme = theme
        self.onSelect = onSelect
        self.glassBar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.selectedBody = KeelGlassBody(cornerRadius: nil, tint: theme.tint, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }

        selectedBody.tintsPlainFill = false
        syncGlassBodies()

        thumbHost.wantsLayer = true
        thumbHost.layer?.addSublayer(thumbLayer)

        brightView.wantsLayer = true
        openingLayer.backgroundColor = NSColor.black.cgColor
        brightView.layer?.mask = openingLayer

        overView.wantsLayer = true
        wordsView.wantsLayer = true
        trackView.wantsLayer = true
        focusView.wantsLayer = true

        trackView.onDraw = { [weak self] _ in self?.drawTrack() }
        wordsView.onDraw = { [weak self] _ in self?.drawWords(bright: false, aboveLens: false) }
        thumbHost.onDraw = { [weak self] _ in self?.drawPlainThumbIfOffscreen() }
        overView.onDraw = { [weak self] _ in self?.drawWords(bright: false, aboveLens: true) }
        brightView.onDraw = { [weak self] _ in self?.drawWords(bright: true, aboveLens: false) }
        focusView.onDraw = { [weak self] _ in self?.drawFocusRing() }

        for view in [glassBar, trackView, wordsView, thumbHost, selectedBody, lens, overView, brightView, focusView] as [NSView] {
            addSubview(view)
        }
        lens.onSettleFrame = { [weak self] box in
            guard let self, self.visualStyle == .content else { return }
            if self.selectedBody.frame != box { self.selectedBody.frame = box }
        }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.cancelGrip()
            if clearHover {
                self.hoveredIndex = nil
                self.hasPlacedLens = false
            }
        }
        syncStyleHierarchy()
        syncThumbAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func becomeFirstResponder() -> Bool {
        focusView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        focusView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncThumbAppearance()
        needsLayout = true
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncThumbAppearance()
        redrawContent()
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        syncOffscreenLayerMasks()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !segments.isEmpty {
            placeLensImmediately()
            hasPlacedLens = true
        }
    }

    private static func plainBarFill(for theme: KeelTheme) -> NSColor {
        theme.dynamicColor(
            dark: KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
            light: KeelTheme.srgb(0x00, 0x00, 0x00, alpha: 0.06)
        )
    }

    private func syncGlassBodies() {
        glassBar.theme = theme
        glassBar.isUsable = isEnabled
        glassBar.tint = isEnabled ? theme.glassBar : nil
        glassBar.plainFill = isEnabled ? Self.plainBarFill(for: theme) : theme.controlSubtleFill.faded(by: 0.6)

        selectedBody.theme = theme
        selectedBody.isUsable = isEnabled
        selectedBody.isFlat = theme.isWindowInactive
        if !isEnabled {
            selectedBody.tint = nil
            selectedBody.plainFill = theme.tint.faded(by: 0.4)
        } else if theme.isWindowInactive {
            selectedBody.tint = nil
            selectedBody.plainFill = theme.selectedRowUnfocused
        } else {
            selectedBody.tint = theme.tint
            selectedBody.plainFill = theme.tint
        }
    }

    private var resolvedHeight: CGFloat {
        visualStyle == .toolbarGlass ? KeelMetrics.toolbarGroupHeight : controlSize.height
    }

    override public var intrinsicContentSize: NSSize {
        let h = resolvedHeight
        guard !segments.isEmpty else { return NSSize(width: h * 2, height: h) }
        return NSSize(width: ceil(neededWidths().reduce(0, +)) + inset * 2, height: h)
    }

    private var inset: CGFloat {
        switch visualStyle {
        case .content: 2
        case .toolbarGlass: 4
        }
    }

    private var faceRect: CGRect {
        visualStyle == .toolbarGlass ? bounds : controlSize.face(in: bounds)
    }

    private var faceRadius: CGFloat {
        faceRect.height * 0.5
    }

    private var titleFont: NSFont { KeelTypography.systemFont(ofSize: titleSize ?? controlSize.fontSize) }

    private func neededWidths() -> [CGFloat] {
        let (padding, least): (CGFloat, CGFloat) = switch controlSize {
        case .mini: (7, 22)
        case .small: (9, 26)
        case .medium, .largeCapsule, .extraLargeCapsule: (12, 32)
        }
        let widths = segments.map { segment -> CGFloat in
            let content = segment.title.isEmpty ? 14 : KeelTypography.measureSingleLine(segment.title, font: titleFont).width
            return max(least, content + padding * 2)
        }
        return fitsTitles ? widths : Array(repeating: widths.max() ?? 0, count: widths.count)
    }

    /// Left edge and width of each segment, from left to right. Room that is left over is shared equally.
    private func segmentSpans(from minX: CGFloat, width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        let needed = neededWidths()
        let sum = needed.reduce(0, +)
        let extra = width - sum
        var x = minX
        return needed.map { own in
            let share = extra >= 0 ? own + extra / CGFloat(needed.count) : own * width / max(1, sum)
            defer { x += share }
            return (x, share)
        }
    }

    func cellRects() -> [CGRect] {
        let rect = faceRect
        guard !rect.isNull, rect.width > inset * 2, rect.height > inset * 2, !segments.isEmpty else { return [] }
        let inner = rect.insetBy(dx: inset, dy: inset)
        guard !inner.isNull, inner.width > 0, inner.height > 0 else { return [] }
        return segmentSpans(from: inner.minX, width: inner.width).map {
            CGRect(x: $0.x, y: inner.minY, width: $0.width, height: inner.height)
        }
    }

    private var selectedIndex: Int? {
        guard let selectedId else { return nil }
        return segments.firstIndex(where: { $0.id == selectedId })
    }

    private func syncStyleHierarchy() {
        switch visualStyle {
        case .content:
            if glassBar.superview !== self {
                addSubview(glassBar, positioned: .below, relativeTo: trackView)
            }
            if selectedBody.superview !== self {
                addSubview(selectedBody, positioned: .below, relativeTo: lens)
            }
            glassBar.isHidden = false
            selectedBody.isHidden = false
            trackView.isHidden = true
            thumbHost.isHidden = true
            brightView.isHidden = false
            wordsView.isHidden = false
            overView.isHidden = false
            lens.companions = [selectedBody.layer, openingLayer].compactMap(\.self)
            applyHoldOpacity(held: isHeld, animated: false)
        case .toolbarGlass:
            glassBar.isHidden = true
            glassBar.removeFromSuperview()
            selectedBody.isHidden = true
            selectedBody.removeFromSuperview()
            trackView.isHidden = false
            thumbHost.isHidden = false
            brightView.isHidden = true
            wordsView.isHidden = false
            overView.isHidden = true
            lens.companions = []
            applyHoldOpacity(held: isHeld, animated: false)
        }
        syncGlassBodies()
        syncThumbAppearance()
    }

    private func syncLensCompanions() {
        let desired: [CALayer] = visualStyle == .content ? [selectedBody.layer, openingLayer].compactMap(\.self) : []
        if lens.companions.count != desired.count || zip(lens.companions, desired).contains(where: { $0 !== $1 }) {
            lens.companions = desired
        }
    }

    private func layoutParts() {
        syncLensCompanions()
        let rect = faceRect
        let validFace = !rect.isNull && rect.width > 0 && rect.height > 0
        let barFrame = validFace ? rect : .zero
        if glassBar.frame != barFrame { glassBar.frame = barFrame }
        for view in [trackView, wordsView, thumbHost, overView, brightView] {
            if view.frame != bounds { view.frame = bounds }
        }
        let focusFrame = validFace ? rect.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if focusView.frame != focusFrame { focusView.frame = focusFrame }

        let cells = cellRects()
        guard let selIdx = selectedIndex, cells.indices.contains(selIdx) else {
            lens.isHidden = true
            selectedBody.isHidden = true
            thumbLayer.isHidden = true
            return
        }
        lens.isHidden = false
        selectedBody.isHidden = (visualStyle != .content)
        thumbLayer.isHidden = (visualStyle != .toolbarGlass)
        let target = cells[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let placeChanged = abs(lens.place.middle - place.middle) > 0.5 || abs(lens.place.width - place.width) > 0.5
        if grip == nil, (!hasPlacedLens || rowChanged || placeChanged) {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            syncThumbGeometry()
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func placeLensImmediately() {
        let cells = cellRects()
        guard let selIdx = selectedIndex, cells.indices.contains(selIdx) else {
            lens.isHidden = true
            selectedBody.isHidden = true
            thumbLayer.isHidden = true
            return
        }
        lens.isHidden = false
        selectedBody.isHidden = (visualStyle != .content)
        thumbLayer.isHidden = (visualStyle != .toolbarGlass)
        let target = cells[selIdx]
        lastRowMetrics = (target.minY, target.height)
        lens.put(KeelDropWay.Place(middle: target.midX, width: target.width), y: target.minY, height: target.height)
        syncThumbGeometry()
    }

    private func syncLensAfterStateChange(glide shouldGlide: Bool) {
        let cells = cellRects()
        guard let selIdx = selectedIndex, cells.indices.contains(selIdx) else {
            lens.isHidden = true
            selectedBody.isHidden = true
            thumbLayer.isHidden = true
            return
        }
        lens.isHidden = false
        selectedBody.isHidden = (visualStyle != .content)
        thumbLayer.isHidden = (visualStyle != .toolbarGlass)
        let target = cells[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        if shouldGlide, !rowChanged, hasPlacedLens || isUserSelecting, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
            lens.glide(to: place, low: cells[0].minX, high: cells.last!.maxX)
            hasPlacedLens = true
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
        syncThumbGeometry()
    }

    private func syncThumbGeometry() {
        let innerRadius = max(2, faceRadius - inset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.cornerRadius = innerRadius
        openingLayer.cornerRadius = innerRadius
        CATransaction.commit()
    }

    private func syncThumbAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let base = visualStyle == .toolbarGlass ? theme.glassSelectedPill : theme.tint
            let color = isEnabled ? base : base.faded(by: 0.4)
            thumbLayer.backgroundColor = color.cgColor
            CATransaction.commit()
        }
        syncThumbGeometry()
    }

    private func syncOffscreenLayerMasks() {
        let plainDraw = OffscreenRenderer.isRenderingOffscreen || window == nil
        if visualStyle == .content {
            brightView.layer?.mask = plainDraw ? nil : openingLayer
            thumbLayer.isHidden = true
        } else if visualStyle == .toolbarGlass {
            thumbLayer.isHidden = plainDraw || selectedIndex == nil
        }
    }

    private func redrawContent() {
        trackView.needsDisplay = true
        wordsView.needsDisplay = true
        thumbHost.needsDisplay = true
        overView.needsDisplay = true
        brightView.needsDisplay = true
        focusView.needsDisplay = true
    }

    private var isUserSelecting = false

    @discardableResult
    public func selectSegment(id: String) -> Bool {
        guard isEnabled,
              let item = segments.first(where: { $0.id == id }),
              item.isEnabled else {
            return false
        }
        isUserSelecting = true
        selectedId = id
        isUserSelecting = false
        onSelect?(id)
        return true
    }

    private var swell: (width: CGFloat, height: CGFloat) {
        lens.isPlain || theme.reduceMotion ? (0, 1) : (6, 1.3)
    }

    private func applyHoldOpacity(held: Bool, animated: Bool) {
        isHeld = held
        guard visualStyle == .content else {
            lens.alphaValue = 0
            thumbLayer.opacity = 1
            return
        }
        let showGlass = held && !lens.isPlain
        let duration: CFTimeInterval = (!animated || theme.reduceMotion || window == nil) ? 0 : (held ? 0.12 : 0.28)
        let timing = CAMediaTimingFunction(name: held ? .easeOut : .easeInEaseOut)

        func set(_ layer: CALayer?, key: String, to value: CGFloat) {
            guard let layer else { return }
            if duration > 0 {
                let anim = CABasicAnimation(keyPath: key)
                anim.fromValue = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
                anim.duration = duration
                anim.timingFunction = timing
                layer.setValue(value, forKeyPath: key)
                layer.add(anim, forKey: key)
            } else {
                layer.removeAnimation(forKey: key)
                layer.setValue(value, forKeyPath: key)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(lens.layer, key: "opacity", to: showGlass ? 1 : 0)
        set(selectedBody.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(brightView.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(wordsView.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(overView.layer, key: "opacity", to: showGlass ? 1 : 0)
        CATransaction.commit()
        lens.alphaValue = showGlass ? 1 : 0
        selectedBody.alphaValue = showGlass ? 0 : 1
        brightView.alphaValue = showGlass ? 0 : 1
        wordsView.alphaValue = showGlass ? 0 : 1
        overView.alphaValue = showGlass ? 1 : 0
        redrawContent()
    }

    @discardableResult
    private func cancelGrip() -> Bool {
        guard grip != nil || isHeld || pressedIndex != nil else { return false }
        grip = nil
        pressedIndex = nil
        KeelPointer.cancelDrag = nil
        applyHoldOpacity(held: false, animated: false)
        placeLensImmediately()
        return true
    }

    private func interpolatedPlace(at centerX: CGFloat, cells: [CGRect]) -> KeelDropWay.Place {
        let clamped = min(max(centerX, cells[0].midX), cells.last!.midX)
        let k = cells.lastIndex { $0.midX <= clamped } ?? 0
        let next = min(k + 1, cells.count - 1)
        let share = next == k ? 0 : (clamped - cells[k].midX) / max(1, cells[next].midX - cells[k].midX)
        let w = cells[k].width + (cells[next].width - cells[k].width) * share
        return KeelDropWay.Place(middle: clamped, width: w + swell.width, height: swell.height)
    }

    private func nearestEnabledSegment(to centerX: CGFloat, cells: [CGRect]) -> Int? {
        let clamped = min(max(centerX, cells[0].midX), cells.last!.midX)
        return segments.indices
            .filter { $0 < cells.count && segments[$0].isEnabled }
            .min { abs(cells[$0].midX - clamped) < abs(cells[$1].midX - clamped) }
    }

    private func isFarVertically(_ point: CGPoint) -> Bool {
        point.y < bounds.minY - 32 || point.y > bounds.maxY + 32
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = indexAtPoint(pt)
        if idx != hoveredIndex {
            hoveredIndex = idx
            if let idx, idx < segments.count {
                let seg = segments[idx]
                toolTip = (!seg.isEnabled ? seg.disabledReason : nil) ?? seg.toolTip ?? seg.accessibilityLabel
            } else {
                toolTip = nil
            }
            redrawContent()
        }
    }

    override public func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        redrawContent()
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let cells = cellRects()
        guard !cells.isEmpty else { return }
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = indexAtPoint(pt), idx < segments.count, segments[idx].isEnabled else { return }
        pressedIndex = idx
        let onCurrent = (idx == selectedIndex)
        let offset = onCurrent ? cells[idx].midX - pt.x : 0
        grip = Grip(pressedIndex: idx, startX: pt.x, offset: offset, moved: false, isFar: false, liveCenterX: cells[idx].midX)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelGrip() ?? false }
        applyHoldOpacity(held: true, animated: true)

        if !lens.isPlain {
            let target = KeelDropWay.Place(middle: cells[idx].midX, width: cells[idx].width + swell.width, height: swell.height)
            if onCurrent {
                lens.hold(at: target)
            } else {
                lens.glide(to: target, low: cells[0].minX, high: cells.last!.maxX)
            }
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isEnabled, var g = grip else { return }
        let cells = cellRects()
        guard !cells.isEmpty else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let far = isFarVertically(pt)
        if !g.moved, abs(pt.x - g.startX) >= 3 || far {
            g.moved = true
        }
        guard g.moved else { return }
        g.isFar = far
        if far {
            if let selIdx = selectedIndex, cells.indices.contains(selIdx) {
                g.liveCenterX = cells[selIdx].midX
                lens.hold(at: KeelDropWay.Place(middle: cells[selIdx].midX, width: cells[selIdx].width, height: 1))
            }
        } else {
            let targetX = pt.x + g.offset
            g.liveCenterX = targetX
            lens.hold(at: interpolatedPlace(at: targetX, cells: cells))
        }
        grip = g
        redrawContent()
    }

    override public func mouseUp(with event: NSEvent) {
        guard let g = grip else {
            pressedIndex = nil
            return
        }
        grip = nil
        pressedIndex = nil
        KeelPointer.cancelDrag = nil
        let cells = cellRects()
        guard !cells.isEmpty else {
            applyHoldOpacity(held: false, animated: true)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let far = isFarVertically(pt)

        let chosenIndex: Int?
        if far {
            chosenIndex = selectedIndex
        } else if g.moved {
            chosenIndex = nearestEnabledSegment(to: pt.x + g.offset, cells: cells) ?? selectedIndex
        } else {
            if let hit = indexAtPoint(pt), hit < segments.count, segments[hit].isEnabled {
                chosenIndex = hit
            } else if abs(pt.x - g.startX) < 3, g.pressedIndex < segments.count, segments[g.pressedIndex].isEnabled {
                chosenIndex = g.pressedIndex
            } else {
                chosenIndex = selectedIndex
            }
        }

        let targetIdx = chosenIndex ?? selectedIndex
        let oldId = selectedId
        if !far, let targetIdx, segments.indices.contains(targetIdx), segments[targetIdx].isEnabled {
            let newId = segments[targetIdx].id
            let target = cells[targetIdx]
            let restPlace = KeelDropWay.Place(middle: target.midX, width: target.width)
            grip = g // suppress duplicate glide inside selectedId.didSet
            selectedId = newId
            grip = nil
            lens.glide(to: restPlace, low: cells[0].minX, high: cells.last!.maxX)
            hasPlacedLens = true
            applyHoldOpacity(held: false, animated: true)
            if newId != oldId || !g.moved {
                onSelect?(newId)
            }
        } else {
            if let selIdx = selectedIndex, cells.indices.contains(selIdx) {
                let target = cells[selIdx]
                lens.glide(to: KeelDropWay.Place(middle: target.midX, width: target.width), low: cells[0].minX, high: cells.last!.maxX)
            }
            applyHoldOpacity(held: false, animated: true)
        }
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, !segments.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let dir: Int
        switch event.keyCode {
        case 123: dir = -1
        case 124: dir = 1
        default:
            super.keyDown(with: event)
            return
        }
        let cur = segments.firstIndex(where: { $0.id == selectedId }) ?? 0
        for step in 1...segments.count {
            let candidate = (cur + dir * step + segments.count * 2) % segments.count
            if segments[candidate].isEnabled {
                _ = selectSegment(id: segments[candidate].id)
                return
            }
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        let spans = segmentSpans(from: inset, width: max(0, bounds.width - inset * 2))
        return segments.enumerated().map { index, segment in
            KeelChoiceElement.make(
                label: segment.accessibilityLabel ?? (segment.title.isEmpty ? segment.toolTip ?? "" : segment.title),
                help: (segment.isEnabled ? nil : segment.disabledReason) ?? segment.toolTip,
                rect: CGRect(x: spans[index].x, y: 0, width: spans[index].width, height: bounds.height),
                in: self,
                isSelected: segment.id == selectedId,
                isEnabled: isEnabled && segment.isEnabled
            ) { [weak self] in
                _ = self?.selectSegment(id: segment.id)
            }
        }
    }

    func indexAtPoint(_ point: CGPoint) -> Int? {
        guard bounds.contains(point), !segments.isEmpty else { return nil }
        guard bounds.width > 0 else { return nil }
        let raw = segmentSpans(from: inset, width: max(0, bounds.width - inset * 2)).lastIndex { point.x >= $0.x } ?? 0
        return raw
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Drawing lives in subviews so the glass bar, thumb, and lens layer cleanly without hiding words.
    }

    private func drawTrack() {
        let rect = faceRect
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = faceRadius
        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) {
            KeelDrawing.fillRoundedRect(
                rect, radius: radius,
                color: visualStyle == .toolbarGlass ? theme.glassFill(for: .capsule, isOffscreen: false) : theme.controlFill
            )
            if visualStyle == .toolbarGlass {
                let cells = cellRects()
                for idx in 1..<cells.count {
                    theme.glassDivider.setFill()
                    CGRect(x: cells[idx].minX, y: cells[idx].midY - 7, width: 1, height: 14).fill(using: .sourceOver)
                }
            }
            if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge) }
        }
    }

    private func drawPlainThumbIfOffscreen() {
        guard OffscreenRenderer.isRenderingOffscreen || window == nil,
              visualStyle == .toolbarGlass,
              let selIdx = selectedIndex else { return }
        let cells = cellRects()
        guard cells.indices.contains(selIdx) else { return }
        let segRect = cells[selIdx]
        let innerRadius = max(2, faceRadius - inset)
        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) {
            KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: theme.glassSelectedPill)
        }
    }

    private func drawWords(bright: Bool, aboveLens: Bool) {
        let cells = cellRects()
        guard !cells.isEmpty else { return }
        let innerRadius = max(2, faceRadius - inset)

        if bright, OffscreenRenderer.isRenderingOffscreen || window == nil {
            guard let selIdx = selectedIndex, cells.indices.contains(selIdx) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: cells[selIdx], xRadius: innerRadius, yRadius: innerRadius).addClip()
            drawSegmentContents(cells: cells, innerRadius: innerRadius, bright: true, aboveLens: aboveLens)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        drawSegmentContents(cells: cells, innerRadius: innerRadius, bright: bright, aboveLens: aboveLens)
    }

    private func drawSegmentContents(cells: [CGRect], innerRadius: CGFloat, bright: Bool, aboveLens: Bool) {
        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) {
            for (logicalIdx, seg) in segments.enumerated() where logicalIdx < cells.count {
                let segRect = cells[logicalIdx]
                let isSelected = (seg.id == selectedId)

                if !bright, isEnabled, seg.isEnabled, grip == nil || lens.isPlain {
                    if pressedIndex == logicalIdx, lens.isPlain {
                        KeelDrawing.fillRoundedRect(
                            segRect, radius: innerRadius,
                            color: visualStyle == .content ? theme.glassPress : theme.pressOverlay
                        )
                    } else if hoveredIndex == logicalIdx, !isSelected, !isHeld {
                        KeelDrawing.fillRoundedRect(
                            segRect, radius: innerRadius,
                            color: visualStyle == .content ? theme.glassHover : theme.hoverOverlay
                        )
                    }
                }

                let font = visualStyle == .toolbarGlass && isSelected
                    ? KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .semibold) : titleFont
                let ink: NSColor = bright ? theme.onTint : theme.glassInk
                // In a control that is dimmed as a whole a part is not dimmed once more.
                let fg = ink.faded(by: seg.isEnabled || !isEnabled ? 1 : 0.4)

                if let symbol = seg.symbolName, seg.title.isEmpty {
                    let dx = min(4, max(0, segRect.width * 0.5 - 1))
                    let dy = min(4, max(0, segRect.height * 0.5 - 1))
                    let box = segRect.insetBy(dx: dx, dy: dy)
                    if !box.isNull, box.width > 0, box.height > 0 {
                        KeelDrawing.drawSymbol(
                            named: symbol,
                            in: box,
                            pointSize: controlSize.fontSize,
                            color: fg
                        )
                    }
                } else {
                    let dx = min(2, max(0, segRect.width * 0.5 - 0.5))
                    let box = segRect.insetBy(dx: dx, dy: 0)
                    if !box.isNull, box.width > 0 {
                        KeelTypography.drawSingleLine(seg.title, in: box, font: font, color: fg, alignment: .center)
                    }
                }
            }
        }
    }

    private func drawFocusRing() {
        guard window?.firstResponder === self && isEnabled else { return }
        let rect = focusView.bounds
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }
}

// MARK: - Tabs With Counts (`tabs` / `pf-tabs`)

/// Single peer-view tab item with optional tabular badge count (`Positions 8`, `Orders 4`, `GLASS-KIT.md` §4.3, `portfolio.css`).
public struct KeelTabItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let countText: String?
    public let accessibilityLabel: String?
    public let isEnabled: Bool

    public init(
        id: String,
        title: String,
        countText: String? = nil,
        accessibilityLabel: String? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.title = title
        self.countText = countText
        self.accessibilityLabel = accessibilityLabel
        self.isEnabled = isEnabled
    }
}

/// Capsule peer-view tab switcher with tabular counts and optional drag-reorder support (`A13` item 2 & 4, `GLASS-KIT.md` R10).
///
/// Built from a glass bar (`KeelGlassBody`), a gliding clear glass lens (`KeelGlassLens`) under the chosen tab, and a paint view
/// above both for words, counts, hover/press fills, and focus ring. On glass (`theme.isOnGlass`), in snapshots, or with Reduce
/// Transparency / Increase Contrast, both bar and lens fall back to plain fills that still glide.
public final class KeelTabBar: NSView, KeelThemeable {
    public enum Style: Sendable, Hashable {
        case content
        case toolbarGlass
    }

    public var tabs: [KeelTabItem] {
        didSet {
            guard tabs != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncLens(glide: false)
            wordsView.needsDisplay = true
        }
    }

    public var selectedTabId: String? {
        didSet {
            guard selectedTabId != oldValue else { return }
            syncLens(glide: true, fromUserAction: isUserSelecting)
            wordsView.needsDisplay = true
        }
    }

    public var style: Style {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncLens(glide: false)
            wordsView.needsDisplay = true
        }
    }

    public var equalWidths: Bool {
        didSet {
            guard equalWidths != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncLens(glide: false)
            wordsView.needsDisplay = true
        }
    }

    /// A tab without a number keeps the 6 points before it, so that the bar does not get shorter while there is nothing to count.
    public var keepsRoomForCounts = false {
        didSet {
            guard keepsRoomForCounts != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncLens(glide: false)
            wordsView.needsDisplay = true
        }
    }

    public var reorderController: KeelReorderController? {
        didSet { wireReorderController() }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            reorderController?.theme = theme
            bar.theme = theme
            bar.tint = theme.glassBar
            bar.plainFill = Self.plainBarFill(for: theme)
            lens.theme = theme
            wordsView.needsDisplay = true
        }
    }

    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = KeelPaintView()
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)

    private var hoveredIndex: Int? {
        didSet { if hoveredIndex != oldValue { wordsView.needsDisplay = true } }
    }
    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { wordsView.needsDisplay = true } }
    }
    private var trackingAreaRef: NSTrackingArea?

    public var onSelectTab: ((String) -> Void)?
    public var onReorderTabs: ((_ fromIndex: Int, _ toIndex: Int) -> Void)?

    public init(
        tabs: [KeelTabItem],
        selectedTabId: String? = nil,
        style: Style = .content,
        equalWidths: Bool = true,
        accessibilityLabel: String? = nil,
        theme: KeelTheme = .default,
        onSelectTab: ((String) -> Void)? = nil
    ) {
        self.tabs = tabs
        self.selectedTabId = selectedTabId ?? tabs.first?.id
        self.style = style
        self.equalWidths = equalWidths
        self.theme = theme
        self.onSelectTab = onSelectTab
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
        bar.plainFill = Self.plainBarFill(for: theme)
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            _ = self.reorderController?.cancelActiveDrag()
            self.pressedIndex = nil
            if clearHover {
                self.hoveredIndex = nil
                self.hasPlacedLens = false
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { !isBeingClicked }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func becomeFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !tabs.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private static func plainBarFill(for theme: KeelTheme) -> NSColor {
        theme.dynamicColor(
            dark: KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
            light: KeelTheme.srgb(0x00, 0x00, 0x00, alpha: 0.06)
        )
    }

    private func layoutParts() {
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let targetBounds = valid ? bounds : .zero
        if bar.frame != targetBounds { bar.frame = targetBounds }
        if wordsView.frame != targetBounds { wordsView.frame = targetBounds }
        let frames = tabFrames()
        guard let selIdx = tabs.firstIndex(where: { $0.id == selectedTabId }), frames.indices.contains(selIdx) else {
            lens.isHidden = true
            return
        }
        let activeDrag = reorderController?.activeDragState
        lens.isHidden = (activeDrag != nil)
        let target = frames[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let placeChanged = abs(lens.place.middle - place.middle) > 0.5 || abs(lens.place.width - place.width) > 0.5
        if !hasPlacedLens || rowChanged || placeChanged {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func syncLens(glide shouldGlide: Bool, fromUserAction: Bool = false) {
        let frames = tabFrames()
        guard bounds.width > 0, bounds.height > 0,
              let selIdx = tabs.firstIndex(where: { $0.id == selectedTabId }),
              frames.indices.contains(selIdx) else {
            lens.isHidden = true
            return
        }
        let activeDrag = reorderController?.activeDragState
        lens.isHidden = (activeDrag != nil)
        let target = frames[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let canGlide = shouldGlide && !rowChanged && (hasPlacedLens || fromUserAction)
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen && activeDrag == nil
        if canGlide {
            lens.glide(to: place, low: frames[0].minX, high: frames.last!.maxX)
            hasPlacedLens = true
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private var barHeight: CGFloat {
        style == .toolbarGlass ? KeelMetrics.toolbarGroupHeight : 28
    }

    override public var intrinsicContentSize: NSSize {
        let h = barHeight
        let widths = naturalTabWidths()
        let total = widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1)) + inset * 2
        return NSSize(width: max(60, ceil(total)), height: h)
    }

    private var inset: CGFloat { style == .toolbarGlass ? 4 : 3 }
    private var gap: CGFloat { style == .toolbarGlass ? 5 : 3 }

    private static var titleFont: NSFont { KeelTypography.systemFont(ofSize: 13) }

    private func naturalTabWidths() -> [CGFloat] {
        guard !tabs.isEmpty else { return [] }
        let countFont = KeelTypography.systemFont(ofSize: 11, weight: .regular)
        let raw = tabs.map { item -> CGFloat in
            var w = KeelTypography.measureSingleLine(item.title, font: Self.titleFont).width + 20
            if let count = item.countText, !count.isEmpty {
                w += 6 + KeelTypography.measureSingleLine(count, font: countFont).width
            } else if keepsRoomForCounts {
                w += 6
            }
            return ceil(w)
        }
        if equalWidths, let maxW = raw.max() {
            return Array(repeating: maxW, count: tabs.count)
        }
        return raw
    }

    public func tabFrames() -> [CGRect] {
        guard !tabs.isEmpty, !bounds.isNull, bounds.width > inset * 2, bounds.height > inset * 2 else { return [] }
        let inner = bounds.insetBy(dx: inset, dy: inset)
        guard !inner.isNull, inner.width > 0, inner.height > 0 else { return [] }
        let natural = naturalTabWidths()
        let room = inner.width - gap * CGFloat(tabs.count - 1)
        let scale = room / max(1, natural.reduce(0, +))
        var x = inner.minX
        var rects: [CGRect] = []
        for w in natural {
            rects.append(CGRect(x: x, y: inner.minY, width: max(0, w * scale), height: inner.height))
            x += max(0, w * scale) + gap
        }
        return rects
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoveredIndex = tabFrames().firstIndex { $0.contains(point) }
    }

    override public func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    private var isUserSelecting = false

    @discardableResult
    public func selectTab(id: String) -> Bool {
        guard let item = tabs.first(where: { $0.id == id }), item.isEnabled else { return false }
        isUserSelecting = true
        selectedTabId = id
        isUserSelecting = false
        onSelectTab?(id)
        return true
    }

    override public func accessibilityChildren() -> [Any]? {
        zip(tabs, tabFrames()).map { tab, frame in
            KeelChoiceElement.make(
                label: tab.accessibilityLabel ?? [tab.title, tab.countText ?? ""].filter { !$0.isEmpty }.joined(separator: " "),
                rect: frame,
                in: self,
                isSelected: tab.id == selectedTabId,
                isEnabled: tab.isEnabled
            ) { [weak self] in
                _ = self?.selectTab(id: tab.id)
            }
        }
    }

    private func wireReorderController() {
        reorderController?.axis = .horizontal
        reorderController?.theme = theme
        reorderController?.onStateChanged = { [weak self] _ in
            self?.syncLens(glide: false)
            self?.wordsView.needsDisplay = true
        }
        reorderController?.onCommitMove = { [weak self] from, to in
            self?.onReorderTabs?(from, to)
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let frames = tabFrames()
        guard let idx = frames.firstIndex(where: { $0.contains(pt) }) else { return }
        pressedIndex = idx
        if let reorderController {
            reorderController.beginPress(sourceIndex: idx, anchorPoint: pt, itemFrames: frames)
        } else {
            _ = selectTab(id: tabs[idx].id)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        guard let reorderController, reorderController.hasPendingOrActivePress else { return }
        let pt = convert(event.locationInWindow, from: nil)
        reorderController.updateDrag(currentPoint: pt)
    }

    override public func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pressedIndex = nil
        if let reorderController, reorderController.hasPendingOrActivePress {
            let pressedIdx = reorderController.pressedSourceIndex
            let result = reorderController.endPress(at: pt)
            if !result.didActivateDrag, let pressedIdx, pressedIdx < tabs.count {
                _ = selectTab(id: tabs[pressedIdx].id)
            }
            return
        }
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let reorderController, reorderController.cancelActiveDrag() {
            return
        }
        guard !tabs.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let cur = tabs.firstIndex(where: { $0.id == selectedTabId }) ?? 0
        if event.modifierFlags.contains(.option), let reorderController {
            if event.keyCode == 123 {
                _ = reorderController.moveByKeyboard(from: cur, delta: -1, itemCount: tabs.count)
                return
            } else if event.keyCode == 124 {
                _ = reorderController.moveByKeyboard(from: cur, delta: 1, itemCount: tabs.count)
                return
            }
        }
        switch event.keyCode {
        case 123:
            for step in 1...tabs.count {
                let candidate = (cur - step + tabs.count * 2) % tabs.count
                if tabs[candidate].isEnabled {
                    _ = selectTab(id: tabs[candidate].id)
                    return
                }
            }
        case 124:
            for step in 1...tabs.count {
                let candidate = (cur + step) % tabs.count
                if tabs[candidate].isEnabled {
                    _ = selectTab(id: tabs[candidate].id)
                    return
                }
            }
        default:
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Bar, lens, and words draw in their own layered subviews.
    }

    private func drawWords() {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let frames = tabFrames()
        let activeDrag = reorderController?.activeDragState

        // Draw non-lifted tabs first, lifted tab last so it sits above neighbors
        let indices = Array(tabs.indices).sorted { a, b in
            let aLift = (activeDrag?.sourceIndex == a)
            let bLift = (activeDrag?.sourceIndex == b)
            if aLift == bLift { return a < b }
            return !aLift
        }

        for idx in indices where idx < frames.count {
            let item = tabs[idx]
            let dx = reorderController?.translation(forItemAt: idx) ?? 0
            let tabRect = frames[idx].offsetBy(dx: dx, dy: 0)
            let isSelected = (item.id == selectedTabId)
            let isLifted = (activeDrag?.sourceIndex == idx)
            let pillRadius = tabRect.height * 0.5

            if isLifted {
                KeelDrawing.drawLifted(tabRect, radius: pillRadius, theme: theme)
            } else {
                if isSelected, activeDrag != nil {
                    KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassPlainLens)
                }
                if item.isEnabled, activeDrag == nil {
                    if pressedIndex == idx {
                        KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassPress)
                    } else if hoveredIndex == idx, !isSelected {
                        KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassHover)
                    }
                }
            }

            if isSelected, activeDrag == nil, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = tabRect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, pillRadius - 0.5), color: edge)
                }
            }

            let titleFont = Self.titleFont
            let titleColor = theme.glassInk.faded(by: item.isEnabled ? 1 : 0.4)

            if let count = item.countText, !count.isEmpty {
                let countFont = KeelTypography.systemFont(ofSize: 11, weight: .regular)
                let titleW = KeelTypography.measureSingleLine(item.title, font: titleFont).width
                let countW = KeelTypography.measureSingleLine(count, font: countFont).width
                let totalW = titleW + 6 + countW
                let startX = tabRect.midX - totalW * 0.5
                let titleRect = CGRect(x: startX, y: tabRect.minY, width: titleW + 2, height: tabRect.height)
                let countRect = CGRect(x: startX + titleW + 6, y: tabRect.minY, width: countW + 2, height: tabRect.height)
                KeelTypography.drawSingleLine(item.title, in: titleRect, font: titleFont, color: titleColor, alignment: .left)
                KeelTypography.drawSingleLine(count, in: countRect, font: countFont, color: theme.glassSecondaryInk.faded(by: item.isEnabled ? 1 : 0.4), alignment: .left)
            } else {
                let dx = min(6, max(0, tabRect.width * 0.5 - 0.5))
                var box = tabRect.insetBy(dx: dx, dy: 0)
                if keepsRoomForCounts { box.size.width = max(0, box.size.width - 6) }
                if !box.isNull, box.width > 0 {
                    KeelTypography.drawSingleLine(item.title, in: box, font: titleFont, color: titleColor, alignment: .center)
                }
            }
        }

        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(rect, radius: rect.height * 0.5, color: theme.focusRing)
        }
    }
}

// MARK: - Pop-Up and Pull-Down Buttons (`popup` & `pull`)

/// Option descriptor for `KeelPopUpButton` or `KeelPullDownButton`.
public struct KeelMenuChoiceOption: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let groupHeader: String?
    public let isEnabled: Bool
    public let disabledReason: String?

    public init(
        id: String,
        title: String,
        groupHeader: String? = nil,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.groupHeader = groupHeader
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

/// Mutually exclusive value pop-up button displaying the active option and double chevron as a glass capsule in every style (`A142`).
public final class KeelPopUpButton: NSView, KeelThemeable {
    public enum Style: Sendable, Hashable {
        case bordered
        case plainFormRow
    }

    public var options: [KeelMenuChoiceOption] {
        didSet {
            guard options != oldValue else { return }
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var selectedId: String? {
        didSet {
            guard selectedId != oldValue else { return }
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var style: Style {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            redrawFace()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                isHovered = false
                isPressed = false
            }
            updateGlassBody()
            redrawFace()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateGlassBody()
            redrawFace()
        }
    }

    public var onSelect: ((String) -> Void)?
    public var onOpenCustomMenu: ((_ anchorRect: CGRect) -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    private var typeSelectBuffer = ""
    private var lastTypeSelectTimestamp: TimeInterval = 0
    private let glassBody: KeelGlassBody
    private let focusOverlay = KeelPaintView()

    private static let focusPad: CGFloat = 6

    public init(
        options: [KeelMenuChoiceOption],
        selectedId: String? = nil,
        style: Style = .bordered,
        size: KeelControlSize = .medium,
        accessibilityLabel: String? = nil,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onSelect: ((String) -> Void)? = nil
    ) {
        self.options = options
        self.selectedId = selectedId ?? options.first?.id
        self.style = style
        self.controlSize = size
        self.isEnabled = isEnabled
        self.theme = theme
        self.onSelect = onSelect
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        focusOverlay.wantsLayer = true
        glassBody.onDraw = { [weak self] rect in self?.drawOnGlass(in: rect) }
        focusOverlay.onDraw = { [weak self] rect in self?.drawGlassFocus(in: rect) }
        addSubview(glassBody)
        addSubview(focusOverlay)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let had = self.isPressed || (clearHover && self.isHovered)
            self.isPressed = false
            if clearHover { self.isHovered = false }
            if had { self.redrawFace() }
        }
        updateGlassBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
            focusOverlay.needsDisplay = true
        }
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { focusOverlay.needsDisplay = true }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { focusOverlay.needsDisplay = true }
        return ok
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutGlass()
    }

    override public func layout() {
        super.layout()
        layoutGlass()
    }

    private func layoutGlass() {
        let face = controlSize.face(in: bounds)
        let valid = !face.isNull && face.width > 0 && face.height > 0
        let bodyFrame = valid ? face : .zero
        let focusFrame = valid ? face.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
    }

    private func updateGlassBody() {
        glassBody.theme = theme
        glassBody.isUsable = isEnabled
        glassBody.tint = nil
        glassBody.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
    }

    private func redrawFace() {
        glassBody.needsDisplay = true
        focusOverlay.needsDisplay = true
    }

    public var selectedOption: KeelMenuChoiceOption? {
        options.first(where: { $0.id == selectedId }) ?? options.first
    }

    @discardableResult
    public func selectOption(id: String) -> Bool {
        guard isEnabled,
              let opt = options.first(where: { $0.id == id }),
              opt.isEnabled else {
            return false
        }
        selectedId = id
        onSelect?(id)
        return true
    }

    /// Performs 1-second type-select prefix matching (`ORDER-WINDOW-TYPES.md` §1.2).
    @discardableResult
    public func handleTypeSelect(characters: String, at timestamp: TimeInterval) -> Bool {
        guard isEnabled, !characters.isEmpty else { return false }
        if timestamp - lastTypeSelectTimestamp > 1.0 {
            typeSelectBuffer = ""
        }
        lastTypeSelectTimestamp = timestamp
        typeSelectBuffer += characters.lowercased()
        if let match = options.first(where: { $0.isEnabled && $0.title.lowercased().hasPrefix(typeSelectBuffer) }) {
            return selectOption(id: match.id)
        }
        return false
    }

    private var capsulePadding: (left: CGFloat, right: CGFloat) {
        let base = controlSize.menuPadding
        return (base.left + 2, base.right + 1)
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize)
        let title = selectedOption?.title ?? ""
        let textW = KeelTypography.measureSingleLine(title, font: font).width
        let pad = capsulePadding
        let around = pad.left + pad.right
        return NSSize(width: max(style == .plainFormRow ? 68 : 0, ceil(textW + around)), height: controlSize.height)
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        redrawFace()
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        redrawFace()
    }

    override public func accessibilityValue() -> Any? {
        selectedOption?.title
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        openMenu()
        return true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        openMenu()
    }

    private func openMenu() {
        // Stays pressed while its menu is open; a menu of macOS keeps the call until it closes.
        isPressed = true
        redrawFace()
        defer {
            isPressed = false
            redrawFace()
        }
        if let onOpenCustomMenu {
            onOpenCustomMenu(bounds)
            return
        }
        presentNativePopUpMenu()
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 49, 36, 76: // Space or Return
            if !event.isARepeat {
                if let onOpenCustomMenu {
                    onOpenCustomMenu(bounds)
                } else {
                    presentNativePopUpMenu()
                }
            }
        case 125: // Down arrow
            stepOption(delta: 1)
        case 126: // Up arrow
            stepOption(delta: -1)
        default:
            if let chars = event.charactersIgnoringModifiers,
               !chars.isEmpty,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               handleTypeSelect(characters: chars, at: event.timestamp) {
                return
            }
            super.keyDown(with: event)
        }
    }

    private func stepOption(delta: Int) {
        guard !options.isEmpty else { return }
        let cur = options.firstIndex(where: { $0.id == selectedId }) ?? 0
        for step in 1...options.count {
            let idx = (cur + delta * step + options.count * 2) % options.count
            if options[idx].isEnabled {
                _ = selectOption(id: options[idx].id)
                return
            }
        }
    }

    private func presentNativePopUpMenu() {
        guard window != nil else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        var lastGroup: String?
        for opt in options {
            if let group = opt.groupHeader, group != lastGroup {
                if lastGroup != nil {
                    menu.addItem(.separator())
                }
                menu.addItem(.sectionHeader(title: group))
                lastGroup = group
            }
            let item = NSMenuItem(title: opt.title, action: #selector(handleMenuSelection(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = opt.id
            item.state = (opt.id == selectedId) ? .on : .off
            item.isEnabled = opt.isEnabled
            item.toolTip = opt.isEnabled ? nil : opt.disabledReason
            menu.addItem(item)
        }
        menu.popUp(positioning: menu.items.first(where: { $0.state == .on }), at: CGPoint(x: 0, y: bounds.height), in: self)
    }

    @objc private func handleMenuSelection(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            _ = selectOption(id: id)
        }
    }

    private func drawGlassFocus(in rect: CGRect) {
        guard window?.firstResponder === self && isEnabled else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }

    private func drawOnGlass(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isEnabled, !theme.isWindowInactive, isPressed || isHovered {
            let glow = isPressed && glassBody.isPlain ? theme.glassPress : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }

        let fg = isEnabled ? theme.glassInk : theme.faint.faded(by: 0.6)
        let pad = capsulePadding
        let textRect = CGRect(x: rect.minX + pad.left, y: rect.minY, width: max(0, rect.width - pad.left - pad.right), height: rect.height)
        KeelTypography.drawSingleLine(
            selectedOption?.title ?? "",
            in: textRect,
            font: KeelTypography.systemFont(ofSize: controlSize.fontSize),
            color: fg,
            alignment: .left
        )
        KeelDrawing.drawChevron(direction: .upDown, in: controlSize.chevronBox(in: rect), lineWidth: controlSize.chevronWidth, color: fg.faded(by: 0.8))
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Glass body and focus overlay draw everything.
    }
}

extension KeelControlSize {
    /// Room beside the title of a pop-up or pull-down button, with its chevron on the right.
    var menuPadding: (left: CGFloat, right: CGFloat) {
        switch self {
        case .mini: (6, 18)
        case .small: (7, 24)
        case .medium, .largeCapsule, .extraLargeCapsule: (9, 24)
        }
    }

    /// Where a control of this size is drawn in a view that is higher than it: in the middle, never stretched.
    func face(in bounds: CGRect) -> CGRect {
        guard bounds.height > height else { return bounds }
        return CGRect(x: bounds.minX, y: bounds.minY + ((bounds.height - height) * 0.5).rounded(.down), width: bounds.width, height: height)
    }

    /// The line of the chevron: 1.6 in its box of 16.
    var chevronWidth: CGFloat { self == .mini ? 1.3 : 1.6 }

    func chevronBox(in rect: CGRect) -> CGRect {
        self == .mini
            ? CGRect(x: rect.maxX - 15, y: rect.midY - 6.5, width: 13, height: 13)
            : CGRect(x: rect.maxX - 20, y: rect.midY - 8, width: 16, height: 16)
    }
}

/// Command or picker pull-down button displaying a fixed title and single downward chevron (`LIQUID-GLASS-RULES.md` §8, `ANSWERS.md` watchlist title).
public final class KeelPullDownButton: NSView, KeelThemeable {
    public enum Style: Sendable, Hashable {
        case bordered
        case plain
        case prominentHeader
    }

    /// True once the button was given a spoken name of its own; without one its title is the name.
    private var hasOwnAccessibilityLabel = false

    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        super.setAccessibilityLabel(accessibilityLabel)
    }

    public var title: String {
        didSet {
            guard title != oldValue else { return }
            if !hasOwnAccessibilityLabel { super.setAccessibilityLabel(title) }
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var style: Style {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            syncGlassBody()
        }
    }

    public var glass: KeelButtonGlass {
        didSet {
            guard glass != oldValue else { return }
            syncGlassBody()
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            redrawFace()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                isHovered = false
                isPressed = false
            }
            syncGlassBody()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBody()
        }
    }

    public var onPress: ((_ anchorRect: CGRect) -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    private var glassBody: KeelGlassBody?
    private var focusOverlay: KeelPaintView?

    private static let focusPad: CGFloat = 6

    public init(
        title: String,
        style: Style = .bordered,
        size: KeelControlSize = .medium,
        accessibilityLabel: String? = nil,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        glass: KeelButtonGlass = .regular,
        onPress: ((_ anchorRect: CGRect) -> Void)? = nil
    ) {
        self.title = title
        self.style = style
        self.controlSize = size
        self.isEnabled = isEnabled
        self.theme = theme
        self.glass = glass
        self.onPress = onPress
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        if let accessibilityLabel { setAccessibilityLabel(accessibilityLabel) } else { super.setAccessibilityLabel(title) }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let had = self.isPressed || (clearHover && self.isHovered)
            self.isPressed = false
            if clearHover { self.isHovered = false }
            if had { self.redrawFace() }
        }
        syncGlassBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { [] }

    private var titleFont: NSFont {
        switch style {
        case .prominentHeader:
            return KeelTypography.systemFont(ofSize: 14, weight: .bold)
        case .bordered, .plain:
            return KeelTypography.systemFont(ofSize: titleSize ?? controlSize.fontSize, weight: titleWeight)
        }
    }

    /// The chevron 4 nearer to the title, in the narrow row above the charts of a set (`.gr-pull`).
    public var isTight = false {
        didSet {
            guard isTight != oldValue else { return }
            titleLookChanged()
        }
    }

    private var padding: (left: CGFloat, right: CGFloat) {
        guard style == .bordered else { return style == .plain ? (9, 25) : (10, 22) }
        let usual = controlSize.menuPadding
        return isTight ? (usual.left + 1, usual.right - 3) : (usual.left + 1, usual.right)
    }

    /// Where the choice is part of a sentence or a heading, it is written like the words around it.
    public var titleSize: CGFloat? {
        didSet {
            guard titleSize != oldValue else { return }
            titleLookChanged()
        }
    }
    public var titleWeight: NSFont.Weight = .regular {
        didSet {
            guard titleWeight != oldValue else { return }
            titleLookChanged()
        }
    }

    private func titleLookChanged() {
        invalidateIntrinsicContentSize()
        redrawFace()
    }

    override public var intrinsicContentSize: NSSize {
        let textW = KeelTypography.measureSingleLine(title, font: titleFont).width
        let h = style == .prominentHeader ? 26 : controlSize.height
        let around = padding.left + padding.right
        return NSSize(width: ceil(textW + around), height: h)
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        redrawFace()
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        redrawFace()
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        redrawFace()
        onPress?(bounds)
        isPressed = false
        redrawFace()
    }

    override public func mouseUp(with event: NSEvent) {
        isPressed = false
        redrawFace()
    }

    override public func becomeFirstResponder() -> Bool {
        focusOverlay?.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        focusOverlay?.needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutGlass()
    }

    override public func layout() {
        super.layout()
        layoutGlass()
    }

    private func layoutGlass() {
        let face = style == .prominentHeader ? bounds : controlSize.face(in: bounds)
        let valid = !face.isNull && face.width > 0 && face.height > 0
        let bodyFrame = valid ? face : .zero
        let focusFrame = valid ? face.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if let glassBody, glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if let focusOverlay, focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
    }

    private func redrawFace() {
        if let glassBody {
            glassBody.needsDisplay = true
            focusOverlay?.needsDisplay = true
        } else {
            needsDisplay = true
        }
    }

    private func syncGlassBody() {
        if glass == .none {
            glassBody?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            focusOverlay = nil
            needsDisplay = true
            return
        }
        wantsLayer = true
        if glassBody == nil {
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
            body.onDraw = { [weak self] rect in self?.drawOnGlass(in: rect) }
            let focus = KeelPaintView()
            focus.wantsLayer = true
            focus.onDraw = { [weak self] rect in self?.drawGlassFocus(in: rect) }
            addSubview(body)
            addSubview(focus)
            glassBody = body
            focusOverlay = focus
            needsLayout = true
        }
        guard let body = glassBody else { return }
        body.theme = theme
        body.isUsable = isEnabled
        body.isFlat = glass == .tinted && theme.isWindowInactive
        if !isEnabled {
            body.tint = nil
            body.plainFill = theme.controlSubtleFill.faded(by: 0.6)
        } else {
            body.tint = glass == .tinted && !theme.isWindowInactive ? theme.tint : nil
            body.plainFill = glass == .tinted && theme.isWindowInactive ? theme.tint : nil
        }
        layoutGlass()
        body.needsDisplay = true
        focusOverlay?.needsDisplay = true
    }

    private func drawGlassFocus(in rect: CGRect) {
        guard window?.firstResponder === self && isEnabled else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }

    private func drawOnGlass(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isEnabled, !theme.isWindowInactive, isPressed || isHovered {
            let color: NSColor
            if glass == .tinted {
                color = isPressed ? theme.glassPressOnTint : theme.glassGlowOnTint
            } else {
                color = isPressed && glassBody?.isPlain == true ? theme.glassPress : theme.glassGlow
            }
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: color)
        }
        let fg: NSColor
        if !isEnabled {
            fg = theme.faint.faded(by: 0.6)
        } else if glass == .tinted {
            fg = theme.onTint
        } else {
            fg = theme.glassInk
        }
        drawTitleAndChevron(in: rect, foreground: fg)
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, !isHiddenOrHasHiddenAncestor else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 125 {
            if !event.isARepeat { onPress?(bounds) }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onPress?(bounds)
        return true
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard glass == .none else { return }
        let rect = style == .prominentHeader ? bounds : controlSize.face(in: bounds)
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

        let strength: CGFloat = isEnabled ? 1 : 0.4
        if style == .bordered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill.faded(by: strength))
        }
        if isEnabled, isPressed || isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        if let edge = style != .bordered && theme.increaseContrast ? nil : theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge.faded(by: strength))
        }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let fg = (style == .prominentHeader ? theme.glassInk : theme.text).faded(by: strength)
        drawTitleAndChevron(in: rect, foreground: fg)
    }

    private func drawTitleAndChevron(in rect: CGRect, foreground fg: NSColor) {
        let (left, right) = padding
        let textRect = CGRect(x: rect.minX + left, y: rect.minY, width: max(0, rect.width - left - right), height: rect.height)
        KeelTypography.drawSingleLine(title, in: textRect, font: titleFont, color: fg, alignment: .left)

        if style == .bordered {
            KeelDrawing.drawChevron(direction: .down, in: controlSize.chevronBox(in: rect), lineWidth: controlSize.chevronWidth, color: fg.faded(by: 0.7))
        } else {
            let box = CGRect(x: rect.maxX - (style == .plain ? 20 : 17.5), y: rect.midY - 6.5, width: 13, height: 13)
            KeelDrawing.drawChevron(direction: .down, in: box, lineWidth: 1, color: style == .plain ? fg : fg.faded(by: 0.7))
        }
    }
}

// MARK: - Switch (`sw`) and Checkbox (`chk`)

/// Measured `36 × 16` pt toggle switch (`MACOS27-MEASURED.md` §5, `ticket.css` `.sw.on.tk-bad`).
/// While held or dragged, its knob becomes a clear glass lens (`KeelGlassLens`) when glass is available.
public final class KeelSwitch: NSView, KeelThemeable {
    public var isOn: Bool {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            needsDisplay = true
            guard isOn != oldValue else { return }
            animateKnob(to: isOn ? 1 : 0)
        }
    }

    /// Where the knob stands on its way: 0 is off, 1 is on.
    @objc private(set) dynamic var knobPlace: CGFloat = 0 {
        didSet {
            if isHeldWithLens { placeKnobLens() }
            needsDisplay = true
        }
    }

    override public static func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
        key == "knobPlace" ? CABasicAnimation() : super.defaultAnimation(forKey: key)
    }

    private struct DragState {
        let startX: CGFloat
        let startPlace: CGFloat
        var moved: Bool
    }

    let knobLens: KeelGlassLens
    private var dragState: DragState?
    private var isPressed = false {
        didSet {
            if isPressed { cancelShrinkLens() }
            syncKnobLensVisibility()
            needsDisplay = true
        }
    }

    private var isShrinkingLens = false
    private var shrinkGeneration = 0
    private static let shrinkDuration: CFTimeInterval = 0.32
    private static let shrinkFadeKey = "keel.switch.fade"

    /// True when an active `More from IB` setting conflicts with the current order type (`ticket.css` `.sw.on.tk-bad`).
    public var isInvalidWhenOn: Bool {
        didSet { needsDisplay = true }
    }

    public var labelText: String? {
        didSet {
            if let labelText { setAccessibilityLabel(labelText) }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            if !isEnabled {
                _ = cancelDrag()
                syncKnobLensVisibility()
            }
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            knobLens.theme = theme
            syncKnobLensVisibility()
            needsDisplay = true
        }
    }

    public var onToggle: ((Bool) -> Void)?

    private static let knobRestSize = CGSize(width: 21, height: 13)
    private static let knobInset = (KeelMetrics.switchSize.height - knobRestSize.height) * 0.5
    private static let knobTravel = KeelMetrics.switchSize.width - knobInset * 2 - knobRestSize.width

    public init(
        isOn: Bool = false,
        labelText: String? = nil,
        accessibilityLabel: String? = nil,
        isInvalidWhenOn: Bool = false,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onToggle: ((Bool) -> Void)? = nil
    ) {
        self.isOn = isOn
        self.knobPlace = isOn ? 1 : 0
        self.labelText = labelText
        self.isInvalidWhenOn = isInvalidWhenOn
        self.isEnabled = isEnabled
        self.theme = theme
        self.onToggle = onToggle
        self.knobLens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityLabel(accessibilityLabel ?? labelText ?? "")
        setAccessibilityValue(isOn ? 1 : 0)
        knobLens.isHidden = true
        KeelPressEnd.watch(self) { [weak self] _ in _ = self?.cancelDrag() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelShrinkLens() }
        syncKnobLensVisibility()
    }

    @discardableResult
    private func cancelDrag() -> Bool {
        guard dragState != nil || isPressed else { return false }
        dragState = nil
        isPressed = false
        KeelPointer.cancelDrag = nil
        knobPlace = isOn ? 1 : 0
        syncKnobLensVisibility()
        needsDisplay = true
        return true
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if OffscreenRenderer.isRenderingOffscreen, isShrinkingLens || knobLens.superview != nil {
            cancelShrinkLens()
            knobLens.isHidden = true
            knobLens.removeFromSuperview()
        }
    }

    override public func layout() {
        super.layout()
        if isHeldWithLens { placeKnobLens() }
    }

    private var isHeldWithLens: Bool {
        isPressed && isEnabled && window != nil && !OffscreenRenderer.isRenderingOffscreen && !theme.isGlassPlain
    }

    private var trackRect: CGRect {
        let swSize = KeelMetrics.switchSize
        return CGRect(
            x: bounds.minX,
            y: bounds.midY - swSize.height * 0.5,
            width: swSize.width,
            height: swSize.height
        )
    }

    private func knobCenterX(for place: CGFloat, in track: CGRect) -> CGFloat {
        track.minX + Self.knobInset + Self.knobRestSize.width * 0.5 + Self.knobTravel * place
    }

    private func cancelShrinkLens() {
        shrinkGeneration &+= 1
        isShrinkingLens = false
        knobLens.layer?.removeAnimation(forKey: Self.shrinkFadeKey)
        knobLens.alphaValue = 1
        knobLens.layer?.opacity = 1
    }

    private func syncKnobLensVisibility() {
        if isHeldWithLens {
            if knobLens.superview !== self { addSubview(knobLens) }
            knobLens.isHidden = false
            knobLens.alphaValue = 1
            knobLens.layer?.opacity = 1
            placeKnobLens()
        } else if !isShrinkingLens {
            knobLens.isHidden = true
            knobLens.removeFromSuperview()
        } else if !isEnabled || window == nil || OffscreenRenderer.isRenderingOffscreen || theme.isGlassPlain || theme.reduceMotion {
            cancelShrinkLens()
            knobLens.isHidden = true
            knobLens.removeFromSuperview()
        }
    }

    private func placeKnobLens() {
        let track = trackRect
        let centerX = knobCenterX(for: knobPlace, in: track)
        let widthScale: CGFloat = theme.reduceMotion ? 1 : 1.2
        let heightScale: CGFloat = theme.reduceMotion ? 1 : 1.34
        let restY = track.minY + Self.knobInset
        knobLens.put(
            KeelDropWay.Place(middle: centerX, width: Self.knobRestSize.width * widthScale),
            y: restY,
            height: Self.knobRestSize.height
        )
        knobLens.hold(at: KeelDropWay.Place(middle: centerX, width: Self.knobRestSize.width * widthScale, height: heightScale))
    }

    private func shrinkKnobLens(fromPlace startPlace: CGFloat, to targetPlace: CGFloat) {
        let track = trackRect
        let fromCenter = knobCenterX(for: startPlace, in: track)
        let toCenter = knobCenterX(for: targetPlace, in: track)
        let restY = track.minY + Self.knobInset
        let start = KeelDropWay.Place(middle: fromCenter, width: Self.knobRestSize.width * 1.2, height: 1.34)
        let end = KeelDropWay.Place(middle: toCenter, width: Self.knobRestSize.width, height: 1)

        cancelShrinkLens()
        isShrinkingLens = true
        let generation = shrinkGeneration
        if knobLens.superview !== self { addSubview(knobLens) }
        knobLens.isHidden = false
        knobLens.put(end, y: restY, height: Self.knobRestSize.height)
        knobLens.glide(
            to: end,
            from: start,
            low: track.minX + Self.knobInset,
            high: track.maxX - Self.knobInset
        )

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.shrinkGeneration == generation else { return }
                self.isShrinkingLens = false
                self.knobLens.isHidden = true
                self.knobLens.removeFromSuperview()
                self.knobLens.alphaValue = 1
                self.knobLens.layer?.opacity = 1
                self.needsDisplay = true
            }
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = Self.shrinkDuration
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 1.35, 0.5, 1.0)
        knobLens.layer?.opacity = 0
        knobLens.layer?.add(fade, forKey: Self.shrinkFadeKey)
        CATransaction.commit()
    }

    private func animateKnob(to place: CGFloat) {
        guard window?.isVisible == true, theme.switchAnimationDuration > 0 else {
            knobPlace = place
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = theme.switchAnimationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().knobPlace = place
        }
    }

    override public var intrinsicContentSize: NSSize {
        let base = KeelMetrics.switchSize
        guard let labelText, !labelText.isEmpty else {
            return NSSize(width: base.width, height: max(20, base.height))
        }
        let textW = KeelTypography.measureSingleLine(labelText, font: Self.labelFont).width
        return NSSize(width: ceil(base.width + Self.labelGap + textW), height: max(22, base.height))
    }

    /// The word beside a switch, and the room before it.
    private static var labelFont: NSFont { KeelTypography.systemFont(ofSize: 12) }
    public static let labelGap: CGFloat = 6

    @discardableResult
    public func toggle() -> Bool {
        guard isEnabled else { return false }
        isOn.toggle()
        onToggle?(isOn)
        return true
    }

    override public func accessibilityPerformPress() -> Bool {
        toggle()
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        dragState = DragState(startX: pt.x, startPlace: isOn ? 1 : 0, moved: false)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelDrag() ?? false }
        isPressed = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isEnabled, var drag = dragState else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - drag.startX
        if !drag.moved, abs(dx) >= 3 { drag.moved = true }
        guard drag.moved else { return }
        dragState = drag
        knobPlace = min(1, max(0, drag.startPlace + dx / max(1, Self.knobTravel)))
    }

    override public func mouseUp(with event: NSEvent) {
        guard let drag = dragState else {
            isPressed = false
            return
        }
        let wasHeldWithLens = isHeldWithLens
        let releasePlace = knobPlace
        dragState = nil
        KeelPointer.cancelDrag = nil
        let pt = convert(event.locationInWindow, from: nil)
        let nextOn: Bool
        if drag.moved {
            nextOn = knobPlace >= 0.5
        } else if bounds.insetBy(dx: -8, dy: -8).contains(pt) {
            nextOn = !isOn
        } else {
            nextOn = isOn
        }
        let shouldShrink = wasHeldWithLens && window?.isVisible == true && !theme.reduceMotion && !OffscreenRenderer.isRenderingOffscreen && !theme.isGlassPlain
        if shouldShrink {
            shrinkKnobLens(fromPlace: releasePlace, to: nextOn ? 1 : 0)
        }
        isPressed = false
        if nextOn != isOn {
            isOn = nextOn
            onToggle?(isOn)
        } else {
            animateKnob(to: isOn ? 1 : 0)
        }
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 49, isEnabled, !isHiddenOrHasHiddenAncestor {
            if !event.isARepeat { _ = toggle() }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let track = trackRect
        let trackRadius = track.height * 0.5

        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) { drawTrackAndKnob(in: track) }
        if isPressed && !isHeldWithLens {
            KeelDrawing.fillRoundedRect(track, radius: trackRadius, color: .black.withAlphaComponent(0.12))
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(track, radius: trackRadius, color: theme.focusRing)
        }

        if let labelText, !labelText.isEmpty {
            // The word stays readable while the switch cannot be used.
            let x = track.maxX + Self.labelGap
            let width = rect.maxX - x
            KeelTypography.drawSingleLine(
                labelText, in: CGRect(x: x, y: rect.minY, width: max(0, width), height: rect.height), font: Self.labelFont,
                color: theme.text, alignment: .left
            )
        }
    }

    private func drawTrackAndKnob(in trackRect: CGRect) {
        let swSize = trackRect.size, trackRadius = swSize.height * 0.5
        let effectiveOn = dragState?.moved == true ? (knobPlace >= 0.5) : isOn
        let trackFill = !effectiveOn ? theme.text.withAlphaComponent(0.16) : isInvalidWhenOn ? theme.dangerFill : theme.tint
        KeelDrawing.fillRoundedRect(trackRect, radius: trackRadius, color: trackFill)
        if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(trackRect, radius: trackRadius, color: edge) }

        guard !isHeldWithLens else { return }
        let knob = Self.knobRestSize
        let inset = Self.knobInset
        let place = OffscreenRenderer.isRenderingOffscreen ? (isOn ? 1 : 0) : knobPlace
        let way = Self.knobTravel * place
        let knobRect = CGRect(x: trackRect.minX + inset + way, y: trackRect.minY + inset, width: knob.width, height: knob.height)
        NSGraphicsContext.current?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        KeelDrawing.fillRoundedRect(knobRect, radius: knob.height * 0.5, color: .white)
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}

/// Checkbox state supporting `.off`, `.on`, and `.mixed` (`GLASS-KIT.md` §4.4 `chk`).
public enum KeelCheckboxState: Int, Sendable, Hashable, Codable {
    case off = 0
    case on = 1
    case mixed = -1
}

/// Measured `16 × 16` pt checkbox with single- or multi-line label (`MACOS27-MEASURED.md` §5, Order Review `W1`–`W10`).
public final class KeelCheckbox: NSView, KeelThemeable {
    public var state: KeelCheckboxState {
        didSet {
            setAccessibilityValue(state.rawValue)
            needsDisplay = true
        }
    }

    public var labelText: String {
        didSet {
            setAccessibilityLabel(labelText)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var wrapsLabel: Bool {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onChange: ((KeelCheckboxState) -> Void)?

    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    public init(
        state: KeelCheckboxState = .off,
        labelText: String = "",
        accessibilityLabel: String? = nil,
        wrapsLabel: Bool = false,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onChange: ((KeelCheckboxState) -> Void)? = nil
    ) {
        self.state = state
        self.labelText = labelText
        self.wrapsLabel = wrapsLabel
        self.isEnabled = isEnabled
        self.theme = theme
        self.onChange = onChange
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(accessibilityLabel ?? labelText)
        setAccessibilityValue(state.rawValue)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public var intrinsicContentSize: NSSize {
        let box = KeelMetrics.checkboxSize
        guard !labelText.isEmpty else { return NSSize(width: box, height: max(20, box)) }
        let font = KeelTypography.font(.body)
        let textW = KeelTypography.measureSingleLine(labelText, font: font).width
        return NSSize(width: ceil(box + 6 + textW), height: max(20, box + 4))
    }

    @discardableResult
    public func toggle() -> Bool {
        guard isEnabled else { return false }
        state = (state == .on) ? .off : .on
        onChange?(state)
        return true
    }

    override public func accessibilityPerformPress() -> Bool {
        toggle()
    }

    override public func mouseDown(with event: NSEvent) {
        isPressed = isEnabled
        _ = toggle()
    }

    override public func mouseUp(with event: NSEvent) {
        isPressed = false
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 49, isEnabled, !isHiddenOrHasHiddenAncestor {
            if !event.isARepeat { _ = toggle() }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let boxSize = KeelMetrics.checkboxSize
        let boxX = rect.minX
        let boxY = wrapsLabel ? max(2, rect.minY + 2) : (rect.midY - boxSize * 0.5)
        let boxRect = CGRect(x: boxX, y: boxY, width: boxSize, height: boxSize)
        let strength: CGFloat = isEnabled ? 1 : 0.4
        let radius = KeelMetrics.checkboxRadius

        KeelDrawing.fillRoundedRect(boxRect, radius: radius, color: (state == .off ? theme.controlFill : theme.tint).faded(by: strength))
        switch state {
        case .off:
            KeelDrawing.strokeRoundedRect(boxRect, radius: radius, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.2 * strength))
        case .on:
            KeelDrawing.drawCheckmark(in: boxRect, lineWidth: 1.7, color: theme.onTint.faded(by: strength))
        case .mixed:
            let dash = CGRect(x: boxRect.midX - 4, y: boxRect.midY - 0.9, width: 8, height: 1.8)
            KeelDrawing.fillRoundedRect(dash, radius: 0.9, color: theme.onTint.faded(by: strength))
        }
        if let edge = theme.controlEdge {
            KeelDrawing.strokeRoundedRect(boxRect, radius: radius, color: edge.faded(by: strength))
        }
        if isPressed {
            KeelDrawing.fillRoundedRect(boxRect, radius: radius, color: .black.withAlphaComponent(0.12))
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(boxRect, radius: radius, color: theme.focusRing)
        }

        if !labelText.isEmpty {
            let fg = theme.text.faded(by: strength)
            let textRect: CGRect
            textRect = CGRect(x: boxRect.maxX + 6, y: rect.minY, width: max(0, rect.maxX - (boxRect.maxX + 6)), height: rect.height)
            if wrapsLabel {
                KeelTypography.drawWrapped(
                    labelText,
                    in: textRect,
                    style: .body,
                    color: fg,
                    alignment: .left
                )
            } else {
                KeelTypography.drawSingleLine(
                    labelText,
                    in: textRect,
                    font: KeelTypography.font(.body),
                    color: fg,
                    alignment: .left
                )
            }
        }
    }
}
