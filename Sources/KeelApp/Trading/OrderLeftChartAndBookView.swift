import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Left `440 × 512 pt` context column of the `1040 × 680` Order Window (`Q-Peek.src.html` `.tw-ctx`, `TICKET.md`, `PLAN.md` A06):
/// - Upper `292 pt`: underlying symbol header (`NVDA 184.35 +3.34% [5m]`), compact OHLC + change readout (`Latest` / `Pinned`),
///   and interactive `ChartCanvasView(style: .order)` (`424 × 242 pt`) with draggable draft price lines, shaded risk/reward/trail zones,
///   position `Avg` line, working order lines, and price alert lines.
/// - Lower `220 pt`:
///   - Stocks / ETFs / Combos: mirrored 2-column SMART Order Book ladder (`Venue | Size | Bid` vs `Ask | Size | Venue`),
///     `Spread` bar, and 3 provenance/budget lines (`At bid / At ask / Last`, `SMART book from …`, `Depth lines 2 of 3 (shared with TWS)`).
///   - Single-leg Options: 8-row Option Quote card (`Bid`, `Ask`, `Mid`, `Last`, `Volume`, `Open interest`, `Implied volatility`, `Delta`)
///     with per-share / `100 shares` contract footnote (`ORDER-WINDOW-TYPES.md` §2.5, `ticket-option-dark.png`).
@MainActor
public final class OrderLeftChartAndBookView: KeelFlippedView, KeelThemeable {
    public static let columnWidth: CGFloat = 440
    public static let chartBlockHeight: CGFloat = 292
    private static let lowerBlockHeight: CGFloat = 220

    /// In a small window the chart gives way first, so that the book or the option quote stays above the footer.
    private var chartBlockHeight: CGFloat {
        min(Self.chartBlockHeight, max(170, bounds.height - Self.lowerBlockHeight), bounds.height)
    }

