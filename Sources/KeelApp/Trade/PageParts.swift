import AppKit
import KeelCore
import KeelUI

/// Places drawn text and marks from the leading edge, mirrored for right-to-left languages.
@MainActor
struct PageLeadingLayout {
    let width: CGFloat
    let isMirrored: Bool

    init(width: CGFloat, theme: KeelTheme) {
        self.width = width
        self.isMirrored = theme.layoutDirection == .rightToLeft
    }

    var leading: NSTextAlignment { isMirrored ? .right : .left }
    var trailing: NSTextAlignment { isMirrored ? .left : .right }

    func rect(x: CGFloat, y: CGFloat, width w: CGFloat, height h: CGFloat) -> CGRect {
        CGRect(x: isMirrored ? width - x - w : x, y: y, width: w, height: h)
    }

    func mirrored(_ rect: CGRect) -> CGRect {
        self.rect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// Draws one line inside a box measured from the leading edge.
    func draw(
        _ text: String,
        in box: CGRect,
        font: NSFont,
        color: NSColor,
        atEnd: Bool = false
    ) {
        KeelTypography.drawSingleLine(
            text,
            in: mirrored(box),
            font: font,
            color: color,
            alignment: atEnd ? trailing : leading
        )
    }
}

/// What lies above the page for a moment, such as a row that is dragged: a plate with a soft shadow under it, and no line.
@MainActor
enum PageLift {
    /// `drop`, `blur` and the two strengths are those of the shadow in the mockup.
    static func draw(_ rect: CGRect, radius: CGFloat, drop: CGFloat, blur: CGFloat, dark: CGFloat, light: CGFloat, theme: KeelTheme) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width: 0, height: -drop)
        shadow.shadowBlurRadius = blur
        shadow.shadowColor = NSColor(name: nil) {
            NSColor.black.withAlphaComponent($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
        shadow.set()
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.liftedSurface)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Short moves of parts that already stand in their new place: what is drawn glides there. Nothing waits for them, and a layout on the
/// way does not stop them. None with Reduce Motion, and none in a window that nobody sees.
@MainActor
enum PageMotion {
    static let duration: TimeInterval = 0.2

    static func isWanted(for view: NSView, theme: KeelTheme) -> Bool {
        !theme.reduceMotion && view.window?.occlusionState.contains(.visible) == true && !view.isHiddenOrHasHiddenAncestor
    }

    /// Down from `distance` above its place, or up from below it when `distance` is negative.
    static func glide(_ view: NSView, by distance: CGFloat) {
        let move = CABasicAnimation(keyPath: "position.y")
        move.isAdditive = true
        move.fromValue = -distance
        move.toValue = 0
        run(move, on: view, key: "glide")
    }

    static func fadeIn(_ view: NSView) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        run(fade, on: view, key: "fade")
    }

    /// Half a turn round its middle.
    static func turn(_ view: NSView) {
        let middle = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let turn = CAKeyframeAnimation(keyPath: "transform")
        turn.values = (0...8).map { step in
            let toMiddle = CATransform3DMakeTranslation(middle.x, middle.y, 0)
            let turned = CATransform3DRotate(toMiddle, .pi * (1 - CGFloat(step) / 8), 0, 0, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(turned, -middle.x, -middle.y, 0))
        }
        run(turn, on: view, key: "turn")
    }

    private static func run(_ animation: CAAnimation, on view: NSView, key: String) {
        view.wantsLayer = true
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        view.layer?.add(animation, forKey: key)
    }
}

/// A drawn row or cell that VoiceOver can read and press.
final class PageAccessibilityElement: NSAccessibilityElement {
    private let onPress: (@MainActor () -> Void)?

    init(onPress: (@MainActor () -> Void)? = nil) {
        self.onPress = onPress
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        MainActor.assumeIsolated { onPress() }
        return true
    }

    /// Describes `rect` of `view` with `label`; `onPress` makes it a button.
    @MainActor
    static func make(
        label: String,
        value: String? = nil,
        rect: CGRect,
        in view: NSView,
        isSelected: Bool = false,
        onPress: (@MainActor () -> Void)? = nil
    ) -> PageAccessibilityElement {
        let element = PageAccessibilityElement(onPress: onPress)
        element.setAccessibilityParent(view)
        element.setAccessibilityRole(onPress == nil ? .staticText : .button)
        element.setAccessibilityLabel(label)
        element.setAccessibilitySelected(isSelected)
        // An element of this kind is dimmed for VoiceOver until told otherwise.
        element.setAccessibilityEnabled(true)
        if let value {
            element.setAccessibilityValue(value)
        }
        let windowRect = view.convert(rect, to: nil)
        element.setAccessibilityFrame(view.window?.convertToScreen(windowRect) ?? windowRect)
        return element
    }
}

/// Text in the accent color that runs one action, for small commands inside a pane (`.link` in the prototype).
@MainActor
final class PageLinkView: KeelFlippedView, KeelThemeable {
    var title: String {
        didSet {
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onAction: (() -> Void)?

    private var font: NSFont { KeelTypography.font(.callout) }
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, theme: KeelTheme, onAction: (() -> Void)? = nil) {
        self.title = title
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { !isBeingClicked }
    override var canBecomeKeyView: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(KeelTypography.measureSingleLine(title, font: font).width) + 2, height: 20)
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
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            trigger()
        }
    }

