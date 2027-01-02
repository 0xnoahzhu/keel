import Foundation
import KeelDomain
import KeelWire

/// How an `IBBroker` is set up. The times are IB's (`GATEWAY-FACTS.md`, `ANSWERS.md`); tests shorten them.
public struct IBBrokerConfiguration: Sendable {
    /// What the Connection pane shows. The transport of the client decides where it really connects to.
    public var host: String
    public var port: Int
    /// The orders of other programs are not pushed: Keel asks for them this often.
    public var openOrdersInterval: TimeInterval = 2.5
    /// A position comes twice after a fill, first without the commission in its cost.
    public var settleSeconds: TimeInterval = 0.3
    /// How long a new or changed order waits for IB's first word before it is shown as on its way.
    public var orderAnswerSeconds: TimeInterval = 3
    /// How long a closing order waits until the orders it takes the place of are cancelled.
    public var cancelAnswerSeconds: TimeInterval = 5
    /// How long a fill waits for its commission report.
    public var commissionSeconds: TimeInterval = 2
    /// How long the pieces of an answer may take in all.
    public var answerSeconds: TimeInterval = 60
    /// How long the answer about one option may take before it is asked for once more. It is there in two seconds, or it hangs (`A113`).
    public var optionAnswerSeconds: TimeInterval = 10
    /// How long the first account and positions may take before Keel goes on without them.
    public var loadSeconds: TimeInterval = 15
    /// How long a start or recovery waits for the finished orders (`reqCompletedOrders`) before going on without them (`A237`).
    public var finishedOrdersSeconds: TimeInterval = 2
    /// How long after an order is missing from two complete open-order lists in a row Keel waits for finished orders
    /// (`reqCompletedOrders`) before ending it from known fills or as unseen (`A240`).
    public var unseenEndSeconds: TimeInterval = 10
    /// The pauses between the attempts to connect again; the last one repeats.
    public var reconnectPauses: [TimeInterval] = [1, 2, 4, 8, 15, 30]
    public var autoReconnect = true
    /// How many one-time quotes are asked for at the same moment. The Gateway has about a hundred lines, and others need theirs.
    public var quotesAtOnce = 62
    /// How long a line that was refused may take to bring delayed prices before the person is told that there are none.
    public var delayedPriceSeconds: TimeInterval = 5

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

/// `KeelBroker` over IB Gateway: everything the app shows and asks for, through one `IBClient`.
///
/// One task reads what the client emits, in order, and is the only place that changes the picture of the account, the positions, the
/// orders and the lines. Requests with an answer (history, contract details, previews) wait for it beside that task. The app reads
/// the result as `BrokerEvent`s from a `BrokerEventHub` and never sees a wire type.
public actor IBBroker: KeelBroker {
    enum Milestone: Hashable {
        case positions
        case account
        case accountSummary
        case bars
        case mark(UUID)
        /// An order ended, or its cancellation was refused.
        case cancellation(String)

        /// Whether it stays reached until the next connection.
        var lasts: Bool {
            switch self {
            case .positions, .account, .accountSummary, .bars: true
            case .mark, .cancellation: false
            }
        }
    }

    enum Flush: Hashable {
        case account
        case positions
        case openOrders
        case completedOrders
        case knownEnds
        case unseenEnds
        case executions
        case fill(String)
        case quoteVenues
    }

    struct Outage {
        let lostAt: Date
        var attempts = 0
        /// Whether the connection itself was lost, not only IB's servers behind it.
        let isTransport: Bool
        let knownFills: Set<String>
        var minutesFilledIn: Set<Date> = []
        var fillsWereRead = true
        /// Whether IB's servers were away while the account was read for the first time: everything is asked for again when they are back.
        var isUnloaded = false
        /// Whether the lines the app reads were never opened.
        var hasNoLines = false
        /// Whether IBKR had named all positions before (`A96`): lines that were kept bring no second list.
        var hadPositions = false
        /// Whose fills are looked for afterwards (`A107`).
        var account: AccountNumber?
    }

    struct Fill {
        var execution: OrderExecution
        /// The number of the correction: IB repeats a corrected fill under the same id with a higher last part.
        var correction: Int
        var isPublished = false
        /// The fill as the app knows it.
        var told: OrderExecution?
    }

    /// Summary execution reported by IB for a combination (`BAG`) order as a whole, used only to reconcile combo order fill totals (`A240`).
    struct ComboFill {
        let permId: Int64
        let clientId: Int32
        let orderId: Int32
        let quantity: Decimal
        let price: Double
        let timestamp: Date
        let correction: Int
    }

    /// Somebody who waits for IB's first word on an order.
    struct OrderWaiter {
        /// Only an order that shows the change is an answer to it.
        let change: IBOrderRegistry.Entry.Change?
        /// Whether every part of the request left Keel.
        var isSent = false
        /// Whether the connection broke while it was leaving.
        var isLost = false
        /// Runs from the moment the request has left.
        var timer: Task<Void, Never>?
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// Something that left Keel and got no answer before the connection broke.
    struct LostAnswer {
        let ids: [String]
        let change: IBOrderRegistry.Entry.Change?
        let sentAt: Date
        /// All three lists (fills, open orders, finished orders) must be read at or after this sequence before resolving (`A237`).
        let afterSequence: Int
    }

    /// An exercise or a lapse that left Keel. IB confirms none, and may refuse one after a while.
    struct SentExercise {
        let request: OptionExerciseRequest
        let tradeDate: TradeDate
        /// The lists of finished orders know an exercise by this number alone.
        var permId: Int64?
    }

    /// What IB said about something just sent, and when.
    struct Doubt {
        let error: IBClassifiedError
        var at: Date
    }

    /// The question for the open orders: one at a time is on its way, because the end of its answer has no number.
    struct Sweep {
        let id: UUID
        var hasBegun = false
        let task: Task<Bool, Never>
    }

    /// A single in-flight list request (`reqCompletedOrders` or `reqExecutions`), bound to its `loadNumber` (`A237`).
    struct ListAsk {
        let id: UUID
        let loadNumber: Int
        let startedAt: Date
        let task: Task<Bool, Never>
    }

    let client: IBClient
    let hub = BrokerEventHub()
    /// Host and port change with `use(_:)`, between two connections.
    var configuration: IBBrokerConfiguration
    let clock: any KeelClock

    // The connection
    var connection: BrokerConnectionState = .disconnected
    var session: IBSessionSnapshot?
    var farms: [BrokerDataFarmStatus] = []
    /// The history has answered since its farm was said to be broken (`A110`).
    var hasHistoryAnswered = false
    var historyAwaySince: Date?
    /// The Gateway's own switch, as far as it has told. Keel's own stands in the client, where every message passes it.
    var isGatewayReadOnly = false
    /// Why there is no connection.
    var problem: GatewayProblem?
    var isPausedByCompetingSession = false
    var nightlyRestartMinute: Int?
    var budget = BrokerDataBudget()
    /// The place of every quote the app reads, by the id of its contract (`A97`).
    var quotePlaces: [String: QuotePlace] = [:]
    /// Monotonic version and serializer for `tellPlaces()` so older snapshots cannot overwrite newer rankings at `IBClient` (`A228`).
    var placesVersion: UInt64 = 0
    var sentPlacesVersion: UInt64 = 0
    var placesTask: Task<Void, Never>?
    /// Quote contract IDs whose last published `.marketLineChanged` told the app `hasLine: false` (`A228`).
    var quotesToldWithoutLine: Set<String> = []
    /// Depth and tape contract IDs whose last published `.marketLineChanged` told the app `hasLine: false` (`A234`).
    var depthsToldWithoutLine: Set<String> = []
    var tapesToldWithoutLine: Set<String> = []
    /// Who asks for its line next (`A118`).
    var quoteTurns = QuoteTurns()
    var delayedSymbols: Set<String> = []
    /// What the lines of this connection have brought.
    var dataSeen = IBDataSeen()
    var outage: Outage?
    /// An outage in which Keel has given up by itself, after a refusal that no attempt helps against. It goes on until a connection
    /// stands (`A107`).
    var unfinishedOutage: Outage?
    var isLoaded = false
    /// What was loaded has been told. Until then no single figure of the account goes out ahead of the news that it is shown.
    var isAnnounced = false
    var skippedMessages = 0
    /// What the client last said of itself.
    private(set) var clientState: IBClientSessionState = .disconnected(reason: .clientRequested)
    /// Every load and every recovery has a number. One that is not the latest any more changes nothing.
    var loadNumber = 0
    private var upstreamLosses = 0
    /// When the last message came over the connection that was lost.
    private var lastWord: Date?
    private var listener: Task<Void, Never>?
    private var reconnector: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var flushes: [Flush: Task<Void, Never>] = [:]
    private(set) var reached: Set<Milestone> = []
    private var milestoneWaiters: [Milestone: [UUID: CheckedContinuation<Void, Never>]] = [:]

    // The account
    /// The account the person picked. A Gateway of several accounts turns to it.
    private var wantedAccount: AccountNumber?
    var account: IBAccountAggregator?
    /// Request number of the active account summary subscription; older responses from a left account are ignored.
    var accountSummaryReqId: Int32?
    var positionBook = IBPositionBook(accountId: nil)
    var positionLines: [Int: Int32] = [:]
    var lastPositions: [Position] = []
    var lastFigures: AccountFigures?
    var fills: [String: Fill] = [:]
    var comboFills: [String: ComboFill] = [:]
    var fillOrder: [String] = []
    var hasReadFills = false
    /// Fills before this moment are no news.
    var firstLoad = Date.distantPast
    /// Tracks whether account-level live P&L has been published and whether an update arrived while unannounced (`A237`).
    var hadPublishedAccountPnL = false
    var pendingAccountPnL = false

    // Orders
    var book = IBContractBook()
    var registry = IBOrderRegistry(accountId: nil)
    /// Last unshown open orders published to the app for the active account (`A230`).
    var lastUnshownOrders: [UnshownOrder] = []
    var orderWaiters: [Int32: [UUID: OrderWaiter]] = [:]
    var lostAnswers: [LostAnswer] = []
    /// Why IB did not cancel an order, in its words.
    var cancelRefusals: [String: String] = [:]
    /// The orders whose cancel left Keel and is not answered yet: an error about one of them is a refusal of the cancel.
    var cancelsAsked: Set<String> = []
    /// When a contract last filled while IBKR had not named its position again, by `Contract.holdingKey` (A105).
    var fillsAheadOfPosition: [String: Date] = [:]
    /// What IB said about something just sent, with a code that can be a refusal or a warning: the orders tell which.
    var doubts: [Int32: Doubt] = [:]
    /// Words that can be the refusal of a change or a warning about it, until the change shows or does not.
    var changeDoubts: [Int32: IBClassifiedError] = [:]
    /// The option exercises of today, by their number.
    var exercises: [Int32: SentExercise] = [:]
    var lastSweep: Sweep?
    var finishedOrdersAsk: ListAsk?
    var fillsAsk: ListAsk?
    /// Earliest deadline currently scheduled on `flushes[.knownEnds]` (`A242`).
    var knownEndsDueAt: Date?
    /// Monotonic sequence incremented when an order's answer is lost; list reads capture it at start and publish on completion (`A237`).
    var listSequence = 0
    var fillsReadSequence = 0
    var ordersReadSequence = 0
    var finishedOrdersReadSequence = 0
    /// `false` when a Gateway in Read-Only mode refused to show orders.
    var canReadOrders = true
    /// Whether IBKR's list of open orders has come to its end on this connection (`A107`).
    var hasReadOrders = false
    /// Whether IBKR's list of finished orders has come to its end on this connection (`A220`).
    var hasReadFinishedOrders = false
    /// Set when a list read failed/timed out or an unseen end happened while connected, so polling retries once (`A240`).
    var needsFinishedOrdersRetry = false
    var needsFillsRetry = false

    // Lines
    var quoteLines: [String: QuoteLine] = [:]
    /// The lines that got a target, by its key. Some of them may have lost it since: `quoteIds(of:)` looks.
    var quoteIdsByTarget: [String: Set<String>] = [:]
    var depthLines: [String: DepthLine] = [:]
    /// Highest retired depth request number of recently closed contracts on this connection (`A183`).
    var retiredDepthReqIds: [String: Int32] = [:]
    /// Optional test hook invoked in `renewBooks()` right after `resetBook()` and before `client.renewMarketDepth(target:)` (`A183`).
    var onBeforeDepthRenew: (@Sendable (String) async -> Void)?
    /// Optional test hook invoked in `openAtClient` right before `client.subscribeLiveBars(streamKey:)` (`A228`).
    var onBeforeSubscribeLiveBars: (@Sendable () async -> Void)?
    var tapeLines: [String: TapeLine] = [:]
    /// The time of the newest print the app has of a contract, also after its tape was closed (`A116`).
    var newestPrints: [String: Int64] = [:]
    var unsettled: Set<LineKey> = []
    var settlers: [LineKey: Task<Void, Never>] = [:]
    enum BarOpenState {
        case opening
        case opened
        case endedBeforeSubscribe
    }

    var barLines: [IBLiveBarStreamKey: BarLine] = [:]
    /// Tracks in-flight `openAtClient` tasks so an `endReader` that reaches `IBClient` first cannot leak a live-bar line (`A228`).
    var barOpens: [UUID: BarOpenState] = [:]
    var secondLines: [SecondKey: SecondLine] = [:]
    var isAskingForDelayed = false
    /// The one request that switches the session to delayed data (`PRF-candles-13`): every renewed quote waits for it first.
    var delayedTypeTask: Task<Void, Never>?
    /// Quotes that were refused live and delayed, by the key of their target.
    var refusedTwice: Set<String> = []
    /// The one-time quotes that wait for their answer, and those the Gateway may still hold a line for.
    var snapshotsRunning = 0
    var snapshotsHeld: Set<Int32> = []
    var snapshotWaiters: [CheckedContinuation<Void, Never>] = []
    /// How often in a row the contract of a line could not be looked up.
    var lookupFailures: [LineKey: Int] = [:]
    /// Lines that were refused a moment ago: when no delayed price comes, the person is told.
    var awaitedDelayed: Set<IBSubscriptionTarget> = []

    // Reference data
    var contractLookups: [String: Task<Contract, any Error>] = [:]
    var priceRules: [Int: PriceIncrementRule] = [:]
    var schedules: [String: (day: TradeDate, schedule: SessionSchedule)] = [:]
    /// What IB said of a stock on the exchange `EARLY`.
    var aroundTheClock: [String: (day: TradeDate, hours: AroundTheClockHours)] = [:]
    /// The candles of `EARLY`, over for the running trade date: one question a trade date (`IBBroker+OneQuestion.swift`).
    var earlyCandles: [EarlyCandlesKey: EarlyCandles] = [:]
    var borrowFees: [String: (day: TradeDate, percent: Double?)] = [:]
    /// The letters of the exchanges, by the code of their map (`A92`).
    var venueLetters: [String: VenueLetters] = [:]
    /// The numbers of the contracts whose newest candles IBKR holds back (`2188`).
    var lateCandles: Set<Int32> = []
    /// The listings whose facts are open: their lines carry more.
    var symbolsWithOpenFacts: Set<String> = []
    /// What the columns of the positions show of a listing (`A123`).
    var columnFigures: [String: Set<LineFigures>] = [:]
    /// This Gateway does not know a tick of an auction or of a fund's value. Nobody asks for them again.
    var hasRefusedFigures = false
    /// The searches for the dates of earnings that run, and those that wait.
    var earningsScans = 0
    var earningsWaiters: [CheckedContinuation<Void, Never>] = []
    /// Hours whose calendar IBKR has been asked for (A118).
    var schedulesOnTheWay: [String: Task<SessionSchedule, Never>] = [:]
    /// Two pages that open together ask for it once (`A100`).
    var borrowFeesOnTheWay: [String: Task<(percent: Double?, isOpen: Bool), Never>] = [:]
    /// The strikes of the expiries that were looked at on this trade date, and those on their way (`A113`), by symbol and expiry.
    var optionListings: [String: OptionListing] = [:]
    var strikeSearches: [String: StrikeSearch] = [:]
    let listingKeeper: (any OptionListingKeeper)?
    var optionParts: [String: (day: TradeDate, parts: [IBSecDefOptParameterEvent])] = [:]
    var optionPartsOnTheWay: [String: Task<[IBSecDefOptParameterEvent], any Error>] = [:]
    /// Questions for one exact option that somebody waits for.
    var exactQuestions = 0
    /// Options whose quote was refused by their description: they are looked up first.
    var numberedOnly: Set<String> = []
    /// Contracts IB gave no details of.
    var unknownConIds: Set<Int32> = []
    var providers: [NewsProvider]?
    var headlinesById: [String: NewsHeadline] = [:]
    var headlinesByText: [String: NewsHeadline] = [:]
    private var lastReadOnlyQuestion = Date.distantPast
    private static let readOnlyQuestionSeconds: TimeInterval = 30
    var bulletinList: [ExchangeBulletin] = []

    public init(client: IBClient, configuration: IBBrokerConfiguration, listingKeeper: (any OptionListingKeeper)? = nil) {
        self.client = client
        self.listingKeeper = listingKeeper
        self.configuration = configuration
        clock = client.clock
    }

    deinit {
        listener?.cancel()
        reconnector?.cancel()
        poller?.cancel()
        finishedOrdersAsk?.task.cancel()
        fillsAsk?.task.cancel()
        for flush in flushes.values { flush.cancel() }
        for line in depthLines.values { line.gapRenewalTask?.cancel() }
    }

    // MARK: - Connection

    public nonisolated func events() -> AsyncStream<BrokerEvent> { hub.subscribe() }

    public nonisolated func eventFeed() -> BrokerEventFeed { hub.feed() }

    public func connectionState() async -> BrokerConnectionState { connection }

    public func hasOpenSession() async -> Bool {
        if connection.isConnected { return true }
        return await client.state.isUpstreamHealthy
    }

    public func gatewayInfo() async -> GatewayInfoSnapshot { makeGatewayInfo() }

    // MARK: - Accounts

    public func accounts() async -> [BrokerAccount] {
        let named = (session?.managedAccounts ?? []).compactMap { try? AccountNumber($0) }
        return named.map { BrokerAccount(number: $0, host: configuration.host, port: configuration.port) }
    }

    public func showAccount(_ number: AccountNumber) async throws {
        guard number != account?.accountId || !connection.isConnected else { return }
        wantedAccount = number
        let isHere = connection.isConnected && session?.managedAccounts.contains(number.text) == true
        noteWanted(number, isHere: isHere)
        do { try await go(to: number, isHere: isHere) } catch {
            noteNotReached(number, error)
            throw error
        }
    }

    private func go(to number: AccountNumber, isHere: Bool) async throws {
        if isHere, let session {
            // The same Gateway has it: the market data goes on, only the account changes.
            let load = beginLoad()
            do {
                try await self.load(session, isNewConnection: false, isRecovery: false, number: load)
            } catch {
                if load == loadNumber { await endConnection() }
                throw Self.brokerError(error)
            }
            return
        }
        await disconnect()
        do { try await connect(only: number) } catch BrokerError.gatewayProblem(.clientNumberInUse) {
            throw BrokerError.accountNotReachable(number)
        }
    }

    public func connect() async throws { try await connect(only: nil) }

    /// `only`: the person asked for this account. A Gateway that is signed in to another one is left again.
    private func connect(only wanted: AccountNumber?) async throws {
        guard !connection.isConnected else { return }
        // IB Gateway is there and says by itself when IBKR is back. Another connection would only end this one.
        if wanted == nil, isWaitingForServers { return }
        // IBKR has come back behind this connection, and what it has is being loaded: another connection would end that.
        if wanted == nil, reconnector != nil, let outage, !outage.isTransport { return }
        // A session is already open and loading at this address: leave it alone (`A237`).
        if wanted == nil, await client.state.isUpstreamHealthy { return }
        reconnector?.cancel()
        reconnector = nil
        let isRecovery = outage != nil
        if isRecovery { countAttempt() }
        noteOpening(isRecovery: isRecovery)
        if listener == nil {
            let events = await client.events()
            listener = Task { [weak self] in
                for await event in events { await self?.handle(event) }
            }
        }
        // Before the first request: its answers can be here before the call returns.
        let number = beginLoad()
        do {
            let snapshot = isRecovery ? try await client.reconnect(replaySubscriptions: false) : try await openFirst(number: number)
            if let wanted, !snapshot.managedAccounts.contains(wanted.text) { throw BrokerError.accountNotReachable(wanted) }
            try await load(snapshot, isNewConnection: true, isRecovery: isRecovery, number: number)
        } catch {
            let told = await failed(error)
            if number == loadNumber {
                note(told)
                if isRecovery, !Self.isFinal(told, isRecovery: true) {
                    hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
                    startReconnecting(afterAMiss: true)
                } else {
                    await endConnection()
                }
            }
            throw told
        }
        // IB's servers may be away: then the lines are opened when they are back.
        guard connection.isConnected else { return }
        await finishOutage(preserved: false, alreadyWaited: true)
    }

    /// The first attempt. A number that another connection holds is freed a moment after that one has ended: five times, a second apart.
    private func openFirst(number: Int) async throws -> IBSessionSnapshot {
        var attempt = 1
        while true {
            do { return try await client.connect() } catch {
                guard attempt < 5, Self.problem(of: error) == .clientNumberInUse else { throw error }
                attempt += 1
                try await clock.sleep(seconds: 1)
                try requireLatest(number)
            }
        }
    }

    private func beginLoad() -> Int {
        loadNumber += 1
        reached = []
        // Nothing of the lines goes out before the connection that brings them is told (A232).
        isAnnounced = false
        bufferedLineEvents = []
        return loadNumber
    }


    public func disconnect() async {
        await endConnection(isWanted: true)
    }

    /// When nobody asked for the end, what was lost before it is still an outage, and the next connection that stands ends it.
    func endConnection(isWanted: Bool = false) async {
        unfinishedOutage = isWanted ? nil : outage ?? unfinishedOutage
        loadNumber += 1
        reconnector?.cancel()
        reconnector = nil
        poller?.cancel()
        poller = nil
        finishedOrdersAsk?.task.cancel()
        finishedOrdersAsk = nil
        fillsAsk?.task.cancel()
        fillsAsk = nil
        outage = nil
        isLoaded = false
        isAnnounced = false
        bufferedLineEvents = []
        hasReadFills = false
        hasReadOrders = false
        hasReadFinishedOrders = false
        needsFinishedOrdersRetry = false
        needsFillsRetry = false
        fillsReadSequence = 0
        ordersReadSequence = 0
        finishedOrdersReadSequence = 0
        hadPublishedAccountPnL = false
        pendingAccountPnL = false
        connection = .disconnected
        accountSummaryReqId = nil
        cancelRefusals = [:]
        clearLoginState(keepNightlyRestart: !isWanted)
        if isWanted { newestPrints = [:] }
        for flush in flushes.values { flush.cancel() }
        flushes = [:]
        loseOrderAnswers()
        abandonWaits()
        giveBackAllSnapshots()
        forgetDepthConnectionRequests()
        barOpens.removeAll()
        if isWanted {
            quotesToldWithoutLine.removeAll()
            depthsToldWithoutLine.removeAll()
            tapesToldWithoutLine.removeAll()
        }
        await client.disconnect()
        farms = farms.map { BrokerDataFarmStatus(name: $0.name, connectivity: .broken, statusCode: $0.statusCode, detail: $0.detail) }
        hub.publish([.connectionChanged(.disconnected), .gatewayInfoUpdated(makeGatewayInfo())])
    }

    /// Clears state that belongs to one IBKR login or connection, leaving shared contract caches and open app readers intact.
    func clearLoginState(keepNightlyRestart: Bool) {
        delayedSymbols.removeAll()
        dataSeen = IBDataSeen()
        lateCandles.removeAll()
        refusedTwice.removeAll()
        awaitedDelayed.removeAll()
        hasRefusedFigures = false
        providers = nil
        headlinesById.removeAll()
        headlinesByText.removeAll()
        bulletinList.removeAll()
        isAskingForDelayed = false
        delayedTypeTask?.cancel()
        delayedTypeTask = nil
        lookupFailures.removeAll()
        unknownConIds.removeAll()
        hasHistoryAnswered = false
        historyAwaySince = nil
        isGatewayReadOnly = false
        lastReadOnlyQuestion = .distantPast
        isPausedByCompetingSession = false
        borrowFees.removeAll()
        for task in borrowFeesOnTheWay.values { task.cancel() }
        borrowFeesOnTheWay.removeAll()
        for key in barLines.keys {
            barLines[key]?.isLate = false
            barLines[key]?.isTakenElsewhere = false
            barLines[key]?.endings = 0
        }
        if !keepNightlyRestart {
            nightlyRestartMinute = nil
            skippedMessages = 0
        }
    }

    /// Asks for everything the app needs before it shows an account, and publishes it in one go.
    private func load(_ opened: IBSessionSnapshot, isNewConnection: Bool, isRecovery: Bool, number: Int) async throws {
        await catchUp()
        // Everything said up to here has been read. What the connection began with is older: IB Gateway speaks of its farms in the same
        // moment, and one that has gone since then would count as there for as long as nothing else is said of it.
        let snapshot = await client.state.session ?? opened
        try requireLatest(number)
        let losses = upstreamLosses
        let named = snapshot.managedAccounts.compactMap { try? AccountNumber($0) }
        guard let accountId = named.first(where: { $0 == wantedAccount }) ?? named.first else {
            throw BrokerError.gatewayError(code: 0, message: "No account was named.")
        }
        let former = account?.accountId
        let isAnother = former != nil && former != accountId
        let isNewLogin = former.map { !named.contains($0) } ?? false
        // What was sent when the connection broke may never have arrived: the lists of orders decide.
        registry.doubtUnanswered(book: book)
        cancelsAsked = []
        fillsAheadOfPosition = [:]
        // A new connection can know a contract that the one before did not.
        unknownConIds = []
        // What IBKR said to the login before is not said to this one. Another account of the same login keeps it (A232).
        if isNewLogin { clearLoginState(keepNightlyRestart: false) }
        session = snapshot
        farms = snapshot.farms
        // What a history answered over the connection before says nothing of this one.
        if farms.historyFarm?.connectivity == .broken { (hasHistoryAnswered, historyAwaySince) = (false, clock.now) }
        isGatewayReadOnly = snapshot.isReadOnlyAPI
        isPausedByCompetingSession = snapshot.isPausedByCompetingSession
        canReadOrders = true
        hasReadFills = false
        hasReadOrders = false
        hasReadFinishedOrders = false
        needsFinishedOrdersRetry = false
        needsFillsRetry = false
        fillsReadSequence = 0
        ordersReadSequence = 0
        finishedOrdersReadSequence = 0
        // Keel gave up in the middle of an outage, and somebody has connected anew: it is the same outage.
        if outage == nil, var unfinished = unfinishedOutage {
            (unfinished.isUnloaded, unfinished.hasNoLines) = (false, true)
            outage = unfinished
        }
        unfinishedOutage = nil
        let goesOn = outage != nil && !isAnother
        if former != accountId {
            if let former, isAnother {
                let wasLoaded = isLoaded
                // What is asked for the account before ends first: its answers have nowhere to go any more.
                isLoaded = false
                isAnnounced = false
                for flush in flushes.values { flush.cancel() }
                flushes = [:]
                knownEndsDueAt = nil
                poller?.cancel()
                poller = nil
                loseOrderAnswers()
                // Wire unsubscribes are only for switching accounts on an existing socket (`showAccount`), never on a fresh reconnect socket.
                if !isRecovery, wasLoaded {
                    await leave(former)
                    try requireLatest(number)
                } else {
                    forget(.positions)
                    forget(.account)
                    forget(.accountSummary)
                }
            }
            account = IBAccountAggregator(accountId: accountId)
            accountSummaryReqId = nil
            noteShown(accountId, after: former)
            positionBook = IBPositionBook(accountId: accountId)
            registry = IBOrderRegistry(accountId: accountId, log: log, clock: clock)
            lastUnshownOrders = []
            lostAnswers = []
            cancelRefusals = [:]
            // IBKR can still refuse those of the other accounts of this login. Another login has numbers of its own.
            exercises = exercises.filter { named.contains($0.value.request.accountId) }
            (doubts, changeDoubts) = ([:], [:])
            (fills, comboFills, fillOrder, positionLines, lastFigures, lastPositions) = ([:], [:], [], [:], nil, [])
            (hadPublishedAccountPnL, pendingAccountPnL) = (false, false)
        }
        if isNewConnection {
            prepareMarketLinesForNewConnection(isNewLogin: isNewLogin)
        }
        // Asked first and not waited for: TWS gives no such answer (`A201`). Without it Keel goes on with what it knows, and 321 says it
        // when the API is read-only.
        Task { [weak self] in await self?.readSettingsOfGateway(number) }
        // Ask anew on every new connection and every account change, only after `managedAccounts` has named the account.
        if !goesOn { firstLoad = clock.now }
        positionLines = [:]
        try await client.subscribePositions()
        try await client.subscribeAccountUpdates(account: accountId.text)
        accountSummaryReqId = try await client.subscribeAccountSummary(tags: IBAccountAggregator.summaryTags)
        _ = try await client.subscribePnL(account: accountId.text)
        try await client.subscribeNewsBulletins()
        for milestone in [Milestone.positions, .account, .accountSummary] where clientState.isUpstreamHealthy {
            await reach(milestone, within: configuration.loadSeconds)
        }
        if let currency = account?.foreignCurrency {
            let error = BrokerError.accountNotInDollars(currency: currency)
            (lastFigures, lastPositions) = (nil, [])
            hub.publish(.brokerNotice(code: 0, message: error.description, timestamp: clock.now))
            throw error
        }
        await readOrdersAndFills()
        // The lines are opened before the load is told: an order that ends meanwhile is news, not a part of the lists (A232).
        let endsOfTheLists = Set(registry.finished.map(\.id))
        if clientState.isUpstreamHealthy {
            // An option that IBKR takes long to name holds up neither the account nor the stocks: its name follows (`A113`).
            let names = Milestone.mark(UUID())
            await reach(names, within: Self.secondsForNames) {
                let isNew = await self.learnGuessedContracts()
                await self.arrive(names)
                if isNew { await self.later(.positions) }
            }
        }
        let latestBudget = await client.currentDataBudget()
        await catchUp()
        // Much time went by. Only the client knows whether this still is the connection that was loaded, and nothing waits between its
        // answer and the new state: what happens later finds a loaded broker.
        let now = await client.state
        try requireLatest(number)
        // The settings have come by now, where the program gives any.
        if now.session?.isReadOnlyAPI == true { isGatewayReadOnly = true }
        guard now.isConnectedToGateway, let state = connectedState() else { throw BrokerError.notConnected }
        problem = nil
        budget = latestBudget
        isLoaded = true
        guard now.isUpstreamHealthy, losses == upstreamLosses else {
            outage = Outage(
                lostAt: outage?.lostAt ?? clock.now, attempts: outage?.attempts ?? 0, isTransport: false,
                knownFills: outage?.knownFills ?? Set(fills.keys), isUnloaded: true, hasNoLines: true,
                account: outage == nil ? accountId : outage?.account
            )
            if !now.isUpstreamHealthy { problem = .serversAway }
            connection = .reconnecting(lostAt: outage?.lostAt ?? clock.now, attempt: max(1, outage?.attempts ?? 1))
            hub.publish([.connectionChanged(connection), .gatewayInfoUpdated(makeGatewayInfo())])
            // They were away for a moment only, and what was asked for in it got no answer.
            if now.isUpstreamHealthy { startReconnecting(isDue: true) }
            return
        }
        connection = state
        outage?.isUnloaded = false
        outage?.hasNoLines = false
        await followPositions()
        guard number == loadNumber, connection.isConnected else { throw BrokerError.notConnected }
        if isNewConnection {
            await resolveLostAnswers()
            let lines = Milestone.mark(UUID())
            await reach(lines, within: configuration.loadSeconds) {
                await self.openLinesAgain(all: true)
                await self.arrive(lines)
            }
            if outage != nil { await waitForBarHistories() }
            await catchUp()
            guard number == loadNumber, connection.isConnected else { throw BrokerError.notConnected }
        }
        publishEverything(endsOfTheLists: endsOfTheLists)
        startPolling()
    }

    /// Whether orders are refused, and when the program starts anew every day. IB Gateway says so; from TWS nothing comes, and the row in
    /// Settings is absent.
    private func readSettingsOfGateway(_ number: Int) async {
        let config = await log.attempt("read the settings of IB Gateway") { try await client.fetchConfig() }
        guard number == loadNumber else { return }
        let former = nightlyRestartMinute
        isGatewayReadOnly = isGatewayReadOnly || config?.api?.settings?.readOnlyApi == true
        nightlyRestartMinute = config?.lockAndExit.flatMap(Self.restartMinute)
        // The load tells of it at its end; an answer that came later is told by itself.
        if isAnnounced, connection.isConnected, config != nil || former != nil { hub.publish(.gatewayInfoUpdated(makeGatewayInfo())) }
    }

    /// The Read-Only API of IB Gateway can be switched off while Keel is connected, and the Gateway does not say so (`JN4-F1`).
    private func askWhetherStillReadOnly() async {
        guard isGatewayReadOnly, connection.isConnected, clock.now.timeIntervalSince(lastReadOnlyQuestion) >= Self.readOnlyQuestionSeconds else { return }
        lastReadOnlyQuestion = clock.now
        let number = loadNumber
        guard let config = try? await client.fetchConfig(), number == loadNumber, connection.isConnected,
              config.api?.settings?.readOnlyApi == false else { return }
        log.write(.gateway, "read-only-off", [:])
        isGatewayReadOnly = false
        canReadOrders = true
        await readOrdersAndFills()
        guard number == loadNumber, connection.isConnected else { return }
        hub.publish([.gatewayInfoUpdated(makeGatewayInfo())] + orderLists)
    }

    /// Ends the lines of an account that is not shown any more.
    private func leave(_ former: AccountNumber) async {
        forget(.positions)
        forget(.account)
        forget(.accountSummary)
        accountSummaryReqId = nil
        for number in positionLines.keys.compactMap({ Int32(exactly: $0) }) {
            try? await client.unsubscribePnLSingle(account: former.text, conId: number)
        }
        try? await client.unsubscribePnL(account: former.text)
        try? await client.unsubscribeAccountSummaries()
        try? await client.unsubscribeAccountUpdates(account: former.text)
        try? await client.unsubscribePositions()
    }

    /// The fills come first: they name the permanent number of an order whose answer was lost. While IB's servers are away nobody
    /// answers, so nothing is asked. Each list is bounded so a silent answer holds up neither start nor recovery (`A116`, `A237`).
    private func readOrdersAndFills() async {
        let number = loadNumber
        if clientState.isUpstreamHealthy {
            outage?.fillsWereRead = false
            let fillsMark = Milestone.mark(UUID())
            await reach(fillsMark, within: configuration.loadSeconds) {
                let areRead = await self.readFills()
                await self.noteFillsReadForOutage(areRead, number: number)
                await self.arrive(fillsMark)
            }
        }
        if clientState.isUpstreamHealthy {
            // A silent list holds the account up for `loadSeconds`, not for the whole patience of a question: it follows when it comes,
            // and until then the app says that it is not there (`A116`).
            let orders = Milestone.mark(UUID())
            await reach(orders, within: configuration.loadSeconds) {
                await self.sweepOpenOrders()
                await self.arrive(orders)
            }
        }
        if clientState.isUpstreamHealthy {
            // Finished orders wait at most `finishedOrdersSeconds`, then start/recovery goes on and the list follows when it comes (`A237`).
            let finished = Milestone.mark(UUID())
            await reach(finished, within: configuration.finishedOrdersSeconds) {
                await self.readFinishedOrders()
                await self.arrive(finished)
            }
        }
    }

    private func noteFillsReadForOutage(_ areRead: Bool, number: Int) {
        guard number == loadNumber else { return }
        outage?.fillsWereRead = areRead
    }

    private func requireLatest(_ number: Int) throws {
        guard number == loadNumber, !Task.isCancelled else { throw BrokerError.notConnected }
    }

    /// Nobody answers any more what was asked before the connection or IB's servers were lost.
    private func abandonWaits() {
        for milestone in Array(milestoneWaiters.keys) {
            if case .mark = milestone { continue }
            for waiter in (milestoneWaiters.removeValue(forKey: milestone) ?? [:]).values { waiter.resume() }
        }
    }

    /// Line events arriving while `openLinesAgain` runs before `publishEverything()` wait until `.connectionChanged` has gone out.
    var bufferedLineEvents: [BrokerEvent] = []

    func publishLine(_ event: BrokerEvent) {
        if isAnnounced {
            hub.publish(event)
        } else {
            bufferedLineEvents.append(event)
        }
    }

    func publishLines(_ events: [BrokerEvent]) {
        guard !events.isEmpty else { return }
        if isAnnounced {
            hub.publish(events)
        } else {
            bufferedLineEvents.append(contentsOf: events)
        }
    }

    /// - Parameter endsOfTheLists: the ends that are only told as a part of the lists; all of them when `nil`.
    private func publishEverything(endsOfTheLists: Set<String>? = nil) {
        isAnnounced = true
        if let latest = connectedState() { connection = latest }
        lastPositions = currentPositions()
        lastUnshownOrders = registry.unshownOpen
        let lineEvents = bufferedLineEvents
        bufferedLineEvents = []
        var events: [BrokerEvent] = [.connectionChanged(connection), .gatewayInfoUpdated(makeGatewayInfo())]
        if let figures = makeFigures() {
            lastFigures = figures
            events.append(.accountUpdated(figures))
        }
        if pendingAccountPnL, hadPublishedAccountPnL, let account {
            pendingAccountPnL = false
            events.append(.accountPnLUpdated(accountId: account.accountId, pnl: account.livePnL))
        } else {
            pendingAccountPnL = false
        }
        // Until IBKR has named them all, no list is a list without positions.
        if let account, reached.contains(.positions) || !lastPositions.isEmpty {
            events.append(.positionsUpdated(accountId: account.accountId, positions: lastPositions))
        }
        events += orderLists
        events += lineEvents
        for finished in registry.finished where endsOfTheLists?.contains(finished.id) ?? true { registry.markEndPublished(finished.id) }
        hub.publish(events)
        // Fills that came while the app was not looking.
        for key in fillOrder {
            if fills[key]?.execution.commission != nil || fills[key]?.isPublished == true {
                publishFill(key)
            } else {
                later(.fill(key), after: configuration.commissionSeconds)
            }
        }
        scheduleUnseenEnds()
        scheduleKnownEnds()
    }

    func connectedState() -> BrokerConnectionState? {
        guard let session, let accountId = account?.accountId else { return nil }
        return .connected(
            accountId: accountId, mode: accountId.mode, serverVersion: Int(session.serverVersion.rawValue),
            readOnly: isReadOnly, farms: farms
        )
    }

    func makeGatewayInfo() -> GatewayInfoSnapshot {
        let version = session.map { Int($0.serverVersion.rawValue) } ?? 0
        return GatewayInfoSnapshot(
            host: configuration.host, port: configuration.port, clientId: Int(clamping: session?.clientId ?? 0),
            accountId: account?.accountId, serverVersion: version,
            gatewayVersionLabel: version > 0 ? String(version) : "",
            isReadOnlyAPI: isGatewayReadOnly, nightlyRestartMinuteET: nightlyRestartMinute,
            nightlyRestartLabel: nightlyRestartMinute.map { KeelFormat.timeOfDay(minute: $0) },
            autoReconnect: configuration.autoReconnect, usEquitiesPermission: permission(of: .stocks),
            usOptionsPermission: permission(of: .options),
            delayedSymbols: delayedSymbols.sorted(), farms: farms, budget: budget,
            unreadMessages: skippedMessages, readOnlyReasons: readOnlyReasons, problem: problem, showsOrders: canReadOrders,
            knowsPositions: hasReached(.positions), knowsOrders: hasReadOrders, knowsFinishedOrders: hasReadFinishedOrders,
            dataSeen: connection.isConnected ? dataSeen.forSettings : BrokerDataSeen()
        )
    }

    /// `11:45` and `PM` as a minute of the day.
    static func restartMinute(_ config: IBLockAndExitConfig) -> Int? {
        guard config.isAutoRestart, let time = config.autoLogoffTime else { return nil }
        return IBTimeText.minuteOfDay(typed: "\(time) \(config.autoLogoffPeriod ?? "")")
    }

    // MARK: - Losing and finding the connection

    func connectionLost(isTransport: Bool, at lostAt: Date) {
        // Lost again before the last recovery was through: it is the same outage, but maybe of the other kind.
        outage = Outage(
            lostAt: outage?.lostAt ?? lostAt, attempts: outage?.attempts ?? 0, isTransport: isTransport,
            knownFills: outage?.knownFills ?? Set(fills.keys), isUnloaded: outage?.isUnloaded ?? false,
            hasNoLines: outage?.hasNoLines ?? false, hadPositions: outage?.hadPositions == true || hasReached(.positions),
            account: outage == nil ? account?.accountId : outage?.account
        )
        // Hold back line events on a transport loss (A232), and hold back live account/position P&L until connected again (`A237`).
        if isTransport {
            isAnnounced = false
            bufferedLineEvents = []
        }
        pendingAccountPnL = false
        forget(.positions)
        forget(.account)
        forget(.accountSummary)
        accountSummaryReqId = nil
        hasReadFills = false
        hasReadOrders = false
        hasReadFinishedOrders = false
        needsFinishedOrdersRetry = false
        needsFillsRetry = false
        fillsReadSequence = 0
        ordersReadSequence = 0
        finishedOrdersReadSequence = 0
        finishedOrdersAsk?.task.cancel()
        finishedOrdersAsk = nil
        fillsAsk?.task.cancel()
        fillsAsk = nil
        cancelLater(.unseenEnds)
        cancelLater(.knownEnds)
        registry.resetMissingCounts()
        poller?.cancel()
        poller = nil
        loseOrderAnswers()
        abandonWaits()
        clearBooks()
        quotesOutlivedTheConnection()
        expectBarHistories()
        // The next login may see something else.
        if isTransport { clearLoginState(keepNightlyRestart: true) } else { problem = .serversAway }
        connection = .reconnecting(lostAt: outage?.lostAt ?? lostAt, attempt: max(1, outage?.attempts ?? 1))
        // The reason first: the line above the pages names it from its first moment on.
        hub.publish([.gatewayInfoUpdated(makeGatewayInfo()), .connectionChanged(connection)])
        if isTransport {
            giveBackAllSnapshots()
            startReconnecting()
        }
    }

    /// `afterAMiss`: the person has just tried, and nobody was there. The pauses go on where they were.
    /// `isDue`: IBKR is back behind a connection that stands. One load is due then, whatever `Reconnect automatically` says: no
    /// connection is made for it (`JN4-F2`).
    func startReconnecting(afterAMiss: Bool = false, isDue: Bool = false) {
        guard configuration.autoReconnect || isDue, reconnector == nil, let outage else { return }
        let first = afterAMiss ? outage.attempts : 0
        reconnector = Task { [weak self] in
            var step = first
            while !Task.isCancelled {
                guard let self, await self.tryToReconnect(step: step, isDue: isDue && step == first) else { return }
                step += 1
            }
        }
    }

    /// Whether only IB's servers are away, behind a connection that stands.
    private var isWaitingForServers: Bool {
        guard let outage, !outage.isTransport, case .upstreamOutage = clientState else { return false }
        return true
    }

    /// One more attempt of this outage, whoever makes it.
    private func countAttempt() {
        guard let current = outage else { return }
        outage?.attempts = current.attempts + 1
        connection = .reconnecting(lostAt: current.lostAt, attempt: current.attempts + 1)
        hub.publish(.connectionChanged(connection))
    }

    /// One attempt. Returns whether another one is needed.
    private func tryToReconnect(step: Int, isDue: Bool) async -> Bool {
        let pauses = configuration.reconnectPauses
        guard let last = pauses.last else { return false }
        let pause = step < pauses.count ? pauses[step] : last
        guard (try? await clock.sleep(seconds: pause)) != nil, let lostAt = outage?.lostAt else { return false }
        // Switched off while this one waited.
        guard configuration.autoReconnect || isDue else {
            reconnector = nil
            return false
        }
        countAttempt()
        let attempt = outage?.attempts ?? 1
        log.write(.gateway, "coming-back", ["attempt": attempt, "lostAt": lostAt, "pause": pause])
        let number = beginLoad()
        do {
            let snapshot = try await client.reconnect(replaySubscriptions: false)
            try await load(snapshot, isNewConnection: true, isRecovery: true, number: number)
        } catch {
            let told = await failed(error)
            log.write(.gateway, "still-away", ["attempt": attempt, "why": String(describing: told)])
            guard number == loadNumber, !Task.isCancelled, outage != nil else { return false }
            note(told)
            guard !Self.isFinal(told, isRecovery: true) else {
                await endConnection()
                return false
            }
            hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
            return true
        }
        // Connected to a Gateway whose own connection is away: it says when that is back.
        guard connection.isConnected else {
            reconnector = nil
            if clientState.isUpstreamHealthy { startReconnecting(isDue: true) }
            return false
        }
        reconnector = nil
        await finishOutage(preserved: false, alreadyWaited: true)
        return false
    }

    /// IB's servers came back behind a connection that held.
    private func upstreamRestored(_ summary: BrokerOutageRecoverySummary) async {
        guard let current = outage, !current.isTransport, !connection.isConnected else { return }
        guard !current.isUnloaded else { return startReconnecting(isDue: true) }
        // Beside the reading task: what is asked for here comes back through it.
        Task { [weak self] in await self?.recoverUpstream(preserved: summary.subscriptionsPreservedByGateway) }
    }

    private func recoverUpstream(preserved: Bool) async {
        guard outage?.isTransport == false else { return }
        loadNumber += 1
        let number = loadNumber
        hasReadFills = false
        hasReadOrders = false
        hasReadFinishedOrders = false
        needsFinishedOrdersRetry = false
        needsFillsRetry = false
        fillsReadSequence = 0
        ordersReadSequence = 0
        finishedOrdersReadSequence = 0
        if !preserved {
            // The client asked for the positions and the account again.
            for milestone in [Milestone.positions, .account] where clientState.isUpstreamHealthy {
                await reach(milestone, within: configuration.loadSeconds)
            }
        } else {
            await askForPositionsAgain()
        }
        await readOrdersAndFills()
        if preserved { await askForPositionsAfterFills() }
        await catchUp()
        let now = await client.state
        // Lost once more: the next word of the Gateway starts this anew.
        guard number == loadNumber, outage?.isTransport == false, now.isUpstreamHealthy, let state = connectedState() else { return }
        if problem == .serversAway { problem = nil }
        connection = state
        await followPositions()
        guard number == loadNumber, connection.isConnected else { return }
        publishEverything()
        startPolling()
        await resolveLostAnswers()
        let lines = Milestone.mark(UUID())
        await reach(lines, within: configuration.loadSeconds) {
            await self.openLinesAgain(all: false)
            await self.arrive(lines)
        }
        if preserved {
            await renewSilentQuotes()
            await renewBooks()
        }
        await finishOutage(preserved: preserved)
    }

    private func finishOutage(preserved: Bool, alreadyWaited: Bool = false) async {
        if !preserved, !alreadyWaited {
            await waitForBarHistories()
            await catchUp()
        }
        guard let ended = outage, connection.isConnected else { return }
        outage = nil
        askForBarsThatWereNotKept(preserved: preserved)
        let now = clock.now
        // Another account can be signed in now: its fills of before the outage were not missed (`A107`). Fills carry whole seconds.
        let lostAt = ended.lostAt.timeIntervalSince1970.rounded(.down)
        let missed = ended.account != account?.accountId ? 0 : fills.count {
            $0.value.execution.timestamp.timeIntervalSince1970 >= lostAt && !ended.knownFills.contains($0.key)
        }
        var events: [BrokerEvent] = [
            .outageRecovered(BrokerOutageRecoverySummary(
                lostAt: ended.lostAt, restoredAt: now, retryAttempts: max(1, ended.attempts), backfilledBarsCount: ended.minutesFilledIn.count,
                missedFillsCount: missed, subscriptionsPreservedByGateway: preserved, fillsWereRead: ended.fillsWereRead
            ))
        ]
        if ended.isTransport, isNightlyRestart(ended.lostAt) {
            events.append(.nightlyRestart(restartedAt: ended.lostAt, reconnectedAt: now))
        }
        if case .outageRecovered(let summary)? = events.first { noteRecovered(summary) }
        hub.publish(events)
    }

    /// The Gateway closes its connections when it restarts, at the minute its settings name.
    func isNightlyRestart(_ lostAt: Date) -> Bool {
        guard let minute = nightlyRestartMinute else { return false }
        return Self.isRestart(at: lostAt, minute: minute, thisMac: .current)
    }

    // MARK: - Reading the client

    private func handle(_ event: IBClientEvent) async {
        switch event {
        case .wireEvent(let wire): await handle(wire)
        case .lineEvent(let owner, let wire): handleLine(owner, wire)
        case .quoteSnapshotUpdated(let target, _, let snapshot): quoteChanged(target, snapshot)
        case .mark(let id): arrive(.mark(id))
        case .sessionStateChanged(let state): await stateChanged(state)
        case .lineChanged(let owner, let hasLine, let reqId): lineChanged(owner, hasLine: hasLine, reqId: reqId)
        case .lineRefused(let owner, let error): lineRefused(owner, error)
        case .connectivityLost(_, let lostAt, _):
            upstreamLosses += 1
            abandonWaits()
            guard isLoaded, outage == nil || connection.isConnected else { return }
            connectionLost(isTransport: false, at: lostAt)
        case .connectivityRestored(let summary, _):
            if summary.subscriptionsPreservedByGateway {
                positionBook.keepList()
                account?.keepList()
                keepPositions()
            } else {
                outage?.hadPositions = false
            }
            await upstreamRestored(summary)
        case .marketDataLinesRenewed(let since):
            marketDataLinesRenewed(since: since)
        case .farmStatusUpdated(let status):
            let before = farms.first { $0.name == status.name }?.connectivity
            let historyBefore = farms.historyFarm?.connectivity
            if let place = farms.firstIndex(where: { $0.name == status.name }) { farms[place] = status } else { farms.append(status) }
            farmChanged(status, from: before)
            historyFarmChanged(from: historyBefore)
            publishConnectionDetails()
        case .readOnlyDetected:
            guard !isGatewayReadOnly else { return }
            isGatewayReadOnly = true
            publishConnectionDetails()
        case .competingSessionPaused(let message):
            setPaused(true)
            quotesPaused()
            hub.publish(.brokerNotice(code: 10_197, message: message, timestamp: clock.now))
        case .quoteStopped(let target): quoteStopped(target)
        case .budgetUpdated(let next):
            budget = next
            if isAnnounced { hub.publish(.dataBudgetUpdated(next)) }
        case .classifiedError(let error): handle(error)
        case .depthUnsubscribedExchangesNoted(let reqId, let target, let exchanges, let message):
            if let target {
                let top = IBErrorClassifier.parseTopOfBookExchanges(from: message)
                noteMissingDepth(target, reqId: reqId, exchanges: exchanges, topOnly: top.count)
                noteDepth(there: IBErrorClassifier.parseDepthThere(from: message), top: top, missing: exchanges)
            }
        case .messageSkipped(let count, _):
            skippedMessages = count
            if isAnnounced { hub.publish(.gatewayInfoUpdated(makeGatewayInfo())) }
        case .quoteLineShed, .managedAccountsUpdated, .messageRateHalved, .heartbeatTimedOut: break
        case .outageBegan(let at): lastWord = at
        }
    }

    private func stateChanged(_ state: IBClientSessionState) async {
        let wasHealthy = clientState.isUpstreamHealthy
        clientState = state
        switch state {
        case .connecting:
            beginLists()
            outage?.hadPositions = false
            forgetDepthConnectionRequests()
        case .connected(let snapshot):
            // Back after an outage of IB's servers: the client asks for the positions anew when the Gateway forgot them.
            if !wasHealthy { beginLists() }
            session = snapshot
            setPaused(snapshot.isPausedByCompetingSession)
        case .upstreamOutage:
            abandonWaits()
        case .disconnected(let reason):
            abandonWaits()
            guard isLoaded, reason != .clientRequested, outage?.isTransport != true || connection.isConnected else { return }
            // This one stood: that it ended "at once" is said only of an attempt.
            problem = reason.flatMap { Self.problem(of: $0) }.flatMap { $0 == .endedAtOnce ? nil : $0 }
            // Final, also in the middle of a session: no attempt follows by itself.
            guard reason != .notPaper else {
                outage = outage ?? Outage(lostAt: lastWord ?? clock.now, isTransport: true, knownFills: Set(fills.keys), account: account?.accountId)
                return await endConnection()
            }
            connectionLost(isTransport: true, at: lastWord ?? clock.now)
        }
    }

    private func beginLists() {
        positionBook.beginList()
        account?.beginList()
    }

    private func setPaused(_ isPaused: Bool) {
        guard isPausedByCompetingSession != isPaused else { return }
        isPausedByCompetingSession = isPaused
        publishConnectionDetails()
        if !isPaused { askForTakenBars() }
    }

    func publishConnectionDetails() {
        guard isAnnounced, connection.isConnected, let state = connectedState() else { return }
        connection = state
        hub.publish([.connectionChanged(state), .gatewayInfoUpdated(makeGatewayInfo())])
    }

    private func handle(_ wire: IBEvent) async {
        let now = clock.now
        switch wire {
        case .accountValue(let value):
            account?.apply(value, at: now)
            later(.account)
        case .accountSummary(let row):
            guard accountSummaryReqId.map({ row.reqId >= $0 }) ?? true else { return }
            account?.apply(row, at: now)
            later(.account)
        case .accountSummaryEnd(let end):
            guard accountSummaryReqId.map({ end.reqId >= $0 }) ?? true else { return }
            arrive(.accountSummary)
        case .accountDataEnd:
            account?.endList()
            arrive(.account)
        case .pnl(let pnl):
            guard let live = account?.apply(pnl), let number = account?.accountId else { return }
            guard isAnnounced, connection.isConnected else {
                pendingAccountPnL = true
                return
            }
            hadPublishedAccountPnL = true
            hub.publish(.accountPnLUpdated(accountId: number, pnl: live))
        case .position(let position):
            let size = position.contract.conId.flatMap { positionBook.rows[Int($0)]?.size } ?? 0
            positionBook.apply(position)
            if let conId = position.contract.conId { notePosition(ofConId: Int(conId)) }
            later(.positions)
            // The fills of other programs are not pushed: the position that moved is the only sign of them.
            if position.position ?? 0 != size { later(.executions) }
        case .positionEnd:
            if positionBook.endList() {
                later(.positions)
                later(.executions)
            }
            let isFirst = !reached.contains(.positions)
            arrive(.positions)
            // They came later than the first load waited for them: now the list is one, an empty one too.
            if isFirst, isAnnounced, let account {
                // Before the list itself: whoever reads it knows then that it is whole. The list comes in any case: the one on show can be that
                // of before the outage, and Keel takes it for whole only when this one is here (A114).
                lastPositions = currentPositions()
                hub.publish([
                    .gatewayInfoUpdated(makeGatewayInfo()), .positionsUpdated(accountId: account.accountId, positions: lastPositions)
                ])
            }
        case .portfolioValue(let value):
            if let conId = value.contract.conId.map(Int.init), let row = positionBook.rows[conId], row.marketPrice != nil,
               let contract = try? book.resolve(row.contract), arePricesFrozen(of: contract.kind) {
                break
            }
            positionBook.apply(value)
        case .openOrder(let event):
            guard let clientId = session?.clientId else { return }
            if isExercise(event.orderId, clientId: event.order.clientId) {
                noteExercise(event.orderId, permId: event.order.permId)
            } else {
                publish(registry.apply(event, ownClientId: clientId, at: now, book: book))
                publishUnshownIfChanged()
            }
            answerOrder(event.orderId, clientId: event.order.clientId ?? clientId, status: event.orderState.status, order: event.order)
        case .orderStatus(let event):
            guard let clientId = session?.clientId else { return }
            if isExercise(event.orderId, clientId: event.clientId) {
                noteExercise(event.orderId, permId: event.permId)
            } else {
                publish(registry.apply(event, ownClientId: clientId, at: now, book: book))
                publishUnshownIfChanged()
            }
            answerOrder(event.orderId, clientId: event.clientId ?? clientId, status: event.status)
        case .completedOrder(let event):
            guard !isExercise(event.order.orderId ?? 0, clientId: event.order.clientId), !isExercise(permId: event.order.permId) else { return }
            let summary = fillSummary(forPermId: event.order.permId, clientId: event.order.clientId, orderId: event.order.orderId)
            publish(registry.apply(event, at: now, book: book, isFirstList: !hasReadFinishedOrders, fills: summary), isFromFinishedList: true)
            publishUnshownIfChanged()
        case .executionDetails(let event): fillCame(event)
        case .commissionAndFeesReport(let event): commissionCame(event.report)
        case .newsBulletin(let event): bulletinCame(event)
        case .tickSnapshotEnd(let end): giveBackSnapshot(end.reqId)
        default: break
        }
    }

    private static let secondsForNames: TimeInterval = 5

    // MARK: - Waiting for the reading task

    func arrive(_ milestone: Milestone) {
        if milestone.lasts { reached.insert(milestone) }
        for waiter in (milestoneWaiters.removeValue(forKey: milestone) ?? [:]).values { waiter.resume() }
    }

    func isAwaited(_ milestone: Milestone) -> Bool { milestoneWaiters[milestone]?.isEmpty == false }

    func forget(_ milestone: Milestone) { reached.remove(milestone) }

    func hasReached(_ milestone: Milestone) -> Bool { reached.contains(milestone) }

    func reach(_ milestone: Milestone, within seconds: TimeInterval, after start: (@Sendable () async -> Void)? = nil) async {
        guard !reached.contains(milestone), !Task.isCancelled else { return }
        let id = UUID()
        let clock = self.clock
        let timer = Task { [weak self] in
            guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
            await self?.giveUp(milestone, id)
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                milestoneWaiters[milestone, default: [:]][id] = continuation
                if let start { Task { await start() } }
            }
        } onCancel: {
            Task { await self.giveUp(milestone, id) }
        }
        timer.cancel()
    }

    private func giveUp(_ milestone: Milestone, _ id: UUID) {
        milestoneWaiters[milestone]?.removeValue(forKey: id)?.resume()
    }

    /// Waits until the reading task has seen everything the client has emitted so far.
    func catchUp() async {
        let id = UUID()
        let client = self.client
        await reach(.mark(id), within: configuration.loadSeconds) { await client.mark(id) }
    }

    /// Does something once, a little later, however often it is asked for in between.
    func later(_ what: Flush, after seconds: TimeInterval? = nil) {
        guard flushes[what] == nil, isLoaded else { return }
        let clock = self.clock
        let pause = seconds ?? configuration.settleSeconds
        flushes[what] = Task { [weak self] in
            guard (try? await clock.sleep(seconds: pause)) != nil else { return }
            await self?.flush(what)
        }
    }

    func isScheduled(_ what: Flush) -> Bool { flushes[what] != nil }

    func cancelLater(_ what: Flush) {
        flushes.removeValue(forKey: what)?.cancel()
        if what == .knownEnds { knownEndsDueAt = nil }
    }

    private func flush(_ what: Flush) async {
        flushes[what] = nil
        guard isLoaded else { return }
        switch what {
        case .account:
            guard isAnnounced, connection.isConnected, let figures = makeFigures(), figures != lastFigures else { return }
            lastFigures = figures
            hub.publish(.accountUpdated(figures))
        case .positions:
            guard isAnnounced, connection.isConnected else { return }
            if await learnGuessedContracts() {
                hub.publish(orderLists)
            }
            await followPositions()
            publishPositions()
        case .openOrders: await sweepOpenOrders()
        case .completedOrders: await readFinishedOrders()
        case .knownEnds: settleKnownEnds()
        case .unseenEnds: settleUnseenEnds()
        case .executions: await readFills()
        case .fill(let id): publishFill(id)
        case .quoteVenues: await followQuoteVenues()
        }
    }

    private func startPolling() {
        poller?.cancel()
        let clock = self.clock
        let pause = configuration.openOrdersInterval
        poller = Task { [weak self] in
            while (try? await clock.sleep(seconds: pause)) != nil {
                guard let self else { return }
                await self.sweepOpenOrders()
                await self.askForMissingLists()
                await self.resolveLostAnswers()
                await self.askWhetherStillReadOnly()
            }
        }
    }

    // MARK: - Account and positions

    public func accountFigures(of number: AccountNumber) async -> AccountFigures? {
        number == account?.accountId ? makeFigures() ?? lastFigures : nil
    }

    public func positions(of number: AccountNumber) async -> [Position] {
        number == account?.accountId ? currentPositions() : []
    }

    func makeFigures() -> AccountFigures? {
        guard let account, account.hasFigures else { return nil }
        let expiries = positionBook.openConIds.compactMap { positionBook.rows[$0]?.contract }.filter { $0.secType == "OPT" }
            .compactMap { TradeDate(yyyymmdd: String(($0.lastTradeDate ?? $0.lastTradeDateOrContractMonth ?? "").prefix(8))) }
        return try? account.figures(postExpirationDate: expiries.min())
    }

    func currentPositions() -> [Position] {
        positionBook.positions(
            book: book, realized: { self.realizedToday($0) }, greeks: { self.quoteLines[$0.id]?.greeks }
        )
    }

    func publishPositions() {
        let positions = currentPositions()
        // A list that is still coming in for the first time says nothing about the positions it has not named yet.
        guard positions != lastPositions, reached.contains(.positions) || !lastPositions.isEmpty else { return }
        lastPositions = positions
        if let account { hub.publish(.positionsUpdated(accountId: account.accountId, positions: positions)) }
        later(.account)
    }

    /// Opens a profit and loss line for every open position, and closes those of positions that are gone.
    private func followPositions() async {
        guard let accountId = account?.accountId else { return }
        let open = Set(positionBook.openConIds)
        for conId in positionLines.keys where !open.contains(conId) {
            positionLines[conId] = nil
            // By its name: after an outage it runs under another number.
            guard let number = Int32(exactly: conId) else { continue }
            try? await client.unsubscribePnLSingle(account: accountId.text, conId: number)
        }
        for conId in open where positionLines[conId] == nil {
            positionLines[conId] = 0
            guard let number = Int32(exactly: conId), let reqId = try? await client.subscribePnLSingle(account: accountId.text, conId: number)
            else {
                positionLines[conId] = nil
                continue
            }
            positionLines[conId] = reqId
        }
    }

    /// Whether prices for this kind of contract are currently frozen by another session or a broken price farm (`PRF-chain-4`).
    private func arePricesFrozen(of kind: AssetKind) -> Bool {
        isPausedByCompetingSession || farms.contains { $0.connectivity == .broken && $0.sendsPrices(of: kind) }
    }

    func positionProfitChanged(conId: Int32, _ event: IBPnLSingleEvent) {
        let conId = Int(conId)
        guard let row = positionBook.rows[conId], let contract = try? book.resolve(row.contract) else { return }
        // While another session has the prices or a price farm is broken nothing under `Frozen since` moves (`PRF-chain-4`).
        guard !arePricesFrozen(of: contract.kind) || row.marketPrice == nil else { return }
        positionBook.apply(event, conId: conId, multiplier: contract.multiplier)
        guard isAnnounced, connection.isConnected, let accountId = account?.accountId, let updated = positionBook.rows[conId], updated.size != 0 else { return }
        hub.publish(.positionPnLUpdated(
            accountId: accountId, positionId: contract.id, marketPrice: updated.marketPrice, dayPnL: updated.dayPnL, unrealizedPnL: updated.unrealizedPnL,
            realizedPnL: realizedToday(contract)
        ))
    }

    // MARK: - Errors

    static func brokerError(_ error: any Error) -> any Error {
        switch error {
        case let error as BrokerError: return error
        case let error as DomainScopeError: return BrokerError.scopeViolation(error)
        case let error as CancellationError: return error
        case IBClientError.classifiedGatewayError(let classified): return refusal(classified)
        case IBClientError.readOnly: return BrokerError.readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage)
        case IBClientError.answerTimedOut: return BrokerError.noAnswerInTime
        case IBClientError.unsupportedServerVersion(let actual, _):
            return BrokerError.gatewayError(code: 0, message: "This version of the program is too old for Keel (API version \(actual.rawValue)).")
        case is IBClientError: return BrokerError.notConnected
        default: return BrokerError.gatewayError(code: 0, message: String(describing: error))
        }
    }

    func requireConnected() throws {
        guard connection.isConnected else { throw BrokerError.notConnected }
    }

    /// An answer to a request, with the errors the app knows.
    func ask(
        _ request: IBRequest, reqId: Int32? = nil, failsWhenReadOnly: Bool = false,
        askedBy place: String = #function, step: @escaping @Sendable (IBEvent) -> IBAnswerStep
    ) async throws -> [IBEvent] {
        do {
            return try await client.answer(
                to: request, reqId: reqId, failsWhenReadOnly: failsWhenReadOnly, timeoutSeconds: configuration.answerSeconds,
                askedBy: place, step: step
            )
        } catch {
            throw Self.brokerError(error)
        }
    }
}
