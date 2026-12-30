import Foundation
import KeelDomain
import KeelStorage

/// Central `@MainActor` market-data coordinator (`PLAN.md` T27).
///
/// `MarketHub` is the single reader of `KeelBroker`'s market-data surface:
/// - Tracks declarative `Set<MarketNeed>` per `MarketSurface`, deduplicating identical needs across surfaces
///   and holding released needs for a 3-second grace window so page flips do not re-subscribe.
/// - Enforces IB's `<= 3` concurrent order books (deferring `unsubscribeDepth` until first rows arrive)
///   and `<= 5` concurrent trade print streams, explaining in the reading why an evicted oldest surface lost its slot.
/// - Re-requests active needs after a connection outage while keeping prior `.ready(value, asOf)` readings intact.
/// - Caches symbol facts once per trade date in `contracts.json` and `market-rules.json` via `DiskStore`.
/// - Guards every async request with a monotonic generation counter so late answers never overwrite newer ones.
/// - Delegates bar series (`<= 60` unneeded series) and trade prints (`<= 500` per contract) to `SeriesStore`.
@MainActor
public final class MarketHub {
    // MARK: - Limit Refusal Constants

    public static let bookLimitErrorCode = 309
    static let quoteLimitErrorCode = 101
    public static let bookLimitRefusalMessage = "IB gives three order books at a time."
    public static let tradesLimitErrorCode = 10_190
    public static let tradesLimitRefusalMessage = "IB gives three streams of trades at a time."

    // MARK: - Internal Key & Slot Types

    private struct VolumeByPriceKey: Hashable {
        let contractId: String
        let regularHoursOnly: Bool
    }

    private struct VolatilityKey: Hashable {
        let contractId: String
        let kind: MarketVolatilityKind
    }

    struct OptionChainKey: Hashable {
        let symbol: String
        let expiry: String
    }

    struct QuoteSlot {
        var contract: Contract
        var subscribedRole: MarketQuoteRole?
        var graceTask: Task<Void, Never>?
        /// When the line is given back, while nobody needs it any more.
        var releaseAt: Date?
    }

    private struct BookSlot {
        var contract: Contract
        var requestedRows: Int
        var isSubscribedOnWire: Bool
        var hasReceivedFirstRows: Bool
        var pendingUnsubscribeOnFirstRows: Bool
        var isInGracePeriod: Bool
        var graceTask: Task<Void, Never>?
        /// IBKR refuses this book: there is nothing to end, and whoever opens it anew asks again.
        var isRefused = false
        /// Since when its first rows are waited for only to end it.
        var pendingSince: Date?
    }

    private struct TradesSlot {
        var contract: Contract
        var isSubscribedOnWire: Bool
        var isInGracePeriod: Bool
        var graceTask: Task<Void, Never>?
        /// IBKR refuses this stream. It is asked for again when somebody opens the trades anew.
        var isRefused = false
    }

    struct BarLease {
        var key: MarketBarSeriesKey
        var requestedCount: Int
        var isLiveSubscribed: Bool
        var graceTask: Task<Void, Never>?
        /// When the last surface that wanted it was gone (`A100`).
        var leftAt: Date?
    }

    private struct QueryLease<Key: Hashable> {
        var key: Key
        var parameter: Int
        var graceTask: Task<Void, Never>?
    }

    // MARK: - Public Dependencies & State

    public let broker: any KeelBroker
    public let clock: any KeelClock
    public let diskStore: DiskStore
    var log: KeelLog { diskStore.log }
    /// Whose needs are being looked after at the moment: who asked, for the questions that start now.
    private var askingSurface: String?
    public internal(set) var configuration: MarketHubConfiguration
    public let seriesStore: SeriesStore
    public let symbolDirectory: SymbolDirectory

    public private(set) var isStarted: Bool = false
    public private(set) var connectionState: BrokerConnectionState = .disconnected
    public private(set) var lastDepthSubscriptionNotice: String?

    /// Invoked on `@MainActor` whenever any reading in `MarketHub` changes.
    public var onChange: (@MainActor () -> Void)?
    /// The history of IBKR answers again (`A100`).
    var onHistoryBack: (@MainActor () -> Void)?

    /// Optional hook set by `KeelStore` so `settled()` also drains any pending store event loop turns.
    /// Nobody needs the quote of this contract any more: what is known of it grows old from here on.
    internal var quoteWasReleased: (@MainActor (String) -> Void)?
    internal var eventFlushHook: (@MainActor () async -> Void)?

    // MARK: - Declarative Surface State

    private(set) var needsBySurface: [MarketSurface: Set<MarketNeed>] = [:]
    private var requestOrderCounter: UInt64 = 0
    private var bookOrderBySurfaceAndContract: [MarketSurface: [String: UInt64]] = [:]
    private var tradesOrderBySurfaceAndContract: [MarketSurface: [String: UInt64]] = [:]

    // MARK: - Subscriptions & Query Leases

    var quoteSlotsByContractId: [String: QuoteSlot] = [:]
    /// Market data lines of this IB login, as the broker counts them.
    private(set) var marketDataLinesLimit = BrokerDataBudget.defaultMarketDataLinesLimit
    /// The place of every quote, and the strikes that have no line (`A97`).
    var linePlan = LinePlan()
    /// When a chain and the expiries of a symbol came last.
    private var chainsCameAt: [OptionChainKey: Date] = [:]
    private var expirationsCameAt: [String: Date] = [:]
    /// Lines of the running bars that the alerts watch; the store asks for those itself.
    var linesOfAlertBars = 0 {
        didSet { if linesOfAlertBars != oldValue { roomForStrikesChanged() } }
    }
    /// Finished candles on the disk (`A43`); `nil` in tests of the hub alone.
    let candles: CandleStore?
    /// The history of IBKR does not answer at the moment, and what waits for it.
    var historySilence: HistorySilence?
    /// The charts that wait because IBKR counts another session of the login (`A218`).
    var takenHistory = TakenHistory()
    var historyFarm: BrokerFarmConnectivity?
    /// In-memory per-contract evidence observed from real broker answers for an index on the current trade date (never persisted).
    enum IndexExtendedHoursEvidence: Equatable, Sendable {
        case hasExtended(tradeDate: TradeDate, preOpenMinute: Int?, extCloseMinute: Int?)
        case regularHoursOnly(tradeDate: TradeDate)

        var tradeDate: TradeDate {
            switch self {
            case .hasExtended(let day, _, _), .regularHoursOnly(let day): day
            }
        }
    }
    var indexExtendedHoursByContractId: [String: IndexExtendedHoursEvidence] = [:]
    /// Finished trade dates of an extended-hours intraday index series already answered by the broker in this running session.
    var verifiedIndexDaysBySeries: [CandleSeriesID: Set<TradeDate>] = [:]

    /// The contracts whose newest candles come late, for want of a subscription: their ids with their symbols.
    var lateCandles: [String: String] = [:]
    /// The last report of a broken farm that was taken for true, and how often a series was refused for the moment (`MarketHub+A110.swift`).
    var reportedHistoryFarm: BrokerDataFarmStatus?
    var refusedBars: [MarketBarSeriesKey: Int] = [:]
    /// How much was asked for of what is there (`A110`).
    private var headlinesAsked: [String?: Int] = [:]
    private var volatilityAsked: [VolatilityKey: Int] = [:]
    /// Lines that were given back to make room; whoever needs one of them waits until the broker has them.
    private var linesOnTheirWayBack: [Task<Void, Never>] = []
    private var bookSlotsByContractId: [String: BookSlot] = [:]
    private var tradesSlotsByContractId: [String: TradesSlot] = [:]
    private var tradesAskedAt: [String: Date] = [:]
    private var tradesWaits: [String: Task<Void, Never>] = [:]
    var barLeasesByKey: [MarketBarSeriesKey: BarLease] = [:]
    /// Whether the last question for a running series has reached the broker.
    final class LiveBarLine {
        var isAsked = false
        /// The candles its question asks for.
        var count = 0
        /// So long its first question waits (`A100`).
        var pause: TimeInterval = 0
    }
    var liveBarLines: [MarketBarSeriesKey: LiveBarLine] = [:]
    /// Live bar stops still on their way to the broker, ordered per key so a new series waits for the old stop to finish.
    private var stoppingLiveBars: [MarketBarSeriesKey: (token: UInt64, task: Task<Void, Never>)] = [:]
    /// What failed for the moment and is asked again (`MarketHub+A96.swift`).
    var questions = QuestionsAgain()
    var volatilityRefusals: [String: BrokerError] = [:]
    /// How far the candles of each series reach, what waits after an outage, and the moment of today that is replayed (`MarketHub+A100.swift`).
    var heldBars: [MarketBarSeriesKey: HeldBars] = [:]
    var calmAt: Date?
    var calmTask: Task<Void, Never>?
    /// Since when the first price of each needed quote is awaited; the distant past once the line has named one, or time is up (`A211`).
    var firstPricesWantedAt: [String: Date] = [:]
    /// There was a connection since the hub began: without one now, no first price is on its way.
    var wasConnected = false
    /// Tells every five seconds how long Keel still waits, while it does (`A100`).
    var waitTask: Task<Void, Never>?
    var replayOfToday: Date?
    /// Series whose older candles are on their way because a surface wants more of them (`A100`).
    var growingBars: Set<MarketBarSeriesKey> = []
    /// The symbol that the chart in front changed to last, when, and whether there was one before it (`A100`).
    var lastSymbolInFront: (contractId: String, at: Date, isChange: Bool)?
    /// How near the last question for a series is to the person (`MarketHub+A82.swift`).
    var barAttention: [MarketBarSeriesKey: BrokerAttention] = [:]
    /// Questions that everybody has left, and whose answer is on its way all the same.
    var abandonedBars: [MarketBarSeriesKey: Task<Void, Never>] = [:]

    /// What the broker has no line for at the moment. It opens each of them again by itself as soon as one is free.
    public private(set) var contractIdsWithoutLine: [MarketLineKind: Set<String>] = [:]
    /// The instruments IBKR gives no price of, with its reason.
    private var quoteRefusals: [String: BrokerError] = [:]
    /// The calls for one line go to the broker one after another in the order they were decided: each of them counts a reader there.
    private var lineOperations: [LineOperationKey: (token: UInt64, task: Task<Void, Never>)] = [:]
    private struct LineOperationKey: Hashable {
        let line: MarketLineKind
        let contractId: String
    }

    private var volumeByPriceLeases: [VolumeByPriceKey: QueryLease<VolumeByPriceKey>] = [:]
    private var pastSessionsLeases: [String: QueryLease<String>] = [:]
    private var volatilityLeases: [VolatilityKey: QueryLease<VolatilityKey>] = [:]
    private var expirationsLeases: [String: QueryLease<String>] = [:]
    private var chainLeases: [OptionChainKey: QueryLease<OptionChainKey>] = [:]
    private var headlinesLeases: [String?: QueryLease<String?>] = [:]
    private var scanLeases: [String: QueryLease<String>] = [:]
    private var scanAskedAt: [String: Date] = [:]
    private var scanLoop: Task<Void, Never>?
    /// Whether a person can see what this surface shows; its scanner lists rest as long as nobody can.
    var isScanInSight: @MainActor (MarketSurface) -> Bool = { _ in true }
    private var scannerDescriptorsLeaseGraceTask: Task<Void, Never>?
    private var isScannerDescriptorsLeased: Bool = false
    private var newsProvidersLeaseGraceTask: Task<Void, Never>?
    private var isNewsProvidersLeased: Bool = false

    // MARK: - Cached Synchronous Readings

    var quotesByContractId: [String: MarketReading<Quote>] = [:]
    /// Which of them stand still (`MarketHub+A98.swift`).
    var standstills = QuoteStandstills()
    private var greeksByContractId: [String: MarketReading<OptionGreeks>] = [:]
    /// Greeks of a line that was left or lost: they stay readable with their time, and say nothing about a new quote (`A96`).
    private var greeksOfBefore: Set<String> = []
    var booksByContractId: [String: MarketReading<OrderBookSnapshot>] = [:]
    private var volumeByPriceReadings: [VolumeByPriceKey: MarketReading<[VolumePriceBucket]>] = [:]
    private var pastSessionsReadings: [String: MarketReading<[HistoricalDaySchedule]>] = [:]
    private var volatilityReadings: [VolatilityKey: MarketReading<[MarketVolatilitySample]>] = [:]
    private var expirationsReadings: [String: MarketReading<[OptionExpirationSpec]>] = [:]
    var chainReadings: [OptionChainKey: MarketReading<OptionChainSnapshot>] = [:]
    private var headlinesReadings: [String?: MarketReading<[NewsHeadline]>] = [:]
    private var scanReadings: [String: MarketReading<[ScannerRow]>] = [:]
    private var scannerDescriptorsReading: MarketReading<[ScannerDescriptor]> = .waiting
    private var newsProvidersReading: MarketReading<[NewsProvider]> = .waiting
    private var articleReadings: [MarketArticleKey: MarketReading<NewsArticleBody>] = [:]
    var optionModelReadings: [MarketOptionModelKey: MarketReading<OptionModelQuote>] = [:]

    // MARK: - Search Throttling State (`1 question / second`, newest text wins)

    private var searchReadingsByQuery: [String: MarketReading<[SymbolSearchMatch]>] = [:]
    private var lastSearchDispatchedAt: Date?
    private var inFlightSearchQueryKey: String?
    private var pendingSearchQuery: (normalized: String, key: String)?
    private var searchThrottleTask: Task<Void, Never>?
    private var keptSearches: [(normalized: String, key: String)] = []

    // MARK: - Generation & In-Flight Settled Tracking

    private var generationCounter: UInt64 = 0
    private var currentGenerationByKey: [String: UInt64] = [:]
    internal var activeTaskByGenerationKey: [String: (token: UInt64, task: Task<Void, Never>)] = [:]
    var inFlightFactsKeys: Set<String> = []
    /// The contracts whose figures the broker follows, and the searches for earnings by symbol (`A92`).
    var followedFigures: Set<String> = []
    var followedColumns: [String: Set<LineFigures>] = [:]
    var earningsSearches: [String: Task<Void, Never>] = [:]
    var lateFactsTask: Task<Void, Never>?
    var openFactsTask: Task<Void, Never>?
    var openFactsTrials = 0
    /// The keys of the facts that were asked for with the borrow fee, with the trade date.
    var feesAsked: [String: TradeDate] = [:]
    /// How often in a row a ranking did not come.
    var scanFailures: [String: Int] = [:]
    /// What IB said of contracts and is not on the disk yet (`A74`).
    private var factsToKeep: (contracts: [CachedContractRecord], rules: [CachedMarketRuleRecord]) = ([], [])
    var inFlightLoadOlderKeys: Set<MarketBarSeriesKey> = []
    private var inFlightArticleKeys: Set<MarketArticleKey> = []
    private var inFlightOptionModelKeys: Set<MarketOptionModelKey> = []

    private var nextInFlightToken: UInt64 = 1
    private var activeInFlightTokens: Set<UInt64> = []
    private var settledWaiters: [CheckedContinuation<Void, Never>] = []

    // MARK: - Cache Caps & Pruning Hysteresis (`A138`)

    private static let quotesCacheCap = 2_000
    private static let greeksCacheCap = 2_000
    private static let booksCacheCap = 200
    private static let volumeByPriceCacheCap = 300
    private static let pastSessionsCacheCap = 300
    private static let volatilityCacheCap = 300
    private static let expirationsCacheCap = 300
    private static let chainCacheCap = 150
    private static let headlinesCacheCap = 200
    private static let articleCacheCap = 200
    private static let optionModelCacheCap = 600
    private static let searchCacheCap = 200
    private static let generationsCacheCap = 1_280

    private var nextQuotesPruneAt = quotesCacheCap
    private var nextGreeksPruneAt = greeksCacheCap
    private var nextBooksPruneAt = booksCacheCap
    internal private(set) var pinnedSetBuildCount = 0
    /// Until when each question waits that is in its pause (`waits(_:_:)`).
    var endsOfPauses: [UUID: Date] = [:]
    /// Whether nothing is on its way. A question that waits for its pause to end is not: on a clock that stands still it would be for ever.
    private var isAtRest: Bool { activeInFlightTokens.count <= endsOfPauses.values.filter { $0 > clock.now }.count }

    // Standalone event stream (when not driven externally by `KeelStore`)
    private var eventStreamTask: Task<Void, Never>?
    private var isProcessingDirectEvent: Bool = false
    private var directProcessedEventCount: UInt64 = 0
    internal var keptBetas: [String: KeptBeta] = [:]
    /// Says whether what the broker published has arrived; idle turns alone can be over sooner.
    private var hasReadDirectEvents: @Sendable () -> Bool = { true }
    private var markDirectEvents: @Sendable () -> @Sendable () -> Bool = { { true } }

    // MARK: - Initialization

    public init(
        broker: any KeelBroker,
        clock: any KeelClock,
        diskStore: DiskStore,
        configuration: MarketHubConfiguration = MarketHubConfiguration(),
        candles: CandleStore? = nil
    ) {
        self.candles = candles
        self.broker = broker
        self.clock = clock
        self.diskStore = diskStore
        self.configuration = configuration
        self.seriesStore = SeriesStore(
            maxUnneededSeries: configuration.maxUnneededSeries,
            maxTradesPerContract: configuration.maxTradesPerContract
        )
        self.symbolDirectory = SymbolDirectory()
    }

    deinit {
        eventStreamTask?.cancel()
        searchThrottleTask?.cancel()
    }

    // MARK: - Lifecycle (`start`, `stop`, `handle`)

    /// Loads persisted `contracts.json` and `market-rules.json` from disk, reads the broker's connection state,
    /// and optionally attaches a direct `broker.events()` listener (default `true`; `KeelStore` passes `false` and forwards events via `handle(_:)`).
    public func start(attachEventStream: Bool = true) async {
        guard !isStarted else { return }
        await symbolDirectory.loadFromDisk(diskStore: diskStore, now: clock.now)

        let feed = attachEventStream ? broker.eventFeed() : nil
        let stream = feed?.events
        if let feed {
            hasReadDirectEvents = feed.isRead
            markDirectEvents = feed.mark
        }
        connectionState = await broker.connectionState()
        if connectionState.isConnected { wasConnected = true }
        isStarted = true

        if let stream {
            eventStreamTask = Task { @MainActor [weak self] in
                for await event in stream {
                    guard !Task.isCancelled, let self else { break }
                    self.isProcessingDirectEvent = true
                    self.handle(event)
                    self.isProcessingDirectEvent = false
                    self.directProcessedEventCount &+= 1
                }
            }
        }

        if !needsBySurface.isEmpty {
            reconcileAllNeeds(forceAfterReconnect: false)
        }
    }

    /// Snapshot of currently held broker line subscriptions, used across Reset Keel so the broker drops old refcounts (`A177`).
    struct ActiveBrokerSubscriptions {
        let quotes: [(contract: Contract, role: MarketQuoteRole)]
        let books: [Contract]
        let trades: [Contract]
        let liveBars: [MarketBarSeriesKey]
    }

    func captureActiveSubscriptions() -> ActiveBrokerSubscriptions {
        let quotes = quoteSlotsByContractId.values.compactMap { slot in
            slot.subscribedRole.map { (slot.contract, $0) }
        }
        let books = bookSlotsByContractId.values.filter(\.isSubscribedOnWire).map(\.contract)
        let trades = tradesSlotsByContractId.values.filter(\.isSubscribedOnWire).map(\.contract)
        let liveBars = barLeasesByKey.values.filter(\.isLiveSubscribed).map(\.key)
        return ActiveBrokerSubscriptions(quotes: quotes, books: books, trades: trades, liveBars: liveBars)
    }

