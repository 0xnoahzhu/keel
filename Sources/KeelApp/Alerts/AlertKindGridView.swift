import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Alert me when`: every kind of alert at once, in labelled groups. Choices on one line share one glass capsule (`A154`),
/// pairs stay pairs, and the chosen kind wears the shared grey `KeelGlassLens` inside its capsule (2 pt inset, semibold ink).
@MainActor
final class AlertKindGridView: AlertsSurfaceView, KeelAccessibilityHitContainer {
    static let labelWidth: CGFloat = 72
    static let labelGap: CGFloat = 6
    static let buttonHeight: CGFloat = KeelControlSize.small.height
    private static let lensInset: CGFloat = KeelMetrics.chipLensInset
    private static let rowGap: CGFloat = 4
    private static let stackedTwinGap: CGFloat = 3
    private static let cellGap = CGSize(width: 6, height: 4)
    private static let topPadding: CGFloat = 4
    private static let bottomPadding: CGFloat = 8

    var onChoose: ((AlertKindId) -> Void)?

    private(set) var rows: [AlertKindRow] = []
    private var labels: [AlertGroupId: AlertsTextView] = [:]
    private var buttons: [AlertKindId: AlertKindButtonView] = [:]

    /// Container holding at most one `KeelGlassBody` per capsule, kept strictly below `lens` and `wordsView`.
    private let capsuleHost = KeelFlippedView()
    /// One `KeelGlassBody` per capsule, keyed by the capsule's leading `AlertKindId`.
    private(set) var capsuleBodies: [AlertKindId: KeelGlassBody] = [:]
    /// Shared grey glass lens sitting under the chosen kind's text and gliding within a capsule.
    let lens: KeelGlassLens
    private let wordsView = AlertsPaintView()

    private struct PlacedCapsule {
        let key: AlertKindId
        let frame: CGRect
        let members: [AlertKindButtonView]
        let pieceFrames: [CGRect]
    }

    private var placedCapsules: [PlacedCapsule] = []
    private var hoveredKind: AlertKindId? { didSet { if hoveredKind != oldValue { wordsView.needsDisplay = true } } }
    private var pressedKind: AlertKindId? { didSet { if pressedKind != oldValue { wordsView.needsDisplay = true } } }
    private var lastSelectedCapsuleKey: AlertKindId?
    private var hasPlacedLens = false
    private var pendingSelectionGlide = false
    private var lastLaidOutWidth: CGFloat = 0
    private var trackingAreaRef: NSTrackingArea?

    /// Ordered groups of kind IDs currently sharing each capsule, for layout and tests.
    var arrangedCapsules: [[AlertKindId]] {
        placedCapsules.map { $0.members.compactMap { $0.item?.id } }
    }

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            for label in labels.values { label.theme = theme }
            for button in buttons.values { button.theme = theme }
            lens.theme = theme
            for capsule in placedCapsules {
                if let body = capsuleBodies[capsule.key] {
                    syncCapsuleBody(capsule: capsule, body: body)
                }
            }
            wordsView.needsDisplay = true
        }
    }

    override init(theme: KeelTheme) {
        self.lens = KeelGlassLens(theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        capsuleHost.clipsToBounds = false
        lens.isHidden = true
        wordsView.wantsLayer = true
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(capsuleHost)
        addSubview(lens)
        addSubview(wordsView)

        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.pressedKind = nil
            if clearHover {
                self.hoveredKind = nil
                self.hasPlacedLens = false
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen,
           bounds.width > 0, !placedCapsules.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    func show(_ next: [AlertKindRow]) {
        guard next != rows else { return }
        let oldKinds = rows.flatMap { $0.cells.flatMap { $0.map(\.id) } }
        let newKinds = next.flatMap { $0.cells.flatMap { $0.map(\.id) } }
        let structureSame = oldKinds == newKinds
        rows = next
        let shownKinds = Set(newKinds)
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
        pendingSelectionGlide = structureSame
        for capsule in placedCapsules {
            if let body = capsuleBodies[capsule.key] {
                syncCapsuleBody(capsule: capsule, body: body)
            }
        }
        wordsView.needsDisplay = true
        needsLayout = true
    }

    /// The view of one kind, for tests.
    func buttonView(_ id: AlertKindId) -> AlertKindButtonView? { buttons[id] }

    /// Sets a programmatic hover state for 3x `GlassCamera` inspection.
    func setPreviewHover(_ kind: AlertKindId?) {
        hoveredKind = kind
    }

    /// Sets a programmatic pressed state for 3x `GlassCamera` inspection.
    func setPreviewPress(_ kind: AlertKindId?) {
        pressedKind = kind
        if kind != nil { hoveredKind = kind }
    }

    private func label(for id: AlertGroupId) -> AlertsTextView {
        if let known = labels[id] { return known }
        let label = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, wraps: true, theme: theme)
        labels[id] = label
        addSubview(label, positioned: .below, relativeTo: capsuleHost)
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
                    if let button = buttons[item.id] {
                        children.append(button)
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
            if let view = kid as? NSView,
               let win = view.window,
               win.convertToScreen(view.convert(view.bounds, to: nil)).contains(screenPoint) {
                return view
            }
        }
        return nil
    }

    // MARK: Pointer Routing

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

    private func button(at point: CGPoint) -> AlertKindButtonView? {
        for capsule in placedCapsules {
            guard capsule.frame.contains(point) else { continue }
            for (member, frame) in zip(capsule.members, capsule.pieceFrames) where frame.contains(point) {
                return member
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = button(at: pt)
        hoveredKind = hit?.item?.id
        toolTip = hit?.item?.tooltip
    }

    override func mouseExited(with event: NSEvent) {
        hoveredKind = nil
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = button(at: pt), hit.item?.isEnabled == true else {
            super.mouseDown(with: event)
            return
        }
        let id = hit.item?.id
        hoveredKind = id
        pressedKind = id
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed = pressedKind else {
            super.mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let hit = button(at: pt)
        hoveredKind = (hit?.item?.id == pressed) ? pressed : nil
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedKind else {
            super.mouseUp(with: event)
            return
        }
        pressedKind = nil
        let pt = convert(event.locationInWindow, from: nil)
        let hit = button(at: pt)
        hoveredKind = hit?.item?.id
        if hit?.item?.id == pressed, !isHiddenOrHasHiddenAncestor {
            _ = hit?.press()
        }
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width, commit: false) { _, _ in }
    }

    override func layout() {
        super.layout()
        if capsuleHost.frame != bounds { capsuleHost.frame = bounds }
        if wordsView.frame != bounds { wordsView.frame = bounds }
        let widthChanged = abs(bounds.width - lastLaidOutWidth) > 0.5
        lastLaidOutWidth = bounds.width
        let shouldGlide = pendingSelectionGlide && !widthChanged
        pendingSelectionGlide = false
        _ = arrange(width: bounds.width, commit: true) { view, frame in
            view.frame = frame
        }
        syncLens(glide: shouldGlide)
        wordsView.needsDisplay = true
    }

    private enum LogicalUnit {
        case pair([AlertKindButtonView])
        case run([AlertKindButtonView])
    }

    /// Walks the groups: consecutive single-item kinds on one line share one capsule, pairs stay pairs, and lines break cleanly
    /// between capsules (or between items of a run) without ever splitting a word.
    private func arrange(width: CGFloat, commit: Bool, place: (NSView, CGRect) -> Void) -> CGFloat {
        let left = Self.labelWidth + Self.labelGap
        let maxCapsuleWidth = max(0, width - left)
        var top = Self.topPadding
        var activeCapsules: [PlacedCapsule] = []

        for (rowIndex, row) in rows.enumerated() {
            if rowIndex > 0 { top += Self.rowGap }
            var labelBottom = top
            if let label = labels[row.id] {
                let labelHeight = label.height(forWidth: Self.labelWidth)
                let labelY = top + ((Self.buttonHeight - min(labelHeight, Self.buttonHeight)) * 0.5).rounded()
                place(label, CGRect(x: 0, y: labelY, width: Self.labelWidth, height: labelHeight))
                labelBottom = labelY + labelHeight
            }

            var units: [LogicalUnit] = []
            var currentRun: [AlertKindButtonView] = []
            func flushRun() {
                if !currentRun.isEmpty {
                    units.append(.run(currentRun))
                    currentRun = []
                }
            }
            for cell in row.cells {
                let members = cell.compactMap { buttons[$0.id] }
                guard !members.isEmpty else { continue }
                if members.count >= 2 {
                    flushRun()
                    units.append(.pair(members))
                } else {
                    currentRun.append(members[0])
                }
            }
            flushRun()

            var x = left
            for unit in units {
                switch unit {
                case .pair(let members):
                    let widths = members.map(\.fittingWidth)
                    let capsuleWidth = widths.reduce(0, +) + Self.lensInset * 2
                    if x > left, x + capsuleWidth > width {
                        x = left
                        top += Self.buttonHeight + Self.cellGap.height
                    }
                    if left + capsuleWidth <= width {
                        let capsuleRect = CGRect(x: x, y: top, width: capsuleWidth, height: Self.buttonHeight)
                        var px = x + Self.lensInset
                        var frames: [CGRect] = []
                        for (member, w) in zip(members, widths) {
                            if commit { member.stacks = false }
                            let frame = CGRect(x: px, y: top, width: w, height: Self.buttonHeight)
                            place(member, frame)
                            frames.append(frame)
                            px += w
                        }
                        if commit, let key = members.first?.item?.id {
                            activeCapsules.append(PlacedCapsule(key: key, frame: capsuleRect, members: members, pieceFrames: frames))
                        }
                        x += capsuleWidth + Self.cellGap.width
                    } else {
                        for (index, member) in members.enumerated() {
                            if index > 0 { top += Self.buttonHeight + Self.stackedTwinGap }
                            let w = min(widths[index], max(0, maxCapsuleWidth - Self.lensInset * 2))
                            let capW = w + Self.lensInset * 2
                            let capsuleRect = CGRect(x: left, y: top, width: capW, height: Self.buttonHeight)
                            let frame = CGRect(x: left + Self.lensInset, y: top, width: w, height: Self.buttonHeight)
                            if commit { member.stacks = true }
                            place(member, frame)
                            if commit, let key = member.item?.id {
                                activeCapsules.append(PlacedCapsule(key: key, frame: capsuleRect, members: [member], pieceFrames: [frame]))
                            }
                        }
                        x = width
                    }

                case .run(let members):
                    let widths = members.map(\.fittingWidth)
                    let fullWidth = widths.reduce(0, +) + Self.lensInset * 2
                    if x > left, x + fullWidth > width {
                        x = left
                        top += Self.buttonHeight + Self.cellGap.height
                    }
                    if left + fullWidth <= width {
                        let capsuleRect = CGRect(x: x, y: top, width: fullWidth, height: Self.buttonHeight)
                        var px = x + Self.lensInset
                        var frames: [CGRect] = []
                        for (member, w) in zip(members, widths) {
                            if commit { member.stacks = false }
                            let frame = CGRect(x: px, y: top, width: w, height: Self.buttonHeight)
                            place(member, frame)
                            frames.append(frame)
                            px += w
                        }
                        if commit, let key = members.first?.item?.id {
                            activeCapsules.append(PlacedCapsule(key: key, frame: capsuleRect, members: members, pieceFrames: frames))
                        }
                        x += fullWidth + Self.cellGap.width
                    } else {
                        var idx = 0
                        while idx < members.count {
                            if idx > 0 {
                                x = left
                                top += Self.buttonHeight + Self.cellGap.height
                            }
                            var chunk: [AlertKindButtonView] = []
                            var chunkWidths: [CGFloat] = []
                            var sumW: CGFloat = 0
                            while idx < members.count {
                                let w = min(widths[idx], max(0, maxCapsuleWidth - Self.lensInset * 2))
                                if !chunk.isEmpty, sumW + w + Self.lensInset * 2 > maxCapsuleWidth {
                                    break
                                }
                                chunk.append(members[idx])
                                chunkWidths.append(w)
                                sumW += w
                                idx += 1
                            }
                            let capW = sumW + Self.lensInset * 2
                            let capsuleRect = CGRect(x: x, y: top, width: capW, height: Self.buttonHeight)
                            var px = x + Self.lensInset
                            var frames: [CGRect] = []
                            for (member, w) in zip(chunk, chunkWidths) {
                                if commit { member.stacks = false }
                                let frame = CGRect(x: px, y: top, width: w, height: Self.buttonHeight)
                                place(member, frame)
                                frames.append(frame)
                                px += w
                            }
                            if commit, let key = chunk.first?.item?.id {
                                activeCapsules.append(PlacedCapsule(key: key, frame: capsuleRect, members: chunk, pieceFrames: frames))
                            }
                            x += capW + Self.cellGap.width
                        }
                    }
                }
            }
            top = max(top + Self.buttonHeight, labelBottom)
        }

        if commit {
            placedCapsules = activeCapsules
            syncCapsules(activeCapsules)
        }
        return top + Self.bottomPadding
    }

    private func syncCapsules(_ activeCapsules: [PlacedCapsule]) {
        let wanted = Set(activeCapsules.map(\.key))
        for (key, body) in capsuleBodies where !wanted.contains(key) {
            body.removeFromSuperview()
            capsuleBodies[key] = nil
        }

        for capsule in activeCapsules {
            let body: KeelGlassBody
            if let existing = capsuleBodies[capsule.key] {
                body = existing
            } else {
                let created = KeelGlassBody(cornerRadius: nil, tint: theme.choiceGround, isInteractive: false, theme: theme)
                created.tintsPlainFill = false
                created.frame = capsule.frame
                capsuleHost.addSubview(created)
                capsuleBodies[capsule.key] = created
                body = created
            }
            for member in capsule.members {
                member.capsuleGlassBody = body
            }
            if body.frame != capsule.frame { body.frame = capsule.frame }
            syncCapsuleBody(capsule: capsule, body: body)
        }
    }

    private func syncCapsuleBody(capsule: PlacedCapsule, body: KeelGlassBody) {
        let anyEnabled = capsule.members.contains { $0.item?.isEnabled == true }
        body.theme = theme
        body.isUsable = anyEnabled
        body.isFlat = false
        body.tint = anyEnabled ? theme.choiceGround : nil
        body.tintsPlainFill = false
        body.plainFill = anyEnabled ? theme.plainChoiceGround : theme.controlSubtleFill.faded(by: 0.6)
        body.needsDisplay = true
    }

    private func syncLens(glide shouldGlide: Bool) {
        var found: (capsule: PlacedCapsule, pieceFrame: CGRect)?
        for capsule in placedCapsules {
            for (member, frame) in zip(capsule.members, capsule.pieceFrames) where member.item?.isSelected == true {
                found = (capsule, frame)
                break
            }
            if found != nil { break }
        }
        guard let found, bounds.width > 0, bounds.height > 0 else {
            lens.isHidden = true
            lastSelectedCapsuleKey = nil
            return
        }

        lens.isHidden = false
        let lensRect = CGRect(
            x: found.pieceFrame.minX,
            y: found.capsule.frame.minY + Self.lensInset,
            width: found.pieceFrame.width,
            height: max(1, found.capsule.frame.height - Self.lensInset * 2)
        )
        let place = KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width)
        let sameCapsule = lastSelectedCapsuleKey == found.capsule.key
        let canGlide = shouldGlide && sameCapsule && hasPlacedLens
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen
        if canGlide {
            lens.glide(
                to: place,
                low: found.capsule.frame.minX + Self.lensInset,
                high: found.capsule.frame.maxX - Self.lensInset
            )
            hasPlacedLens = true
        } else {
            lens.put(place, y: lensRect.minY, height: lensRect.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
        lastSelectedCapsuleKey = found.capsule.key
    }

    private func drawWords() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        for capsule in placedCapsules {
            let dividerHeight = max(0, capsule.frame.height - 10)
            let dividerY = capsule.frame.minY + 5

            // 1 pt × 14 pt dividers between adjacent unselected pieces inside a multi-piece capsule.
            if capsule.members.count > 1 {
                for index in 1..<capsule.members.count {
                    let prevSelected = capsule.members[index - 1].item?.isSelected == true
                    let currSelected = capsule.members[index].item?.isSelected == true
                    if !prevSelected && !currSelected {
                        theme.glassDivider.setFill()
                        CGRect(x: capsule.pieceFrames[index].minX - 0.5, y: dividerY, width: 1, height: dividerHeight).fill()
                    }
                }
            }

            for (member, pieceFrame) in zip(capsule.members, capsule.pieceFrames) {
                guard let item = member.item else { continue }
                let pillRect = CGRect(
                    x: pieceFrame.minX,
                    y: capsule.frame.minY + Self.lensInset,
                    width: pieceFrame.width,
                    height: max(1, capsule.frame.height - Self.lensInset * 2)
                )
                let pillRadius = pillRect.height * 0.5
                let isHovered = hoveredKind == item.id
                let isPressed = pressedKind == item.id && isHovered

                if item.isEnabled, !theme.isWindowInactive {
                    if isPressed {
                        KeelDrawing.fillRoundedRect(pillRect, radius: pillRadius, color: theme.glassPress)
                    } else if isHovered, !item.isSelected {
                        KeelDrawing.fillRoundedRect(pillRect, radius: pillRadius, color: theme.glassHover)
                    }
                }
                if item.isSelected, theme.increaseContrast, let edge = theme.controlEdge {
                    let insetRect = pillRect.insetBy(dx: 0.5, dy: 0.5)
                    if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                        KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, pillRadius - 0.5), color: edge)
                    }
                }

                let ink = item.isEnabled ? theme.glassInk : theme.faint.faded(by: 0.6)
                KeelTypography.drawSingleLine(
                    item.title,
                    in: pieceFrame.insetBy(dx: 4, dy: 0),
                    font: member.titleFont,
                    color: ink,
                    alignment: .center
                )
            }
        }
    }
}

/// Interactive and accessible proxy for one alert kind inside its capsule (`A154`: zero glass bodies of its own;
/// its capsule's shared `KeelGlassBody` and `AlertKindGridView.lens` carry the glass).
@MainActor
final class AlertKindButtonView: AlertsSurfaceView {
    /// The shared capsule `KeelGlassBody` carrying this kind.
    weak var capsuleGlassBody: KeelGlassBody?

    /// The `KeelGlassBody` currently carrying this button.
    var activeGlassBody: KeelGlassBody? { capsuleGlassBody }

    var item: AlertKindButton? {
        didSet {
            guard item != oldValue, let item else { return }
            toolTip = item.tooltip
            setAccessibilityLabel(item.title)
            setAccessibilityValue(item.isSelected ? 1 : 0)
            setAccessibilityEnabled(item.isEnabled)
            setAccessibilityHelp(item.tooltip)
        }
    }

    var joinsPrevious = false
    var joinsNext = false
    /// It stands above or below its twin and not beside it.
    var stacks = false
    var onPress: (() -> Void)?

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    override func accessibilityChildren() -> [Any]? { [] }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static var semiboldTitleFont: NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: .semibold)
    }

    var titleFont: NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: item?.isSelected == true ? .semibold : .regular)
    }

    /// Always measured in semibold so nothing shifts when chosen (`A154`).
    var fittingWidth: CGFloat {
        ceil(KeelTypography.measureSingleLine(item?.title ?? "", font: Self.semiboldTitleFont).width) + 14
    }

    @discardableResult
    func press() -> Bool {
        guard item?.isEnabled == true else { return false }
        onPress?()
        return true
    }

    override func accessibilityPerformPress() -> Bool { press() }

    override func draw(_ dirtyRect: NSRect) {
        // Capsule glass, lens, dividers, and text draw on `AlertKindGridView`.
    }
}
