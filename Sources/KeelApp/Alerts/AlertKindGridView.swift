import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Alert me when`: every kind of alert at once, in labelled groups. Two kinds that belong together, such as rises and falls,
/// are joined into one glass capsule with two halves (`ALERTS2.md`, `A143`); when a pair breaks onto two lines in a narrow window
/// each half becomes a glass capsule of its own.
@MainActor
final class AlertKindGridView: AlertsSurfaceView, KeelAccessibilityHitContainer {
    static let labelWidth: CGFloat = 78
    static let labelGap: CGFloat = 8
    private static let buttonHeight: CGFloat = 22
    private static let rowGap: CGFloat = 5
    private static let stackedTwinGap: CGFloat = 3
    private static let cellGap = CGSize(width: 7, height: 5)
    private static let topPadding: CGFloat = 6
    private static let bottomPadding: CGFloat = 10

    var onChoose: ((AlertKindId) -> Void)?

    private(set) var rows: [AlertKindRow] = []
    private var labels: [AlertGroupId: AlertsTextView] = [:]
    private var buttons: [AlertKindId: AlertKindButtonView] = [:]
    /// One `KeelGlassBody` per side-by-side pair (keyed by the pair's leading `AlertKindId`).
    private(set) var pairBodies: [AlertKindId: KeelGlassBody] = [:]
    private var pairMembers: [AlertKindId: (left: AlertKindButtonView, right: AlertKindButtonView)] = [:]
    private var hoveredPairedKind: AlertKindId?
    private var pressedPairedKind: AlertKindId?
    private var trackingAreaRef: NSTrackingArea?

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            for label in labels.values { label.theme = theme }
            for button in buttons.values { button.theme = theme }
            for (key, body) in pairBodies { syncPairBody(key: key, body: body) }
        }
    }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let prevPress = self.pressedPairedKind
            let prevHover = self.hoveredPairedKind
            self.pressedPairedKind = nil
            if clearHover { self.hoveredPairedKind = nil }
            if prevPress != nil || (clearHover && prevHover != nil) {
                self.redrawPairContaining(prevPress)
                self.redrawPairContaining(prevHover)
            }
        }
    }

    func show(_ next: [AlertKindRow]) {
        guard next != rows else { return }
        rows = next
        let shownKinds = Set(next.flatMap { $0.cells.flatMap { $0.map(\.id) } })
        for (id, button) in buttons where !shownKinds.contains(id) {
            button.removeFromSuperview()
            buttons[id] = nil
        }
        let shownGroups = Set(next.map(\.id))
        for (id, label) in labels where !shownGroups.contains(id) {
            label.removeFromSuperview()
            labels[id] = nil
        }
        for row in next {
            label(for: row.id).text = row.title
            for cell in row.cells {
                for (index, item) in cell.enumerated() {
                    let button = button(for: item.id)
                    button.item = item
                    button.joinsPrevious = index > 0
                    button.joinsNext = index < cell.count - 1
                }
            }
        }
        for (key, body) in pairBodies { syncPairBody(key: key, body: body) }
        needsLayout = true
    }

    /// The view of one kind, for tests.
    func buttonView(_ id: AlertKindId) -> AlertKindButtonView? { buttons[id] }

    private func label(for id: AlertGroupId) -> AlertsTextView {
        if let known = labels[id] { return known }
        let label = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, wraps: true, theme: theme)
        labels[id] = label
        addSubview(label)
        return label
    }

    private func button(for id: AlertKindId) -> AlertKindButtonView {
        if let known = buttons[id] { return known }
        let button = AlertKindButtonView(theme: theme)
        button.onPress = { [weak self] in self?.onChoose?(id) }
        buttons[id] = button
        addSubview(button)
        return button
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = []
        for row in rows {
            if let label = labels[row.id] { children.append(label) }
            for cell in row.cells {
                for item in cell {
                    guard let button = buttons[item.id] else { continue }
                    if button.showsOwnGlass {
                        children.append(button)
                    } else {
                        children.append(KeelChoiceElement.make(
                            label: item.title,
                            help: item.tooltip,
                            role: .radioButton,
                            rect: button.frame,
                            in: self,
                            isSelected: item.isSelected,
                            isEnabled: item.isEnabled
                        ) { [weak button] in
                            _ = button?.press()
                        })
                    }
                }
            }
        }
        return children
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? AlertKindGridView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) {
                return el
            }
            if let view = kid as? NSView,
               let win = view.window,
               win.convertToScreen(view.convert(view.bounds, to: nil)).contains(screenPoint) {
                return view
            }
        }
        return nil
    }

    // MARK: Pointer Routing for Joined Pairs

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func pairedButton(at point: CGPoint) -> (pairKey: AlertKindId, button: AlertKindButtonView)? {
        for (key, pair) in pairMembers {
            if pair.left.frame.contains(point) { return (key, pair.left) }
            if pair.right.frame.contains(point) { return (key, pair.right) }
        }
        return nil
    }

    private func redrawPairContaining(_ kind: AlertKindId?) {
        guard let kind else { return }
        for (key, pair) in pairMembers where pair.left.item?.id == kind || pair.right.item?.id == kind {
            pairBodies[key]?.needsDisplay = true
            return
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = pairedButton(at: pt)
        let nextId = hit?.button.item?.id
        if nextId != hoveredPairedKind {
            let prev = hoveredPairedKind
            hoveredPairedKind = nextId
            redrawPairContaining(prev)
            redrawPairContaining(nextId)
        }
        toolTip = hit?.button.item?.tooltip
    }

    override func mouseExited(with event: NSEvent) {
        if let prev = hoveredPairedKind {
            hoveredPairedKind = nil
            redrawPairContaining(prev)
        }
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = pairedButton(at: pt), hit.button.item?.isEnabled == true else {
            super.mouseDown(with: event)
            return
        }
        let id = hit.button.item?.id
        hoveredPairedKind = id
        pressedPairedKind = id
        pairBodies[hit.pairKey]?.needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed = pressedPairedKind else {
            super.mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let hit = pairedButton(at: pt)
        let nextHover: AlertKindId? = (hit?.button.item?.id == pressed) ? pressed : nil
        if nextHover != hoveredPairedKind {
            hoveredPairedKind = nextHover
            redrawPairContaining(pressed)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedPairedKind else {
            super.mouseUp(with: event)
            return
        }
        pressedPairedKind = nil
        let pt = convert(event.locationInWindow, from: nil)
        let hit = pairedButton(at: pt)
        hoveredPairedKind = hit?.button.item?.id
        redrawPairContaining(pressed)
        if hit?.button.item?.id == pressed, !isHiddenOrHasHiddenAncestor {
            _ = hit?.button.press()
        }
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width, commitPairs: false) { _, _ in }
    }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width, commitPairs: true) { view, frame in
            view.frame = frame
        }
    }

    /// Walks the groups: their buttons run on and wrap into the next line where the width ends.
    private func arrange(width: CGFloat, commitPairs: Bool, place: (NSView, CGRect) -> Void) -> CGFloat {
        let left = Self.labelWidth + Self.labelGap
        var top = Self.topPadding
        var activePairs: [(key: AlertKindId, frame: CGRect, left: AlertKindButtonView, right: AlertKindButtonView)] = []

        for (rowIndex, row) in rows.enumerated() {
            if rowIndex > 0 { top += Self.rowGap }
            var labelBottom = top
            if let label = labels[row.id] {
                let labelHeight = label.height(forWidth: Self.labelWidth)
                place(label, CGRect(x: 0, y: top + 4, width: Self.labelWidth, height: labelHeight))
                labelBottom += 4 + labelHeight
            }
            var x = left
            for cell in row.cells {
                let members = cell.compactMap { buttons[$0.id] }
                let widths = members.map(\.fittingWidth)
                let cellWidth = widths.reduce(0, +)
                if x > left, x + cellWidth > width {
                    x = left
                    top += Self.buttonHeight + Self.cellGap.height
                }
                // A pair that is wider than the whole line: its two buttons stand under one another, each its own capsule.
                guard members.count == 1 || left + cellWidth <= width else {
                    for (index, member) in members.enumerated() {
                        if index > 0 { top += Self.buttonHeight + Self.stackedTwinGap }
                        if commitPairs {
                            member.stacks = true
                            member.showsOwnGlass = true
                            member.pairGlassBody = nil
                        }
                        place(member, CGRect(x: left, y: top, width: min(widths[index], width - left), height: Self.buttonHeight))
                    }
                    x = width
                    continue
                }
                if members.count == 2, let leadId = cell.first?.id {
                    let pairRect = CGRect(x: x, y: top, width: cellWidth, height: Self.buttonHeight)
                    if commitPairs {
                        members[0].stacks = false
                        members[1].stacks = false
                        members[0].showsOwnGlass = false
                        members[1].showsOwnGlass = false
                        activePairs.append((leadId, pairRect, members[0], members[1]))
                    }
                    place(members[0], CGRect(x: x, y: top, width: widths[0], height: Self.buttonHeight))
                    place(members[1], CGRect(x: x + widths[0], y: top, width: widths[1], height: Self.buttonHeight))
                    x += cellWidth + Self.cellGap.width
                } else {
                    for (member, memberWidth) in zip(members, widths) {
                        if commitPairs {
                            member.stacks = false
                            member.showsOwnGlass = true
                            member.pairGlassBody = nil
                        }
                        place(member, CGRect(x: x, y: top, width: memberWidth, height: Self.buttonHeight))
                        x += memberWidth + Self.cellGap.width
                    }
                }
            }
            top = max(top + Self.buttonHeight, labelBottom)
        }

        if commitPairs {
            syncPairs(activePairs)
        }
        return top + Self.bottomPadding
    }

    private func syncPairs(_ activePairs: [(key: AlertKindId, frame: CGRect, left: AlertKindButtonView, right: AlertKindButtonView)]) {
        let wanted = Set(activePairs.map(\.key))
        for (key, body) in pairBodies where !wanted.contains(key) {
            body.removeFromSuperview()
            pairBodies[key] = nil
            pairMembers[key] = nil
        }

        for entry in activePairs {
            pairMembers[entry.key] = (entry.left, entry.right)
            let body: KeelGlassBody
            if let existing = pairBodies[entry.key] {
                body = existing
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let key = entry.key
                created.frame = entry.frame
                created.onDraw = { [weak self] rect in self?.drawPair(key: key, in: rect) }
                addSubview(created)
                pairBodies[entry.key] = created
                body = created
            }
            entry.left.pairGlassBody = body
            entry.right.pairGlassBody = body
            if body.frame != entry.frame { body.frame = entry.frame }
            syncPairBody(key: entry.key, body: body)
        }
    }

    private func syncPairBody(key: AlertKindId, body: KeelGlassBody) {
        guard let pair = pairMembers[key] else { return }
        let anyEnabled = (pair.left.item?.isEnabled == true) || (pair.right.item?.isEnabled == true)
        body.theme = theme
        body.isUsable = anyEnabled
        body.isFlat = false
        body.tint = nil
        body.plainFill = anyEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
        body.needsDisplay = true
    }

    private func drawPair(key: AlertKindId, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let pair = pairMembers[key], let body = pairBodies[key] else { return }
        let leftW = pair.left.frame.width
        let leftRect = CGRect(x: 0, y: 0, width: leftW, height: rect.height)
        let rightRect = CGRect(x: leftW, y: 0, width: max(0, rect.width - leftW), height: rect.height)

        let leftSelected = pair.left.item?.isSelected == true
        let rightSelected = pair.right.item?.isSelected == true

        // 1 pt hairline in `glassDivider`, 5 pt shorter above and below, omitted while either half is chosen.
        if !leftSelected && !rightSelected {
            theme.glassDivider.setFill()
            CGRect(x: leftW - 0.5, y: 5, width: 1, height: max(0, rect.height - 10)).fill()
        }

        for (button, halfRect) in [(pair.left, leftRect), (pair.right, rightRect)] {
            guard let item = button.item else { continue }
            let pillRect = halfRect.insetBy(dx: 2, dy: 2)
            let pillRadius = pillRect.height * 0.5
            let isHovered = hoveredPairedKind == item.id
            let isPressed = pressedPairedKind == item.id && isHovered

            if item.isSelected {
                KeelDrawing.fillRoundedRect(pillRect, radius: pillRadius, color: theme.tint)
                if !theme.isWindowInactive, isHovered || isPressed {
                    let glow = isPressed ? theme.glassPressOnTint : theme.glassGlowOnTint
                    KeelDrawing.fillRoundedRect(pillRect, radius: pillRadius, color: glow)
                }
            } else if item.isEnabled, !theme.isWindowInactive, isHovered || isPressed {
                let glow = (isPressed && body.isPlain) ? theme.glassPress : theme.glassGlow
                KeelDrawing.fillRoundedRect(pillRect, radius: pillRadius, color: glow)
            }

            let ink: NSColor
            if !item.isEnabled {
                ink = theme.faint.faded(by: 0.6)
            } else if item.isSelected {
                ink = theme.onTint
            } else {
                ink = theme.glassInk
            }
            KeelTypography.drawSingleLine(
                item.title,
                in: halfRect.insetBy(dx: 4, dy: 0),
                font: button.titleFont,
                color: ink,
                alignment: .center
            )
        }
    }
}

/// One kind of the grid (`A143`: standalone capsule `KeelGlassBody`, or half of a joined pair `KeelGlassBody`).
@MainActor
final class AlertKindButtonView: AlertsSurfaceView {
    let glassBody: KeelGlassBody
    /// When this kind stands side-by-side with its twin, points to the pair's shared `KeelGlassBody`.
    weak var pairGlassBody: KeelGlassBody?

    /// The `KeelGlassBody` currently carrying this button (either the pair's shared capsule or its own).
    var activeGlassBody: KeelGlassBody { pairGlassBody ?? glassBody }

    var showsOwnGlass: Bool = true {
        didSet {
            guard showsOwnGlass != oldValue else { return }
            glassBody.isHidden = !showsOwnGlass
            if showsOwnGlass { syncGlassBody() }
        }
    }

    var item: AlertKindButton? {
        didSet {
            guard item != oldValue, let item else { return }
            toolTip = item.tooltip
            setAccessibilityLabel(item.title)
            setAccessibilityValue(item.isSelected ? 1 : 0)
            setAccessibilityEnabled(item.isEnabled)
            setAccessibilityHelp(item.tooltip)
            syncGlassBody()
            pairGlassBody?.needsDisplay = true
        }
    }

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBody()
        }
    }

    var joinsPrevious = false
    var joinsNext = false
    /// It stands above or below its twin and not beside it.
    var stacks = false
    var onPress: (() -> Void)?

    private var isHovered = false { didSet { if isHovered != oldValue { glassBody.needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { glassBody.needsDisplay = true } } }

    override init(theme: KeelTheme) {
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        glassBody.onDraw = { [weak self] rect in self?.drawContent(in: rect) }
        addSubview(glassBody)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.isPressed = false
            if clearHover { self.isHovered = false }
        }
        syncGlassBody()
    }

    override func accessibilityChildren() -> [Any]? { [] }

    override func hitTest(_ point: NSPoint) -> NSView? {
        showsOwnGlass ? super.hitTest(point) : nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    override func layout() {
        super.layout()
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    var titleFont: NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: item?.isSelected == true ? .semibold : .regular)
    }

    var fittingWidth: CGFloat {
        ceil(KeelTypography.measureSingleLine(item?.title ?? "", font: titleFont).width) + 18
    }

    @discardableResult
    func press() -> Bool {
        guard item?.isEnabled == true else { return false }
        onPress?()
        return true
    }

    override func accessibilityPerformPress() -> Bool { press() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        guard showsOwnGlass else { return }
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        guard showsOwnGlass else { return }
        isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        guard showsOwnGlass else { super.mouseDown(with: event); return }
        guard item?.isEnabled == true else { return }
        isHovered = true
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard showsOwnGlass, isPressed else { return }
        isHovered = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard showsOwnGlass else { return }
        let wasPressed = isPressed
        isPressed = false
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isHovered = inside
        if wasPressed, inside, !isHiddenOrHasHiddenAncestor {
            _ = press()
        }
    }

    private func syncGlassBody() {
        guard showsOwnGlass else { return }
        let enabled = item?.isEnabled ?? true
        let selected = item?.isSelected ?? false
        glassBody.theme = theme
        glassBody.isUsable = enabled
        if !enabled {
            glassBody.isFlat = false
            glassBody.tint = nil
            glassBody.plainFill = theme.controlSubtleFill.faded(by: 0.6)
        } else if selected {
            glassBody.isFlat = theme.isWindowInactive
            glassBody.tint = theme.isWindowInactive ? nil : theme.tint
            glassBody.plainFill = theme.isWindowInactive ? theme.tint : nil
        } else {
            glassBody.isFlat = false
            glassBody.tint = nil
            glassBody.plainFill = nil
        }
        glassBody.needsDisplay = true
    }

    private func drawContent(in rect: CGRect) {
        guard showsOwnGlass, let item, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if item.isEnabled, !theme.isWindowInactive, isHovered || isPressed {
            let glow: NSColor
            if item.isSelected {
                glow = (isPressed && isHovered) ? theme.glassPressOnTint : theme.glassGlowOnTint
            } else {
                glow = (isPressed && isHovered && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
            }
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        let ink: NSColor
        if !item.isEnabled {
            ink = theme.faint.faded(by: 0.6)
        } else if item.isSelected {
            ink = theme.onTint
        } else {
            ink = theme.glassInk
        }
        KeelTypography.drawSingleLine(
            item.title,
            in: rect.insetBy(dx: 7, dy: 0),
            font: titleFont,
            color: ink,
            alignment: .center
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        // Content draws on `glassBody` or the pair's shared `KeelGlassBody`.
    }
}