    func releaseCapturedSubscriptions(_ captured: ActiveBrokerSubscriptions) async {
        for (contract, role) in captured.quotes {
            if let ext = broker as? any MarketExtendedBroker {
                await ext.unsubscribeQuotes([contract], forRole: role)
            } else {
                await broker.unsubscribeQuotes([contract], for: role.readerRole)
            }
        }
        for contract in captured.books {
            await broker.unsubscribeDepth(contract)
        }
        for contract in captured.trades {
            await broker.unsubscribeTimeAndSales(contract)
        }
        for key in captured.liveBars {
            await broker.stopLiveBars(contract: key.contract, interval: key.interval, extendedHours: key.extendedHours)
        }
    }

    /// Cancels all active tasks, grace timers, and event listeners, clearing wire-subscription state cleanly.
    public func stop() async {
        await keepFacts()
        stopOpenListings()
        eventStreamTask?.cancel()
        eventStreamTask = nil
        isProcessingDirectEvent = false

        searchThrottleTask?.cancel()
        searchThrottleTask = nil
        pendingSearchQuery = nil
        keptSearches = []
        inFlightSearchQueryKey = nil

        cancelAllGraceTasks()
        cancelAllInFlightTasks()
        endHistorySilence()
        forgetTakenHistory()
        forgetQuestions()
        endTurns()
        linePlan.places = [:]

        quoteSlotsByContractId.removeAll()
        firstPricesWantedAt.removeAll()
        bookSlotsByContractId.removeAll()
        tradesSlotsByContractId.removeAll()
        tradesWaits.values.forEach { $0.cancel() }
        tradesWaits.removeAll()
        barLeasesByKey.removeAll()
        stoppingLiveBars.removeAll()
        volumeByPriceLeases.removeAll()
        pastSessionsLeases.removeAll()
        volatilityLeases.removeAll()
        expirationsLeases.removeAll()
        chainLeases.removeAll()
        headlinesLeases.removeAll()
        scanLeases.removeAll()
        scanAskedAt.removeAll()
        scanLoop?.cancel()
        scanLoop = nil
        isScannerDescriptorsLeased = false
        isNewsProvidersLeased = false
        inFlightFactsKeys.removeAll()
        inFlightLoadOlderKeys.removeAll()
        growingBars.removeAll()
        seriesStore.clearAllOlderRefusals()
        indexExtendedHoursByContractId.removeAll()
        verifiedIndexDaysBySeries.removeAll()
        inFlightArticleKeys.removeAll()
        inFlightOptionModelKeys.removeAll()

        isStarted = false
        resumeSettledWaitersIfIdle()
    }

    /// Registers already-known contracts (for example from positions or working/completed orders) in `SymbolDirectory`.
    public func registerKnownContracts(_ contracts: [Contract], asOf: Date? = nil) {
        guard !contracts.isEmpty else { return }
        let stamp = asOf ?? clock.now
        for contract in contracts {
            symbolDirectory.registerContract(contract, asOf: stamp)
        }
    }

    /// Processes a single `BrokerEvent` from `KeelBroker.events()`.
    public func handle(_ event: BrokerEvent) {
        let now = clock.now
        switch event {
        case .connectionChanged(let newState):
            let wasConnected = connectionState.isConnected
            connectionState = newState
            if newState.isConnected { self.wasConnected = true }
            if wasConnected && !newState.isConnected {
                handleConnectionLost()
                notifyChanged()
            } else if !wasConnected && newState.isConnected {
                handleConnectionRestored()
                notifyChanged()
            }

        case .outageRecovered:
            if !connectionState.isConnected {
                return
            }

        case .positionsUpdated(_, let positions):
            for pos in positions {
                symbolDirectory.registerContract(pos.contract, asOf: now)
            }

        case .orderUpdated(let order):
            symbolDirectory.registerContract(order.contract, asOf: now)

        case .ordersSnapshot(_, let open, let completed):
            for ord in open {
                symbolDirectory.registerContract(ord.contract, asOf: now)
            }
            for comp in completed {
                symbolDirectory.registerContract(comp.order.contract, asOf: now)
            }

        case .executionRecorded(let exec), .executionUpdated(let exec):
            symbolDirectory.registerContract(exec.contract, asOf: now)

        case .quoteUpdated(let contractId, let incomingQuote):
            let mergedQuote = mergeExistingGreeksIfNeeded(into: incomingQuote, contractId: contractId)
            if !isNewPrice(mergedQuote, contractId: contractId), case .ready(let before, let asOf)? = quotesByContractId[contractId] {
                // The price stands: it is as old as it was.
                let quote = mergedQuote.leavesPrice(of: before) ? before : mergedQuote
                quotesByContractId[contractId] = .ready(quote, asOf: asOf)
                updateCachedChainWithOptionQuote(contractId: contractId, quote: quote, asOf: asOf)
                notifyChanged()
                return
            }
            quotesByContractId[contractId] = .ready(mergedQuote, asOf: now)
            if mergedQuote.usableLast != nil, firstPricesWantedAt[contractId].map({ $0 > .distantPast }) == true {
                firstPricesWantedAt[contractId] = .distantPast
            }
            if quotesByContractId.count > nextQuotesPruneAt { pruneCachedReadings() }
            if let g = mergedQuote.greeks {
                greeksByContractId[contractId] = .ready(g, asOf: now)
                greeksOfBefore.remove(contractId)
                if greeksByContractId.count > nextGreeksPruneAt { pruneCachedReadings() }
            }
            _ = seriesStore.applyQuoteToNonLiveSeries(
                contractId: contractId,
                quote: mergedQuote,
                asOf: now,
                schedule: { self.schedule(for: $0) }
            )
            updateCachedChainWithOptionQuote(contractId: contractId, quote: mergedQuote, asOf: now)
            takeDividend(of: mergedQuote)
            notifyChanged()

        case .depthUpdated(let contractId, let snapshot):
            let hasRows = !snapshot.bids.isEmpty || !snapshot.asks.isEmpty
            // A book that lost its beginning or was reset carries no rows and no limitation/note: treat as no data (`A177`).
            if !hasRows && !snapshot.isFullDepthSubscribed && snapshot.limitation == nil && snapshot.note == nil {
                if !isWithoutLine(.book, contractId) {
                    booksByContractId[contractId] = .waiting
                    notifyChanged()
                }
                return
            }
            let effectiveSnapshot = applyNotice2152IfNeeded(to: snapshot)
            if var slot = bookSlotsByContractId[contractId] {
                if hasRows {
                    slot.hasReceivedFirstRows = true
                }
                if slot.pendingUnsubscribeOnFirstRows && slot.hasReceivedFirstRows {
                    giveBackPendingBook(slot.contract)
                    return
                }
                bookSlotsByContractId[contractId] = slot
            }
            if isWithoutLine(.book, contractId) { return }
            // Do not overwrite an eviction refusal with a trailing snapshot from before unsubscribe took effect.
            if let current = booksByContractId[contractId],
               case .refused(let err) = current,
               case .gatewayError(let code, _) = err,
               code == Self.bookLimitErrorCode,
               bookSlotsByContractId[contractId]?.isSubscribedOnWire != true {
                return
            }
            booksByContractId[contractId] = .ready(effectiveSnapshot, asOf: now)
            if booksByContractId.count > nextBooksPruneAt { pruneCachedReadings() }
            notifyChanged()

        case .marketLineChanged(let contractId, let line, let hasLine):
            lineChanged(line, contractId: contractId, hasLine: hasLine)
            if line == .quote, !hasLine { _ = endKeptSeries(all: true) }
            notifyChanged()

        case .marketLineRefused(let contractId, let line, let code, let message):
            lineRefused(line, contractId: contractId, code: code, message: message)
            notifyChanged()

        case .tradePrint(let contractId, let print):
            if tradesSlotsByContractId[contractId]?.isRefused == true {
                // After all: the broker asked again, after an outage or a late answer.
                tradesSlotsByContractId[contractId]?.isRefused = false
                seriesStore.setTradesRefusal(nil, forContractId: contractId)
            }
            // Ignore late prints if this stream was evicted for exceeding the 5-stream limit.
            if tradesSlotsByContractId[contractId]?.isSubscribedOnWire != true,
               case .refused = seriesStore.tradesReading(forContractId: contractId) {
                return
            }
            seriesStore.recordTradePrint(contractId: contractId, print: print, asOf: now)
            notifyChanged()

        case .liveBarUpdated(let contract, let interval, let extendedHours, let bar):
            symbolDirectory.registerContract(contract, asOf: now)
            if seriesStore.applyLiveBar(
                contractId: contract.id,
                interval: interval,
                extendedHours: extendedHours,
                bar: bar,
                asOf: now
            ) {
                notifyChanged()
            }

        case .optionGreeksUpdated(let contract, let greeks):
            symbolDirectory.registerContract(contract, asOf: now)
            greeksByContractId[contract.id] = .ready(greeks, asOf: now)
            greeksOfBefore.remove(contract.id)
            if greeksByContractId.count > nextGreeksPruneAt { pruneCachedReadings() }
            if case .ready(let existingQuote, _) = quotesByContractId[contract.id] {
                let updatedQuote = Self.replacingGreeks(on: existingQuote, with: greeks)
                quotesByContractId[contract.id] = .ready(updatedQuote, asOf: quotesByContractId[contract.id]?.asOf ?? now)
            }
            updateCachedChainWithOptionGreeks(contract: contract, greeks: greeks, asOf: now)
            notifyChanged()

        case .headlineReceived(let headline):
            prependLiveHeadline(headline, asOf: now)
            notifyChanged()

        case .gatewayInfoUpdated(let info):
            if standstills.areServersAway != (info.problem == .serversAway) {
                standstills.areServersAway.toggle()
                if !connectionState.isConnected { renewReasonsInChains() }
            }
            historyFarmChanged(info.farms)
            questionFarmsChanged(info.farms)
            ceilingIs(info.budget.marketDataLinesLimit)
            priceSourcesChanged(info)

        case .dataBudgetUpdated(let budget):
            ceilingIs(budget.marketDataLinesLimit)

        case .brokerNotice(let code, let message, _):
            // No line was left, maybe for a chart: what nobody sees gives way.
            if code == Self.quoteLimitErrorCode { _ = endKeptSeries(all: true) }
            if code == 2_152 {
                lastDepthSubscriptionNotice = message
                for (cid, reading) in booksByContractId {
                    if case .ready(let snap, let asOf) = reading, snap.note == nil {
                        let annotated = OrderBookSnapshot(
                            symbol: snap.symbol,
                            bids: snap.bids,
                            asks: snap.asks,
                            isFullDepthSubscribed: snap.isFullDepthSubscribed,
                            limitation: snap.limitation,
                            note: message
                        )
                        booksByContractId[cid] = .ready(annotated, asOf: asOf)
                    }
                }
                notifyChanged()
            }

        default:
            break
        }
    }

    /// The broker keeps to another number of lines: fewer or more strikes of a chain fit.
    private func ceilingIs(_ lines: Int) {
        guard lines != marketDataLinesLimit else { return }
        marketDataLinesLimit = lines
        reconcileLines()
    }

    // MARK: - Lines the broker has lost or found again

    func isWithoutLine(_ line: MarketLineKind, _ contractId: String) -> Bool {
        contractIdsWithoutLine[line]?.contains(contractId) == true
    }

    private func lineChanged(_ line: MarketLineKind, contractId: String, hasLine: Bool) {
        if hasLine {
            guard contractIdsWithoutLine[line]?.remove(contractId) != nil else { return }
        } else {
            let isRead = switch line {
            case .quote: quoteSlotsByContractId[contractId] != nil
            case .book: bookSlotsByContractId[contractId] != nil
            case .trades: tradesSlotsByContractId[contractId] != nil
            }
            // Nobody reads it any more: this was still on its way.
            guard isRead else { return }
            contractIdsWithoutLine[line, default: []].insert(contractId)
        }
        switch line {
        case .quote:
            quotesStandStill([contractId])
            renewReasonOfLeg(contractId)
        case .book:
            guard let slot = bookSlotsByContractId[contractId], slot.isSubscribedOnWire else { return }
            if !hasLine, slot.pendingUnsubscribeOnFirstRows {
                // Its first rows never come, and there is nothing left to end at the Gateway.
                giveBackPendingBook(slot.contract)
                return
            }
            bookSlotsByContractId[contractId]?.hasReceivedFirstRows = false
            booksByContractId[contractId] = hasLine ? .waiting : .refused(
                .gatewayError(code: Self.bookLimitErrorCode, message: Self.bookLimitRefusalMessage)
            )
        case .trades:
            guard tradesSlotsByContractId[contractId]?.isSubscribedOnWire == true else { return }
            seriesStore.setTradesRefusal(
                hasLine ? nil : .gatewayError(code: Self.tradesLimitErrorCode, message: Self.tradesLimitRefusalMessage),
                forContractId: contractId
            )
        }
    }

    /// IBKR gives no price or no trades of an instrument, for a reason in its words: it stands where the numbers would.
    private func lineRefused(_ line: MarketLineKind, contractId: String, code: Int, message: String?) {
        // 200: Keel has a sentence of its own for it, in both languages.
        let contract: Contract? = switch line {
        case .quote: quoteSlotsByContractId[contractId]?.contract
        case .book: bookSlotsByContractId[contractId]?.contract
        case .trades: tradesSlotsByContractId[contractId]?.contract
        }
        let error = message.map { message in
            contract.flatMap { code == 200 ? BrokerError.unknownSymbol($0.displayLabel) : nil } ?? .gatewayError(code: code, message: message)
        }
        switch line {
        case .quote:
            quoteRefusals[contractId] = quoteSlotsByContractId[contractId] == nil ? nil : error
        case .book:
            guard let slot = bookSlotsByContractId[contractId], slot.isSubscribedOnWire else { return }
            bookSlotsByContractId[contractId]?.isRefused = error != nil
            if let error, booksByContractId[contractId]?.isReady != true {
                booksByContractId[contractId] = .refused(error)
            }
            guard error != nil else { return }
            if slot.pendingUnsubscribeOnFirstRows {
                giveBackPendingBook(slot.contract)
            } else if !isBookNeededNow(contractId: contractId) {
                reconcileBooks()
            }
        case .trades:
            guard tradesSlotsByContractId[contractId] != nil else { return }
            // It is asked for again when somebody opens the trades anew.
            tradesSlotsByContractId[contractId]?.isRefused = error != nil
            seriesStore.setTradesRefusal(error, forContractId: contractId)
        }
    }

    /// Why IBKR sends no price of this instrument at the moment, in its words.
    public func quoteRefusal(contractId: String) -> BrokerError? { quoteRefusals[contractId] }

    /// Ends a book nobody needs any more, now that the Gateway accepts the end of it.
    private func giveBackPendingBook(_ contract: Contract, reconciles: Bool = true) {
        bookSlotsByContractId.removeValue(forKey: contract.id)?.graceTask?.cancel()
        contractIdsWithoutLine[.book]?.remove(contract.id)
        launchLineOperation(.book, of: contract.id) { [broker] in
            await broker.unsubscribeDepth(contract)
        }
        guard reconciles else { return }
        // Freeing a depth slot may allow a queued winning book to subscribe immediately.
        reconcileBooks()
        notifyChanged()
    }

    /// A surface has just opened something that waits for a line: the broker is asked for it once more, by a reader that leaves again.
    private func claimLines(for opened: Set<MarketNeed>, isOrder: Bool) {
        for need in opened {
            guard case .quote(let contract) = need, isWithoutLine(.quote, contract.id) else { continue }
            let role: MarketQuoteRole = isOrder ? .order : .foreground
            launchLineOperation(.quote, of: contract.id) { [broker] in
                await broker.subscribeQuotes([contract], for: role.readerRole)
                await broker.unsubscribeQuotes([contract], for: role.readerRole)
            }
        }
    }

    // MARK: - Declarative Surface Needs (`setNeeds`, `release`)

    /// Declares the complete set of `MarketNeed`s currently required by `surface`.
    public func setNeeds(_ needs: Set<MarketNeed>, for surface: MarketSurface) {
        let previous = needsBySurface[surface] ?? []
        if previous == needs {
            return
        }

        if needs.isEmpty {
            needsBySurface.removeValue(forKey: surface)
            bookOrderBySurfaceAndContract.removeValue(forKey: surface)
            tradesOrderBySurfaceAndContract.removeValue(forKey: surface)
        } else {
            needsBySurface[surface] = needs
            updateRequestOrdering(for: surface, newNeeds: needs)
        }

        for need in needs {
            registerContractFromNeed(need)
        }
        noteFirstPricesWanted(needs.subtracting(previous))

        guard isStarted else { return }
        askingSurface = surface.rawValue
        defer { askingSurface = nil }
        reconcileAllNeeds(forceAfterReconnect: false)
        claimLines(for: needs.subtracting(previous), isOrder: surface == .orderWindow)
    }

    /// Releases all `MarketNeed`s held by `surface` (for example when `surface` is hidden or closed).
    public func release(_ surface: MarketSurface) {
        guard needsBySurface.removeValue(forKey: surface) != nil else {
            return
        }
        linePlan.order[surface] = nil
        bookOrderBySurfaceAndContract.removeValue(forKey: surface)
        tradesOrderBySurfaceAndContract.removeValue(forKey: surface)

        guard isStarted else { return }
        askingSurface = surface.rawValue
        defer { askingSurface = nil }
        reconcileAllNeeds(forceAfterReconnect: false)
    }

    /// Current needs declared for `surface`.
    public func needs(for surface: MarketSurface) -> Set<MarketNeed> {
        needsBySurface[surface] ?? []
    }

    /// Surfaces that currently hold at least one `MarketNeed`.
    public var activeSurfaces: Set<MarketSurface> {
        Set(needsBySurface.keys)
    }

    // MARK: - Synchronous Readers (Never Wait, Start Nothing)

    public func facts(_ symbol: String) -> MarketReading<ContractMetadata> {
        symbolDirectory.facts(forSymbol: symbol)
    }

    public func facts(_ contract: Contract) -> MarketReading<ContractMetadata> {
        symbolDirectory.facts(for: contract)
    }

    public func contract(_ symbol: String) -> MarketReading<Contract> {
        symbolDirectory.contract(forSymbol: symbol)
    }

    public func contract(id: String) -> MarketReading<Contract> {
        symbolDirectory.contract(id: id)
    }

    public func knownContract(_ symbol: String) -> Contract? {
        symbolDirectory.knownContract(forSymbol: symbol)
    }

    public func knownContract(id: String) -> Contract? {
        symbolDirectory.knownContract(id: id)
    }

    public func quote(_ contract: Contract) -> MarketReading<Quote> {
        quote(contractId: contract.id)
    }

    public func quote(contractId: String) -> MarketReading<Quote> {
        guard let reading = quotesByContractId[contractId] else {
            if let refusal = quoteRefusals[contractId] { return .refused(refusal) }
            return isWithoutLine(.quote, contractId) ? .refused(.gatewayError(code: Self.quoteLimitErrorCode, message: "No market data line is free.")) : .waiting
        }
        if case .ready(let q, let asOf) = reading { return .ready(marked(q, contractId: contractId), asOf: asOf) }
        return reading
    }

    public func quote(symbol: String) -> MarketReading<Quote> {
        switch symbolDirectory.contract(forSymbol: symbol) {
        case .ready(let c, _):
            return quote(contractId: c.id)
        case .refused(let err):
            return .refused(err)
        case .waiting:
            // Also check canonical stock/etf/index IDs in case a quote arrived by contract before metadata was queried.
            let norm = SymbolDirectory.normalizeSymbol(symbol)
            for prefix in ["stock", "etf", "index"] {
                let candidateId = "\(prefix):\(norm)"
                if let found = quotesByContractId[candidateId] {
                    if case .ready(let q, let asOf) = found { return .ready(marked(q, contractId: candidateId), asOf: asOf) }
                    return found
                }
            }
            return .waiting
        }
    }

    public func greeks(_ contract: Contract) -> MarketReading<OptionGreeks> {
        greeks(contractId: contract.id)
    }

    public func greeks(contractId: String) -> MarketReading<OptionGreeks> {
        greeksByContractId[contractId] ?? .waiting
    }

