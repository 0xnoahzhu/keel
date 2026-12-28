import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The reading column of the Notifications page: what happened, what to do about it with the button that does it, the
/// details, the timeline, and for an alert the stock on that day.
@MainActor
final class NotificationReaderView: AlertsSurfaceView {
    private static let padding = NSEdgeInsets(top: 14, left: 18, bottom: 20, right: 18)
    private static let gap: CGFloat = 10
    private static let titleFactGap: CGFloat = 6

    var onCommand: ((NotificationCommand, String) -> Void)?
    var onTypeLevel: ((String) -> Void)?
    var onSaveLevel: (() -> Void)?
    var onCancelLevel: (() -> Void)?

    private(set) var reader: NotificationReader?

    private enum ReaderControl: Equatable {
        case whenLink
        case action(NotificationCommand)
        case toggleRead
        case delete
        case saveLevel
        case cancelLevel
    }

    private struct ReaderAction: Equatable {
        let notificationId: String
        let command: NotificationCommand?
        let isSaveLevel: Bool
        let isCancelLevel: Bool
    }

    private struct ReaderStructure: Equatable {
        struct ActionEntry: Equatable {
            let command: NotificationCommand
            let isEnabled: Bool
        }
        let id: String?
        let actions: [ActionEntry]
        let isMovingLevel: Bool
    }

    private typealias PointerGuard = KeelPointerGuard<String, ReaderControl, KeelPointerNoPlace, ReaderAction>

    private let pointerGuard: PointerGuard
    private var trackingAreaRef: NSTrackingArea?
    private var lastStructure = ReaderStructure(id: nil, actions: [], isMovingLevel: false)
    private var pendingStructureReconcile = false

    let glyph: NotificationGlyphView
    let kindLabel: AlertsTextView
    let actionTag: KeelTagView
    let whenLink: AlertsLinkView
    let titleLabel: AlertsTextView
    let textLabel: AlertsTextView
    let quote: NotificationQuoteView
    let guidance: NotificationQuoteView
    /// Fix, second, after the sound and handled, from the leading edge.
    private(set) var actionButtons: [KeelButton] = []
    private var actionButtonsByCommand: [NotificationCommand: KeelButton] = [:]
    let readButton: KeelButton
    let deleteButton: KeelIconButton
    let levelField: KeelTextField
    let saveLevelButton: KeelButton
    let cancelLevelButton: KeelButton
    private var isMovingLevel = false
    let sparkline: NotificationSparklineView
    private let detailsTitle: AlertsTextView
    let facts: NotificationFactsView
    private let timelineTitle: AlertsTextView
    let timeline: NotificationTimelineView
    private let footerLabel: AlertsTextView
    let emptyLabel: AlertsTextView

