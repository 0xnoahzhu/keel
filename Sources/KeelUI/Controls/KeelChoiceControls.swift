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

    /// Every segment is as wide as its own title needs, instead of all as wide as the longest.
    public let fitsTitles: Bool

    private var hoveredIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    public init(
        segments: [KeelSegmentItem],
        selectedId: String? = nil,
        visualStyle: VisualStyle = .content,
        size: KeelControlSize = .medium,
        fitsTitles: Bool = false,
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
        if fitsTitles {
            return NSSize(width: fittedWidths().reduce(0, +) + 4, height: h)
        }
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .semibold)
        var maxSegWidth: CGFloat = 34
        for seg in segments {
            if !seg.title.isEmpty {
                let w = KeelTypography.measureSingleLine(seg.title, font: font).width + 20
                maxSegWidth = max(maxSegWidth, w)
            } else {
                maxSegWidth = max(maxSegWidth, 34)
            }
        }
        return NSSize(width: ceil(maxSegWidth * CGFloat(segments.count) + 4), height: h)
    }

    private func fittedWidths() -> [CGFloat] {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .semibold)
        return segments.map { ceil(KeelTypography.measureSingleLine($0.title, font: font).width) + 16 }
    }

    /// Left edge and width of each segment, from left to right.
    private func segmentSpans(from minX: CGFloat, width: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        let shares = fitsTitles ? fittedWidths() : Array(repeating: 1, count: segments.count)
        let scale = width / max(1, shares.reduce(0, +))
        var x = minX
        return shares.map { share in
            defer { x += share * scale }
            return (x, share * scale)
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
            _ = selectSegment(id: segments[idx].id)
        }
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
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = visualStyle == .toolbarGlass ? rect.height * 0.5 : controlSize.cornerRadius

        switch visualStyle {
        case .content:
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        case .toolbarGlass:
            let fill = theme.glassFill(
                for: .capsule,
                isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
            )
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.glassBorderRing)
        }

        guard !segments.isEmpty else { return }
        let inset: CGFloat = visualStyle == .toolbarGlass ? 4 : 2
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

            if visualStyle == .toolbarGlass && visualIdx > 0 {
                let div = NSBezierPath()
                div.lineWidth = 1.0
                div.move(to: CGPoint(x: segRect.minX, y: segRect.minY + 4))
                div.line(to: CGPoint(x: segRect.minX, y: segRect.maxY - 4))
                theme.glassBorderRing.setStroke()
                div.stroke()
            }

            if isSelected {
                let pillColor = visualStyle == .toolbarGlass ? theme.glassSelectedPill : theme.tint
                KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: pillColor)
            } else if hoveredIndex == logicalIdx && isEnabled && seg.isEnabled {
                KeelDrawing.fillRoundedRect(segRect, radius: innerRadius, color: theme.hoverOverlay)
            }

            let weight: NSFont.Weight = isSelected ? .semibold : .regular
            let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: weight)
            let fg: NSColor
            if !isEnabled || !seg.isEnabled {
                fg = theme.muted.withAlphaComponent(0.45)
            } else if isSelected {
                fg = visualStyle == .toolbarGlass ? theme.glassInk : theme.onTint
            } else {
                fg = visualStyle == .toolbarGlass ? theme.glassInk : theme.text
            }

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

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }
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

    public var onSelectTab: ((String) -> Void)?
    public var onReorderTabs: ((_ fromIndex: Int, _ toIndex: Int) -> Void)?

    public init(
        tabs: [KeelTabItem],
        selectedTabId: String? = nil,
        style: Style = .content,
        equalWidths: Bool = false,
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
        let frames = naturalTabWidths()
        let total = frames.reduce(0, +) + 6
        return NSSize(width: max(60, ceil(total)), height: h)
    }

    private func naturalTabWidths() -> [CGFloat] {
        guard !tabs.isEmpty else { return [] }
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold)
        let countFont = KeelTypography.systemFont(ofSize: 11, weight: .regular)
        let raw = tabs.map { item -> CGFloat in
            var w = KeelTypography.measureSingleLine(item.title, font: titleFont).width + 22
            if let count = item.countText, !count.isEmpty {
                w += 6 + KeelTypography.measureSingleLine(count, font: countFont).width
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
        let inset: CGFloat = style == .toolbarGlass ? 4 : 3
        let inner = bounds.insetBy(dx: inset, dy: inset)
        let natural = naturalTabWidths()
        let naturalSum = max(1, natural.reduce(0, +))
        var x = inner.minX
        var rects: [CGRect] = []
        for w in natural {
            let scaledW = equalWidths ? (inner.width / CGFloat(tabs.count)) : (inner.width * (w / naturalSum))
            rects.append(CGRect(x: x, y: inner.minY, width: scaledW, height: inner.height))
            x += scaledW
        }
        if theme.layoutDirection == .rightToLeft {
            rects.reverse()
        }
        return rects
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

        switch style {
        case .content:
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 0.75, color: theme.line)
        case .toolbarGlass:
            let fill = theme.glassFill(
                for: .capsule,
                isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
            )
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.glassBorderRing)
        }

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
                KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: theme.liftedSurface)
                KeelDrawing.strokeRoundedRect(tabRect, radius: pillRadius, lineWidth: 1.0, color: theme.accent)
            } else if isSelected {
                let pillColor = style == .toolbarGlass ? theme.glassSelectedPill : theme.panel
                KeelDrawing.fillRoundedRect(tabRect, radius: pillRadius, color: pillColor)
                if style == .content {
                    KeelDrawing.strokeRoundedRect(tabRect, radius: pillRadius, lineWidth: 0.75, color: theme.line)
                }
            }

            let titleFont = KeelTypography.systemFont(ofSize: 13, weight: isSelected ? .semibold : .regular)
            let titleColor = item.isEnabled
                ? (style == .toolbarGlass ? theme.glassInk : theme.text)
                : theme.muted.withAlphaComponent(0.45)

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
                KeelTypography.drawSingleLine(item.title, in: tabRect.insetBy(dx: 6, dy: 0), font: titleFont, color: titleColor, alignment: .center)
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
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .medium)
        let title = selectedOption?.title ?? ""
        let textW = KeelTypography.measureSingleLine(title, font: font).width
        return NSSize(width: max(68, ceil(textW + 34)), height: controlSize.height)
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
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

        switch style {
        case .bordered:
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
            if isHovered && isEnabled {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
            }
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        case .plainFormRow:
            if isHovered && isEnabled {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
            }
            if theme.showBorders {
                KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
            }
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.45)
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .medium)
        let title = selectedOption?.title ?? ""
        let textRect = CGRect(x: rect.minX + 9, y: rect.minY, width: max(0, rect.width - 30), height: rect.height)
        KeelTypography.drawSingleLine(
            title,
            in: textRect,
            font: font,
            color: fg,
            alignment: style == .plainFormRow ? .right : .left
        )

        let chevronCircle = CGRect(x: rect.maxX - 21, y: rect.midY - 9, width: 18, height: 18)
        if style == .plainFormRow {
            KeelDrawing.fillRoundedRect(chevronCircle, radius: 9, color: theme.controlSubtleFill)
        }
        KeelDrawing.drawChevron(direction: .upDown, in: chevronCircle, lineWidth: 1.3, color: isEnabled ? theme.muted : fg)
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
            return KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .medium)
        }
    }

    override public var intrinsicContentSize: NSSize {
        let textW = KeelTypography.measureSingleLine(title, font: titleFont).width
        let h = style == .prominentHeader ? 26 : controlSize.height
        return NSSize(width: ceil(textW + 26), height: h)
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
        onPress?(bounds)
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
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

        if style == .bordered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        } else if theme.showBorders {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        }

        if isHovered && isEnabled {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
        }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let fg: NSColor
        if !isEnabled {
            fg = theme.muted.withAlphaComponent(0.45)
        } else if style == .prominentHeader {
            fg = theme.glassInk
        } else {
            fg = theme.text
        }
        let textRect = CGRect(x: rect.minX + 8, y: rect.minY, width: max(0, rect.width - 24), height: rect.height)
        KeelTypography.drawSingleLine(title, in: textRect, font: titleFont, color: fg, alignment: .left)

        let chevRect = CGRect(x: rect.maxX - 17, y: rect.midY - 6, width: 12, height: 12)
        KeelDrawing.drawChevron(direction: .down, in: chevRect, lineWidth: 1.4, color: isEnabled ? theme.muted : fg)
    }
}

