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

    /// One laid-out whole item on the readout strip (`A157`: never drawn in part; dropped whole from the right).
    public struct DrawnItem: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case time
            case price(index: Int, label: String, value: String)
            case change(text: String, tone: SemanticValueTone)
            case volume(label: String, value: String)
            case tag(text: String, isPinned: Bool)
            case movingAverage(period: Int, label: String, value: String)
        }

        public let kind: Kind
        public let frame: CGRect
        public let requiredWidth: CGFloat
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

    /// Computes exact whole items that fit within `[10, width - 10]` so no item is ever drawn in part (`A157`).
    public static func layoutItems(
        of vm: ChartReadoutDisplayModel,
        priceLabels: [String] = ["O", "H", "L", "C"],
        volumeLabel: String = "Vol",
        width: CGFloat,
        height: CGFloat = barHeight
    ) -> [DrawnItem] {
        guard width > 40, height > 0 else { return [] }
        let limit = width - 10
        var x: CGFloat = 10
        var items: [DrawnItem] = []

        func measure(_ text: String, _ font: NSFont) -> CGFloat {
            ceil(KeelTypography.measureSingleLine(text, font: font).width)
        }

        let shown = shownParts(of: vm, priceLabels: priceLabels, volumeLabel: volumeLabel, width: width)
        if shown.time, !vm.timeLabel.isEmpty {
            let measuredTimeW = measure(vm.timeLabel, timeFont) + 2
            let timeColW = width >= 680 ? max(164, measuredTimeW) : measuredTimeW
            if x + measuredTimeW <= limit {
                items.append(DrawnItem(
                    kind: .time,
                    frame: CGRect(x: x, y: 0, width: min(timeColW, limit - x), height: height),
                    requiredWidth: measuredTimeW
                ))
                x += timeColW + 10
            }
        }

        func appendKeyValue(_ key: String, _ val: String, makeKind: () -> DrawnItem.Kind) -> Bool {
            let kw = measure(key, labelFont)
            let vw = measure(val, figureFont)
            let slotW = max(vw, measure(HeadFigures.widest(val), figureFont))
            let drawnW = kw + 3 + vw + 2
            guard x + drawnW <= limit else { return false }
            items.append(DrawnItem(
                kind: makeKind(),
                frame: CGRect(x: x, y: 0, width: drawnW, height: height),
                requiredWidth: drawnW
            ))
            x += kw + 3 + slotW + 10
            return true
        }

        var stopped = false
        for (idx, (name, price)) in zip(priceLabels, [vm.openText, vm.highText, vm.lowText, vm.closeText]).enumerated() {
            if !appendKeyValue(name, price, makeKind: { .price(index: idx, label: name, value: price) }) {
                stopped = true
                break
            }
        }

        if !stopped, !vm.changeSummaryText.isEmpty {
            let cw = measure(vm.changeSummaryText, figureFont) + 2
            if x + cw <= limit {
                items.append(DrawnItem(
                    kind: .change(text: vm.changeSummaryText, tone: vm.tone),
                    frame: CGRect(x: x, y: 0, width: cw, height: height),
                    requiredWidth: cw
                ))
                x += (cw - 2) + 10
            } else {
                stopped = true
            }
        }

        if !stopped, shown.volume, !vm.volumeText.isEmpty {
            if !appendKeyValue(volumeLabel, vm.volumeText, makeKind: { .volume(label: volumeLabel, value: vm.volumeText) }) {
                stopped = true
            }
        }

        if !stopped, let tagText = vm.tagText, !tagText.isEmpty, !vm.timeLabel.isEmpty {
            let tagModel = KeelTagModel(text: tagText, tone: vm.isPinned ? .info : .neutral)
            let tagSize = KeelTagView.measuredSize(for: tagModel)
            if x + tagSize.width <= limit {
                let tagRect = CGRect(x: x, y: (height - tagSize.height) * 0.5, width: tagSize.width, height: tagSize.height)
                items.append(DrawnItem(kind: .tag(text: tagText, isPinned: vm.isPinned), frame: tagRect, requiredWidth: tagSize.width))
                x = tagRect.maxX + 12
            } else {
                stopped = true
            }
        }

        if !stopped {
            x += 6
            for ma in vm.movingAverages where !ma.formattedValue.isEmpty {
                let lw = measure(ma.label, labelFont)
                let vw = measure(ma.formattedValue, figureFont)
                let drawnW = lw + 4 + vw + 2
                guard x + drawnW <= limit else { break }
                items.append(DrawnItem(
                    kind: .movingAverage(period: ma.period, label: ma.label, value: ma.formattedValue),
                    frame: CGRect(x: x, y: 0, width: drawnW, height: height),
                    requiredWidth: drawnW
                ))
                x += lw + 4 + vw + 10
            }
        }
        return items
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        guard let vm = displayModel, bounds.width > 40, bounds.height > 0 else { return }

        let labelFont = Self.labelFont
        let timeFont = Self.timeFont
        let figureFont = Self.figureFont
        let h = bounds.height

        let items = Self.layoutItems(of: vm, priceLabels: priceLabels, volumeLabel: volPrefixLabel, width: bounds.width, height: h)
        for item in items {
            switch item.kind {
            case .time:
                KeelTypography.drawSingleLine(vm.timeLabel, in: item.frame, font: timeFont, color: theme.muted, alignment: .left)
            case .price(_, let key, let val), .volume(let key, let val):
                let kw = ceil(KeelTypography.measureSingleLine(key, font: labelFont).width)
                let vw = ceil(KeelTypography.measureSingleLine(val, font: figureFont).width)
                KeelTypography.drawSingleLine(key, in: CGRect(x: item.frame.minX, y: 0, width: kw + 2, height: h), font: labelFont, color: theme.muted, alignment: .left)
                KeelTypography.drawSingleLine(val, in: CGRect(x: item.frame.minX + kw + 3, y: 0, width: vw + 2, height: h), font: figureFont, color: theme.text, alignment: .left)
            case .change(let text, let tone):
                let chgColor: NSColor = tone == .positive ? theme.rise : (tone == .negative ? theme.fall : theme.text)
                KeelTypography.drawSingleLine(text, in: item.frame, font: figureFont, color: chgColor, alignment: .left)
            case .tag(let text, let isPinned):
                let tagModel = KeelTagModel(text: text, tone: isPinned ? .info : .neutral)
                KeelTagView.draw(model: tagModel, in: item.frame, theme: theme)
            case .movingAverage(let period, let label, let value):
                let lw = ceil(KeelTypography.measureSingleLine(label, font: labelFont).width)
                let vw = ceil(KeelTypography.measureSingleLine(value, font: figureFont).width)
                KeelTypography.drawSingleLine(label, in: CGRect(x: item.frame.minX, y: 0, width: lw + 2, height: h), font: labelFont, color: maLabelColor(for: period), alignment: .left)
                KeelTypography.drawSingleLine(value, in: CGRect(x: item.frame.minX + lw + 4, y: 0, width: vw + 2, height: h), font: figureFont, color: theme.text, alignment: .left)
            }
        }
    }
}