    public let chartCanvasView: ChartCanvasView
    public private(set) var selectedIntervalId: String = "5m"
    public private(set) var isShowingOptionQuote: Bool = false

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            chartHeaderView.theme = theme
            chartCanvasView.theme = theme
            intervalButton.theme = theme
            orderBookView.theme = theme
            optionQuoteView.theme = theme
            needsDisplay = true
        }
    }

    /// Fired when a draggable draft line on `chartCanvasView` is dragged (`(lineId, price)`).
    public var onDragDraftLine: ((TicketChartLineId, Double) -> Void)?
    /// Fired when a Bid or Ask row in the SMART Order Book is clicked (`(price, isAsk)`).
    public var onPickBookPrice: ((Double, Bool) -> Void)?

    private let chartHeaderView: OrderChartHeaderReadoutView
    private let intervalButton: KeelButton
    private let orderBookView: OrderBookTwoColumnView
    private let optionQuoteView: OptionQuoteListView

    private var currentBars: [Bar] = []
    private var closeBeforeFirstBar: Double?
    private var currentDecimals: Int = 2
    private var currentInterval: BarInterval = .minute5
    private var hoveredBarIndex: Int?
    private var pinnedBarIndex: Int?
    public struct OptionQuoteRow: Sendable, Hashable {
        public let title: String
        public let value: String

        public init(title: String, value: String) {
            self.title = title
            self.value = value
        }
    }

    private var lastStoreRef: KeelStore?
    private var lastContract: Contract?
    private var lastTicketChart: TicketChartSection?
    private var lastFallbackCornerNote: String?
    private var lastOptionRows: [OptionQuoteRow]?
    private var lastOptionNote: String = ""
    private var lastOptionTitle: String = ""
    private var lastExcludedOrderId: String?
    private var lastAllowsBookClick: Bool = true

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.chartHeaderView = OrderChartHeaderReadoutView(theme: theme)
        self.intervalButton = KeelButton(
            title: "5m",
            role: .standard,
            size: .mini,
            theme: theme
        )
        self.chartCanvasView = ChartCanvasView(style: .order, theme: theme)
        self.orderBookView = OrderBookTwoColumnView(theme: theme)
        self.optionQuoteView = OptionQuoteListView(theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        addSubview(chartHeaderView)
        addSubview(intervalButton)
        addSubview(chartCanvasView)
        addSubview(orderBookView)
        addSubview(optionQuoteView)

        intervalButton.onAction = { [weak self] in
            self?.cycleChartInterval()
        }

        chartCanvasView.onHover = { [weak self] event in
            guard let self else { return }
            self.hoveredBarIndex = event?.barIndex
            self.refreshReadout()
        }

        chartCanvasView.onPinBar = { [weak self] event in
            guard let self else { return }
            self.pinnedBarIndex = event?.barIndex
            self.refreshReadout()
        }

        chartCanvasView.onLineDragChanged = { [weak self] event in
            self?.forwardChartLineDrag(event)
        }

        chartCanvasView.onLineDragEnded = { [weak self] event in
            self?.forwardChartLineDrag(event)
        }

        orderBookView.onPickLevel = { [weak self] price, isAsk in
            guard let self, self.lastAllowsBookClick else { return }
            self.onPickBookPrice?(price, isAsk)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Configuration

    public func configure(
        store: KeelStore,
        contract: Contract,
        ticketChart: TicketChartSection?,
        fallbackCornerNote: String? = nil,
        optionQuote: TicketOptionQuoteSection?,
        standaloneOptionRows: [OptionQuoteRow]? = nil,
        standaloneOptionNote: String? = nil,
        optionDisplayTitle: String? = nil,
        excludedOrderId: String? = nil,
        allowsInteraction: Bool = true
    ) {
        self.lastStoreRef = store
        self.lastContract = contract
        self.lastTicketChart = ticketChart
        self.lastFallbackCornerNote = fallbackCornerNote
        self.lastOptionRows = optionQuote?.rows.map { OptionQuoteRow(title: $0.title, value: $0.value) } ?? standaloneOptionRows
        self.lastOptionNote = optionQuote?.note ?? standaloneOptionNote ?? ""
        self.lastOptionTitle = optionDisplayTitle ?? contract.displayLabel
        self.lastExcludedOrderId = excludedOrderId
        self.lastAllowsBookClick = allowsInteraction

        let localizer = store.localizer
        let underlyingSymbol = contract.symbol
        let spec = ChartIntervalCatalog.spec(for: selectedIntervalId)
        self.currentInterval = spec.barInterval
        intervalButton.title = spec.localizedShortLabel(using: store.localizer)

        let stockContract = store.market.facts(underlyingSymbol).value?.contract
            ?? store.equityOrIndexContract(forSymbol: underlyingSymbol)
            ?? contract
        let tick = stockContract.minTick
        let dp: Int = (tick > 0 && tick < 0.009) ? 4 : 2
        self.currentDecimals = dp

        let stockQuote = store.quote(for: stockContract)

        // 1. The bars that IB has sent so far; the frame stands and says so while there are none.
        let isReplaying = store.replayEngine.isReplaying
        let moment = store.replayEngine.moment
        let series = store.orderChartBars(of: stockContract)
        var bars = series.value ?? []
        let seriesNote: String?
        switch series {
        case .ready: seriesNote = nil
        case .waiting: seriesNote = localizer.string("phrase.waitingHistory")
        case .refused(let error): seriesNote = store.refusalText(for: error)
        }

        if !isReplaying, let liveLast = stockQuote?.last, liveLast.isFinite, !bars.isEmpty {
            let tailIdx = bars.count - 1
            let tail = bars[tailIdx]
            if abs(tail.close - liveLast) > 1e-9 {
                bars[tailIdx] = Bar(
                    timestamp: tail.timestamp,
                    open: tail.open,
                    high: max(tail.high, liveLast),
                    low: min(tail.low, liveLast),
                    close: liveLast,
                    volume: tail.volume,
                    vwap: tail.vwap,
                    interval: tail.interval,
                    session: tail.session,
                    tradeDayOffset: tail.tradeDayOffset
                )
            }
        }
        // The last candles, as many as fit at the width that Trade gives them; the ones before them only feed the averages.
        shownBarCount = store.orderChartBarCount(plotWidth: chartPlotWidth)
        let averages = (store.settings.showMovingAverages ? [20, 50] : []).map { period in
            ChartAverageSpec(
                id: "ma-\(period)", period: period, customValues: Array(KeptIndicators.ma(bars, period: period).suffix(shownBarCount))
            )
        }
        bars = Array(bars.suffix(shownBarCount))
        // A pinned candle stays the same one while new ones push it to the left.
        if let pin = pinnedBarIndex, currentBars.indices.contains(pin) {
            let pinned = currentBars[pin].timestamp
            pinnedBarIndex = bars.firstIndex { $0.timestamp == pinned }
        }
        self.currentBars = bars
        self.closeBeforeFirstBar = store.orderChartCloseBefore(bars, of: stockContract)
        if let pin = pinnedBarIndex, !bars.indices.contains(pin) {
            pinnedBarIndex = nil
        }

        // 2. Build horizontal price lines (`Avg`, working orders, active price alerts, and draft lines)
        let lastPrice = stockQuote?.last ?? bars.last?.close ?? 0
        var taggedLines: [ChartTaggedLine] = []
        var includePrices: [Double] = []

        if let pos = store.effectivePositions.first(where: {
            $0.contract.symbol == underlyingSymbol && $0.contract.kind != .option && $0.quantity != 0
        }) {
            let avgLabel = "\(localizer.format("ticket.ui.chartAvg", KeelFormat.decimal(pos.averagePrice, decimals: dp))) \u{00B7} \(KeelFormat.quantity(pos.quantity))"
            taggedLines.append(
                ChartTaggedLine(
                    id: "avg",
                    price: pos.averagePrice,
                    label: avgLabel,
                    tone: .averageCost,
                    isDraggable: false
                )
            )
            if lastPrice > 0, abs(pos.averagePrice - lastPrice) / lastPrice < 0.035 {
                includePrices.append(pos.averagePrice)
            }
        }

        for order in store.effectiveOpenOrders where order.contract.symbol == underlyingSymbol && order.status.isWorking {
            guard order.id != excludedOrderId,
                  order.contract.kind != .option,
                  !order.isCombo else {
                continue
            }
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
            let label = TradingPhrases(localizer: localizer, now: store.clock.now).chartLabel(of: order, price: KeelFormat.decimal(orderPrice, decimals: dp), quantity: rem)
            taggedLines.append(
                ChartTaggedLine(
                    id: "order.\(order.id)",
                    price: orderPrice,
                    label: label,
                    tone: order.side == .buy ? .buyOrder : .sellOrder,
                    isDraggable: false
                )
            )
            if lastPrice > 0, abs(orderPrice - lastPrice) / lastPrice < 0.035 {
                includePrices.append(orderPrice)
            }
        }

        for rule in store.alertEngineState.rules where rule.isEnabled && rule.subject.underlyingSymbol == underlyingSymbol {
            guard rule.subject.category != .option || !rule.condition.kind.watchesOptionContract,
                  let level = rule.chartLevelPrice,
                  level.isFinite,
                  level > 0 else {
                continue
            }
            let alertLabel = localizer.format("ticket.ui.chartAlert", KeelFormat.decimal(level, decimals: dp))
            taggedLines.append(
                ChartTaggedLine(
                    id: "alert.\(rule.id)",
                    price: level,
                    label: alertLabel,
                    tone: .alert,
                    isDraggable: false,
                    showsBellIcon: true
                )
            )
            if lastPrice > 0, abs(level - lastPrice) / lastPrice < 0.035 {
                includePrices.append(level)
            }
        }

        for line in (ticketChart?.lines ?? []) {
            let tone: ChartLineTone
            switch line.id {
            case .bracketStop:
                tone = .draftStop
            case .trailing, .trigger:
                tone = .draftTrigger
            case .bracketTarget:
                tone = .draftTarget
            case .marker:
                tone = .draftPegged
            case .entry, .limit, .priceCap:
                tone = .draftEntry
            }
            taggedLines.append(
                ChartTaggedLine(
                    id: "draft.\(line.id.rawValue)",
                    price: line.price,
                    label: line.label,
                    tone: tone,
                    isDraggable: allowsInteraction && line.isDraggable,
                    tooltip: line.help
                )
            )
            includePrices.append(line.price)
        }

        let shadedZones: [ChartShadedZone] = (ticketChart?.zones ?? []).enumerated().map { idx, zone in
            let zoneTone: ChartZoneTone
            switch zone.kind {
            case .loss: zoneTone = .loss
            case .gain: zoneTone = .gain
            case .trail: zoneTone = .trail
            }
            return ChartShadedZone(
                id: "draft.zone.\(idx)",
                lowPrice: zone.lowPrice,
                highPrice: zone.highPrice,
                tone: zoneTone,
                label: zone.label.isEmpty ? nil : zone.label
            )
        }

        let schedule = store.market.facts(stockContract).value?.schedule ?? stockContract.sessionSchedule()
        let isFrozen = (stockQuote?.feedKind.isFrozen == true) || (!store.connectionState.isConnected && !isReplaying)
        let sessionLabels: [SessionKind: String] = [
            .weekend: localizer.string("session.weekend"),
            .early: localizer.string("session.early"),
            .overnight: localizer.string("session.overnight"),
            .pre: localizer.string("session.pre"),
            .regular: localizer.string("session.regular"),
            .after: localizer.string("session.after")
        ]
        let priceStep = stockContract.defaultPriceIncrement(forPrice: max(0.01, lastPrice))

        chartCanvasView.model = ChartCanvasModel(
            bars: bars,
            interval: spec.barInterval,
            decimals: dp,
            priceStep: priceStep,
            seriesMode: .candles,
            candleFillStyle: store.settings.candleStyle == .hollowRising ? .hollow : .filled,
            showsSessionBands: true,
            sessionLabels: sessionLabels,
            schedule: schedule,
            previousClose: stockQuote?.previousClose,
            lastPrice: lastPrice > 0 ? lastPrice : nil,
            lastPriceIsUp: (stockQuote?.change ?? 0) >= 0,
            countdownText: isFrozen ? localizer.string("phrase.frozen") : nil,
            isFrozen: isFrozen,
            isPastSeries: isReplaying,
            showsVisibleExtremes: true,
            averages: averages,
            showsVolume: true,
            lines: taggedLines,
            shadedZones: shadedZones,
            pinnedBar: pinnedBarIndex.map { ChartPinnedBar(barIndex: $0) },
            includePrices: includePrices,
            cornerNote: seriesNote ?? ticketChart?.cornerNote ?? fallbackCornerNote,
            accessibilitySummary: ([underlyingSymbol] + taggedLines.map(\.label)).filter { !$0.isEmpty }.joined(separator: ", ")
        ).withDates(inLocale: localizer.language.localeIdentifier)

        // 3. Configure chart header & OHLC readout
        let lastStr = lastPrice > 0 ? KeelFormat.decimal(lastPrice, decimals: dp) : KeelFormat.emDash
        let pctStr = stockQuote?.changePercent.map { KeelFormat.percent($0, decimals: 2, signed: true) } ?? ""
        let pctTone: TradingTone = ((stockQuote?.change ?? 0) > 0) ? .up : (((stockQuote?.change ?? 0) < 0) ? .down : .neutral)
        chartHeaderView.configureSymbolLine(
            symbol: underlyingSymbol,
            lastText: lastStr,
            percentText: pctStr,
            percentTone: pctTone,
            localizer: localizer
        )
        refreshReadout()

        // 4. Configure lower half: Option Quote (single-leg options) vs SMART Order Book (stocks/ETFs/combos)
        if let optionRows = self.lastOptionRows {
            isShowingOptionQuote = true
            orderBookView.isHidden = true
            optionQuoteView.isHidden = false
            optionQuoteView.configure(
                contractTitle: lastOptionTitle,
                rows: optionRows,
                note: lastOptionNote
            )
        } else {
            isShowingOptionQuote = false
            optionQuoteView.isHidden = true
            orderBookView.isHidden = false

            let reading = store.market.book(stockContract)
            let book = reading.value ?? OrderBookSnapshot(
                symbol: underlyingSymbol,
                bids: [],
                asks: [],
                isFullDepthSubscribed: false,
                limitation: nil,
                note: nil
            )
            let lastPrint = store.market.trades(stockContract).value?.first
            orderBookView.configure(
                book: book,
                sourceNote: book.note.map(store.explained),
                missingBookText: reading.error.map { store.refusalText(for: $0) } ?? (reading.isWaiting ? KeelFormat.emDash : nil),
                lastVenue: lastPrint?.venue,
                decimals: dp,
                isDelayed: stockQuote?.feedKind.isDelayed == true,
                isFrozen: isFrozen,
                frozenSinceText: (!store.connectionState.isConnected && !isReplaying)
                    ? store.lastDisconnectedAt.map {
                        localizer.format("phrase.frozenSince", "\(KeelFormat.timeOfDay(minute: EasternWallTime(date: $0).minuteOfDay)) ET")
                    }
                    : nil,
                isReplaying: isReplaying,
                replayAsOfText: isReplaying
                    ? localizer.format(
                        "phrase.asOf",
                        "\(moment.calendarDate.label), \(KeelFormat.timeOfDay(minute: moment.calendarMinuteET)) ET"
                    )
                    : nil,
                depthUsed: store.dataBudget.depthLinesUsed,
                depthMax: store.dataBudget.depthLinesLimit,
                canClickRows: allowsInteraction && store.currentTradeGate(forSymbol: underlyingSymbol).isAllowed,
                localizer: localizer
            )
        }

        needsLayout = true
        needsDisplay = true
    }

    /// Programmatically clicks a Bid or Ask row in the SMART Order Book (used by tests & VoiceOver actions).
    @discardableResult
    public func clickBookRow(isAsk: Bool, row: Int) -> Bool {
        guard !isShowingOptionQuote, lastAllowsBookClick else { return false }
        return orderBookView.triggerRow(isAsk: isAsk, index: row)
    }

    // MARK: - Candles that Fit

    /// How many candles were asked for at the width of the last picture.
    private var shownBarCount = 0
    /// The room for candles: the chart less the prices at its right edge (`ChartStyle.order`).
    private var chartPlotWidth: Double { Double(max(0, bounds.width - 16)) - 54 }

    // MARK: - Interval Cycling, Drag Forwarding, & Readout

    private func cycleChartInterval() {
        selectedIntervalId = ChartIntervalCatalog.nextTileIntervalId(after: selectedIntervalId)
        lastStoreRef?.setOrderChartInterval(selectedIntervalId)
        showAgain()
    }

    /// What was shown last, for another interval or another width.
    private func showAgain() {
        if let store = lastStoreRef, let contract = lastContract {
            configure(
                store: store,
                contract: contract,
                ticketChart: lastTicketChart,
                fallbackCornerNote: lastFallbackCornerNote,
                optionQuote: nil,
                standaloneOptionRows: lastOptionRows,
                standaloneOptionNote: lastOptionNote,
                optionDisplayTitle: lastOptionTitle,
                excludedOrderId: lastExcludedOrderId,
                allowsInteraction: lastAllowsBookClick
            )
        }
    }

    private func forwardChartLineDrag(_ event: ChartLineDragEvent) {
        guard event.lineId.hasPrefix("draft.") else { return }
        let raw = String(event.lineId.dropFirst("draft.".count))
        guard let lineId = TicketChartLineId(rawValue: raw) else { return }
        let targetPrice = event.isCancelled ? event.originalPrice : event.price
        onDragDraftLine?(lineId, targetPrice)
    }

    private func refreshReadout() {
        guard let store = lastStoreRef else { return }
        let localizer = store.localizer
        guard !currentBars.isEmpty else {
            chartHeaderView.configureReadout(
                timeText: "",
                openText: "",
                highText: "",
                lowText: "",
                closeText: "",
                changeText: "",
                changeTone: .neutral,
                badgeText: nil
            )
            return
        }

        let idx: Int
        let badge: String?
        if let hov = hoveredBarIndex, currentBars.indices.contains(hov) {
            idx = hov
            badge = nil
        } else if let pin = pinnedBarIndex, currentBars.indices.contains(pin) {
            idx = pin
            badge = localizer.string("trade.pinned")
        } else {
            idx = currentBars.count - 1
            badge = localizer.string("trade.latest")
        }

        let bar = currentBars[idx]
        let ro = ChartGeometry.readout(
            bars: currentBars,
            at: idx,
            closeBefore: closeBeforeFirstBar,
            decimals: currentDecimals
        )
        let wall = EasternWallTime(date: bar.timestamp)
        let timeStr = currentInterval.isIntraday
            ? KeelFormat.timeOfDay(minute: wall.minuteOfDay)
            : wall.calendarDate.shortLabel
        let chgStr = (ro.open == KeelFormat.emDash) ? "" : ro.changeSummary
        let tone: TradingTone = ro.direction > 0 ? .up : (ro.direction < 0 ? .down : .neutral)

        chartHeaderView.configureReadout(
            timeText: timeStr,
            openText: localizer.format("ticket.ui.chartOpen", ro.open),
            highText: localizer.format("ticket.ui.chartHigh", ro.high),
            lowText: localizer.format("ticket.ui.chartLow", ro.low),
            closeText: localizer.format("ticket.ui.chartClose", ro.close),
            changeText: chgStr,
            changeTone: tone,
            badgeText: badge
        )
    }

    // MARK: - Layout & Dividers

    override public func layout() {
        super.layout()
        let w = bounds.width
        let chartBlockH = chartBlockHeight
        let isRTL = (theme.layoutDirection == .rightToLeft)

        chartHeaderView.frame = CGRect(x: 8, y: 6, width: max(0, w - 16), height: 42)
        let btnSize = intervalButton.intrinsicContentSize
        let btnX = isRTL
            ? max(8, w - 8 - chartHeaderView.symbolClusterWidth - 6 - btnSize.width)
            : min(max(8, w - btnSize.width - 8), 8 + chartHeaderView.symbolClusterWidth + 6)
        intervalButton.frame = CGRect(x: btnX, y: 8, width: btnSize.width, height: 18)

        let canvasY: CGFloat = 50
        let canvasH = max(0, chartBlockH - canvasY)
        chartCanvasView.frame = CGRect(x: 8, y: canvasY, width: max(0, w - 16), height: canvasH)

        let lowerRect = CGRect(
            x: 0,
            y: chartBlockH,
            width: w,
            height: max(0, bounds.height - chartBlockH)
        )
        orderBookView.frame = lowerRect
        optionQuoteView.frame = lowerRect
        if let store = lastStoreRef, store.orderChartBarCount(plotWidth: chartPlotWidth) != shownBarCount { showAgain() }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        // Horizontal hairline separating chart (`292 pt`) from Order Book / Option Quote (`220 pt`)
        let midY = chartBlockHeight
        let hSep = NSBezierPath()
        hSep.lineWidth = 1.0
        hSep.move(to: CGPoint(x: 0, y: midY))
        hSep.line(to: CGPoint(x: w, y: midY))
        theme.separator.setStroke()
        hSep.stroke()

        // Vertical hairline on the trailing edge separating left column (`440 pt`) from Form / Review (`600 pt`)
        let vX = (theme.layoutDirection == .rightToLeft) ? 0.5 : (w - 0.5)
        let vSep = NSBezierPath()
        vSep.lineWidth = 1.0
        vSep.move(to: CGPoint(x: vX, y: 0))
        vSep.line(to: CGPoint(x: vX, y: h))
        theme.separator.setStroke()
        vSep.stroke()
    }
}

// MARK: - Compact Chart Header & OHLC Readout View

@MainActor
private final class OrderChartHeaderReadoutView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    private(set) var symbolClusterWidth: CGFloat = 150

    private var symbolText: String = ""
    private var lastText: String = ""
    private var percentText: String = ""
    private var percentTone: TradingTone = .neutral

    private var timeText: String = ""
    private var openText: String = ""
    private var highText: String = ""
    private var lowText: String = ""
    private var closeText: String = ""
    private var changeText: String = ""
    private var changeTone: TradingTone = .neutral
    private var badgeText: String?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configureSymbolLine(
        symbol: String,
        lastText: String,
        percentText: String,
        percentTone: TradingTone,
        localizer: Localizer
    ) {
        self.symbolText = symbol
        self.lastText = lastText
        self.percentText = percentText
        self.percentTone = percentTone

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let pctFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
        var w = KeelTypography.measureSingleLine(symbol, font: symFont).width + 6
        w += KeelTypography.measureSingleLine(lastText, font: pxFont).width
        if !percentText.isEmpty {
            w += 6 + KeelTypography.measureSingleLine(percentText, font: pctFont).width
        }
        self.symbolClusterWidth = ceil(w)
        needsDisplay = true
    }

    func configureReadout(
        timeText: String,
        openText: String,
        highText: String,
        lowText: String,
        closeText: String,
        changeText: String,
        changeTone: TradingTone,
        badgeText: String?
    ) {
        self.timeText = timeText
        self.openText = openText
        self.highText = highText
        self.lowText = lowText
        self.closeText = closeText
        self.changeText = changeText
        self.changeTone = changeTone
        self.badgeText = badgeText
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let pctFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)

        let pctColor: NSColor
        switch percentTone {
        case .up: pctColor = theme.rise
        case .down: pctColor = theme.fall
        case .neutral: pctColor = theme.muted
        }

        // Row 1: `NVDA  184.35  +3.34%`
        var cursorX: CGFloat = isRTL ? w : 2
        func placeTop(_ text: String, font: NSFont, color: NSColor, gap: CGFloat = 6) {
            guard !text.isEmpty else { return }
            let tw = KeelTypography.measureSingleLine(text, font: font).width
            let rx = isRTL ? (cursorX - tw) : cursorX
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: rx, y: 1, width: tw + 2, height: 20),
                font: font,
                color: color,
                alignment: isRTL ? .right : .left
            )
            cursorX = isRTL ? (rx - gap) : (rx + tw + gap)
        }
        placeTop(symbolText, font: symFont, color: theme.text)
        placeTop(lastText, font: pxFont, color: theme.text)
        placeTop(percentText, font: pctFont, color: pctColor)

        // Row 2: `1:50 PM  O 184.94  H 185.06  L 184.30  C 184.35  −0.59 (−0.32%)  [Latest]`
        let roFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        var roX: CGFloat = isRTL ? w : 2
        func placeRO(_ text: String, color: NSColor, gap: CGFloat = 6) {
            guard !text.isEmpty else { return }
            let tw = KeelTypography.measureSingleLine(text, font: roFont).width
            let rx = isRTL ? (roX - tw) : roX
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: rx, y: 23, width: tw + 2, height: 16),
                font: roFont,
                color: color,
                alignment: isRTL ? .right : .left
            )
            roX = isRTL ? (rx - gap) : (rx + tw + gap)
        }

        placeRO(timeText, color: theme.muted)
        placeRO(openText, color: theme.text)
        placeRO(highText, color: theme.text)
        placeRO(lowText, color: theme.text)
        placeRO(closeText, color: theme.text)

        let chgColor: NSColor
        switch changeTone {
        case .up: chgColor = theme.rise
        case .down: chgColor = theme.fall
        case .neutral: chgColor = theme.muted
        }
        // In a narrow column the tag keeps its place and the change is shortened, or left out, instead of lying under it.
        let badgeWidth = badgeText.map {
            KeelTagView.measuredSize(for: KeelTagModel(text: $0, tone: .scannerIB, isCompact: true)).width + 4
        } ?? 0
        let room = (isRTL ? roX : w - roX) - badgeWidth
        let short = changeText.components(separatedBy: " (").first ?? changeText
        if let fitting = [changeText, short].first(where: { KeelTypography.measureSingleLine($0, font: roFont).width <= room }) {
            placeRO(fitting, color: chgColor)
        }

        if let badgeText, !badgeText.isEmpty {
            let tagModel = KeelTagModel(text: badgeText, tone: .scannerIB, isCompact: true)
            let tagSize = KeelTagView.measuredSize(for: tagModel)
            let tx = isRTL ? max(2, roX - tagSize.width) : min(max(2, w - tagSize.width - 2), roX + 2)
            KeelTagView.draw(
                model: tagModel,
                in: CGRect(x: tx, y: 23, width: tagSize.width, height: 16),
                theme: theme
            )
        }
    }
}

