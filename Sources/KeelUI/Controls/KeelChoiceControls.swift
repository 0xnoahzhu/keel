import AppKit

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

/// Value-selection segmented control (`GLASS-KIT.md` §4.3 `seg`, `GLASS-KIT-SPEC.md`).
///
/// On the content layer, fills the active segment with `--tint` (`#3D6DB3`, or semantic rise/fall when configured);
/// inside a toolbar (`.toolbarGlass`), draws a glass capsule with dividers and a monochrome selected pill so at most
/// one toolbar item carries accent tint.
public final class KeelSegmentedControl: NSView, KeelThemeable {
    public enum VisualStyle: Sendable, Hashable {
        case content
        case toolbarGlass
    }

    public var segments: [KeelSegmentItem] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var selectedId: String? {
        didSet { needsDisplay = true }
    }

    public var visualStyle: VisualStyle {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onSelect: ((String) -> Void)?

    /// Every segment is as wide as its own title needs. Off where the design stretches them to equal widths.
    public let fitsTitles: Bool

    /// The size of the titles where it is not that of the control: 12 in the choices of the order window.
    public var titleSize: CGFloat? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    private var hoveredIndex: Int?
    private var pressedIndex: Int? {
        didSet { needsDisplay = true }
    }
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
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    private var resolvedHeight: CGFloat {
        visualStyle == .toolbarGlass ? KeelMetrics.toolbarGroupHeight : controlSize.height
    }

    override public var intrinsicContentSize: NSSize {
        let h = resolvedHeight
        guard !segments.isEmpty else { return NSSize(width: h * 2, height: h) }
        return NSSize(width: ceil(neededWidths().reduce(0, +)) + inset * 2, height: h)
    }

    private var inset: CGFloat { visualStyle == .toolbarGlass ? 4 : 0 }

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

    @discardableResult
    public func selectSegment(id: String) -> Bool {
        guard isEnabled,
              let item = segments.first(where: { $0.id == id }),
              item.isEnabled else {
            return false
        }
        selectedId = id
        onSelect?(id)
        return true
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
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = indexAtPoint(pt), idx < segments.count {
            pressedIndex = segments[idx].isEnabled ? idx : nil
            _ = selectSegment(id: segments[idx].id)
        }
    }

    override public func mouseUp(with event: NSEvent) {
        pressedIndex = nil
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, !segments.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let dir: Int
        switch event.keyCode {
        case 123: dir = theme.layoutDirection == .rightToLeft ? 1 : -1
        case 124: dir = theme.layoutDirection == .rightToLeft ? -1 : 1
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
        let spans = segmentSpans(from: 0, width: bounds.width)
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
        let raw = segmentSpans(from: 0, width: bounds.width).lastIndex { point.x >= $0.x } ?? 0
        return theme.layoutDirection == .rightToLeft ? (segments.count - 1 - raw) : raw
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = visualStyle == .toolbarGlass ? bounds : controlSize.face(in: bounds)
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = visualStyle == .toolbarGlass ? rect.height * 0.5 : controlSize.cornerRadius

        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) { drawFace(in: rect, radius: radius) }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }
    }

