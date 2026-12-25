import AppKit

/// Axis along which items are dragged into order (`chrome.js` `KA.press`).
public enum KeelReorderAxis: String, Sendable, Hashable, Codable {
    case vertical
    case horizontal
}

/// Live geometry snapshot while an item is lifted and dragged (`chrome.js` `KA.press` `{from, to, d, p}`).
public struct KeelReorderDragState: Sendable, Hashable {
    public let sourceIndex: Int
    public let targetIndex: Int
    public let pointerDelta: CGFloat
    public let itemPitch: CGFloat
    public let axis: KeelReorderAxis

    public init(
        sourceIndex: Int,
        targetIndex: Int,
        pointerDelta: CGFloat,
        itemPitch: CGFloat,
        axis: KeelReorderAxis
    ) {
        self.sourceIndex = sourceIndex
        self.targetIndex = targetIndex
        self.pointerDelta = pointerDelta
        self.itemPitch = itemPitch
        self.axis = axis
    }
}

/// Outcome returned when a pointer press or drag concludes.
public struct KeelReorderEndOutcome: Sendable {
    public let didActivateDrag: Bool
    public let wasCancelled: Bool
    public let committedMove: (from: Int, to: Int)?

    public init(
        didActivateDrag: Bool,
        wasCancelled: Bool,
        committedMove: (from: Int, to: Int)?
    ) {
        self.didActivateDrag = didActivateDrag
        self.wasCancelled = wasCancelled
        self.committedMove = committedMove
    }
}

/// Shared drag-and-keyboard reorder controller for rows, table columns, tabs, and chips (`ANSWERS.md`, `chrome.js` `KA.press`, `A13` item 4).
///
/// Rules enforced:
/// - Movement `< 4 pt` is treated as a normal click and never lifts or reorders.
/// - Movement `>= 4 pt` lifts the pressed item; neighboring items shift by one item pitch (`0.16 s`, or `0 s` under `Reduce Motion`).
/// - `pinnedIndices` (e.g. `0` for `Symbol` column) cannot be lifted and cannot be displaced.
/// - When `canReorderProvider` returns `false` (e.g. sorted list or IB scanner list), dragging `>= 4 pt` changes nothing and invokes `onReorderRefused` once.
/// - Pressing `Esc` during an active drag cancels immediately and restores all items without committing.
/// - Releasing after moving to a new index commits once (`onCommitMove`: one drop = one undo step).
/// - `⌥↑` / `⌥↓` (vertical) and `⌥←` / `⌥→` or `⌘←` / `⌘→` (horizontal) perform the same single-step move via keyboard.
@MainActor
public final class KeelReorderController {
    public var axis: KeelReorderAxis
    public var dragThreshold: CGFloat
    public var pinnedIndices: Set<Int>
    public var theme: KeelTheme

    /// Returns `true` when reordering is permitted; when `false`, a drag attempt `>= 4 pt` fires `onReorderRefused`.
    public var canReorderProvider: (() -> Bool)?
    public var onReorderRefused: (() -> Void)?
    public var onStateChanged: ((KeelReorderDragState?) -> Void)?
    public var onCommitMove: ((_ fromIndex: Int, _ toIndex: Int) -> Void)?

    public private(set) var activeDragState: KeelReorderDragState?

    private struct PressSession {
        let sourceIndex: Int
        let anchorPoint: CGPoint
        let initialScrollOffset: CGFloat
        let slots: [(origin: CGFloat, length: CGFloat)]
        let pitch: CGFloat
        let minDelta: CGFloat
        let maxDelta: CGFloat
        var didCrossThreshold: Bool
        var didNotifyRefusal: Bool
    }

    private var session: PressSession?
    private var animatedNeighborShifts: [Int: CGFloat] = [:]
    private var animationTask: Task<Void, Never>?

    public init(
        axis: KeelReorderAxis = .vertical,
        dragThreshold: CGFloat = KeelMetrics.dragActivationThreshold,
        pinnedIndices: Set<Int> = [],
        theme: KeelTheme = .default
    ) {
        self.axis = axis
        self.dragThreshold = dragThreshold
        self.pinnedIndices = pinnedIndices
        self.theme = theme
    }

