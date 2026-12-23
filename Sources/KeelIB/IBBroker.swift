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
    /// How long a fill waits for its commission report.
    public var commissionSeconds: TimeInterval = 2
    /// How long the pieces of an answer may take in all.
    public var answerSeconds: TimeInterval = 60
    /// How long the first account and positions may take before Keel goes on without them.
    public var loadSeconds: TimeInterval = 15
    /// The pauses between the attempts to connect again; the last one repeats.
    public var reconnectPauses: [TimeInterval] = [1, 2, 4, 8, 15, 30]
    public var autoReconnect = true
    /// How many days of fills are read when the connection opens.
    public var executionDays: Int32 = 7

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
        case bars
        case mark(UUID)
    }

    enum Flush: Hashable {
        case account
        case positions
        case completedOrders
        case executions
        case fill(String)
    }

    struct Outage {
        let lostAt: Date
        var attempts = 0
        /// Whether the connection itself was lost, not only IB's servers behind it.
        let isTransport: Bool
        let knownFills: Set<String>
        var backfilledBars = 0
    }

    struct Fill {
        var execution: OrderExecution
        /// The number of the correction: IB repeats a corrected fill under the same id with a higher last part.
        var correction: Int
        var isPublished = false
    }

    let client: IBClient
    let hub = BrokerEventHub()
    let configuration: IBBrokerConfiguration
    let clock: any KeelClock

    // The connection
    var connection: BrokerConnectionState = .disconnected
    var session: IBSessionSnapshot?
    var farms: [BrokerDataFarmStatus] = []
    var isReadOnly = false
    var isPausedByCompetingSession = false
    var nightlyRestartMinute: Int?
    var budget = BrokerDataBudget()
    var delayedSymbols: Set<String> = []
    var outage: Outage?
    var isLoaded = false
    private var listener: Task<Void, Never>?
    private var reconnector: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var flushes: [Flush: Task<Void, Never>] = [:]
    private var reached: Set<Milestone> = []
    private var milestoneWaiters: [Milestone: [UUID: CheckedContinuation<Void, Never>]] = [:]

    // The account
    var account: IBAccountAggregator?
    var positionBook = IBPositionBook(accountId: "")
    var positionLines: [Int: Int32] = [:]
    var lastPositions: [Position] = []
    var lastFigures: AccountFigures?
    var fills: [String: Fill] = [:]
    var fillOrder: [String] = []
    var fillPeriod: Int32 = 0
    /// Fills before this moment are no news.
    var firstLoad = Date.distantPast

    // Orders
    var book = IBContractBook()
    var registry = IBOrderRegistry(accountId: "")
    var orderWaiters: [Int32: [UUID: CheckedContinuation<Void, any Error>]] = [:]
    /// The numbers of option exercises on their way.
    var exercises: Set<Int32> = []
    /// `false` when a Gateway in Read-Only mode refused to show orders.
    var canReadOrders = true

    // Lines
    var quoteLines: [String: QuoteLine] = [:]
    var depthLines: [String: DepthLine] = [:]
    var tapeLines: [String: TapeLine] = [:]
    var unsettled: Set<LineKey> = []
    var settlers: [LineKey: Task<Void, Never>] = [:]
    var barLines: [IBLiveBarStreamKey: BarLine] = [:]
    var secondLines: [SecondKey: SecondLine] = [:]
    var isAskingForDelayed = false

    // Reference data
    var contractLookups: [String: Task<Contract, any Error>] = [:]
    var priceRules: [Int: PriceIncrementRule] = [:]
    var schedules: [String: (day: TradeDate, schedule: SessionSchedule)] = [:]
    var borrowFees: [String: (day: TradeDate, percent: Double?)] = [:]
    var chains: [String: [Contract]] = [:]
    /// Contracts IB gave no details of.
    var unknownConIds: Set<Int32> = []
    var providers: [NewsProvider]?
    var headlinesById: [String: NewsHeadline] = [:]
    var bulletinList: [ExchangeBulletin] = []

    public init(client: IBClient, configuration: IBBrokerConfiguration) {
        self.client = client
        self.configuration = configuration
        clock = client.clock
    }

    deinit {
        listener?.cancel()
        reconnector?.cancel()
        poller?.cancel()
        for flush in flushes.values { flush.cancel() }
    }

    // MARK: - Connection

    public nonisolated func events() -> AsyncStream<BrokerEvent> { hub.subscribe() }

    public func connectionState() async -> BrokerConnectionState { connection }

    public func gatewayInfo() async -> GatewayInfoSnapshot { makeGatewayInfo() }

    public func connect() async throws {
        guard !connection.isConnected else { return }
        reconnector?.cancel()
        reconnector = nil
        let isRecovery = outage != nil
        if listener == nil {
            let events = await client.events()
            listener = Task { [weak self] in
                for await event in events { await self?.handle(event) }
            }
        }
        // Before the first request: its answers can be here before the call returns.
        reached = []
        do {
            let snapshot = isRecovery ? try await client.reconnect() : try await client.connect()
            try await load(snapshot, isRecovery: isRecovery)
        } catch {
            if isRecovery { startReconnecting() } else { await client.disconnect() }
            throw Self.brokerError(error)
        }
        await openLinesAgain(all: !isRecovery)
        if isRecovery { await finishOutage(preserved: false) }
    }

    public func disconnect() async {
        reconnector?.cancel()
        reconnector = nil
        poller?.cancel()
        poller = nil
        outage = nil
        isLoaded = false
        connection = .disconnected
        for flush in flushes.values { flush.cancel() }
        flushes = [:]
        failOrderWaiters(with: BrokerError.notConnected)
        await client.disconnect()
        farms = farms.map { BrokerDataFarmStatus(name: $0.name, connectivity: .broken, statusCode: $0.statusCode, detail: $0.detail) }
        hub.publish([.connectionChanged(.disconnected), .gatewayInfoUpdated(makeGatewayInfo())])
    }

    /// Asks for everything the app needs before it shows an account, and publishes it in one go.
    private func load(_ snapshot: IBSessionSnapshot, isRecovery: Bool) async throws {
        guard let accountId = snapshot.primaryAccountId else {
            throw BrokerError.gatewayError(code: 0, message: "IB Gateway named no account.")
        }
        // What was sent when the connection broke may never have arrived: the lists of orders decide.
        registry.doubtUnanswered()
        session = snapshot
        farms = snapshot.farms
        isReadOnly = snapshot.isReadOnlyAPI
        isPausedByCompetingSession = snapshot.isPausedByCompetingSession
        canReadOrders = true
        if account?.accountId != accountId {
            account = IBAccountAggregator(accountId: accountId)
            positionBook = IBPositionBook(accountId: accountId)
            registry = IBOrderRegistry(accountId: accountId)
            (fills, fillOrder, positionLines, lastFigures, lastPositions) = ([:], [], [:], nil, [])
        }
        if let config = try? await client.fetchConfig() {
            isReadOnly = isReadOnly || config.api?.settings?.readOnlyApi == true
            nightlyRestartMinute = config.lockAndExit.flatMap(Self.restartMinute)
        }
        // After an outage the client has asked for its standing lines again by itself.
        if !isRecovery {
            firstLoad = clock.now
            positionLines = [:]
            try await client.subscribePositions()
            try await client.subscribeAccountUpdates(account: accountId)
            _ = try await client.subscribeAccountSummary(tags: IBAccountAggregator.summaryTags)
            _ = try await client.subscribePnL(account: accountId)
            try await client.subscribeNewsBulletins()
        }
        await reach(.positions, within: configuration.loadSeconds)
        await reach(.account, within: configuration.loadSeconds)
        await sweepOpenOrders()
        await readFinishedOrders()
        await readFills(lastDays: configuration.executionDays)
        await learnGuessedContracts()
        await catchUp()
        if providers == nil { _ = await newsProviders() }
        guard session == snapshot || session?.serverVersion == snapshot.serverVersion else { throw BrokerError.notConnected }
        budget = await client.currentDataBudget()
        outage = isRecovery ? outage : nil
        connection = connectedState() ?? .disconnected
        guard connection.isConnected else { throw BrokerError.notConnected }
        isLoaded = true
        await followPositions()
        publishEverything()
        startPolling()
    }

    private func publishEverything() {
        lastPositions = currentPositions()
        var events: [BrokerEvent] = [.connectionChanged(connection), .gatewayInfoUpdated(makeGatewayInfo())]
        if let figures = makeFigures() {
            lastFigures = figures
            events.append(.accountUpdated(figures))
        }
        events.append(.positionsUpdated(lastPositions))
        events.append(.ordersSnapshot(open: registry.open, completed: registry.finished))
        for finished in registry.finished { registry.markEndPublished(finished.id) }
        hub.publish(events)
        // Fills that came while the app was not looking.
        for key in fillOrder where fills[key]?.execution.commission != nil { publishFill(key) }
    }

    func connectedState() -> BrokerConnectionState? {
        guard let session, let accountId = account?.accountId else { return nil }
        return .connected(
            accountId: accountId, mode: AccountMode.inferred(fromAccountId: accountId), serverVersion: Int(session.serverVersion.rawValue),
            readOnly: isReadOnly, farms: farms
        )
    }

    func makeGatewayInfo() -> GatewayInfoSnapshot {
        let version = session.map { Int($0.serverVersion.rawValue) } ?? 0
        let permission: BrokerMarketDataPermission = isPausedByCompetingSession ? .competingSessionPaused
            : connection.isConnected ? .streaming : .unknown
        return GatewayInfoSnapshot(
            host: configuration.host, port: configuration.port, clientId: session.map { Int($0.clientId) } ?? 0,
            accountId: account?.accountId ?? AccountFigures.defaultMockAccountId, serverVersion: version,
            gatewayVersionLabel: version >= 228 ? "IB Gateway 10.53 or later" : version > 0 ? "IB Gateway, API version \(version)" : "IB Gateway",
            isReadOnlyAPI: isReadOnly, nightlyRestartMinuteET: nightlyRestartMinute, nightlyRestartLabel: nil,
            autoReconnect: configuration.autoReconnect, usEquitiesPermission: permission, usOptionsPermission: permission,
            delayedSymbols: delayedSymbols.sorted(), farms: farms, budget: budget
        )
    }

    /// `11:45` and `PM` as a minute of the day.
    static func restartMinute(_ config: IBLockAndExitConfig) -> Int? {
        guard config.isAutoRestart, let time = config.autoLogoffTime else { return nil }
        return IBTimeText.minuteOfDay(typed: "\(time) \(config.autoLogoffPeriod ?? "")")
    }

    // MARK: - Losing and finding the connection

    private func connectionLost(isTransport: Bool, at lostAt: Date) {
        if outage == nil || (isTransport && outage?.isTransport == false) {
            outage = Outage(
                lostAt: outage?.lostAt ?? lostAt, isTransport: isTransport, knownFills: outage?.knownFills ?? Set(fills.keys)
            )
        }
        poller?.cancel()
        poller = nil
        failOrderWaiters(with: BrokerError.notConnected)
        clearBooks()
        expectBarHistories()
        connection = .reconnecting(lostAt: outage?.lostAt ?? lostAt, attempt: max(1, outage?.attempts ?? 1))
        hub.publish([.connectionChanged(connection), .gatewayInfoUpdated(makeGatewayInfo())])
        if isTransport { startReconnecting() }
    }

    private func startReconnecting() {
        guard configuration.autoReconnect, reconnector == nil, outage != nil else { return }
        reconnector = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self, await self.tryToReconnect(attempt: attempt) else { return }
                attempt += 1
            }
        }
    }

    /// One attempt. Returns whether another one is needed.
    private func tryToReconnect(attempt: Int) async -> Bool {
        let pauses = configuration.reconnectPauses
        guard let last = pauses.last else { return false }
        guard (try? await clock.sleep(seconds: attempt < pauses.count ? pauses[attempt] : last)) != nil, let lostAt = outage?.lostAt
        else { return false }
        outage?.attempts = attempt + 1
        connection = .reconnecting(lostAt: lostAt, attempt: attempt + 1)
        hub.publish(.connectionChanged(connection))
        reached = []
        do {
            let snapshot = try await client.reconnect()
            try await load(snapshot, isRecovery: true)
        } catch {
            return !Task.isCancelled && outage != nil
        }
        reconnector = nil
        await openLinesAgain(all: false)
        await finishOutage(preserved: false)
        return false
    }

    /// IB's servers came back behind a connection that held.
    private func upstreamRestored(_ summary: BrokerOutageRecoverySummary) async {
        guard let current = outage, !current.isTransport else { return }
        // Beside the reading task: what is asked for here comes back through it.
        Task { [weak self] in await self?.recoverUpstream(preserved: summary.subscriptionsPreservedByGateway) }
    }

    private func recoverUpstream(preserved: Bool) async {
        await sweepOpenOrders()
        await readFinishedOrders()
        await readFills(lastDays: configuration.executionDays)
        await catchUp()
        guard outage?.isTransport == false, let state = connectedState() else { return }
        connection = state
        await followPositions()
        publishEverything()
        startPolling()
        await openLinesAgain(all: false)
        if preserved { await renewSilentQuotes() }
        await finishOutage(preserved: preserved)
    }

    private func finishOutage(preserved: Bool) async {
        if !preserved { await waitForBarHistories() }
        guard let ended = outage else { return }
        outage = nil
        let now = clock.now
        let missed = fills.keys.filter { !ended.knownFills.contains($0) }.count
        var events: [BrokerEvent] = [
            .outageRecovered(BrokerOutageRecoverySummary(
                lostAt: ended.lostAt, restoredAt: now, retryAttempts: max(1, ended.attempts), backfilledBarsCount: ended.backfilledBars,
                missedFillsCount: missed, subscriptionsPreservedByGateway: preserved
            ))
        ]
        if ended.isTransport, isNightlyRestart(ended.lostAt) {
            events.append(.nightlyRestart(restartedAt: ended.lostAt, reconnectedAt: now))
        }
        hub.publish(events)
    }

    /// The Gateway closes its connections when it restarts, at the minute its settings name.
    func isNightlyRestart(_ lostAt: Date) -> Bool {
        guard let minute = nightlyRestartMinute else { return false }
        let distance = abs(EasternWallTime(date: lostAt).minuteOfDay - minute)
        return min(distance, 1_440 - distance) <= 5
    }

    // MARK: - Reading the client

    private func handle(_ event: IBClientEvent) async {
        switch event {
        case .wireEvent(let wire): await handle(wire)
        case .lineEvent(let owner, let wire): handleLine(owner, wire)
        case .quoteSnapshotUpdated(let target, _, let snapshot): quoteChanged(target, snapshot)
        case .mark(let id): arrive(.mark(id))
        case .sessionStateChanged(.disconnected(let reason)):
            guard isLoaded, reason != .clientRequested, outage?.isTransport != true || connection.isConnected else { return }
            connectionLost(isTransport: true, at: clock.now)
        case .sessionStateChanged(.connected(let snapshot)):
            session = snapshot
            setPaused(snapshot.isPausedByCompetingSession)
        case .lineChanged(let owner, let hasLine): lineChanged(owner, hasLine: hasLine)
        case .lineRefused(let owner, let error): lineRefused(owner, error)
        case .connectivityLost(_, let lostAt, _):
            guard isLoaded, outage == nil else { return }
            connectionLost(isTransport: false, at: lostAt)
        case .connectivityRestored(let summary, _): await upstreamRestored(summary)
        case .farmStatusUpdated(let status):
            if let place = farms.firstIndex(where: { $0.name == status.name }) { farms[place] = status } else { farms.append(status) }
            publishConnectionDetails()
        case .readOnlyDetected:
            guard !isReadOnly else { return }
            isReadOnly = true
            publishConnectionDetails()
        case .competingSessionPaused(let message):
            setPaused(true)
            quotesPaused()
            hub.publish(.brokerNotice(code: 10_197, message: message, timestamp: clock.now))
        case .budgetUpdated(let next):
            budget = next
            if isLoaded { hub.publish(.dataBudgetUpdated(next)) }
        case .classifiedError(let error): handle(error)
        case .depthUnsubscribedExchangesNoted(_, let target, let exchanges, _):
            if let target { noteMissingDepth(target, exchanges: exchanges) }
        case .quoteLineShed, .sessionStateChanged, .managedAccountsUpdated, .messageRateHalved, .heartbeatTimedOut: break
        }
    }

    private func setPaused(_ isPaused: Bool) {
        guard isPausedByCompetingSession != isPaused else { return }
        isPausedByCompetingSession = isPaused
        publishConnectionDetails()
    }

    private func publishConnectionDetails() {
        guard connection.isConnected, let state = connectedState() else { return }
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
            account?.apply(row, at: now)
            later(.account)
        case .accountDataEnd: arrive(.account)
        case .pnl(let pnl):
            guard let live = account?.apply(pnl), isLoaded else { return }
            hub.publish(.accountPnLUpdated(live))
        case .position(let position):
            let size = position.contract.conId.flatMap { positionBook.rows[Int($0)]?.size } ?? 0
            positionBook.apply(position)
            later(.positions)
            // The fills of other programs are not pushed: the position that moved is the only sign of them.
            if position.position ?? 0 != size { later(.executions) }
        case .positionEnd: arrive(.positions)
        case .portfolioValue(let value): positionBook.apply(value)
        case .openOrder(let event):
            guard let clientId = session?.clientId else { return }
            publish(registry.apply(event, ownClientId: clientId, at: now, book: book))
            answerOrder(event.orderId, clientId: event.order.clientId ?? clientId, status: event.orderState.status)
        case .orderStatus(let event):
            guard let clientId = session?.clientId else { return }
            publish(registry.apply(event, ownClientId: clientId, at: now, book: book))
            answerOrder(event.orderId, clientId: event.clientId ?? clientId, status: event.status)
        case .completedOrder(let event): publish(registry.apply(event, at: now, book: book))
        case .executionDetails(let event): fillCame(event)
        case .commissionAndFeesReport(let event): commissionCame(event.report)
        case .newsBulletin(let event): bulletinCame(event)
        default: break
        }
    }

    // MARK: - Waiting for the reading task

    func arrive(_ milestone: Milestone) {
        if case .mark = milestone {} else { reached.insert(milestone) }
        for waiter in (milestoneWaiters.removeValue(forKey: milestone) ?? [:]).values { waiter.resume() }
    }

    func forget(_ milestone: Milestone) { reached.remove(milestone) }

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

    func cancelLater(_ what: Flush) { flushes.removeValue(forKey: what)?.cancel() }

    private func flush(_ what: Flush) async {
        flushes[what] = nil
        guard isLoaded else { return }
        switch what {
        case .account:
            guard let figures = makeFigures(), figures != lastFigures else { return }
            lastFigures = figures
            hub.publish(.accountUpdated(figures))
        case .positions:
            if await learnGuessedContracts() {
                hub.publish(.ordersSnapshot(open: registry.open, completed: registry.finished))
            }
            await followPositions()
            publishPositions()
        case .completedOrders: await readFinishedOrders()
        case .executions: await readFills(lastDays: 1)
        case .fill(let id): publishFill(id)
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
            }
        }
    }

    // MARK: - Account and positions

    public func accountFigures() async -> AccountFigures {
        if let figures = makeFigures() { return figures }
        return lastFigures ?? Self.emptyFigures(accountId: account?.accountId)
    }

    public func positions() async -> [Position] { currentPositions() }

    func makeFigures() -> AccountFigures? {
        guard let account, account.hasFigures else { return nil }
        let expiries = positionBook.openConIds.compactMap { positionBook.rows[$0]?.contract }.filter { $0.secType == "OPT" }
            .compactMap { TradeDate(yyyymmdd: String(($0.lastTradeDate ?? $0.lastTradeDateOrContractMonth ?? "").prefix(8))) }
        return try? account.figures(postExpirationDate: expiries.min())
    }

    private static func emptyFigures(accountId: String?) -> AccountFigures {
        for id in [accountId, AccountFigures.defaultMockAccountId].compactMap({ $0 }) {
            if let figures = try? AccountProjection.normalizeIBAccountTags(accountId: id, tags: []).figures { return figures }
        }
        preconditionFailure("The empty account is always valid.")
    }

    func currentPositions() -> [Position] {
        positionBook.positions(
            book: book, realized: { self.realizedToday($0) }, greeks: { self.quoteLines[$0.id]?.greeks }
        )
    }

    func publishPositions() {
        let positions = currentPositions()
        guard positions != lastPositions else { return }
        lastPositions = positions
        hub.publish(.positionsUpdated(positions))
        later(.account)
    }

    /// Opens a profit and loss line for every open position, and closes those of positions that are gone.
    private func followPositions() async {
        guard let accountId = account?.accountId else { return }
        let open = Set(positionBook.openConIds)
        for (conId, reqId) in positionLines where !open.contains(conId) {
            positionLines[conId] = nil
            try? await client.unsubscribePnLSingle(reqId: reqId)
        }
        for conId in open where positionLines[conId] == nil {
            positionLines[conId] = 0
            guard let number = Int32(exactly: conId), let reqId = try? await client.subscribePnLSingle(account: accountId, conId: number)
            else {
                positionLines[conId] = nil
                continue
            }
            positionLines[conId] = reqId
        }
    }

    func positionProfitChanged(conId: Int32, _ event: IBPnLSingleEvent) {
        let conId = Int(conId)
        guard let row = positionBook.rows[conId], let contract = try? book.resolve(row.contract) else { return }
        positionBook.apply(event, conId: conId, multiplier: contract.multiplier)
        guard isLoaded, let updated = positionBook.rows[conId], updated.size != 0 else { return }
        hub.publish(.positionPnLUpdated(
            positionId: contract.id, marketPrice: updated.marketPrice, dayPnL: updated.dayPnL, unrealizedPnL: updated.unrealizedPnL,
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
        case IBClientError.answerTimedOut: return BrokerError.gatewayError(code: 0, message: "IB Gateway did not answer in time.")
        case IBClientError.unsupportedServerVersion(let actual, _):
            return BrokerError.gatewayError(code: 0, message: "This IB Gateway is too old for Keel (API version \(actual.rawValue)).")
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
        step: @escaping @Sendable (IBEvent) -> IBAnswerStep
    ) async throws -> [IBEvent] {
        do {
            return try await client.answer(
                to: request, reqId: reqId, failsWhenReadOnly: failsWhenReadOnly, timeoutSeconds: configuration.answerSeconds, step: step
            )
        } catch {
            throw Self.brokerError(error)
        }
    }
}
