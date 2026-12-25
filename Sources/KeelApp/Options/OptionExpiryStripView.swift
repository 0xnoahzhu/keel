import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Horizontal expiration strip as one glass capsule with a gliding grey `KeelGlassLens` under the chosen expiry,
/// `←` / `→` window paging, DTE, `±$` expected move in Menlo, and earnings badge (`PLAN.md` A07, A153, `GLASS-ALL.md` §4).
@MainActor
public final class OptionExpiryStripView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public static let stripHeight: CGFloat = 38
    public static let chipHeight: CGFloat = 28
    public static let preferredChipWidth: CGFloat = 140
    public static let minimumChipWidth: CGFloat = 116
    public static let chipSpacing: CGFloat = 0
    private static let barInset: CGFloat = 2

    public var strip: OptionExpiryStrip {
        didSet {
            guard strip != oldValue else { return }
            syncArrowButtons()
            let layoutChanged = strip.chips.map(\.id) != oldValue.chips.map(\.id)
                || strip.chips.map(\.title) != oldValue.chips.map(\.title)
                || strip.chips.map(\.daysText) != oldValue.chips.map(\.daysText)
                || strip.chips.map(\.moveText) != oldValue.chips.map(\.moveText)
                || strip.chips.map(\.hasEarnings) != oldValue.chips.map(\.hasEarnings)
                || strip.canGoBack != oldValue.canGoBack
                || strip.canGoOn != oldValue.canGoOn
            if layoutChanged {
                needsLayout = true
            } else {
                refreshLiveChips(glide: true)
            }
        }
    }

    public var earningsBadgeText: String {
        didSet {
            guard earningsBadgeText != oldValue else { return }
            needsLayout = true
            wordsView.needsDisplay = true
        }
    }

    public var earlierExpiriesHelp: String {
        didSet { prevButton.toolTip = earlierExpiriesHelp }
    }

    public var laterExpiriesHelp: String {
        didSet { nextButton.toolTip = laterExpiriesHelp }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            prevButton.theme = theme
            nextButton.theme = theme
            bar.theme = theme
            bar.tint = theme.glassBar
            bar.plainFill = Self.plainBarFill()
            lens.theme = theme
            wordsView.needsDisplay = true
        }
    }

    public var onSelectExpiry: ((String) -> Void)?
    public var onScrollExpiries: ((Int) -> Void)?

    public let prevButton: KeelIconButton
    public let nextButton: KeelIconButton
    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = ExpiryStripPaintView()

    private struct ChipForm: Equatable {
        let padding: CGFloat
        let gap: CGFloat
        let showsDays: Bool
    }

    private var chipForm = ChipForm(padding: 8, gap: 4, showsDays: true)
    private var chipFrames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
    private var barFrame: CGRect = .zero
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var hoveredChipId: String?
    private var pressedChipId: String?
    private static let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
    private static let daysFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
    private static let moveFont = KeelTypography.figures(ofSize: 11, weight: .regular)
    private static let selectedMoveFont = KeelTypography.figures(ofSize: 11, weight: .semibold)
    private var badgeWidth: CGFloat { max(OptionsLook.tagHeight, OptionsLook.tagWidth(earningsBadgeText)) }

    private static func plainBarFill() -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
                .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
            return isDark ? KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.1) : KeelTheme.srgb(0x00, 0x00, 0x00, alpha: 0.06)
        }
    }

    /// The tag of the earnings stands at the right end of its chip.
    private func badgeRect(in chip: CGRect) -> CGRect {
        CGRect(
            x: chip.maxX - chipForm.padding - badgeWidth, y: chip.midY - OptionsLook.tagHeight * 0.5,
            width: badgeWidth, height: OptionsLook.tagHeight
        )
    }
    private var trackingAreaRef: NSTrackingArea?

    public init(
        strip: OptionExpiryStrip,
        earningsBadgeText: String = "E",
        earlierExpiriesHelp: String = "",
        laterExpiriesHelp: String = "",
        theme: KeelTheme = .default
    ) {
        self.strip = strip
        self.earningsBadgeText = earningsBadgeText
        self.earlierExpiriesHelp = earlierExpiriesHelp
        self.laterExpiriesHelp = laterExpiriesHelp
        self.theme = theme
        self.prevButton = KeelIconButton(
            symbolName: "chevron.left",
            accessibilityTitle: earlierExpiriesHelp,
            sizeStyle: .regular24,
            isEnabled: strip.canGoBack,
            theme: theme
        )
        self.nextButton = KeelIconButton(
            symbolName: "chevron.right",
            accessibilityTitle: laterExpiriesHelp,
            sizeStyle: .regular24,
            isEnabled: strip.canGoOn,
            theme: theme
        )
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)

        bar.plainFill = Self.plainBarFill()
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }

        prevButton.toolTip = earlierExpiriesHelp
        nextButton.toolTip = laterExpiriesHelp
        prevButton.onAction = { [weak self] in
            self?.onScrollExpiries?(-1)
        }
        nextButton.onAction = { [weak self] in
            self?.onScrollExpiries?(1)
        }

        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)
        addSubview(prevButton)
        addSubview(nextButton)
        syncArrowButtons()
        clipsToBounds = false

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.pressedChipId != nil || (clearHover && self.hoveredChipId != nil)
            self.pressedChipId = nil
            if clearHover {
                self.hoveredChipId = nil
                self.toolTip = nil
                self.hasPlacedLens = false
            }
            if changed { self.wordsView.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: Self.stripHeight)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !chipFrames.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    /// Returns the frame of a visible expiration chip in `OptionExpiryStripView` coordinates.
    public func chipFrame(forExpiryId id: String) -> CGRect? {
        chipFrames.first(where: { $0.id == id })?.frame
    }

    /// Programmatically activates an expiration chip if visible.
    @discardableResult
    public func selectChip(id: String) -> Bool {
        guard strip.chips.contains(where: { $0.id == id }) else { return false }
        onSelectExpiry?(id)
        return true
    }

    private var showsPagingArrows: Bool {
        strip.canGoBack || strip.canGoOn
    }

    private func syncArrowButtons() {
        let showArrows = showsPagingArrows
        prevButton.isHidden = !showArrows
        nextButton.isHidden = !showArrows
        prevButton.isEnabled = strip.canGoBack
        nextButton.isEnabled = strip.canGoOn
        prevButton.accessibilityTitle = earlierExpiriesHelp
        nextButton.accessibilityTitle = laterExpiriesHelp
    }

    override public func layout() {
        super.layout()
        let rect = bounds
        wordsView.frame = rect
        guard rect.width > 0, rect.height > 0 else {
            chipFrames = []
            barFrame = .zero
            bar.isHidden = true
            lens.isHidden = true
            wordsView.needsDisplay = true
            return
        }

        let padX: CGFloat = 12
        let cy = rect.height * 0.5
        let showArrows = showsPagingArrows
        let arrowW: CGFloat = 24

        var windowMinX = padX
        var windowMaxX = max(padX, rect.width - padX)

        if showArrows {
            let leadRect = CGRect(
                x: padX,
                y: cy - arrowW * 0.5,
                width: arrowW,
                height: arrowW
            )
            let trailRect = CGRect(
                x: rect.width - padX - arrowW,
                y: cy - arrowW * 0.5,
                width: arrowW,
                height: arrowW
            )
            prevButton.frame = leadRect
            nextButton.frame = trailRect
            windowMinX = padX + arrowW + 6
            windowMaxX = max(windowMinX, rect.width - padX - arrowW - 6)
        }

        let availableW = max(0, windowMaxX - windowMinX)
        let count = strip.chips.count
        guard count > 0, availableW > Self.barInset * 2 else {
            chipFrames = []
            barFrame = .zero
            bar.isHidden = true
            lens.isHidden = true
            wordsView.needsDisplay = true
            return
        }

        let titleFont = Self.titleFont, daysFont = Self.daysFont, moveFont = Self.selectedMoveFont

        /// What a chip needs with or without the days that are left, and with the room of the mark of the earnings.
        func width(_ chip: OptionExpiryChip, in form: ChipForm, withBadge: Bool) -> CGFloat {
            let titleW = KeelTypography.measureSingleLine(chip.title, font: titleFont).width
            let daysW = form.showsDays ? KeelTypography.measureSingleLine(chip.daysText, font: daysFont).width + form.gap : 0
            let moveW = KeelTypography.measureSingleLine(chip.moveText, font: moveFont).width
            return ceil(titleW + daysW + moveW + (withBadge ? badgeWidth + 5 : 0) + 2 * form.padding + form.gap)
        }

        // IBKR names the day of the earnings later: a chip has the place of their mark from the beginning, and none moves then (A117).
        // Names in other languages are longer: what is left goes to the days, and where they do not fit they go to the help text.
        let room = max(0, availableW - Self.barInset * 2)
        let short = ChipForm(padding: 6, gap: 3, showsDays: false)
        let forms = [
            ChipForm(padding: 8, gap: 4, showsDays: true),
            ChipForm(padding: 6, gap: 3, showsDays: true)
        ]
        let whole = strip.chips.map { width($0, in: forms[0], withBadge: true) }
        let base = strip.chips.map { width($0, in: short, withBadge: true) }
        let forDays = whole.reduce(0, +) - base.reduce(0, +)
        let left = room - base.reduce(0, +)
        let wanted = left >= forDays ? whole : left > 0 ? zip(base, whole).map { $0 + floor(($1 - $0) * left / forDays) } : base
        let needed = left > 0 ? wanted : strip.chips.map { width($0, in: short, withBadge: $0.hasEarnings) }

        var desiredWidths = wanted.map { max(Self.preferredChipWidth, $0) }
        let excessOverPreferred = desiredWidths.reduce(0, +) - room
        if excessOverPreferred > 0 {
            let minPreferred = wanted.map { max(Self.minimumChipWidth, $0) }
            let slack = zip(desiredWidths, minPreferred).map { max(0, $0 - $1) }
            let totalSlack = slack.reduce(0, +)
            if totalSlack > 0 {
                let share = min(1, excessOverPreferred / totalSlack)
                desiredWidths = zip(desiredWidths, slack).map { $0 - ceil($1 * share) }
            }
        }
        let excess = desiredWidths.reduce(0, +) - room
        if excess > 0 {
            // The smallest width is only for the look: it gives way before a word is cut off.
            let slack = zip(desiredWidths, needed).map { max(0, $0 - $1) }
            let totalSlack = slack.reduce(0, +)
            if totalSlack > 0 {
                let share = min(1, excess / totalSlack)
                desiredWidths = zip(desiredWidths, slack).map { $0 - ceil($1 * share) }
            }
        }
        func fits(_ form: ChipForm) -> [Bool] { zip(strip.chips, desiredWidths).map { width($0, in: form, withBadge: $0.hasEarnings) <= $1 } }
        chipForm = forms.first { fits($0).allSatisfy(\.self) } ?? (fits(forms[1]).contains(true) ? forms[1] : short)

        let chipY = (rect.height - Self.chipHeight) * 0.5
        var frames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
        frames.reserveCapacity(count)

        let innerMaxX = windowMaxX - Self.barInset
        var cursorX = windowMinX + Self.barInset
        for (idx, chip) in strip.chips.enumerated() {
            let w = desiredWidths[idx]
            if cursorX + w > innerMaxX + 1 && !frames.isEmpty { break }
            let clampedW = min(w, max(48, innerMaxX - cursorX))
            frames.append((chip.id, CGRect(x: cursorX, y: chipY, width: clampedW, height: Self.chipHeight), chip))
            cursorX += clampedW
        }
        chipFrames = frames

        if let first = frames.first, let last = frames.last {
            barFrame = CGRect(
                x: first.frame.minX - Self.barInset,
                y: chipY,
                width: (last.frame.maxX - first.frame.minX) + Self.barInset * 2,
                height: Self.chipHeight
            )
            bar.isHidden = false
            if bar.frame != barFrame { bar.frame = barFrame }
        } else {
            barFrame = .zero
            bar.isHidden = true
        }
        syncLens(glide: false)
        wordsView.needsDisplay = true
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func accessibilityChildren() -> [Any]? {
        var children: [Any] = []
        if !prevButton.isHidden { children.append(prevButton) }
        for (id, frame, chip) in chipFrames {
            let words = [chip.title, chip.daysText, chip.moveText, chip.kindText, chip.help, chip.earningsHelp ?? ""].filter { !$0.isEmpty }
            children.append(PageAccessibilityElement.make(
                label: words.spokenList(), rect: frame, in: self, isSelected: chip.isSelected
            ) { [weak self] in self?.onSelectExpiry?(id) })
        }
        if !nextButton.isHidden { children.append(nextButton) }
        return children
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? OptionExpiryStripView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) { return el }
        }
        return nil
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        if hit?.id != hoveredChipId {
            hoveredChipId = hit?.id
            wordsView.needsDisplay = true
        }
        guard let hit else { return toolTip = nil }
        let chip = hit.chip
        if let earnings = chip.earningsHelp, chip.hasEarnings, badgeRect(in: hit.frame).contains(pt) {
            toolTip = earnings
        } else {
            toolTip = chip.kindText.isEmpty ? chip.help : "\(chip.kindText) \u{00B7} \(chip.help)"
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredChipId != nil {
            hoveredChipId = nil
            toolTip = nil
            wordsView.needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = chipFrames.first(where: { $0.frame.contains(pt) }) {
            pressedChipId = hit.id
            hoveredChipId = hit.id
            wordsView.needsDisplay = true
        } else {
            super.mouseDown(with: event)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        guard let pressedChipId else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let overPressed = chipFrames.first(where: { $0.id == pressedChipId })?.frame.contains(pt) == true
        let nextHover = overPressed ? pressedChipId : nil
        if nextHover != hoveredChipId {
            hoveredChipId = nextHover
            wordsView.needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard let pressed = pressedChipId else { return }
        pressedChipId = nil
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        hoveredChipId = hit?.id
        wordsView.needsDisplay = true
        if hit?.id == pressed, !isHiddenOrHasHiddenAncestor {
            onSelectExpiry?(pressed)
        }
    }

    private func refreshLiveChips(glide: Bool) {
        let liveChipsById = Dictionary(strip.chips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        chipFrames = chipFrames.map { entry in
            (id: entry.id, frame: entry.frame, chip: liveChipsById[entry.id] ?? entry.chip)
        }
        syncLens(glide: glide)
        wordsView.needsDisplay = true
    }

    private func syncLens(glide shouldGlide: Bool) {
        guard let selected = chipFrames.first(where: { $0.chip.isSelected }),
              let first = chipFrames.first, let last = chipFrames.last,
              selected.frame.width > 0, selected.frame.height > Self.barInset * 2 else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let lensRect = selected.frame.insetBy(dx: 0, dy: Self.barInset)
        let place = KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width)
        let rowChanged = abs(lastRowMetrics.y - lensRect.minY) > 0.25 || abs(lastRowMetrics.height - lensRect.height) > 0.25
        let canGlide = shouldGlide && !rowChanged && hasPlacedLens
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen
        if canGlide {
            lens.glide(to: place, low: first.frame.minX, high: last.frame.maxX)
        } else {
            lastRowMetrics = (lensRect.minY, lensRect.height)
            lens.put(place, y: lensRect.minY, height: lensRect.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func drawWords() {
        guard !chipFrames.isEmpty else { return }

        // Hairlines between adjacent non-selected chips inside the one glass capsule (`GLASS-ALL.md` §4).
        if chipFrames.count > 1 {
            let lineH: CGFloat = 14
            let lineY = barFrame.midY - lineH * 0.5
            for idx in 0..<(chipFrames.count - 1) {
                if !chipFrames[idx].chip.isSelected && !chipFrames[idx + 1].chip.isSelected {
                    theme.glassDivider.setFill()
                    CGRect(x: chipFrames[idx].frame.maxX - 0.5, y: lineY, width: 1, height: lineH).fill()
                }
            }
        }

        let titleFont = Self.titleFont
        let daysFont = Self.daysFont

        for entry in chipFrames {
            let r = entry.frame
            let chip = entry.chip
            let pillRect = r.insetBy(dx: 0, dy: Self.barInset)
            let radius = pillRect.height * 0.5
            let isHovered = hoveredChipId == entry.id
            let isPressed = pressedChipId == entry.id && isHovered

            if !theme.isWindowInactive, isHovered || isPressed {
                let glow = isPressed ? theme.glassPress : theme.glassGlow
                KeelDrawing.fillRoundedRect(pillRect, radius: radius, color: glow)
            }
            if chip.isSelected, theme.increaseContrast, let edge = theme.controlEdge {
                KeelDrawing.strokeRoundedRect(pillRect, radius: radius, lineWidth: 1, color: edge)
            }

            let primaryInk = theme.glassInk
            let moveInk = theme.glassInk
            let secondaryInk = theme.glassSecondaryInk
            let moveFont = chip.isSelected ? Self.selectedMoveFont : Self.moveFont

            var leftX = r.minX + chipForm.padding
            var rightX = r.maxX - chipForm.padding

            if chip.hasEarnings {
                let badgeRect = badgeRect(in: r)
                OptionsLook.drawTag(earningsBadgeText, in: badgeRect, fill: theme.warningSoft, ink: theme.warning)
                rightX = badgeRect.minX - 5
            }

            let moveW = KeelTypography.measureSingleLine(chip.moveText, font: moveFont).width
            let moveRect = CGRect(x: max(leftX, rightX - moveW), y: r.minY, width: moveW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.moveText,
                in: moveRect,
                font: moveFont,
                color: moveInk,
                alignment: .right
            )
            rightX = moveRect.minX - chipForm.gap

            let titleW = min(max(0, rightX - leftX), KeelTypography.measureSingleLine(chip.title, font: titleFont).width)
            let titleRect = CGRect(x: leftX, y: r.minY, width: titleW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.title,
                in: titleRect,
                font: titleFont,
                color: primaryInk,
                alignment: .left
            )
            leftX += titleW + chipForm.gap

            // Beside the mark of the earnings the days can be too much: then this chip alone goes without them.
            if chipForm.showsDays, rightX - leftX >= KeelTypography.measureSingleLine(chip.daysText, font: daysFont).width {
                let daysRect = CGRect(x: leftX, y: r.minY, width: rightX - leftX, height: r.height)
                KeelTypography.drawSingleLine(
                    chip.daysText,
                    in: daysRect,
                    font: daysFont,
                    color: secondaryInk,
                    alignment: .left
                )
            }
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Capsule bar, grey lens, and chip labels draw via `bar`, `lens`, and `wordsView`.
    }
}

@MainActor
private final class ExpiryStripPaintView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        onDraw?(bounds)
    }
}