    init(clock: any KeelClock = SystemClock(), theme: KeelTheme) {
        self.pointerGuard = PointerGuard(clock: clock)
        glyph = NotificationGlyphView(theme: theme)
        kindLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .muted, theme: theme)
        actionTag = KeelTagView(text: "", tone: .danger, theme: theme)
        whenLink = AlertsLinkView(size: 13, theme: theme)
        titleLabel = AlertsTextView(size: 15, lineHeight: 20, weight: .semibold, wraps: true, theme: theme)
        textLabel = AlertsTextView(size: 13, lineHeight: 18, wraps: true, theme: theme)
        quote = NotificationQuoteView(style: .quote, theme: theme)
        guidance = NotificationQuoteView(style: .guidance, theme: theme)
        readButton = KeelButton(title: "", size: .small, theme: theme)
        deleteButton = KeelIconButton(icon: .trash, accessibilityTitle: "", sizeStyle: .medium26, isBordered: true, theme: theme)
        deleteButton.isDestructive = true
        levelField = KeelTextField(alignment: .right, theme: theme)
        levelField.usesFiguresFont = true
        saveLevelButton = KeelButton(title: "", role: .primary, theme: theme)
        cancelLevelButton = KeelButton(title: "", theme: theme)
        sparkline = NotificationSparklineView(theme: theme)
        detailsTitle = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, theme: theme)
        facts = NotificationFactsView(theme: theme)
        timelineTitle = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, theme: theme)
        timeline = NotificationTimelineView(theme: theme)
        footerLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .muted, wraps: true, theme: theme)
        emptyLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .muted, wraps: true, placement: .center, theme: theme)
        super.init(theme: theme)
        [glyph, kindLabel, actionTag, whenLink, titleLabel, textLabel, quote, guidance, readButton, deleteButton, levelField,
         saveLevelButton, cancelLevelButton, sparkline, detailsTitle, facts, timelineTitle, timeline, footerLabel,
         emptyLabel].forEach(addSubview)
        whenLink.onPress = { [weak self] in self?.fireCommand(.replayMoment) }
        readButton.onAction = { [weak self] in self?.fireCommand(.toggleRead) }
        deleteButton.onAction = { [weak self] in self?.fireCommand(.delete) }
        whenLink.pointerGate = makeControlGate(control: .whenLink, command: .replayMoment)
        readButton.pointerGate = makeControlGate(control: .toggleRead, command: .toggleRead)
        deleteButton.pointerGate = makeControlGate(control: .delete, command: .delete)
        saveLevelButton.pointerGate = makeControlGate(control: .saveLevel, isSaveLevel: true)
        cancelLevelButton.pointerGate = makeControlGate(control: .cancelLevel, isCancelLevel: true)
        levelField.onTextChanged = { [weak self] in self?.onTypeLevel?($0) }
        saveLevelButton.onAction = { [weak self] in self?.onSaveLevel?() }
        cancelLevelButton.onAction = { [weak self] in self?.onCancelLevel?() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            self?.cancelPointerState(clearHover: clearHover)
        }
    }

    private var pendingConfirmedId: String?

    private func fireCommand(_ command: NotificationCommand) {
        let targetId = pendingConfirmedId ?? reader?.id
        pendingConfirmedId = nil
        guard let targetId else { return }
        onCommand?(command, targetId)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        pointerGuard.noteSurfaceRevealed()
        pendingStructureReconcile = true
        needsLayout = true
    }

    override func updateTrackingAreas() {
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

    private func cancelChildControls(clearHover: Bool) {
        whenLink.cancelActivePointerInteraction(clearHover: clearHover)
        readButton.cancelActivePointerInteraction(clearHover: clearHover)
        deleteButton.cancelActivePointerInteraction(clearHover: clearHover)
        saveLevelButton.cancelActivePointerInteraction(clearHover: clearHover)
        cancelLevelButton.cancelActivePointerInteraction(clearHover: clearHover)
        for button in actionButtons {
            button.cancelActivePointerInteraction(clearHover: clearHover)
        }
    }

    private func cancelPointerState(clearHover: Bool) {
        pointerGuard.noteSurfaceLostPointer()
        cancelChildControls(clearHover: clearHover)
    }

    private func controlAt(_ localPt: CGPoint) -> ReaderControl? {
        if !whenLink.isHidden && whenLink.frame.contains(localPt) { return .whenLink }
        if !deleteButton.isHidden && deleteButton.frame.contains(localPt) { return .delete }
        if !readButton.isHidden && readButton.frame.contains(localPt) { return .toggleRead }
        if !saveLevelButton.isHidden && saveLevelButton.isEnabled && saveLevelButton.frame.contains(localPt) { return .saveLevel }
        if !cancelLevelButton.isHidden && cancelLevelButton.frame.contains(localPt) { return .cancelLevel }
        for (command, button) in actionButtonsByCommand where !button.isHidden && button.isEnabled && button.frame.contains(localPt) {
            return .action(command)
        }
        return nil
    }

    private func spot(atWindowPoint winPt: CGPoint) -> PointerGuard.Spot {
        guard !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0, let id = reader?.id else {
            return PointerGuard.Spot(windowPoint: winPt, isInside: false)
        }
        let localPt = convert(winPt, from: nil)
        let visible = visibleRect.intersection(bounds)
        guard visible.contains(localPt), KeelPointer.isExposedAt(winPt, in: self) else {
            return PointerGuard.Spot(windowPoint: winPt, isInside: false)
        }
        return PointerGuard.Spot(
            windowPoint: winPt,
            isInside: true,
            thing: id,
            control: controlAt(localPt),
            place: .init()
        )
    }

    private func currentSpot(fallbackToWindowPointer: Bool) -> PointerGuard.Spot? {
        guard let winPt = pointerGuard.effectivePointerWindowPoint(
            in: self,
            usingWindowLocationFallback: fallbackToWindowPointer
        ) else {
            return nil
        }
        return spot(atWindowPoint: winPt)
    }

    private func validateActivePress() {
        guard pointerGuard.hasActivePress else { return }
        let invalidated = pointerGuard.validatePress { press in
            guard !isHiddenOrHasHiddenAncestor, let id = reader?.id, press.thing == id else { return false }
            let localPt = convert(press.pressPointInWindow, from: nil)
            return controlAt(localPt) == press.control
        }
        if invalidated {
            cancelChildControls(clearHover: false)
        }
    }

    private func reconcileAfterStructureChange(fromLayout: Bool) {
        if pointerGuard.hasActivePress {
            validateActivePress()
        }
        let outcome = pointerGuard.reconcileAfterContentChange(
            armWhenSpotWasNil: true,
            fromLayout: fromLayout,
            isLayoutPending: isHiddenOrHasHiddenAncestor || bounds.width <= 0 || (!fromLayout && needsLayout)
        ) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if outcome == .armedGuard || outcome == .clearHover {
            cancelChildControls(clearHover: true)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let nextSpot = spot(atWindowPoint: event.locationInWindow)
        _ = pointerGuard.notePointerMoved(to: nextSpot)
    }

    override func mouseExited(with event: NSEvent) {
        if pointerGuard.hasActivePress {
            _ = pointerGuard.dragPress(isOverPressedControl: false)
            return
        }
        pointerGuard.notePointerExited()
    }

    private func makeControlGate(
        control: ReaderControl,
        command: NotificationCommand? = nil,
        isSaveLevel: Bool = false,
        isCancelLevel: Bool = false
    ) -> KeelPointerControlGate {
        KeelPointerControlGate(
            allowsHover: { [weak self] _ in
                guard let self else { return true }
                return !self.pointerGuard.isHoverSuppressed
            },
            beginPress: { [weak self] winPt in
                guard let self, let id = self.reader?.id else { return false }
                let current = self.spot(atWindowPoint: winPt)
                _ = self.pointerGuard.prepareForPress(at: current)
                guard current.thing == id, current.control == control else {
                    self.pointerGuard.swallowPress()
                    return false
                }
                let action = ReaderAction(notificationId: id, command: command, isSaveLevel: isSaveLevel, isCancelLevel: isCancelLevel)
                return self.pointerGuard.beginPress(at: current, action: action)
            },
            dragPress: { [weak self] isInside in
                _ = self?.pointerGuard.dragPress(isOverPressedControl: isInside)
            },
            endPress: { [weak self] winPt, isInside, isExposed in
                guard let self else { return false }
                self.validateActivePress()
                let releaseSpot = self.spot(atWindowPoint: winPt)
                let resolved = self.pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
                    isInside
                        && self.reader?.id == press.thing
                        && press.control == control
                        && releaseSpot.isInside
                        && releaseSpot.thing == press.thing
                        && releaseSpot.control == control
                }
                if releaseSpot.isInside, isExposed {
                    _ = self.pointerGuard.notePointerMoved(to: releaseSpot)
                } else {
                    self.pointerGuard.notePointerExited()
                }
                guard let resolved else { return false }
                self.pendingConfirmedId = resolved.notificationId
                return true
            }
        )
    }

    static func contentWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, width - padding.left - padding.right)
    }

    func show(_ next: NotificationReader?, model: NotificationsViewModel) {
        reader = next
        for view in subviews {
            view.isHidden = (view === emptyLabel) != (next == nil)
        }
        emptyLabel.text = model.emptyReaderText
        guard let next else {
            showButtons([])
            let nextStructure = ReaderStructure(id: nil, actions: [], isMovingLevel: false)
            let structureChanged = nextStructure != lastStructure
            lastStructure = nextStructure
            setAccessibilityLabel(model.emptyReaderText)
            let changedLayout = layoutIfChanged([model.emptyReaderText])
            if structureChanged {
                pendingStructureReconcile = true
                if pointerGuard.hasActivePress { validateActivePress() }
                if !changedLayout { reconcileAfterStructureChange(fromLayout: false) }
            }
            return
        }
        let localizer = model.store.localizer
        glyph.kind = next.kind
        kindLabel.text = next.kindText
        actionTag.model = KeelTagModel(text: model.needsActionTag, tone: .danger)
        actionTag.isHidden = !next.needsAction
        whenLink.text = next.whenText
        whenLink.toolTip = localizer.string("notifications.replayMoment")
        titleLabel.text = next.title
        textLabel.text = next.text
        quote.text = next.quote ?? ""
        quote.isHidden = next.quote == nil
        guidance.text = next.guidance ?? ""
        guidance.isHidden = next.guidance == nil
        let items = [next.primary, next.second].compactMap(\.self) + next.afterSound + [next.handled].compactMap(\.self)
        showButtons(items)
        readButton.title = next.toggleRead.title
        deleteButton.toolTip = next.delete.tooltip
        deleteButton.setAccessibilityLabel(next.delete.title)
        // While the popover is open over the page, the field is there.
        let levelEditor = model.isPopoverOpen ? nil : model.levelEditor
        showLevelEditor(levelEditor, localizer: localizer)
        sparkline.isHidden = next.sparkline == nil
        sparkline.sparkline = next.sparkline
        detailsTitle.text = model.detailsTitle
        detailsTitle.isHidden = next.facts.isEmpty
        facts.isHidden = next.facts.isEmpty
        facts.facts = next.facts
        timelineTitle.text = model.timelineTitle
        timelineTitle.isHidden = next.timeline.isEmpty
        timeline.isHidden = next.timeline.isEmpty
        timeline.steps = next.timeline
        footerLabel.text = model.readerFooter
        setAccessibilityLabel(next.title)
        let nextStructure = ReaderStructure(
            id: next.id,
            actions: items.map { ReaderStructure.ActionEntry(command: $0.command, isEnabled: $0.offReason == nil) },
            isMovingLevel: levelEditor != nil
        )
        let structureChanged = nextStructure != lastStructure
        lastStructure = nextStructure
        let changedLayout = layoutIfChanged([next, levelEditor, model.detailsTitle, model.needsActionTag, model.readerFooter])
        if structureChanged {
            pendingStructureReconcile = true
            if pointerGuard.hasActivePress { validateActivePress() }
            if !changedLayout {
                reconcileAfterStructureChange(fromLayout: false)
            }
        }
    }

    private func showButtons(_ items: [NotificationButton]) {
        let wanted = Set(items.map(\.command))
        for (command, button) in actionButtonsByCommand where !wanted.contains(command) {
            button.cancelActivePointerInteraction(clearHover: true)
            button.removeFromSuperview()
            actionButtonsByCommand[command] = nil
        }
        actionButtons = items.map { item in
            let button: KeelButton
            if let existing = actionButtonsByCommand[item.command] {
                button = existing
            } else {
                let created = KeelButton(title: "", theme: theme)
                let command = item.command
                created.onAction = { [weak self] in self?.fireCommand(command) }
                created.pointerGate = makeControlGate(control: .action(command), command: command)
                addSubview(created)
                actionButtonsByCommand[command] = created
                button = created
            }
            button.title = item.title
            button.role = item.command == .primary ? .primary : .standard
            button.isEnabled = item.offReason == nil
            button.disabledReason = item.offReason
            button.customToolTip = item.offReason ?? item.tooltip
            return button
        }
    }

    private func showLevelEditor(_ editor: AlertLevelEditor?, localizer: Localizer) {
        let wasMovingLevel = isMovingLevel
        isMovingLevel = editor != nil
        if wasMovingLevel, !isMovingLevel, hasKeys {
            reclaimKeys()
        }
        [levelField, saveLevelButton, cancelLevelButton].forEach { $0.isHidden = editor == nil }
        guard let editor else {
            levelField.fieldGlass.hasError = false
            return
        }
        levelField.text = editor.text
        levelField.fieldGlass.hasError = !editor.isValid
        levelField.setAccessibilityLabel(editor.sentence)
        saveLevelButton.title = localizer.string("alertwin.save")
        saveLevelButton.isEnabled = editor.isValid
        cancelLevelButton.title = localizer.string("alertwin.cancel")
        if !wasMovingLevel, let input = levelField.subviews.first(where: { $0 is NSTextField }) {
            giveKeys(to: input)
        }
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
        }
        if pendingStructureReconcile || pointerGuard.needsPostChangeCheck {
            pendingStructureReconcile = false
            reconcileAfterStructureChange(fromLayout: true)
        }
    }

    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let left = Self.padding.left
        let inner = Self.contentWidth(forWidth: width)
        var top = Self.padding.top
        guard reader != nil else {
            place(emptyLabel, CGRect(x: left, y: top + 24, width: inner, height: emptyLabel.height(forWidth: inner)))
            return top + 100
        }

        // Kind, tag and time stand on one line when there is room; otherwise time moves onto its own line below.
        let middle = top + 12
        place(glyph, CGRect(x: left, y: top, width: 24, height: 24))
        var x = left + 24 + 8
        let kindWidth = min(kindLabel.fittingWidth, max(0, left + inner - x))
        place(kindLabel, CGRect(x: x, y: middle - 8, width: kindWidth, height: 16))
        var leftEnd = x + kindWidth
        var headBottom = top + 24
        var tagWrapped = false
        if !actionTag.isHidden {
            let size = actionTag.intrinsicContentSize
            let tagX = leftEnd + 8
            if tagX + size.width <= left + inner {
                place(actionTag, CGRect(x: tagX, y: (middle - size.height * 0.5).rounded(), width: size.width, height: size.height))
                leftEnd = tagX + size.width
            } else {
                let tagW = min(size.width, inner)
                let wrapX = left + 32 + tagW <= left + inner ? left + 32 : left
                place(actionTag, CGRect(x: wrapX, y: headBottom + 4, width: tagW, height: size.height))
                headBottom += 4 + size.height
                tagWrapped = true
            }
        }
        let whenSize = whenLink.intrinsicContentSize
        let whenWidth = min(whenSize.width, inner)
        let whenX = left + inner - whenWidth
        if !tagWrapped, leftEnd + 8 <= whenX {
            place(whenLink, CGRect(x: whenX, y: middle - 10, width: whenWidth, height: 20))
            top = headBottom + Self.gap + 2
        } else {
            let line2X = left + 32 + whenWidth <= left + inner ? left + 32 : left
            place(whenLink, CGRect(x: line2X, y: headBottom + 2, width: min(whenWidth, max(0, left + inner - line2X)), height: 20))
            top = headBottom + 2 + 20 + Self.gap
        }

        func block(_ view: NSView, height: CGFloat, above: CGFloat = 0) {
            guard !view.isHidden, height > 0 else { return }
            place(view, CGRect(x: left, y: top + above, width: inner, height: height))
            top += above + height + Self.gap
        }
        block(titleLabel, height: titleLabel.height(forWidth: inner))
        block(textLabel, height: textLabel.height(forWidth: inner))
        block(quote, height: quote.height(forWidth: inner))
        block(guidance, height: guidance.height(forWidth: inner))
        top += 2
        top += arrangeButtons(left: left, width: inner, top: top, place: place) + 2 + Self.gap
        if isMovingLevel {
            let levelH = KeelMetrics.controlHeightMedium
            x = left
            for (view, viewWidth) in [
                (levelField as NSView, CGFloat(122)),
                (saveLevelButton as NSView, saveLevelButton.intrinsicContentSize.width),
                (cancelLevelButton as NSView, cancelLevelButton.intrinsicContentSize.width)
            ] {
                place(view, CGRect(x: x, y: top, width: viewWidth, height: levelH))
                x += viewWidth + 8
            }
            top += levelH + Self.gap
        }
        block(sparkline, height: sparkline.isHidden ? 0 : sparkline.height(forWidth: inner))
        block(detailsTitle, height: 14, above: Self.titleFactGap)
        block(facts, height: facts.height(forWidth: inner))
        block(timelineTitle, height: 14, above: Self.titleFactGap)
        block(timeline, height: timeline.height(forWidth: inner))
        block(footerLabel, height: footerLabel.height(forWidth: inner), above: 6)
        return top - Self.gap + Self.padding.bottom
    }

    /// The buttons wrap into another line in a narrow column; read and delete stay at the trailing end of the last one.
    private func arrangeButtons(left: CGFloat, width: CGFloat, top: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let gap: CGFloat = 8
        let rowHeight: CGFloat = KeelMetrics.controlHeightMedium
        var x: CGFloat = 0
        var y: CGFloat = 0
        for button in actionButtons {
            let buttonWidth = button.intrinsicContentSize.width
            if x > 0, x + buttonWidth > width {
                x = 0
                y += rowHeight + gap
            }
            place(button, CGRect(x: left + x, y: top + y, width: buttonWidth, height: rowHeight))
            x += buttonWidth + gap
        }
        let readSize = readButton.intrinsicContentSize
        let deleteSize = deleteButton.intrinsicContentSize
        // The bin is two points wider than the buttons with words are high; the gap gives them, and nothing else moves.
        let trailingWidth = readSize.width + gap + deleteSize.width - 2
        if x > 0, x + trailingWidth > width {
            y += rowHeight + gap
        }
        place(readButton, CGRect(
            x: left + width - trailingWidth,
            y: top + y + (rowHeight - readSize.height) * 0.5,
            width: readSize.width,
            height: readSize.height
        ))
        place(deleteButton, CGRect(
            x: left + width - deleteSize.width,
            y: top + y + (rowHeight - deleteSize.height) * 0.5,
            width: deleteSize.width,
            height: deleteSize.height
        ))
        return y + rowHeight
    }
}