    private func drawFace(in rect: CGRect, radius: CGFloat) {
        KeelDrawing.fillRoundedRect(
            rect, radius: radius, color: visualStyle == .toolbarGlass ? theme.glassFill(for: .capsule, isOffscreen: false) : theme.controlFill
        )

        guard !segments.isEmpty else { return }
        let inner = rect.insetBy(dx: inset, dy: inset)
        let spans = segmentSpans(from: inner.minX, width: inner.width)
        let innerRadius = max(2, radius - inset)

        for (logicalIdx, seg) in segments.enumerated() {
            let visualIdx = theme.layoutDirection == .rightToLeft ? (segments.count - 1 - logicalIdx) : logicalIdx
            let segRect = CGRect(
                x: spans[visualIdx].x,
                y: inner.minY,
                width: spans[visualIdx].width,
                height: inner.height
            )
            let isSelected = (seg.id == selectedId)

            if visualStyle == .toolbarGlass, visualIdx > 0 {
                theme.glassDivider.setFill()
                CGRect(x: segRect.minX, y: segRect.midY - 7, width: 1, height: 14).fill(using: .sourceOver)
            }

            if isSelected {
                let pillColor = visualStyle == .toolbarGlass ? theme.glassSelectedPill : theme.tint
                KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: pillColor)
            }
            if isEnabled, seg.isEnabled {
                if pressedIndex == logicalIdx {
                    KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: theme.pressOverlay)
                } else if hoveredIndex == logicalIdx, !isSelected {
                    KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: theme.hoverOverlay)
                }
            }

            let font = visualStyle == .toolbarGlass && isSelected
                ? KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .semibold) : titleFont
            let ink = visualStyle == .toolbarGlass ? theme.glassInk : isSelected ? theme.onTint : theme.text
            // In a control that is dimmed as a whole a part is not dimmed once more.
            let fg = ink.faded(by: seg.isEnabled || !isEnabled ? 1 : 0.4)

            if let symbol = seg.symbolName, seg.title.isEmpty {
                KeelDrawing.drawSymbol(
                    named: symbol,
                    in: segRect.insetBy(dx: 4, dy: 4),
                    pointSize: controlSize.fontSize,
                    color: fg
                )
            } else {
                KeelTypography.drawSingleLine(seg.title, in: segRect.insetBy(dx: 2, dy: 0), font: font, color: fg, alignment: .center)
            }
        }

        // With more contrast every control has an edge, a well of the toolbar too (`LIQUID-GLASS-RULES.md` 14).
        if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge) }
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
public final class KeelTabBar: NSView, KeelThemeable {
    public enum Style: Sendable, Hashable {
        case content
        case toolbarGlass
    }

    public var tabs: [KeelTabItem] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var selectedTabId: String? {
        didSet { needsDisplay = true }
    }

    public var style: Style {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var equalWidths: Bool {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// A tab without a number keeps the 6 points before it, so that the bar does not get shorter while there is nothing to count.
    public var keepsRoomForCounts = false {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var reorderController: KeelReorderController? {
        didSet { wireReorderController() }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            reorderController?.theme = theme
            needsDisplay = true
        }
    }

    private var hoveredIndex: Int? {
        didSet { if hoveredIndex != oldValue { needsDisplay = true } }
    }
    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { needsDisplay = true } }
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
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { !isBeingClicked }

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
        guard !tabs.isEmpty else { return [] }
        let inner = bounds.insetBy(dx: inset, dy: inset)
        let natural = naturalTabWidths()
        let room = inner.width - gap * CGFloat(tabs.count - 1)
        let scale = room / max(1, natural.reduce(0, +))
        var x = inner.minX
        var rects: [CGRect] = []
        for w in natural {
            rects.append(CGRect(x: x, y: inner.minY, width: w * scale, height: inner.height))
            x += w * scale + gap
        }
        if theme.layoutDirection == .rightToLeft {
            rects.reverse()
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

    @discardableResult
    public func selectTab(id: String) -> Bool {
        guard let item = tabs.first(where: { $0.id == id }), item.isEnabled else { return false }
        selectedTabId = id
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
            self?.needsDisplay = true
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
            let next = (cur - 1 + tabs.count) % tabs.count
            _ = selectTab(id: tabs[next].id)
        case 124:
            let next = (cur + 1) % tabs.count
            _ = selectTab(id: tabs[next].id)
        default:
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5

        KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlSubtleFill)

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
                if isSelected {
                    KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassSelectedPill)
                }
                if item.isEnabled, activeDrag == nil {
                    if pressedIndex == idx {
                        KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassPress)
                    } else if hoveredIndex == idx, !isSelected {
                        KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.glassHover)
                    }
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
                KeelTypography.drawSingleLine(count, in: countRect, font: countFont, color: theme.muted, alignment: .left)
            } else {
                var box = tabRect.insetBy(dx: 6, dy: 0)
                if keepsRoomForCounts { box.size.width -= 6 }
                KeelTypography.drawSingleLine(item.title, in: box, font: titleFont, color: titleColor, alignment: .center)
            }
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

/// Mutually exclusive value pop-up button displaying the active option and double chevron (`LIQUID-GLASS-RULES.md` §8, `MACOS27-MEASURED.md` §5).
public final class KeelPopUpButton: NSView, KeelThemeable {
    public enum Style: Sendable, Hashable {
        case bordered
        case plainFormRow
    }

