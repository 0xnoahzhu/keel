import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Alert preview body rendered inside the shared `560 pt` Peek shell (`A164`).
///
/// Matches the approved alert preview order while reusing the shared `ChartCanvasView` (`.order` style,
/// hover readout active, dragging/zooming disabled) and `PeekFactGridRenderer` for consistent sizing,
/// wrapping, live tick efficiency, and VoiceOver support across all 44 `AlertKindId` cases.
@MainActor
public final class PeekAlertPreviewView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    private static let headerRow1Y: CGFloat = 6.0
    private static let headerRow1Height: CGFloat = 22.0
    private static let readoutRowY: CGFloat = 28.0
    private static let readoutRowHeight: CGFloat = 18.0
    private static let chartTopY: CGFloat = 48.0
    private static let chartHeightStandard: CGFloat = 192.0
    private static let chartHeightWithSubPane: CGFloat = 242.0
    private static let frozenAlpha: CGFloat = 0.58

    public let chartCanvasView: ChartCanvasView
    public let intervalButton: KeelButton

    public var onToggleIntervalMenu: (() -> Void)?
    public var onBackgroundInteraction: (() -> Void)?

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            chartCanvasView.theme = theme
            intervalButton.theme = theme
            needsDisplay = true
        }
    }

    public private(set) var viewModel: PeekAlertPreviewViewModel?
    public private(set) var hoveredBarIndex: Int?
    public private(set) var measuredContentHeight: CGFloat = 0
    public private(set) var intervalButtonRect: CGRect = .zero
    public private(set) var chartRect: CGRect = .zero
    public private(set) var readoutDisplayText: String = ""

    private var localizer: Localizer = .english
    private weak var lastStoreRef: KeelStore?
    private var lastRuleId: String?
    private var lastIntervalId: String?
    private var currentBars: [Bar] = []
    private var closeBeforeFirstBar: Double?
    private var currentInterval: BarInterval = .minute5
    private var currentDecimals: Int = 2
    private var shownBarCount: Int = 0

    // Cached readout values drawn above the chart
    private var readoutSymbolPrefix: String = ""
    private var readoutTimeText: String = ""
    private var readoutFigures: [(letter: String, price: String)] = []
    private var readoutChangeText: String = ""
    private var readoutChangeTone: PeekSemanticTone = .plain
    private var readoutVolumeText: String = ""

    // Cached placed layout geometry
    private var headerSymbolRect: CGRect = .zero
    private var headerLastRect: CGRect = .zero
    private var headerChangeRect: CGRect = .zero
    /// `As of …` behind the button of the interval, where it has room.
    private var asOfRect: CGRect = .zero
    private static let asOfFont = KeelTypography.systemFont(ofSize: 11, tabularDigits: true)
    private var accountLabelRect: CGRect = .zero
    private var accountValueRect: CGRect = .zero
    private var accountSublineRect: CGRect = .zero
    private var placedMarketFacts: [PeekFactGridRenderer.PlacedFactItem] = []
    private var alertHeadingRect: CGRect = .zero
    private var placedAlertFacts: [PeekFactGridRenderer.PlacedFactItem] = []
    private var provenanceRect: CGRect = .zero
    private var tooltipRegions: [(rect: CGRect, text: String)] = []
    private var activeTooltip: String?
    private var trackingAreaRef: NSTrackingArea?
    private var lastLaidOutWidth: CGFloat = -1

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.chartCanvasView = ChartCanvasView(style: .order, theme: theme)
        self.intervalButton = KeelButton(
            title: "5m",
            role: .standard,
            size: .mini,
            theme: theme
        )
        super.init(frame: .zero)

        chartCanvasView.allowsDraggingAndZooming = false
        chartCanvasView.keepsUserViewport = false
        chartCanvasView.onHover = { [weak self] event in
            guard let self else { return }
            let nextIndex = event?.barIndex
            guard nextIndex != self.hoveredBarIndex else { return }
            self.hoveredBarIndex = nextIndex
            self.refreshReadout()
        }

        intervalButton.onAction = { [weak self] in
            self?.onToggleIntervalMenu?()
        }

        addSubview(intervalButton)
        addSubview(chartCanvasView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        window?.canBecomeKey == false || super.acceptsFirstMouse(for: event)
    }

    /// All non-overlapping visual regions currently rendered by this view, exposed for layout verification tests.
    public var renderedSectionFrames: [CGRect] {
        var rects: [CGRect] = []
        if let vm = viewModel {
            if vm.isAccountAlert {
                if !accountLabelRect.isEmpty { rects.append(accountLabelRect) }
                if !accountValueRect.isEmpty { rects.append(accountValueRect) }
                if !accountSublineRect.isEmpty { rects.append(accountSublineRect) }
            } else {
                if !headerSymbolRect.isEmpty { rects.append(headerSymbolRect) }
                if !headerLastRect.isEmpty { rects.append(headerLastRect) }
                if !headerChangeRect.isEmpty { rects.append(headerChangeRect) }
                if !asOfRect.isEmpty { rects.append(asOfRect) }
                if !intervalButtonRect.isEmpty { rects.append(intervalButtonRect) }
                if !chartRect.isEmpty { rects.append(chartRect) }
            }
            rects.append(contentsOf: placedMarketFacts.map(\.frame))
            if !alertHeadingRect.isEmpty { rects.append(alertHeadingRect) }
            rects.append(contentsOf: placedAlertFacts.map(\.frame))
            if !provenanceRect.isEmpty { rects.append(provenanceRect) }
        }
        return rects
    }

    /// Preferred document height for the given container width (used by `PeekContainerController`'s `middleScrollView`).
    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let effectiveWidth = width > 0 ? width : CGFloat(PeekPanelMetrics.panelWidth)
        if abs(effectiveWidth - lastLaidOutWidth) > 0.5 || measuredContentHeight <= 0 {
            recomputeLayout(forWidth: effectiveWidth)
        }
        return measuredContentHeight
    }

    // MARK: - Store Configuration

    public func configure(viewModel nextVM: PeekAlertPreviewViewModel, store: KeelStore) {
        let previousVM = self.viewModel
        let previousHeight = measuredContentHeight
        let previousIntervalFrame = intervalButtonRect
        let subjectChanged = lastRuleId != nextVM.ruleId || lastIntervalId != nextVM.intervalId

        self.lastStoreRef = store
        self.localizer = store.localizer
        self.viewModel = nextVM
        self.lastRuleId = nextVM.ruleId
        self.lastIntervalId = nextVM.intervalId

        if subjectChanged {
            hoveredBarIndex = nil
            chartCanvasView.simulateHoverExit()
            chartCanvasView.resetViewport()
        }

        let spec = ChartIntervalCatalog.spec(for: nextVM.intervalId)
        currentInterval = spec.barInterval
        currentDecimals = nextVM.chartDecimals

        if intervalButton.title != nextVM.intervalShortLabel {
            intervalButton.title = nextVM.intervalShortLabel
        }
        if intervalButton.customToolTip != nextVM.intervalTooltip {
            intervalButton.customToolTip = nextVM.intervalTooltip
        }

        let showChart = !nextVM.isAccountAlert
        if chartCanvasView.isHidden != !showChart { chartCanvasView.isHidden = !showChart }
        if intervalButton.isHidden != !showChart { intervalButton.isHidden = !showChart }

        let effectiveWidth = bounds.width > 0 ? bounds.width : CGFloat(PeekPanelMetrics.panelWidth)
        recomputeLayout(forWidth: effectiveWidth)

        if showChart {
            updateChartAndReadout(viewModel: nextVM, store: store, spec: spec)
        } else {
            currentBars = []
            closeBeforeFirstBar = nil
            readoutSymbolPrefix = ""
            readoutDisplayText = ""
            readoutTimeText = ""
            readoutFigures = []
            readoutChangeText = ""
            readoutVolumeText = ""
        }

        let geometryChanged = previousHeight != measuredContentHeight
            || previousIntervalFrame != intervalButtonRect
            || previousVM?.isAccountAlert != nextVM.isAccountAlert
            || previousVM?.chartIndicator.hasSubPane != nextVM.chartIndicator.hasSubPane

        if geometryChanged {
            if !intervalButton.isHidden && intervalButton.frame != intervalButtonRect {
                intervalButton.frame = intervalButtonRect
            }
            if !chartCanvasView.isHidden && chartCanvasView.frame != chartRect {
                chartCanvasView.frame = chartRect
            }
            needsLayout = true
            needsDisplay = true
        } else {
            // Fast path on live price ticks: repaint only the header/readout and fact strips that changed.
            let headerChanged = previousVM?.headerSymbolText != nextVM.headerSymbolText
                || previousVM?.headerLastText != nextVM.headerLastText
                || previousVM?.headerChangePercentText != nextVM.headerChangePercentText
                || previousVM?.headerChangeTone != nextVM.headerChangeTone
                || previousVM?.isHeaderPriceStanding != nextVM.isHeaderPriceStanding
                || previousVM?.asOfText != nextVM.asOfText
                || previousVM?.accountValueText != nextVM.accountValueText
                || previousVM?.accountSubline != nextVM.accountSubline
            if headerChanged {
                let topH: CGFloat = nextVM.isAccountAlert ? max(96.0, alertHeadingRect.minY) : Self.chartTopY
                setNeedsDisplay(CGRect(x: 0, y: 0, width: bounds.width, height: topH))
            }
            let factsChanged = previousVM?.marketFacts != nextVM.marketFacts
                || previousVM?.alertFacts != nextVM.alertFacts
                || previousVM?.provenanceLine != nextVM.provenanceLine
                || previousVM?.alertGroupTitle != nextVM.alertGroupTitle
            if factsChanged {
                let factsTop = nextVM.isAccountAlert ? alertHeadingRect.minY : chartRect.maxY
                setNeedsDisplay(CGRect(x: 0, y: factsTop, width: bounds.width, height: max(0, bounds.height - factsTop)))
            }
        }
    }

    // MARK: - Chart Model & Hover OHLC Readout

    private var chartPlotWidth: Double {
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let width = bounds.width > 0 ? bounds.width : CGFloat(PeekPanelMetrics.panelWidth)
        return Double(max(120.0, width - insetX * 2.0)) - 54.0
    }

    private func updateChartAndReadout(
        viewModel vm: PeekAlertPreviewViewModel,
        store: KeelStore,
        spec: ChartIntervalSpec
    ) {
        guard let underlyingSymbol = vm.chartUnderlyingSymbol else { return }
        let loc = store.localizer
        let stockContract = store.market.facts(underlyingSymbol).value?.contract
            ?? store.equityOrIndexContract(forSymbol: underlyingSymbol)
            ?? (try? Contract.stock(underlyingSymbol))
        guard let stockContract else { return }

        let stockQuote = (store.replayEngine.isReplaying
            ? store.quote(for: stockContract)
            : (store.market.quote(stockContract).value ?? store.quote(for: stockContract)))?.withoutUnusablePrice
        let priceNow = store.priceOfNow(of: stockContract, quote: stockQuote, intervalOfAlertPreview: vm.intervalId)
        let dp = vm.chartDecimals
        let isReplaying = store.replayEngine.isReplaying

        let series = store.alertPreviewChartBars(of: stockContract, intervalId: vm.intervalId)
        var bars = series.value ?? []
        var seriesNote: String?
        switch series {
        case .ready:
            seriesNote = store.alertPreviewChartEndNote(of: stockContract, intervalId: vm.intervalId)
        case .waiting:
            seriesNote = store.alertPreviewChartEndNote(of: stockContract, intervalId: vm.intervalId) ?? store.waitingForCandlesText
        case .refused(let error):
            seriesNote = store.refusalText(for: error)
        }

        let lacksEnd = series.isReady && seriesNote != nil
        if !isReplaying, !lacksEnd, !bars.isEmpty {
            let moved = store.followingPrice(
                bars,
                quote: stockQuote,
                interval: spec.barInterval,
                extendedHours: spec.barInterval.isIntraday,
                of: stockContract
            )
            bars = moved.bars
            if moved.isBehind {
                seriesNote = store.alertPreviewChartEndNote(of: stockContract, intervalId: vm.intervalId)
                    ?? store.historyEndNote(lastBar: bars.last, of: stockContract)
            }
        }

        let desiredCount = store.alertPreviewChartBarCount(plotWidth: chartPlotWidth, intervalId: vm.intervalId)
        shownBarCount = desiredCount
        let visibleRange: ClosedRange<Int>? = bars.isEmpty
            ? nil
            : max(0, bars.count - desiredCount)...(bars.count - 1)
        let visibleBars: ArraySlice<Bar> = visibleRange.map { bars[$0] } ?? bars[...]

        if currentBars.first?.timestamp != bars.first?.timestamp,
           let hov = hoveredBarIndex,
           currentBars.indices.contains(hov) {
            let moment = currentBars[hov].timestamp
            hoveredBarIndex = bars.firstIndex { $0.timestamp == moment }
        }
        currentBars = bars
        closeBeforeFirstBar = store.alertPreviewChartCloseBefore(bars, of: stockContract, intervalId: vm.intervalId)
        if let hov = hoveredBarIndex, !bars.indices.contains(hov) {
            hoveredBarIndex = nil
        }

        // Visible candle price bounds for reach test (keep candles un-squashed for far-away levels).
        let barHigh = visibleBars.map(\.high).max()
        let barLow = visibleBars.map(\.low).min()

        func isPriceWithinReach(_ price: Double) -> Bool {
            guard let high = barHigh, let low = barLow, price.isFinite else { return false }
            let reach = max(high - low, high * 0.01)
            return price <= high + reach && price >= low - reach
        }

        // Without a price of now the last candle still says where the prices stand; it is not shown as one (`A211`).
        let lastPrice = priceNow.value ?? bars.last?.close ?? 0
        var taggedLines: [ChartTaggedLine] = []
        var includePrices: [Double] = []
        var shadedZones: [ChartShadedZone] = []

        // 1. Average cost line (as on other charts; never squashes candles)
        if let pos = store.effectivePositions.first(where: {
            $0.contract.symbol == underlyingSymbol && $0.contract.kind != .option && $0.quantity != 0
        }) {
            let avgLabel = "\(loc.format("ticket.ui.chartAvg", KeelFormat.price(pos.averagePrice, upTo: dp))) \u{00B7} \(KeelFormat.quantity(pos.quantity))"
            taggedLines.append(
                ChartTaggedLine(
                    id: "avg",
                    price: pos.averagePrice,
                    label: avgLabel,
                    tone: .averageCost,
                    isDraggable: false,
                    includeInAutoScale: false,
                    tooltip: loc.string("trade.avgCostTip")
                )
            )
        }

        // 2. Working orders of the symbol (shortened when more than two, matching OrderLeftChartAndBookView)
        let phrases = TradingPhrases(localizer: loc, now: store.clock.now)
        for order in store.effectiveOpenOrders where order.contract.symbol == underlyingSymbol && order.status.isWorking {
            guard order.contract.kind != .option, !order.isCombo else { continue }
            let upper = order.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if upper == "MIDPRICE" || upper == "REL" || upper == "SNAP MID" || upper == "SNAP MKT" {
                continue
            }
            let px: Double?
            if upper == "MIT" {
                px = order.relevantTriggerPrice
            } else if upper.hasPrefix("TRAIL") {
                px = order.trailStopPrice
            } else if upper == "STP" {
                px = order.relevantStopPrice
            } else {
                px = order.relevantLimitPrice
            }
            guard let orderPrice = px, orderPrice.isFinite, orderPrice > 0 else { continue }
            let rem = max(0, order.totalQuantity - order.filledQuantity)
            let label = phrases.chartLabel(of: order, price: KeelFormat.price(orderPrice, upTo: dp), quantity: rem)
                + phrases.hoursSuffix(of: order)
            taggedLines.append(
                ChartTaggedLine(
                    id: "order.\(order.id)",
                    price: orderPrice,
                    label: label,
                    tone: order.side == .buy ? .buyOrder : .sellOrder,
                    isDraggable: false,
                    includeInAutoScale: false,
                    tooltip: loc.string("tradeDetail.tip.workingOrder")
                )
            )
        }

        // 3. Other enabled price alerts on the same symbol
        for rule in store.alertEngineState.rules where rule.id != vm.ruleId && rule.isEnabled && rule.subject.underlyingSymbol == underlyingSymbol {
            guard rule.subject.category != .option || !rule.condition.kind.watchesOptionContract,
                  let level = rule.chartLevelPrice,
                  level.isFinite,
                  level > 0 else {
                continue
            }
            taggedLines.append(
                ChartTaggedLine(
                    id: "alert.\(rule.id)",
                    price: level,
                    label: loc.format("ticket.ui.chartAlert", KeelFormat.price(level, upTo: dp)),
                    tone: .alert,
                    isDraggable: false,
                    showsBellIcon: true,
                    includeInAutoScale: false
                )
            )
        }

        // 4. This alert's price level or range zone (within reach => included in scale; far away => edge arrow tag)
        if let level = vm.chartAlertLevel, level.isFinite, level > 0 {
            taggedLines.append(
                ChartTaggedLine(
                    id: "this-alert.\(vm.ruleId)",
                    price: level,
                    label: loc.format("ticket.ui.chartAlert", KeelFormat.price(level, upTo: dp)),
                    tone: .alert,
                    isDraggable: false,
                    isSelected: true,
                    showsBellIcon: true,
                    includeInAutoScale: false
                )
            )
            if isPriceWithinReach(level) {
                includePrices.append(level)
            }
        } else if let rLow = vm.chartRangeLow, let rHigh = vm.chartRangeHigh,
                  rLow.isFinite, rHigh.isFinite, rHigh >= rLow {
            let rangeText = "\(KeelFormat.price(rLow, upTo: dp)) \u{2013} \(KeelFormat.price(rHigh, upTo: dp))"
            let label = loc.format("ticket.ui.chartAlert", rangeText)
            if isPriceWithinReach(rLow) || isPriceWithinReach(rHigh) {
                shadedZones.append(
                    ChartShadedZone(
                        id: "this-alert-range.\(vm.ruleId)",
                        lowPrice: rLow,
                        highPrice: rHigh,
                        tone: .alertRange,
                        label: label
                    )
                )
            } else {
                let anchor = (barLow.map { rHigh < $0 } ?? false) ? rHigh : rLow
                taggedLines.append(
                    ChartTaggedLine(
                        id: "this-alert-range.\(vm.ruleId)",
                        price: anchor,
                        label: label,
                        tone: .alert,
                        isDraggable: false,
                        isSelected: true,
                        showsBellIcon: true,
                        includeInAutoScale: false
                    )
                )
            }
        }

        let spokenLines = taggedLines.map(\.label)
        let orderAnchor = vm.chartAlertLevel ?? visibleBars.first?.close ?? lastPrice
        taggedLines = OrderLeftChartAndBookView.shorteningOrders(
            taggedLines,
            near: orderAnchor,
            price: { KeelFormat.price($0, upTo: dp) }
        )

        // 5. Averages, Bollinger, and indicator sub-pane
        let averages: [ChartAverageSpec]
        let bollinger: ChartBollingerSpec?
        let subPane: ChartSubPaneSpec?

        switch vm.chartIndicator {
        case .none:
            averages = store.settings.showMovingAverages ? [.ma(20), .ma(50)] : []
            bollinger = nil
            subPane = nil
        case .movingAverage(let period, let exponential):
            averages = [exponential ? .ema(period) : .ma(period)]
            bollinger = nil
            subPane = nil
        case .bollinger(let period, let width):
            averages = []
            bollinger = ChartBollingerSpec(period: period, width: width)
            subPane = nil
        case .rsi(let period, let threshold):
            averages = store.settings.showMovingAverages ? [.ma(20), .ma(50)] : []
            bollinger = nil
            subPane = ChartSubPaneSpec(
                title: "RSI \(period)",
                indicator: .rsi(period: period, referenceLevels: [threshold]),
                height: 68.0
            )
        case .macd(let fast, let slow, let signal):
            averages = store.settings.showMovingAverages ? [.ma(20), .ma(50)] : []
            bollinger = nil
            subPane = ChartSubPaneSpec(
                title: "MACD \(fast), \(slow), \(signal)",
                indicator: .macd(fast: fast, slow: slow, signal: signal),
                height: 68.0
            )
        case .kdj(let period, let kSmooth, let dSmooth):
            averages = store.settings.showMovingAverages ? [.ma(20), .ma(50)] : []
            bollinger = nil
            subPane = ChartSubPaneSpec(
                title: "KDJ \(period), \(kSmooth), \(dSmooth)",
                indicator: .kdj(period: period, kSmooth: kSmooth, dSmooth: dSmooth, referenceLevels: [20.0, 80.0]),
                height: 68.0
            )
        }

        let schedule = store.market.facts(stockContract).value?.schedule ?? stockContract.sessionSchedule()
        let isFrozen = (stockQuote?.feedKind.isFrozen == true) || (!store.connectionState.isConnected && !isReplaying)
        let sessionLabels: [SessionKind: String] = [
            .weekend: loc.string("session.weekend"),
            .early: loc.string("session.early"),
            .overnight: loc.string("session.overnight"),
            .pre: loc.string("session.pre"),
            .regular: loc.string("session.regular"),
            .after: loc.string("session.after")
        ]
        let priceStep = store.priceStep(of: stockContract, at: max(0.01, lastPrice))
        let showsExtended = store.effectiveChartExtendedHours(for: stockContract)

        var model = ChartCanvasModel(
            bars: bars,
            interval: spec.barInterval,
            decimals: dp,
            priceStep: priceStep,
            seriesMode: .candles,
            candleFillStyle: store.settings.candleStyle == .hollowRising ? .hollow : .filled,
            showsSessionBands: showsExtended,
            sessionLabels: sessionLabels,
            schedule: schedule,
            previousClose: stockQuote?.previousClose,
            lastPrice: lastPrice > 0 && !priceNow.isMissing ? lastPrice : nil,
            lastPriceIsUp: (stockQuote?.change ?? 0) >= 0,
            countdownText: isFrozen ? loc.string("phrase.frozen") : nil,
            isFrozen: isFrozen,
            isPastSeries: isReplaying,
            showsVisibleExtremes: true,
            averages: averages,
            bollinger: bollinger,
            showsVolume: !vm.isIndexAlert,
            subPane: subPane,
            lines: taggedLines,
            shadedZones: shadedZones,
            visibleRange: visibleRange,
            includePrices: includePrices,
            cornerNote: seriesNote,
            accessibilitySummary: ([underlyingSymbol] + spokenLines).filter { !$0.isEmpty }.spokenList()
        )
        model.lacksPrice = priceNow.isMissing
        model.lastPriceHasNoDirection = SemanticValueTone.forSignedNumber(stockQuote?.change, decimals: 4) == .neutral
        model.today = store.chartToday(schedule)
        model.extendedHours = spec.barInterval.isIntraday && showsExtended
        chartCanvasView.model = model.withDates(inLocale: loc.language.localeIdentifier, clock: loc.clock)

        refreshReadout()
    }

    private func refreshReadout() {
        guard !currentBars.isEmpty else {
            let wasNonEmpty = !readoutDisplayText.isEmpty
            readoutSymbolPrefix = ""
            readoutTimeText = ""
            readoutFigures = []
            readoutChangeText = ""
            readoutChangeTone = .plain
            readoutVolumeText = ""
            readoutDisplayText = ""
            if wasNonEmpty {
                setNeedsDisplay(CGRect(x: 0, y: Self.readoutRowY, width: bounds.width, height: Self.readoutRowHeight))
            }
            return
        }

        let symbolPrefix: String = {
            guard let chartSym = viewModel?.chartUnderlyingSymbol,
                  !chartSym.isEmpty,
                  let headSym = viewModel?.headerSymbolText,
                  chartSym != headSym else {
                return ""
            }
            return chartSym
        }()

        let idx: Int
        if let hov = hoveredBarIndex, currentBars.indices.contains(hov) {
            idx = hov
        } else {
            idx = currentBars.count - 1
        }

        let bar = currentBars[idx]
        let ro = ChartGeometry.readout(
            bars: currentBars,
            at: idx,
            closeBefore: closeBeforeFirstBar,
            decimals: currentDecimals,
            extendedHours: currentInterval.isIntraday,
            schedule: chartCanvasView.model.schedule,
            clock: localizer.clock
        )
        let wall = EasternWallTime(date: bar.timestamp)
        let timeStr: String
        if currentInterval.isIntraday {
            timeStr = ChartGeometry.spanLabel(
                of: currentBars,
                at: idx,
                interval: currentInterval,
                extendedHours: currentInterval.isIntraday,
                schedule: chartCanvasView.model.schedule,
                clock: localizer.clock
            )
        } else {
            let days = WorkspaceDayNames(language: localizer.language)
            timeStr = days.date(wall.calendarDate)
        }

        let figures: [(letter: String, price: String)] = [
            ("ticket.ui.chartOpen", ro.open),
            ("ticket.ui.chartHigh", ro.high),
            ("ticket.ui.chartLow", ro.low),
            ("ticket.ui.chartClose", ro.close)
        ].map { (localizer.format($0.0, "").trimmingCharacters(in: .whitespaces), $0.1) }

        let chgStr = (ro.open == KeelFormat.emDash) ? "" : ro.changeSummary
        let chgTone: PeekSemanticTone = ro.direction > 0 ? .up : (ro.direction < 0 ? .down : .plain)
        let volStr: String = {
            guard viewModel?.isIndexAlert != true, bar.volume > 0 else { return "" }
            return "\(localizer.string("trade.volLabel")) \(KeelFormat.volume(bar.volume))"
        }()

        let combined = ([symbolPrefix, timeStr] + figures.map { "\($0.letter) \($0.price)" } + [chgStr, volStr])
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard combined != readoutDisplayText || chgTone != readoutChangeTone || symbolPrefix != readoutSymbolPrefix else { return }
        readoutSymbolPrefix = symbolPrefix
        readoutTimeText = timeStr
        readoutFigures = figures
        readoutChangeText = chgStr
        readoutChangeTone = chgTone
        readoutVolumeText = volStr
        readoutDisplayText = combined
        setNeedsDisplay(CGRect(x: 0, y: Self.readoutRowY, width: bounds.width, height: Self.readoutRowHeight))
    }

    // MARK: - Layout

    private func recomputeLayout(forWidth rawWidth: CGFloat) {
        let totalW = rawWidth > 0 ? rawWidth : CGFloat(PeekPanelMetrics.panelWidth)
        lastLaidOutWidth = totalW
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let contentW = max(120.0, totalW - insetX * 2.0)

        headerSymbolRect = .zero
        headerLastRect = .zero
        headerChangeRect = .zero
        asOfRect = .zero
        intervalButtonRect = .zero
        chartRect = .zero
        accountLabelRect = .zero
        accountValueRect = .zero
        accountSublineRect = .zero
        placedMarketFacts = []
        alertHeadingRect = .zero
        placedAlertFacts = []
        provenanceRect = .zero
        tooltipRegions = []

        guard let vm = viewModel else {
            measuredContentHeight = 0
            return
        }

        var cursorY: CGFloat = 0

        if vm.isAccountAlert {
            cursorY = 14.0
            if let label = vm.accountLabel, !label.isEmpty {
                accountLabelRect = CGRect(x: insetX, y: cursorY, width: contentW, height: 16.0)
                cursorY += 18.0
            }
            if let value = vm.accountValueText, !value.isEmpty {
                accountValueRect = CGRect(x: insetX, y: cursorY, width: contentW, height: 34.0)
                cursorY += 36.0
            }
            if let subline = vm.accountSubline, !subline.isEmpty {
                let subAttrs = KeelTypography.attributes(
                    style: .subheadline,
                    color: theme.muted,
                    alignment: .left,
                    lineBreakMode: .byWordWrapping
                )
                let box = (subline as NSString).boundingRect(
                    with: CGSize(width: contentW, height: 120.0),
                    options: [.usesLineFragmentOrigin],
                    attributes: subAttrs
                )
                let subH = max(18.0, ceil(box.height))
                accountSublineRect = CGRect(x: insetX, y: cursorY, width: contentW, height: subH)
                cursorY += subH + 10.0
            } else {
                cursorY += 8.0
            }
        } else {
            // Row 1: Symbol/Contract + Last + Change % + [Interval]
            let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
            let lastFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
            let chgFont = KeelTypography.figures(ofSize: 12, weight: .regular)

            let btnSize = intervalButton.intrinsicContentSize
            let lastW = ceil(KeelTypography.measureSingleLine(vm.headerLastText, font: lastFont).width) + 1.0
            let chgW = vm.headerChangePercentText.isEmpty
                ? 0.0
                : ceil(KeelTypography.measureSingleLine(vm.headerChangePercentText, font: chgFont).width) + 1.0
            let rawSymW = ceil(KeelTypography.measureSingleLine(vm.headerSymbolText, font: symFont).width) + 1.0

            let fixedRightW = 7.0 + lastW + (chgW > 0 ? 6.0 + chgW : 0.0) + 8.0 + btnSize.width
            let maxSymW = max(36.0, contentW - fixedRightW)
            let symW = min(rawSymW, maxSymW)

            var x = insetX
            headerSymbolRect = CGRect(x: x, y: Self.headerRow1Y, width: symW, height: Self.headerRow1Height)
            x += symW + 7.0

            headerLastRect = CGRect(x: x, y: Self.headerRow1Y, width: lastW, height: Self.headerRow1Height)
            x += lastW

            if chgW > 0 {
                x += 6.0
                headerChangeRect = CGRect(x: x, y: Self.headerRow1Y, width: chgW, height: Self.headerRow1Height)
                x += chgW
            }

            let btnX = min(insetX + contentW - btnSize.width, x + 8.0)
            let btnY = Self.headerRow1Y + (Self.headerRow1Height - btnSize.height) * 0.5
            intervalButtonRect = CGRect(x: btnX, y: btnY, width: btnSize.width, height: btnSize.height)
            if let asOf = vm.asOfText {
                let width = ceil(KeelTypography.measureSingleLine(asOf, font: Self.asOfFont).width) + 1.0
                let asOfX = intervalButtonRect.maxX + 8.0
                if asOfX + width <= insetX + contentW {
                    asOfRect = CGRect(x: asOfX, y: Self.headerRow1Y, width: width, height: Self.headerRow1Height)
                }
            }

            // Chart box
            let chartH = vm.chartIndicator.hasSubPane ? Self.chartHeightWithSubPane : Self.chartHeightStandard
            chartRect = CGRect(x: insetX, y: Self.chartTopY, width: contentW, height: chartH)
            cursorY = chartRect.maxY + 4.0

            // Market facts (`Bid × Ask`, `Sizes`, `Day range`, `Volume`)
            if !vm.marketFacts.isEmpty {
                let laid = PeekFactGridRenderer.layoutRows(
                    vm.marketFacts,
                    originX: insetX,
                    startY: cursorY,
                    totalWidth: contentW,
                    wraps: true
                )
                placedMarketFacts = laid.placed
                for item in laid.placed {
                    if let tip = item.row.tooltip, !tip.isEmpty {
                        tooltipRegions.append((item.frame, tip))
                    }
                }
                cursorY = laid.endY + 2.0
            }
        }

        // Group "Alert"
        alertHeadingRect = CGRect(x: insetX, y: cursorY, width: contentW, height: 22.0)
        cursorY += 22.0

        if !vm.alertFacts.isEmpty {
            let laid = PeekFactGridRenderer.layoutRows(
                vm.alertFacts,
                originX: insetX,
                startY: cursorY,
                totalWidth: contentW,
                wraps: true
            )
            placedAlertFacts = laid.placed
            for item in laid.placed {
                if let tip = item.row.tooltip, !tip.isEmpty {
                    tooltipRegions.append((item.frame, tip))
                }
            }
            cursorY = laid.endY
        }

        if !vm.provenanceLine.isEmpty {
            cursorY += 6.0
            let provAttrs = KeelTypography.attributes(
                style: .subheadline,
                color: theme.muted,
                alignment: .left,
                lineBreakMode: .byWordWrapping
            )
            let box = (vm.provenanceLine as NSString).boundingRect(
                with: CGSize(width: contentW, height: 120.0),
                options: [.usesLineFragmentOrigin],
                attributes: provAttrs
            )
            let provH = max(16.0, ceil(box.height))
            provenanceRect = CGRect(x: insetX, y: cursorY, width: contentW, height: provH)
            cursorY += provH
        }

        measuredContentHeight = cursorY + 10.0
    }

    override public func layout() {
        super.layout()
        let widthChanged = abs(bounds.width - lastLaidOutWidth) > 0.5
        if widthChanged {
            recomputeLayout(forWidth: bounds.width)
        }
        if !intervalButton.isHidden && intervalButton.frame != intervalButtonRect {
            intervalButton.frame = intervalButtonRect
        }
        if !chartCanvasView.isHidden && chartCanvasView.frame != chartRect {
            chartCanvasView.frame = chartRect
        }
        if let store = lastStoreRef,
           let vm = viewModel,
           !vm.isAccountAlert,
           store.alertPreviewChartBarCount(plotWidth: chartPlotWidth, intervalId: vm.intervalId) != shownBarCount {
            let spec = ChartIntervalCatalog.spec(for: vm.intervalId)
            updateChartAndReadout(viewModel: vm, store: store, spec: spec)
        }
    }

    // MARK: - Pointer & Tooltips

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
        let tip = tooltipRegions.first(where: { $0.rect.contains(pt) })?.text
        if tip != activeTooltip {
            activeTooltip = tip
            toolTip = tip
        }
    }

    override public func mouseExited(with event: NSEvent) {
        activeTooltip = nil
        toolTip = nil
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    // MARK: - Accessibility

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? PeekAlertPreviewView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at point: NSPoint) -> Any? {
        if !intervalButton.isHidden && intervalButton.accessibilityFrame().contains(point) { return intervalButton }
        if !chartCanvasView.isHidden && chartCanvasView.accessibilityFrame().contains(point) {
            return chartCanvasView.accessibilityHitTest(point) ?? chartCanvasView
        }
        guard let kids = accessibilityChildren() else { return nil }
        for child in kids.reversed() {
            if let el = child as? NSAccessibilityElement, el.accessibilityFrame().contains(point) { return el }
            if let sub = child as? NSView, sub.accessibilityFrame().contains(point) { return sub }
        }
        return nil
    }

    override public func accessibilityChildren() -> [Any]? {
        guard let vm = viewModel else { return [] }
        var children: [Any] = []
        var parts: [PeekSpokenPart] = []

        if vm.isAccountAlert {
            if let label = vm.accountLabel, let val = vm.accountValueText {
                parts.append(.text(label, val, rect: accountLabelRect.union(accountValueRect)))
            }
            if let sub = vm.accountSubline, !sub.isEmpty {
                parts.append(.text(sub, rect: accountSublineRect))
            }
        } else {
            let lineRect = headerSymbolRect.union(headerLastRect).union(headerChangeRect.isEmpty ? headerLastRect : headerChangeRect)
            parts.append(.text(
                vm.headerSymbolText,
                PeekSpokenPart.joined(vm.headerLastText, vm.headerChangePercentText, vm.asOfText ?? ""),
                rect: lineRect
            ))
            if !readoutDisplayText.isEmpty {
                parts.append(.text(
                    readoutDisplayText,
                    rect: CGRect(x: CGFloat(PeekPanelMetrics.contentInsetX), y: Self.readoutRowY, width: max(0, bounds.width - CGFloat(PeekPanelMetrics.contentInsetX) * 2), height: Self.readoutRowHeight)
                ))
            }
            if !intervalButton.isHidden { children.append(intervalButton) }
            if !chartCanvasView.isHidden { children.append(chartCanvasView) }
            parts.append(contentsOf: placedMarketFacts.map(\.spoken))
        }

        if !alertHeadingRect.isEmpty {
            parts.append(.text(vm.alertGroupTitle, rect: alertHeadingRect))
        }
        parts.append(contentsOf: placedAlertFacts.map(\.spoken))
        if !vm.provenanceLine.isEmpty && !provenanceRect.isEmpty {
            parts.append(.text(vm.provenanceLine, rect: provenanceRect))
        }

        children.append(contentsOf: parts.compactMap { $0.element(in: self) })
        return children
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        guard let vm = viewModel else { return }

        if vm.isAccountAlert {
            drawAccountHero(vm)
        } else {
            drawSymbolHeader(vm)
            drawReadoutLine()
            for item in placedMarketFacts {
                PeekFactGridRenderer.drawFactItem(item, theme: theme)
            }
        }

        // Group "Alert" heading
        if !alertHeadingRect.isEmpty {
            let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
            KeelTypography.drawSingleLine(
                vm.alertGroupTitle,
                in: CGRect(x: alertHeadingRect.minX, y: alertHeadingRect.minY + 6.0, width: alertHeadingRect.width, height: 16.0),
                font: titleFont,
                color: theme.muted
            )
        }

        for item in placedAlertFacts {
            PeekFactGridRenderer.drawFactItem(item, theme: theme)
        }

        if !vm.provenanceLine.isEmpty && !provenanceRect.isEmpty {
            let provAttrs = KeelTypography.attributes(
                style: .subheadline,
                color: theme.muted,
                alignment: .left,
                lineBreakMode: .byWordWrapping
            )
            DrawnTextRecorder.note(DrawnText(text: vm.provenanceLine, availableSize: provenanceRect.size, neededSize: provenanceRect.size, isWrapped: true))
            (vm.provenanceLine as NSString).draw(with: provenanceRect, options: [.usesLineFragmentOrigin], attributes: provAttrs)
        }
    }

    private func drawAccountHero(_ vm: PeekAlertPreviewViewModel) {
        if let label = vm.accountLabel, !accountLabelRect.isEmpty {
            let font = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)
            KeelTypography.drawSingleLine(label, in: accountLabelRect, font: font, color: theme.muted)
        }
        if let value = vm.accountValueText, !accountValueRect.isEmpty {
            let font = KeelTypography.figures(ofSize: 26, weight: .bold)
            let color = PeekThemePalette.foreground(for: vm.accountValueTone, colorRole: vm.accountValueColorRole, theme: theme)
            KeelTypography.drawSingleLine(value, in: accountValueRect, font: font, color: color)
        }
        if let subline = vm.accountSubline, !accountSublineRect.isEmpty {
            let subAttrs = KeelTypography.attributes(
                style: .subheadline,
                color: theme.muted,
                alignment: .left,
                lineBreakMode: .byWordWrapping
            )
            DrawnTextRecorder.note(DrawnText(text: subline, availableSize: accountSublineRect.size, neededSize: accountSublineRect.size, isWrapped: true))
            (subline as NSString).draw(with: accountSublineRect, options: [.usesLineFragmentOrigin], attributes: subAttrs)
        }
    }

    private func drawSymbolHeader(_ vm: PeekAlertPreviewViewModel) {
        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let lastFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let chgFont = KeelTypography.figures(ofSize: 12, weight: .regular)
        let priceAlpha: CGFloat = vm.isHeaderPriceStanding ? Self.frozenAlpha : 1.0

        KeelTypography.drawSingleLine(
            vm.headerSymbolText,
            in: headerSymbolRect,
            font: symFont,
            color: theme.text
        )
        KeelTypography.drawSingleLine(
            vm.headerLastText,
            in: headerLastRect,
            font: lastFont,
            color: theme.text.withAlphaComponent(priceAlpha)
        )
        if !vm.headerChangePercentText.isEmpty && !headerChangeRect.isEmpty {
            let chgColor = PeekThemePalette.foreground(
                for: vm.headerChangeTone,
                colorRole: vm.headerChangeColorRole,
                theme: theme
            ).withAlphaComponent(priceAlpha)
            KeelTypography.drawSingleLine(
                vm.headerChangePercentText,
                in: headerChangeRect,
                font: chgFont,
                color: chgColor
            )
        }
        if let asOf = vm.asOfText, !asOfRect.isEmpty {
            KeelTypography.drawSingleLine(asOf, in: asOfRect, font: Self.asOfFont, color: theme.muted)
        }
    }

    private func drawReadoutLine() {
        guard !readoutFigures.isEmpty else { return }
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let maxTextEnd = max(insetX + 40.0, bounds.width - insetX)
        let availW = maxTextEnd - insetX

        let symFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
        let wordFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let numFont = KeelTypography.figures(ofSize: 11, weight: .regular)

        func measure(_ text: String, font: NSFont) -> CGFloat {
            guard !text.isEmpty else { return 0.0 }
            return ceil(KeelTypography.measureSingleLine(text, font: font).width)
        }

        let prefixW = readoutSymbolPrefix.isEmpty ? 0.0 : (measure(readoutSymbolPrefix, font: symFont) + 6.0)
        let timeW = readoutTimeText.isEmpty ? 0.0 : (measure(readoutTimeText, font: wordFont) + 6.0)

        var ohlcParts: [(letter: String, lw: CGFloat, price: String, pw: CGFloat)] = []
        ohlcParts.reserveCapacity(readoutFigures.count)
        var ohlcW: CGFloat = 0.0
        for (idx, item) in readoutFigures.enumerated() {
            let lw = measure(item.letter, font: wordFont)
            let pw = measure(item.price, font: numFont)
            ohlcParts.append((item.letter, lw, item.price, pw))
            ohlcW += lw + 2.0 + pw + (idx + 1 < readoutFigures.count ? 5.0 : 0.0)
        }

        let shortChange = readoutChangeText.components(separatedBy: " (").first ?? readoutChangeText
        let fullChgW = readoutChangeText.isEmpty ? 0.0 : (6.0 + measure(readoutChangeText, font: numFont))
        let shortChgW = shortChange.isEmpty ? 0.0 : (6.0 + measure(shortChange, font: numFont))

        let volLabel = localizer.string("trade.volLabel")
        let volParts = readoutVolumeText.split(separator: " ", maxSplits: 1).map(String.init)
        let volValue = (volParts.count == 2) ? volParts[1] : ""
        let volLabelW = volValue.isEmpty ? 0.0 : measure(volLabel, font: wordFont)
        let volValueW = volValue.isEmpty ? 0.0 : measure(volValue, font: numFont)
        let volW = volValue.isEmpty ? 0.0 : (6.0 + volLabelW + 2.0 + volValueW)

        // Overflow drop order (`A164` Point 5): volume drops first, then time; chart symbol prefix and OHLC stay.
        let showTime: Bool
        let chosenChange: String
        let showVolume: Bool

        if prefixW + timeW + ohlcW + fullChgW + volW <= availW + 0.5 {
            showTime = !readoutTimeText.isEmpty
            chosenChange = readoutChangeText
            showVolume = !volValue.isEmpty
        } else if prefixW + timeW + ohlcW + fullChgW <= availW + 0.5 {
            showTime = !readoutTimeText.isEmpty
            chosenChange = readoutChangeText
            showVolume = false
        } else if prefixW + ohlcW + fullChgW <= availW + 0.5 {
            showTime = false
            chosenChange = readoutChangeText
            showVolume = false
        } else if prefixW + ohlcW + shortChgW <= availW + 0.5 {
            showTime = false
            chosenChange = shortChange
            showVolume = false
        } else {
            showTime = false
            chosenChange = ""
            showVolume = false
        }

        var x = insetX
        func place(_ text: String, width tw: CGFloat, font: NSFont, color: NSColor, gap: CGFloat = 5.0) {
            guard !text.isEmpty, tw > 0 else { return }
            guard x + tw <= maxTextEnd + 0.5 else { return }
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: x, y: Self.readoutRowY, width: tw + 1.0, height: Self.readoutRowHeight),
                font: font,
                color: color
            )
            x += tw + gap
        }

        if !readoutSymbolPrefix.isEmpty {
            place(readoutSymbolPrefix, width: measure(readoutSymbolPrefix, font: symFont), font: symFont, color: theme.text, gap: 6.0)
        }
        if showTime {
            place(readoutTimeText, width: measure(readoutTimeText, font: wordFont), font: wordFont, color: theme.muted, gap: 6.0)
        }
        for (idx, part) in ohlcParts.enumerated() {
            guard x + part.lw + 2.0 + part.pw <= maxTextEnd + 0.5 else { break }
            place(part.letter, width: part.lw, font: wordFont, color: theme.muted, gap: 2.0)
            place(part.price, width: part.pw, font: numFont, color: theme.text, gap: idx + 1 < ohlcParts.count ? 5.0 : 0.0)
        }

        let chgColor: NSColor
        switch readoutChangeTone {
        case .up: chgColor = theme.rise
        case .down: chgColor = theme.fall
        default: chgColor = theme.muted
        }
        if !chosenChange.isEmpty {
            x += 6.0
            place(chosenChange, width: measure(chosenChange, font: numFont), font: numFont, color: chgColor, gap: 0.0)
        }

        if showVolume {
            x += 6.0
            place(volLabel, width: volLabelW, font: wordFont, color: theme.muted, gap: 2.0)
            place(volValue, width: volValueW, font: numFont, color: theme.text, gap: 0.0)
        }
    }
}