// MARK: - Quote and Guidance

/// A text set off from the others: what IB said, behind a line, or what to do now, in a well.
@MainActor
final class NotificationQuoteView: AlertsSurfaceView {
    enum Style {
        case quote
        case guidance
    }

    private let style: Style
    private let label: AlertsTextView

    var text: String {
        get { label.text }
        set { label.text = newValue }
    }

    init(style: Style, theme: KeelTheme) {
        self.style = style
        label = AlertsTextView(size: 13, lineHeight: 18, ink: style == .quote ? .muted : .text, wraps: true, theme: theme)
        super.init(theme: theme)
        addSubview(label)
    }

    private var insets: NSEdgeInsets {
        style == .quote
            ? NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 0)
            : NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard !isHidden else { return 0 }
        return insets.top + label.height(forWidth: width - insets.left - insets.right) + insets.bottom
    }

    override func layout() {
        super.layout()
        place(
            label,
            x: insets.left,
            y: insets.top,
            width: bounds.width - insets.left - insets.right,
            height: bounds.height - insets.top - insets.bottom
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        switch style {
        case .quote:
            theme.line.setFill()
            CGRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
        case .guidance:
            KeelDrawing.fillRoundedRect(bounds, radius: 8, color: theme.sunk)
            if theme.showBorders {
                KeelDrawing.strokeRoundedRect(bounds, radius: 8, color: theme.line)
            }
        }
    }
}

