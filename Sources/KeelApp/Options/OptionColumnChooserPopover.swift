import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `220 pt` Liquid Glass popover choosing visible Option Chain columns (`Bid` & `Ask` pinned, plus 9 optional columns)
/// and displaying an inline note when narrow widths omit outer columns (`PLAN.md` A07, `options.html` `options.cols`).
@MainActor
public final class OptionColumnChooserPopover: KeelFlippedView, KeelThemeable {
    public static let popoverId = "options.cols"
    public static let bodyWidth: CGFloat = 220
    public static let rowHeight: CGFloat = 24

    public var title: String {
        didSet {
            bodyView.title = title
            needsLayout = true
            needsDisplay = true
        }
    }

    public var choices: [OptionColumnChoice] {
        didSet {
            bodyView.choices = choices
            needsLayout = true
            needsDisplay = true
        }
    }

    public var droppedColumnsText: String? {
        didSet {
            bodyView.droppedColumnsText = droppedColumnsText
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyView.theme = theme
            needsDisplay = true
        }
    }

    public var onToggleColumn: ((OptionChainColumn) -> Void)?
    public var onClose: (() -> Void)?

    public let popoverView: KeelPopoverView
    private let bodyView: ChooserBodyView

    public init(
        title: String = "",
        choices: [OptionColumnChoice] = [],
        droppedColumnsText: String? = nil,
        theme: KeelTheme = .default
    ) {
        self.title = title
        self.choices = choices
        self.droppedColumnsText = droppedColumnsText
        self.theme = theme
        let body = ChooserBodyView(
            title: title,
            choices: choices,
            droppedColumnsText: droppedColumnsText,
            theme: theme
        )
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)

        body.onToggleColumn = { [weak self] col in
            self?.onToggleColumn?(col)
        }
        popoverView.onCancel = { [weak self] in
            self?.onClose?()
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var measuredBodySize: CGSize {
        let innerWidth = Self.bodyWidth - 12
        return CGSize(
            width: Self.bodyWidth,
            height: 14 + bodyView.measuredHeight(forWidth: innerWidth)
        )
    }

    /// Positions the glass popover below `anchor` inside root `bounds` (`options.js` `KA.place(..., {side: 'bottom', align: 'end'})`).
    @discardableResult
    public func place(at anchor: CGRect, within bounds: CGRect) -> KeelPlacedGeometry {
        frame = bounds
        let geometry = popoverView.place(
            at: anchor,
            bodySize: measuredBodySize,
            preferredSide: .bottom,
            alignment: .end,
            gap: 6,
            bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.layoutSubtreeIfNeeded()
        return geometry
    }

    /// Programmatically toggles a column if unlocked.
    @discardableResult
    public func toggleChoice(_ column: OptionChainColumn) -> Bool {
        guard let item = choices.first(where: { $0.id == column }),
              item.lockedReason == nil else {
            return false
        }
        onToggleColumn?(column)
        return true
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onClose?()
        } else {
            super.mouseDown(with: event)
        }
    }
}

@MainActor
private final class ChooserBodyView: KeelFlippedView, KeelThemeable {
    var title: String {
        didSet { needsDisplay = true }
    }

    var choices: [OptionColumnChoice] {
        didSet { needsDisplay = true }
    }