    override func keyDown(with event: NSEvent) {
        if [49, 36, 76].contains(event.keyCode) {
            trigger()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        trigger()
        return true
    }

    func trigger() {
        onAction?()
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(title, in: bounds, font: font, color: theme.accentInk, alignment: .center)
        if isHovered {
            let width = KeelTypography.measureSingleLine(title, font: font).width
            theme.accentInk.setFill()
            CGRect(x: bounds.midX - width * 0.5, y: bounds.midY + 7, width: width, height: 1).fill()
        }
        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(bounds.insetBy(dx: 0, dy: 2), radius: 4, color: theme.focusRing)
        }
    }
}

/// One line of text with its own help tag, for figures that stand between the controls of a bar.
@MainActor
final class PageLabelView: KeelFlippedView {
    var text: String {
        didSet {
            guard oldValue != text else { return }
            setAccessibilityValue(text)
            needsDisplay = true
        }
    }

    /// Asked for at every drawing, because the user can change the size of all texts.
    var fontSource: () -> NSFont {
        didSet { needsDisplay = true }
    }

    var font: NSFont { fontSource() }

    var color: NSColor {
        didSet { needsDisplay = true }
    }

    var alignment: NSTextAlignment {
        didSet { needsDisplay = true }
    }

    /// For a text that lies on a button: the button below gets the clicks.
    var letsClicksThrough = false

    init(
        text: String = "",
        font: @autoclosure @escaping () -> NSFont = KeelTypography.font(.body),
        color: NSColor = .labelColor,
        alignment: NSTextAlignment = .left
    ) {
        self.text = text
        self.fontSource = font
        self.color = color
        self.alignment = alignment
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var measuredWidth: CGFloat {
        KeelTypography.measureSingleLine(text, font: font).width
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        letsClicksThrough ? nil : super.hitTest(point)
    }

    override var intrinsicContentSize: NSSize {
        let size = KeelTypography.measureSingleLine(text, font: font)
        return NSSize(width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(text, in: bounds, font: font, color: color, alignment: alignment)
    }
}

/// One line of a tile, filled from both ends; mirrored in right-to-left languages.
@MainActor
struct TileRow {
    let box: CGRect
    let theme: KeelTheme
    private var leadingX: CGFloat = 0
    private var trailingX: CGFloat = 0

    init(box: CGRect, theme: KeelTheme) {
        self.box = box
        self.theme = theme
    }

    /// Room left between what stands at the two ends.
    var room: CGFloat { max(0, box.width - leadingX - trailingX) }

    private var isMirrored: Bool { theme.layoutDirection == .rightToLeft }

    private func fromLeading(_ x: CGFloat, width: CGFloat) -> CGRect {
        CGRect(x: isMirrored ? box.maxX - x - width : box.minX + x, y: box.minY, width: width, height: box.height)
    }

    mutating func leading(_ text: String, font: NSFont, color: NSColor, reserving: CGFloat = 0, gap: CGFloat = 6) {
        let width = min(KeelTypography.measureSingleLine(text, font: font).width, max(0, room - reserving))
        KeelTypography.drawSingleLine(
            text,
            in: fromLeading(leadingX, width: width),
            font: font,
            color: color,
            alignment: isMirrored ? .right : .left
        )
        leadingX += width + gap
    }

    mutating func trailing(_ text: String, font: NSFont, color: NSColor, inset: CGFloat = 0, gap: CGFloat = 6) {
        trailingX += inset
        let width = min(KeelTypography.measureSingleLine(text, font: font).width, room)
        KeelTypography.drawSingleLine(
            text,
            in: fromLeading(box.width - trailingX - width, width: width),
            font: font,
            color: color,
            alignment: isMirrored ? .left : .right
        )
        trailingX += width + gap
    }

    /// Leaves room for a control that stands in the row.
    mutating func skipLeading(_ width: CGFloat) { leadingX += width }
    mutating func skipTrailing(_ width: CGFloat) { trailingX += width }

    mutating func dot(diameter: CGFloat, color: NSColor, gap: CGFloat = 6) {
        let rect = fromLeading(leadingX, width: diameter)
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: rect.minX, y: rect.midY - diameter * 0.5, width: diameter, height: diameter)).fill()
        leadingX += diameter + gap
    }

    mutating func symbol(_ name: String, size: CGFloat, pointSize: CGFloat? = nil, color: NSColor, gap: CGFloat = 6) {
        let rect = fromLeading(leadingX, width: size)
        KeelDrawing.drawSymbol(
            named: name,
            in: CGRect(x: rect.minX, y: rect.midY - size * 0.5, width: size, height: size),
            pointSize: pointSize ?? size,
            color: color
        )
        leadingX += size + gap
    }

    mutating func tag(_ model: KeelTagModel, gap: CGFloat = 6) {
        let size = KeelTagView.measuredSize(for: model)
        let rect = fromLeading(leadingX, width: size.width)
        KeelTagView.draw(
            model: model,
            in: CGRect(x: rect.minX, y: rect.midY - size.height * 0.5, width: size.width, height: size.height),
            theme: theme
        )
        leadingX += size.width + gap
    }
}

// MARK: - Scroll areas

extension NSScrollView {
    /// Sizes the document to the width that is free beside the scroll bar: with a mouse, or with `Show scroll bars:
    /// Always`, the bar takes a strip of the view, and it does so even after a style of its own was asked for.
    func fitDocument(heightForWidth: (CGFloat) -> CGFloat) {
        guard let documentView else { return }
        documentView.autoresizingMask = [.width]
        for _ in 0..<2 {
            let free = contentSize
            documentView.setFrameSize(NSSize(width: free.width, height: max(free.height, heightForWidth(free.width))))
            reflectScrolledClipView(contentView)
            tile()
            if contentSize.width == free.width { break }
        }
    }
}