// MARK: - Details

/// Label and value, line by line, in one box.
@MainActor
final class NotificationFactsView: AlertsSurfaceView {
    private static let labelShare: CGFloat = 0.4
    private static let sidePadding: CGFloat = 10

    private var labels: [AlertsTextView] = []
    private var values: [AlertsTextView] = []

    var facts: [NotificationFact] = [] {
        didSet {
            guard facts != oldValue else { return }
            (labels + values).forEach { $0.removeFromSuperview() }
            labels = facts.map { fact in
                let label = AlertsTextView(size: 12, lineHeight: 16, ink: .muted, wraps: true, theme: theme)
                label.text = fact.label
                return label
            }
            values = facts.map { fact in
                let value = AlertsTextView(size: 12, lineHeight: 16, wraps: true, placement: .trailing, theme: theme)
                value.text = fact.value
                return value
            }
            (labels + values).forEach(addSubview)
            needsLayout = true
            needsDisplay = true
        }
    }

    private func columns(forWidth width: CGFloat) -> (label: CGFloat, value: CGFloat) {
        let label = ((width - Self.sidePadding * 2) * Self.labelShare).rounded()
        return (label, max(0, width - Self.sidePadding * 2 - label - 10))
    }

    private func rowHeights(forWidth width: CGFloat) -> [CGFloat] {
        let columns = columns(forWidth: width)
        return zip(labels, values).map { label, value in
            max(KeelMetrics.tableRowHeight, 8 + max(label.height(forWidth: columns.label), value.height(forWidth: columns.value)))
        }
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        isHidden ? 0 : rowHeights(forWidth: width).reduce(0, +)
    }

