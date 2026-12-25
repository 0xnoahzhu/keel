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
    /// The x on the line of a changed order was clicked.
    public var onDropChange: (() -> Void)?
    /// Fired when a Bid or Ask row in the SMART Order Book is clicked (`(price, isAsk)`).
    public var onPickBookPrice: ((Double, Bool) -> Void)?

    private let chartHeaderView: OrderChartHeaderReadoutView
    private let intervalButton: KeelButton
    private let orderBookView: OrderBookTwoColumnView
    private let optionQuoteView: OptionQuoteListView

    private var currentBars: [Bar] = []
    private var closeBeforeFirstBar: Double?
    /// The newest candles are on their way.
    private var lacksEnd = false
    /// The last candle is the newest there can be.
    private var endsNow = true
    private var currentDecimals: Int = 2
    private var currentInterval: BarInterval = .minute5
    private(set) var hoveredBarIndex: Int?
    private(set) var pinnedBarIndex: Int?
    public struct OptionQuoteRow: Sendable, Hashable {
        public let title: String
        public let value: String
        public let help: String

        public init(title: String, value: String, help: String = "") {
            self.title = title
            self.value = value
            self.help = help
        }
    }

    /// The working order that the window changes: its line stands as an order's, not as a draft's.
    public struct ChangedOrder: Sendable, Hashable {
        public let side: OrderSide
        /// Something differs from the order as it works.
        public let isChanged: Bool
        /// One of its prices does.
        public let movesPrice: Bool

        public init(side: OrderSide, isChanged: Bool, movesPrice: Bool) {
            self.side = side
            self.isChanged = isChanged
            self.movesPrice = movesPrice
        }
    }

    private var lastChangedOrder: ChangedOrder?

    private var lastStoreRef: KeelStore?
    private var lastContract: Contract?
    /// The stock whose candles stand there, also for an option.
    private var shownContract: Contract?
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

        addSubview(chartHeaderView)
        addSubview(intervalButton)
        addSubview(chartCanvasView)
        addSubview(orderBookView)
        addSubview(optionQuoteView)

        intervalButton.onAction = { [weak self] in
            self?.cycleChartInterval()
        }

        chartCanvasView.keepsUserViewport = true
        chartCanvasView.onViewportChange = { [weak self] viewport in
            guard let self, viewport.needsOlder, let store = self.lastStoreRef, let contract = self.shownContract else { return }
            store.showOlderOrderChartBars(of: contract)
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

        chartCanvasView.onLinePendingDrop = { [weak self] _ in self?.onDropChange?() }

        orderBookView.onPickLevel = { [weak self] price, isAsk in
            guard let self, self.lastAllowsBookClick else { return }
            self.onPickBookPrice?(price, isAsk)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// In the small chart only the two working orders nearest to the draft are written out. The others have their price alone, so that
    /// their tags leave the candles free; the help tag of each says the whole order (`REH-O11`).
    static func shorteningOrders(_ lines: [ChartTaggedLine], near price: Double, price written: (Double) -> String) -> [ChartTaggedLine] {
        let orders = lines.filter { $0.id.hasPrefix("order.") }.sorted { abs($0.price - price) < abs($1.price - price) }
        let short = Set(orders.dropFirst(2).map(\.id))
        return lines.map { line in
            guard short.contains(line.id) else { return line }
            var line = line
            line.tooltip = [line.label, line.tooltip].compactMap(\.self).joined(separator: "\n")
            line.label = written(line.price)
            return line
        }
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
        changedOrder: ChangedOrder? = nil,
        allowsInteraction: Bool = true
    ) {
        // Every window begins with the latest candle: one that was pinned belongs to the window in which it was clicked (A111).
        if let lastContract, lastContract.id != contract.id { pinnedBarIndex = nil }
        self.lastStoreRef = store
        self.lastContract = contract
        self.lastTicketChart = ticketChart
        self.lastFallbackCornerNote = fallbackCornerNote
        self.lastOptionRows = optionQuote?.rows.map { OptionQuoteRow(title: $0.title, value: $0.value, help: $0.detail) } ?? standaloneOptionRows
        self.lastOptionNote = optionQuote?.note ?? standaloneOptionNote ?? ""
        self.lastOptionTitle = optionDisplayTitle ?? contract.displayLabel
        self.lastExcludedOrderId = excludedOrderId
        self.lastChangedOrder = changedOrder
        self.lastAllowsBookClick = allowsInteraction

        let localizer = store.localizer
        let underlyingSymbol = contract.symbol
        let spec = ChartIntervalCatalog.spec(for: selectedIntervalId)
        self.currentInterval = spec.barInterval
        intervalButton.title = spec.localizedShortLabel(using: store.localizer)
        intervalButton.customToolTip = localizer.format(
            "ticket.tip.interval",
            ChartIntervalCatalog.spec(for: ChartIntervalCatalog.nextTileIntervalId(after: selectedIntervalId)).localizedLongLabel(using: localizer)
        )

        let stockContract = store.market.facts(underlyingSymbol).value?.contract
            ?? store.equityOrIndexContract(forSymbol: underlyingSymbol)
            ?? contract
        shownContract = stockContract
        let stockQuote = store.quote(for: stockContract)
        let dp = store.chartDecimals(forSymbol: underlyingSymbol)
        self.currentDecimals = dp


        // 1. The bars that IB has sent so far; the frame stands and says so while there are none.
        let isReplaying = store.replayEngine.isReplaying
        let moment = store.replayEngine.moment
        let series = store.orderChartBars(of: stockContract)
        var bars = series.value ?? []
        var seriesNote: String?
        switch series {
        case .ready: seriesNote = store.orderChartEndNote(of: stockContract)
        case .waiting: seriesNote = store.orderChartEndNote(of: stockContract) ?? store.waitingForCandlesText
        case .refused(let error): seriesNote = store.refusalText(for: error)
        }

        // The price of now goes only into the candle whose time holds it (`A91`).
        lacksEnd = series.isReady && seriesNote != nil
        endsNow = !lacksEnd
        if !isReplaying, !lacksEnd, !bars.isEmpty {
            let moved = store.followingPrice(
                bars, quote: stockQuote, interval: spec.barInterval, extendedHours: spec.barInterval.isIntraday, of: stockContract
            )
            (bars, lacksEnd, endsNow) = moved
            if lacksEnd { seriesNote = store.historyEndNote(lastBar: bars.last, of: stockContract) }
        }
        // The last candles, as many as fit at the width that Trade gives them; whoever moves the chart comes to the ones before them.
        shownBarCount = store.orderChartBarCount(plotWidth: chartPlotWidth)
        let averages = (store.settings.showMovingAverages ? [20, 50] : []).map { period in
            ChartAverageSpec(id: "ma-\(period)", period: period, customValues: KeptIndicators.ma(bars, period: period))
        }
        // A pinned candle stays the same one while older ones join on its left, and so does the one under the pointer.
        if currentBars.first?.timestamp != bars.first?.timestamp {
            func same(_ index: Int?) -> Int? {
                guard let index, currentBars.indices.contains(index) else { return nil }
                let moment = currentBars[index].timestamp
                return bars.firstIndex { $0.timestamp == moment }
            }
            pinnedBarIndex = same(pinnedBarIndex)
            hoveredBarIndex = same(hoveredBarIndex)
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
            let avgLabel = "\(localizer.format("ticket.ui.chartAvg", KeelFormat.price(pos.averagePrice, upTo: dp))) \u{00B7} \(KeelFormat.quantity(pos.quantity))"
            taggedLines.append(
                ChartTaggedLine(
                    id: "avg",
                    price: pos.averagePrice,
                    label: avgLabel,
                    tone: .averageCost,
                    isDraggable: false,
                    tooltip: localizer.string("trade.avgCostTip")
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
            let phrases = TradingPhrases(localizer: localizer, now: store.clock.now)
            let label = phrases.chartLabel(of: order, price: KeelFormat.price(orderPrice, upTo: dp), quantity: rem) + phrases.hoursSuffix(of: order)
            taggedLines.append(
                ChartTaggedLine(
                    id: "order.\(order.id)",
                    price: orderPrice,
                    label: label,
                    tone: order.side == .buy ? .buyOrder : .sellOrder,
                    isDraggable: false,
                    tooltip: localizer.string("tradeDetail.tip.workingOrder")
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
            let alertLabel = localizer.format("ticket.ui.chartAlert", KeelFormat.price(level, upTo: dp))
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
            case .bracketTarget:
                tone = .draftTarget
            case .marker:
                tone = .draftPegged
            case .entry, .trigger, .limit, .trailing, .priceCap:
                tone = line.side == .sell ? .draftSell : .draftBuy
            }
            // The scale stays that of the candles for an order whose price was not touched: its line may stand outside.
            let isInScale = changedOrder?.movesPrice != false
            taggedLines.append(
                ChartTaggedLine(
                    id: "draft.\(line.id.rawValue)",
                    price: line.price,
                    label: line.label,
                    tone: changedOrder.map { $0.side == .buy ? .buyOrder : .sellOrder } ?? tone,
                    isDraggable: allowsInteraction && line.isDraggable,
                    isSelected: changedOrder != nil && line.id == ticketChart?.lines.first?.id,
                    showsPendingDropButton: allowsInteraction && changedOrder?.isChanged == true && line.id == ticketChart?.lines.first?.id,
                    includeInAutoScale: isInScale ? nil : false,
                    tooltip: line.help
                )
            )
            if isInScale { includePrices.append(line.price) }
        }
        let spokenLines = taggedLines.map(\.label)
        taggedLines = Self.shorteningOrders(
            taggedLines, near: ticketChart?.lines.first?.price ?? lastPrice, price: { KeelFormat.price($0, upTo: dp) }
        )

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
        let priceStep = store.priceStep(of: stockContract, at: max(0.01, lastPrice))

        var model = ChartCanvasModel(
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
            visibleRange: bars.isEmpty ? nil : max(0, bars.count - shownBarCount)...(bars.count - 1),
            includePrices: includePrices,
            cornerNote: seriesNote ?? ticketChart?.cornerNote ?? fallbackCornerNote,
            accessibilitySummary: ([underlyingSymbol] + spokenLines).filter { !$0.isEmpty }.spokenList()
        )
        model.today = store.chartToday(schedule)
        model.extendedHours = spec.barInterval.isIntraday
        model.fitPricesTitle = localizer.string("chart.fitPrices")
        model.fitPricesTooltip = localizer.string("chart.tip.fitPrices")
        chartCanvasView.model = model.withDates(inLocale: localizer.language.localeIdentifier)

        // 3. Configure chart header & OHLC readout
        let shownPrice = stockQuote?.closeWithoutTrade ?? lastPrice
        let lastStr = shownPrice > 0 ? KeelFormat.price(shownPrice, upTo: dp) : KeelFormat.emDash
        let pctStr = localizer.closeInPlaceOfChange(stockQuote) ?? stockQuote?.changePercent.map { KeelFormat.percent($0, decimals: 2, signed: true) } ?? ""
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
            orderBookView.configure(
                book: book,
                sourceNote: book.note.map(store.bookNote),
                missingBookText: reading.error.map { store.refusalText(for: $0) } ?? (reading.isWaiting ? store.bookWaitingText(of: stockContract) : nil),
                venuesLine: store.venuesLine(of: stockContract),
                decimals: dp,
                isDelayed: stockQuote?.feedKind.isDelayed == true,
                isFrozen: isFrozen,
                frozenSinceText: (!store.connectionState.isConnected && !isReplaying)
                    ? store.currentLostConnectionAt().map { localizer.frozenSince($0, now: store.clock.now) }
                    : isReplaying ? nil : stockQuote?.standstill.map { localizer.standingMark($0, now: store.clock.now) },
                isReplaying: isReplaying,
                replayBookNote: isReplaying ? store.replayedBookNote : nil,
                replayAsOfText: isReplaying
                    ? localizer.format(
                        "phrase.asOf",
                        localizer.format(
                            "portfolio.dayAndTimeET", store.explained(moment.calendarDate.label), KeelFormat.timeOfDay(minute: moment.calendarMinuteET)
                        )
                    )
                    : nil,
                depthUsed: store.dataBudget.depthLinesUsed,
                depthMax: store.dataBudget.depthLinesLimit,
                canClickRows: allowsInteraction && store.currentTradeGate(forSymbol: underlyingSymbol).isAllowed,
                localizer: localizer
            )
        }

        let nextLayoutKey = LeftLayoutKey(
            isOption: isShowingOptionQuote,
            intervalTitle: intervalButton.title,
            clusterWidth: chartHeaderView.symbolClusterWidth,
            size: bounds.size
        )
        let optionChanged = lastLayoutKey?.isOption != nextLayoutKey.isOption
        if lastLayoutKey != nextLayoutKey {
            needsLayout = true
        }
        if optionChanged {
            needsDisplay = true
        }
    }

    private struct LeftLayoutKey: Equatable {
        let isOption: Bool
        let intervalTitle: String
        let clusterWidth: CGFloat
        let size: CGSize
    }
    private var lastLayoutKey: LeftLayoutKey?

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
                changedOrder: lastChangedOrder,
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
                figures: [],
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
            badge = !endsNow || chartCanvasView.model.isFrozen ? nil : localizer.string("trade.latest")
        }

        let bar = currentBars[idx]
        let ro = ChartGeometry.readout(
            bars: currentBars,
            at: idx,
            closeBefore: closeBeforeFirstBar,
            decimals: currentDecimals,
            extendedHours: currentInterval.isIntraday,
            schedule: chartCanvasView.model.schedule
        )
        let wall = EasternWallTime(date: bar.timestamp)
        let timeStr = currentInterval.isIntraday
            ? ChartGeometry.spanLabel(
                of: currentBars, at: idx, interval: currentInterval,
                extendedHours: currentInterval.isIntraday, schedule: chartCanvasView.model.schedule
            )
            : wall.calendarDate.shortLabel
        let chgStr = (ro.open == KeelFormat.emDash) ? "" : ro.changeSummary
        let tone: TradingTone = ro.direction > 0 ? .up : (ro.direction < 0 ? .down : .neutral)

        chartHeaderView.configureReadout(
            timeText: timeStr,
            figures: [
                ("ticket.ui.chartOpen", ro.open), ("ticket.ui.chartHigh", ro.high),
                ("ticket.ui.chartLow", ro.low), ("ticket.ui.chartClose", ro.close)
            ].map { (localizer.format($0.0, "").trimmingCharacters(in: .whitespaces), $0.1) },
            changeText: chgStr,
            changeTone: tone,
            badgeText: badge
        )
    }

    // MARK: - Layout & Dividers

    /// The order window closed: the next one begins with the latest candle, for the same stock too (A111).
    func forgetPinnedCandle() {
        pinnedBarIndex = nil
        // Nobody says that the pointer left a window that closed under it.
        chartCanvasView.simulateHoverExit()
        chartCanvasView.resetViewport()
    }

    override public func layout() {
        super.layout()
        let w = bounds.width
        let chartBlockH = chartBlockHeight

        let headerFrame = CGRect(x: 8, y: 6, width: max(0, w - 16), height: 46)
        if chartHeaderView.frame != headerFrame { chartHeaderView.frame = headerFrame }
        let btnSize = intervalButton.intrinsicContentSize
        let btnX = min(max(8, w - btnSize.width - 8), 16 + chartHeaderView.symbolClusterWidth + 6)
        let btnFrame = CGRect(x: btnX, y: 19 - btnSize.height / 2, width: btnSize.width, height: btnSize.height)
        if intervalButton.frame != btnFrame { intervalButton.frame = btnFrame }

        let canvasY: CGFloat = 52
        let canvasH = max(0, chartBlockH - canvasY)
        let canvasFrame = CGRect(x: 8, y: canvasY, width: max(0, w - 16), height: canvasH)
        if chartCanvasView.frame != canvasFrame { chartCanvasView.frame = canvasFrame }

        let lowerRect = CGRect(
            x: 0,
            y: chartBlockH,
            width: w,
            height: max(0, bounds.height - chartBlockH)
        )
        if orderBookView.frame != lowerRect { orderBookView.frame = lowerRect }
        if optionQuoteView.frame != lowerRect { optionQuoteView.frame = lowerRect }
        lastLayoutKey = LeftLayoutKey(
            isOption: isShowingOptionQuote,
            intervalTitle: intervalButton.title,
            clusterWidth: chartHeaderView.symbolClusterWidth,
            size: bounds.size
        )
        if let store = lastStoreRef, store.orderChartBarCount(plotWidth: chartPlotWidth) != shownBarCount { showAgain() }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        // Horizontal hairline separating chart (`292 pt`) from Order Book / Option Quote (`220 pt`)
        let midY = chartBlockHeight
        // The chart and an option's figures lie on the panel, the book on the page.
        if !isShowingOptionQuote {
            theme.background.setFill()
            CGRect(x: 0, y: midY, width: w, height: max(0, h - midY)).fill()
        }
        theme.separator.setFill()
        CGRect(x: 0, y: midY, width: w, height: 0.5).fill()

        // Vertical hairline on the trailing edge separating left column (`440 pt`) from Form / Review (`600 pt`)
        CGRect(x: w - 0.5, y: 0, width: 0.5, height: h).fill()
    }
}

// MARK: - Compact Chart Header & OHLC Readout View

@MainActor
private final class OrderChartHeaderReadoutView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    private(set) var symbolClusterWidth: CGFloat = 150

    private var symbolText: String = ""
    private var lastText: String = ""
    private var percentText: String = ""
    private var percentTone: TradingTone = .neutral

    private var timeText: String = ""
    /// The letter and the price of the open, the high, the low and the close.
    private var figures: [(letter: String, price: String)] = []
    private var changeText: String = ""
    private var changeTone: TradingTone = .neutral
    private var badgeText: String?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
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

        let symFont = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let pctFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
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
        figures: [(letter: String, price: String)],
        changeText: String,
        changeTone: TradingTone,
        badgeText: String?
    ) {
        self.timeText = timeText
        self.figures = figures
        self.changeText = changeText
        self.changeTone = changeTone
        self.badgeText = badgeText
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let symFont = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let pctFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

        let pctColor: NSColor
        switch percentTone {
        case .up: pctColor = theme.rise
        case .down: pctColor = theme.fall
        case .neutral: pctColor = theme.muted
        }

        // Row 1: `NVDA  184.35  +3.34%`
        var cursorX: CGFloat = 8
        func placeTop(_ text: String, font: NSFont, color: NSColor, gap: CGFloat = 6) {
            guard !text.isEmpty else { return }
            let tw = KeelTypography.measureSingleLine(text, font: font).width
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: cursorX, y: 0, width: tw + 2, height: 26),
                font: font,
                color: color,
                alignment: .left
            )
            cursorX = cursorX + tw + gap
        }
        placeTop(symbolText, font: symFont, color: theme.text)
        placeTop(lastText, font: pxFont, color: theme.text)
        placeTop(percentText, font: pctFont, color: pctColor)

        // Row 2: `1:50 PM  O 184.94  H 185.06  L 184.30  C 184.35  −0.59 (−0.32%)  [Latest]`
        let roFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        var roX: CGFloat = 10
        func placeRO(_ text: String, color: NSColor, gap: CGFloat = 7) {
            guard !text.isEmpty else { return }
            let tw = KeelTypography.measureSingleLine(text, font: roFont).width
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: roX, y: 26, width: tw + 2, height: 20),
                font: roFont,
                color: color,
                alignment: .left
            )
            roX = roX + tw + gap
        }

        placeRO(timeText, color: theme.muted)
        for (letter, price) in figures {
            placeRO(letter, color: theme.muted, gap: 2)
            placeRO(price, color: theme.text)
        }

        let chgColor: NSColor
        switch changeTone {
        case .up: chgColor = theme.rise
        case .down: chgColor = theme.fall
        case .neutral: chgColor = theme.muted
        }
        // In a narrow column the tag keeps its place and the change is shortened, or left out, instead of lying under it.
        let badgeFont = KeelTypography.systemFont(ofSize: 10, weight: .semibold)
        let badgeWidth = badgeText.map { KeelTypography.measureSingleLine($0, font: badgeFont).width + 10 } ?? 0
        let room = w - roX - badgeWidth - 7
        let short = changeText.components(separatedBy: " (").first ?? changeText
        if let fitting = [changeText, short].first(where: { KeelTypography.measureSingleLine($0, font: roFont).width <= room }) {
            placeRO(fitting, color: chgColor)
        }

        if let badgeText, !badgeText.isEmpty {
            let x = min(max(2, w - badgeWidth - 2), roX)
            let tag = CGRect(x: x, y: 28, width: badgeWidth, height: 16)
            KeelDrawing.fillRoundedRect(tag, radius: 4, color: theme.controlFill)
            KeelTypography.drawSingleLine(badgeText, in: tag, font: badgeFont, color: theme.text, alignment: .center)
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
    private var footerHelp: [String] = []
    private var canClickRows: Bool = true
    private var hoveredCell: (isAsk: Bool, index: Int)?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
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
        venuesLine: String?,
        decimals dp: Int,
        isDelayed: Bool,
        isFrozen: Bool,
        frozenSinceText: String?,
        isReplaying: Bool,
        replayBookNote: String? = nil,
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
            self.warningLineText = replayBookNote ?? localizer.string("detail.bookNotRecordedReplay")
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
            let pxStr = KeelFormat.price(level.price, upTo: dp)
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
            let pxStr = KeelFormat.price(level.price, upTo: dp)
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
                KeelFormat.price(sp, upTo: dp),
                "\(KeelFormat.decimal(spPct, decimals: 3))%"
            )
        } else {
            self.spreadText = ""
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
            line2 = localizer.format("ticket.ui.smartBookFrom", localizer.list(allVenues))
        } else {
            line2 = localizer.string("ticket.ui.topOfBookOnlyNote")
        }

        let line3 = localizer.format("ticket.ui.depthLines", depthUsed, depthMax)
        // Without IBKR's own word for the venues there is no line (`A92`).
        self.footerLines = (venuesLine.map { [$0] } ?? []) + [line2, line3]
        self.footerHelp = (venuesLine == nil ? [] : [localizer.string("tradeDetail.tip.venues")]) + [
            localizer.string(book.isFullDepthSubscribed ? "tradeDetail.tip.depthSmart" : "tradeDetail.tip.depthSubscription"),
            localizer.format("tradeDetail.tip.depthLimit", String(depthMax))
        ]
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
        30 + (warningLineText == nil ? 0 : 17) + 22
    }

    private static let rowHeight: CGFloat = 22
    private static let spreadHeight: CGFloat = 24
    private static let lineHeight: CGFloat = 18
    private static var footerFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true) }

    /// A line that is longer than the book is wide has a second row, as in Trade: IBKR can name many exchanges.
    private var footerHeights: [CGFloat] {
        footerLines.map { KeelTypography.measureSingleLine($0, font: Self.footerFont).width > bounds.width - 20 ? 34 : Self.lineHeight }
    }

    /// The rows that fit above the spread and the lines below it.
    private var shownRowCount: Int {
        let below = (spreadText.isEmpty ? 0 : Self.spreadHeight) + 2 + footerHeights.reduce(0, +)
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
        let isAsk = isRightHalf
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

    /// What the line below the ladder at this place says.
    private func help(at point: CGPoint) -> String? {
        guard emptyBookText == nil, !footerLines.isEmpty else { return nil }
        let ladder = ladderTopY + CGFloat(shownRowCount) * Self.rowHeight + (spreadText.isEmpty ? 0 : Self.spreadHeight)
        var y = footerTop(below: ladder)
        for (height, help) in zip(footerHeights, footerHelp) {
            if (y..<y + height).contains(point.y) { return help }
            y += height
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let help = help(at: pt) {
            if hoveredCell != nil { needsDisplay = true }
            hoveredCell = nil
            set(\.toolTip, help)
            return
        }
        let hit = canClickRows ? hitTestLadder(at: pt) : nil
        if hit == nil { set(\.toolTip, nil) }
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

        let padX: CGFloat = 10

        // 1. Header row (`Order book` + optional `Delayed` tag + `asOf`)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .bold)
        KeelTypography.drawSingleLine(
            titleText,
            in: CGRect(x: padX, y: 5, width: w - padX * 2, height: 20),
            font: titleFont,
            color: theme.text,
            alignment: .left
        )

        if let delayedBadgeText {
            let titleW = KeelTypography.measureSingleLine(titleText, font: titleFont).width
            let tagModel = KeelTagModel(text: delayedBadgeText, tone: .warning, isCompact: true)
            let tagSize = KeelTagView.measuredSize(for: tagModel)
            let tx = padX + titleW + 8
            KeelTagView.draw(model: tagModel, in: CGRect(x: tx, y: 7, width: tagSize.width, height: tagSize.height), theme: theme)
        }

        if !asOfText.isEmpty {
            KeelTypography.drawSingleLine(
                asOfText,
                in: CGRect(x: padX, y: 6, width: w - padX * 2, height: 18),
                font: KeelTypography.font(.callout),
                color: theme.muted,
                alignment: .right
            )
        }

        var cursorY: CGFloat = 30
        if let warningLineText {
            KeelTypography.drawSingleLine(
                warningLineText,
                in: CGRect(x: padX, y: cursorY, width: w - padX * 2, height: 16),
                font: KeelTypography.font(.subheadline),
                color: theme.warning,
                alignment: .left
            )
            cursorY += 17
        }

        if let emptyBookText {
            KeelTypography.drawSingleLine(
                emptyBookText,
                in: CGRect(x: padX, y: cursorY + 12, width: w - padX * 2, height: 20),
                font: KeelTypography.font(.body),
                color: theme.muted,
                alignment: .left
            )
            return
        }

        // 2. Column headers (`Venue | Size | Bid` | `Ask | Size | Venue`)
        let halfW = floor(w * 0.5)
        let leftRect = CGRect(x: 0, y: cursorY, width: halfW, height: 21)
        let rightRect = CGRect(x: halfW, y: cursorY, width: w - halfW, height: 21)

        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let venueHeadFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold)
        drawBidColumns(
            in: leftRect,
            venue: venueHeadText,
            size: sizeHeadText,
            price: bidHeadText,
            venueFont: venueHeadFont,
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
            venueFont: venueHeadFont,
            numFont: headFont,
            priceColor: theme.muted,
            sizeColor: theme.muted,
            venueColor: theme.muted
        )

        let columnsTop = cursorY
        cursorY += 21
        theme.separator.setFill()
        CGRect(x: 0, y: cursorY + 0.5, width: w, height: 0.5).fill()
        cursorY += 1

        // 3. Mirrored Bid & Ask rows (`22 pt` each)
        let rowCount = shownRowCount
        let rowH = Self.rowHeight
        let numFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let venueFont = Self.venueFont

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
                let barW = max(3, bidBox.width * b.cumulativeFraction)
                let barRect = CGRect(x: bidBox.maxX - barW, y: ry + 3, width: barW, height: rowH - 6)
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
                let barW = max(3, askBox.width * a.cumulativeFraction)
                let barRect = CGRect(x: askBox.minX, y: ry + 3, width: barW, height: rowH - 6)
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
        theme.line.setFill()
        CGRect(x: halfW - 0.5, y: columnsTop, width: 0.5, height: max(0, ladderBottomY - columnsTop)).fill()
        cursorY = ladderBottomY

        // 4. Spread bar (`24 pt` sunk strip)
        if !spreadText.isEmpty {
            let spreadRect = CGRect(x: 0, y: cursorY, width: w, height: Self.spreadHeight)
            theme.sunk.setFill()
            spreadRect.fill()
            KeelTypography.drawSingleLine(
                spreadText,
                in: spreadRect.insetBy(dx: padX, dy: 0),
                font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true),
                color: theme.text,
                alignment: .center
            )
            cursorY += Self.spreadHeight
        }

        // 5. Three provenance & budget lines (`At bid / At ask / Last`, `SMART book from …`, `Depth lines 2 of 3`)
        var footY = footerTop(below: cursorY)
        for (line, height) in zip(footerLines, footerHeights) {
            let place = CGRect(x: padX, y: footY, width: w - padX * 2, height: height)
            if height > Self.lineHeight {
                KeelTypography.drawWrapped(line, in: place, style: .callout, color: theme.muted, alignment: .left)
            } else {
                KeelTypography.drawSingleLine(line, in: place, font: Self.footerFont, color: theme.muted, alignment: .left)
            }
            footY += height
        }
    }

    private static var venueFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false) }

    /// The venue, whose name is never cut (`DRCTEDGE`); size and price share the rest of a half, 6 apart.
    private var venueWidth: CGFloat {
        let longest = (bids + asks).map(\.venueText).max { $0.count < $1.count } ?? ""
        return max(56, ceil(KeelTypography.measureSingleLine(longest, font: Self.venueFont).width) + 1)
    }

    private func footerTop(below ladder: CGFloat) -> CGFloat {
        ladder + 2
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
        let venueW = venueWidth
        let inner = rect.insetBy(dx: 10, dy: 0)
        let priceW = max(0, inner.width - venueW - 12) / 2
        let sizeW = priceW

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
        let venueW = venueWidth
        let inner = rect.insetBy(dx: 10, dy: 0)
        let priceW = max(0, inner.width - venueW - 12) / 2
        let sizeW = priceW

        KeelTypography.drawSingleLine(
            price,
            in: CGRect(x: inner.minX, y: inner.minY, width: priceW, height: inner.height),
            font: numFont,
            color: priceColor,
            alignment: .right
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
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private static let firstRow: CGFloat = 27
    /// 21, and less in a small window.
    private var rowPitch: CGFloat {
        rows.isEmpty ? 21 : max(12, min(21, (bounds.height - Self.firstRow - 20) / CGFloat(rows.count)))
    }

    override func layout() {
        super.layout()
        tellHelp()
    }

    private func tellHelp() {
        removeAllToolTips()
        for (index, row) in rows.enumerated() where !row.help.isEmpty {
            addToolTip(
                CGRect(x: 0, y: Self.firstRow + CGFloat(index) * rowPitch, width: bounds.width, height: rowPitch), owner: self, userData: nil
            )
        }
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        let row = Int((point.y - Self.firstRow) / rowPitch)
        return rows.indices.contains(row) ? rows[row].help : ""
    }

    func configure(contractTitle: String, rows: [OrderLeftChartAndBookView.OptionQuoteRow], note: String) {
        let hadHelp = self.rows.map(\.help)
        defer { if hadHelp != rows.map(\.help) { tellHelp() } }
        self.contractTitle = contractTitle
        self.rows = rows
        self.footnoteText = note
        setAccessibilityLabel(contractTitle)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0, bounds.height > 0 else { return }
        let padX: CGFloat = 16
        let innerW = max(0, w - padX * 2)

        KeelTypography.drawSingleLine(
            contractTitle,
            in: CGRect(x: padX, y: 7, width: innerW, height: 18),
            font: KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true),
            color: theme.text,
            alignment: .left
        )

        var y = Self.firstRow
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let pitch = rowPitch
        let rowH = pitch - 1

        for row in rows {
            let r = CGRect(x: padX, y: y, width: innerW, height: rowH)
            KeelTypography.drawSingleLine(
                row.title,
                in: r,
                font: labelFont,
                color: theme.muted,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                row.value,
                in: r,
                font: valFont,
                color: theme.text,
                alignment: .right
            )

            theme.separator.setFill()
            CGRect(x: padX, y: r.maxY - 0.5, width: innerW, height: 0.5).fill()

            y += pitch
        }

        if !footnoteText.isEmpty {
            KeelTypography.drawSingleLine(
                footnoteText,
                in: CGRect(x: padX, y: y + 3, width: innerW, height: 16),
                font: KeelTypography.font(.subheadline, emphasized: false, tabularDigits: true),
                color: theme.muted,
                alignment: .left
            )
        }
    }
}
