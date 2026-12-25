import AppKit
import KeelCore
import KeelUI

/// What Keel has to say, as a capsule that grows out of the bell to the left and goes back into it (`PLAN.md` A124; `parts/notice.js` and
/// `notice.css` of the mockup). The toolbar places it behind the bell; its right end lies under the bell's own button.
@MainActor
final class NoticeCapsuleView: KeelFlippedView, KeelThemeable {
    /// The widest in an ordinary window, and in one with much free room.
    static let widest: CGFloat = 268
    static let widestInWideWindow: CGFloat = 400
    /// Before the words: 6 to the edge, the round icon of 24, and 8.
    private static let textStart: CGFloat = 38
    private static let iconSide: CGFloat = 24

    var theme: KeelTheme {
        didSet {
            button.theme = theme
            needsDisplay = true
        }
    }

    private(set) var notice: Notice?
    var onOpen: ((Notice) -> Void)?
    var onAct: ((Notice) -> Void)?
    var onHover: ((Bool) -> Void)?
    /// A new one came: the bell swings.
    var onArrival: ((Notice) -> Void)?
    /// So much of its right end lies under the bell.
    var bellWidth: CGFloat = 36 { didSet { if bellWidth != oldValue { needsLayout = true } } }

    let button = KeelButton(title: "", role: .plain, size: .small)
    /// 0 in the bell, 1 all the way out.
    private(set) var share: CGFloat = 0
    private let change = EvenChange()
    private var isPointerOver = false
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        button.theme = theme
        button.onAction = { [weak self] in
            guard let self, let notice else { return }
            onAct?(notice)
        }
        addSubview(button)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Words and Widths

