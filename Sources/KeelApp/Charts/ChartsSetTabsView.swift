import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Draws above glass and passes every click through.
@MainActor
private final class ChartsPaintView: NSView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}

/// The sets of the Charts page in one capsule (`grid.html` `gr-tabs`): a click shows a set, a double click renames it, a
/// drag changes the order, a right click opens its commands. Only the sets that do not fit are behind `+2` at the end.
///
/// Built on a glass bar (`KeelGlassBody`) and a gliding clear lens (`KeelGlassLens`) under the chosen set; while dragging, the
/// carried tab is lifted as an opaque capsule pill and the lens follows it or the waiting selected tab.
@MainActor
final class ChartsSetTabsView: KeelFlippedView, KeelThemeable, KeelKeyStopping, OptionArrowUser {
    var keyStop: KeelKeyStop { .itselfAndContents }

    static let height: CGFloat = KeelMetrics.controlHeightLarge

    static var font: NSFont { KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize) }
    static var selectedFont: NSFont { KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize, weight: .semibold) }
    private static let inset: CGFloat = KeelMetrics.segmentLensInset(forCapsuleHeight: height)
    private static let gap: CGFloat = 3
    /// Matches `KeelControlSize.small.fieldInset` (7 pt) + AppKit cell line fragment padding (2 pt) so the inline rename field's letters stand at the exact same x as the tab's letters (`A153`).
    private static let padding: CGFloat = 9
    private static let markSize: CGFloat = 13
    /// Minimum width for the inline rename field; height equals the tab height (`24 pt` = `KeelControlSize.small.height`).
    private static let renameMinWidth: CGFloat = 96
    private static let shortestTab: CGFloat = 44

    var tabs: [ChartsSetTabViewModel] = [] {
        didSet {
            guard oldValue != tabs else { return }
            let oldSelected = oldValue.first(where: \.isSelected)?.setId
            let newSelected = tabs.first(where: \.isSelected)?.setId
            let sameOrder = oldValue.map(\.setId) == tabs.map(\.setId)
            let isRenaming = tabs.contains(where: \.isRenaming) || oldValue.contains(where: \.isRenaming)
            syncRenameField()
            needsLayout = true
            syncLens(glide: sameOrder && !isRenaming && oldSelected != nil && newSelected != nil && oldSelected != newSelected && reorderController.activeDragState == nil)
            wordsView.needsDisplay = true
        }
    }

    /// `+2`, or nil when every set has its tab.
    var overflowLabel: String? {
        didSet {
            guard overflowLabel != oldValue else { return }
            needsLayout = true
            wordsView.needsDisplay = true
        }
    }

    var overflowToolTip = ""

    var renameLabel = ""

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            reorderController.theme = theme
            renameField?.theme = theme
            bar.theme = theme
            bar.tintsPlainFill = false
            bar.tint = theme.choiceGround
            bar.plainFill = theme.plainChoiceGround
            lens.theme = theme
            needsLayout = true
            wordsView.needsDisplay = true
        }
    }

    var onSelect: ((String) -> Void)?
    var onBeginRename: ((String) -> Void)?
    var onRenameText: ((String) -> Void)?
    var onCommitRename: (() -> Void)?
    var onCancelRename: (() -> Void)?
    var onMenu: ((_ setId: String, _ rect: CGRect) -> Void)?
    var onOverflow: ((_ rect: CGRect) -> Void)?
    var onMove: ((_ from: Int, _ to: Int) -> Void)?
    /// True while a tab is lifted, so that the page can let Escape put it back.
    var onDragActive: ((Bool) -> Void)?

    let reorderController: KeelReorderController
    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = ChartsPaintView()
    private(set) var renameField: KeelTextField?
    private var pooledRenameField: KeelTextField?
    private var hoveredId: String?
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        self.reorderController = KeelReorderController(axis: .horizontal, theme: theme)
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.choiceGround, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        bar.tintsPlainFill = false
        bar.plainFill = theme.plainChoiceGround
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            _ = self.reorderController.cancelActiveDrag()
            if clearHover {
                self.hoveredId = nil
                self.hasPlacedLens = false
            }
        }
        reorderController.onStateChanged = { [weak self] state in
            self?.onDragActive?(state != nil)
            self?.syncLensForDrag()
            self?.wordsView.needsDisplay = true
        }
        reorderController.onCommitMove = { [weak self] from, to in self?.onMove?(from, to) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Places

    private static func textWidth(_ text: String) -> CGFloat {
        // Reserve semibold width so selecting a tab never shifts its neighbours (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
        ceil(KeelTypography.measureSingleLine(text, font: selectedFont).width)
    }

    private static func tabWidth(name: String, isPoppedOut: Bool, isRenaming: Bool = false) -> CGFloat {
        let base = max(28, textWidth(name) + 2 * padding + (isPoppedOut ? 4 + markSize : 0))
        return isRenaming ? max(base, renameMinWidth) : base
    }

    private static func overflowWidth(_ label: String) -> CGFloat {
        padding + textWidth(label) + 4 + markSize + padding
    }

    /// Room the capsule needs for these sets.
    static func width(of sets: [(name: String, isPoppedOut: Bool)], overflowLabel: String?) -> CGFloat {
        var widths = sets.map { tabWidth(name: $0.name, isPoppedOut: $0.isPoppedOut) }
        if let overflowLabel { widths.append(overflowWidth(overflowLabel)) }
        return 2 * inset + widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * gap
    }

    /// The room of the strip; a name that is longer than it is shortened.
    var availableWidth: CGFloat = .greatestFiniteMagnitude {
        didSet {
            if availableWidth != oldValue { needsLayout = true; wordsView.needsDisplay = true }
        }
    }

    var preferredWidth: CGFloat {
        guard let last = leadingFrames().last else { return 0 }
        return last.maxX + Self.inset
    }

    /// The tabs and, when there is one, the `+2` item, measured from the leading edge.
    private func leadingFrames() -> [CGRect] {
        var x = Self.inset
        var widths = tabs.map { Self.tabWidth(name: $0.name, isPoppedOut: $0.isPoppedOut, isRenaming: $0.isRenaming) }
        if let overflowLabel { widths.append(Self.overflowWidth(overflowLabel)) }
        let total = 2 * Self.inset + widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * Self.gap
        if total > availableWidth, let longest = widths.indices.dropLast(overflowLabel == nil ? 0 : 1).max(by: { widths[$0] < widths[$1] }) {
            widths[longest] = max(Self.shortestTab, widths[longest] - (total - availableWidth))
        }
        return widths.map { width in
            defer { x += width + Self.gap }
            return CGRect(x: x, y: Self.inset, width: width, height: Self.height - 2 * Self.inset)
        }
    }

    private var place: PageLeadingLayout { PageLeadingLayout(width: bounds.width) }

    func frame(ofTab index: Int) -> CGRect {
        leadingFrames()[index]
    }

    var overflowFrame: CGRect? {
        guard overflowLabel != nil, let last = leadingFrames().last else { return nil }
        return last
    }

    private func tabIndex(at point: CGPoint) -> Int? {
        let frames = leadingFrames()
        return tabs.indices.first { frames[$0].insetBy(dx: -1, dy: -Self.inset).contains(point) }
    }

    // MARK: - Renaming

    private func syncRenameField() {
        guard let renamed = tabs.first(where: \.isRenaming) else {
            renameField?.removeFromSuperview()
            renameField = nil
            return
        }
        guard renameField == nil else { return }
        let field: KeelTextField
        if let reused = pooledRenameField {
            reused.theme = theme
            reused.text = renamed.renameText ?? renamed.name
            reused.setAccessibilityLabel(renameLabel)
            field = reused
        } else {
            let created = KeelTextField(
                text: renamed.renameText ?? renamed.name,
                accessibilityLabel: renameLabel,
                size: .small,
                theme: theme,
                onTextChanged: { [weak self] text in self?.onRenameText?(text) },
                onCommit: { [weak self] _ in self?.onCommitRename?() },
                onCancel: { [weak self] in self?.onCancelRename?() }
            )
            created.onLeave = { [weak self] _ in self?.onCommitRename?() }
            created.takesKeyboardInPlace()
            pooledRenameField = created
            field = created
        }
        field.fontWeight = renamed.isSelected ? .semibold : .regular
        field.textStart = Self.padding
        renameField = field
        addSubview(field)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if let renameField, !renameField.isHidden, renameField.frame.contains(local),
           let hit = renameField.hitTest(local) {
            return hit
        }
        return self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func becomeFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutGlassParts()
    }

    override func layout() {
        super.layout()
        layoutGlassParts()
        guard let renameField, let index = tabs.firstIndex(where: \.isRenaming) else { return }
        renameField.frame = renameFrame(ofTab: index)
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !tabs.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private func layoutGlassParts() {
        bar.frame = bounds
        wordsView.frame = bounds
        bar.isHidden = tabs.isEmpty
        if reorderController.activeDragState != nil {
            syncLensForDrag()
            return
        }
        let frames = leadingFrames()
        guard let selIdx = tabs.firstIndex(where: \.isSelected), frames.indices.contains(selIdx), !tabs[selIdx].isRenaming else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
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

    private func syncLens(glide shouldGlide: Bool) {
        if reorderController.activeDragState != nil {
            syncLensForDrag()
            return
        }
        let frames = leadingFrames()
        guard bounds.width > 0, bounds.height > 0,
              let selIdx = tabs.firstIndex(where: \.isSelected), frames.indices.contains(selIdx), !tabs[selIdx].isRenaming else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let target = frames[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let tabEnd = frames[min(tabs.count - 1, frames.count - 1)].maxX
        if shouldGlide, !rowChanged, hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
            lens.glide(to: place, low: frames[0].minX, high: tabEnd)
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func syncLensForDrag() {
        guard let drag = reorderController.activeDragState else {
            syncLens(glide: true)
            return
        }
        let frames = leadingFrames()
        // If the carried tab is selected, the lens follows it; otherwise the lens stays under the selected tab as neighbors shift.
        let trackedIdx = tabs.indices.contains(drag.sourceIndex) && tabs[drag.sourceIndex].isSelected
            ? drag.sourceIndex
            : tabs.firstIndex(where: \.isSelected)
        guard let trackedIdx, frames.indices.contains(trackedIdx) else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let shift = reorderController.translation(forItemAt: trackedIdx)
        let box = frames[trackedIdx].offsetBy(dx: shift, dy: 0)
        let isCarried = (trackedIdx == drag.sourceIndex)
        let scale: CGFloat = isCarried && !lens.isPlain && !theme.reduceMotion ? 1.06 : 1
        lens.hold(at: KeelDropWay.Place(middle: box.midX, width: box.width, height: scale))
    }

    private func renameFrame(ofTab index: Int) -> CGRect {
        let tab = frame(ofTab: index)
        // Exact same height (`24 pt` = `KeelControlSize.small.height`), y (`3 pt`), and letter x (`tab.minX + 9 pt`) as the tab.
        return CGRect(x: tab.minX, y: tab.minY, width: tab.width, height: tab.height)
    }

    // MARK: - Pointer

    override var acceptsFirstResponder: Bool { !isBeingClicked }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = tabIndex(at: point)
        setHovered(index.map { tabs[$0].id } ?? (overflowFrame?.contains(point) == true ? "" : nil))
        toolTip = index.map { tabs[$0].tooltip } ?? (hoveredId == "" ? overflowToolTip : nil)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(nil)
        toolTip = nil
    }

    private func setHovered(_ id: String?) {
        guard hoveredId != id else { return }
        hoveredId = id
        wordsView.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        press(at: convert(event.locationInWindow, from: nil), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        release(at: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = tabIndex(at: point) {
            onMenu?(tabs[index].setId, CGRect(x: point.x, y: point.y, width: 1, height: 1))
        }
    }

    func press(at point: CGPoint, clickCount: Int = 1) {
        if let overflowFrame, overflowFrame.contains(point) {
            onOverflow?(overflowFrame)
            return
        }
        guard let index = tabIndex(at: point), !tabs[index].isRenaming else { return }
        if clickCount == 2 {
            reorderController.cancelActiveDrag()
            onBeginRename?(tabs[index].setId)
            return
        }
        reorderController.beginPress(
            sourceIndex: index,
            anchorPoint: point,
            itemFrames: Array(leadingFrames().prefix(tabs.count))
        )
        if !reorderController.hasPendingOrActivePress {
            onSelect?(tabs[index].setId)
        }
    }

    func drag(to point: CGPoint) {
        guard reorderController.hasPendingOrActivePress else { return }
        reorderController.updateDrag(currentPoint: point)
    }

    func release(at point: CGPoint) {
        guard let pressed = reorderController.pressedSourceIndex else { return }
        let outcome = reorderController.endPress(at: point)
        if !outcome.didActivateDrag, tabs.indices.contains(pressed) {
            onSelect?(tabs[pressed].setId)
        }
    }

    // MARK: - Keys and VoiceOver

    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 123 || event.keyCode == 124,
              let current = tabs.firstIndex(where: \.isSelected) else {
            super.keyDown(with: event)
            return
        }
        let isForward = event.keyCode == 124
        if event.modifierFlags.contains(.option) {
            _ = reorderController.moveByKeyboard(from: current, delta: isForward ? 1 : -1, itemCount: tabs.count)
        } else {
            let next = current + (isForward ? 1 : -1)
            if tabs.indices.contains(next) { onSelect?(tabs[next].setId) }
        }
    }

    override func accessibilityChildren() -> [Any]? {
        var children: [Any] = tabs.enumerated().map { index, tab in
            let select: @MainActor () -> Void = { [weak self] in self?.onSelect?(tab.setId) }
            return PageAccessibilityElement.make(
                label: tab.name,
                rect: frame(ofTab: index),
                in: self,
                isSelected: tab.isSelected,
                onPress: select
            )
        }
        if let overflowFrame {
            let open: @MainActor () -> Void = { [weak self] in self?.onOverflow?(overflowFrame) }
            children.append(PageAccessibilityElement.make(label: overflowToolTip, rect: overflowFrame, in: self, onPress: open))
        }
        if let renameField { children.append(renameField) }
        return children
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Bar, lens, and tab words draw in their own layered subviews.
    }

    private func drawWords() {
        guard !tabs.isEmpty else { return }
        let capsule = bounds

        let order = tabs.indices.filter { !reorderController.isItemLifted(at: $0) }
            + tabs.indices.filter { reorderController.isItemLifted(at: $0) }
        order.forEach(drawTab)

        if let overflowLabel, let overflowFrame {
            if hoveredId == "" {
                KeelDrawing.fillRoundedRect(overflowFrame, radius: overflowFrame.height * 0.5, color: theme.glassHover)
            }
            let textWidth = Self.textWidth(overflowLabel)
            KeelTypography.drawSingleLine(
                overflowLabel,
                in: CGRect(
                    x: overflowFrame.minX + Self.padding,
                    y: overflowFrame.minY,
                    width: textWidth + 2,
                    height: overflowFrame.height
                ),
                font: Self.font,
                color: theme.glassInk,
                alignment: .left
            )
            KeelDrawing.drawSymbol(
                named: "chevron.down",
                in: CGRect(
                    x: overflowFrame.maxX - Self.padding - Self.markSize,
                    y: overflowFrame.midY - Self.markSize * 0.5,
                    width: Self.markSize,
                    height: Self.markSize
                ),
                pointSize: 11,
                color: theme.glassInk
            )
        }
        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(capsule, radius: capsule.height * 0.5, color: theme.focusRing)
        }
    }

    private func drawTab(_ index: Int) {
        let tab = tabs[index]
        let shift = reorderController.translation(forItemAt: index)
        let box = frame(ofTab: index).offsetBy(dx: shift, dy: 0)
        let pillRadius = box.height * 0.5
        if reorderController.isItemLifted(at: index) {
            KeelDrawing.drawLiftedPlate(box, radius: pillRadius, theme: theme)
        } else if tab.isSelected {
            if theme.increaseContrast, let edge = theme.controlEdge {
                KeelDrawing.strokeRoundedRect(box.insetBy(dx: 0.5, dy: 0.5), radius: max(1, pillRadius - 0.5), color: edge)
            }
        } else if hoveredId == tab.id {
            KeelDrawing.fillRoundedRect(box, radius: pillRadius, color: theme.glassHover)
        }
        if tab.isRenaming {
            return
        }
        let markRoom = tab.isPoppedOut ? Self.markSize + 4 : 0
        let tabFont = tab.isSelected ? Self.selectedFont : Self.font
        let textWidth = min(Self.textWidth(tab.name), box.width - 2 * Self.padding - markRoom)
        let textX = tab.isPoppedOut ? Self.padding : (box.width - textWidth) * 0.5
        KeelTypography.drawSingleLine(
            tab.name,
            in: CGRect(
                x: box.minX + textX,
                y: box.minY,
                width: textWidth + 2,
                height: box.height
            ),
            font: tabFont,
            color: theme.glassInk,
            alignment: .left
        )
        if tab.isPoppedOut {
            let markX = textX + textWidth + 4
            KeelDrawing.drawWindowsSign(
                in: CGRect(
                    x: box.minX + markX,
                    y: box.midY - Self.markSize * 0.5,
                    width: Self.markSize,
                    height: Self.markSize
                ),
                color: theme.glassInk.withAlphaComponent(0.75)
            )
        }
    }
}

/// `+ Add Symbol 4/16`: a glass capsule button whose count is a quieter second text (`grid.html` `gr-add`).
/// When seated inside `ChartsCompoundGlassGroupView` (`usesOwnGlass = false`), draws a plain 2 pt-inset hover/press pill over the parent glass body (`CHART-BAR.md` §4).
@MainActor
class ChartsAddSymbolButton: KeelFlippedView, KeelThemeable {
    var usesOwnGlass: Bool = true {
        didSet {
            guard usesOwnGlass != oldValue else { return }
            syncOwnGlass()
        }
    }

    var title: String {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityLabel(title)
            redrawContent()
        }
    }

    var countText: String {
        didSet {
            guard countText != oldValue else { return }
            setAccessibilityValue(countText)
            redrawContent()
        }
    }

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelPointerState(clearHover: true) }
            setAccessibilityEnabled(isEnabled)
            glassBody.isUsable = isEnabled
            redrawContent()
        }
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            glassBody.theme = theme
            redrawContent()
        }
    }

    var onAction: (() -> Void)?

    private static var titleFont: NSFont { KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize) }
    private static var countFont: NSFont { KeelTypography.systemFont(ofSize: 12, tabularDigits: true) }
    private let glassBody: KeelGlassBody
    private let focusOverlay = ChartsPaintView()
    private var isHovered = false
    private var isPressed = false
    private var isTrackingPress = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, countText: String = "", usesOwnGlass: Bool = true, theme: KeelTheme) {
        self.title = title
        self.countText = countText
        self.usesOwnGlass = usesOwnGlass
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        glassBody.onDraw = { [weak self] rect in self?.drawOnGlass(in: rect) }
        focusOverlay.onDraw = { [weak self] rect in self?.drawGlassFocus(in: rect) }
        addSubview(glassBody)
        addSubview(focusOverlay)
        syncOwnGlass()
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
    }

    private func syncOwnGlass() {
        glassBody.isHidden = !usesOwnGlass
        redrawContent()
    }

    private func redrawContent() {
        if usesOwnGlass {
            glassBody.needsDisplay = true
        } else {
            needsDisplay = true
        }
        focusOverlay.needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override var canBecomeKeyView: Bool { isEnabled }

    override func accessibilityChildren() -> [Any]? { [] }

    override func becomeFirstResponder() -> Bool {
        focusOverlay.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        focusOverlay.needsDisplay = true
        return super.resignFirstResponder()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        glassBody.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -KeelMetrics.focusRingPad, dy: -KeelMetrics.focusRingPad)
    }

    override func layout() {
        super.layout()
        glassBody.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -KeelMetrics.focusRingPad, dy: -KeelMetrics.focusRingPad)
    }

    /// Only `+ 4/16`, for a narrow window; the help tag and VoiceOver keep the words.
    var isCompact = false {
        didSet {
            if isCompact != oldValue { redrawContent() }
        }
    }

    private var titleWidth: CGFloat { ceil(KeelTypography.measureSingleLine(title, font: Self.titleFont).width) }

    private func countX(isCompact: Bool) -> CGFloat { isCompact ? 26 : 26 + titleWidth + 7 }

    func size(isCompact: Bool) -> NSSize {
        NSSize(width: countX(isCompact: isCompact) + countWidth + 11, height: KeelControlSize.largeCapsule.height)
    }
    private var countWidth: CGFloat { ceil(KeelTypography.measureSingleLine(countText, font: Self.countFont).width) }

    override var intrinsicContentSize: NSSize {
        size(isCompact: isCompact)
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

    private func cancelPointerState(clearHover: Bool) {
        let had = isTrackingPress || isPressed || (clearHover && isHovered)
        isTrackingPress = false
        isPressed = false
        if clearHover { isHovered = false }
        if had { redrawContent() }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if isTrackingPress { isPressed = true }
        redrawContent()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if isTrackingPress { isPressed = false }
        redrawContent()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isTrackingPress = true
        isHovered = true
        isPressed = true
        redrawContent()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingPress else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if isPressed != inside || isHovered != inside {
            isHovered = inside
            isPressed = inside
            redrawContent()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingPress else { return }
        isTrackingPress = false
        isPressed = false
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isHovered = inside
        redrawContent()
        if isEnabled, !isHiddenOrHasHiddenAncestor, inside { trigger() }
    }

    override func keyDown(with event: NSEvent) {
        if [49, 36, 76].contains(event.keyCode), isEnabled, !isHiddenOrHasHiddenAncestor {
            if !event.isARepeat { trigger() }
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool { trigger() }

    @discardableResult
    func trigger() -> Bool {
        guard isEnabled else { return false }
        onAction?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !usesOwnGlass, bounds.width > 0, bounds.height > 0 else { return }
        let pillRect = bounds.insetBy(dx: 2, dy: 2)
        if isEnabled, !theme.isWindowInactive, isPressed || isHovered, pillRect.width > 0, pillRect.height > 0 {
            let color = isPressed ? theme.glassPress : theme.glassHover
            KeelDrawing.fillRoundedRect(pillRect, radius: pillRect.height * 0.5, color: color)
        }
        drawContent(ink: isEnabled ? theme.glassInk : theme.disabledInk)
    }

    private func drawOnGlass(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isEnabled, !theme.isWindowInactive, isPressed || isHovered {
            let color = theme.glassPointerOverlay(isPressed: isPressed, isPlain: glassBody.isPlain)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: color)
        }
        drawContent(ink: isEnabled ? theme.glassInk : theme.disabledInk)
    }

    private func drawGlassFocus(in rect: CGRect) {
        guard window?.firstResponder === self && isEnabled,
              rect.width > KeelMetrics.focusRingPad * 2,
              rect.height > KeelMetrics.focusRingPad * 2 else { return }
        let face = rect.insetBy(dx: KeelMetrics.focusRingPad, dy: KeelMetrics.focusRingPad)
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }

    func drawContent(ink: NSColor) {
        let place = PageLeadingLayout(width: bounds.width)
        KeelDrawing.drawSymbol(
            named: "plus",
            in: place.rect(x: 10, y: bounds.midY - 7, width: 14, height: 14),
            pointSize: 12,
            weight: .regular,
            color: ink
        )
        if !isCompact {
            place.draw(
                title,
                in: CGRect(x: 26, y: 0, width: titleWidth + 2, height: bounds.height),
                font: Self.titleFont,
                color: ink
            )
        }
        place.draw(
            countText,
            in: CGRect(x: countX(isCompact: isCompact), y: 0, width: countWidth + 2, height: bounds.height),
            font: Self.countFont,
            color: isEnabled ? theme.glassSecondaryInk : theme.disabledInk
        )
    }
}

/// Opens the set in a window of its own: a button of the same kind with nothing but its sign.
@MainActor
final class ChartsPopOutButton: ChartsAddSymbolButton {
    override var intrinsicContentSize: NSSize {
        NSSize(width: KeelControlSize.largeCapsule.height, height: KeelControlSize.largeCapsule.height)
    }

    override func drawContent(ink: NSColor) {
        let side = KeelDrawing.capsuleIconBox(forHeight: bounds.height)
        KeelDrawing.drawWindowsSign(in: CGRect(x: bounds.midX - side * 0.5, y: bounds.midY - side * 0.5, width: side, height: side), color: ink)
    }
}

/// One 30 pt Liquid Glass capsule body holding multiple plain controls side-by-side (`.gr-tools`, `.gr-end`, `CHART-BAR.md` §4).
@MainActor
public final class ChartsCompoundGlassGroupView: KeelFlippedView, KeelThemeable, KeelGlassGround {
    public let glassBody: KeelGlassBody

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            glassBody.theme = theme
            needsDisplay = true
        }
    }

    public init(accessibilityLabel: String, theme: KeelTheme = .default) {
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: false, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityLabel)
        addSubview(glassBody)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        glassBody.frame = bounds
    }

    override public func layout() {
        super.layout()
        glassBody.frame = bounds
    }

    override public func accessibilityChildren() -> [Any]? {
        subviews.filter { $0 !== glassBody && !$0.isHidden }
    }
}