    public func book(_ contract: Contract) -> MarketReading<OrderBookSnapshot> {
        if contract.kind == .index {
            return .refused(.gatewayError(code: 321, message: OrderBookLimitation.indexHasNoOrderBook.note))
        }
        return book(contractId: contract.id)
    }

    public func book(contractId: String) -> MarketReading<OrderBookSnapshot> {
        booksByContractId[contractId] ?? .waiting
    }

    public func trades(_ contract: Contract) -> MarketReading<[TradePrint]> {
        if contract.kind == .index {
            return .refused(.gatewayError(code: 321, message: "An index has no trades stream."))
        }
        return trades(contractId: contract.id)
    }

    public func trades(contractId: String) -> MarketReading<[TradePrint]> {
        seriesStore.tradesReading(forContractId: contractId)
    }

    public func bars(_ key: MarketBarSeriesKey) -> MarketReading<[Bar]> {
        seriesStore.reading(for: key)
    }

    public func bars(
        _ contract: Contract,
        interval: BarInterval,
        extendedHours: Bool = false,
        live: Bool = false,
        tradeDate: TradeDate? = nil
    ) -> MarketReading<[Bar]> {
        seriesStore.reading(
            for: MarketBarSeriesKey(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours,
                isLive: live,
                tradeDate: tradeDate
            )
        )
    }

    public func volumeByPrice(
        _ contract: Contract,
        regularHoursOnly: Bool = false
    ) -> MarketReading<[VolumePriceBucket]> {
        volumeByPriceReadings[VolumeByPriceKey(contractId: contract.id, regularHoursOnly: regularHoursOnly)] ?? .waiting
    }

    public func pastSessions(_ contract: Contract) -> MarketReading<[HistoricalDaySchedule]> {
        pastSessionsReadings[contract.id] ?? .waiting
    }

    public func volatility(
        _ contract: Contract,
        kind: MarketVolatilityKind = .implied
    ) -> MarketReading<[MarketVolatilitySample]> {
        volatilityReadings[VolatilityKey(contractId: contract.id, kind: kind)] ?? .waiting
    }

    public func expirations(_ underlying: String) -> MarketReading<[OptionExpirationSpec]> {
        expirationsReadings[SymbolDirectory.normalizeSymbol(underlying)] ?? .waiting
    }

    public func expirations(_ contract: Contract) -> MarketReading<[OptionExpirationSpec]> {
        expirations(contract.symbol)
    }

    public func chain(_ underlying: String, expiry: String) -> MarketReading<OptionChainSnapshot> {
        let key = OptionChainKey(
            symbol: SymbolDirectory.normalizeSymbol(underlying),
            expiry: MarketNeed.cleanExpiry(expiry)
        )
        return chainReadings[key] ?? .waiting
    }

    public func chain(_ contract: Contract, expiry: String) -> MarketReading<OptionChainSnapshot> {
        chain(contract.symbol, expiry: expiry)
    }

    public func headlines(_ symbol: String? = nil) -> MarketReading<[NewsHeadline]> {
        let key = symbol.map(SymbolDirectory.normalizeSymbol)
        return headlinesReadings[key] ?? .waiting
    }

    public func scan(_ code: String) -> MarketReading<[ScannerRow]> {
        scanReadings[MarketNeed.cleanCode(code)] ?? .waiting
    }

    public func scannerDescriptors() -> MarketReading<[ScannerDescriptor]> {
        scannerDescriptorsReading
    }

    public func newsProviders() -> MarketReading<[NewsProvider]> {
        newsProvidersReading
    }

    /// Pure non-triggering inspection of symbol search state for `rawQuery`.
    public func searchReading(_ rawQuery: String) -> MarketReading<[SymbolSearchMatch]> {
        let normalized = SymbolSearchMatch.normalizeQuery(rawQuery)
        if normalized.isEmpty {
            return .ready([], asOf: clock.now)
        }
        return searchReadingsByQuery[normalized.uppercased()] ?? .waiting
    }

    /// Pure non-triggering inspection of a cached news article.
    public func articleReading(_ key: MarketArticleKey) -> MarketReading<NewsArticleBody> {
        articleReadings[key] ?? .waiting
    }

    // MARK: - On-Demand Non-Blocking Questions (`loadOlder`, `search`, `article`, `optionModel`)

    /// True only after a whole, non-empty, non-error broker answer covering at least one normal trading day on the current trade date
    /// returned zero bars outside regular hours for this index contract.
    public func isProvenRegularHoursOnly(_ contract: Contract) -> Bool {
        guard contract.kind == .index else { return false }
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        if case .regularHoursOnly(let day) = indexExtendedHoursByContractId[contract.id], day == today {
            return true
        }
        return false
    }

    /// Permanent refusal received while paging older bars for `key`, if any.
    public func olderBarRefusal(for key: MarketBarSeriesKey) -> BrokerError? {
        seriesStore.olderRefusal(for: key)
    }

    /// Requests `count` historical bars older than the earliest currently loaded bar of `key` (`PLAN.md` T27).
    public func loadOlder(_ key: MarketBarSeriesKey, count: Int = 120) {
        guard isStarted,
              !inFlightLoadOlderKeys.contains(key),
              !seriesStore.hasReachedEarliestHistory(for: key),
              seriesStore.olderRefusal(for: key) == nil,
              let earliest = seriesStore.earliestBar(for: key) else {
            return
        }

        let baseGenKey = Self.barsGenKey(for: key)
        let seriesGenerationAtStart = currentGenerationByKey[baseGenKey] ?? 0
        let loadGenKey = "older|\(baseGenKey)"
        inFlightLoadOlderKeys.insert(key)

        launchGenerationGuardedOperation(key: loadGenKey, attention: BrokerAttention(rankOfBars(key))) { [weak self] isCurrent in
            await self?.bringOlderBars(before: earliest, for: key, count: max(1, count)) { [weak self] in
                isCurrent() && (self?.currentGenerationByKey[baseGenKey] ?? 0) == seriesGenerationAtStart
            }
            self?.inFlightLoadOlderKeys.remove(key)
        }
    }

    /// Convenience overload of `loadOlder` taking `Contract` and series flags directly.
    public func loadOlder(
        _ contract: Contract,
        interval: BarInterval,
        extendedHours: Bool = false,
        live: Bool = false,
        count: Int = 120
    ) {
        loadOlder(
            MarketBarSeriesKey(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours,
                isLive: live
            ),
            count: count
        )
    }

    /// Requests symbol search matches for `rawQuery`, throttled to at most one question per second with newest-text-wins (`PLAN.md` T27).
    @discardableResult
    public func search(_ rawQuery: String) -> MarketReading<[SymbolSearchMatch]> {
        let normalized = SymbolSearchMatch.normalizeQuery(rawQuery)
        let now = clock.now
        guard !normalized.isEmpty else {
            pendingSearchQuery = nil
            guard keptSearches.isEmpty else { return .ready([], asOf: now) }
            searchThrottleTask?.cancel()
            searchThrottleTask = nil
            return .ready([], asOf: now)
        }

        let queryKey = normalized.uppercased()
        if let existing = searchReadingsByQuery[queryKey], existing.isReady {
            return existing
        }

        guard isStarted else {
            return searchReadingsByQuery[queryKey] ?? .waiting
        }

        if inFlightSearchQueryKey == queryKey {
            if pendingSearchQuery?.key == queryKey {
                pendingSearchQuery = nil
            }
            return .waiting
        }

        let spacing = configuration.searchSpacingSeconds
        let canDispatchImmediately: Bool
        if spacing <= 0 {
            canDispatchImmediately = true
        } else if let lastAt = lastSearchDispatchedAt {
            canDispatchImmediately = (now.timeIntervalSince(lastAt) + 1e-5 >= spacing) && (searchThrottleTask == nil)
        } else {
            canDispatchImmediately = (searchThrottleTask == nil)
        }

        searchReadingsByQuery[queryKey] = .waiting

        if canDispatchImmediately {
            lastSearchDispatchedAt = now
            pendingSearchQuery = nil
            dispatchSearch(normalizedQuery: normalized, queryKey: queryKey)
        } else {
            pendingSearchQuery = (normalized: normalized, key: queryKey)
            askNextSearchInTime()
        }

        return searchReadingsByQuery[queryKey] ?? .waiting
    }