    public var options: [KeelMenuChoiceOption] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var selectedId: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var style: Style {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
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

    public var onSelect: ((String) -> Void)?
    public var onOpenCustomMenu: ((_ anchorRect: CGRect) -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    private var typeSelectBuffer = ""
    private var lastTypeSelectTimestamp: TimeInterval = 0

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
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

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

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize)
        let title = selectedOption?.title ?? ""
        let textW = KeelTypography.measureSingleLine(title, font: font).width
        let around = style == .plainFormRow ? 9 + Self.formRowInset : controlSize.menuPadding.left + controlSize.menuPadding.right
        return NSSize(width: max(style == .plainFormRow ? 68 : 0, ceil(textW + around)), height: controlSize.height)
    }

    /// In a row of a form the chevrons stand on a disc at the end, and the value ends well before it.
    private static let formRowInset: CGFloat = 36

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
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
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
        needsDisplay = true
        defer {
            isPressed = false
            needsDisplay = true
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
            if let onOpenCustomMenu {
                onOpenCustomMenu(bounds)
            } else {
                presentNativePopUpMenu()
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

    override public func draw(_ dirtyRect: NSRect) {
        let rect = controlSize.face(in: bounds)
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

        let strength: CGFloat = isEnabled ? 1 : 0.4
        if style == .bordered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill.faded(by: strength))
        }
        if isEnabled, isPressed || isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        if let edge = style == .plainFormRow && theme.increaseContrast ? nil : theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge.faded(by: strength))
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let fg = theme.text.faded(by: strength)
        let isInForm = style == .plainFormRow
        let left = isInForm ? 9 : controlSize.menuPadding.left
        let right = isInForm ? Self.formRowInset : controlSize.menuPadding.right
        KeelTypography.drawSingleLine(
            selectedOption?.title ?? "",
            in: CGRect(x: rect.minX + left, y: rect.minY, width: max(0, rect.width - left - right), height: rect.height),
            font: KeelTypography.systemFont(ofSize: controlSize.fontSize),
            color: fg,
            alignment: isInForm ? .right : .left
        )