    var droppedColumnsText: String? {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onToggleColumn: ((OptionChainColumn) -> Void)?

    private var hoveredIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    init(
        title: String,
        choices: [OptionColumnChoice],
        droppedColumnsText: String?,
        theme: KeelTheme
    ) {
        self.title = title
        self.choices = choices
        self.droppedColumnsText = droppedColumnsText
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private let headerHeight: CGFloat = 22

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        var total = headerHeight + CGFloat(choices.count) * OptionColumnChooserPopover.rowHeight
        if let dropped = droppedColumnsText, !dropped.isEmpty {
            let textW = max(80, width - 16)
            let attrs = KeelTypography.attributes(
                style: .callout,
                color: theme.muted,
                lineBreakMode: .byWordWrapping
            )
            let rect = (dropped as NSString).boundingRect(
                with: CGSize(width: textW, height: 200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            total += 8 + ceil(rect.height)
        }
        return ceil(total)
    }

    private func rowRect(at index: Int) -> CGRect {
        CGRect(
            x: 0,
            y: headerHeight + CGFloat(index) * OptionColumnChooserPopover.rowHeight,
            width: bounds.width,
            height: OptionColumnChooserPopover.rowHeight
        )
    }

    override func accessibilityChildren() -> [Any]? {
        choices.enumerated().map { index, choice in
            let press: @MainActor () -> Void = { [weak self] in self?.onToggleColumn?(choice.id) }
            return PageAccessibilityElement.make(
                label: [choice.title, choice.lockedReason ?? ""].filter { !$0.isEmpty }.joined(separator: ", "),
                rect: rowRect(at: index),
                in: self,
                isSelected: choice.isChosen,
                onPress: choice.lockedReason == nil ? press : nil
            )
        }
    }

    override func updateTrackingAreas() {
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

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var hit: Int?
        for idx in choices.indices where rowRect(at: idx).contains(pt) {
            hit = idx
            break
        }
        if hit != hoveredIndex {
            hoveredIndex = hit
            if let hit, choices.indices.contains(hit) {
                toolTip = choices[hit].lockedReason
            } else {
                toolTip = nil
            }
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil {
            hoveredIndex = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for idx in choices.indices where rowRect(at: idx).contains(pt) {
            let item = choices[idx]
            if item.lockedReason == nil {
                onToggleColumn?(item.id)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let titleRect = CGRect(x: 8, y: 0, width: max(0, rect.width - 16), height: headerHeight - 6)
        KeelTypography.drawSingleLine(
            title,
            in: titleRect,
            font: KeelTypography.font(.headline),
            color: theme.glassInk,
            alignment: .left
        )

        let rowFont = KeelTypography.font(.body)
        for (idx, choice) in choices.enumerated() {
            let r = rowRect(at: idx)
            let isLocked = (choice.lockedReason != nil)
            if hoveredIndex == idx && !isLocked {
                KeelDrawing.fillRoundedRect(r, radius: 5, color: theme.hoverOverlay)
            }

            let boxSize: CGFloat = 16
            let boxRect = CGRect(x: r.minX + 8, y: r.midY - boxSize * 0.5, width: boxSize, height: boxSize)
            if choice.isChosen, let context = NSGraphicsContext.current?.cgContext {
                // A box that cannot be changed fades as a whole, so that its check stays light on its ground.
                context.saveGState()
                context.setAlpha(isLocked ? 0.4 : 1)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                KeelDrawing.fillRoundedRect(boxRect, radius: 5, color: theme.tint)
                KeelDrawing.drawCheckmark(in: boxRect.insetBy(dx: 2.5, dy: 2.5), lineWidth: 1.6, color: theme.onTint)
                context.endTransparencyLayer()
                context.restoreGState()
            } else {
                KeelDrawing.fillRoundedRect(boxRect, radius: 5, color: theme.controlFill)
                KeelDrawing.strokeRoundedRect(boxRect, radius: 5, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.2))
            }

            let labelX = boxRect.maxX + 8
            let labelRect = CGRect(x: labelX, y: r.minY, width: max(0, r.maxX - labelX - 6), height: r.height)
            KeelTypography.drawSingleLine(
                choice.title,
                in: labelRect,
                font: rowFont,
                color: isLocked ? theme.glassSecondaryInk : theme.glassInk,
                alignment: .left
            )
        }

        if let dropped = droppedColumnsText, !dropped.isEmpty {
            let topY = headerHeight + CGFloat(choices.count) * OptionColumnChooserPopover.rowHeight + 6
            let dropRect = CGRect(x: 8, y: topY, width: max(0, rect.width - 16), height: max(0, rect.height - topY))
            KeelTypography.drawWrapped(
                dropped,
                in: dropRect,
                style: .callout,
                color: theme.glassSecondaryInk,
                alignment: .left
            )
        }
    }
}