/// Shared two-part Range + Interval menu builder used by Charts tiles, pop-out windows, and the Order Window (`A186`).
/// Uses `ChartRangeCatalog` and `ChartsGridInterval.tileMenuIntervals` (`D W M Q Y 1m 5m 15m 30m 1h 4h`) directly with no second catalog.
@MainActor
enum ChartRangeAndIntervalMenu {
    enum Action: Sendable, Hashable {
        case range(ChartRangeId)
        case interval(ChartsGridInterval)
    }

    static func rangeRows(
        activeRangeId: ChartRangeId?,
        contract: Contract?,
        store: KeelStore
    ) -> [KeelMenuView.Row] {
        let loc = store.localizer
        return ChartRangeCatalog.all.map { spec in
            let refusal = store.chartRangeRefusal(spec, for: contract)
            return .item(.init(
                id: "range:\(spec.id.rawValue)",
                title: spec.localizedShortLabel(using: loc),
                isChecked: activeRangeId == spec.id,
                isEnabled: refusal == nil,
                disabledReason: refusal
            ))
        }
    }

    static func intervalRows(
        activeInterval: ChartsGridInterval,
        contract: Contract?,
        store: KeelStore
    ) -> [KeelMenuView.Row] {
        let loc = store.localizer
        return ChartsGridInterval.tileMenuIntervals.map { iv in
            let refusal = store.chartIntervalRefusal(iv.barInterval, for: contract)
            return .item(.init(
                id: "interval:\(iv.rawValue)",
                title: iv.localizedLabel(using: loc),
                isChecked: activeInterval == iv,
                isEnabled: refusal == nil,
                disabledReason: refusal
            ))
        }
    }