// MARK: - Mirrored 2-Column SMART Order Book View (`detail.html` `dt-two`)

@MainActor
private final class OrderBookTwoColumnView: KeelFlippedView, KeelThemeable {
    struct LadderEntry: Sendable, Hashable {
        let price: Double
        let priceText: String
        let sizeText: String
        let venueText: String
        let cumulativeFraction: CGFloat
        let tooltip: String
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onPickLevel: ((Double, Bool) -> Void)?

    private var titleText: String = ""
    private var venueHeadText: String = ""
    private var sizeHeadText: String = ""
    private var bidHeadText: String = ""
    private var askHeadText: String = ""
    private var delayedBadgeText: String?
    private var asOfText: String = ""
    private var warningLineText: String?
    private var emptyBookText: String?
    private var bids: [LadderEntry] = []
    private var asks: [LadderEntry] = []
    private var spreadText: String = ""
    private var footerLines: [String] = []
    private var canClickRows: Bool = true
    private var hoveredCell: (isAsk: Bool, index: Int)?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private static func displayVenueName(_ code: String) -> String {
        switch code.uppercased() {
        case "NSDQ", "NASDAQ": return "NASDAQ"
        case "CBOE": return "Cboe"
        default: return code
        }
    }

    func configure(
        book: OrderBookSnapshot,
        sourceNote: String?,
        missingBookText: String?,
        lastVenue: String?,
        decimals dp: Int,
        isDelayed: Bool,
        isFrozen: Bool,
        frozenSinceText: String?,
        isReplaying: Bool,
        replayAsOfText: String?,
        depthUsed: Int,
        depthMax: Int,
        canClickRows: Bool,
        localizer: Localizer
    ) {
        self.titleText = localizer.string("ticket.ui.orderBook")
        self.venueHeadText = localizer.string("ticket.ui.venue")
        self.sizeHeadText = localizer.string("ticket.ui.size")
        self.bidHeadText = localizer.string("ticket.word.bid")
        self.askHeadText = localizer.string("ticket.word.ask")
        self.delayedBadgeText = isDelayed ? localizer.string("phrase.delayed") : nil
        self.asOfText = replayAsOfText ?? ""
        self.canClickRows = canClickRows
        setAccessibilityLabel(titleText)

        if isFrozen, let frozenSinceText {
            self.warningLineText = frozenSinceText
        } else if isReplaying {
            self.warningLineText = localizer.string("detail.bookNotRecordedReplay")
        } else {
            self.warningLineText = nil
        }

        guard !book.bids.isEmpty || !book.asks.isEmpty else {
            if let missingBookText {
                self.emptyBookText = missingBookText
            } else if book.limitation == .indexHasNoOrderBook {
                self.emptyBookText = localizer.string("ticket.ui.indexNoBook")
            } else {
                self.emptyBookText = localizer.string("ticket.ui.noOrderBook")
            }
            self.bids = []
            self.asks = []
            self.spreadText = ""
            self.footerLines = []
            needsDisplay = true
            return
        }

        self.emptyBookText = nil
        let maxLevels = warningLineText == nil ? 4 : 3
        let shownBids = Array(book.bids.prefix(maxLevels))
        let shownAsks = Array(book.asks.prefix(maxLevels))

        var bidCum = 0
        let bidCums: [Int] = shownBids.map { level in
            bidCum += level.size
            return bidCum
        }
        var askCum = 0
        let askCums: [Int] = shownAsks.map { level in
            askCum += level.size
            return askCum
        }
        let maxCum = CGFloat(max(1, bidCums.last ?? 0, askCums.last ?? 0))

        self.bids = zip(shownBids, bidCums).map { level, cum in
            let pxStr = KeelFormat.decimal(level.price, decimals: dp)
            return LadderEntry(
                price: level.price,
                priceText: pxStr,
                sizeText: KeelFormat.integer(level.size),
                venueText: Self.displayVenueName(level.marketMaker),
                cumulativeFraction: max(0.03, min(1.0, CGFloat(cum) / maxCum)),
                tooltip: localizer.format("ticket.ui.sellLimitBookTip", pxStr)
            )
        }
        self.asks = zip(shownAsks, askCums).map { level, cum in
            let pxStr = KeelFormat.decimal(level.price, decimals: dp)
            return LadderEntry(
                price: level.price,
                priceText: pxStr,
                sizeText: KeelFormat.integer(level.size),
                venueText: Self.displayVenueName(level.marketMaker),
                cumulativeFraction: max(0.03, min(1.0, CGFloat(cum) / maxCum)),
                tooltip: localizer.format("ticket.ui.buyLimitBookTip", pxStr)
            )
        }

        if let bestBid = shownBids.first?.price, let bestAsk = shownAsks.first?.price {
            let sp = max(0, bestAsk - bestBid)
            let mid = (bestBid + bestAsk) * 0.5
            let spPct = mid > 0 ? (sp / mid) * 100.0 : 0
            self.spreadText = localizer.format(
                "ticket.ui.spread",
                KeelFormat.decimal(sp, decimals: dp),
                "\(KeelFormat.decimal(spPct, decimals: 3))%"
            )
        } else {
            self.spreadText = ""
        }

        let noneWord = localizer.string("ticket.ui.noneWord")
        let bestBidPx = book.bids.first?.price
        let bestAskPx = book.asks.first?.price
        var atBidVenues: [String] = []
        for row in book.bids where row.price == bestBidPx {
            let v = Self.displayVenueName(row.marketMaker)
            if !atBidVenues.contains(v) { atBidVenues.append(v) }
        }
        var atAskVenues: [String] = []
        for row in book.asks where row.price == bestAskPx {
            let v = Self.displayVenueName(row.marketMaker)
            if !atAskVenues.contains(v) { atAskVenues.append(v) }
        }
        let atBidStr = atBidVenues.isEmpty ? noneWord : atBidVenues.joined(separator: ", ")
        let atAskStr = atAskVenues.isEmpty ? noneWord : atAskVenues.joined(separator: ", ")
        let line1: String
        if let lastVenue, !lastVenue.isEmpty {
            line1 = localizer.format("ticket.ui.atBidAskLast", atBidStr, atAskStr, Self.displayVenueName(lastVenue))
        } else {
            line1 = localizer.format("ticket.ui.atBidAsk", atBidStr, atAskStr)
        }

        let line2: String
        if let sourceNote {
            // Which exchanges give no depth is IB's own sentence (2152).
            line2 = sourceNote
        } else if book.isFullDepthSubscribed {
            var allVenues: [String] = []
            for row in (book.bids + book.asks) {
                let v = Self.displayVenueName(row.marketMaker)
                if !allVenues.contains(v) { allVenues.append(v) }
            }
            line2 = localizer.format("ticket.ui.smartBookFrom", allVenues.joined(separator: ", "))
        } else {
            line2 = localizer.string("ticket.ui.topOfBookOnlyNote")
        }

        let line3 = localizer.format("ticket.ui.depthLines", depthUsed, depthMax)
        self.footerLines = [line1, line2, line3]
        needsDisplay = true
    }