    override func layout() {
        super.layout()
        let columns = columns(forWidth: bounds.width)
        var top: CGFloat = 0
        for ((label, value), height) in zip(zip(labels, values), rowHeights(forWidth: bounds.width)) {
            let labelHeight = label.height(forWidth: columns.label)
            let valueHeight = value.height(forWidth: columns.value)
            place(label, x: Self.sidePadding, y: top + (height - labelHeight) * 0.5, width: columns.label, height: labelHeight)
            place(
                value,
                x: Self.sidePadding + columns.label + 10,
                y: top + (height - valueHeight) * 0.5,
                width: columns.value,
                height: valueHeight
            )
            top += height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 8, color: theme.panel)
        KeelDrawing.strokeRoundedRect(bounds, radius: 8, lineWidth: 0.5, color: theme.line)
        var top: CGFloat = 0
        for height in rowHeights(forWidth: bounds.width).dropLast() {
            top += height
            hairline(from: CGPoint(x: 0, y: top + 0.5), to: CGPoint(x: bounds.width, y: top + 0.5), color: theme.separator)
        }
    }
}

// MARK: - Timeline

/// The steps of an event under each other, joined by a line.
@MainActor
final class NotificationTimelineView: AlertsSurfaceView {
    private static let edge: CGFloat = 16
    private static let timeWidth: CGFloat = 86
    private static let gap: CGFloat = 10