        if isInForm {
            let disc = CGRect(x: rect.maxX - 23.5, y: rect.midY - 10, width: 20, height: 20)
            KeelDrawing.fillRoundedRect(disc, radius: 10, color: theme.controlFill.faded(by: strength))
            KeelDrawing.drawChevron(direction: .upDown, in: disc.insetBy(dx: 2, dy: 2), lineWidth: 1.6, color: fg)
        } else {
            KeelDrawing.drawChevron(direction: .upDown, in: controlSize.chevronBox(in: rect), lineWidth: controlSize.chevronWidth, color: fg)
        }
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
            if !hasOwnAccessibilityLabel { super.setAccessibilityLabel(title) }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var style: Style {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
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

    public var onPress: ((_ anchorRect: CGRect) -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    public init(
        title: String,
        style: Style = .bordered,
        size: KeelControlSize = .medium,
        accessibilityLabel: String? = nil,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onPress: ((_ anchorRect: CGRect) -> Void)? = nil
    ) {
        self.title = title
        self.style = style
        self.controlSize = size
        self.isEnabled = isEnabled
        self.theme = theme
        self.onPress = onPress
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        if let accessibilityLabel { setAccessibilityLabel(accessibilityLabel) } else { super.setAccessibilityLabel(title) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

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
        didSet { titleLookChanged() }
    }

    private var padding: (left: CGFloat, right: CGFloat) {
        // Without a ground the chevron is an icon behind the title: 5 between them, and 7 at both ends.
        guard style == .bordered else { return style == .plain ? (7, 25) : (8, 16) }
        let usual = controlSize.menuPadding
        return isTight ? (usual.left, usual.right - 4) : usual
    }

    /// Where the choice is part of a sentence or a heading, it is written like the words around it.
    public var titleSize: CGFloat? {
        didSet { titleLookChanged() }
    }
    public var titleWeight: NSFont.Weight = .regular {
        didSet { titleLookChanged() }
    }

    private func titleLookChanged() {
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override public var intrinsicContentSize: NSSize {
        let textW = KeelTypography.measureSingleLine(title, font: titleFont).width
        let h = style == .prominentHeader ? 26 : controlSize.height
        let around = style == .prominentHeader ? 26 : padding.left + padding.right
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
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
        onPress?(bounds)
    }

    override public func mouseUp(with event: NSEvent) {
        isPressed = false
        needsDisplay = true
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 125 {
            onPress?(bounds)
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
public final class KeelSwitch: NSView, KeelThemeable {
    public var isOn: Bool {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            needsDisplay = true
            guard isOn != oldValue else { return }
            let place: CGFloat = isOn ? 1 : 0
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
    }

    /// Where the knob stands on its way: 0 is off, 1 is on.
    @objc private(set) dynamic var knobPlace: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override public static func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? {
        key == "knobPlace" ? CABasicAnimation() : super.defaultAnimation(forKey: key)
    }

    private var isPressed = false {
        didSet { needsDisplay = true }
    }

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
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onToggle: ((Bool) -> Void)?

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
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilitySubrole(.switch)
        setAccessibilityLabel(accessibilityLabel ?? labelText ?? "")
        setAccessibilityValue(isOn ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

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
        isPressed = isEnabled
        _ = toggle()
    }

    override public func mouseUp(with event: NSEvent) {
        isPressed = false
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 49 {
            _ = toggle()
        } else {
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let swSize = KeelMetrics.switchSize
        let trackX = theme.layoutDirection == .rightToLeft ? (rect.maxX - swSize.width) : rect.minX
        let trackRect = CGRect(
            x: trackX,
            y: rect.midY - swSize.height * 0.5,
            width: swSize.width,
            height: swSize.height
        )
        let trackRadius = swSize.height * 0.5

        KeelDrawing.drawFaded(by: isEnabled ? 1 : 0.4) { drawTrackAndKnob(in: trackRect) }
        if isPressed {
            KeelDrawing.fillRoundedRect(trackRect, radius: trackRadius, color: .black.withAlphaComponent(0.12))
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(trackRect, radius: trackRadius, color: theme.focusRing)
        }

        if let labelText, !labelText.isEmpty {
            // The word stays readable while the switch cannot be used.
            let isRTL = theme.layoutDirection == .rightToLeft, x = isRTL ? rect.minX : trackRect.maxX + Self.labelGap
            let width = isRTL ? trackRect.minX - Self.labelGap : rect.maxX - x
            KeelTypography.drawSingleLine(
                labelText, in: CGRect(x: x, y: rect.minY, width: max(0, width), height: rect.height), font: Self.labelFont,
                color: theme.text, alignment: isRTL ? .right : .left
            )
        }
    }

    private func drawTrackAndKnob(in trackRect: CGRect) {
        let swSize = trackRect.size, trackRadius = swSize.height * 0.5
        let trackFill = !isOn ? theme.text.withAlphaComponent(0.16) : isInvalidWhenOn ? theme.dangerFill : theme.tint
        KeelDrawing.fillRoundedRect(trackRect, radius: trackRadius, color: trackFill)
        if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(trackRect, radius: trackRadius, color: edge) }

        let knob = CGSize(width: 21, height: 13)
        let inset = (swSize.height - knob.height) * 0.5
        let place = OffscreenRenderer.isRenderingOffscreen ? (isOn ? 1 : 0) : knobPlace
        let way = (swSize.width - inset * 2 - knob.width) * (theme.layoutDirection == .rightToLeft ? 1 - place : place)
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
        if event.keyCode == 49 {
            _ = toggle()
        } else {
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let boxSize = KeelMetrics.checkboxSize
        let boxX = theme.layoutDirection == .rightToLeft ? (rect.maxX - boxSize) : rect.minX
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
            if theme.layoutDirection == .rightToLeft {
                textRect = CGRect(x: rect.minX, y: rect.minY, width: max(0, boxRect.minX - 6), height: rect.height)
            } else {
                textRect = CGRect(x: boxRect.maxX + 6, y: rect.minY, width: max(0, rect.maxX - (boxRect.maxX + 6)), height: rect.height)
            }
            if wrapsLabel {
                KeelTypography.drawWrapped(
                    labelText,
                    in: textRect,
                    style: .body,
                    color: fg,
                    alignment: theme.layoutDirection == .rightToLeft ? .right : .left
                )
            } else {
                KeelTypography.drawSingleLine(
                    labelText,
                    in: textRect,
                    font: KeelTypography.font(.body),
                    color: fg,
                    alignment: theme.layoutDirection == .rightToLeft ? .right : .left
                )
            }
        }
    }
}