    @discardableResult
    func triggerRow(isAsk: Bool, index: Int) -> Bool {
        guard canClickRows else { return false }
        let list = isAsk ? asks : bids
        guard list.indices.contains(index) else { return false }
        onPickLevel?(list[index].price, isAsk)
        return true
    }

    private var ladderTopY: CGFloat {
        28 + (warningLineText == nil ? 0 : 17) + 21
    }

    private static let rowHeight: CGFloat = 21

    /// The rows that fit above the spread and the lines below it.
    private var shownRowCount: Int {
        let below = (spreadText.isEmpty ? 0 : 24) + 2 + CGFloat(footerLines.count) * 16
        let fitting = Int((bounds.height - ladderTopY - below) / Self.rowHeight)
        return min(max(bids.count, asks.count), max(1, fitting))
    }

    private func hitTestLadder(at point: CGPoint) -> (isAsk: Bool, index: Int)? {
        guard emptyBookText == nil else { return nil }
        let rowCount = shownRowCount
        guard rowCount > 0 else { return nil }
        let top = ladderTopY
        let rowH = Self.rowHeight
        let bottom = top + CGFloat(rowCount) * rowH
        guard point.y >= top, point.y < bottom, point.x >= 0, point.x <= bounds.width else {
            return nil
        }
        let idx = Int((point.y - top) / rowH)
        let isRightHalf = point.x >= bounds.width * 0.5
        let isAsk = (theme.layoutDirection == .rightToLeft) ? !isRightHalf : isRightHalf
        let list = isAsk ? asks : bids
        guard list.indices.contains(idx) else { return nil }
        return (isAsk, idx)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard canClickRows else {
            if hoveredCell != nil {
                hoveredCell = nil
                toolTip = nil
                needsDisplay = true
            }
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestLadder(at: pt)
        if hit?.isAsk != hoveredCell?.isAsk || hit?.index != hoveredCell?.index {
            hoveredCell = hit
            if let hit {
                let entry = hit.isAsk ? asks[hit.index] : bids[hit.index]
                toolTip = entry.tooltip
            } else {
                toolTip = nil
            }
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredCell != nil {
            hoveredCell = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard canClickRows else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = hitTestLadder(at: pt) {
            _ = triggerRow(isAsk: hit.isAsk, index: hit.index)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let padX: CGFloat = 10

        // 1. Header row (`Order book` + optional `Delayed` tag + `asOf`)
        let titleFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        KeelTypography.drawSingleLine(
            titleText,
            in: CGRect(x: padX, y: 5, width: w - padX * 2, height: 20),
            font: titleFont,
            color: theme.text,
            alignment: isRTL ? .right : .left
        )

        if let delayedBadgeText {
            let titleW = KeelTypography.measureSingleLine(titleText, font: titleFont).width
            let tagModel = KeelTagModel(text: delayedBadgeText, tone: .warning, isCompact: true)
            let tagSize = KeelTagView.measuredSize(for: tagModel)
            let tx = isRTL ? max(padX, w - padX - titleW - 8 - tagSize.width) : (padX + titleW + 8)
            KeelTagView.draw(model: tagModel, in: CGRect(x: tx, y: 7, width: tagSize.width, height: tagSize.height), theme: theme)
        }

        if !asOfText.isEmpty {
            KeelTypography.drawSingleLine(
                asOfText,
                in: CGRect(x: padX, y: 6, width: w - padX * 2, height: 18),
                font: KeelTypography.font(.callout),
                color: theme.muted,
                alignment: isRTL ? .left : .right
            )
        }

        var cursorY: CGFloat = 28
        if let warningLineText {
            KeelTypography.drawSingleLine(
                warningLineText,
                in: CGRect(x: padX, y: cursorY, width: w - padX * 2, height: 16),
                font: KeelTypography.font(.subheadline),
                color: theme.warning,
                alignment: isRTL ? .right : .left
            )
            cursorY += 17
        }

        if let emptyBookText {
            KeelTypography.drawSingleLine(
                emptyBookText,
                in: CGRect(x: padX, y: cursorY + 12, width: w - padX * 2, height: 20),
                font: KeelTypography.font(.body),
                color: theme.muted,
                alignment: isRTL ? .right : .left
            )
            return
        }

        // 2. Column headers (`Venue | Size | Bid` | `Ask | Size | Venue`)
        let halfW = floor(w * 0.5)
        let leftRect = isRTL ? CGRect(x: halfW, y: cursorY, width: w - halfW, height: 20) : CGRect(x: 0, y: cursorY, width: halfW, height: 20)
        let rightRect = isRTL ? CGRect(x: 0, y: cursorY, width: halfW, height: 20) : CGRect(x: halfW, y: cursorY, width: w - halfW, height: 20)

        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        drawBidColumns(
            in: leftRect,
            venue: venueHeadText,
            size: sizeHeadText,
            price: bidHeadText,
            venueFont: headFont,
            numFont: headFont,
            venueColor: theme.muted,
            sizeColor: theme.muted,
            priceColor: theme.muted
        )
        drawAskColumns(
            in: rightRect,
            price: askHeadText,
            size: sizeHeadText,
            venue: venueHeadText,
            venueFont: headFont,
            numFont: headFont,
            priceColor: theme.muted,
            sizeColor: theme.muted,
            venueColor: theme.muted
        )

        cursorY += 20
        let headSep = NSBezierPath()
        headSep.lineWidth = 1.0
        headSep.move(to: CGPoint(x: 0, y: cursorY + 0.5))
        headSep.line(to: CGPoint(x: w, y: cursorY + 0.5))
        theme.separator.setStroke()
        headSep.stroke()
        cursorY += 1

        // 3. Mirrored Bid & Ask rows (`21 pt` each)
        let rowCount = shownRowCount
        let rowH = Self.rowHeight
        let numFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)
        let venueFont = KeelTypography.systemFont(ofSize: 11.5, weight: .regular, tabularDigits: false)

        for idx in 0..<rowCount {
            let ry = cursorY + CGFloat(idx) * rowH
            let bidBox = CGRect(x: leftRect.minX, y: ry, width: leftRect.width, height: rowH)
            let askBox = CGRect(x: rightRect.minX, y: ry, width: rightRect.width, height: rowH)

            if idx < bids.count {
                let b = bids[idx]
                if hoveredCell?.isAsk == false && hoveredCell?.index == idx {
                    theme.hoverOverlay.setFill()
                    bidBox.fill()
                }
                let barW = max(3, (bidBox.width - 4) * b.cumulativeFraction)
                let barRect = CGRect(x: bidBox.maxX - barW, y: ry + 2.5, width: barW, height: rowH - 5)
                KeelDrawing.fillRoundedRect(barRect, radius: 3, color: theme.riseFill.withAlphaComponent(0.15))

                drawBidColumns(
                    in: bidBox,
                    venue: b.venueText,
                    size: b.sizeText,
                    price: b.priceText,
                    venueFont: venueFont,
                    numFont: numFont,
                    venueColor: theme.muted,
                    sizeColor: theme.text,
                    priceColor: theme.rise
                )
            }

            if idx < asks.count {
                let a = asks[idx]
                if hoveredCell?.isAsk == true && hoveredCell?.index == idx {
                    theme.hoverOverlay.setFill()
                    askBox.fill()
                }
                let barW = max(3, (askBox.width - 4) * a.cumulativeFraction)
                let barRect = CGRect(x: askBox.minX, y: ry + 2.5, width: barW, height: rowH - 5)
                KeelDrawing.fillRoundedRect(barRect, radius: 3, color: theme.fallFill.withAlphaComponent(0.15))

                drawAskColumns(
                    in: askBox,
                    price: a.priceText,
                    size: a.sizeText,
                    venue: a.venueText,
                    venueFont: venueFont,
                    numFont: numFont,
                    priceColor: theme.fall,
                    sizeColor: theme.text,
                    venueColor: theme.muted
                )
            }
        }

        // Center divider between Bids and Asks
        let ladderBottomY = cursorY + CGFloat(rowCount) * rowH
        let midSep = NSBezierPath()
        midSep.lineWidth = 1.0
        midSep.move(to: CGPoint(x: halfW, y: cursorY - 21))
        midSep.line(to: CGPoint(x: halfW, y: ladderBottomY))
        theme.separator.setStroke()
        midSep.stroke()
        cursorY = ladderBottomY

        // 4. Spread bar (`22 pt` sunk strip)
        if !spreadText.isEmpty {
            let spreadRect = CGRect(x: 0, y: cursorY, width: w, height: 22)
            theme.sunk.setFill()
            spreadRect.fill()
            KeelTypography.drawSingleLine(
                spreadText,
                in: spreadRect.insetBy(dx: padX, dy: 0),
                font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true),
                color: theme.text,
                alignment: .center
            )
            cursorY += 24
        }

        // 5. Three provenance & budget lines (`At bid / At ask / Last`, `SMART book from …`, `Depth lines 2 of 3`)
        let footFont = KeelTypography.systemFont(ofSize: 11.5, weight: .regular, tabularDigits: true)
        let align: NSTextAlignment = isRTL ? .right : .left
        var footY = max(cursorY + 2, h - CGFloat(footerLines.count) * 16 - 5)
        for line in footerLines {
            KeelTypography.drawSingleLine(
                line,
                in: CGRect(x: padX, y: footY, width: w - padX * 2, height: 15),
                font: footFont,
                color: theme.muted,
                alignment: align
            )
            footY += 16
        }
    }

    private func drawBidColumns(
        in rect: CGRect,
        venue: String,
        size: String,
        price: String,
        venueFont: NSFont,
        numFont: NSFont,
        venueColor: NSColor,
        sizeColor: NSColor,
        priceColor: NSColor
    ) {
        let venueW: CGFloat = 58
        let inner = rect.insetBy(dx: 10, dy: 0)
        let remW = max(0, inner.width - venueW - 12)
        let sizeW = floor(remW * 0.48)
        let priceW = max(0, remW - sizeW)

        KeelTypography.drawSingleLine(
            venue,
            in: CGRect(x: inner.minX, y: inner.minY, width: venueW, height: inner.height),
            font: venueFont,
            color: venueColor,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            size,
            in: CGRect(x: inner.minX + venueW + 6, y: inner.minY, width: sizeW, height: inner.height),
            font: numFont,
            color: sizeColor,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            price,
            in: CGRect(x: inner.maxX - priceW, y: inner.minY, width: priceW, height: inner.height),
            font: numFont,
            color: priceColor,
            alignment: .right
        )
    }

    private func drawAskColumns(
        in rect: CGRect,
        price: String,
        size: String,
        venue: String,
        venueFont: NSFont,
        numFont: NSFont,
        priceColor: NSColor,
        sizeColor: NSColor,
        venueColor: NSColor
    ) {
        let venueW: CGFloat = 58
        let inner = rect.insetBy(dx: 10, dy: 0)
        let remW = max(0, inner.width - venueW - 12)
        let priceW = floor(remW * 0.52)
        let sizeW = max(0, remW - priceW)

        KeelTypography.drawSingleLine(
            price,
            in: CGRect(x: inner.minX, y: inner.minY, width: priceW, height: inner.height),
            font: numFont,
            color: priceColor,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            size,
            in: CGRect(x: inner.minX + priceW + 6, y: inner.minY, width: sizeW, height: inner.height),
            font: numFont,
            color: sizeColor,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            venue,
            in: CGRect(x: inner.maxX - venueW, y: inner.minY, width: venueW, height: inner.height),
            font: venueFont,
            color: venueColor,
            alignment: .left
        )
    }
}

// MARK: - Single-Leg Option Quote Table (`Q-Peek.src.html` `.tw-oq`, `ticket-option-dark.png`)

@MainActor
private final class OptionQuoteListView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    private var contractTitle: String = ""
    private var rows: [OrderLeftChartAndBookView.OptionQuoteRow] = []
    private var footnoteText: String = ""

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(contractTitle: String, rows: [OrderLeftChartAndBookView.OptionQuoteRow], note: String) {
        self.contractTitle = contractTitle
        self.rows = rows
        self.footnoteText = note
        setAccessibilityLabel(contractTitle)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0, bounds.height > 0 else { return }
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let padX: CGFloat = 16
        let innerW = max(0, w - padX * 2)

        KeelTypography.drawSingleLine(
            contractTitle,
            in: CGRect(x: padX, y: 7, width: innerW, height: 18),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: true),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )

        var y: CGFloat = 27
        let rowH = rows.isEmpty ? 20 : min(20, (bounds.height - y - 22) / CGFloat(rows.count))
        let labelFont = KeelTypography.font(.callout, emphasized: false, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)

        for row in rows {
            let r = CGRect(x: padX, y: y, width: innerW, height: rowH)
            KeelTypography.drawSingleLine(
                row.title,
                in: r,
                font: labelFont,
                color: theme.muted,
                alignment: isRTL ? .right : .left
            )
            KeelTypography.drawSingleLine(
                row.value,
                in: r,
                font: valFont,
                color: theme.text,
                alignment: isRTL ? .left : .right
            )

            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: padX, y: r.maxY))
            sep.line(to: CGPoint(x: padX + innerW, y: r.maxY))
            theme.separator.setStroke()
            sep.stroke()

            y += rowH
        }

        if !footnoteText.isEmpty {
            KeelTypography.drawSingleLine(
                footnoteText,
                in: CGRect(x: padX, y: y + 5, width: innerW, height: 15),
                font: KeelTypography.font(.subheadline, emphasized: false, tabularDigits: true),
                color: theme.muted,
                alignment: isRTL ? .right : .left
            )
        }
    }
}