    private var times: [AlertsTextView] = []
    private var texts: [AlertsTextView] = []

    var steps: [NotificationTimelineStep] = [] {
        didSet {
            guard steps != oldValue else { return }
            (times + texts).forEach { $0.removeFromSuperview() }
            times = steps.map { step in
                let label = AlertsTextView(size: 12, lineHeight: 16, ink: .muted, usesFiguresFont: true, theme: theme)
                label.text = step.timeText
                return label
            }
            texts = steps.map { step in
                let label = AlertsTextView(size: 12, lineHeight: 16, wraps: true, theme: theme)
                label.text = step.text
                return label
            }
            (times + texts).forEach(addSubview)
            needsLayout = true
            needsDisplay = true
        }
    }

    private func effectiveTimeWidth(forWidth width: CGFloat) -> CGFloat {
        let measured = times.map { ceil($0.intrinsicContentSize.width) }.max() ?? 0
        return min(max(Self.timeWidth, measured), max(Self.timeWidth, floor(width * 0.45)))
    }

    private func textWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, width - Self.edge - effectiveTimeWidth(forWidth: width) - Self.gap)
    }

    private func stepHeights(forWidth width: CGFloat) -> [CGFloat] {
        texts.map { 3 + max(16, $0.height(forWidth: textWidth(forWidth: width))) + 9 }
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        isHidden ? 0 : stepHeights(forWidth: width).reduce(0, +)
    }

    override func layout() {
        super.layout()
        let timeW = effectiveTimeWidth(forWidth: bounds.width)
        var top: CGFloat = 0
        for ((time, text), height) in zip(zip(times, texts), stepHeights(forWidth: bounds.width)) {
            place(time, x: Self.edge, y: top + 3, width: timeW, height: 16)
            place(
                text,
                x: Self.edge + timeW + Self.gap,
                y: top + 3,
                width: textWidth(forWidth: bounds.width),
                height: height - 12
            )
            top += height
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        var top: CGFloat = 0
        let heights = stepHeights(forWidth: bounds.width)
        for (index, height) in heights.enumerated() {
            KeelDrawing.fillRoundedRect(CGRect(x: 3, y: top + 7, width: 7, height: 7), radius: 3.5, color: theme.muted)
            if index < heights.count - 1 {
                theme.line.setFill()
                CGRect(x: 6, y: top + 16, width: 1, height: height - 16).fill()
            }
            top += height
        }
    }
}