    public var hasPendingOrActivePress: Bool {
        session != nil
    }

    public var isDragging: Bool {
        activeDragState != nil
    }

    public var pressedSourceIndex: Int? {
        session?.sourceIndex
    }

    /// Reorders a copy of `elements` moving the element at `fromIndex` to `toIndex` (`KA.moved`).
    public static func moved<T>(_ elements: [T], from fromIndex: Int, to toIndex: Int) -> [T] {
        guard elements.indices.contains(fromIndex),
              elements.indices.contains(toIndex),
              fromIndex != toIndex else {
            return elements
        }
        var copy = elements
        let element = copy.remove(at: fromIndex)
        copy.insert(element, at: toIndex)
        return copy
    }

    /// Begins tracking a pointer press on `sourceIndex`. Does not lift until movement reaches `dragThreshold` (`4 pt`).
    public func beginPress(
        sourceIndex: Int,
        anchorPoint: CGPoint,
        itemFrames: [CGRect],
        scrollOffset: CGFloat = 0
    ) {
        stopNeighborAnimation()
        activeDragState = nil
        KeelPointer.cancelDrag = { [weak self] in self?.cancelActiveDrag() ?? false }

        guard itemFrames.count >= 2,
              itemFrames.indices.contains(sourceIndex),
              !pinnedIndices.contains(sourceIndex) else {
            session = nil
            return
        }

        let slots: [(origin: CGFloat, length: CGFloat)] = itemFrames.map { rect in
            switch axis {
            case .vertical: return (rect.minY, rect.height)
            case .horizontal: return (rect.minX, rect.width)
            }
        }

        let firstMovable = slots.indices.first(where: { !pinnedIndices.contains($0) }) ?? 0
        let lastMovable = slots.indices.last(where: { !pinnedIndices.contains($0) }) ?? (slots.count - 1)
        let source = slots[sourceIndex]

        let gap: CGFloat
        if slots.count >= 2 {
            gap = slots[1].origin - (slots[0].origin + slots[0].length)
        } else {
            gap = 0
        }
        let pitch = max(1, (source.length + gap).rounded())
        let minDelta = slots[firstMovable].origin - source.origin
        let maxDelta = (slots[lastMovable].origin + slots[lastMovable].length) - (source.origin + source.length)

        session = PressSession(
            sourceIndex: sourceIndex,
            anchorPoint: anchorPoint,
            initialScrollOffset: scrollOffset,
            slots: slots,
            pitch: pitch,
            minDelta: minDelta,
            maxDelta: maxDelta,
            didCrossThreshold: false,
            didNotifyRefusal: false
        )
    }

    /// Updates an in-flight pointer drag. Activates lift only once total Euclidean movement reaches `>= 4 pt`.
    public func updateDrag(currentPoint: CGPoint, scrollOffset: CGFloat = 0) {
        guard var curSession = session else { return }

        let dx = currentPoint.x - curSession.anchorPoint.x
        let dy = currentPoint.y - curSession.anchorPoint.y
        let scrollDelta = scrollOffset - curSession.initialScrollOffset
        let distance = hypot(dx, dy + (axis == .vertical ? scrollDelta : 0))

        if !curSession.didCrossThreshold {
            guard distance >= dragThreshold else { return }
            curSession.didCrossThreshold = true
        }

        if let canReorderProvider, !canReorderProvider() {
            if !curSession.didNotifyRefusal {
                curSession.didNotifyRefusal = true
                session = curSession
                onReorderRefused?()
            } else {
                session = curSession
            }
            return
        }

        session = curSession

        let rawAxisDelta = (axis == .horizontal ? dx : dy) + scrollDelta
        let clampedDelta = min(curSession.maxDelta, max(curSession.minDelta, rawAxisDelta))
        let from = curSession.sourceIndex
        let source = curSession.slots[from]

        var target = from
        for j in (from + 1)..<curSession.slots.count where !pinnedIndices.contains(j) {
            let slot = curSession.slots[j]
            if source.origin + source.length + clampedDelta > slot.origin + slot.length * 0.5 {
                target = j
            }
        }
        if target == from && from > 0 {
            for j in stride(from: from - 1, through: 0, by: -1) where !pinnedIndices.contains(j) {
                let slot = curSession.slots[j]
                if source.origin + clampedDelta < slot.origin + slot.length * 0.5 {
                    target = j
                }
            }
        }

        let previousTarget = activeDragState?.targetIndex
        let newState = KeelReorderDragState(
            sourceIndex: from,
            targetIndex: target,
            pointerDelta: clampedDelta.rounded(),
            itemPitch: curSession.pitch,
            axis: axis
        )
        activeDragState = newState

        if previousTarget != target {
            scheduleNeighborTransition(for: newState, totalCount: curSession.slots.count)
        }
        onStateChanged?(newState)
    }