    static func combinedRows(
        activeInterval: ChartsGridInterval,
        activeRangeId: ChartRangeId?,
        contract: Contract?,
        store: KeelStore
    ) -> [KeelMenuView.Row] {
        let loc = store.localizer
        return [.header(loc.string("trade.rangeLabel"))]
            + rangeRows(activeRangeId: activeRangeId, contract: contract, store: store)
            + [.separator, .header(loc.string("charts.syncInterval"))]
            + intervalRows(activeInterval: activeInterval, contract: contract, store: store)
    }

    static func parseAction(_ itemId: String) -> Action? {
        if itemId.hasPrefix("range:"),
           let rangeId = ChartRangeId(rawValue: String(itemId.dropFirst(6))) {
            return .range(rangeId)
        }
        if itemId.hasPrefix("interval:"),
           let iv = ChartsGridInterval(rawValue: String(itemId.dropFirst(9))) {
            return .interval(iv)
        }
        return nil
    }
}

// MARK: - Edges and Plates

extension KeelDrawing {
    /// A window in front of another one, which is seen at the left and below (`k-pop-out`).
    @MainActor
    static func drawWindowsSign(in rect: CGRect, color: NSColor) {
        let unit = rect.width / 20
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        let sign = NSBezierPath()
        sign.appendRoundedRect(CGRect(origin: point(7, 3.25), size: CGSize(width: 9.75 * unit, height: 8.5 * unit)), xRadius: 2 * unit, yRadius: 2 * unit)
        sign.move(to: point(7, 5.75))
        sign.line(to: point(16.75, 5.75))
        sign.move(to: point(4.5, 8.4))
        sign.curve(to: point(3.25, 10.25), controlPoint1: point(3.75, 8.7), controlPoint2: point(3.25, 9.4))
        sign.line(to: point(3.25, 14.75))
        sign.curve(to: point(5.25, 16.75), controlPoint1: point(3.25, 15.85), controlPoint2: point(4.15, 16.75))
        sign.line(to: point(11, 16.75))
        sign.curve(to: point(13, 14.75), controlPoint1: point(12.1, 16.75), controlPoint2: point(13, 15.85))
        sign.line(to: point(13, 14.25))
        sign.lineWidth = 1.5 * unit
        sign.lineCapStyle = .round
        color.setStroke()
        sign.stroke()
    }

    /// The controls have no edge of their own (`keel-glass.css`): `Show Borders` and `Increase Contrast` of macOS ask for one.
    @MainActor
    static func strokeEdgeIfAsked(_ rect: CGRect, radius: CGFloat, theme: KeelTheme) {
        guard theme.showBorders || theme.increaseContrast else { return }
        strokeRoundedRect(rect, radius: radius, lineWidth: 1, color: theme.line)
    }

    /// What the pointer has lifted to put it elsewhere: a plate with a shadow (`cr-lift`).
    @MainActor
    static func drawLiftedPlate(_ rect: CGRect, radius: CGFloat, theme: KeelTheme) {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.36 : 0.18)
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.set()
        fillRoundedRect(rect, radius: radius, color: theme.liftedSurface)
        NSGraphicsContext.restoreGraphicsState()
        strokeRoundedRect(rect, radius: radius, lineWidth: 0.5, color: theme.text.withAlphaComponent(isDark ? 0.18 : 0.12))
    }
}
