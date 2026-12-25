import AppKit
import KeelCore
import KeelUI

/// Display model for `ChartReadoutView`, constructible synchronously or directly from `KeelCore.TradeChartReadoutViewModel`.
public struct ChartReadoutDisplayModel: Sendable, Hashable {
    public struct MovingAverageItem: Sendable, Hashable, Identifiable {
        public var id: Int { period }
        public let period: Int
        public let label: String
        public let formattedValue: String

        public init(period: Int, label: String, formattedValue: String) {
            self.period = period
            self.label = label
            self.formattedValue = formattedValue
        }
    }

    public let isPinned: Bool
    public let tagText: String?
    public let timeLabel: String
    public let openText: String
    public let highText: String
    public let lowText: String
    public let closeText: String
    public let changeSummaryText: String
    public let volumeText: String
    public let tone: SemanticValueTone
    public let movingAverages: [MovingAverageItem]

    public init(
        isPinned: Bool,
        tagText: String?,
        timeLabel: String,
        openText: String,
        highText: String,
        lowText: String,
        closeText: String,
        changeSummaryText: String,
        volumeText: String,
        direction: Int,
        tone: SemanticValueTone? = nil,
        movingAverages: [MovingAverageItem]
    ) {
        self.isPinned = isPinned
        self.tagText = tagText
        self.timeLabel = timeLabel
        self.openText = openText
        self.highText = highText
        self.lowText = lowText
        self.closeText = closeText
        self.changeSummaryText = changeSummaryText
        self.volumeText = volumeText
        self.tone = tone ?? (direction > 0 ? .positive : direction < 0 ? .negative : .neutral)
        self.movingAverages = movingAverages
    }

    public init(_ vm: TradeChartReadoutViewModel) {
        self.init(
            isPinned: vm.source == .pinned,
            tagText: vm.tagText,
            timeLabel: vm.timeLabel,
            openText: vm.openText,
            highText: vm.highText,
            lowText: vm.lowText,
            closeText: vm.closeText,
            changeSummaryText: vm.changeSummaryText,
            volumeText: vm.volumeText,
            direction: vm.direction,
            tone: vm.tone,
            movingAverages: vm.movingAverages.map {
                MovingAverageItem(period: $0.period, label: $0.label, formattedValue: $0.formattedValue)
            }
        )
    }
}

/// `22 pt` single-bar OHLCV, change, volume, status tag (`Latest` / `Pinned`), and colored Moving Average readout strip
/// rendered directly above the Trade candle plot (`PLAN.md` A03, `chart.html` `.ch-ro`, `chart.css`, `trade-chart-candles-dark.png`).
@MainActor
public final class ChartReadoutView: KeelFlippedView, KeelThemeable {
    public static let barHeight: CGFloat = 24

    private static let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
    private static let timeFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
    private static let figureFont = KeelTypography.figures(ofSize: 12, weight: .regular)

    public var displayModel: ChartReadoutDisplayModel? {
        didSet {
            guard displayModel != oldValue else { return }
            updateAccessibility()
            needsDisplay = true
        }
    }

    /// The names of open, high, low and close: `O H L C`.
    public var priceLabels = ["O", "H", "L", "C"] {
        didSet { if priceLabels != oldValue { needsDisplay = true } }
    }

    public var volPrefixLabel: String = "Vol" {
        didSet { if volPrefixLabel != oldValue { needsDisplay = true } }
    }

    public var theme: KeelTheme {
        didSet {
            if theme != oldValue { needsDisplay = true }
        }
    }