    /// Computes edge auto-scroll step (`±7 pt` within `26 pt` of viewport edges, `chrome.js` line 122).
    public func autoScrollStep(pointerCoordinateInViewport: CGFloat, viewportLength: CGFloat) -> CGFloat {
        isDragging ? Self.edgeStep(pointerCoordinateInViewport: pointerCoordinateInViewport, viewportLength: viewportLength) : 0
    }

    /// The same for a list that keeps its drag elsewhere.
    public static func edgeStep(pointerCoordinateInViewport: CGFloat, viewportLength: CGFloat) -> CGFloat {
        guard viewportLength > 60 else { return 0 }
        if pointerCoordinateInViewport < 26 {
            return -7
        }
        if pointerCoordinateInViewport > viewportLength - 26 {
            return 7
        }
        return 0
    }

    /// Cancels an active or pending drag (`Escape`), snapping every item back without calling `onCommitMove`.
    @discardableResult
    public func cancelActiveDrag() -> Bool {
        guard session != nil || activeDragState != nil else { return false }
        let wasActive = (activeDragState != nil)
        stopNeighborAnimation()
        session = nil
        activeDragState = nil
        animatedNeighborShifts.removeAll()
        if wasActive {
            onStateChanged?(nil)
        }
        return wasActive
    }

    /// Ends the current pointer press/drag, committing a single move if `targetIndex != sourceIndex`.
    @discardableResult
    public func endPress(at point: CGPoint? = nil, scrollOffset: CGFloat = 0) -> KeelReorderEndOutcome {
        KeelPointer.cancelDrag = nil
        if let point, session != nil {
            updateDrag(currentPoint: point, scrollOffset: scrollOffset)
        }
        guard let curSession = session else {
            return KeelReorderEndOutcome(didActivateDrag: false, wasCancelled: false, committedMove: nil)
        }
        let finalDrag = activeDragState
        stopNeighborAnimation()
        session = nil
        activeDragState = nil
        animatedNeighborShifts.removeAll()

        if finalDrag != nil {
            onStateChanged?(nil)
        }

        if let finalDrag, finalDrag.targetIndex != finalDrag.sourceIndex {
            let move = (from: finalDrag.sourceIndex, to: finalDrag.targetIndex)
            onCommitMove?(move.from, move.to)
            return KeelReorderEndOutcome(didActivateDrag: true, wasCancelled: false, committedMove: move)
        }

        return KeelReorderEndOutcome(
            didActivateDrag: curSession.didCrossThreshold,
            wasCancelled: false,
            committedMove: nil
        )
    }

    /// Performs a single-step keyboard reorder (`⌥↑`/`⌥↓` or `⌘←`/`⌘→`), respecting pinned items and refusal rules.
    @discardableResult
    public func moveByKeyboard(from index: Int, delta: Int, itemCount: Int) -> Bool {
        guard delta != 0,
              index >= 0,
              index < itemCount,
              !pinnedIndices.contains(index) else {
            return false
        }
        if let canReorderProvider, !canReorderProvider() {
            onReorderRefused?()
            return false
        }
        let target = index + (delta > 0 ? 1 : -1)
        guard target >= 0, target < itemCount, !pinnedIndices.contains(target) else {
            return false
        }
        onCommitMove?(index, target)
        return true
    }

    /// Returns true if `index` is currently the lifted item following the pointer.
    public func isItemLifted(at index: Int) -> Bool {
        activeDragState?.sourceIndex == index
    }