// MARK: - Switch (`sw`) and Checkbox (`chk`)

/// Measured `36 × 16` pt toggle switch (`MACOS27-MEASURED.md` §5, `ticket.css` `.sw.on.tk-bad`).
public final class KeelSwitch: NSView, KeelThemeable {
    public var isOn: Bool {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            needsDisplay = true
        }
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
        let font = KeelTypography.font(.body)
        let textW = KeelTypography.measureSingleLine(labelText, font: font).width
        return NSSize(width: ceil(base.width + 8 + textW), height: max(22, base.height))
    }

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
        _ = toggle()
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

        let trackFill: NSColor
        if isOn {
            trackFill = isInvalidWhenOn ? theme.danger : theme.tint
        } else {
            trackFill = theme.sunk
        }
        let alpha: CGFloat = isEnabled ? 1.0 : 0.42
        KeelDrawing.fillRoundedRect(trackRect, radius: trackRadius, color: trackFill.withAlphaComponent(trackFill.alphaComponent * alpha))
        if !isOn || theme.showBorders {
            KeelDrawing.strokeRoundedRect(trackRect, radius: trackRadius, lineWidth: 1.0, color: theme.line.withAlphaComponent(alpha))
        }

        let knobSize: CGFloat = 12.5
        let inset: CGFloat = (swSize.height - knobSize) * 0.5
        let knobOnRight = (theme.layoutDirection == .rightToLeft) ? !isOn : isOn
        let knobX = knobOnRight ? (trackRect.maxX - inset - knobSize) : (trackRect.minX + inset)
        let knobRect = CGRect(x: knobX, y: trackRect.minY + inset, width: knobSize, height: knobSize)
        KeelDrawing.fillRoundedRect(knobRect, radius: knobSize * 0.5, color: NSColor.white.withAlphaComponent(alpha))

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(trackRect.insetBy(dx: -1, dy: -1), radius: trackRadius + 1, color: theme.focusRing)
        }

        if let labelText, !labelText.isEmpty {
            let fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.45)
            let textRect: CGRect
            if theme.layoutDirection == .rightToLeft {
                textRect = CGRect(x: rect.minX, y: rect.minY, width: max(0, trackRect.minX - 8), height: rect.height)
            } else {
                textRect = CGRect(x: trackRect.maxX + 8, y: rect.minY, width: max(0, rect.maxX - (trackRect.maxX + 8)), height: rect.height)
            }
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
        _ = toggle()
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
        let alpha: CGFloat = isEnabled ? 1.0 : 0.42

        switch state {
        case .off:
            KeelDrawing.fillRoundedRect(boxRect, radius: 4, color: theme.controlFill.withAlphaComponent(alpha))
            let border = theme.increaseContrast ? theme.text.withAlphaComponent(0.6 * alpha) : theme.muted.withAlphaComponent(0.55 * alpha)
            KeelDrawing.strokeRoundedRect(boxRect, radius: 4, lineWidth: 1.0, color: border)
        case .on:
            KeelDrawing.fillRoundedRect(boxRect, radius: 4, color: theme.tint.withAlphaComponent(alpha))
            KeelDrawing.drawCheckmark(in: boxRect, lineWidth: 1.7, color: theme.onTint.withAlphaComponent(alpha))
        case .mixed:
            KeelDrawing.fillRoundedRect(boxRect, radius: 4, color: theme.tint.withAlphaComponent(alpha))
            let dash = CGRect(x: boxRect.midX - 4, y: boxRect.midY - 0.9, width: 8, height: 1.8)
            KeelDrawing.fillRoundedRect(dash, radius: 0.9, color: theme.onTint.withAlphaComponent(alpha))
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(boxRect.insetBy(dx: -1, dy: -1), radius: 5, color: theme.focusRing)
        }

        if !labelText.isEmpty {
            let fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.45)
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
