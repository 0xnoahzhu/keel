import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Left `440 × 512 pt` context column of the `1060 × 706` Order Window (`Q-Peek.src.html` `.tw-ctx`, `TICKET.md`, `PLAN.md` A06):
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
    private static let minChartBlockHeight: CGFloat = 170
    private static let lowerBlockMinHeight: CGFloat = 220

    private let scrollView = KeelScrollView()
    private let documentView = OrderLeftDocumentView()

    /// In a small window the chart gives way down to `minChartBlockHeight` so the book stays above the footer; if the
    /// lower section still needs more room than remains, the whole column scrolls instead of cutting off rows.
    private func resolvedBlockHeights(forWidth width: CGFloat) -> (chart: CGFloat, lower: CGFloat) {
        let lowerNeeded = isShowingOptionQuote
            ? optionQuoteView.preferredHeight(forWidth: width)
            : orderBookView.preferredHeight(forWidth: width)
        let targetLower = max(Self.lowerBlockMinHeight, lowerNeeded)
        let chartH = min(Self.chartBlockHeight, max(Self.minChartBlockHeight, bounds.height - targetLower))
        let lowerH = max(targetLower, bounds.height - chartH)
        return (chartH, lowerH)
    }

    public let chartCanvasView: ChartCanvasView
    public let intervalButton: KeelButton
    public private(set) var selectedIntervalId: String = "5m"
    public private(set) var selectedRangeId: ChartRangeId?
    public private(set) var isShowingOptionQuote: Bool = false
    /// Count of left-column layout passes (a live price tick must keep this at zero, `A186`).
    public private(set) var layoutPassCount = 0
    /// Count of Range/Interval menu builds (a live price tick must keep this at zero, `A186`).
    public internal(set) var menuBuildCount = 0

    public var theme: KeelTheme {
        didSet {
            documentView.theme = theme
            chartHeaderView.theme = theme
            chartCanvasView.theme = theme
            intervalButton.theme = theme
            orderBookView.theme = theme
            optionQuoteView.theme = theme
            needsDisplay = true
        }
    }

    /// Fired when the single Range/Interval button is clicked (`anchor` in this view's coordinates, `A186`).
    public var onOpenIntervalMenu: ((_ anchorInSelf: CGRect) -> Void)?
    /// Fired when a draggable draft line on `chartCanvasView` is dragged (`(lineId, price)`).
    public var onDragDraftLine: ((TicketChartLineId, Double) -> Void)?
    /// The x on the line of a changed order was clicked.
    public var onDropChange: (() -> Void)?
    /// Fired when a Bid or Ask row in the SMART Order Book is clicked (`(price, isAsk)`).
    public var onPickBookPrice: ((Double, Bool) -> Void)?

    private let chartHeaderView: OrderChartHeaderReadoutView
    private let orderBookView: OrderBookTwoColumnView
    private let optionQuoteView: OptionQuoteListView

    private var currentBars: [Bar] = []
    private var closeBeforeFirstBar: Double?
    /// The newest candles are on their way.
    private var lacksEnd = false
    /// The last candle is the newest there can be.
    private var endsNow = true
    /// There is no price of the stock now: the last candle is not the latest word on it (`A184`).
    private var lacksPrice = false
    /// The room that the axis keeps for the tag of a price, while there is none.
    private var missingTagRoom: CGFloat = 0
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

        documentView.theme = theme
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        addSubview(scrollView)

        documentView.addSubview(chartHeaderView)
        documentView.addSubview(intervalButton)
        documentView.addSubview(chartCanvasView)
        documentView.addSubview(orderBookView)
        documentView.addSubview(optionQuoteView)

        intervalButton.onAction = { [weak self] in
            guard let self else { return }
            let rect = self.convert(self.intervalButton.frame, from: self.documentView)
            self.onOpenIntervalMenu?(rect)
        }

        chartCanvasView.keepsUserViewport = false
        chartCanvasView.onViewportChange = { [weak self] viewport in
            guard let self, let store = self.lastStoreRef, let contract = self.shownContract else { return }
            store.viewOrderChart(
                viewport.part,
                of: self.currentBars,
                for: contract,
                isAtRest: viewport.isAtRest,
                needsOlder: viewport.needsOlder,
                clearsRange: viewport.changedTime
            )
        }
        chartCanvasView.onBackToNewest = { [weak self] in
            self?.lastStoreRef?.showNewestOrderChartBars()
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

    /// Drops the previous contract's chart and quote/book state when the sheet closes (`A188`).
    public func clear() {
        pinnedBarIndex = nil
        hoveredBarIndex = nil
        lastContract = nil
        shownContract = nil
        lastTicketChart = nil
        lastFallbackCornerNote = nil
        lastOptionRows = nil
        lastOptionNote = ""
        lastOptionTitle = ""
        lastExcludedOrderId = nil
        lastChangedOrder = nil
        currentBars = []
        closeBeforeFirstBar = nil
        documentView.isHidden = true
        needsDisplay = true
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
        documentView.isHidden = false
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
        selectedIntervalId = store.trading.orderChartIntervalId
        selectedRangeId = store.trading.orderChartRangeId
        let spec = ChartIntervalCatalog.spec(for: selectedIntervalId)
        self.currentInterval = spec.barInterval
        let buttonLabel = ChartIntervalCatalog.compactButtonLabel(
            intervalId: selectedIntervalId,
            rangeId: selectedRangeId,
            using: localizer
        )
        if intervalButton.title != buttonLabel {
            intervalButton.title = buttonLabel
        }
        let buttonTip = localizer.string("ticket.tip.rangeInterval")
        if intervalButton.customToolTip != buttonTip {
            intervalButton.customToolTip = buttonTip
        }

        let stockContract = store.market.facts(underlyingSymbol).value?.contract
            ?? store.equityOrIndexContract(forSymbol: underlyingSymbol)
            ?? contract
        shownContract = stockContract
        let stockQuote = store.quote(for: stockContract)
        let dp = store.chartDecimals(forSymbol: underlyingSymbol)
        self.currentDecimals = dp


        // 1. Bars, MA warm-up, and viewport from the single `ChartSeriesRequest` pipeline (`A186`).
        let isReplaying = store.replayEngine.isReplaying
        let moment = store.replayEngine.moment
        // The close of the last candle is no price of now: it serves the scale and the lines alone (`A184`).
        let price = stockQuote?.last.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let snapshot = store.orderChartSnapshot(of: stockContract, quote: price == nil ? nil : stockQuote, plotWidth: chartPlotWidth)
        let bars = snapshot.bars
        let seriesNote = snapshot.seriesNote
        lacksEnd = snapshot.lacksEnd
        endsNow = snapshot.endsNow
        shownBarCount = store.orderChartBarCount(plotWidth: chartPlotWidth)
        let averages = (store.settings.showMovingAverages ? [20, 50] : []).map { period in
            let full = KeptIndicators.ma(snapshot.barsBefore + bars, period: period)
            return ChartAverageSpec(id: "ma-\(period)", period: period, customValues: Array(full.suffix(bars.count)))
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
        self.closeBeforeFirstBar = snapshot.closeBefore
        if let pin = pinnedBarIndex, !bars.indices.contains(pin) {
            pinnedBarIndex = nil
        }

        // 2. Build horizontal price lines (`Avg`, working orders, active price alerts, and draft lines)
        let lastPrice = price ?? bars.last?.close ?? 0
        // While a past day is replayed, its last candle is its now.
        let priceOfNow = isReplaying && lastPrice > 0 ? lastPrice : price
        lacksPrice = priceOfNow == nil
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
                tone = .draftEntry
            }
            // The scale stays that of the candles for an order whose price was not touched: its line may stand outside.
            let isInScale = changedOrder?.movesPrice != false
            taggedLines.append(
                ChartTaggedLine(
                    id: "draft.\(line.id.rawValue)",
                    price: line.price,
                    label: line.label,
                    leadingWord: store.localizer.string(line.side == .sell ? "ticket.side.sell" : "ticket.side.buy"),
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
            lastPrice: priceOfNow,
            lastPriceIsUp: (stockQuote?.change ?? 0) >= 0,
            countdownText: isFrozen ? localizer.string("phrase.frozen") : nil,
            isFrozen: isFrozen,
            // Without a price of now the candles have no tag and no line for one, as those of a past day.
            isPastSeries: isReplaying || lacksPrice,
            showsVisibleExtremes: true,
            averages: averages,
            showsVolume: true,
            lines: taggedLines,
            shadedZones: shadedZones,
            pinnedBar: pinnedBarIndex.map { ChartPinnedBar(barIndex: $0) },
            visibleRange: snapshot.visibleRange,
            includePrices: includePrices,
            cornerNote: seriesNote ?? ticketChart?.cornerNote ?? fallbackCornerNote,
            accessibilitySummary: ([underlyingSymbol, buttonLabel] + spokenLines).filter { !$0.isEmpty }.spokenList()
        )
        model.lastPriceHasNoDirection = SemanticValueTone.forSignedNumber(stockQuote?.change, decimals: 4) == .neutral
        model.barsBefore = snapshot.barsBefore
        model.part = snapshot.part
        model.automaticCount = snapshot.automaticCount
        model.today = store.chartToday(schedule)
        model.extendedHours = spec.barInterval.isIntraday
        model.fitPricesTitle = localizer.string("chart.fitPrices")
        model.fitPricesTooltip = localizer.string("chart.tip.fitPrices")
        model.dropChangeTooltip = localizer.string("chart.tip.dropChange")
        missingTagRoom = lacksPrice ? Self.roomOfTag(in: model) : 0
        chartCanvasView.model = model.withDates(inLocale: localizer.language.localeIdentifier, clock: localizer.clock)

        // 3. Configure chart header & OHLC readout
        // The close of the day before stands there with its name, as in the head of the window (`A116`).
        let close = stockQuote?.closeWithoutTrade.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let shownPrice = close ?? priceOfNow
        let lastStr = shownPrice.map { KeelFormat.price($0, upTo: dp) } ?? KeelFormat.emDash
        let pctStr = shownPrice == nil ? "" : localizer.closeInPlaceOfChange(stockQuote)
            ?? stockQuote?.changePercent.map { KeelFormat.percent($0, decimals: 2, signed: true) } ?? ""
        let pctTone: TradingTone = ((stockQuote?.change ?? 0) > 0) ? .up : (((stockQuote?.change ?? 0) < 0) ? .down : .neutral)
        let chartIsDelayed = !isReplaying && (stockQuote?.feedKind.isDelayed == true || store.market.hasLateCandles(stockContract))
        chartHeaderView.configureSymbolLine(
            symbol: underlyingSymbol,
            lastText: lastStr,
            // The highest price of the candles is the widest at hand.
            widestPriceText: bars.map(\.high).filter(\.isFinite).max().map { KeelFormat.price($0, upTo: dp) } ?? "",
            percentText: pctStr,
            percentTone: pctTone,
            isDelayed: chartIsDelayed,
            delayedTitle: localizer.string("phrase.delayed"),
            delayedHelp: localizer.string("ticket.mark.delayedHelp"),
            localizer: localizer
        )
        // The review of an exercise names the age of this price; the book, which does it for a stock, is not there (`A184`).
        let exerciseAge = price == nil ? []
            : store.openedReview()?.review.exerciseStockPriceAge(stands: isFrozen || stockQuote?.standstill != nil) ?? []
        chartHeaderView.ageTexts = chartIsDelayed
            ? exerciseAge.filter { $0 != localizer.string("phrase.delayed") }
            : exerciseAge
        refreshReadout()

        // 4. Configure lower half: Option Quote (single-leg options) vs SMART Order Book (stocks/ETFs/combos)
        if let optionRows = self.lastOptionRows {
            isShowingOptionQuote = true
            orderBookView.isHidden = true
            optionQuoteView.isHidden = false
            let optionIsDelayed = !isReplaying && (store.quote(for: contract)?.feedKind.isDelayed == true)
            optionQuoteView.configure(
                contractTitle: lastOptionTitle,
                rows: optionRows,
                note: lastOptionNote,
                isDelayed: optionIsDelayed,
                delayedTitle: localizer.string("phrase.delayed"),
                delayedHelp: localizer.string("ticket.mark.delayedHelp")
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
                contractId: stockContract.id,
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
                        localizer.clock.isDefault
                            ? localizer.format(
                                "portfolio.dayAndTimeET", store.explained(moment.calendarDate.label), localizer.clock.time(minute: moment.calendarMinuteET)
                            )
                            : localizer.formattedDateAndTime(of: moment.timestamp, includeWeekday: true, includeZone: true)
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
            missingTagRoom: missingTagRoom,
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
        let missingTagRoom: CGFloat
        let size: CGSize
    }
    private var lastLayoutKey: LeftLayoutKey?

    /// An axis without the tag of a price is narrower. The canvas gives that up at its right edge, so that no candle and no line moves
    /// when the price goes or comes back (`A184`).
    private static func roomOfTag(in model: ChartCanvasModel) -> CGFloat {
        var tagged = model
        tagged.isPastSeries = false
        func axisWidth(_ model: ChartCanvasModel) -> CGFloat {
            ChartResolvedLayout.build(model: model, style: .order, size: CGSize(width: columnWidth, height: chartBlockHeight)).priceAxisRect.width
        }
        return max(0, axisWidth(tagged) - axisWidth(model))
    }

    /// Programmatically clicks a Bid or Ask row in the SMART Order Book (used by tests & VoiceOver actions).
    @discardableResult
    public func clickBookRow(isAsk: Bool, row: Int) -> Bool {
        guard !isShowingOptionQuote, lastAllowsBookClick else { return false }
        return orderBookView.triggerRow(isAsk: isAsk, index: row)
    }

    /// Column x/width geometry currently cached by the SMART Order Book, for tests.
    var bookColumnsGeometry: BookColumnsGeometry {
        orderBookView.columnsGeometry
    }

    /// The SMART Order Book subview, for tests.
    var bookView: NSView {
        orderBookView
    }

    // MARK: - Candles that Fit

    /// How many candles were asked for at the width of the last picture.
    private var shownBarCount = 0
    /// The room for candles: the chart less the prices at its right edge (`ChartStyle.order`).
    var chartPlotWidth: Double { Double(max(0, bounds.width - 16)) - 54 }

    /// Current anchor rect of the Range/Interval button in this view's coordinates.
    var intervalButtonAnchorInSelf: CGRect {
        convert(intervalButton.frame, from: documentView)
    }

    // MARK: - Drag Forwarding & Readout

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
            badge = !endsNow || lacksPrice || chartCanvasView.model.isFrozen ? nil : localizer.string("trade.latest")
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
        let timeStr: String
        if currentInterval.isIntraday {
            timeStr = ChartGeometry.spanLabel(
                of: currentBars, at: idx, interval: currentInterval,
                extendedHours: currentInterval.isIntraday, schedule: chartCanvasView.model.schedule,
                clock: localizer.clock
            )
        } else {
            let todayYear = chartCanvasView.model.today?.year ?? EasternWallTime(date: store.clock.now).calendarDate.year
            let day = EasternWallTime(date: bar.timestamp).calendarDate
            let raw: String
            if bar.interval == .day1 || bar.interval == .week1 {
                raw = day.year == todayYear ? day.shortLabel : "\(day.shortLabel), \(day.year)"
            } else {
                raw = ro.time
            }
            timeStr = localizer.language == .english
                ? raw
                : ChartDateWords(localeIdentifier: localizer.language.localeIdentifier).shown(raw)
        }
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

    /// The order window closed: the next one begins with the latest candle, for the same stock too (A111), while keeping chosen range/interval (`A186`).
    func forgetPinnedCandle() {
        pinnedBarIndex = nil
        // Nobody says that the pointer left a window that closed under it.
        chartCanvasView.simulateHoverExit()
        chartCanvasView.resetViewport()
        lastStoreRef?.clearOrderChartManualViewport()
        orderBookView.resetColumnWidths()
        chartHeaderView.forgetRooms()
    }

    override public func layout() {
        super.layout()
        layoutPassCount += 1
        let w = bounds.width
        let h = bounds.height
        scrollView.frame = CGRect(x: 0, y: 0, width: max(0, w - 0.5), height: h)
        // With `Show scroll bars: Always` the bar takes a strip of the view, and nothing lies under it.
        scrollView.fitDocument { width in
            let blocks = resolvedBlockHeights(forWidth: width)
            return blocks.chart + blocks.lower
        }
        let contentW = scrollView.contentSize.width
        let blocks = resolvedBlockHeights(forWidth: contentW)
        let chartBlockH = blocks.chart
        let totalH = max(h, chartBlockH + blocks.lower)
        documentView.dividerY = chartBlockH
        documentView.fillsLowerBookBackground = !isShowingOptionQuote

        let headerFrame = CGRect(x: 8, y: 6, width: max(0, contentW - 16), height: 48)
        if chartHeaderView.frame != headerFrame { chartHeaderView.frame = headerFrame }
        let btnSize = intervalButton.intrinsicContentSize
        let btnX = min(max(8, contentW - btnSize.width - 8), 16 + chartHeaderView.symbolClusterWidth + 6)
        let btnFrame = CGRect(x: btnX, y: 19 - btnSize.height / 2, width: btnSize.width, height: btnSize.height)
        if intervalButton.frame != btnFrame { intervalButton.frame = btnFrame }
        chartHeaderView.ageMinX = btnFrame.maxX - headerFrame.minX + 8

        let canvasY: CGFloat = 54
        let canvasH = max(0, chartBlockH - canvasY)
        let canvasFrame = CGRect(x: 8, y: canvasY, width: max(0, contentW - 16 - missingTagRoom), height: canvasH)
        if chartCanvasView.frame != canvasFrame { chartCanvasView.frame = canvasFrame }

        let lowerRect = CGRect(
            x: 0,
            y: chartBlockH,
            width: contentW,
            height: max(0, totalH - chartBlockH)
        )
        if orderBookView.frame != lowerRect { orderBookView.frame = lowerRect }
        if optionQuoteView.frame != lowerRect { optionQuoteView.frame = lowerRect }
        documentView.needsDisplay = true
        lastLayoutKey = LeftLayoutKey(
            isOption: isShowingOptionQuote,
            intervalTitle: intervalButton.title,
            clusterWidth: chartHeaderView.symbolClusterWidth,
            missingTagRoom: missingTagRoom,
            size: bounds.size
        )
        if let store = lastStoreRef, store.orderChartBarCount(plotWidth: chartPlotWidth) != shownBarCount { showAgain() }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        // Vertical hairline on the trailing edge separating left column (`440 pt`) from Form / Review
        theme.separator.setFill()
        CGRect(x: w - 0.5, y: 0, width: 0.5, height: h).fill()
    }
}

@MainActor
private final class OrderLeftDocumentView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme = .default { didSet { needsDisplay = true } }
    var dividerY: CGFloat = OrderLeftChartAndBookView.chartBlockHeight
    var fillsLowerBookBackground: Bool = true

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        if fillsLowerBookBackground {
            theme.background.setFill()
            CGRect(x: 0, y: dividerY, width: w, height: max(0, h - dividerY)).fill()
        }
        theme.separator.setFill()
        CGRect(x: 0, y: dividerY, width: w, height: 0.5).fill()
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
    /// The room of the price and of its change (A217). It grows with the figures and never shrinks while the window stands on the symbol, so
    /// that nothing behind them moves with a price.
    private var priceRoom: CGFloat = 0
    private var percentRoom: CGFloat = 0

    private var symbolText: String = ""
    private var lastText: String = ""
    private var percentText: String = ""
    private var percentTone: TradingTone = .neutral
    private var isDelayed: Bool = false
    private var delayedTitle: String = ""
    private var delayedHelp: String = ""
    /// How old the price is, behind the button: the first text that has room.
    var ageTexts: [String] = [] { didSet { if ageTexts != oldValue { needsDisplay = true } } }
    var ageMinX: CGFloat = 0 {
        didSet {
            if ageMinX != oldValue {
                refreshToolTips()
                needsDisplay = true
            }
        }
    }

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
        widestPriceText: String,
        percentText: String,
        percentTone: TradingTone,
        isDelayed: Bool = false,
        delayedTitle: String = "",
        delayedHelp: String = "",
        localizer: Localizer
    ) {
        if symbol != symbolText { forgetRooms() }
        let delayedChanged = self.isDelayed != isDelayed || self.delayedTitle != delayedTitle || self.delayedHelp != delayedHelp
        self.symbolText = symbol
        self.lastText = lastText
        self.percentText = percentText
        self.percentTone = percentTone
        self.isDelayed = isDelayed
        self.delayedTitle = delayedTitle
        self.delayedHelp = delayedHelp

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let pctFont = KeelTypography.figures(ofSize: 12, weight: .regular)
        func width(_ text: String, _ font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width }
        priceRoom = max(priceRoom, width(lastText, pxFont), width(widestPriceText, pxFont))
        percentRoom = max(percentRoom, width(percentText, pctFont), width("+00.00%", pctFont))
        self.symbolClusterWidth = ceil(width(symbol, symFont) + 6 + priceRoom + 6 + percentRoom)
        if delayedChanged { refreshToolTips() }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        refreshToolTips()
    }

    private func delayedTagFrame() -> CGRect? {
        guard isDelayed, !delayedTitle.isEmpty else { return nil }
        let tag = KeelTagModel(text: delayedTitle, tone: .warning, isCompact: true)
        let ts = KeelTagView.measuredSize(for: tag)
        guard ageMinX + ts.width <= bounds.width else { return nil }
        return CGRect(x: ageMinX, y: (26 - ts.height) * 0.5, width: ts.width, height: ts.height)
    }

    private func refreshToolTips() {
        removeAllToolTips()
        if let rect = delayedTagFrame(), !delayedHelp.isEmpty {
            addToolTip(rect, owner: self, userData: nil)
        }
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        delayedHelp
    }

    /// The next price makes its own room.
    func forgetRooms() { (priceRoom, percentRoom) = (0, 0) }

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
        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let pxFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let pctFont = KeelTypography.figures(ofSize: 12, weight: .regular)

        let pctColor: NSColor
        switch percentTone {
        case .up: pctColor = theme.rise
        case .down: pctColor = theme.fall
        case .neutral: pctColor = theme.muted
        }

        // Row 1: `NVDA  184.35  +3.34%`
        var cursorX: CGFloat = 8
        func placeTop(_ text: String, font: NSFont, color: NSColor, room: CGFloat = 0, gap: CGFloat = 6) {
            guard !text.isEmpty else { return }
            let tw = max(room, KeelTypography.measureSingleLine(text, font: font).width)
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
        placeTop(lastText, font: pxFont, color: theme.text, room: priceRoom)
        placeTop(percentText, font: pctFont, color: pctColor)
        let ageFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        cursorX = ageMinX
        if let tagRect = delayedTagFrame() {
            KeelTagView.draw(
                model: KeelTagModel(text: delayedTitle, tone: .warning, isCompact: true),
                in: tagRect,
                theme: theme
            )
            cursorX = tagRect.maxX + 6
        }
        if let age = ageTexts.first(where: { cursorX + KeelTypography.measureSingleLine($0, font: ageFont).width + 2 <= w }) {
            placeTop(age, font: ageFont, color: theme.muted)
        }

        // Row 2: `1:50 PM  O 184.94  H 185.06  L 184.30  C 184.35  −0.59 (−0.32%)  [Latest]`
        let roWordFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let roNumFont = KeelTypography.figures(ofSize: 11, weight: .regular)
        let badgeFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
        let badgeWidth = badgeText.map { ceil(KeelTypography.measureSingleLine($0, font: badgeFont).width) + 10 } ?? 0
        let maxTextEnd = w - badgeWidth - (badgeWidth > 0 ? 6 : 2)

        var roX: CGFloat = 8
        func placeRO(_ text: String, font: NSFont, color: NSColor, gap: CGFloat = 5) {
            guard !text.isEmpty else { return }
            let tw = KeelTypography.measureSingleLine(text, font: font).width
            guard roX + tw <= maxTextEnd else { return }
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: roX, y: 26, width: tw + 2, height: 22),
                font: font,
                color: color,
                alignment: .left
            )
            roX = roX + tw + gap
        }

        // Measure figures total so huge prices (`12,345.67`) never push OHLC into the badge.
        let figTotal = figures.reduce(CGFloat(0)) { sum, item in
            let lw = KeelTypography.measureSingleLine(item.letter, font: roWordFont).width
            let pw = KeelTypography.measureSingleLine(item.price, font: roNumFont).width
            return sum + lw + 2 + pw + 5
        }
        let timeW = timeText.isEmpty ? 0 : KeelTypography.measureSingleLine(timeText, font: roWordFont).width + 6
        if roX + timeW + figTotal <= maxTextEnd {
            placeRO(timeText, font: roWordFont, color: theme.muted, gap: 6)
        }
        for (letter, price) in figures {
            let lw = KeelTypography.measureSingleLine(letter, font: roWordFont).width
            let pw = KeelTypography.measureSingleLine(price, font: roNumFont).width
            guard roX + lw + 2 + pw <= maxTextEnd else { break }
            placeRO(letter, font: roWordFont, color: theme.muted, gap: 2)
            placeRO(price, font: roNumFont, color: theme.text, gap: 5)
        }

        let chgColor: NSColor
        switch changeTone {
        case .up: chgColor = theme.rise
        case .down: chgColor = theme.fall
        case .neutral: chgColor = theme.muted
        }
        // In a narrow column the tag keeps its place and the change is shortened, or left out, instead of lying under it.
        let room = maxTextEnd - roX
        let short = changeText.components(separatedBy: " (").first ?? changeText
        if let fitting = [changeText, short].first(where: { !($0.isEmpty) && KeelTypography.measureSingleLine($0, font: roNumFont).width <= room }) {
            placeRO(fitting, font: roNumFont, color: chgColor)
        }

        if let badgeText, !badgeText.isEmpty {
            let x = min(max(2, w - badgeWidth - 2), roX)
            let tag = CGRect(x: x, y: 28, width: badgeWidth, height: 18)
            KeelDrawing.fillRoundedRect(tag, radius: 4, color: theme.controlFill)
            KeelTypography.drawSingleLine(badgeText, in: tag, font: badgeFont, color: theme.text, alignment: .center)
        }
    }
}