    /// The next question a second after the last one: first those that are kept, then the newest text.
    private func askNextSearchInTime() {
        guard searchThrottleTask == nil else { return }
        let deadline = (lastSearchDispatchedAt ?? clock.now).addingTimeInterval(configuration.searchSpacingSeconds)
        let clock = self.clock
        searchThrottleTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.isStarted else { return }
            self.searchThrottleTask = nil
            let next: (normalized: String, key: String)
            if !self.keptSearches.isEmpty {
                next = self.keptSearches.removeFirst()
            } else if let newest = self.pendingSearchQuery {
                self.pendingSearchQuery = nil
                next = newest
            } else {
                return
            }
            self.lastSearchDispatchedAt = self.clock.now
            self.dispatchSearch(normalizedQuery: next.normalized, queryKey: next.key)
            if !self.keptSearches.isEmpty || self.pendingSearchQuery != nil { self.askNextSearchInTime() }
        }
    }

    /// The same question, but a newer text does not take its place: it is asked in its turn (`A102`).
    func searchInTurn(_ rawQuery: String) {
        let normalized = SymbolSearchMatch.normalizeQuery(rawQuery)
        let key = normalized.uppercased()
        guard isStarted, !normalized.isEmpty, searchReadingsByQuery[key]?.isReady != true, inFlightSearchQueryKey != key,
              !keptSearches.contains(where: { $0.key == key }) else { return }
        if pendingSearchQuery?.key == key { pendingSearchQuery = nil }
        searchReadingsByQuery[key] = .waiting
        keptSearches.append((normalized: normalized, key: key))
        askNextSearchInTime()
    }

    /// Nobody waits for the kept questions any more.
    func forgetSearchesInTurn() { keptSearches = [] }

    /// Requests the full body of a news story (`PLAN.md` T27).
    @discardableResult
    public func article(_ key: MarketArticleKey) -> MarketReading<NewsArticleBody> {
        if let existing = articleReadings[key], existing.isReady {
            return existing
        }
        guard isStarted else {
            return articleReadings[key] ?? .waiting
        }
        guard !inFlightArticleKeys.contains(key) else {
            return articleReadings[key] ?? .waiting
        }

        articleReadings[key] = .waiting
        inFlightArticleKeys.insert(key)
        let genKey = "article|\(key.providerCode)|\(key.articleId)"

        launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
            do {
                let body = try await broker.newsArticle(
                    providerCode: key.providerCode,
                    articleId: key.articleId
                )
                guard let self else { return }
                self.inFlightArticleKeys.remove(key)
                guard isCurrent() else { return }
                self.articleReadings[key] = .ready(body, asOf: self.clock.now)
                self.notifyChanged()
            } catch {
                guard let self else { return }
                self.inFlightArticleKeys.remove(key)
                guard isCurrent() else { return }
                self.didNotCome(error)
                self.articleReadings[key] = .refused(Self.asBrokerError(error))
                self.notifyChanged()
            }
        }

        return articleReadings[key] ?? .waiting
    }

    @discardableResult
    public func article(providerCode: String, articleId: String) -> MarketReading<NewsArticleBody> {
        article(MarketArticleKey(providerCode: providerCode, articleId: articleId))
    }

    @discardableResult
    public func article(_ headline: NewsHeadline) -> MarketReading<NewsArticleBody> {
        article(MarketArticleKey(headline: headline))
    }

    /// Requests an option model price or implied volatility calculation from the broker (`calculateOptionModel`).
    @discardableResult
    public func optionModel(
        contract: Contract,
        optionPrice: Double? = nil,
        impliedVol: Double? = nil,
        spot: Double
    ) -> MarketReading<OptionModelQuote> {
        let key = MarketOptionModelKey(
            contract: contract,
            optionPrice: optionPrice,
            impliedVol: impliedVol,
            spot: spot
        )
        if let existing = optionModelReadings[key], existing.isReady {
            return existing
        }
        guard isStarted, !inFlightOptionModelKeys.contains(key) else {
            return optionModelReadings[key] ?? .waiting
        }

        optionModelReadings[key] = .waiting
        inFlightOptionModelKeys.insert(key)
        let resolvedContract = symbolDirectory.knownContract(id: contract.id) ?? contract
        let genKey = "optModel|\(contract.id)|\(key.optionPriceBits ?? 0)|\(key.impliedVolBits ?? 0)|\(key.spotBits)"

        launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
            do {
                let model = try await broker.calculateOptionModel(
                    contract: resolvedContract,
                    optionPrice: optionPrice,
                    impliedVol: impliedVol,
                    spot: spot
                )
                guard let self else { return }
                self.inFlightOptionModelKeys.remove(key)
                // Forgotten on its way: nobody would take it out again (`JN4-L8`).
                guard isCurrent(), self.optionModelReadings[key] != nil else { return }
                self.optionModelReadings[key] = .ready(model, asOf: self.clock.now)
                self.notifyChanged()
            } catch {
                guard let self else { return }
                self.inFlightOptionModelKeys.remove(key)
                guard isCurrent(), self.optionModelReadings[key] != nil else { return }
                self.didNotCome(error)
                self.optionModelReadings[key] = .refused(Self.asBrokerError(error))
                self.notifyChanged()
            }
        }

        return optionModelReadings[key] ?? .waiting
    }

    // MARK: - Deterministic Settled Barrier (`settled()`)

    /// Suspends until all in-flight broker/disk operations and queued broker events have completed (`PLAN.md` T27).
    public func settled() async {
        // Yield first so any tasks woken on `TestClock` immediately before `settled()` enter their preamble.
        await Task.yield()

        while true {
            while !isAtRest {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if isAtRest {
                        continuation.resume()
                    } else {
                        settledWaiters.append(continuation)
                    }
                }
            }

            if let eventFlushHook {
                await eventFlushHook()
            } else {
                await drainDirectEventStreamTurns()
            }

            await Task.yield()
            if isAtRest && !isProcessingDirectEvent {
                break
            }
        }
    }

    private func drainDirectEventStreamTurns(cycles: Int = 8) async {
        guard eventStreamTask != nil else { return }
        let isCaughtUp = markDirectEvents()
        await KeelStore.wait(until: isCaughtUp)
        let maxTotalTurns = max(cycles * 4, 32)
        var idleTurns = 0
        var totalTurns = 0
        while idleTurns < cycles, !Task.isCancelled {
            let countBefore = directProcessedEventCount
            await Task.yield()
            totalTurns += 1
            if isProcessingDirectEvent || directProcessedEventCount != countBefore || !hasReadDirectEvents() {
                idleTurns = 0
                if totalTurns >= maxTotalTurns, !isProcessingDirectEvent, isCaughtUp() {
                    break
                }
            } else {
                idleTurns += 1
            }
        }
    }

    // MARK: - Internal Need Reconciliation

    private func reconcileAllNeeds(forceAfterReconnect: Bool) {
        reconcileFacts()
        // The broker keeps the readers of quotes, books and tapes over an outage and opens their lines again: they are asked for once.
        reconcileQuotes()
        reconcileBooks()
        reconcileTrades()
        reconcileBars(forceAfterReconnect: forceAfterReconnect)
        reconcileVolumeByPrice(forceAfterReconnect: forceAfterReconnect)
        reconcilePastSessions(forceAfterReconnect: forceAfterReconnect)
        reconcileVolatility(forceAfterReconnect: forceAfterReconnect)
        reconcileExpirations(forceAfterReconnect: forceAfterReconnect)
        reconcileChains(forceAfterReconnect: forceAfterReconnect)
        reconcileHeadlines(forceAfterReconnect: forceAfterReconnect)
        reconcileScans(forceAfterReconnect: forceAfterReconnect)
        reconcileScannerDescriptors(forceAfterReconnect: forceAfterReconnect)
        reconcileNewsProviders(forceAfterReconnect: forceAfterReconnect)
        reconcileOpenListings()
    }

    private func handleConnectionLost() {
        endTurns()
        // Cached `.ready(value, asOf)` stays readable. Quotes, books and tapes stay subscribed: the broker opens their lines again.
        let requests = activeTaskByGenerationKey.mapValues(\.task)
        cancelAllInFlightTasks()
        forgetQuestions()
        greeksOfBefore.formUnion(greeksByContractId.keys)
        // The first rows of a book that was left never come over a lost line.
        for slot in bookSlotsByContractId.values where slot.pendingUnsubscribeOnFirstRows { giveBackPendingBook(slot.contract, reconciles: false) }
        inFlightFactsKeys.removeAll()
        inFlightLoadOlderKeys.removeAll()
        growingBars.removeAll()
        seriesStore.clearAllOlderRefusals()
        keepProvenRegularHours()
        inFlightArticleKeys.removeAll()
        inFlightOptionModelKeys.removeAll()
        inFlightSearchQueryKey = nil
        quotesStandStill(quotesByContractId.keys)
        renewReasonsInChains()

        leaveBarsBehind(requests)

        // What nobody reads any more is struck out now: after the outage it would be opened first and ended afterwards (`REH-X24`).
        for (id, slot) in quoteSlotsByContractId where slot.graceTask != nil {
            slot.graceTask?.cancel()
            quoteSlotsByContractId[id]?.graceTask = nil
        }
        for (id, slot) in bookSlotsByContractId where slot.isInGracePeriod {
            slot.graceTask?.cancel()
            bookSlotsByContractId[id]?.graceTask = nil
            bookSlotsByContractId[id]?.isInGracePeriod = false
        }
        for (id, slot) in tradesSlotsByContractId where slot.isInGracePeriod {
            slot.graceTask?.cancel()
            tradesSlotsByContractId[id]?.graceTask = nil
            tradesSlotsByContractId[id]?.isInGracePeriod = false
        }
        guard isStarted else { return }
        reconcileQuotes()
        reconcileBooks()
        reconcileTrades()
    }

    /// What an index does not trade it does not trade behind an outage either, and the question for the gap alone would not prove it anew.
    private func keepProvenRegularHours() {
        indexExtendedHoursByContractId = indexExtendedHoursByContractId.filter {
            if case .regularHoursOnly = $0.value { return true }
            return false
        }
    }

    /// How long a line outlives its last reader. Without a connection there is no line to keep for him.
    private var graceForLines: Double { connectionState.isConnected ? configuration.releaseGraceSeconds : 0 }

    private func handleConnectionRestored() {
        endHistorySilence()
        forgetTakenHistory()
        refusedBars = [:]
        seriesStore.clearAllOlderRefusals()
        keepProvenRegularHours()
        _ = takesHistoryFarmOfNow()
        forgetSeriesThatDoNotRun()
        forgetBooksOfBefore()
        renewReasonsInChains()
        waitForCalm()
        reconcileAllNeeds(forceAfterReconnect: true)
    }

    /// Clears login-scoped market caches (quotes, refusals, news providers, headlines, scans, books, chains)
    /// when IB Gateway signs in to another login, while keeping shared candle history and active surface needs intact.
    public func leaveLogin() {
        quoteRefusals.removeAll()
        contractIdsWithoutLine.removeAll()
        quotesByContractId.removeAll()
        greeksByContractId.removeAll()
        greeksOfBefore.removeAll()
        standstills.contractIds.removeAll()
        standstills.arrivedFrozenContractIds.removeAll()
        standstills.isDataTaken = false
        standstills.brokenFarms.removeAll()
        newsProvidersReading = .waiting
        isNewsProvidersLeased = false
        newsProvidersLeaseGraceTask?.cancel()
        newsProvidersLeaseGraceTask = nil
        cancelGenerationTask(for: "newsProviders")
        booksByContractId.removeAll()
        for id in bookSlotsByContractId.keys {
            bookSlotsByContractId[id]?.isRefused = false
            bookSlotsByContractId[id]?.hasReceivedFirstRows = false
        }
        for id in tradesSlotsByContractId.keys {
            tradesSlotsByContractId[id]?.isRefused = false
            seriesStore.setTradesRefusal(nil, forContractId: id)
        }
        headlinesReadings.removeAll()
        scanReadings.removeAll()
        articleReadings.removeAll()
        optionModelReadings.removeAll()
        chainReadings.removeAll()
        feesAsked.removeAll()
        notifyChanged()
    }

    // MARK: 1. Facts (`once a trade date` + `contracts.json` & `market-rules.json`)

    func reconcileFactsAgain() { reconcileFacts() }

    private func reconcileFacts() {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        var requestedSymbols: Set<String> = []
        var requestedContracts: [String: Contract] = [:]

        for needs in needsBySurface.values {
            for need in needs {
                switch need {
                case .facts(let rawSym):
                    let norm = SymbolDirectory.normalizeSymbol(rawSym)
                    if !norm.isEmpty {
                        requestedSymbols.insert(norm)
                    }
                case .contractFacts(let c):
                    requestedContracts[c.id] = symbolDirectory.knownContract(id: c.id) ?? c
                default:
                    break
                }
            }
        }

        let showingFee = symbolsShowingFee
        for sym in requestedSymbols {
            let factsKey = SymbolDirectory.symbolFactsKey(for: sym)
            let showsFee = showingFee.contains(sym)
            guard !inFlightFactsKeys.contains(factsKey),
                  !waitsToAskAgain("facts|\(factsKey)"),
                  symbolDirectory.shouldFetchFacts(
                    forKey: factsKey, currentTradeDate: today, now: clock.now, showsFee: showsFee, wasFeeAsked: feesAsked[factsKey] == today
                  ) else {
                if symbolDirectory.isAnswerOpen(forKey: factsKey, showsFee: showsFee) { askLaterForOpenFacts() }
                continue
            }
            switch symbolDirectory.makeMetadataProbeContract(forSymbol: sym) {
            case .failure(let err):
                symbolDirectory.storeFactsFailure(
                    err,
                    forFactsKey: factsKey,
                    requestedSymbol: sym,
                    preserveReadyOnDisconnect: !connectionState.isConnected
                )
                notifyChanged()
            case .success(let probe):
                fetchFacts(probeContract: probe, factsKey: factsKey, requestedSymbol: sym)
            }
        }

        for (cid, contract) in requestedContracts {
            let factsKey = SymbolDirectory.contractIdFactsKey(cid)
            let showsFee = contract.kind != .option && showingFee.contains(contract.symbol)
            guard !inFlightFactsKeys.contains(factsKey),
                  !waitsToAskAgain("facts|\(factsKey)"),
                  symbolDirectory.shouldFetchFacts(
                    forKey: factsKey, currentTradeDate: today, now: clock.now, showsFee: showsFee, wasFeeAsked: feesAsked[factsKey] == today
                  ) else {
                if symbolDirectory.isAnswerOpen(forKey: factsKey, showsFee: showsFee) { askLaterForOpenFacts() }
                continue
            }
            fetchFacts(
                probeContract: contract,
                factsKey: factsKey,
                requestedSymbol: contract.kind == .option ? nil : contract.symbol
            )
        }
    }

    private func fetchFacts(
        probeContract: Contract,
        factsKey: String,
        requestedSymbol: String?
    ) {
        inFlightFactsKeys.insert(factsKey)
        let genKey = "facts|\(factsKey)"

        let pause = pauseBeforeAsking(for: probeContract.id, at: clock.now)
        launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
            do {
                try await self?.waits(pause, nil)
                if pause > 0, self?.needsFacts(symbol: requestedSymbol, contractId: probeContract.id) != true {
                    self?.inFlightFactsKeys.remove(factsKey)
                    if self?.inFlightFactsKeys.isEmpty == true { await self?.keepFacts() }
                    return
                }
                let showsFee = self?.showsFee(symbol: requestedSymbol, of: probeContract) == true
                let metadata = try await BrokerAsker.$wantsBorrowFee.withValue(showsFee) { try await broker.contractMetadata(for: probeContract) }
                guard let self else { return }
                if showsFee { self.feesAsked[factsKey] = SessionSchedule.usEquities.tradeDate(at: self.clock.now) }
                self.questionCame(genKey)
                self.inFlightFactsKeys.remove(factsKey)
                guard isCurrent() else { return }
                let now = self.clock.now
                let toPersist = self.symbolDirectory.storeFacts(
                    metadata,
                    requestedSymbol: requestedSymbol,
                    asOf: now
                )
                self.factsToKeep.contracts.append(CachedContractRecord(
                    contract: toPersist.contractToCache, timeZoneId: metadata.timeZoneId, cachedAt: now, facts: CachedContractFacts(toPersist.facts)
                ))
                self.factsToKeep.rules.append(CachedMarketRuleRecord(rule: toPersist.ruleToCache, cachedAt: now))
                if let quote = self.quote(symbol: metadata.contract.symbol).value { self.takeDividend(of: quote) }
                self.reconcileOpenListings()
                if metadata.areHoursOpen == true { self.askLaterForOpenFacts() }
                if metadata.isBorrowFeeOpen == true, self.showsFee(symbol: requestedSymbol, of: probeContract) {
                    // Its facts were opened while a row of a list was asking for them.
                    if showsFee { self.askLaterForOpenFacts() } else { self.reconcileFacts() }
                }
                if self.inFlightFactsKeys.isEmpty || self.factsToKeep.contracts.count >= 50 { await self.keepFacts() }
                self.notifyChanged()
            } catch {
                guard let self else { return }
                self.inFlightFactsKeys.remove(factsKey)
                guard isCurrent() else { return }
                self.didNotCome(error)
                if self.inFlightFactsKeys.isEmpty { await self.keepFacts() }
                self.symbolDirectory.storeFactsFailure(
                    Self.asBrokerError(error),
                    forFactsKey: factsKey,
                    requestedSymbol: requestedSymbol,
                    preserveReadyOnDisconnect: !self.connectionState.isConnected,
                    at: self.clock.now
                )
                self.questionFailed(genKey, error)
                self.notifyChanged()
            }
        }
    }

    private func showsFee(symbol: String?, of contract: Contract) -> Bool {
        contract.kind != .option && symbolsShowingFee.contains(symbol ?? contract.symbol)
    }

    func addFactsToKeep(_ record: CachedContractRecord) { factsToKeep.contracts.append(record) }

    /// Writes what IB said of contracts since the last time, in one piece: the file is written whole each time (`A74`).
    func keepFacts() async {
        guard !factsToKeep.contracts.isEmpty else { return }
        let (contracts, rules) = factsToKeep
        factsToKeep = ([], [])
        await log.attempt("cache contract") { try await diskStore.cacheContracts(contracts) }
        await log.attempt("cache market rule") { try await diskStore.cacheMarketRules(rules) }
    }

    // MARK: 2. Quotes (`.quote` foreground + `.alertQuote` alert role)

    func reconcileQuotes() {
        defer { takeTurns() }
        let (desired, places) = planQuotes()
        let desiredByContractId = Dictionary(desired.map { ($0.contract.id, $0) }, uniquingKeysWith: { first, _ in first })

        // The broker must have the lines back before it is asked for new ones: else it takes the oldest price's line for them.
        giveBackLinesNobodyReads(toMakeRoomFor: Set(desiredByContractId.keys))
        // Tell places after removing immediately-released slots so they are not transiently ranked as `.left` before unsubscribe.
        tellPlaces(places)
        let room = QueueForLines(after: linesOnTheirWayBack + [placesOnTheirWay].compactMap { $0 }) { [broker] in await broker.expectQuotes($0) }

        // The highest place first: it asks first.
        for desired in desired {
            let cid = desired.contract.id
            var slot = quoteSlotsByContractId[cid] ?? QuoteSlot(
                contract: desired.contract,
                subscribedRole: nil,
                graceTask: nil
            )
            slot.contract = desired.contract
            slot.graceTask?.cancel()
            slot.graceTask = nil
            slot.releaseAt = nil

            let needsSubscribe: Bool
            // The role that is given back when another one takes its place, so that a broker that counts readers loses none.
            var replacedRole: MarketQuoteRole?
            if slot.subscribedRole == nil {
                needsSubscribe = true
            } else if let held = slot.subscribedRole, held != desired.role {
                if broker is any MarketExtendedBroker {
                    needsSubscribe = (held == .alert)
                } else {
                    needsSubscribe = true
                    replacedRole = held
                }
            } else {
                needsSubscribe = false
            }

            slot.subscribedRole = desired.role
            quoteSlotsByContractId[cid] = slot

            if needsSubscribe {
                let targetContract = desired.contract
                let role = desired.role
                // One whose line is just being given back asks when that is done: nobody waits for it.
                if lineOperation(.quote, of: cid) == nil { room.coming.append(cid) }
                launchLineOperation(.quote, of: cid) { [broker, replacedRole] in
                    await room.wait()
                    if let ext = broker as? any MarketExtendedBroker {
                        await ext.subscribeQuotes([targetContract], forRole: role)
                    } else {
                        await broker.subscribeQuotes([targetContract], for: role.readerRole)
                        if let replacedRole {
                            await broker.unsubscribeQuotes([targetContract], for: replacedRole.readerRole)
                        }
                    }
                }
            }
        }

        for cid in Array(quoteSlotsByContractId.keys) where desiredByContractId[cid] == nil {
            guard var slot = quoteSlotsByContractId[cid] else { continue }
            guard slot.graceTask == nil else { continue }
            let grace = graceForLines
            let clock = self.clock
            let deadline = clock.now.addingTimeInterval(grace)
            slot.graceTask = Task { @MainActor [weak self] in
                do {
                    if grace > 0 {
                        try await clock.sleep(until: deadline)
                    }
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                guard !self.isQuoteNeededNow(contractId: cid) else { return }
                self.giveBackLine(of: cid)
            }
            slot.releaseAt = deadline
            quoteSlotsByContractId[cid] = slot
        }
    }

    private func giveBackLine(of cid: String) {
        guard let expiring = quoteSlotsByContractId.removeValue(forKey: cid) else { return }
        firstPricesWantedAt[cid] = nil
        quoteWasReleased?(cid)
        quoteRefusals[cid] = nil
        greeksOfBefore.insert(cid)
        quotesStandStill([cid])
        guard let role = expiring.subscribedRole else { return }
        contractIdsWithoutLine[.quote]?.remove(cid)
        launchLineOperation(.quote, of: cid) { [broker] in
            if let ext = broker as? any MarketExtendedBroker {
                await ext.unsubscribeQuotes([expiring.contract], forRole: role)
            } else {
                await broker.unsubscribeQuotes([expiring.contract], for: role.readerRole)
            }
        }
    }

    /// A line is kept for a moment after its last reader has left, because he often comes back. Where the lines run out, one that
    /// nobody reads must not cost a price on the screen its own: the oldest of them go at once.
    private func giveBackLinesNobodyReads(toMakeRoomFor needed: Set<String>) {
        let held = Set(quoteSlotsByContractId.keys)
        linesOnTheirWayBack = endKeptSeries(quotes: held.union(needed).count)
        let surplus = held.union(needed).count + linesOfCandles - marketDataLinesLimit
        guard surplus > 0 else { return }
        let unread = held.subtracting(needed).sorted {
            (quoteSlotsByContractId[$0]?.releaseAt ?? .distantFuture, $0) < (quoteSlotsByContractId[$1]?.releaseAt ?? .distantFuture, $1)
        }
        linesOnTheirWayBack += unread.prefix(surplus).compactMap { cid in
            quoteSlotsByContractId[cid]?.graceTask?.cancel()
            giveBackLine(of: cid)
            return lineOperation(.quote, of: cid)
        }
    }

    /// A strike in sight for which no line is left does not count: its line goes to one nearer to the money.
    private func isQuoteNeededNow(contractId: String) -> Bool { linePlan.lined.contains(contractId) }

    // MARK: 3. Order Books (`<= 3` limit, oldest loses slot with reason, cancel only after first rows)

    private func reconcileBooks() {
        var neededByContractId: [String: (contract: Contract, rows: Int, newestOrder: UInt64)] = [:]

        for (surface, needs) in needsBySurface {
            for need in needs {
                guard case .book(let rawContract, let rows) = need else { continue }
                let contract = symbolDirectory.knownContract(id: rawContract.id) ?? rawContract
                if contract.kind == .index {
                    booksByContractId[contract.id] = .refused(
                        .gatewayError(code: 321, message: OrderBookLimitation.indexHasNoOrderBook.note)
                    )
                    continue
                }
                let surfaceOrder = bookOrderBySurfaceAndContract[surface]?[contract.id] ?? 0
                if let existing = neededByContractId[contract.id] {
                    neededByContractId[contract.id] = (
                        contract: contract,
                        rows: max(existing.rows, max(1, rows)),
                        newestOrder: max(existing.newestOrder, surfaceOrder)
                    )
                } else {
                    neededByContractId[contract.id] = (
                        contract: contract,
                        rows: max(1, rows),
                        newestOrder: surfaceOrder
                    )
                }
            }
        }

        // Sort needed books from newest surface request to oldest so the last-asking surface wins.
        let rankedNeeded = neededByContractId.values.sorted { lhs, rhs in
            if lhs.newestOrder != rhs.newestOrder {
                return lhs.newestOrder > rhs.newestOrder
            }
            return lhs.contract.id < rhs.contract.id
        }

        let maxBooks = configuration.maxActiveBooks
        let winners = Array(rankedNeeded.prefix(maxBooks))
        let evicted = Array(rankedNeeded.dropFirst(maxBooks))
        let winningIds = Set(winners.map { $0.contract.id })
        let evictedIds = Set(evicted.map { $0.contract.id })

        var didMutateReadings = false

        // 1. Mark evicted books refused with explicit reason and release their wire slots (honoring first-rows rule).
        let refusal = BrokerError.gatewayError(
            code: Self.bookLimitErrorCode,
            message: Self.bookLimitRefusalMessage
        )
        for item in evicted {
            let cid = item.contract.id
            if booksByContractId[cid] != .refused(refusal) {
                booksByContractId[cid] = .refused(refusal)
                didMutateReadings = true
            }
            if var slot = bookSlotsByContractId[cid] {
                slot.graceTask?.cancel()
                slot.graceTask = nil
                slot.isInGracePeriod = false
                releaseWireBookSlot(&slot, contractId: cid)
                if slot.isSubscribedOnWire {
                    bookSlotsByContractId[cid] = slot
                } else {
                    bookSlotsByContractId.removeValue(forKey: cid)
                }
            }
        }

        // 2. Handle unneeded books: if a new winner needs a wire slot and all 3 wire slots are full,
        //    reclaim unneeded grace-period books immediately before any winner is blocked.
        let unneededIds = bookSlotsByContractId.keys.filter { !winningIds.contains($0) && !evictedIds.contains($0) }
        var wireCount = bookSlotsByContractId.values.reduce(0) { $0 + ($1.isSubscribedOnWire ? 1 : 0) }
        let unsubscribedWinnerCount = winners.reduce(0) { count, item in
            let activeOnWire = bookSlotsByContractId[item.contract.id]?.isSubscribedOnWire == true
                && bookSlotsByContractId[item.contract.id]?.pendingUnsubscribeOnFirstRows == false
            return count + (activeOnWire ? 0 : 1)
        }

        for cid in unneededIds.sorted() {
            guard var slot = bookSlotsByContractId[cid] else { continue }
            let mustReclaimImmediately = (wireCount + unsubscribedWinnerCount > maxBooks || slot.isRefused || graceForLines == 0)
                && slot.isSubscribedOnWire
                && !slot.pendingUnsubscribeOnFirstRows
            if mustReclaimImmediately {
                slot.graceTask?.cancel()
                slot.graceTask = nil
                slot.isInGracePeriod = false
                let wasOnWire = slot.isSubscribedOnWire
                releaseWireBookSlot(&slot, contractId: cid)
                if wasOnWire && !slot.isSubscribedOnWire {
                    wireCount -= 1
                }
                if slot.isSubscribedOnWire {
                    bookSlotsByContractId[cid] = slot
                } else {
                    bookSlotsByContractId.removeValue(forKey: cid)
                }
            } else if slot.isSubscribedOnWire && !slot.pendingUnsubscribeOnFirstRows && !slot.isInGracePeriod {
                slot.isInGracePeriod = true
                let grace = graceForLines
                let clock = self.clock
                let deadline = clock.now.addingTimeInterval(grace)
                slot.graceTask = Task { @MainActor [weak self] in
                    do {
                        if grace > 0 {
                            try await clock.sleep(until: deadline)
                        }
                    } catch {
                        return
                    }
                    guard !Task.isCancelled, let self, self.isStarted else { return }
                    guard !self.isBookNeededNow(contractId: cid),
                          var expiring = self.bookSlotsByContractId[cid] else {
                        return
                    }
                    expiring.graceTask = nil
                    expiring.isInGracePeriod = false
                    self.releaseWireBookSlot(&expiring, contractId: cid)
                    if expiring.isSubscribedOnWire {
                        self.bookSlotsByContractId[cid] = expiring
                    } else {
                        self.bookSlotsByContractId.removeValue(forKey: cid)
                        self.reconcileBooks()
                    }
                }
                bookSlotsByContractId[cid] = slot
            }
        }

        // 3. Activate winners up to available wire capacity (`<= maxBooks`).
        wireCount = bookSlotsByContractId.values.reduce(0) { $0 + ($1.isSubscribedOnWire ? 1 : 0) }
        for winner in winners {
            let cid = winner.contract.id
            var slot = bookSlotsByContractId[cid] ?? BookSlot(
                contract: winner.contract,
                requestedRows: winner.rows,
                isSubscribedOnWire: false,
                hasReceivedFirstRows: false,
                pendingUnsubscribeOnFirstRows: false,
                isInGracePeriod: false,
                graceTask: nil
            )
            slot.contract = winner.contract
            slot.requestedRows = max(slot.requestedRows, winner.rows)
            slot.graceTask?.cancel()
            slot.graceTask = nil
            slot.isInGracePeriod = false

            // Clear any earlier 309 eviction refusal now that this contract won a slot again.
            if let existingReading = booksByContractId[cid],
               case .refused = existingReading, !isWithoutLine(.book, cid) {
                booksByContractId[cid] = .waiting
                didMutateReadings = true
            }

            if slot.isSubscribedOnWire && slot.pendingUnsubscribeOnFirstRows {
                // Rescued before first rows arrived: wire subscription is still live!
                slot.pendingUnsubscribeOnFirstRows = false
                slot.pendingSince = nil
                bookSlotsByContractId[cid] = slot
                continue
            }

            if !slot.isSubscribedOnWire {
                if wireCount < maxBooks {
                    wireCount += 1
                    slot.isSubscribedOnWire = true
                    slot.hasReceivedFirstRows = false
                    slot.pendingUnsubscribeOnFirstRows = false
                    slot.isRefused = false
                    slot.pendingSince = nil
                    bookSlotsByContractId[cid] = slot
                    // Nothing kept the rows of the visit before up to date: they are not the book of now (`A82`).
                    if case .ready = booksByContractId[cid] {
                        booksByContractId[cid] = .waiting
                        didMutateReadings = true
                    }

                    let targetContract = slot.contract
                    let targetRows = slot.requestedRows
                    launchLineOperation(.book, of: cid) { [broker] in
                        await broker.subscribeDepth(targetContract, rows: targetRows)
                    }
                } else {
                    // Waiting for a `pendingUnsubscribeOnFirstRows` slot to receive its first rows and close.
                    bookSlotsByContractId[cid] = slot
                }
            } else {
                bookSlotsByContractId[cid] = slot
            }
        }

        if didMutateReadings {
            notifyChanged()
        }
    }

    /// Contracts whose empty book slot is waiting for its first rows (or timeout) so it can be unsubscribed.
    var pendingUnsubscribeBookContractIds: Set<String> {
        Set(bookSlotsByContractId.values.filter(\.pendingUnsubscribeOnFirstRows).map(\.contract.id))
    }

    private func releaseWireBookSlot(_ slot: inout BookSlot, contractId: String) {
        guard slot.isSubscribedOnWire else { return }
        if !connectionState.isConnected || slot.hasReceivedFirstRows || slot.isRefused || isWithoutLine(.book, contractId) {
            slot.isSubscribedOnWire = false
            slot.pendingUnsubscribeOnFirstRows = false
            contractIdsWithoutLine[.book]?.remove(contractId)
            let contractToUnsub = slot.contract
            launchLineOperation(.book, of: contractId) { [broker] in
                await broker.unsubscribeDepth(contractToUnsub)
            }
        } else {
            // IB ignores cancelMktDepth before first rows arrive and keeps the depth slot occupied.
            slot.pendingUnsubscribeOnFirstRows = true
            // A book can stay empty, at night above all: then nothing ends the waiting but the time.
            let since = slot.pendingSince ?? clock.now
            slot.pendingSince = since
            let end = since.addingTimeInterval(configuration.emptyBookSeconds)
            let clock = self.clock
            slot.graceTask?.cancel()
            slot.graceTask = Task { @MainActor [weak self] in
                do { try await clock.sleep(until: end) } catch { return }
                guard !Task.isCancelled, let self, self.isStarted, let slot = self.bookSlotsByContractId[contractId],
                      slot.pendingUnsubscribeOnFirstRows else { return }
                self.giveBackPendingBook(slot.contract)
            }
        }
    }

    private func isBookNeededNow(contractId: String) -> Bool {
        for needs in needsBySurface.values {
            for need in needs {
                if case .book(let c, _) = need, c.id == contractId {
                    return true
                }
            }
        }
        return false
    }

    // MARK: 4. Trades / Time & Sales (`<= 5` limit, oldest loses slot with reason)

    private func reconcileTrades() {
        var neededByContractId: [String: (contract: Contract, newestOrder: UInt64)] = [:]

        for (surface, needs) in needsBySurface {
            for need in needs {
                guard case .trades(let rawContract) = need else { continue }
                let contract = symbolDirectory.knownContract(id: rawContract.id) ?? rawContract
                if contract.kind == .index {
                    seriesStore.setTradesRefusal(
                        .gatewayError(code: 321, message: "An index has no trades stream."),
                        forContractId: contract.id
                    )
                    continue
                }
                let surfaceOrder = tradesOrderBySurfaceAndContract[surface]?[contract.id] ?? 0
                if let existing = neededByContractId[contract.id] {
                    neededByContractId[contract.id] = (
                        contract: contract,
                        newestOrder: max(existing.newestOrder, surfaceOrder)
                    )
                } else {
                    neededByContractId[contract.id] = (
                        contract: contract,
                        newestOrder: surfaceOrder
                    )
                }
            }
        }

        let rankedNeeded = neededByContractId.values.sorted { lhs, rhs in
            if lhs.newestOrder != rhs.newestOrder {
                return lhs.newestOrder > rhs.newestOrder
            }
            return lhs.contract.id < rhs.contract.id
        }

        let maxStreams = configuration.maxActiveTradeStreams
        let winners = Array(rankedNeeded.prefix(maxStreams))
        let evicted = Array(rankedNeeded.dropFirst(maxStreams))
        let winningIds = Set(winners.map { $0.contract.id })
        let evictedIds = Set(evicted.map { $0.contract.id })

        var didMutateReadings = false
        let refusal = BrokerError.gatewayError(
            code: Self.tradesLimitErrorCode,
            message: Self.tradesLimitRefusalMessage
        )

        // 1. Evict overflow streams beyond 5 and explain why in `trades(_:)`.
        for item in evicted {
            let cid = item.contract.id
            if seriesStore.tradesReading(forContractId: cid) != .refused(refusal) {
                seriesStore.setTradesRefusal(refusal, forContractId: cid)
                didMutateReadings = true
            }
            if let slot = tradesSlotsByContractId.removeValue(forKey: cid) {
                slot.graceTask?.cancel()
                if slot.isSubscribedOnWire {
                    contractIdsWithoutLine[.trades]?.remove(cid)
                    let contractToUnsub = slot.contract
                    launchLineOperation(.trades, of: cid) { [broker] in
                        await broker.unsubscribeTimeAndSales(contractToUnsub)
                    }
                }
            }
        }

        // 2. Reclaim unneeded grace-period trade slots if a new winner needs the slot immediately; otherwise 3s grace.
        let unneededIds = tradesSlotsByContractId.keys.filter { !winningIds.contains($0) && !evictedIds.contains($0) }
        var wireCount = tradesSlotsByContractId.values.reduce(0) { $0 + ($1.isSubscribedOnWire ? 1 : 0) }
        let unsubscribedWinnerCount = winners.reduce(0) { count, item in
            count + (tradesSlotsByContractId[item.contract.id]?.isSubscribedOnWire == true ? 0 : 1)
        }

        for cid in unneededIds.sorted() {
            guard var slot = tradesSlotsByContractId[cid] else { continue }
            let mustReclaimImmediately = (wireCount + unsubscribedWinnerCount > maxStreams) && slot.isSubscribedOnWire
            if mustReclaimImmediately {
                slot.graceTask?.cancel()
                tradesSlotsByContractId.removeValue(forKey: cid)
                wireCount -= 1
                contractIdsWithoutLine[.trades]?.remove(cid)
                let contractToUnsub = slot.contract
                launchLineOperation(.trades, of: cid) { [broker] in
                    await broker.unsubscribeTimeAndSales(contractToUnsub)
                }
            } else if slot.isSubscribedOnWire && !slot.isInGracePeriod {
                slot.isInGracePeriod = true
                let grace = slot.isRefused || !connectionState.isConnected ? 0 : configuration.tradesGraceSeconds
                let clock = self.clock
                let deadline = clock.now.addingTimeInterval(grace)
                slot.graceTask = Task { @MainActor [weak self] in
                    do {
                        if grace > 0 {
                            try await clock.sleep(until: deadline)
                        }
                    } catch {
                        return
                    }
                    guard !Task.isCancelled, let self, self.isStarted else { return }
                    guard !self.isTradesNeededNow(contractId: cid),
                          let expiring = self.tradesSlotsByContractId.removeValue(forKey: cid) else {
                        return
                    }
                    guard expiring.isSubscribedOnWire else { return }
                    self.contractIdsWithoutLine[.trades]?.remove(cid)
                    let contractToUnsub = expiring.contract
                    self.launchLineOperation(.trades, of: cid) { [broker = self.broker] in
                        await broker.unsubscribeTimeAndSales(contractToUnsub)
                    }
                }
                tradesSlotsByContractId[cid] = slot
            }
        }

        // 3. Subscribe winning streams.
        for winner in winners {
            let cid = winner.contract.id
            var slot = tradesSlotsByContractId[cid] ?? TradesSlot(
                contract: winner.contract,
                isSubscribedOnWire: false,
                isInGracePeriod: false,
                graceTask: nil
            )
            slot.contract = winner.contract
            slot.graceTask?.cancel()
            slot.graceTask = nil
            slot.isInGracePeriod = false

            if case .refused = seriesStore.tradesReading(forContractId: cid), !isWithoutLine(.trades, cid), !slot.isRefused {
                seriesStore.setTradesRefusal(nil, forContractId: cid)
                didMutateReadings = true
            }

            if !slot.isSubscribedOnWire {
                // IBKR takes one question for the trades of a contract in 15 seconds.
                if let asked = tradesAskedAt[cid], waitForTrades(cid, until: asked.addingTimeInterval(configuration.tradesSpacingSeconds)) {
                    didMutateReadings = true
                    continue
                }
                slot.isSubscribedOnWire = true
                tradesAskedAt[cid] = clock.now
                tradesSlotsByContractId[cid] = slot
                let targetContract = slot.contract
                launchLineOperation(.trades, of: cid) { [broker] in
                    await broker.subscribeTimeAndSales(targetContract)
                }
            } else {
                tradesSlotsByContractId[cid] = slot
            }
        }

        if didMutateReadings {
            notifyChanged()
        }
    }

    /// False when the time has come. Otherwise the stream is asked for at `date`, if somebody still wants it then.
    private func waitForTrades(_ contractId: String, until date: Date) -> Bool {
        guard clock.now < date else { return false }
        guard tradesWaits[contractId] == nil else { return true }
        let clock = self.clock
        tradesWaits[contractId] = Task { @MainActor [weak self] in
            do { try await clock.sleep(until: date) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.tradesWaits[contractId] = nil
            guard self.isStarted, self.connectionState.isConnected else { return }
            self.reconcileTrades()
            self.notifyChanged()
        }
        return true
    }

    /// The trades of `contract` are wanted, and IBKR may be asked for them only in a moment.
    public func isWaitingToAskForTrades(_ contract: Contract) -> Bool {
        tradesWaits[contract.id] != nil && tradesSlotsByContractId[contract.id] == nil && isTradesNeededNow(contractId: contract.id)
    }

    private func isTradesNeededNow(contractId: String) -> Bool {
        for needs in needsBySurface.values {
            for need in needs {
                if case .trades(let c) = need, c.id == contractId {
                    return true
                }
            }
        }
        return false
    }

    // MARK: 5. Bar Series (`.bars`)

    func reconcileBars(forceAfterReconnect: Bool) {
        var desiredByKey: [MarketBarSeriesKey: (key: MarketBarSeriesKey, count: Int)] = [:]

        for needs in needsBySurface.values {
            for need in needs {
                guard case .bars(let rawKey, let explicitCount) = need else { continue }
                let resolvedContract = symbolDirectory.knownContract(id: rawKey.contract.id) ?? rawKey.contract
                let resolvedKey = MarketBarSeriesKey(
                    contract: resolvedContract,
                    interval: rawKey.interval,
                    extendedHours: rawKey.extendedHours,
                    isLive: rawKey.isLive,
                    tradeDate: rawKey.tradeDate
                )
                let wantedCount = max(1, explicitCount ?? configuration.defaultBarCount)
                if let existing = desiredByKey[resolvedKey] {
                    desiredByKey[resolvedKey] = (resolvedKey, max(existing.count, wantedCount))
                } else {
                    desiredByKey[resolvedKey] = (resolvedKey, wantedCount)
                }
            }
        }

        seriesStore.setNeededKeys(Set(desiredByKey.keys))
        rankBarQuestions()

        // Those that run first: another surface that wants the same bars takes them from there (`barsOfRunningSeries`).
        // Among them what is in front.
        let ranks = Dictionary(uniqueKeysWithValues: desiredByKey.keys.map { ($0, rankOfBars($0)) })
        func place(_ key: MarketBarSeriesKey) -> (Int, Int) { (key.isLive ? 0 : 1, ranks[key]?.rawValue ?? 0) }
        let now = clock.now
        for (key, desired) in desiredByKey.sorted(by: { place($0.key) < place($1.key) }) {
            let genKey = Self.barsGenKey(for: key)
            if var existingLease = barLeasesByKey[key] {
                existingLease.key = desired.key
                existingLease.graceTask?.cancel()
                existingLease.graceTask = nil
                let comesBack = existingLease.leftAt != nil
                existingLease.leftAt = nil
                if waitsForCalm(key, rank: ranks[key]) {
                    barLeasesByKey[key] = existingLease
                    continue
                }

                // While a question is on its way, this one joins it: `askForMoreBars` looks whether the answer is enough.
                var needsMoreBars = activeTaskByGenerationKey[genKey] == nil && desired.count > existingLease.requestedCount
                    && seriesStore.cachedBarCount(for: key) < desired.count
                    && !seriesStore.hasReachedEarliestHistory(for: key)
                if needsMoreBars, growsBack(key) {
                    // Only the older ones are missing: what runs goes on.
                    growBack(key, to: desired.count)
                    needsMoreBars = false
                }

                // Given back after a refusal and needed again before the lease ran out.
                let isWaitingForNothing = self.isWaitingForNothing(key)

                // Asked for again while it runs: the broker would count a second reader.
                let endsRunningSeries = existingLease.isLiveSubscribed

                // One that waited after an outage still has its hole.
                let hasHole = heldBars[key]?.brokenAt != nil && seriesStore.reading(for: key).isReady
                let shouldFetch = (forceAfterReconnect || comesBack || hasHole) && !key.isLive
                    && activeTaskByGenerationKey[genKey] == nil && !comesBackWhole(key, count: desired.count)
                    // The outage has ended every running series, also one that somebody asked for while nothing answered. One that was asked
                    // for since then, in the moment before this news, runs already or is on its way.
                    || (key.isLive && (!existingLease.isLiveSubscribed || (forceAfterReconnect && !runsSinceTheOutage(key))))
                    // Opened again while the login has no history: whoever does so does not wait for the end of a long pause.
                    || (comesBack && isTakenElsewhere(key) && activeTaskByGenerationKey[genKey] == nil)
                    || needsMoreBars
                    || isWaitingForNothing

                existingLease.requestedCount = max(existingLease.requestedCount, desired.count)
                if shouldFetch {
                    existingLease.isLiveSubscribed = key.isLive
                }
                barLeasesByKey[key] = existingLease

                if shouldFetch {
                    if endsRunningSeries { stopLiveBars(existingLease.key) }
                    fetchBarSeries(key: desired.key, count: existingLease.requestedCount)
                }
            } else {
                barLeasesByKey[key] = BarLease(
                    key: desired.key,
                    requestedCount: desired.count,
                    isLiveSubscribed: key.isLive,
                    graceTask: nil
                )
                if !comesBackWhole(key, count: desired.count) {
                    let pause = pauseBeforeAsking(for: desired.key.contract.id, at: now)
                    fetchBarSeries(key: desired.key, count: desired.count, after: pause)
                }
            }
        }

        for existingKey in Array(barLeasesByKey.keys) where desiredByKey[existingKey] == nil {
            guard var lease = barLeasesByKey[existingKey], lease.graceTask == nil else { continue }
            let grace = graceOfBars(lease)
            let clock = self.clock
            let deadline = clock.now.addingTimeInterval(grace)
            lease.leftAt = clock.now
            breakBars(existingKey, at: clock.now)
            lease.graceTask = Task { @MainActor [weak self] in
                do {
                    if grace > 0 {
                        try await clock.sleep(until: deadline)
                    }
                    // A replay of today reads what runs.
                    while grace > 0, existingKey.isLive, self?.replayOfToday != nil { try await clock.sleep(seconds: 60) }
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                guard !self.isBarSeriesNeededNow(existingKey),
                      let expiring = self.barLeasesByKey.removeValue(forKey: existingKey) else {
                    return
                }
                if expiring.isLiveSubscribed {
                    self.holdRunningBars(existingKey, until: self.clock.now)
                    self.stopLiveBars(expiring.key)
                }
                self.leaveBarQuestion(existingKey)
            }
            barLeasesByKey[existingKey] = lease
        }
        _ = endKeptSeries()
    }

    /// Whether bars of `key` are on their way: those that are there already may be fewer than a surface asked for.
    func isFetchingBars(_ key: MarketBarSeriesKey) -> Bool {
        activeTaskByGenerationKey[Self.barsGenKey(for: key)] != nil || growingBars.contains(key)
    }

    /// Ends the running series that was asked for last. The request may still be on its way: a stop that overtakes it ends nothing,
    /// and the series would keep its line for good.
    /// A question that was cancelled takes its own reader back; `cancelled` is waited for, or the reader of an alert would be taken too.
    @discardableResult
    func stopLiveBars(_ key: MarketBarSeriesKey, after cancelled: Task<Void, Never>? = nil) -> Task<Void, Never> {
        let request = cancelled ?? activeTaskByGenerationKey[Self.barsGenKey(for: key)]?.task
        let previousStop = stoppingLiveBars[key]?.task
        let line = liveBarLines.removeValue(forKey: key)
        let token = nextInFlightToken
        nextInFlightToken &+= 1
        let end = Task { @MainActor [weak self, broker] in
            defer {
                if let self, self.stoppingLiveBars[key]?.token == token {
                    self.stoppingLiveBars.removeValue(forKey: key)
                }
                self?.roomForStrikesChanged()
            }
            await previousStop?.value
            await request?.value
            // Replaced before it had asked: there is nothing to end, and the broker would take the line from another reader, an alert.
            guard line?.isAsked != false else { return }
            await broker.stopLiveBars(contract: key.contract, interval: key.interval, extendedHours: key.extendedHours)
        }
        stoppingLiveBars[key] = (token, end)
        launchTrackedOperation { await end.value }
        return end
    }

    /// Neither an answer nor a question on its way, though the broker could be asked.
    func isWaitingForNothing(_ key: MarketBarSeriesKey) -> Bool {
        !seriesStore.reading(for: key).isReady
            && seriesStore.reading(for: key).error == nil
            && !isFetchingBars(key)
            && connectionState.isConnected
            && !waitsForHistory(key)
            && !isTakenElsewhere(key)
    }

    func fetchBarSeries(key: MarketBarSeriesKey, count: Int, isTrial: Bool = false, after pause: TimeInterval = 0, isAgain: Bool = false) {
        let genKey = Self.barsGenKey(for: key)
        let room = key.isLive ? linesOnTheirWayBack : []
        let pendingStop = key.isLive ? stoppingLiveBars[key]?.task : nil
        let line = LiveBarLine()
        line.pause = pause
        if key.isLive { liveBarLines[key] = line }
        // Whoever shows the series says how long Keel waits.
        let attention = BrokerAttention(rankOfBars(key)) { [weak self] in Task { @MainActor in self?.waitChanged() } }
        barAttention[key] = attention
        let before = abandonedBars[key]
        launchGenerationGuardedOperation(key: genKey, attention: attention) { [weak self] isCurrent in
            for line in room { await line.value }
            await pendingStop?.value
            // The same question is on its way for somebody who has left: its answer is kept, and only the rest is asked for.
            await before?.value
            do {
                let answer: AnsweredBars?
                do {
                    answer = try await self?.askForBars(key, count: count, isTrial: isTrial, line: line, isCurrent: isCurrent)
                } catch is CancellationError where isCurrent() && !Task.isCancelled {
                    // Somebody else took the question back. Here it is still wanted.
                    await self?.takeBackReader(of: line, key)
                    answer = try await self?.askForBars(key, count: count, isTrial: isTrial, line: line, isCurrent: isCurrent)
                }
                guard let answer, let self, isCurrent() else { return }
                self.seriesStore.storeInitialBars(answer.bars, for: key, asOf: self.clock.now, answeredAt: answer.answeredAt)
                let answered = answer.lacksOlder ? answer.bars.count : max(count, line.count)
                self.holdBars(key, answeredAt: answer.answeredAt, count: answered)
                self.refusedBars[key] = nil
                self.takenHistory.waiting.removeAll { $0.key == key }
                // Whoever is told now finds whether more is on its way.
                self.activeTaskByGenerationKey.removeValue(forKey: genKey)
                self.askForMoreBars(key, than: answered)
                self.notifyChanged()
            } catch {
                guard let self, isCurrent() else { return }
                self.didNotCome(error)
                // Asked while there was no connection, and told so when there is one again: nobody else would ask once more.
                if Self.saysNoConnection(Self.asBrokerError(error)), self.connectionState.isConnected, !isAgain {
                    return self.fetchBarSeries(key: key, count: count, isTrial: isTrial, isAgain: true)
                }
                self.barsDidNotCome(Self.asBrokerError(error), key: key, count: count)
                self.activeTaskByGenerationKey.removeValue(forKey: genKey)
                self.notifyChanged()
            }
        }
    }

    func isBarSeriesNeededNow(_ target: MarketBarSeriesKey) -> Bool {
        for needs in needsBySurface.values {
            for need in needs {
                if case .bars(let key, _) = need, key == target {
                    return true
                }
            }
        }
        return false
    }

    // MARK: 6. Volume by Price, Past Sessions, Volatility, Options, News, Scanners

    func isVolumeByPriceLeased(_ genKey: String) -> Bool {
        volumeByPriceLeases.keys.contains { Self.volumeByPriceGenKey($0.contractId, $0.regularHoursOnly) == genKey }
    }

    /// The questions of the pages, once more (`MarketHub+A96.swift` says which).
    func reconcileQuestions() {
        reconcileVolumeByPrice(forceAfterReconnect: false)
        reconcilePastSessions(forceAfterReconnect: false)
        reconcileVolatility(forceAfterReconnect: false)
        reconcileExpirations(forceAfterReconnect: false)
        reconcileChains(forceAfterReconnect: false)
        reconcileHeadlines(forceAfterReconnect: false)
        if isAskedAgain("newsProviders") { reconcileNewsProviders(forceAfterReconnect: false) }
        if questions.due.contains(where: { $0.hasPrefix("facts|") }) { reconcileFacts() }
    }

    private func reconcileVolumeByPrice(forceAfterReconnect: Bool) {
        var desired: [VolumeByPriceKey: Contract] = [:]
        for needs in needsBySurface.values {
            for need in needs {
                if case .volumeByPrice(let c, let rth) = need {
                    let key = VolumeByPriceKey(contractId: c.id, regularHoursOnly: rth)
                    desired[key] = symbolDirectory.knownContract(id: c.id) ?? c
                }
            }
        }

        for (key, contract) in desired {
            let genKey = Self.volumeByPriceGenKey(key.contractId, key.regularHoursOnly)
            if var lease = volumeByPriceLeases[key] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                volumeByPriceLeases[key] = lease
                if !forceAfterReconnect && !isAskedAgain(genKey) { continue }
            } else {
                volumeByPriceLeases[key] = QueryLease(key: key, parameter: 0, graceTask: nil)
                if let existing = volumeByPriceReadings[key], case .refused = existing {
                    volumeByPriceReadings[key] = .waiting
                }
            }

            // What is renewed waits behind everything else.
            let attention = volumeByPriceReadings[key]?.isReady == true && isAskedAgain(genKey) ? BrokerAttention(.outOfSight) : nil
            let pause = pauseBeforeAsking(for: key.contractId, at: clock.now)
            launchGenerationGuardedOperation(key: genKey, attention: attention) { [weak self, broker] isCurrent in
                do {
                    try await self?.waits(pause, nil)
                    // Its lease goes with it: whoever comes back asks anew.
                    if pause > 0, let self, !self.needsVolumeByPrice(key) {
                        self.volumeByPriceLeases.removeValue(forKey: key)?.graceTask?.cancel()
                        return
                    }
                    try self?.historyMustBeThere()
                    let buckets = try await broker.volumeProfile(
                        contract: contract,
                        regularHoursOnly: key.regularHoursOnly
                    )
                    guard let self, isCurrent() else { return }
                    self.questionCame(genKey)
                    self.volumeByPriceReadings[key] = .ready(buckets, asOf: self.clock.now)
                    self.notifyChanged()
                } catch {
                    guard let self, isCurrent() else { return }
                    self.questionFailed(genKey, error)
                    // An answer that could not be renewed for the moment stays.
                    if self.volumeByPriceReadings[key]?.isReady == true, Self.isForNow(Self.asBrokerError(error)) { return self.didNotCome(error) }
                    self.storeQueryFailure(Self.ofHistory(error), into: \.volumeByPriceReadings, key: key)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &volumeByPriceLeases,
            desiredKeys: Set(desired.keys),
            genKeyPrefix: { "vap|\($0.contractId)|\($0.regularHoursOnly)" }
        )
    }

    private func reconcilePastSessions(forceAfterReconnect: Bool) {
        var desired: [String: (contract: Contract, days: Int)] = [:]
        for needs in needsBySurface.values {
            for need in needs {
                if case .pastSessions(let c, let days) = need {
                    let best = symbolDirectory.knownContract(id: c.id) ?? c
                    let clamped = max(1, days)
                    if let existing = desired[c.id] {
                        desired[c.id] = (best, max(existing.days, clamped))
                    } else {
                        desired[c.id] = (best, clamped)
                    }
                }
            }
        }

        for (cid, item) in desired {
            let genKey = "sched|\(cid)"
            if var lease = pastSessionsLeases[cid] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                let needsWiderRange = item.days > lease.parameter
                lease.parameter = max(lease.parameter, item.days)
                pastSessionsLeases[cid] = lease
                if !forceAfterReconnect && !needsWiderRange && !isAskedAgain(genKey) { continue }
            } else {
                pastSessionsLeases[cid] = QueryLease(key: cid, parameter: item.days, graceTask: nil)
                if let existing = pastSessionsReadings[cid], case .refused = existing {
                    pastSessionsReadings[cid] = .waiting
                }
            }

            let targetContract = item.contract
            let targetDays = pastSessionsLeases[cid]?.parameter ?? item.days
            let pause = pauseBeforeAsking(for: cid, at: clock.now)
            launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
                do {
                    try await self?.waits(pause, nil)
                    if pause > 0, let self, !self.needsPastSessions(ofContract: cid) {
                        self.pastSessionsLeases.removeValue(forKey: cid)?.graceTask?.cancel()
                        return
                    }
                    try self?.historyMustBeThere()
                    let schedules: [HistoricalDaySchedule]
                    if let ext = broker as? any MarketExtendedBroker {
                        schedules = try await ext.tradingSchedule(for: targetContract, lastDays: targetDays)
                    } else if let answered = try? await broker.tradingSchedule(for: targetContract, lastDays: targetDays) {
                        schedules = answered
                    } else {
                        // A broker without past schedules: the days its contract details name.
                        let meta = try await broker.contractMetadata(for: targetContract)
                        guard let self else { return }
                        schedules = Self.extractHistoricalSchedules(
                            from: meta.schedule,
                            lastDays: targetDays,
                            now: self.clock.now
                        )
                    }
                    guard let self, isCurrent() else { return }
                    self.questionCame(genKey)
                    self.pastSessionsReadings[cid] = .ready(schedules, asOf: self.clock.now)
                    self.notifyChanged()
                } catch {
                    guard let self, isCurrent() else { return }
                    self.questionFailed(genKey, error)
                    self.storeQueryFailure(Self.ofHistory(error), into: \.pastSessionsReadings, key: cid)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &pastSessionsLeases,
            desiredKeys: Set(desired.keys),
            genKeyPrefix: { "sched|\($0)" }
        )
    }

    private func reconcileVolatility(forceAfterReconnect: Bool) {
        var desired: [VolatilityKey: (contract: Contract, days: Int)] = [:]
        for needs in needsBySurface.values {
            for need in needs {
                if case .volatility(let c, let kind, let days) = need {
                    let key = VolatilityKey(contractId: c.id, kind: kind)
                    let best = symbolDirectory.knownContract(id: c.id) ?? c
                    let clamped = max(1, days)
                    if let existing = desired[key] {
                        desired[key] = (best, max(existing.days, clamped))
                    } else {
                        desired[key] = (best, clamped)
                    }
                }
            }
        }

        for (key, item) in desired {
            let genKey = "vol|\(key.contractId)|\(key.kind.rawValue)"
            if var lease = volatilityLeases[key] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                let needsWiderRange = item.days > lease.parameter
                lease.parameter = max(lease.parameter, item.days)
                volatilityLeases[key] = lease
                if !forceAfterReconnect && !needsWiderRange && !isAskedAgain(genKey) { continue }
            } else {
                volatilityLeases[key] = QueryLease(key: key, parameter: item.days, graceTask: nil)
                // It changes once a trade date: whoever comes back finds what is there (`A110`).
                if !forceAfterReconnect, case .ready(_, let asOf)? = volatilityReadings[key], volatilityRefusals[genKey] == nil,
                   (volatilityAsked[key] ?? 0) >= item.days,
                   SessionSchedule.usEquities.tradeDate(at: asOf) == SessionSchedule.usEquities.tradeDate(at: clock.now) { continue }
                if let existing = volatilityReadings[key], case .refused = existing {
                    volatilityReadings[key] = .waiting
                }
            }

            let targetContract = item.contract
            let targetDays = volatilityLeases[key]?.parameter ?? item.days
            let pause = pauseBeforeAsking(for: key.contractId, at: clock.now)
            launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
                do {
                    try await self?.waits(pause, nil)
                    if pause > 0, let self, !self.needsVolatility(key) {
                        self.volatilityLeases.removeValue(forKey: key)?.graceTask?.cancel()
                        return
                    }
                    try self?.historyMustBeThere()
                    var samples: [MarketVolatilitySample] = []
                    var missing: BrokerError?
                    if let ext = broker as? any MarketExtendedBroker {
                        samples = try await ext.volatilitySeries(
                            for: targetContract,
                            kind: key.kind,
                            lastDays: targetDays
                        )
                    } else {
                        guard let self else { return }
                        (samples, missing) = try await self.volatilitySamples(for: targetContract, kind: key.kind, lastDays: targetDays)
                    }
                    guard let self, isCurrent() else { return }
                    self.volatilityRefusals[genKey] = missing
                    if let missing {
                        if samples.isEmpty { throw missing }
                        // The figure of the moment stands there, and the days that came before stay.
                        self.questionFailed(genKey, missing)
                        if self.volatilityReadings[key]?.value.map({ $0.count > samples.count }) == true { return self.notifyChanged() }
                    } else {
                        self.questionCame(genKey)
                    }
                    self.volatilityReadings[key] = .ready(samples, asOf: self.clock.now)
                    self.volatilityAsked[key] = targetDays
                    self.notifyChanged()
                } catch {
                    guard let self, isCurrent() else { return }
                    self.volatilityRefusals[genKey] = Self.asBrokerError(error)
                    self.questionFailed(genKey, error)
                    self.storeQueryFailure(Self.ofHistory(error), into: \.volatilityReadings, key: key)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &volatilityLeases,
            desiredKeys: Set(desired.keys),
            genKeyPrefix: { "vol|\($0.contractId)|\($0.kind.rawValue)" }
        )
    }

    private func reconcileExpirations(forceAfterReconnect: Bool) {
        var desiredSymbols: Set<String> = []
        for needs in needsBySurface.values {
            for need in needs {
                if case .expirations(let sym) = need {
                    let norm = SymbolDirectory.normalizeSymbol(sym)
                    if !norm.isEmpty {
                        desiredSymbols.insert(norm)
                    }
                }
            }
        }

        for sym in desiredSymbols {
            let genKey = "exp|\(sym)"
            if var lease = expirationsLeases[sym] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                expirationsLeases[sym] = lease
                if !forceAfterReconnect && !isAskedAgain(genKey) { continue }
            } else {
                expirationsLeases[sym] = QueryLease(key: sym, parameter: 0, graceTask: nil)
                // New expiries come with a new day.
                if !forceAfterReconnect, expirationsReadings[sym]?.value?.isEmpty == false, let came = expirationsCameAt[sym],
                   SessionSchedule.usEquities.tradeDate(at: came) == SessionSchedule.usEquities.tradeDate(at: clock.now) { continue }
                if let existing = expirationsReadings[sym], case .refused = existing {
                    expirationsReadings[sym] = .waiting
                }
            }

            launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
                do {
                    let specs = try await broker.optionExpirations(underlying: sym)
                    guard let self, isCurrent() else { return }
                    self.questionCame(genKey)
                    self.expirationsReadings[sym] = .ready(specs, asOf: self.clock.now)
                    self.expirationsCameAt[sym] = self.clock.now
                    self.notifyChanged()
                } catch {
                    guard let self, isCurrent() else { return }
                    self.questionFailed(genKey, error)
                    self.storeQueryFailure(error, into: \.expirationsReadings, key: sym)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &expirationsLeases,
            desiredKeys: desiredSymbols,
            genKeyPrefix: { "exp|\($0)" }
        )
    }

    private func reconcileChains(forceAfterReconnect: Bool) {
        var desiredKeys: Set<OptionChainKey> = []
        for needs in needsBySurface.values {
            for need in needs {
                if case .chain(let sym, let exp) = need {
                    let normSym = SymbolDirectory.normalizeSymbol(sym)
                    let normExp = MarketNeed.cleanExpiry(exp)
                    if !normSym.isEmpty, !normExp.isEmpty {
                        desiredKeys.insert(OptionChainKey(symbol: normSym, expiry: normExp))
                    }
                }
            }
        }

        // The question for an expiry that was left before its answer came is taken back at once.
        // So are those for its strikes, of which many can still be missing (`A113`).
        for key in chainLeases.keys where !desiredKeys.contains(key) && chainReadings[key]?.value?.chain.isBeingLookedUp ?? true {
            chainLeases.removeValue(forKey: key)?.graceTask?.cancel()
            cancelGenerationTask(for: "chain|\(key.symbol)|\(key.expiry)")
        }

        for key in desiredKeys {
            let genKey = "chain|\(key.symbol)|\(key.expiry)"
            if var lease = chainLeases[key] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                chainLeases[key] = lease
                if !forceAfterReconnect && !isAskedAgain(genKey) { continue }
            } else {
                chainLeases[key] = QueryLease(key: key, parameter: 0, graceTask: nil)
                // The strikes stand there with the time of their prices, and the lines bring the new ones.
                if !forceAfterReconnect, chainReadings[key]?.value != nil, let came = chainsCameAt[key],
                   clock.now.timeIntervalSince(came) < LinePlan.chainIsKept { continue }
                if let existing = chainReadings[key], case .refused = existing {
                    chainReadings[key] = .waiting
                }
            }

            launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
                do {
                    // The first one has every strike there may be, and the last one those that are (`A113`).
                    for try await snap in broker.optionChainUpdates(underlying: key.symbol, expiryId: key.expiry) {
                        guard let self, isCurrent() else { return }
                        self.takeChain(snap, key)
                    }
                    guard let self, isCurrent() else { return }
                    if self.chainReadings[key]?.value?.chain.isBeingLookedUp == false { self.questionCame(genKey) } else {
                        // IBKR did not answer about some strikes. The page stands, and they are asked for again.
                        self.questionFailed(genKey, BrokerError.noAnswerInTime)
                    }
                } catch {
                    guard let self, isCurrent() else { return }
                    self.questionFailed(genKey, error)
                    // What stands there stays: the strikes that are missing are asked for again.
                    if self.chainReadings[key]?.value?.chain.isBeingLookedUp == true, Self.isForNow(Self.asBrokerError(error)) { return }
                    self.storeQueryFailure(error, into: \.chainReadings, key: key)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &chainLeases,
            desiredKeys: desiredKeys,
            genKeyPrefix: { "chain|\($0.symbol)|\($0.expiry)" }
        )
    }

    private func takeChain(_ snap: OptionChainSnapshot, _ key: OptionChainKey) {
        let now = clock.now
        registerOptionChainContracts(from: snap, asOf: now)
        // The figures of a chain are asked for once. What a line of its own keeps up to date is filled in after it.
        let new = snap.standing(since: now)
        chainReadings[key] = .ready(chainReadings[key]?.value.map(new.keepingFigures) ?? new, asOf: now)
        // It is whole: for a while it is shown again without a question.
        chainsCameAt[key] = snap.chain.isBeingLookedUp ? nil : now
        fillChainFromOpenLines(key)
        renewReasonsInChains()
        takeTurns()
        notifyChanged()
    }

    private func reconcileHeadlines(forceAfterReconnect: Bool) {
        var desired: [String?: Int] = [:]
        for needs in needsBySurface.values {
            for need in needs {
                if case .headlines(let sym, let lim) = need {
                    let key = sym.map(SymbolDirectory.normalizeSymbol)
                    let clamped = max(1, lim)
                    desired[key] = max(desired[key] ?? 0, clamped)
                }
            }
        }

        for (key, limit) in desired {
            let genKey = "news|\(key ?? "*ALL*")"
            if var lease = headlinesLeases[key] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                let needsMore = limit > lease.parameter
                lease.parameter = max(lease.parameter, limit)
                headlinesLeases[key] = lease
                if !forceAfterReconnect && !needsMore && !isAskedAgain(genKey) { continue }
            } else {
                headlinesLeases[key] = QueryLease(key: key, parameter: limit, graceTask: nil)
                // Whoever comes back within minutes finds what is there; new ones come by themselves (`A110`).
                if !forceAfterReconnect, case .ready(let items, let asOf)? = headlinesReadings[key], items.count >= limit || (headlinesAsked[key] ?? 0) >= limit,
                   clock.now.timeIntervalSince(asOf) < 300 { continue }
                if let existing = headlinesReadings[key], case .refused = existing {
                    headlinesReadings[key] = .waiting
                }
            }

            let targetLimit = headlinesLeases[key]?.parameter ?? limit
            let pause = key.flatMap { symbolDirectory.knownContract(forSymbol: $0) }.map { pauseBeforeAsking(for: $0.id, at: clock.now) } ?? 0
            launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
                do {
                    try await self?.waits(pause, nil)
                    if pause > 0, let self, !self.needsHeadlines(key) {
                        self.headlinesLeases.removeValue(forKey: key)?.graceTask?.cancel()
                        return
                    }
                    // The headlines of the past hang as well while the farm is away (seen on 2026-12-24).
                    try self?.historyMustBeThere()
                    let items = try await broker.headlines(symbol: key, limit: targetLimit)
                    guard let self, isCurrent() else { return }
                    self.questionCame(genKey)
                    self.headlinesReadings[key] = .ready(items, asOf: self.clock.now)
                    self.headlinesAsked[key] = targetLimit
                    self.notifyChanged()
                } catch {
                    guard let self, isCurrent() else { return }
                    self.questionFailed(genKey, error)
                    self.storeQueryFailure(Self.ofHistory(error), into: \.headlinesReadings, key: key)
                }
            }
        }

        scheduleQueryLeaseGraces(
            leases: &headlinesLeases,
            desiredKeys: Set(desired.keys),
            genKeyPrefix: { "news|\($0 ?? "*ALL*")" }
        )
    }

    private func reconcileScans(forceAfterReconnect: Bool) {
        var desired: [String: Int] = [:]
        for needs in needsBySurface.values {
            for need in needs {
                if case .scan(let code, let lim) = need {
                    let clean = MarketNeed.cleanCode(code)
                    if !clean.isEmpty {
                        desired[clean] = max(desired[clean] ?? 0, max(1, lim))
                    }
                }
            }
        }

        for (code, limit) in desired {
            if var lease = scanLeases[code] {
                lease.graceTask?.cancel()
                lease.graceTask = nil
                let needsMore = limit > lease.parameter
                lease.parameter = max(lease.parameter, limit)
                scanLeases[code] = lease
                if !forceAfterReconnect && !needsMore { continue }
            } else {
                scanLeases[code] = QueryLease(key: code, parameter: limit, graceTask: nil)
                if let existing = scanReadings[code], case .refused = existing {
                    scanReadings[code] = .waiting
                }
            }

            askScan(code, limit: scanLeases[code]?.parameter ?? limit)
        }

        scheduleQueryLeaseGraces(
            leases: &scanLeases,
            desiredKeys: Set(desired.keys),
            genKeyPrefix: { "scan|\($0)" }
        )
        repeatScans()
    }

    /// One scan. An empty or a refused answer leaves the last ranking where it is.
    @discardableResult
    private func askScan(_ code: String, limit: Int) -> Task<Void, Never>? {
        scanAskedAt[code] = clock.now
        let genKey = "scan|\(code)"
        launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
            do {
                // The scans come from the same servers as the history (`A110`).
                try self?.historyMustBeThere()
                let rows = try await broker.runScanner(code: code, limit: limit)
                guard let self, isCurrent() else { return }
                self.scanFailures[code] = nil
                self.takeScan(rows, for: code)
            } catch {
                guard let self, isCurrent() else { return }
                self.scanAskedAt[code] = self.clock.now
                self.scanFailures[code, default: 0] += 1
                guard self.scanReadings[code]?.value?.isEmpty != false else { return self.didNotCome(error) }
                self.storeQueryFailure(Self.ofHistory(error), into: \.scanReadings, key: code)
            }
        }
        return activeTaskByGenerationKey[genKey]?.task
    }

    /// The scans that somebody looks at and that have no rows, once the servers of IBKR's history are back.
    func askScansAgain() {
        for need in Set(needsBySurface.values.joined()) {
            guard case .scan(let rawCode, _) = need else { continue }
            let code = MarketNeed.cleanCode(rawCode)
            guard let lease = scanLeases[code], scanReadings[code]?.value?.isEmpty != false else { continue }
            askScan(code, limit: lease.parameter)
        }
    }

    func takeScan(_ rows: [ScannerRow], for code: String) {
        guard !rows.isEmpty || scanReadings[code]?.value?.isEmpty != false else {
            log.write(.data, "scan-empty", ["of": code])
            return
        }
        let now = clock.now
        for row in rows {
            symbolDirectory.registerContract(row.contract, asOf: now)
        }
        scanReadings[code] = .ready(rows, asOf: now)
        notifyChanged()
    }

    /// The scan that is to be asked for next, and when: every ranking in sight once in `scanRepeatSeconds`.
    private func nextScan() -> (code: String, limit: Int, due: Date)? {
        guard isStarted, connectionState.isConnected else { return nil }
        let codes = Set(needsBySurface.filter { isScanInSight($0.key) }.values.joined().compactMap { need -> String? in
            if case .scan(let code, _) = need { MarketNeed.cleanCode(code) } else { nil }
        })
        return codes.compactMap { code -> (code: String, limit: Int, due: Date)? in
            guard let lease = scanLeases[code], let asked = scanAskedAt[code] else { return nil }
            // After a failure: one minute, two, then every five.
            let failures = scanFailures[code] ?? 0
            let pause: TimeInterval = failures == 0 ? 0 : failures == 1 ? 60 : failures == 2 ? 120 : 300
            return (code, lease.parameter, asked.addingTimeInterval(max(configuration.scanRepeatSeconds, pause)))
        }.min { ($0.due, $0.code) < ($1.due, $1.code) }
    }

    /// Asks for the rankings in sight again, one after the other; called whenever another one comes into sight or a list goes out of it.
    func repeatScans() {
        scanLoop?.cancel()
        scanLoop = nil
        guard nextScan() != nil else { return }
        let clock = self.clock
        scanLoop = Task { @MainActor [weak self] in
            while let due = self?.nextScan()?.due {
                do { try await clock.sleep(until: due) } catch { return }
                guard !Task.isCancelled else { return }
                if let running = self?.activeTaskByGenerationKey.first(where: { $0.key.hasPrefix("scan|") })?.value.task {
                    await running.value
                } else if let self, let next = self.nextScan(), next.due <= clock.now {
                    await self.askScan(next.code, limit: next.limit)?.value
                }
                guard !Task.isCancelled else { return }
            }
        }
    }

    private func reconcileScannerDescriptors(forceAfterReconnect: Bool) {
        let needed = needsBySurface.values.contains { needs in
            needs.contains(.scannerDescriptors)
        }
        if needed {
            scannerDescriptorsLeaseGraceTask?.cancel()
            scannerDescriptorsLeaseGraceTask = nil
            if !isScannerDescriptorsLeased || forceAfterReconnect {
                isScannerDescriptorsLeased = true
                launchGenerationGuardedOperation(key: "scannerDescriptors") { [weak self, broker] isCurrent in
                    let descriptors = await broker.scannerDescriptors()
                    guard let self, isCurrent() else { return }
                    self.scannerDescriptorsReading = .ready(descriptors, asOf: self.clock.now)
                    self.notifyChanged()
                }
            }
        } else if isScannerDescriptorsLeased && scannerDescriptorsLeaseGraceTask == nil {
            let grace = configuration.releaseGraceSeconds
            let clock = self.clock
            let deadline = clock.now.addingTimeInterval(grace)
            scannerDescriptorsLeaseGraceTask = Task { @MainActor [weak self] in
                do {
                    if grace > 0 { try await clock.sleep(until: deadline) }
                } catch { return }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                let stillNeeded = self.needsBySurface.values.contains { $0.contains(.scannerDescriptors) }
                if !stillNeeded {
                    self.isScannerDescriptorsLeased = false
                    self.scannerDescriptorsLeaseGraceTask = nil
                    self.cancelGenerationTask(for: "scannerDescriptors")
                }
            }
        }
    }

    private func reconcileNewsProviders(forceAfterReconnect: Bool) {
        let needed = needsBySurface.values.contains { needs in
            needs.contains(.newsProviders)
        }
        if needed {
            newsProvidersLeaseGraceTask?.cancel()
            newsProvidersLeaseGraceTask = nil
            if !isNewsProvidersLeased || forceAfterReconnect || isAskedAgain("newsProviders") {
                isNewsProvidersLeased = true
                launchGenerationGuardedOperation(key: "newsProviders") { [weak self, broker] isCurrent in
                    let answer = await broker.newsProvidersAnswer()
                    guard let self, isCurrent() else { return }
                    // Not answered is not none. It is asked again after a pause that grows (`JN4-L6`).
                    guard let providers = answer else { return self.questionFailed("newsProviders", BrokerError.noAnswerInTime) }
                    self.questionCame("newsProviders")
                    self.newsProvidersReading = .ready(providers, asOf: self.clock.now)
                    self.notifyChanged()
                }
            }
        } else if isNewsProvidersLeased && newsProvidersLeaseGraceTask == nil {
            let grace = configuration.releaseGraceSeconds
            let clock = self.clock
            let deadline = clock.now.addingTimeInterval(grace)
            newsProvidersLeaseGraceTask = Task { @MainActor [weak self] in
                do {
                    if grace > 0 { try await clock.sleep(until: deadline) }
                } catch { return }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                let stillNeeded = self.needsBySurface.values.contains { $0.contains(.newsProviders) }
                if !stillNeeded {
                    self.isNewsProvidersLeased = false
                    self.newsProvidersLeaseGraceTask = nil
                    self.cancelGenerationTask(for: "newsProviders")
                }
            }
        }
    }

    private func scheduleQueryLeaseGraces<Key: Hashable>(
        leases: inout [Key: QueryLease<Key>],
        desiredKeys: Set<Key>,
        genKeyPrefix: @escaping (Key) -> String
    ) {
        let grace = configuration.releaseGraceSeconds
        let clock = self.clock
        let deadline = clock.now.addingTimeInterval(grace)
        for existingKey in Array(leases.keys) where !desiredKeys.contains(existingKey) {
            guard var lease = leases[existingKey], lease.graceTask == nil else { continue }
            let genKey = genKeyPrefix(existingKey)
            lease.graceTask = Task { @MainActor [weak self] in
                do {
                    if grace > 0 {
                        try await clock.sleep(until: deadline)
                    }
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.isStarted else { return }
                self.expireQueryLeaseIfStillUnneeded(key: existingKey, genKey: genKey)
            }
            leases[existingKey] = lease
        }
    }

    private func needsVolumeByPrice(_ key: VolumeByPriceKey) -> Bool {
        needsBySurface.values.contains { needs in
            needs.contains {
                if case .volumeByPrice(let c, let rth) = $0 { c.id == key.contractId && rth == key.regularHoursOnly } else { false }
            }
        }
    }

    private func needsVolatility(_ key: VolatilityKey) -> Bool {
        needsBySurface.values.contains { needs in
            needs.contains { if case .volatility(let c, let kind, _) = $0 { c.id == key.contractId && kind == key.kind } else { false } }
        }
    }

    private func needsHeadlines(_ symbol: String?) -> Bool {
        needsBySurface.values.contains { needs in
            needs.contains { if case .headlines(let wanted, _) = $0 { wanted.map(SymbolDirectory.normalizeSymbol) == symbol } else { false } }
        }
    }

    private func needsPastSessions(ofContract id: String) -> Bool {
        needsBySurface.values.contains { needs in needs.contains { if case .pastSessions(let c, _) = $0 { c.id == id } else { false } } }
    }

    private func needsFacts(symbol: String?, contractId: String) -> Bool {
        needsBySurface.values.contains { needs in
            needs.contains {
                switch $0 {
                case .facts(let wanted): symbol != nil && SymbolDirectory.normalizeSymbol(wanted) == symbol
                case .contractFacts(let c): c.id == contractId
                default: false
                }
            }
        }
    }

    private func expireQueryLeaseIfStillUnneeded<Key: Hashable>(key: Key, genKey: String) {
        if let vapKey = key as? VolumeByPriceKey {
            if !needsVolumeByPrice(vapKey) {
                volumeByPriceLeases.removeValue(forKey: vapKey)
                cancelGenerationTask(for: genKey)
            }
        } else if let volKey = key as? VolatilityKey {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .volatility(let c, let kind, _) = $0 {
                        return c.id == volKey.contractId && kind == volKey.kind
                    }
                    return false
                }
            }
            if !needed {
                volatilityLeases.removeValue(forKey: volKey)
                cancelGenerationTask(for: genKey)
            }
        } else if let chainKey = key as? OptionChainKey {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .chain(let sym, let exp) = $0 {
                        return SymbolDirectory.normalizeSymbol(sym) == chainKey.symbol
                            && MarketNeed.cleanExpiry(exp) == chainKey.expiry
                    }
                    return false
                }
            }
            if !needed {
                chainLeases.removeValue(forKey: chainKey)
                cancelGenerationTask(for: genKey)
            }
        } else if genKey.hasPrefix("sched|"), let cid = key as? String {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .pastSessions(let c, _) = $0 { return c.id == cid }
                    return false
                }
            }
            if !needed {
                pastSessionsLeases.removeValue(forKey: cid)
                cancelGenerationTask(for: genKey)
            }
        } else if genKey.hasPrefix("exp|"), let sym = key as? String {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .expirations(let s) = $0 {
                        return SymbolDirectory.normalizeSymbol(s) == sym
                    }
                    return false
                }
            }
            if !needed {
                expirationsLeases.removeValue(forKey: sym)
                cancelGenerationTask(for: genKey)
            }
        } else if genKey.hasPrefix("scan|"), let code = key as? String {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .scan(let c, _) = $0 {
                        return MarketNeed.cleanCode(c) == code
                    }
                    return false
                }
            }
            if !needed {
                scanLeases.removeValue(forKey: code)
                cancelGenerationTask(for: genKey)
            }
        } else if genKey.hasPrefix("news|"), let optSym = key as? String? {
            let needed = needsBySurface.values.contains { needs in
                needs.contains {
                    if case .headlines(let s, _) = $0 {
                        return s.map(SymbolDirectory.normalizeSymbol) == optSym
                    }
                    return false
                }
            }
            if !needed {
                headlinesLeases.removeValue(forKey: optSym)
                cancelGenerationTask(for: genKey)
            }
        }
    }

    private func storeQueryFailure<Key: Hashable, Value: Sendable>(
        _ error: any Error,
        // A path and not `inout`: who is told of the refusal reads the same table.
        into table: ReferenceWritableKeyPath<MarketHub, [Key: MarketReading<Value>]>,
        key: Key
    ) {
        let brokerErr = Self.asBrokerError(error)
        if !connectionState.isConnected,
           case .notConnected = brokerErr,
           self[keyPath: table][key]?.isReady == true {
            return
        }
        log.write(.data, "refused", ["what": "\(Key.self)", "of": String(describing: key), "error": LogFields(error: error)])
        if case .notConnected = brokerErr, self[keyPath: table][key]?.isReady == true {
            return
        }
        // A history that is away takes nothing back of what it said before (`A110`).
        if Self.isSilence(brokerErr), self[keyPath: table][key]?.isReady == true { return }
        self[keyPath: table][key] = .refused(brokerErr)
        notifyChanged()
    }

    // MARK: - Search Execution

    private func dispatchSearch(normalizedQuery: String, queryKey: String) {
        inFlightSearchQueryKey = queryKey
        let genKey = "search|\(queryKey)"

        launchGenerationGuardedOperation(key: genKey) { [weak self, broker] isCurrent in
            do {
                let matches = try await broker.searchSymbols(query: normalizedQuery)
                guard let self else { return }
                if self.inFlightSearchQueryKey == queryKey {
                    self.inFlightSearchQueryKey = nil
                }
                guard isCurrent() else { return }
                let now = self.clock.now
                for match in matches {
                    self.symbolDirectory.registerContract(match.contract, asOf: now)
                }
                self.searchReadingsByQuery[queryKey] = .ready(matches, asOf: now)
                self.notifyChanged()
            } catch {
                guard let self else { return }
                if self.inFlightSearchQueryKey == queryKey {
                    self.inFlightSearchQueryKey = nil
                }
                guard isCurrent() else { return }
                self.didNotCome(error)
                self.searchReadingsByQuery[queryKey] = .refused(Self.asBrokerError(error))
                self.notifyChanged()
            }
        }
    }

    /// A question of the hub has no answer: the surface says so, and the log says which place in the code it was.
    private func didNotCome(_ error: any Error, function: String = #function, line: Int = #line) {
        guard !(error is CancellationError) else { return }
        log.write(.data, "not-loaded", ["function": function, "codeLine": line, "error": LogFields(error: error)])
    }

    // MARK: - Generation & In-Flight Task Primitives

    @discardableResult
    private func bumpGeneration(for key: String) -> UInt64 {
        generationCounter &+= 1
        let gen = generationCounter
        currentGenerationByKey[key] = gen
        if let old = activeTaskByGenerationKey.removeValue(forKey: key) {
            old.task.cancel()
            endInFlightOperation(token: old.token)
        }
        return gen
    }

    func cancelGenerationTask(for key: String) {
        _ = bumpGeneration(for: key)
    }

    /// Nobody waits for an operation any more, but it goes on: its answer is worth keeping.
    func abandonGenerationTask(for key: String) -> Task<Void, Never>? {
        guard let old = activeTaskByGenerationKey.removeValue(forKey: key) else { return nil }
        _ = bumpGeneration(for: key)
        endInFlightOperation(token: old.token)
        return old.task
    }

    func launchGenerationGuardedOperation(
        key: String,
        attention: BrokerAttention? = nil,
        operation: @escaping @MainActor (_ isCurrent: @MainActor () -> Bool) async -> Void
    ) {
        let generation = bumpGeneration(for: key)
        let token = beginInFlightOperation()
        let asker = askingSurface
        let attention = attention ?? asker.map { BrokerAttention(MarketSurface($0).rank) }
        let task = Task { @MainActor [weak self] in
            await BrokerAsker.$name.withValue(asker) {
                await BrokerAsker.$attention.withValue(attention) {
                    await operation { [weak self] in
                        guard let self, self.isStarted else { return false }
                        return self.currentGenerationByKey[key] == generation
                    }
                }
            }
            guard let self else { return }
            // Somebody asked again meanwhile, or nobody waits any more: what came was not used.
            if self.isStarted, self.currentGenerationByKey[key] != generation {
                let what = key.hasPrefix("search|") ? "search" : key
                self.log.write(.broker, "answer-not-used", ["what": what, "for": asker, "why": "asked again or no longer needed"])
            }
            if self.activeTaskByGenerationKey[key]?.token == token {
                self.activeTaskByGenerationKey.removeValue(forKey: key)
                // Every calculation of an option has a key of its own (`JN4-L8`); the others come again.
                if key.hasPrefix("optModel|") { self.currentGenerationByKey.removeValue(forKey: key) }
            }
            self.endInFlightOperation(token: token)
        }
        activeTaskByGenerationKey[key] = (token: token, task: task)
    }

    /// Work that belongs to an answer of the broker; `settled()` waits for it.
    internal func track(_ operation: @escaping @MainActor () async -> Void) {
        launchTrackedOperation(operation)
    }

    private func launchTrackedOperation(_ operation: @escaping @MainActor () async -> Void) {
        let token = beginInFlightOperation()
        Task { @MainActor [weak self] in
            await operation()
            self?.endInFlightOperation(token: token)
        }
    }

    func launchLineOperation(
        _ line: MarketLineKind, of contractId: String, operation: @escaping @MainActor () async -> Void
    ) {
        let key = LineOperationKey(line: line, contractId: contractId)
        let token = beginInFlightOperation()
        let earlier = lineOperations[key]?.task
        let asker = askingSurface
        let task = Task { @MainActor [weak self] in
            await earlier?.value
            await BrokerAsker.$name.withValue(asker) {
                await BrokerAsker.$attention.withValue(asker.map { BrokerAttention(MarketSurface($0).rank) }) { await operation() }
            }
            guard let self else { return }
            if self.lineOperations[key]?.token == token { self.lineOperations[key] = nil }
            self.endInFlightOperation(token: token)
        }
        lineOperations[key] = (token: token, task: task)
    }

    internal var anyLineOperation: Task<Void, Never>? { lineOperations.values.first?.task }

    internal func lineOperation(_ line: MarketLineKind, of contractId: String) -> Task<Void, Never>? {
        lineOperations[LineOperationKey(line: line, contractId: contractId)]?.task
    }

    private func beginInFlightOperation() -> UInt64 {
        let token = nextInFlightToken
        nextInFlightToken &+= 1
        activeInFlightTokens.insert(token)
        return token
    }

    private func endInFlightOperation(token: UInt64) {
        if activeInFlightTokens.remove(token) != nil {
            resumeSettledWaitersIfIdle()
        }
    }

    func resumeSettledWaitersIfIdle() {
        guard isAtRest, !settledWaiters.isEmpty else { return }
        let waiters = settledWaiters
        settledWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func cancelAllInFlightTasks() {
        for task in abandonedBars.values { task.cancel() }
        abandonedBars = [:]
        generationCounter &+= 1
        currentGenerationByKey.removeAll()
        let tasks = activeTaskByGenerationKey.values
        activeTaskByGenerationKey.removeAll()
        for item in tasks {
            item.task.cancel()
        }
        activeInFlightTokens.removeAll()
        resumeSettledWaitersIfIdle()
    }

    private func cancelAllGraceTasks() {
        for slot in quoteSlotsByContractId.values { slot.graceTask?.cancel() }
        for slot in bookSlotsByContractId.values { slot.graceTask?.cancel() }
        for slot in tradesSlotsByContractId.values { slot.graceTask?.cancel() }
        tradesWaits.values.forEach { $0.cancel() }
        tradesWaits.removeAll()
        for lease in barLeasesByKey.values { lease.graceTask?.cancel() }
        calmTask?.cancel()
        waitTask?.cancel()
        for lease in volumeByPriceLeases.values { lease.graceTask?.cancel() }
        for lease in pastSessionsLeases.values { lease.graceTask?.cancel() }
        for lease in volatilityLeases.values { lease.graceTask?.cancel() }
        for lease in expirationsLeases.values { lease.graceTask?.cancel() }
        for lease in chainLeases.values { lease.graceTask?.cancel() }
        for lease in headlinesLeases.values { lease.graceTask?.cancel() }
        for lease in scanLeases.values { lease.graceTask?.cancel() }
        scanLoop?.cancel()
        scanLoop = nil
        scannerDescriptorsLeaseGraceTask?.cancel()
        scannerDescriptorsLeaseGraceTask = nil
        newsProvidersLeaseGraceTask?.cancel()
        newsProvidersLeaseGraceTask = nil
    }

    // MARK: - Helpers

    func notifyChanged() {
        onChange?()
    }

    private func updateRequestOrdering(for surface: MarketSurface, newNeeds: Set<MarketNeed>) {
        var surfaceBooks = bookOrderBySurfaceAndContract[surface] ?? [:]
        var nextBookIds: Set<String> = []
        var surfaceTrades = tradesOrderBySurfaceAndContract[surface] ?? [:]
        var nextTradeIds: Set<String> = []

        for need in newNeeds {
            switch need {
            case .book(let c, _):
                nextBookIds.insert(c.id)
                if surfaceBooks[c.id] == nil {
                    requestOrderCounter &+= 1
                    surfaceBooks[c.id] = requestOrderCounter
                }
            case .trades(let c):
                nextTradeIds.insert(c.id)
                if surfaceTrades[c.id] == nil {
                    requestOrderCounter &+= 1
                    surfaceTrades[c.id] = requestOrderCounter
                }
            default:
                break
            }
        }

        surfaceBooks = surfaceBooks.filter { nextBookIds.contains($0.key) }
        surfaceTrades = surfaceTrades.filter { nextTradeIds.contains($0.key) }
        bookOrderBySurfaceAndContract[surface] = surfaceBooks
        tradesOrderBySurfaceAndContract[surface] = surfaceTrades
    }

    private func registerContractFromNeed(_ need: MarketNeed) {
        let now = clock.now
        switch need {
        case .contractFacts(let c),
             .quote(let c),
             .alertQuote(let c),
             .book(let c, _),
             .trades(let c),
             .volumeByPrice(let c, _),
             .pastSessions(let c, _),
             .volatility(let c, _, _):
            symbolDirectory.registerContract(c, asOf: now)
        case .bars(let key, _):
            symbolDirectory.registerContract(key.contract, asOf: now)
        default:
            break
        }
    }

    private func registerOptionChainContracts(from snapshot: OptionChainSnapshot, asOf: Date) {
        let expiry = MarketNeed.cleanExpiry(snapshot.expiryId)
        guard expiry.count == 8 else { return }
        for contract in snapshot.rows.flatMap({ [$0.callContract, $0.putContract].compactMap { $0 } }) {
            symbolDirectory.registerContract(contract, asOf: asOf)
        }
        for row in snapshot.rows where !row.isAdjustedNonStandard && row.callContract == nil && row.putContract == nil {
            if let call = try? Contract.option(
                underlying: snapshot.symbol,
                expiry: expiry,
                strike: row.strike,
                right: .call
            ) {
                symbolDirectory.registerContract(call, asOf: asOf)
            }
            if let put = try? Contract.option(
                underlying: snapshot.symbol,
                expiry: expiry,
                strike: row.strike,
                right: .put
            ) {
                symbolDirectory.registerContract(put, asOf: asOf)
            }
        }
    }

    private func mergeExistingGreeksIfNeeded(into incoming: Quote, contractId: String) -> Quote {
        guard incoming.greeks == nil, !greeksOfBefore.contains(contractId),
              case .ready(let existingGreeks, _) = greeksByContractId[contractId] else {
            return incoming
        }
        return Self.replacingGreeks(on: incoming, with: existingGreeks, keepsMark: true)
    }

    private func applyNotice2152IfNeeded(to snapshot: OrderBookSnapshot) -> OrderBookSnapshot {
        guard snapshot.note == nil, let notice = lastDepthSubscriptionNotice else {
            return snapshot
        }
        return OrderBookSnapshot(
            symbol: snapshot.symbol,
            bids: snapshot.bids,
            asks: snapshot.asks,
            isFullDepthSubscribed: snapshot.isFullDepthSubscribed,
            limitation: snapshot.limitation,
            note: notice
        )
    }

    private func prependLiveHeadline(_ headline: NewsHeadline, asOf: Date) {
        if case .ready(var allItems, _) = headlinesReadings[nil],
           !allItems.contains(where: { $0.id == headline.id }) {
            allItems.insert(headline, at: 0)
            headlinesReadings[nil] = .ready(allItems, asOf: asOf)
        }
        for rawSym in headline.relatedSymbols {
            let norm = SymbolDirectory.normalizeSymbol(rawSym)
            let key: String? = norm
            if case .ready(var symItems, _) = headlinesReadings[key],
               !symItems.contains(where: { $0.id == headline.id }) {
                symItems.insert(headline, at: 0)
                headlinesReadings[key] = .ready(symItems, asOf: asOf)
            }
        }
    }

    /// A chain comes with figures around the price only. What the app follows further out keeps the figures it has.
    private func fillChainFromOpenLines(_ key: OptionChainKey) {
        var followed: Set<Contract> = []
        for case .quote(let contract) in needsBySurface.values.joined()
        where contract.symbol == key.symbol && contract.option?.expiry == key.expiry {
            followed.insert(contract)
        }
        for contract in followed {
            guard case .ready(let quote, let toldAt)? = quotesByContractId[contract.id] else { continue }
            updateCachedChainWithOptionQuote(contractId: contract.id, quote: marked(quote, contractId: contract.id), asOf: toldAt)
        }
    }

    /// The answer to a question for one quote: from now on it stands.
    func fillChain(contractId: String, once quote: Quote, asOf: Date) {
        updateCachedChainWithOptionQuote(contractId: contractId, quote: quote.standing, asOf: asOf, isAskedOnce: true)
    }

    private func updateCachedChainWithOptionQuote(contractId: String, quote: Quote, asOf: Date, isAskedOnce: Bool = false) {
        guard let optContract = symbolDirectory.knownContract(id: contractId), let spec = optContract.option else { return }
        let key = OptionChainKey(symbol: optContract.symbol, expiry: spec.expiry)
        guard case .ready(let snap, let toldAt) = chainReadings[key] else { return }
        // One row changes. The chain of a busy expiry has hundreds of them.
        guard let place = snap.chain.index(of: optContract) else { return }
        let row = snap.rows[place]
        func filled(_ leg: OptionChainQuote) -> OptionChainQuote {
            Self.mergingQuote(quote, into: isAskedOnce ? leg.standing(since: nil) : leg, asOf: asOf)
        }
        let updated = row.replacing(
            call: spec.right == .call ? filled(row.call) : nil,
            put: spec.right == .put ? filled(row.put) : nil,
            spot: snap.spot,
            expectedMove: snap.expectedMove
        )
        guard updated != row else { return }
        var updatedRows = snap.rows
        updatedRows[place] = updated
        let rebuiltChain = OptionChain(
            symbol: snap.symbol,
            expiryId: snap.expiryId,
            expiryDate: snap.expiryDate,
            expiryLabel: snap.expiryLabel,
            dte: snap.dte,
            spot: snap.spot,
            impliedVolatility: snap.impliedVolatility,
            ivRank: snap.ivRank,
            expectedMove: snap.expectedMove,
            strikeStep: snap.strikeStep,
            rows: updatedRows,
            atmIndex: snap.atmIndex
        )
        chainReadings[key] = .ready(
            OptionChainSnapshot(
                chain: rebuiltChain,
                historicalVolatility: snap.historicalVolatility,
                feedKind: snap.feedKind,
                asOfTimestamp: asOf
            ),
            asOf: max(asOf, toldAt)
        )
    }

    private func updateCachedChainWithOptionGreeks(contract: Contract, greeks: OptionGreeks, asOf: Date) {
        guard let spec = contract.option else { return }
        let key = OptionChainKey(symbol: contract.symbol, expiry: spec.expiry)
        guard case .ready(let snap, _) = chainReadings[key] else { return }
        // One row changes. The chain of a busy expiry has hundreds of them.
        guard let place = snap.chain.index(of: contract) else { return }
        let row = snap.rows[place]
        let updated = row.replacing(
            call: spec.right == .call ? Self.mergingGreeks(greeks, into: row.call) : nil,
            put: spec.right == .put ? Self.mergingGreeks(greeks, into: row.put) : nil,
            spot: snap.spot,
            expectedMove: snap.expectedMove
        )
        guard updated != row else { return }
        var updatedRows = snap.rows
        updatedRows[place] = updated
        let rebuiltChain = OptionChain(
            symbol: snap.symbol,
            expiryId: snap.expiryId,
            expiryDate: snap.expiryDate,
            expiryLabel: snap.expiryLabel,
            dte: snap.dte,
            spot: snap.spot,
            impliedVolatility: snap.impliedVolatility,
            ivRank: snap.ivRank,
            expectedMove: snap.expectedMove,
            strikeStep: snap.strikeStep,
            rows: updatedRows,
            atmIndex: snap.atmIndex
        )
        chainReadings[key] = .ready(
            OptionChainSnapshot(
                chain: rebuiltChain,
                historicalVolatility: snap.historicalVolatility,
                feedKind: snap.feedKind,
                asOfTimestamp: asOf
            ),
            asOf: asOf
        )
    }

    /// The line of an option that nobody reads any more is gone: its row stands as it was at the last price.
    func legStandsStill(contractId: String) {
        guard case .ready(let quote, let asOf)? = quotesByContractId[contractId] else { return }
        updateCachedChainWithOptionQuote(contractId: contractId, quote: marked(quote, contractId: contractId), asOf: asOf)
    }

    /// `asOf`: when the quote was the price of the moment.
    nonisolated static func mergingQuote(_ quote: Quote, into leg: OptionChainQuote, asOf: Date) -> OptionChainQuote {
        // Until its line has told bid and ask, the row keeps what it had. From then on a price that is gone is gone.
        let keeps = quote.awaitsPrices
        let isFrozen = quote.feedKind.isFrozen
        // What the chain was asked for since then is newer than a price of an earlier visit.
        if isFrozen, let legSince = leg.standingSince, legSince > asOf, leg.mid ?? leg.last != nil { return leg }
        let since = isFrozen && quote.hasPrice ? asOf : isFrozen || keeps ? leg.standingSince ?? (isFrozen ? asOf : nil) : nil
        return OptionChainQuote(
            bid: keeps ? quote.bid ?? leg.bid : quote.bid,
            ask: keeps ? quote.ask ?? leg.ask : quote.ask,
            mid: keeps ? quote.midpoint ?? leg.mid : quote.midpoint,
            last: quote.last ?? leg.last,
            mark: quote.markPrice ?? leg.mark,
            impliedVolatility: quote.greeks?.impliedVolatility ?? quote.optionImpliedVolatility ?? leg.impliedVolatility,
            delta: quote.greeks?.delta ?? leg.delta,
            gamma: quote.greeks?.gamma ?? leg.gamma,
            theta: quote.greeks?.theta ?? leg.theta,
            vega: quote.greeks?.vega ?? leg.vega,
            openInterest: quote.openInterest ?? leg.openInterest,
            volume: quote.volume ?? leg.volume,
            heldQuantity: leg.heldQuantity,
            hasWorkingOrder: leg.hasWorkingOrder,
            isAdjustedNonStandard: leg.isAdjustedNonStandard
        )
        .standing(since: since, because: quote.standstill?.reason ?? leg.standstill?.reason ?? .notYet)
        .delayed(quote.feedKind.isDelayed)
    }

    private static func mergingGreeks(_ greeks: OptionGreeks, into leg: OptionChainQuote) -> OptionChainQuote {
        OptionChainQuote(
            bid: leg.bid,
            ask: leg.ask,
            mid: leg.mid,
            last: leg.last,
            mark: greeks.optionPrice ?? leg.mark,
            impliedVolatility: greeks.impliedVolatility ?? leg.impliedVolatility,
            delta: greeks.delta ?? leg.delta,
            gamma: greeks.gamma ?? leg.gamma,
            theta: greeks.theta ?? leg.theta,
            vega: greeks.vega ?? leg.vega,
            openInterest: leg.openInterest,
            volume: leg.volume,
            heldQuantity: leg.heldQuantity,
            hasWorkingOrder: leg.hasWorkingOrder,
            isAdjustedNonStandard: leg.isAdjustedNonStandard
        ).standing(since: leg.standingSince, because: leg.standstill?.reason ?? .notYet).delayed(leg.isDelayed)
    }

    /// `keepsMark`: the greeks are older than the quote, and its own mark is the newer one.
    private static func replacingGreeks(on quote: Quote, with greeks: OptionGreeks, keepsMark: Bool = false) -> Quote {
        Quote(
            symbol: quote.symbol,
            last: quote.last,
            lastSize: quote.lastSize,
            bid: quote.bid,
            ask: quote.ask,
            bidSize: quote.bidSize,
            askSize: quote.askSize,
            open: quote.open,
            high: quote.high,
            low: quote.low,
            previousClose: quote.previousClose,
            regularClose: quote.regularClose,
            markPrice: keepsMark ? quote.markPrice ?? greeks.optionPrice : greeks.optionPrice ?? quote.markPrice,
            vwap: quote.vwap,
            volume: quote.volume,
            averageVolume: quote.averageVolume,
            openInterest: quote.openInterest,
            week52High: quote.week52High,
            week52Low: quote.week52Low,
            historicalVolatility: quote.historicalVolatility,
            optionImpliedVolatility: greeks.impliedVolatility ?? quote.optionImpliedVolatility,
            shortableShares: quote.shortableShares,
            shortableLevel: quote.shortableLevel,
            borrowFeeRate: quote.borrowFeeRate,
            indicativeNAV: quote.indicativeNAV,
            greeks: greeks,
            isHalted: quote.isHalted,
            tickDirection: quote.tickDirection,
            feedKind: quote.feedKind,
            lastTradeTimestamp: quote.lastTradeTimestamp,
            optionVolumeToday: quote.optionVolumeToday,
            optionVolumeAverage: quote.optionVolumeAverage
        ).with(quote.extras)
    }

    private static func extractHistoricalSchedules(
        from schedule: SessionSchedule,
        lastDays: Int,
        now: Date
    ) -> [HistoricalDaySchedule] {
        var out: [HistoricalDaySchedule] = []
        var cursor = schedule.tradeDate(at: now)
        var scannedCalendarDays = 0
        let maxCalendarScan = max(14, lastDays * 3)
        while out.count < lastDays && scannedCalendarDays < maxCalendarScan {
            if schedule.isTradingDay(cursor) {
                let regOpen = schedule.regularOpenMinute(on: cursor)
                let regClose = schedule.regularCloseMinute(on: cursor)
                let extClose = schedule.afterHoursCloseMinute(on: cursor)
                let segments = schedule.segments(for: cursor)
                let hasEarly = segments.contains { $0.kind == .early }
                out.append(
                    HistoricalDaySchedule(
                        tradeDate: cursor,
                        regularOpenMinute: regOpen,
                        regularCloseMinute: regClose,
                        extendedCloseMinute: extClose,
                        includesEarlyInTradingHours: hasEarly,
                        hasEarlyPauseGap: !hasEarly && schedule.hasEarlySession && schedule.weekend(before: cursor) == nil
                    )
                )
            }
            cursor = cursor.addingCalendarDays(-1)
            scannedCalendarDays += 1
        }
        return out.reversed()
    }

    /// Contract IDs and symbols currently needed by any active surface, subscription, chain, or scanner (`A138`).
    internal func activePinnedContractIdsAndSymbols() -> (contractIds: Set<String>, symbols: Set<String>) {
        var cids: Set<String> = []
        var syms: Set<String> = []

        for cid in quoteSlotsByContractId.keys { cids.insert(cid) }
        for cid in bookSlotsByContractId.keys { cids.insert(cid) }
        for cid in tradesSlotsByContractId.keys { cids.insert(cid) }
        for key in barLeasesByKey.keys {
            cids.insert(key.contract.id)
            syms.insert(key.contract.symbol)
        }
        for needs in needsBySurface.values {
            for need in needs {
                switch need {
                case .facts(let sym), .expirations(let sym), .earnings(let sym), .borrowFee(let sym):
                    syms.insert(sym)
                case .chain(let sym, _):
                    syms.insert(sym)
                case .headlines(let sym?, _):
                    syms.insert(sym)
                case .contractFacts(let c), .quote(let c), .alertQuote(let c),
                     .book(let c, _), .trades(let c), .volumeByPrice(let c, _),
                     .pastSessions(let c, _), .volatility(let c, _, _),
                     .figures(let c), .columns(let c, _):
                    cids.insert(c.id)
                    syms.insert(c.symbol)
                case .bars(let key, _):
                    cids.insert(key.contract.id)
                    syms.insert(key.contract.symbol)
                case .headlines(nil, _), .scan, .scannerDescriptors, .newsProviders:
                    break
                }
            }
        }
        for key in chainLeases.keys {
            syms.insert(key.symbol)
            if let snapshot = chainReadings[key]?.value {
                for row in snapshot.rows {
                    if let callCid = row.callContract?.id { cids.insert(callCid) }
                    if let putCid = row.putContract?.id { cids.insert(putCid) }
                }
            }
        }
        for code in scanLeases.keys {
            if let rows = scanReadings[code]?.value {
                for row in rows {
                    cids.insert(row.contract.id)
                    syms.insert(row.symbol)
                }
            }
        }
        for modelKey in inFlightOptionModelKeys {
            cids.insert(modelKey.contract.id)
            syms.insert(modelKey.contract.symbol)
        }
        return (cids, syms)
    }

    /// Bounds cached synchronous readings in `MarketHub` while preserving all actively leased or subscribed contracts (`A138`).
    /// Raises each map's next prune threshold by a quarter of its cap after pruning so pinned bursts stay off the hot path.
    private func pruneCachedReadings() {
        pinnedSetBuildCount += 1
        let pinned = activePinnedContractIdsAndSymbols()

        func trim<K: Hashable, V>(
            _ map: inout [K: MarketReading<V>],
            cap: Int,
            keep: (K, MarketReading<V>) -> Bool
        ) -> Int {
            guard map.count > cap else { return cap }
            let target = cap * 3 / 4
            let evictable = map
                .filter { !keep($0.key, $0.value) }
                .sorted { ($0.value.asOf ?? .distantPast) < ($1.value.asOf ?? .distantPast) }
            let excess = map.count - target
            for (k, _) in evictable.prefix(max(0, excess)) {
                map.removeValue(forKey: k)
            }
            return max(cap, map.count + max(1, cap / 4))
        }

        nextQuotesPruneAt = trim(&quotesByContractId, cap: Self.quotesCacheCap) { cid, reading in
            pinned.contractIds.contains(cid)
                || quoteSlotsByContractId[cid] != nil
                || (reading.value.map { pinned.symbols.contains($0.symbol) } ?? false)
        }
        nextBooksPruneAt = trim(&booksByContractId, cap: Self.booksCacheCap) { cid, _ in
            pinned.contractIds.contains(cid) || bookSlotsByContractId[cid] != nil
        }
        nextGreeksPruneAt = trim(&greeksByContractId, cap: Self.greeksCacheCap) { cid, _ in
            pinned.contractIds.contains(cid) || quoteSlotsByContractId[cid] != nil
        }
        _ = trim(&volumeByPriceReadings, cap: Self.volumeByPriceCacheCap) { key, _ in volumeByPriceLeases[key] != nil }
        _ = trim(&pastSessionsReadings, cap: Self.pastSessionsCacheCap) { key, _ in pastSessionsLeases[key] != nil }
        _ = trim(&volatilityReadings, cap: Self.volatilityCacheCap) { key, _ in volatilityLeases[key] != nil }
        _ = trim(&expirationsReadings, cap: Self.expirationsCacheCap) { key, _ in expirationsLeases[key] != nil }
        _ = trim(&chainReadings, cap: Self.chainCacheCap) { key, _ in chainLeases[key] != nil }
        _ = trim(&headlinesReadings, cap: Self.headlinesCacheCap) { key, _ in headlinesLeases[key] != nil }
        _ = trim(&articleReadings, cap: Self.articleCacheCap) { key, _ in inFlightArticleKeys.contains(key) }
        _ = trim(&optionModelReadings, cap: Self.optionModelCacheCap) { key, _ in inFlightOptionModelKeys.contains(key) }
        _ = trim(&searchReadingsByQuery, cap: Self.searchCacheCap) { key, _ in key == inFlightSearchQueryKey || key == pendingSearchQuery?.key }

        if currentGenerationByKey.count > Self.generationsCacheCap {
            let target = Self.generationsCacheCap * 3 / 4
            for key in Array(currentGenerationByKey.keys) where activeTaskByGenerationKey[key] == nil {
                currentGenerationByKey.removeValue(forKey: key)
                if currentGenerationByKey.count <= target { break }
            }
        }
        if greeksOfBefore.count > max(Self.greeksCacheCap, greeksByContractId.count + 200) {
            greeksOfBefore = greeksOfBefore.filter { greeksByContractId[$0] != nil }
        }
    }

    static func barsGenKey(for key: MarketBarSeriesKey) -> String {
        let tdPart = key.tradeDate?.yyyymmdd ?? "live"
        return "bars|\(key.contract.id)|\(key.interval.rawValue)|\(key.extendedHours)|\(key.isLive)|\(tdPart)"
    }

    static func asBrokerError(_ error: any Error) -> BrokerError {
        if let brokerErr = error as? BrokerError {
            return brokerErr
        }
        // A question taken back is nothing to show in words of Swift.
        if error is CancellationError { return .noAnswerInTime }
        return .gatewayError(code: -1, message: error.localizedDescription)
    }
}