    private var titleFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true) }
    private var wholeFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: isInTwoLines ? .medium : .semibold, tabularDigits: true) }
    private var textFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true) }
    private var isInTwoLines = false

    private var buttonRoom: CGFloat { button.isHidden ? 6 : button.intrinsicContentSize.width + 4 }

    /// The width it takes when so much is free: as its words need it, never more than the room.
    func width(inRoom room: CGFloat) -> CGFloat {
        guard let notice else { return bellWidth }
        let limit = min(room, room > Self.widestInWideWindow ? Self.widestInWideWindow : Self.widest)
        let around = Self.textStart + buttonRoom + bellWidth, most = max(0, limit - around)
        let title = KeelTypography.measureSingleLine(notice.title, font: titleFont).width + 2
        isInTwoLines = title > most
        guard notice.text.isEmpty else {
            // A head that does not fit, such as the name of an option, is not cut: it goes on in the second line, and the text behind it.
            return around + min(most, max(title, KeelTypography.measureSingleLine(notice.text, font: textFont).width + 2))
        }
        // Two lines of nearly the same length, so that no single word stands alone.
        return around + min(most, isInTwoLines ? (title / 2).rounded(.up) + 30 : title)
    }

    // MARK: - Coming and Going

    func show(_ next: Notice?, isAnimated: Bool) {
        guard next != notice || (next == nil) != (share == 0) else { return }
        // The number of an attempt that goes up is no news.
        let isNew = next.map { $0.id != notice?.id || $0.title != notice?.title } ?? false
        if let next {
            notice = next
            button.isHidden = next.act == nil
            button.title = next.actTitle
            isHidden = false
            setAccessibilityLabel(next.spoken)
            toolTip = next.spoken
            if isNew { onArrival?(next) }
            // The pointer rests where the one before stood: this one is held as well.
            if isNew, isPointerOver { onHover?(true) }
        }
        let start = share, end: CGFloat = next == nil ? 0 : 1
        setAccessibilityElement(next != nil)
        needsLayout = true
        needsDisplay = true
        guard isAnimated, start != end, window != nil else {
            change.stop()
            return step(to: end)
        }
        change.run(for: theme.reduceMotion ? 0.15 : end == 1 ? 0.42 : 0.3) { [weak self] part in
            self?.step(to: start + (end - start) * (1 - pow(1 - part, 3)))
        }
    }

    private func step(to value: CGFloat) {
        share = value
        if value == 0 {
            isHidden = true
            notice = nil
            // The search field takes its room back.
            superview?.needsLayout = true
            // What is gone cannot be left: without this the next one would be held for good.
            if isPointerOver {
                isPointerOver = false
                onHover?(false)
            }
        }
        button.alphaValue = value > 0.8 ? 1 : 0
        needsDisplay = true
    }

    /// The pill as far as it is out; with Reduce Motion it has its whole size and fades.
    private var pill: CGRect {
        guard !theme.reduceMotion else { return bounds }
        let width = bellWidth + (bounds.width - bellWidth) * share
        return CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
    }

    // MARK: - Drawing

    override func layout() {
        super.layout()
        let size = button.intrinsicContentSize
        button.frame = CGRect(
            x: bounds.width - bellWidth - 2 - size.width, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let notice, share > 0, let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        if theme.reduceMotion { context.cgContext.setAlpha(share) }
        let path = NSBezierPath(roundedRect: pill, xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        path.addClip()
        ground(notice.tone).setFill()
        path.fill()
        let ink = self.ink(notice.tone)
        let circle = CGRect(x: 6, y: (bounds.height - Self.iconSide) / 2, width: Self.iconSide, height: Self.iconSide)
        KeelDrawing.fillRoundedRect(circle, radius: Self.iconSide / 2, color: ink.withAlphaComponent(notice.tone == .info ? 0.12 : 0.24))
        KeelDrawing.drawSymbol(named: notice.symbolName, in: circle.insetBy(dx: 4.5, dy: 4.5), pointSize: 12, weight: .medium, color: ink)
        let width = bounds.width - Self.textStart - buttonRoom - bellWidth
        guard width > 8 else { return }
        func line(_ y: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: Self.textStart, y: y, width: width, height: height) }
        let middle = bounds.height / 2
        if !notice.text.isEmpty, !isInTwoLines {
            KeelTypography.drawSingleLine(notice.title, in: line(middle - 14.5, 15), font: titleFont, color: theme.text)
            let isTooLong = !notice.shorter.isEmpty && KeelTypography.measureSingleLine(notice.text, font: textFont).width > width
            KeelTypography.drawSingleLine(isTooLong ? notice.shorter : notice.text, in: line(middle + 0.5, 14), font: textFont, color: theme.text.withAlphaComponent(0.72))
        } else if isInTwoLines {
            let style = NSMutableParagraphStyle()
            (style.minimumLineHeight, style.maximumLineHeight) = (14, 14)
            let text = KeelTypography.withoutHidden(notice.spoken), place = line(middle - 14, 28)
            let looks: [NSAttributedString.Key: Any] = [.font: wholeFont, .foregroundColor: theme.text, .paragraphStyle: style]
            DrawnTextRecorder.note(DrawnText(
                text: text, availableSize: place.size,
                neededSize: (text as NSString).boundingRect(
                    with: CGSize(width: width, height: 400), options: .usesLineFragmentOrigin, attributes: looks
                ).size,
                isWrapped: true
            ))
            (text as NSString).draw(with: place, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: looks)
        } else {
            KeelTypography.drawSingleLine(notice.title, in: line(middle - 7.5, 15), font: wholeFont, color: theme.text)
        }
    }

    private func ground(_ tone: Notice.Tone) -> NSColor {
        let plain = theme.controlFill
        return switch tone {
        case .info, .good: theme.background.blended(withFraction: 0.13, of: theme.text) ?? plain
        case .warning: theme.background.blended(withFraction: 0.22, of: theme.warning) ?? plain
        case .error: theme.background.blended(withFraction: 0.24, of: theme.danger) ?? plain
        }
    }

    private func ink(_ tone: Notice.Tone) -> NSColor {
        switch tone {
        case .info: theme.text
        case .good: theme.baseGreen
        case .warning: theme.warning
        case .error: theme.danger
        }
    }

    // MARK: - Pointer and VoiceOver

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, notice != nil, share > 0.5 else { return nil }
        let place = convert(point, from: superview)
        guard bounds.contains(place), place.x < bounds.width - bellWidth || bellWidth < 20 else { return nil }
        return !button.isHidden && button.frame.contains(place) ? button : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard notice != nil else { return }
        isPointerOver = true
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isPointerOver else { return }
        isPointerOver = false
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard let notice, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onOpen?(notice)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let notice else { return false }
        onOpen?(notice)
        return true
    }

    override func accessibilityChildren() -> [Any]? { button.isHidden || notice == nil ? [] : [button] }

    /// VoiceOver says it: a warning at once, anything else when it has finished its sentence.
    func announce(_ notice: Notice) {
        guard let window else { return }
        let priority: NSAccessibilityPriorityLevel = notice.isGrave ? .high : .medium
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: notice.spoken, .priority: priority.rawValue
        ])
    }
}