// MARK: - Mirrored 2-Column SMART Order Book View (`detail.html` `dt-two`)

struct BookColumnSpan: Equatable, Sendable {
    let x: CGFloat
    let width: CGFloat
}

struct BookColumnsGeometry: Equatable, Sendable {
    let bidVenue: BookColumnSpan
    let bidSize: BookColumnSpan
    let bidPrice: BookColumnSpan
    let askPrice: BookColumnSpan
    let askSize: BookColumnSpan
    let askVenue: BookColumnSpan

    static let zero = BookColumnsGeometry(
        bidVenue: BookColumnSpan(x: 0, width: 0),
        bidSize: BookColumnSpan(x: 0, width: 0),
        bidPrice: BookColumnSpan(x: 0, width: 0),
        askPrice: BookColumnSpan(x: 0, width: 0),
        askSize: BookColumnSpan(x: 0, width: 0),
        askVenue: BookColumnSpan(x: 0, width: 0)
    )
}

@MainActor
final class OrderBookTwoColumnView: KeelFlippedView, KeelThemeable {
    struct LadderEntry: Sendable, Hashable {
        let price: Double
        let priceText: String
        let sizeText: String
        let venueText: String
        let cumulativeFraction: CGFloat
        let tooltip: String
    }

    private struct HalfColumnWidths: Equatable {
        let venue: CGFloat
        let size: CGFloat
        let price: CGFloat
    }