// MARK: - The Day of an Alert

/// The stock on the day the alert sounded, with the alert's level as a dashed line.
@MainActor
final class NotificationSparklineView: AlertsSurfaceView {
    private static let chartHeight: CGFloat = 96
    private let caption: AlertsTextView

    override init(theme: KeelTheme) {
        caption = AlertsTextView(size: 11, lineHeight: 14, ink: .muted, theme: theme)
        super.init(theme: theme)
        addSubview(caption)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    var sparkline: NotificationSparkline? {
        didSet {
            caption.text = sparkline?.caption ?? ""
            setAccessibilityLabel(sparkline?.caption)
            needsDisplay = true
        }
    }

    func height(forWidth width: CGFloat) -> CGFloat { 8 + Self.chartHeight + 4 + 14 + 8 }

    override func layout() {
        super.layout()
        place(caption, x: 0, y: 8 + Self.chartHeight + 4, width: bounds.width, height: 14)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let sparkline, let first = sparkline.frame.paths.closePoints.first else { return }
        // Time runs from left to right in every language.
        let level = NSBezierPath()
        level.move(to: CGPoint(x: 0, y: 8 + sparkline.levelY))
        level.line(to: CGPoint(x: bounds.width, y: 8 + sparkline.levelY))
        level.lineWidth = 1
        level.setLineDash([4, 3], count: 2, phase: 0)
        theme.warningFill.setStroke()
        level.stroke()

        let line = NSBezierPath()
        line.lineWidth = 1.5
        line.lineJoinStyle = .round
        line.move(to: CGPoint(x: first.x, y: 8 + first.y))
        for point in sparkline.frame.paths.closePoints.dropFirst() {
            line.line(to: CGPoint(x: point.x, y: 8 + point.y))
        }
        theme.accent.setStroke()
        line.stroke()
    }
}