    /// Returns the translation offset (in points along `axis`) for `index` during an active drag (`chrome.js` `KA.pressSty`).
    public func translation(forItemAt index: Int) -> CGFloat {
        guard let state = activeDragState else { return 0 }
        if index == state.sourceIndex {
            return state.pointerDelta
        }
        if let animated = animatedNeighborShifts[index] {
            return animated
        }
        return targetNeighborShift(for: index, state: state)
    }

    private func targetNeighborShift(for index: Int, state: KeelReorderDragState) -> CGFloat {
        if pinnedIndices.contains(index) || index == state.sourceIndex {
            return 0
        }
        if index > state.sourceIndex && index <= state.targetIndex {
            return -state.itemPitch
        }
        if index < state.sourceIndex && index >= state.targetIndex {
            return state.itemPitch
        }
        return 0
    }

    private func scheduleNeighborTransition(for state: KeelReorderDragState, totalCount: Int) {
        stopNeighborAnimation()
        let duration = theme.reorderAnimationDuration
        guard duration > 0.001 else {
            animatedNeighborShifts.removeAll()
            return
        }

        var startShifts: [Int: CGFloat] = [:]
        var endShifts: [Int: CGFloat] = [:]
        for idx in 0..<totalCount where idx != state.sourceIndex {
            startShifts[idx] = animatedNeighborShifts[idx] ?? 0
            endShifts[idx] = targetNeighborShift(for: idx, state: state)
        }
        animatedNeighborShifts = startShifts

        let startTime = ProcessInfo.processInfo.systemUptime
        animationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self, let active = self.activeDragState else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - startTime
                if elapsed >= duration {
                    self.animationTask = nil
                    self.animatedNeighborShifts.removeAll()
                    self.onStateChanged?(active)
                    return
                }
                let t = CGFloat(min(1.0, max(0.0, elapsed / duration)))
                let eased = 1.0 - pow(1.0 - t, 3)
                for (idx, endVal) in endShifts {
                    let s0 = startShifts[idx] ?? 0
                    self.animatedNeighborShifts[idx] = s0 + (endVal - s0) * eased
                }
                self.onStateChanged?(active)
            }
        }
    }

    private func stopNeighborAnimation() {
        animationTask?.cancel()
        animationTask = nil
    }
}

/// Horizontal draggable chip strip (`Settings › General › Market Strip`, `ANSWERS.md`, `A13` item 2 & 4).
///
/// Supports pointer drag (`>= 4 pt` lift, `0.16 s` neighbor room, `Esc` revert) as well as `⌘←` / `⌘→` and `⌥←` / `⌥→`.
public final class KeelReorderableChipStripView: NSView, KeelThemeable {
    public struct Item: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let accessibilityLabel: String?
        public let removeAccessibilityLabel: String?
        public let showsRemoveButton: Bool