    private struct ColumnResetKey: Equatable {
        let contractId: String
        let decimals: Int
        let halfWidth: CGFloat
        let localeIdentifier: String
        let venueHead: String
        let sizeHead: String
        let bidHead: String
        let askHead: String
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateColumnLayout(forceSampleRemeasure: true)
            needsDisplay = true
        }
    }

    var onPickLevel: ((Double, Bool) -> Void)?

    private var currentContractId: String = ""
    private var currentDecimals: Int = 2
    private var currentLocaleIdentifier: String = ""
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

    private var lastColumnResetKey: ColumnResetKey?
    private var lockedVenueNeed: CGFloat = 0
    private var lockedSizeNeed: CGFloat = 0
    private var lockedPriceNeed: CGFloat = 0
    private var activeHalfWidths = HalfColumnWidths(venue: 0, size: 0, price: 0)
    private var cachedHalfWidth: CGFloat = 0
    private(set) var columnsGeometry: BookColumnsGeometry = .zero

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

    func resetColumnWidths() {
        lastColumnResetKey = nil
        lockedVenueNeed = 0
        lockedSizeNeed = 0
        lockedPriceNeed = 0
        activeHalfWidths = HalfColumnWidths(venue: 0, size: 0, price: 0)
        cachedHalfWidth = 0
        columnsGeometry = .zero
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldHalfW = floor(bounds.width * 0.5)
        super.setFrameSize(newSize)
        if floor(bounds.width * 0.5) != oldHalfW {
            updateColumnLayout()
        }
    }

    override func layout() {
        super.layout()
        if floor(bounds.width * 0.5) != cachedHalfWidth {
            updateColumnLayout()
        }
    }

    func configure(
        contractId: String,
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
        self.currentContractId = contractId
        self.currentDecimals = dp
        self.currentLocaleIdentifier = localizer.language.localeIdentifier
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
            updateColumnLayout()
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
        updateColumnLayout()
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

    private static let rowHeight: CGFloat = 24
    private static let spreadHeight: CGFloat = 24
    private static let lineHeight: CGFloat = 15
    private static var footerFont: NSFont { KeelTypography.font(.subheadline, emphasized: false, tabularDigits: false) }

    /// A line that is longer than the book is wide wraps across lines cleanly without clipping.
    private func footerHeights(forWidth width: CGFloat) -> [CGFloat] {
        let innerW = max(60, width - 20)
        let attrs = KeelTypography.attributes(style: .subheadline, color: theme.muted, lineBreakMode: .byWordWrapping)
        return footerLines.map { line in
            let measured = (line as NSString).boundingRect(
                with: CGSize(width: innerW, height: 200),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            ).height
            return max(Self.lineHeight, ceil(measured))
        }
    }

    private var footerHeights: [CGFloat] {
        footerHeights(forWidth: bounds.width)
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        guard emptyBookText == nil else {
            return ladderTopY + 36
        }
        let rows = max(bids.count, asks.count)
        let spread = spreadText.isEmpty ? 0 : Self.spreadHeight
        let footer = footerHeights(forWidth: width).reduce(0, +)
        return ladderTopY + CGFloat(rows) * Self.rowHeight + spread + 4 + footer + 8
    }

    /// The rows that fit above the spread and the lines below it.
    private var shownRowCount: Int {
        let below = (spreadText.isEmpty ? 0 : Self.spreadHeight) + 4 + footerHeights.reduce(0, +)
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

        let headFont = Self.headFont
        drawBidColumns(
            in: leftRect,
            venue: venueHeadText,
            size: sizeHeadText,
            price: bidHeadText,
            venueFont: headFont,
            sizeFont: headFont,
            priceFont: headFont,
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
            sizeFont: headFont,
            priceFont: headFont,
            priceColor: theme.muted,
            sizeColor: theme.muted,
            venueColor: theme.muted
        )

        let columnsTop = cursorY
        cursorY += 21
        theme.separator.setFill()
        CGRect(x: 0, y: cursorY + 0.5, width: w, height: 0.5).fill()
        cursorY += 1

        // 3. Mirrored Bid & Ask rows (`24 pt` each)
        let rowCount = shownRowCount
        let rowH = Self.rowHeight
        let sizeFont = Self.sizeFont
        let priceFont = Self.priceFont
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
                    sizeFont: sizeFont,
                    priceFont: priceFont,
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
                    sizeFont: sizeFont,
                    priceFont: priceFont,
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
            drawSpreadLine(spreadText, in: spreadRect.insetBy(dx: padX, dy: 0))
            cursorY += Self.spreadHeight
        }

        // 5. Three provenance & budget lines (`At bid / At ask / Last`, `SMART book from …`, `Depth lines 2 of 3`)
        var footY = footerTop(below: cursorY)
        for (line, height) in zip(footerLines, footerHeights) {
            let place = CGRect(x: padX, y: footY, width: w - padX * 2, height: height)
            if height > Self.lineHeight {
                KeelTypography.drawWrapped(line, in: place, style: .subheadline, color: theme.muted, alignment: .left)
            } else {
                KeelTypography.drawSingleLine(line, in: place, font: Self.footerFont, color: theme.muted, alignment: .left)
            }
            footY += height
        }
    }

    private func drawSpreadLine(_ text: String, in rect: CGRect) {
        let wordFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let figFont = KeelTypography.figures(ofSize: 12, weight: .regular)
        if let firstDigit = text.firstIndex(where: \.isNumber), firstDigit > text.startIndex {
            let prefix = String(text[..<firstDigit])
            let figures = String(text[firstDigit...])
            let pw = KeelTypography.measureSingleLine(prefix, font: wordFont).width
            let fw = KeelTypography.measureSingleLine(figures, font: figFont).width
            let startX = max(rect.minX, rect.midX - (pw + fw) * 0.5)
            KeelTypography.drawSingleLine(prefix, in: CGRect(x: startX, y: rect.minY, width: pw + 1, height: rect.height), font: wordFont, color: theme.text, alignment: .left)
            KeelTypography.drawSingleLine(figures, in: CGRect(x: startX + pw, y: rect.minY, width: min(fw + 2, max(0, rect.maxX - startX - pw)), height: rect.height), font: figFont, color: theme.text, alignment: .left)
        } else {
            KeelTypography.drawSingleLine(text, in: rect, font: wordFont, color: theme.text, alignment: .center)
        }
    }

    private static let halfHorizontalPadding: CGFloat = 8
    private static let columnGap: CGFloat = 5
    private static var headFont: NSFont { KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false) }
    static var sizeFont: NSFont { KeelTypography.figures(ofSize: 13, weight: .regular) }
    private static var priceFont: NSFont { KeelTypography.figures(ofSize: 13, weight: .regular) }
    private static var venueFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false) }

    private static func samplePriceText(decimals: Int) -> String {
        let clamped = max(0, decimals)
        switch clamped {
        case 0: return "9,999"
        case 1: return "999.9"
        case 2: return "999.99"
        case 3: return "99.999"
        default: return "9." + String(repeating: "9", count: clamped)
        }
    }

    /// Shares the free width of one half from the required venue, size, and price widths.
    private static func distributeColumns(
        venue needVenue: CGFloat,
        size needSize: CGFloat,
        price needPrice: CGFloat,
        available avail: CGFloat
    ) -> HalfColumnWidths {
        let sum = needVenue + needSize + needPrice
        if sum <= avail {
            let extra = avail - sum
            let venueW = min(max(needVenue, 48), needVenue + extra * 0.25)
            let rem = avail - venueW
            let figExtra = max(0, rem - needSize - needPrice)
            return HalfColumnWidths(venue: venueW, size: needSize + figExtra * 0.5, price: needPrice + figExtra * 0.5)
        }
        // When tight, give figures their width first and trim venue only if unavoidable.
        let figSum = needSize + needPrice
        if figSum + 36 <= avail {
            return HalfColumnWidths(venue: avail - figSum, size: needSize, price: needPrice)
        }
        let scale = avail / max(1, sum)
        return HalfColumnWidths(venue: needVenue * scale, size: needSize * scale, price: needPrice * scale)
    }

    private static func makeColumnsGeometry(halfWidth: CGFloat, widths: HalfColumnWidths) -> BookColumnsGeometry {
        let pad = Self.halfHorizontalPadding
        let gap = Self.columnGap
        let innerWidth = max(0, halfWidth - pad * 2)

        let bidVenue = BookColumnSpan(x: pad, width: widths.venue)
        let bidSize = BookColumnSpan(x: pad + widths.venue + gap, width: widths.size)
        let bidPrice = BookColumnSpan(x: pad + innerWidth - widths.price, width: widths.price)

        let askInnerX = halfWidth + pad
        let askPrice = BookColumnSpan(x: askInnerX, width: widths.price)
        let askSize = BookColumnSpan(x: askInnerX + widths.price + gap, width: widths.size)
        let askVenue = BookColumnSpan(x: askInnerX + innerWidth - widths.venue, width: widths.venue)

        return BookColumnsGeometry(
            bidVenue: bidVenue,
            bidSize: bidSize,
            bidPrice: bidPrice,
            askPrice: askPrice,
            askSize: askSize,
            askVenue: askVenue
        )
    }

    /// Computes fixed sample-based column widths once per contract/width/language/theme, growing monotonically only when an
    /// active row overflows its column so live quotes never jitter the ladder.
    private func updateColumnLayout(forceSampleRemeasure: Bool = false) {
        let halfW = floor(bounds.width * 0.5)
        let innerWidth = max(0, halfW - Self.halfHorizontalPadding * 2)
        guard halfW > 0, innerWidth > 0 else {
            cachedHalfWidth = 0
            lastColumnResetKey = nil
            columnsGeometry = .zero
            return
        }

        let avail = max(0, innerWidth - Self.columnGap * 2)
        let resetKey = ColumnResetKey(
            contractId: currentContractId,
            decimals: currentDecimals,
            halfWidth: halfW,
            localeIdentifier: currentLocaleIdentifier,
            venueHead: venueHeadText,
            sizeHead: sizeHeadText,
            bidHead: bidHeadText,
            askHead: askHeadText
        )
        let headFont = Self.headFont
        let sizeFont = Self.sizeFont
        let priceFont = Self.priceFont
        let venueFont = Self.venueFont

        let needsReset = (resetKey != lastColumnResetKey)
        if needsReset || forceSampleRemeasure {
            let sampleVenue = max(
                KeelTypography.measureSingleLine(venueHeadText, font: headFont).width,
                KeelTypography.measureSingleLine("NASDAQ", font: venueFont).width
            ).rounded(.up) + 1
            let sampleSize = max(
                KeelTypography.measureSingleLine(sizeHeadText, font: headFont).width,
                KeelTypography.measureSingleLine("99,999", font: sizeFont).width
            ).rounded(.up) + 1
            let samplePrice = max(
                KeelTypography.measureSingleLine(bidHeadText, font: headFont).width,
                KeelTypography.measureSingleLine(askHeadText, font: headFont).width,
                KeelTypography.measureSingleLine(Self.samplePriceText(decimals: currentDecimals), font: priceFont).width
            ).rounded(.up) + 1

            if needsReset {
                lockedVenueNeed = sampleVenue
                lockedSizeNeed = sampleSize
                lockedPriceNeed = samplePrice
                lastColumnResetKey = resetKey
            } else {
                lockedVenueNeed = max(lockedVenueNeed, sampleVenue)
                lockedSizeNeed = max(lockedSizeNeed, sampleSize)
                lockedPriceNeed = max(lockedPriceNeed, samplePrice)
            }
            activeHalfWidths = Self.distributeColumns(
                venue: lockedVenueNeed,
                size: lockedSizeNeed,
                price: lockedPriceNeed,
                available: avail
            )
        }

        let all = bids + asks
        if !all.isEmpty {
            let rowVenue = (all.map { KeelTypography.measureSingleLine($0.venueText, font: venueFont).width }.max() ?? 0).rounded(.up) + 1
            let rowSize = (all.map { KeelTypography.measureSingleLine($0.sizeText, font: sizeFont).width }.max() ?? 0).rounded(.up) + 1
            let rowPrice = (all.map { KeelTypography.measureSingleLine($0.priceText, font: priceFont).width }.max() ?? 0).rounded(.up) + 1
            if rowVenue > activeHalfWidths.venue || rowSize > activeHalfWidths.size || rowPrice > activeHalfWidths.price {
                lockedVenueNeed = max(lockedVenueNeed, rowVenue)
                lockedSizeNeed = max(lockedSizeNeed, rowSize)
                lockedPriceNeed = max(lockedPriceNeed, rowPrice)
                activeHalfWidths = Self.distributeColumns(
                    venue: lockedVenueNeed,
                    size: lockedSizeNeed,
                    price: lockedPriceNeed,
                    available: avail
                )
            }
        }

        cachedHalfWidth = halfW
        columnsGeometry = Self.makeColumnsGeometry(halfWidth: halfW, widths: activeHalfWidths)
    }

    private func footerTop(below ladder: CGFloat) -> CGFloat {
        ladder + 4
    }

    private func drawBidColumns(
        in rect: CGRect,
        venue: String,
        size: String,
        price: String,
        venueFont: NSFont,
        sizeFont: NSFont,
        priceFont: NSFont,
        venueColor: NSColor,
        sizeColor: NSColor,
        priceColor: NSColor
    ) {
        let cols = columnsGeometry

        KeelTypography.drawSingleLine(
            venue,
            in: CGRect(x: cols.bidVenue.x, y: rect.minY, width: cols.bidVenue.width, height: rect.height),
            font: venueFont,
            color: venueColor,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            size,
            in: CGRect(x: cols.bidSize.x, y: rect.minY, width: cols.bidSize.width, height: rect.height),
            font: sizeFont,
            color: sizeColor,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            price,
            in: CGRect(x: cols.bidPrice.x, y: rect.minY, width: cols.bidPrice.width, height: rect.height),
            font: priceFont,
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
        sizeFont: NSFont,
        priceFont: NSFont,
        priceColor: NSColor,
        sizeColor: NSColor,
        venueColor: NSColor
    ) {
        let cols = columnsGeometry

        KeelTypography.drawSingleLine(
            price,
            in: CGRect(x: cols.askPrice.x, y: rect.minY, width: cols.askPrice.width, height: rect.height),
            font: priceFont,
            color: priceColor,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            size,
            in: CGRect(x: cols.askSize.x, y: rect.minY, width: cols.askSize.width, height: rect.height),
            font: sizeFont,
            color: sizeColor,
            alignment: .right
        )
        KeelTypography.drawSingleLine(
            venue,
            in: CGRect(x: cols.askVenue.x, y: rect.minY, width: cols.askVenue.width, height: rect.height),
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
    private var isDelayed: Bool = false
    private var delayedTitle: String = ""
    private var delayedHelp: String = ""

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

    private static let firstRow: CGFloat = 30
    private static let fixedRowPitch: CGFloat = 24
    private var rowPitch: CGFloat { Self.fixedRowPitch }

    private func footnoteHeight(forWidth width: CGFloat) -> CGFloat {
        guard !footnoteText.isEmpty else { return 0 }
        let innerW = max(60, width - 32)
        let attrs = KeelTypography.attributes(style: .subheadline, color: theme.muted, lineBreakMode: .byWordWrapping)
        let box = (footnoteText as NSString).boundingRect(
            with: CGSize(width: innerW, height: 120),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return max(14, ceil(box.height))
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let foot = footnoteHeight(forWidth: width)
        return Self.firstRow + CGFloat(rows.count) * Self.fixedRowPitch + (foot > 0 ? 6 + foot : 0) + 10
    }

    override func layout() {
        super.layout()
        tellHelp()
    }

    private func delayedTagFrame(inWidth w: CGFloat) -> CGRect? {
        guard isDelayed, !delayedTitle.isEmpty, w > 32 else { return nil }
        let padX: CGFloat = 16
        let innerW = max(0, w - padX * 2)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let titleW = ceil(KeelTypography.measureSingleLine(contractTitle, font: titleFont).width)
        let tag = KeelTagModel(text: delayedTitle, tone: .warning, isCompact: true)
        let ts = KeelTagView.measuredSize(for: tag)
        guard innerW >= ts.width + 24 else { return nil }
        let tagX = min(padX + titleW + 6, padX + innerW - ts.width)
        return CGRect(x: tagX, y: 7 + (20 - ts.height) * 0.5, width: ts.width, height: ts.height)
    }

    private func tellHelp() {
        removeAllToolTips()
        if let rect = delayedTagFrame(inWidth: bounds.width), !delayedHelp.isEmpty {
            addToolTip(rect, owner: self, userData: nil)
        }
        for (index, row) in rows.enumerated() where !row.help.isEmpty {
            addToolTip(
                CGRect(x: 0, y: Self.firstRow + CGFloat(index) * rowPitch, width: bounds.width, height: rowPitch), owner: self, userData: nil
            )
        }
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        if point.y < Self.firstRow { return isDelayed ? delayedHelp : "" }
        let row = Int((point.y - Self.firstRow) / rowPitch)
        return rows.indices.contains(row) ? rows[row].help : ""
    }

    func configure(
        contractTitle: String,
        rows: [OrderLeftChartAndBookView.OptionQuoteRow],
        note: String,
        isDelayed: Bool = false,
        delayedTitle: String = "",
        delayedHelp: String = ""
    ) {
        let hadHelp = self.rows.map(\.help)
        let delayedChanged = self.isDelayed != isDelayed || self.delayedTitle != delayedTitle || self.delayedHelp != delayedHelp || self.contractTitle != contractTitle
        defer { if hadHelp != rows.map(\.help) || delayedChanged { tellHelp() } }
        self.contractTitle = contractTitle
        self.rows = rows
        self.footnoteText = note
        self.isDelayed = isDelayed
        self.delayedTitle = delayedTitle
        self.delayedHelp = delayedHelp
        setAccessibilityLabel(isDelayed && !delayedTitle.isEmpty ? [contractTitle, delayedTitle].spokenList() : contractTitle)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0, bounds.height > 0 else { return }
        let padX: CGFloat = 16
        let innerW = max(0, w - padX * 2)
        let delayedRect = delayedTagFrame(inWidth: w)
        let titleW = delayedRect.map { max(18, $0.minX - padX - 6) } ?? innerW

        KeelTypography.drawSingleLine(
            contractTitle,
            in: CGRect(x: padX, y: 7, width: titleW, height: 20),
            font: KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )
        if let delayedRect {
            KeelTagView.draw(
                model: KeelTagModel(text: delayedTitle, tone: .warning, isCompact: true),
                in: delayedRect,
                theme: theme
            )
        }

        var y = Self.firstRow
        let labelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let valFont = KeelTypography.figures(ofSize: 13, weight: .regular)
        let pitch = rowPitch
        let rowH = pitch - 1

        for row in rows {
            let r = CGRect(x: padX, y: y, width: innerW, height: rowH)
            let valW = ceil(KeelTypography.measureSingleLine(row.value, font: valFont).width) + 2
            let lblW = max(0, innerW - valW - 8)
            KeelTypography.drawSingleLine(
                row.title,
                in: CGRect(x: padX, y: y, width: lblW, height: rowH),
                font: labelFont,
                color: theme.muted,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                row.value,
                in: CGRect(x: padX + innerW - valW, y: y, width: valW, height: rowH),
                font: valFont,
                color: theme.text,
                alignment: .right
            )

            theme.separator.setFill()
            CGRect(x: padX, y: r.maxY - 0.5, width: innerW, height: 0.5).fill()

            y += pitch
        }

        if !footnoteText.isEmpty {
            let fh = footnoteHeight(forWidth: w)
            KeelTypography.drawWrapped(
                footnoteText,
                in: CGRect(x: padX, y: y + 5, width: innerW, height: fh),
                style: .subheadline,
                color: theme.muted,
                alignment: .left
            )
        }
    }
}
