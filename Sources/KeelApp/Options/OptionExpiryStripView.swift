import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Horizontal expiration chip bar with `←` / `→` window paging, DTE, `±$` expected move, and earnings badge (`PLAN.md` A07, `options.html` `.op-chips`).
@MainActor
public final class OptionExpiryStripView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public static let stripHeight: CGFloat = 34
    public static let chipHeight: CGFloat = 24
    public static let minimumChipWidth: CGFloat = 126
    public static let chipSpacing: CGFloat = 6

    public var strip: OptionExpiryStrip {
        didSet {
            guard strip != oldValue else { return }
            syncArrowButtons()
            if strip.chips.map(\.id) != oldValue.chips.map(\.id)
                || strip.chips.map(\.title) != oldValue.chips.map(\.title)
                || strip.chips.map(\.daysText) != oldValue.chips.map(\.daysText)
                || strip.chips.map(\.moveText) != oldValue.chips.map(\.moveText)
                || strip.chips.map(\.hasEarnings) != oldValue.chips.map(\.hasEarnings)
                || strip.canGoBack != oldValue.canGoBack
                || strip.canGoOn != oldValue.canGoOn {
                needsLayout = true
            } else {
                syncChipBodies()
            }
        }
    }

    public var earningsBadgeText: String {
        didSet {
            guard earningsBadgeText != oldValue else { return }
            syncChipBodies()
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
            syncChipBodies()
        }
    }

    public var onSelectExpiry: ((String) -> Void)?
    public var onScrollExpiries: ((Int) -> Void)?

    public let prevButton: KeelIconButton
    public let nextButton: KeelIconButton

    private struct ChipForm: Equatable {
        let padding: CGFloat
        let gap: CGFloat
        let showsDays: Bool
    }

    private struct ChipVisualKey: Equatable {
        let title: String
        let daysText: String
        let moveText: String
        let hasEarnings: Bool
        let earningsBadgeText: String
        let isSelected: Bool
        let isHovered: Bool
        let isPressed: Bool
        let form: ChipForm
        let theme: KeelTheme
    }

    private var chipForm = ChipForm(padding: 6, gap: 4, showsDays: true)
    private var chipFrames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
    private(set) var chipBodies: [String: KeelGlassBody] = [:]
    private var chipVisualKeys: [String: ChipVisualKey] = [:]
    private var hoveredChipId: String?
    private var pressedChipId: String?
    private static let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
    private static let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
    private var badgeWidth: CGFloat { max(OptionsLook.tagHeight, OptionsLook.tagWidth(earningsBadgeText)) }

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
            sizeStyle: .compact20,
            isEnabled: strip.canGoBack,
            theme: theme
        )
        self.nextButton = KeelIconButton(
            symbolName: "chevron.right",
            accessibilityTitle: laterExpiriesHelp,
            sizeStyle: .compact20,
            isEnabled: strip.canGoOn,
            theme: theme
        )
        super.init(frame: .zero)

        prevButton.toolTip = earlierExpiriesHelp
        nextButton.toolTip = laterExpiriesHelp
        prevButton.onAction = { [weak self] in
            self?.onScrollExpiries?(-1)
        }
        nextButton.onAction = { [weak self] in
            self?.onScrollExpiries?(1)
        }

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
            }
            if changed { self.syncChipBodies() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: Self.stripHeight)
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
        guard rect.width > 0, rect.height > 0 else {
            chipFrames = []
            syncChipBodies()
            return
        }

        let padX: CGFloat = 12
        let cy = rect.height * 0.5
        let showArrows = showsPagingArrows
        let arrowW: CGFloat = 20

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
        guard count > 0, availableW > 0 else {
            chipFrames = []
            syncChipBodies()
            return
        }

        let titleFont = Self.titleFont, subFont = Self.subFont

        /// What a chip needs with or without the days that are left, and with the room of the mark of the earnings.
        func width(_ chip: OptionExpiryChip, in form: ChipForm, withBadge: Bool) -> CGFloat {
            let titleW = KeelTypography.measureSingleLine(chip.title, font: titleFont).width
            let daysW = form.showsDays ? KeelTypography.measureSingleLine(chip.daysText, font: subFont).width + form.gap : 0
            let moveW = KeelTypography.measureSingleLine(chip.moveText, font: subFont).width
            return ceil(titleW + daysW + moveW + (withBadge ? badgeWidth + 5 : 0) + 2 * form.padding + form.gap)
        }

        // IBKR names the day of the earnings later: a chip has the place of their mark from the beginning, and none moves then (A117).
        // Names in other languages are longer: what is left goes to the days, and where they do not fit they go to the help text.
        let room = availableW - Self.chipSpacing * CGFloat(max(0, count - 1))
        let short = ChipForm(padding: 6, gap: 4, showsDays: false)
        let forms = [ChipForm(padding: 6, gap: 4, showsDays: true), ChipForm(padding: 5, gap: 3, showsDays: true)]
        let whole = strip.chips.map { width($0, in: forms[0], withBadge: true) }, base = strip.chips.map { width($0, in: short, withBadge: true) }
        let forDays = whole.reduce(0, +) - base.reduce(0, +), left = room - base.reduce(0, +)
        let wanted = left >= forDays ? whole : left > 0 ? zip(base, whole).map { $0 + floor(($1 - $0) * left / forDays) } : base
        let needed = left > 0 ? wanted : strip.chips.map { width($0, in: short, withBadge: $0.hasEarnings) }
        var desiredWidths = wanted.map { max(Self.minimumChipWidth, $0) }
        let excess = desiredWidths.reduce(0, +) - room
        if excess > 0 {
            // The smallest width is only for the look: it gives way before a word is cut off.
            let slack = zip(desiredWidths, needed).map { $0 - $1 }
            let share = min(1, excess / max(1, slack.reduce(0, +)))
            desiredWidths = zip(desiredWidths, slack).map { $0 - ceil($1 * share) }
        }
        func fits(_ form: ChipForm) -> [Bool] { zip(strip.chips, desiredWidths).map { width($0, in: form, withBadge: $0.hasEarnings) <= $1 } }
        chipForm = forms.first { fits($0).allSatisfy(\.self) } ?? (fits(forms[1]).contains(true) ? forms[1] : short)

        let chipY = (rect.height - Self.chipHeight) * 0.5
        var frames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
        frames.reserveCapacity(count)

        var cursorX = windowMinX
        for (idx, chip) in strip.chips.enumerated() {
            let w = desiredWidths[idx]
            if cursorX + w > windowMaxX + 1 && !frames.isEmpty { break }
            let clampedW = min(w, max(48, windowMaxX - cursorX))
            frames.append((chip.id, CGRect(x: cursorX, y: chipY, width: clampedW, height: Self.chipHeight), chip))
            cursorX += clampedW + Self.chipSpacing
        }
        chipFrames = frames
        syncChipBodies()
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
            syncChipBodies()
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
            syncChipBodies()
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = chipFrames.first(where: { $0.frame.contains(pt) }) {
            pressedChipId = hit.id
            hoveredChipId = hit.id
            syncChipBodies()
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
            syncChipBodies()
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard let pressed = pressedChipId else { return }
        pressedChipId = nil
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        hoveredChipId = hit?.id
        syncChipBodies()
        if hit?.id == pressed, !isHiddenOrHasHiddenAncestor {
            onSelectExpiry?(pressed)
        }
    }

    private func syncChipBodies() {
        let liveChipsById = Dictionary(strip.chips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updatedFrames = chipFrames.map { entry in
            (id: entry.id, frame: entry.frame, chip: liveChipsById[entry.id] ?? entry.chip)
        }
        chipFrames = updatedFrames

        let wantedIds = Set(updatedFrames.map(\.id))
        for (id, body) in chipBodies where !wantedIds.contains(id) {
            body.removeFromSuperview()
            chipBodies[id] = nil
            chipVisualKeys[id] = nil
        }

        for entry in updatedFrames {
            let chip = entry.chip
            let body: KeelGlassBody
            let isNew: Bool
            if let existing = chipBodies[entry.id] {
                body = existing
                isNew = false
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let chipId = entry.id
                created.frame = entry.frame
                created.onDraw = { [weak self] localRect in self?.drawChip(id: chipId, in: localRect) }
                addSubview(created)
                chipBodies[entry.id] = created
                body = created
                isNew = true
            }

            if isNew || body.frame != entry.frame {
                body.frame = entry.frame
            }

            let key = ChipVisualKey(
                title: chip.title,
                daysText: chip.daysText,
                moveText: chip.moveText,
                hasEarnings: chip.hasEarnings,
                earningsBadgeText: earningsBadgeText,
                isSelected: chip.isSelected,
                isHovered: hoveredChipId == entry.id,
                isPressed: pressedChipId == entry.id && hoveredChipId == entry.id,
                form: chipForm,
                theme: theme
            )
            if isNew || chipVisualKeys[entry.id] != key {
                chipVisualKeys[entry.id] = key
                body.theme = theme
                body.isUsable = true
                if chip.isSelected {
                    body.isFlat = theme.isWindowInactive
                    body.tint = theme.isWindowInactive ? nil : theme.tint
                    body.plainFill = theme.isWindowInactive ? theme.tint : nil
                } else {
                    body.isFlat = false
                    body.tint = nil
                    body.plainFill = nil
                }
                body.needsDisplay = true
            }
        }
    }

    private func drawChip(id: String, in r: CGRect) {
        guard r.width > 0, r.height > 0,
              let chip = chipFrames.first(where: { $0.id == id })?.chip else { return }
        let radius = r.height * 0.5
        let isHovered = hoveredChipId == id
        let isPressed = pressedChipId == id && isHovered
        let isPlain = chipBodies[id]?.isPlain == true

        if !theme.isWindowInactive, isHovered || isPressed {
            let glow: NSColor
            if chip.isSelected {
                glow = isPressed ? theme.glassPressOnTint : theme.glassGlowOnTint
            } else {
                glow = (isPressed && isPlain) ? theme.glassPress : theme.glassGlow
            }
            KeelDrawing.fillRoundedRect(r, radius: radius, color: glow)
        }

        let titleFont = Self.titleFont, subFont = Self.subFont
        let primaryInk = chip.isSelected ? theme.onTint : theme.glassInk
        let smallOnTint = theme.isWindowInactive ? theme.onTint : theme.onTint.withAlphaComponent(0.92)
        let moveInk = chip.isSelected ? smallOnTint : theme.glassInk
        let secondaryInk = chip.isSelected ? smallOnTint : theme.glassSecondaryInk

        var leftX = r.minX + chipForm.padding
        var rightX = r.maxX - chipForm.padding

        if chip.hasEarnings {
            let badgeRect = badgeRect(in: r)
            if chip.isSelected {
                OptionsLook.drawTag(earningsBadgeText, in: badgeRect, fill: theme.onTint.withAlphaComponent(0.22), ink: theme.onTint)
            } else {
                OptionsLook.drawTag(earningsBadgeText, in: badgeRect, fill: theme.warningSoft, ink: theme.warning)
            }
            rightX = badgeRect.minX - 5
        }

        let moveW = KeelTypography.measureSingleLine(chip.moveText, font: subFont).width
        let moveRect = CGRect(x: max(leftX, rightX - moveW), y: r.minY, width: moveW, height: r.height)
        KeelTypography.drawSingleLine(
            chip.moveText,
            in: moveRect,
            font: subFont,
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
        if chipForm.showsDays, rightX - leftX >= KeelTypography.measureSingleLine(chip.daysText, font: subFont).width {
            let daysRect = CGRect(x: leftX, y: r.minY, width: rightX - leftX, height: r.height)
            KeelTypography.drawSingleLine(
                chip.daysText,
                in: daysRect,
                font: subFont,
                color: secondaryInk,
                alignment: .left
            )
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Expiry chips draw on their own `KeelGlassBody` subviews.
    }
}