        public init(
            id: String,
            title: String,
            accessibilityLabel: String? = nil,
            removeAccessibilityLabel: String? = nil,
            showsRemoveButton: Bool = true
        ) {
            self.id = id
            self.title = title
            self.accessibilityLabel = accessibilityLabel
            self.removeAccessibilityLabel = removeAccessibilityLabel
            self.showsRemoveButton = showsRemoveButton
        }
    }

    public var items: [Item] {
        didSet { rebuildChips() }
    }

    public var selectedIndex: Int? {
        didSet { updateChipStates() }
    }

    public let reorderController: KeelReorderController

    public var theme: KeelTheme {
        didSet {
            reorderController.theme = theme
            for chip in chipViews { chip.theme = theme }
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onReorder: ((_ fromIndex: Int, _ toIndex: Int) -> Void)?
    public var onRemoveItem: ((String) -> Void)?
    public var onSelectItem: ((String) -> Void)?

    private var chipViews: [KeelChip] = []
    private var restingChipFrames: [CGRect] = []

    public init(
        items: [Item],
        theme: KeelTheme = .default,
        onReorder: ((_ fromIndex: Int, _ toIndex: Int) -> Void)? = nil,
        onRemoveItem: ((String) -> Void)? = nil
    ) {
        self.items = items
        self.theme = theme
        self.onReorder = onReorder
        self.onRemoveItem = onRemoveItem
        self.reorderController = KeelReorderController(axis: .horizontal, theme: theme)
        super.init(frame: .zero)
        reorderController.onStateChanged = { [weak self] _ in
            self?.applyDragTransforms()
        }
        reorderController.onCommitMove = { [weak self] from, to in
            guard let self else { return }
            self.items = KeelReorderController.moved(self.items, from: from, to: to)
            self.selectedIndex = to
            self.onReorder?(from, to)
        }
        rebuildChips()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    override public var intrinsicContentSize: NSSize {
        let gap: CGFloat = 6
        var totalW: CGFloat = 0
        for (idx, chip) in chipViews.enumerated() {
            if idx > 0 { totalW += gap }
            totalW += chip.intrinsicContentSize.width
        }
        return NSSize(width: max(60, ceil(totalW)), height: 28)
    }

    public func chipFrames() -> [CGRect] {
        restingChipFrames
    }

    private func rebuildChips() {
        for v in chipViews { v.removeFromSuperview() }
        chipViews.removeAll()

        for (idx, item) in items.enumerated() {
            let itemId = item.id
            let chip = KeelChip(
                title: item.title,
                isSelected: selectedIndex == idx,
                showsRemoveButton: item.showsRemoveButton,
                accessibilityLabel: item.accessibilityLabel ?? item.title,
                removeAccessibilityLabel: item.removeAccessibilityLabel,
                theme: theme,
                onSelect: { [weak self] in
                    self?.selectedIndex = idx
                    self?.onSelectItem?(itemId)
                },
                onRemove: { [weak self] in
                    self?.onRemoveItem?(itemId)
                }
            )
            chip.showsSelectionAsFocus = true
            addSubview(chip)
            chipViews.append(chip)
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func updateChipStates() {
        for (idx, chip) in chipViews.enumerated() {
            chip.isSelected = (selectedIndex == idx)
        }
    }

    override public func layout() {
        super.layout()
        let gap: CGFloat = 6
        var x: CGFloat = 0
        var computed: [CGRect] = []
        let cy = bounds.height * 0.5
        for chip in chipViews {
            let s = chip.intrinsicContentSize
            let frame = CGRect(x: x, y: cy - s.height * 0.5, width: s.width, height: s.height)
            computed.append(frame)
            x += s.width + gap
        }
        restingChipFrames = computed
        applyDragTransforms()
    }

    private func applyDragTransforms() {
        for (idx, chip) in chipViews.enumerated() where idx < restingChipFrames.count {
            let dx = reorderController.translation(forItemAt: idx)
            let lifted = reorderController.isItemLifted(at: idx)
            chip.isLifted = lifted
            chip.frame = restingChipFrames[idx].offsetBy(dx: dx, dy: 0)
            if lifted {
                addSubview(chip, positioned: .above, relativeTo: nil)
            }
        }
        needsDisplay = true
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview != nil ? convert(point, from: superview) : point
        guard bounds.contains(local) else { return nil }
        for (idx, chip) in chipViews.enumerated() {
            let inChip = chip.convert(local, from: self)
            if chip.showsRemoveButton && chip.removeHitRect.contains(inChip) {
                return chip
            }
            _ = idx
        }
        return self
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = restingChipFrames.firstIndex(where: { $0.contains(pt) }) else { return }
        selectedIndex = idx
        reorderController.beginPress(sourceIndex: idx, anchorPoint: pt, itemFrames: restingChipFrames)
    }

    override public func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        reorderController.updateDrag(currentPoint: pt)
    }

    override public func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let pressed = reorderController.pressedSourceIndex
        let outcome = reorderController.endPress(at: pt)
        if !outcome.didActivateDrag, let pressed, pressed < items.count {
            onSelectItem?(items[pressed].id)
        }
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53, reorderController.cancelActiveDrag() {
            return
        }
        let cur = selectedIndex ?? 0
        let mods = event.modifierFlags
        if mods.contains(.command) || mods.contains(.option) {
            if event.keyCode == 123 {
                _ = reorderController.moveByKeyboard(from: cur, delta: -1, itemCount: items.count)
                return
            } else if event.keyCode == 124 {
                _ = reorderController.moveByKeyboard(from: cur, delta: 1, itemCount: items.count)
                return
            }
        }
        super.keyDown(with: event)
    }
}