    public init(
        displayModel: ChartReadoutDisplayModel? = nil,
        theme: KeelTheme = .default
    ) {
        self.displayModel = displayModel
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func updateAccessibility() {
        guard let vm = displayModel else {
            setAccessibilityLabel("")
            return
        }
        let prices = zip(priceLabels, [vm.openText, vm.highText, vm.lowText, vm.closeText])
            .map { "\($0) \($1)" }.joined(separator: " ")
        let summary = "\(vm.timeLabel) \(prices) \(vm.changeSummaryText)" + (vm.volumeText.isEmpty ? "" : " \(volPrefixLabel) \(vm.volumeText)")
        setAccessibilityLabel(summary)
    }

    private func maLabelColor(for period: Int) -> NSColor {
        switch period {
        case 5: return theme.muted
        case 10: return theme.accentInk
        case 20: return theme.accent
        case 50: return theme.warning
        case 200: return theme.muted
        default: return theme.accent
        }
    }

    /// What gives way when the width is short, so that the moving averages stay: the date first, then the volume.
    static func shownParts(
        of vm: ChartReadoutDisplayModel,
        priceLabels: [String] = ["O", "H", "L", "C"],
        volumeLabel: String,
        width: CGFloat
    ) -> (time: Bool, volume: Bool) {
        func measure(_ text: String, _ font: NSFont) -> CGFloat {
            ceil(KeelTypography.measureSingleLine(text, font: font).width)
        }
        func pair(_ key: String, _ value: String) -> CGFloat { measure(key, labelFont) + measure(value, figureFont) + 13 }
        let prices = zip(priceLabels, [vm.openText, vm.highText, vm.lowText, vm.closeText])
        var needed = 10 + prices.reduce(0) { $0 + pair($1.0, $1.1) }
            + measure(vm.changeSummaryText, figureFont) + 10 + 6
        if let tag = vm.tagText, !tag.isEmpty {
            needed += KeelTagView.measuredSize(for: KeelTagModel(text: tag, tone: .neutral, isCompact: true)).width + 12
        }
        for ma in vm.movingAverages where !ma.formattedValue.isEmpty {
            needed += measure(ma.label, labelFont) + measure(ma.formattedValue, figureFont) + 14
        }
        let measuredTime = measure(vm.timeLabel, timeFont) + 2
        let timeColW = width >= 680 ? max(164, measuredTime) : measuredTime
        let time = vm.timeLabel.isEmpty ? 0 : timeColW + 10
        let volume = vm.volumeText.isEmpty ? 0 : pair(volumeLabel, vm.volumeText)
        if needed + volume + time <= width { return (true, true) }
        return (false, needed + volume <= width)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        guard let vm = displayModel, bounds.width > 40, bounds.height > 0 else { return }

        let labelFont = Self.labelFont
        let timeFont = Self.timeFont
        let figureFont = Self.figureFont

        var x: CGFloat = 10
        let h = bounds.height

        let shown = Self.shownParts(of: vm, priceLabels: priceLabels, volumeLabel: volPrefixLabel, width: bounds.width)
        if shown.time, !vm.timeLabel.isEmpty { // no bar, no time and no room for it
            let measuredTimeW = ceil(KeelTypography.measureSingleLine(vm.timeLabel, font: timeFont).width) + 2
            let timeColW = bounds.width >= 680 ? max(164, measuredTimeW) : measuredTimeW
            KeelTypography.drawSingleLine(
                vm.timeLabel,
                in: CGRect(x: x, y: 0, width: min(timeColW, max(0, bounds.width - x - 10)), height: h),
                font: timeFont,
                color: theme.muted,
                alignment: .left
            )
            x += timeColW + 10
        }

        func drawKeyValue(_ key: String, _ val: String) {
            guard x + 28 < bounds.width - 10 else { return }
            let kw = ceil(KeelTypography.measureSingleLine(key, font: labelFont).width)
            KeelTypography.drawSingleLine(key, in: CGRect(x: x, y: 0, width: kw + 2, height: h), font: labelFont, color: theme.muted, alignment: .left)
            x += kw + 3
            let vw = ceil(KeelTypography.measureSingleLine(val, font: figureFont).width)
            let slotW = max(vw, ceil(KeelTypography.measureSingleLine(HeadFigures.widest(val), font: figureFont).width))
            KeelTypography.drawSingleLine(val, in: CGRect(x: x, y: 0, width: vw + 2, height: h), font: figureFont, color: theme.text, alignment: .left)
            x += slotW + 10
        }

        for (name, price) in zip(priceLabels, [vm.openText, vm.highText, vm.lowText, vm.closeText]) {
            drawKeyValue(name, price)
        }

        if x + 36 < bounds.width - 10 {
            let chgColor: NSColor = vm.tone == .positive ? theme.rise : (vm.tone == .negative ? theme.fall : theme.text)
            let cw = ceil(KeelTypography.measureSingleLine(vm.changeSummaryText, font: figureFont).width)
            KeelTypography.drawSingleLine(
                vm.changeSummaryText,
                in: CGRect(x: x, y: 0, width: cw + 2, height: h),
                font: figureFont,
                color: chgColor,
                alignment: .left
            )
            x += cw + 10
        }

        if shown.volume, !vm.volumeText.isEmpty { drawKeyValue(volPrefixLabel, vm.volumeText) }

        let tagModel = KeelTagModel(text: vm.tagText ?? "", tone: vm.isPinned ? .info : .neutral)
        let tagSize = KeelTagView.measuredSize(for: tagModel)
        if !tagModel.text.isEmpty, !vm.timeLabel.isEmpty, x + tagSize.width < bounds.width - 10 {
            let tagRect = CGRect(x: x, y: (h - tagSize.height) * 0.5, width: tagSize.width, height: tagSize.height)
            KeelTagView.draw(model: tagModel, in: tagRect, theme: theme)
            x = tagRect.maxX + 12
        }

        x += 6
        for ma in vm.movingAverages where !ma.formattedValue.isEmpty {
            let lw = ceil(KeelTypography.measureSingleLine(ma.label, font: labelFont).width)
            let vw = ceil(KeelTypography.measureSingleLine(ma.formattedValue, font: figureFont).width)
            guard x + lw + 4 + vw <= bounds.width - 10 else { break }
            KeelTypography.drawSingleLine(
                ma.label,
                in: CGRect(x: x, y: 0, width: lw + 2, height: h),
                font: labelFont,
                color: maLabelColor(for: ma.period),
                alignment: .left
            )
            x += lw + 4
            KeelTypography.drawSingleLine(
                ma.formattedValue,
                in: CGRect(x: x, y: 0, width: vw + 2, height: h),
                font: figureFont,
                color: theme.text,
                alignment: .left
            )
            x += vw + 10
        }
    }
}
