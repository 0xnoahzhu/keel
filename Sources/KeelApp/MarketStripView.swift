import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `28 pt` read-only Market Index Strip (`SPX`, `NDX`, `RUT`, `VIX`, night `SPY/QQQ/IWM` ETF proxies, inverse red `VIX`,
/// optional `36 × 14` mini-chart, `Frozen` offline tag, and `Edit` shortcut to Settings; `FEATURE-SPEC.md` §1 & §9.1, `strip.html`, `strip.css`).
@MainActor
public final class MarketStripView: KeelFlippedView, KeelThemeable {
    public static let barHeight: CGFloat = 28.0

    public let store: KeelStore
    public let editButton: KeelButton

    public var theme: KeelTheme {
        didSet {
            editButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public private(set) var viewModel: MarketStripViewModel

    private(set) var cellRects: [(item: MarketStripItemViewModel, rect: CGRect)] = []
    private(set) var frozenTagRect: CGRect?
    private var hoveredBaseSymbol: String?
    private var trackingAreaRef: NSTrackingArea?
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let vm = store.marketStrip
        self.viewModel = vm
        self.editButton = KeelButton(
            title: vm.editButtonTitle,
            role: .plain,
            size: .mini,
            accessibilityTitle: store.accessibilityLabels.marketStripEditLabel(),
            theme: theme
        )
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(vm.accessibilityLabel)

        editButton.onAction = { [weak self] in
            self?.store.openMarketStripSettings()
        }
        addSubview(editButton)

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.settings.showMarketStrip
        }) { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: viewModel.isVisible ? Self.barHeight : 0)
    }

    public func reloadFromStore() {
        viewModel = store.marketStrip
        editButton.title = viewModel.editButtonTitle
        editButton.accessibilityTitle = store.accessibilityLabels.marketStripEditLabel()
        setAccessibilityLabel(viewModel.accessibilityLabel)
        // The cells are drawn: VoiceOver hears from the strip itself which prices stand still.
        setAccessibilityValue(viewModel.isFrozen ? viewModel.frozenTooltip : viewModel.items.filter(\.isFrozen).map(\.accessibilityLabel).joined(separator: "\n"))
        isHidden = !viewModel.isVisible
        needsLayout = true
        needsDisplay = true
    }

    private func measureCellWidth(_ item: MarketStripItemViewModel) -> CGFloat {
        let symFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let numFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        var w: CGFloat = 16
        w += KeelTypography.measureSingleLine(item.displaySymbol, font: symFont).width
        if let tagText = item.tagText, !tagText.isEmpty {
            let tagModel = KeelTagModel(text: tagText, tone: tagTone(of: item), isCompact: false)
            w += 6 + KeelTagView.measuredSize(for: tagModel).width
        }
        w += 6 + KeelTypography.measureSingleLine(item.formattedLast, font: numFont).width
        w += 6 + KeelTypography.measureSingleLine(item.formattedChangePercent, font: numFont).width
        if item.miniChart != nil {
            w += 6 + CGFloat(MarketStripViewModel.miniChartWidth)
        }
        return ceil(w)
    }

    private func tagTone(of item: MarketStripItemViewModel) -> KeelTagTone { item.tag == .delayed || item.tag == .noPrice ? .warning : .neutral }

    override public func layout() {
        super.layout()
        let editSize = editButton.intrinsicContentSize
        let editX = max(8, bounds.width - editSize.width - 12)
        editButton.frame = CGRect(
            x: editX,
            y: (bounds.height - editSize.height) * 0.5,
            width: editSize.width,
            height: editSize.height
        )

        var rightLimit = editX - 8
        if let text = viewModel.frozenText {
            let fzModel = KeelTagModel(text: text, tone: .warning, isCompact: false)
            let fzSize = KeelTagView.measuredSize(for: fzModel)
            let fzX = max(8, rightLimit - fzSize.width)
            frozenTagRect = CGRect(
                x: fzX,
                y: (bounds.height - fzSize.height) * 0.5,
                width: fzSize.width,
                height: fzSize.height
            )
            rightLimit = fzX - 8
        } else {
            frozenTagRect = nil
        }

        // Fit ticker cells from left to right; cells that do not fit drop cleanly (`strip.html`).
        cellRects.removeAll()
        var x: CGFloat = 10
        for item in viewModel.items {
            let cellW = measureCellWidth(item)
            if x + cellW > rightLimit { break }
            cellRects.append((item, CGRect(x: x, y: 3, width: cellW, height: 22)))
            x += cellW
        }
    }

    /// The cells are drawn: each is a button of its own for VoiceOver, in the order they stand, and `Edit` after them.
    override public func accessibilityChildren() -> [Any]? {
        guard viewModel.isVisible else { return [] }
        layoutSubtreeIfNeeded()
        return cellRects.map { item, rect in
            let element = PageAccessibilityElement.make(
                label: item.accessibilityLabel, rect: rect, in: self, isSelected: item.isSelectedInPeek,
                onPress: { [weak self] in
                    Task { @MainActor in await self?.store.activateMarketStripCell(baseSymbol: item.baseSymbol, doubleClick: false) }
                }
            )
            element.setAccessibilityHelp(item.tooltip)
            return element
        } + [editButton]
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
        if let fz = frozenTagRect, fz.contains(pt) {
            hoveredBaseSymbol = nil
            toolTip = viewModel.frozenTooltip
            needsDisplay = true
            return
        }
        let hit = cellRects.first(where: { $0.rect.contains(pt) })
        if hit?.item.baseSymbol != hoveredBaseSymbol {
            hoveredBaseSymbol = hit?.item.baseSymbol
            toolTip = hit?.item.tooltip
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredBaseSymbol != nil {
            hoveredBaseSymbol = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    /// An index that is shown in the open preview: Left and Right walk the strip then.
    override public var acceptsFirstResponder: Bool { store.overlays.isPeekOpen }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let hit = cellRects.first(where: { $0.rect.contains(pt) }) else {
            super.mouseDown(with: event)
            return
        }
        let isDouble = (event.clickCount >= 2)
        let baseSymbol = hit.item.baseSymbol
        Task { @MainActor in
            await store.activateMarketStripCell(baseSymbol: baseSymbol, doubleClick: isDouble)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard viewModel.isVisible else { return }
        theme.background.setFill()
        bounds.fill()

        let bottomRule = NSBezierPath()
        bottomRule.lineWidth = 1.0
        bottomRule.move(to: CGPoint(x: 0, y: bounds.maxY - 0.5))
        bottomRule.line(to: CGPoint(x: bounds.width, y: bounds.maxY - 0.5))
        theme.line.setStroke()
        bottomRule.stroke()

        let symFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
        let numFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let isFrozen = viewModel.isFrozen

        for (item, cellRect) in cellRects {
            let isSelected = item.isSelectedInPeek
            if isSelected {
                KeelDrawing.fillRoundedRect(cellRect, radius: 6, color: theme.selectedRowOverlay)
            } else if hoveredBaseSymbol == item.baseSymbol {
                KeelDrawing.fillRoundedRect(cellRect, radius: 6, color: theme.hoverOverlay)
            }

            let isFrozen = isFrozen || item.isFrozen
            let mainFg: NSColor = isFrozen ? theme.muted : theme.text
            let baseChangeColor: NSColor
            switch item.colorRole {
            case .green: baseChangeColor = theme.baseGreen
            case .red: baseChangeColor = theme.danger
            case .neutral: baseChangeColor = theme.muted
            }
            let chgFg = isFrozen ? theme.muted : baseChangeColor

            var cursorX = cellRect.minX + 8
            let symW = KeelTypography.measureSingleLine(item.displaySymbol, font: symFont).width
            KeelTypography.drawSingleLine(
                item.displaySymbol,
                in: CGRect(x: cursorX, y: cellRect.minY, width: symW, height: cellRect.height),
                font: symFont,
                color: mainFg,
                alignment: .left
            )
            cursorX += symW + 6

            if let tagText = item.tagText, !tagText.isEmpty {
                let tagModel = KeelTagModel(text: tagText, tone: tagTone(of: item), isCompact: false)
                let tSize = KeelTagView.measuredSize(for: tagModel)
                let tRect = CGRect(
                    x: cursorX,
                    y: cellRect.midY - tSize.height * 0.5,
                    width: tSize.width,
                    height: tSize.height
                )
                KeelTagView.draw(model: tagModel, in: tRect, theme: theme)
                cursorX += tSize.width + 6
            }

            let lastW = KeelTypography.measureSingleLine(item.formattedLast, font: numFont).width
            KeelTypography.drawSingleLine(
                item.formattedLast,
                in: CGRect(x: cursorX, y: cellRect.minY, width: lastW, height: cellRect.height),
                font: numFont,
                color: mainFg,
                alignment: .left
            )
            cursorX += lastW + 6

            let chgW = KeelTypography.measureSingleLine(item.formattedChangePercent, font: numFont).width
            // A first cell that is squeezed gives up its percentage instead of running under `Edit`.
            guard cursorX + chgW <= cellRect.maxX else { continue }
            KeelTypography.drawSingleLine(
                item.formattedChangePercent,
                in: CGRect(x: cursorX, y: cellRect.minY, width: chgW, height: cellRect.height),
                font: numFont,
                color: chgFg,
                alignment: .left
            )
            cursorX += chgW + 6

            if let mini = item.miniChart, mini.points.count >= 2 {
                let sparkBox = CGRect(
                    x: cursorX,
                    y: cellRect.midY - CGFloat(MarketStripViewModel.miniChartHeight) * 0.5,
                    width: CGFloat(MarketStripViewModel.miniChartWidth),
                    height: CGFloat(MarketStripViewModel.miniChartHeight)
                )
                drawMiniSparkline(mini, in: sparkBox, color: chgFg)
            }
        }

        if let fzRect = frozenTagRect, let text = viewModel.frozenText {
            let fzModel = KeelTagModel(text: text, tone: .warning, isCompact: false)
            KeelTagView.draw(model: fzModel, in: fzRect, theme: theme)
        }
    }

    private func drawMiniSparkline(_ geometry: SparklineGeometry, in box: CGRect, color: NSColor) {
        if geometry.baseY.isFinite {
            let y = box.minY + CGFloat(geometry.baseY)
            let basePath = NSBezierPath()
            basePath.lineWidth = 1.0
            let dashes: [CGFloat] = [2.0, 2.0]
            basePath.setLineDash(dashes, count: dashes.count, phase: 0)
            basePath.move(to: CGPoint(x: box.minX, y: y))
            basePath.line(to: CGPoint(x: box.maxX, y: y))
            theme.faint.setStroke()
            basePath.stroke()
        }

        let linePath = NSBezierPath()
        linePath.lineWidth = 1.2
        linePath.lineJoinStyle = .round
        linePath.lineCapStyle = .round
        for (idx, pt) in geometry.points.enumerated() {
            let p = CGPoint(x: box.minX + CGFloat(pt.x), y: box.minY + CGFloat(pt.y))
            if idx == 0 {
                linePath.move(to: p)
            } else {
                linePath.line(to: p)
            }
        }
        color.setStroke()
        linePath.stroke()
    }
}
