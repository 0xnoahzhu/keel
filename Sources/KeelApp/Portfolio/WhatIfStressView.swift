import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Portfolio `What-If` beta-weighted stress bar & Core Graphics `−20%..+20%` P&L curve (`PLAN.md` A02, `portfolio-whatif-dark.png`, `account.html` / `account.css` / `account.js`).
@MainActor
public final class WhatIfStressView: KeelFlippedView, KeelThemeable, KeelChoiceSurface {
    public static let preferredBarHeight: CGFloat = 250

    public var viewModel: WhatIfStressViewModel {
        didSet {
            syncFromViewModel()
        }
    }

    public var localizer: Localizer {
        didSet {
            syncLocalizedTitles()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            resetButton.theme = theme
            closeButton.theme = theme
            moveField.theme = theme
            sliderView.theme = theme
            presetControl.theme = theme.onChoiceSurface
            wholeAccountButton.theme = theme
            plotCanvasView.theme = theme
            needsDisplay = true
        }
    }

    public var onChangeMovePercent: ((Double) -> Void)?
    public var onTypeMoveText: ((String) -> Void)?
    public var onCommitMoveText: (() -> Void)?
    public var onNudgeMove: ((_ direction: Int, _ isShift: Bool) -> Void)?
    public var onResetMove: (() -> Void)?
    public var onCloseWhatIf: (() -> Void)?
    public var onSelectWholeAccount: (() -> Void)?
    public var onSelectContributorPosition: ((String) -> Void)?

    private let resetButton: KeelButton
    private let closeButton: KeelButton
    private let moveField: KeelTextField
    private let sliderView: KeelSlider
    let presetControl: KeelSegmentedControl
    private let wholeAccountButton: KeelButton
    private let plotCanvasView: WhatIfPlotCanvasView

    private var leftColFrame: CGRect = .zero
    private var midColFrame: CGRect = .zero
    private var rightColFrame: CGRect = .zero
    private var rightRowPitch: CGFloat = 24
    private var contributorRowFrames: [(id: String, rect: CGRect)] = []
    private var hoveredContributorId: String?
    private var trackingAreaRef: NSTrackingArea?

    public init(
        viewModel: WhatIfStressViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default
    ) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme

        self.resetButton = KeelButton(
            title: localizer.string("portfolio.whatif.reset"),
            role: .destructive,
            size: .small,
            theme: theme
        )
        self.closeButton = KeelButton(
            title: localizer.string("portfolio.whatif.close"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.moveField = KeelTextField(
            text: viewModel.moveInputText,
            accessibilityLabel: localizer.string("portfolio.whatif.marketMove"),
            size: .small,
            alignment: .right,
            theme: theme
        )
        self.moveField.usesFiguresFont = true
        self.sliderView = KeelSlider(value: viewModel.movePercent, minValue: -20, maxValue: 20, theme: theme)
        self.sliderView.neutralValue = 0
        self.sliderView.isContinuous = true
        self.sliderView.setAccessibilityLabel(localizer.string("portfolio.whatif.marketMove"))
        self.presetControl = KeelSegmentedControl(
            segments: Self.presetSegments(from: viewModel.presetSteps),
            selectedId: Self.selectedPresetId(from: viewModel.presetSteps),
            visualStyle: .content,
            size: .small,
            fitsTitles: false,
            accessibilityLabel: localizer.string("portfolio.whatif.marketMove"),
            theme: theme.onChoiceSurface
        )
        self.presetControl.selectedId = Self.selectedPresetId(from: viewModel.presetSteps)
        self.wholeAccountButton = KeelButton(
            title: localizer.string("portfolio.whatif.wholeAccount"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.plotCanvasView = WhatIfPlotCanvasView(viewModel: viewModel, theme: theme)

        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("portfolio.whatif.title"))

        addSubview(resetButton)
        addSubview(closeButton)
        addSubview(moveField)
        addSubview(sliderView)
        addSubview(presetControl)
        addSubview(wholeAccountButton)
        addSubview(plotCanvasView)

        resetButton.onAction = { [weak self] in self?.onResetMove?() }
        closeButton.onAction = { [weak self] in self?.onCloseWhatIf?() }
        wholeAccountButton.onAction = { [weak self] in self?.onSelectWholeAccount?() }
        presetControl.onSelect = { [weak self] id in
            guard let self,
                  let step = self.viewModel.presetSteps.first(where: { Self.presetId($0.movePercent) == id }) else { return }
            self.onChangeMovePercent?(step.movePercent)
        }

        moveField.onTextChanged = { [weak self] txt in
            self?.onTypeMoveText?(txt)
        }
        moveField.onCommit = { [weak self] _ in
            self?.onCommitMoveText?()
        }
        moveField.onLeave = { [weak self] _ in self?.onCommitMoveText?() }
        moveField.onCancel = { [weak self] in
            self?.onCloseWhatIf?()
        }
        moveField.onStep = { [weak self] direction, isLarge in self?.onNudgeMove?(direction, isLarge) }
        sliderView.target = self
        sliderView.action = #selector(sliderChanged(_:))
        plotCanvasView.onScrubMovePercent = { [weak self] pct in
            self?.onChangeMovePercent?(pct)
        }

        syncHelp()
        syncFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        onChangeMovePercent?(WhatIfEngine.clampMove(sender.doubleValue))
    }

    private func syncLocalizedTitles() {
        resetButton.title = localizer.string("portfolio.whatif.reset")
        closeButton.title = localizer.string("portfolio.whatif.close")
        wholeAccountButton.title = localizer.string("portfolio.whatif.wholeAccount")
        sliderView.setAccessibilityLabel(localizer.string("portfolio.whatif.marketMove"))
        presetControl.setAccessibilityLabel(localizer.string("portfolio.whatif.marketMove"))
        setAccessibilityLabel(localizer.string("portfolio.whatif.title"))
        syncHelp()
    }

    private func syncHelp() {
        resetButton.customToolTip = localizer.string("portfolio.whatif.tip.reset")
        closeButton.customToolTip = localizer.string("portfolio.whatif.tip.close")
        wholeAccountButton.customToolTip = localizer.string("portfolio.whatif.tip.wholeAccount")
        sliderView.toolTip = localizer.string("portfolio.whatif.tip.slider")
    }

    /// Where the figures after the move stand, and the sentence about them.
    private var marginFrame: CGRect {
        let gap: CGFloat = (rightRowPitch <= 20) ? 6 : 8
        let top = (contributorRowFrames.last?.rect.maxY ?? (rightColFrame.minY + 42)) + gap
        return CGRect(x: rightColFrame.minX, y: top, width: rightColFrame.width, height: max(0, rightColFrame.maxY - top))
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        let note = viewModel.sumNote
        guard marginFrame.contains(point) else { return note ?? "" }
        return [localizer.string("portfolio.whatif.tip.margin"), note].compactMap(\.self).joined(separator: "\n")
    }

    private static func presetId(_ movePercent: Double) -> String {
        String(format: "%.1f", movePercent)
    }

    private static func presetSegments(from steps: [WhatIfPresetButtonViewModel]) -> [KeelSegmentItem] {
        steps.map { step in
            KeelSegmentItem(
                id: presetId(step.movePercent),
                title: step.label,
                accessibilityLabel: step.label
            )
        }
    }

    private static func selectedPresetId(from steps: [WhatIfPresetButtonViewModel]) -> String? {
        steps.first(where: \.isSelected).map { presetId($0.movePercent) }
    }

    private func syncFromViewModel() {
        if moveField.text != viewModel.moveInputText {
            moveField.text = viewModel.moveInputText
        }
        if abs(sliderView.doubleValue - viewModel.movePercent) > 1e-6 {
            sliderView.doubleValue = viewModel.movePercent
        }
        let segments = Self.presetSegments(from: viewModel.presetSteps)
        if presetControl.segments != segments {
            presetControl.segments = segments
        }
        let chosen = Self.selectedPresetId(from: viewModel.presetSteps)
        if presetControl.selectedId != chosen {
            presetControl.selectedId = chosen
        }
        presetControl.isHidden = viewModel.presetSteps.isEmpty
        wholeAccountButton.isHidden = (viewModel.focusUnderlyingSymbol == nil)
        plotCanvasView.viewModel = viewModel
        needsLayout = true
        needsDisplay = true
    }

    private var rowHeight: CGFloat { KeelControlSize.small.height }

    private struct LayoutGeometry {
        let left: CGRect
        let mid: CGRect
        let right: CGRect
        let rightRowPitch: CGFloat
        let totalHeight: CGFloat
    }

    private func provenanceHeight(forWidth width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let attrs = KeelTypography.attributes(
            style: .subheadline,
            color: theme.muted,
            lineBreakMode: .byWordWrapping
        )
        let text = localizer.string("portfolio.whatif.provenance") as NSString
        return ceil(text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            attributes: attrs
        ).height)
    }

    private func computeLayout(forWidth width: CGFloat, availableHeight: CGFloat?) -> LayoutGeometry {
        let padX: CGFloat = 12
        let padY: CGFloat = 10
        let gap: CGFloat = 16
        let innerW = max(180, width - padX * 2)

        let contribCount = CGFloat(viewModel.topContributors.count)
        let metricCount = CGFloat(viewModel.afterAccountMetrics.count)

        if innerW >= 632 {
            // Wide 3-column layout (`TEXT-SIZES.md` §5 10:00): panel is as high as its content so the last line is never cut.
            let pitch: CGFloat = 24
            let spare = innerW - gap * 2 - (240 + 260 + 220)
            let leftW = min(300, max(210, 240 + spare / 4)).rounded(.down)
            let rightW = min(300, max(210, 220 + (spare - (leftW - 240)) / 3)).rounded(.down)
            let midW = max(180, innerW - leftW - rightW - gap * 2)
            let leftH = 132 + provenanceHeight(forWidth: leftW) + 4
            let rightH = 42 + contribCount * pitch + 8 + 16 + metricCount * pitch + 2
            let naturalH = ceil(max(Self.preferredBarHeight, max(leftH, rightH) + padY * 2))
            let totalH = availableHeight ?? naturalH
            let innerH = max(120, totalH - padY * 2)
            let left = CGRect(x: padX, y: padY, width: leftW, height: innerH)
            let mid = CGRect(x: left.maxX + gap, y: padY, width: midW, height: innerH)
            let right = CGRect(x: mid.maxX + gap, y: padY, width: rightW, height: innerH)
            return LayoutGeometry(left: left, mid: mid, right: right, rightRowPitch: pitch, totalHeight: naturalH)
        }

        if innerW >= 436 {
            // Medium 2-row layout (e.g. beside docked preview): controls + summary/contributors on top, chart full width below.
            let colGap: CGFloat = 14
            let pitch: CGFloat = 22
            let rightW = min(300, max(220, floor((innerW - colGap) * 0.52)))
            let leftW = max(180, innerW - colGap - rightW)
            let leftH = 132 + provenanceHeight(forWidth: leftW) + 4
            let rightH = 42 + contribCount * pitch + 8 + 16 + metricCount * pitch
            let topH = ceil(max(leftH, rightH))
            let midH: CGFloat = 122
            let left = CGRect(x: padX, y: padY, width: leftW, height: topH)
            let right = CGRect(x: left.maxX + colGap, y: padY, width: rightW, height: topH)
            let mid = CGRect(x: padX, y: padY + topH + 10, width: innerW, height: midH)
            return LayoutGeometry(left: left, mid: mid, right: right, rightRowPitch: pitch, totalHeight: mid.maxY + padY)
        }

        // Narrow stacked layout (e.g. 960 wide beside docked preview): every band stays strictly inside `innerW`.
        let pitch: CGFloat = 20
        let leftH = ceil(132 + provenanceHeight(forWidth: innerW) + 2)
        let midH: CGFloat = 104
        let rightH = ceil(42 + contribCount * pitch + 6 + 16 + metricCount * pitch)
        let left = CGRect(x: padX, y: padY, width: innerW, height: leftH)
        let mid = CGRect(x: padX, y: left.maxY + 8, width: innerW, height: midH)
        let right = CGRect(x: padX, y: mid.maxY + 8, width: innerW, height: rightH)
        return LayoutGeometry(left: left, mid: mid, right: right, rightRowPitch: pitch, totalHeight: right.maxY + padY)
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeLayout(forWidth: width, availableHeight: nil).totalHeight
    }

    override public func layout() {
        super.layout()
        let geom = computeLayout(forWidth: bounds.width, availableHeight: bounds.height)
        leftColFrame = geom.left
        midColFrame = geom.mid
        rightColFrame = geom.right
        rightRowPitch = geom.rightRowPitch

        // Left column controls
        let closeSize = closeButton.intrinsicContentSize
        let resetSize = resetButton.intrinsicContentSize
        closeButton.frame = CGRect(x: leftColFrame.maxX - closeSize.width, y: leftColFrame.minY, width: closeSize.width, height: rowHeight)
        resetButton.frame = CGRect(x: closeButton.frame.minX - 6 - resetSize.width, y: leftColFrame.minY, width: resetSize.width, height: rowHeight)

        let moveFieldW: CGFloat = 84
        moveField.frame = CGRect(x: leftColFrame.maxX - 18 - moveFieldW, y: leftColFrame.minY + 30, width: moveFieldW, height: rowHeight)
        sliderView.frame = CGRect(x: leftColFrame.minX, y: leftColFrame.minY + 58, width: leftColFrame.width, height: 24)
        presetControl.frame = CGRect(x: leftColFrame.minX, y: leftColFrame.minY + 102, width: leftColFrame.width, height: rowHeight)

        // Middle column chart
        if !wholeAccountButton.isHidden {
            let waSize = wholeAccountButton.intrinsicContentSize
            wholeAccountButton.frame = CGRect(
                x: midColFrame.maxX - waSize.width,
                y: midColFrame.minY,
                width: waSize.width,
                height: waSize.height
            )
        }
        let plotTop = midColFrame.minY + 20
        let plotH = max(56, midColFrame.height - 20 - 18)
        plotCanvasView.frame = CGRect(x: midColFrame.minX, y: plotTop, width: midColFrame.width, height: plotH)

        // Right column contributor hit rects
        contributorRowFrames.removeAll()
        var cy = rightColFrame.minY + 42
        let rowH = max(18, rightRowPitch - 2)
        for contrib in viewModel.topContributors {
            let r = CGRect(x: rightColFrame.minX, y: cy, width: rightColFrame.width, height: rowH)
            contributorRowFrames.append((contrib.id, r))
            cy += rightRowPitch
        }
        removeAllToolTips()
        addToolTip(marginFrame, owner: self, userData: nil)
        if viewModel.sumNote != nil {
            addToolTip(CGRect(x: rightColFrame.minX, y: rightColFrame.minY - 2, width: rightColFrame.width, height: 20), owner: self, userData: nil)
        }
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
        let hit = contributorRowFrames.first(where: { $0.rect.contains(pt) })?.id
        if hit != hoveredContributorId {
            hoveredContributorId = hit
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredContributorId != nil {
            hoveredContributorId = nil
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = contributorRowFrames.first(where: { $0.rect.contains(pt) }) {
            onSelectContributorPosition?(hit.id)
            return
        }
        super.mouseDown(with: event)
    }

    private func color(for tone: SemanticValueTone) -> NSColor {
        switch tone {
        case .neutral: return theme.text
        case .positive: return theme.rise
        case .negative: return theme.fall
        case .warning: return theme.warning
        case .critical: return theme.danger
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.panel.setFill()
        bounds.fill()

        // Top hairline (`hair-t`)
        theme.line.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()

        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let bodyFont = KeelTypography.font(.body, tabularDigits: false)
        let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let subNumFont = KeelTypography.figures(ofSize: 11)
        let numFont = KeelTypography.figures(ofSize: 13)
        let bigNumFont = KeelTypography.figures(ofSize: 15, weight: .semibold)

        // Left Column labels
        let titleMaxX = max(leftColFrame.minX, resetButton.frame.minX - 6)
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.whatif.title"),
            in: CGRect(x: leftColFrame.minX, y: leftColFrame.minY, width: titleMaxX - leftColFrame.minX, height: rowHeight),
            font: headFont,
            color: theme.text,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.whatif.marketMove"),
            in: CGRect(x: leftColFrame.minX, y: leftColFrame.minY + 30, width: max(0, moveField.frame.minX - leftColFrame.minX - 6), height: rowHeight),
            font: bodyFont,
            color: theme.text,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            "%",
            in: CGRect(x: moveField.frame.maxX + 6, y: leftColFrame.minY + 30, width: 14, height: rowHeight),
            font: bodyFont,
            color: theme.muted,
            alignment: .left
        )

        // Slider tick labels (`−20%`, `0`, `+20%`)
        let ticksY = leftColFrame.minY + 84
        KeelTypography.drawSingleLine("\(KeelFormat.minusSign)20%", in: CGRect(x: leftColFrame.minX, y: ticksY, width: 48, height: 14), font: subNumFont, color: theme.muted, alignment: .left)
        KeelTypography.drawSingleLine("0", in: CGRect(x: leftColFrame.midX - 16, y: ticksY, width: 32, height: 14), font: subNumFont, color: theme.muted, alignment: .center)
        KeelTypography.drawSingleLine("+20%", in: CGRect(x: leftColFrame.maxX - 48, y: ticksY, width: 48, height: 14), font: subNumFont, color: theme.muted, alignment: .right)

        // Provenance caption
        let provRect = CGRect(
            x: leftColFrame.minX,
            y: leftColFrame.minY + 132,
            width: leftColFrame.width,
            height: max(0, leftColFrame.maxY - (leftColFrame.minY + 132))
        )
        KeelTypography.drawWrapped(
            localizer.string("portfolio.whatif.provenance"),
            in: provRect,
            style: .subheadline,
            color: theme.muted,
            alignment: .left
        )

        // Middle Column chart title & bottom X ticks
        let chartTitleMaxW = wholeAccountButton.isHidden
            ? midColFrame.width
            : max(0, wholeAccountButton.frame.minX - midColFrame.minX - 8)
        KeelTypography.drawSingleLine(
            viewModel.chartTitle,
            in: CGRect(x: midColFrame.minX, y: midColFrame.minY, width: chartTitleMaxW, height: 16),
            font: calloutFont,
            color: theme.text,
            alignment: .left
        )

        let bottomAxisY = plotCanvasView.frame.maxY + 4
        KeelTypography.drawSingleLine("\(KeelFormat.minusSign)20%", in: CGRect(x: midColFrame.minX, y: bottomAxisY, width: 52, height: 14), font: subNumFont, color: theme.muted, alignment: .left)
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.whatif.marketMove"),
            in: CGRect(x: midColFrame.midX - 60, y: bottomAxisY, width: 120, height: 14),
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
        KeelTypography.drawSingleLine("+20%", in: CGRect(x: midColFrame.maxX - 52, y: bottomAxisY, width: 52, height: 14), font: subNumFont, color: theme.muted, alignment: .right)

        // Right Column summary, Largest contributors, & Margin after
        let pnlAtText = localizer.format("portfolio.whatif.pnlAt", viewModel.formattedMoveLabel)
        let totalW = KeelTypography.measureSingleLine(viewModel.totalPnLText, font: bigNumFont).width + 6
        KeelTypography.drawSingleLine(
            pnlAtText,
            in: CGRect(x: rightColFrame.minX, y: rightColFrame.minY, width: max(0, rightColFrame.width - totalW - 6), height: 16),
            font: bodyFont,
            color: theme.muted,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            viewModel.totalPnLText,
            in: CGRect(x: rightColFrame.maxX - totalW, y: rightColFrame.minY - 2, width: totalW, height: 20),
            font: bigNumFont,
            color: color(for: viewModel.totalTone),
            alignment: .right
        )

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.whatif.largestContributors"),
            in: CGRect(x: rightColFrame.minX, y: rightColFrame.minY + 26, width: rightColFrame.width, height: 14),
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: theme.muted,
            alignment: .left
        )

        for (idx, contrib) in viewModel.topContributors.enumerated() where idx < contributorRowFrames.count {
            let rowRect = contributorRowFrames[idx].rect
            if contrib.isFocused {
                KeelDrawing.fillRoundedRect(rowRect, radius: 5, color: theme.selectionSoft)
            } else if hoveredContributorId == contrib.id {
                KeelDrawing.fillRoundedRect(rowRect, radius: 5, color: theme.hoverOverlay)
            }

            let shareW: CGFloat = 48 + 6
            let pnlW = KeelTypography.measureSingleLine(contrib.formattedPnL, font: numFont).width + 6
            let labelW = max(0, rowRect.width - 8 - shareW - pnlW - 8)
            KeelTypography.drawSingleLine(
                contrib.label,
                in: CGRect(x: rowRect.minX + 4, y: rowRect.minY, width: labelW, height: rowRect.height),
                font: bodyFont,
                color: theme.text,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                contrib.formattedPnL,
                in: CGRect(x: rowRect.maxX - 4 - shareW - pnlW, y: rowRect.minY, width: pnlW, height: rowRect.height),
                font: numFont,
                color: color(for: contrib.tone),
                alignment: .right
            )
            KeelTypography.drawSingleLine(
                contrib.shareText,
                in: CGRect(x: rowRect.maxX - 4 - shareW, y: rowRect.minY, width: shareW, height: rowRect.height),
                font: numFont,
                color: theme.muted,
                alignment: .right
            )
        }

        var marginY = marginFrame.minY
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.whatif.marginAfter"),
            in: CGRect(x: rightColFrame.minX, y: marginY, width: rightColFrame.width, height: 14),
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: theme.muted,
            alignment: .left
        )
        marginY += 16

        let metricH = max(18, rightRowPitch - 2)
        for after in viewModel.afterAccountMetrics {
            let valW = KeelTypography.measureSingleLine(after.formattedValue, font: numFont).width + 6
            KeelTypography.drawSingleLine(
                after.caption,
                in: CGRect(x: rightColFrame.minX + 4, y: marginY, width: max(0, rightColFrame.width - valW - 10), height: metricH),
                font: bodyFont,
                color: theme.text,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                after.formattedValue,
                in: CGRect(x: rightColFrame.maxX - 4 - valW, y: marginY, width: valW, height: metricH),
                font: numFont,
                color: theme.text,
                alignment: .right
            )
            marginY += rightRowPitch
        }
    }
}

// MARK: - Interactive What-If Plot Canvas

@MainActor
private final class WhatIfPlotCanvasView: KeelFlippedView, KeelThemeable {
    var viewModel: WhatIfStressViewModel {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onScrubMovePercent: ((Double) -> Void)?

    init(viewModel: WhatIfStressViewModel, theme: KeelTheme) {
        self.viewModel = viewModel
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(viewModel.chartTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        scrub(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        scrub(with: event)
    }

    private func scrub(with event: NSEvent) {
        guard bounds.width > 1 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let frac = min(1.0, max(0.0, Double(pt.x / bounds.width)))
        let rawMove = frac * 40.0 - 20.0
        onScrubMovePercent?(WhatIfEngine.clampMove(rawMove))
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 10, rect.height > 10 else { return }

        KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.sunk)

        let scaleX = rect.width / CGFloat(WhatIfStressViewModel.plotWidth)
        let scaleY = rect.height / CGFloat(WhatIfStressViewModel.plotHeight)

        // Horizontal P&L = 0 line (`ac-wi-zero`)
        let zeroY = CGFloat(viewModel.zeroLineY) * scaleY
        if zeroY >= 0, zeroY <= rect.height {
            let zeroPath = NSBezierPath()
            zeroPath.lineWidth = 1.0
            zeroPath.move(to: CGPoint(x: 0, y: zeroY))
            zeroPath.line(to: CGPoint(x: rect.width, y: zeroY))
            theme.line.setStroke()
            zeroPath.stroke()
        }

        // Vertical dashed current-move cursor (`ac-wi-cur`)
        let curX = min(rect.width - 1, max(1, CGFloat(viewModel.currentMoveX) * scaleX))
        let curPath = NSBezierPath()
        curPath.lineWidth = 1.0
        let dashPattern: [CGFloat] = [3, 3]
        curPath.setLineDash(dashPattern, count: dashPattern.count, phase: 0)
        curPath.move(to: CGPoint(x: curX, y: 2))
        curPath.line(to: CGPoint(x: curX, y: rect.height - 2))
        theme.accent.setStroke()
        curPath.stroke()

        // Stress P&L curve (`ac-wi-line`, `-20%..+20%`)
        let pts = viewModel.curvePoints
        if pts.count >= 2 {
            let lo = pts.map(\.pnl).min() ?? 0.0
            let hi = pts.map(\.pnl).max() ?? 0.0
            let pad = ((hi - lo) * 0.08 > 0.001) ? ((hi - lo) * 0.08) : 1.0
            let y0 = lo - pad
            let y1 = hi + pad
            let denom = max(1e-9, y1 - y0)

            let curvePath = NSBezierPath()
            curvePath.lineWidth = 1.75
            curvePath.lineJoinStyle = .round
            curvePath.lineCapStyle = .round

            for (idx, pt) in pts.enumerated() {
                let px = CGFloat((pt.movePercent + 20.0) / 40.0) * rect.width
                let py = rect.height - CGFloat((pt.pnl - y0) / denom) * rect.height
                if idx == 0 {
                    curvePath.move(to: CGPoint(x: px, y: py))
                } else {
                    curvePath.line(to: CGPoint(x: px, y: py))
                }
            }
            theme.text.setStroke()
            curvePath.stroke()
        }

        // Y-axis bounds (`yHighLabel`, `yLowLabel`)
        let boundFont = KeelTypography.figures(ofSize: 11)
        KeelTypography.drawSingleLine(
            viewModel.yHighLabel,
            in: CGRect(x: rect.width - 102, y: 4, width: 96, height: 14),
            font: boundFont,
            color: theme.muted,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            viewModel.yLowLabel,
            in: CGRect(x: rect.width - 102, y: rect.height - 18, width: 96, height: 14),
            font: boundFont,
            color: theme.muted,
            alignment: .right
        )

        // Bottom current P&L pill (`ac-curl`)
        let pillFont = KeelTypography.figures(ofSize: 12)
        let pillTextW = KeelTypography.measureSingleLine(viewModel.currentCurvePnLText, font: pillFont).width
        let pillW = pillTextW + 8
        let pillX = min(max(4, curX - pillW * 0.5), max(4, rect.width - pillW - 4))
        let pillRect = CGRect(x: pillX, y: rect.height - 20, width: pillW, height: 16)
        KeelDrawing.fillRoundedRect(pillRect, radius: 4, color: theme.panel)

        let pillColor: NSColor
        switch viewModel.currentCurveTone {
        case .positive: pillColor = theme.riseFill
        case .negative: pillColor = theme.fallFill
        case .warning: pillColor = theme.warning
        case .critical: pillColor = theme.danger
        case .neutral: pillColor = theme.text
        }
        KeelTypography.drawSingleLine(
            viewModel.currentCurvePnLText,
            in: pillRect,
            font: pillFont,
            color: pillColor,
            alignment: .center
        )
    }
}
