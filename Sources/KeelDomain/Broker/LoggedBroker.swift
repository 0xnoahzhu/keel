import Foundation

/// Who asked the broker, for the line in the log: the surface whose needs led to the question, or a word such as `order`.
public enum BrokerAsker {
    @TaskLocal public static var name: String?
}

/// A broker whose calls stand in the log, each with its subject, who asked, the time it took and what came back. It is the
/// same for every broker: `AppDelegate` puts it around the one that it chose. What the broker tells by itself is written by
/// `BrokerEventHub`.
public protocol LoggingBroker: KeelBroker {
    var base: any KeelBroker { get }
    var log: KeelLog { get }
    var clock: any KeelClock { get }
}

public struct LoggedBroker: LoggingBroker {
    public let base: any KeelBroker
    public let log: KeelLog
    public let clock: any KeelClock

    init(_ base: any KeelBroker, log: KeelLog, clock: any KeelClock) {
        (self.base, self.log, self.clock) = (base, log, clock)
    }
}

/// The same around a broker that brings trades of a sample along: whoever looks for them has to find them here too.
public struct LoggedSampleBroker: LoggingBroker, BrokerSampleHistory {
    public let base: any KeelBroker
    let sample: any BrokerSampleHistory
    public let log: KeelLog
    public let clock: any KeelClock

    public func sampleStatements() async -> [SampleStatement] { await sample.sampleStatements() }
}

extension KeelBroker {
    public func logged(by log: KeelLog, clock: any KeelClock) -> any KeelBroker {
        if log.isSilent { return self }
        if let sample = self as? any BrokerSampleHistory {
            return LoggedSampleBroker(base: self, sample: sample, log: log, clock: clock)
        }
        return LoggedBroker(self, log: log, clock: clock)
    }
}

extension LoggingBroker {
    private func note(_ call: String, _ fields: LogFields, since start: ContinuousClock.Instant, _ result: LogFields) {
        log.write(
            .broker, call,
            fields.with(["for": BrokerAsker.name, "took": start.duration(to: .now)]).with(result)
        )
    }

    private func asked<T>(
        _ call: String, _ fields: LogFields = [:], _ result: (T) -> LogFields = { _ in [:] }, _ work: () async throws -> T
    ) async throws -> T {
        let start = ContinuousClock.now
        do {
            let answer = try await work()
            note(call, fields, since: start, result(answer))
            return answer
        } catch {
            note(call, fields, since: start, ["error": LogFields(error: error)])
            throw error
        }
    }

    private func told<T>(
        _ call: String, _ fields: LogFields = [:], _ result: (T) -> LogFields = { _ in [:] }, _ work: () async -> T
    ) async -> T {
        let start = ContinuousClock.now
        let answer = await work()
        note(call, fields, since: start, result(answer))
        return answer
    }

    // MARK: - Connection and what the account holds

    public func connect() async throws {
        try await asked("connect") { try await base.connect() }
        if let account = await base.connectionState().accountId { log.learn(.account(account.text)) }
    }

    public func disconnect() async { await told("disconnect") { await base.disconnect() } }
    public func events() -> AsyncStream<BrokerEvent> { base.events() }
    public func eventFeed() -> BrokerEventFeed { base.eventFeed() }
    // Read from what is known already, many times: not a question.
    public func connectionState() async -> BrokerConnectionState { await base.connectionState() }
    public func hasOpenSession() async -> Bool { await base.hasOpenSession() }
    public func gatewayInfo() async -> GatewayInfoSnapshot { await base.gatewayInfo() }

    // Whose it is stands in every line that is about an account.
    public func accounts() async -> [BrokerAccount] {
        await told("accounts", [:], { ["accounts": $0.map(\.number)] }) {
            let known = await base.accounts()
            for account in known { log.learn(.account(account.number.text)) }
            return known
        }
    }

    public func showAccount(_ number: AccountNumber) async throws {
        log.learn(.account(number.text))
        try await asked("showAccount", ["account": number]) { try await base.showAccount(number) }
    }

    public func accountFigures(of account: AccountNumber) async -> AccountFigures? {
        await told("accountFigures", ["account": account], { $0.map { LogFields(account: $0) } ?? ["found": false] }) {
            await base.accountFigures(of: account)
        }
    }

    public func positions(of account: AccountNumber) async -> [Position] {
        await told("positions", ["account": account], { ["positions": $0.map { LogFields(position: $0) }] }) {
            await base.positions(of: account)
        }
    }

    public func openOrders(of account: AccountNumber) async -> [Order] {
        await told("openOrders", ["account": account], { ["orders": $0.map(\.orderId)] }) { await base.openOrders(of: account) }
    }

    public func unshownOpenOrders(of account: AccountNumber) async -> [UnshownOrder] {
        await told("unshownOpenOrders", ["account": account], { ["orders": $0.map(\.permId)] }) {
            await base.unshownOpenOrders(of: account)
        }
    }

    public func completedOrders(of account: AccountNumber) async -> [CompletedOrder] {
        await told("completedOrders", ["account": account], { ["orders": $0.map(\.order.orderId)] }) {
            await base.completedOrders(of: account)
        }
    }

    public func executions(of account: AccountNumber) async -> [OrderExecution] {
        await told("executions", ["account": account], { ["fills": $0.count] }) { await base.executions(of: account) }
    }

    public func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot? {
        await told("quoteAtFill", LogFields(contract: contract).with(["at": at]), { ["found": $0 != nil] }) {
            await base.quoteAtFill(contract: contract, at: at)
        }
    }

    // MARK: - Lines

    public func subscribeQuotes(_ contracts: [Contract]) async {
        await told("subscribeQuotes", ["symbols": contracts.map(\.id)]) { await base.subscribeQuotes(contracts) }
    }

    public func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        await told("subscribeQuotes", ["symbols": contracts.map(\.id), "role": String(describing: role)]) {
            await base.subscribeQuotes(contracts, for: role)
        }
    }

    public func unsubscribeQuotes(_ contracts: [Contract]) async {
        await told("unsubscribeQuotes", ["symbols": contracts.map(\.id)]) { await base.unsubscribeQuotes(contracts) }
    }

    public func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        await told("unsubscribeQuotes", ["symbols": contracts.map(\.id), "role": String(describing: role)]) {
            await base.unsubscribeQuotes(contracts, for: role)
        }
    }

    /// Not written down: it follows every scroll. What it changes stands in the lines that are given and taken.
    public func rankQuotes(_ places: [String: QuotePlace]) async { await base.rankQuotes(places) }
    public func expectQuotes(_ contractIds: [String]) async { await base.expectQuotes(contractIds) }

    public func quoteOnce(of contract: Contract) async -> Quote? { await base.quoteOnce(of: contract) }

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        await told("subscribeDepth", LogFields(contract: contract).with(["rows": rows])) { await base.subscribeDepth(contract, rows: rows) }
    }

    public func unsubscribeDepth(_ contract: Contract) async {
        await told("unsubscribeDepth", LogFields(contract: contract)) { await base.unsubscribeDepth(contract) }
    }

    public func subscribeTimeAndSales(_ contract: Contract) async {
        await told("subscribeTimeAndSales", LogFields(contract: contract)) { await base.subscribeTimeAndSales(contract) }
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        await told("unsubscribeTimeAndSales", LogFields(contract: contract)) { await base.unsubscribeTimeAndSales(contract) }
    }

    // MARK: - History

    private func candles(
        _ contract: Contract, _ interval: BarInterval, _ query: BarQuery, _ extendedHours: Bool, _ keepUpToDate: Bool
    ) -> LogFields {
        LogFields(contract: contract).with([
            "interval": interval, "tradeDate": query.tradeDate, "until": query.endTimestamp, "count": query.maxCount,
            "days": query.durationTradingDays, "since": query.since, "extendedHours": extendedHours, "live": keepUpToDate
        ])
    }

    private func found(_ bars: [Bar]) -> LogFields {
        ["bars": bars.count, "first": bars.first?.timestamp, "last": bars.last?.timestamp, "close": bars.last?.close]
    }

    public func bars(
        contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool
    ) async throws -> [Bar] {
        try await asked("bars", candles(contract, interval, query, extendedHours, keepUpToDate), found) {
            try await base.bars(
                contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate
            )
        }
    }

    public func barAnswer(
        contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool
    ) async throws -> BarAnswer {
        try await asked("bars", candles(contract, interval, query, extendedHours, keepUpToDate), {
            found($0.bars).with(["misses": $0.misses ? true : nil, "isDelayed": $0.isDelayed ? true : nil])
        }) {
            try await base.barAnswer(
                contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate
            )
        }
    }

    public func stopLiveBars(contract: Contract, interval: BarInterval, extendedHours: Bool) async {
        await told("stopLiveBars", LogFields(contract: contract).with(["interval": interval, "extendedHours": extendedHours])) {
            await base.stopLiveBars(contract: contract, interval: interval, extendedHours: extendedHours)
        }
    }

    public func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule] {
        try await asked("tradingSchedule", LogFields(contract: contract).with(["days": lastDays]), { ["found": $0.count] }) {
            try await base.tradingSchedule(for: contract, lastDays: lastDays)
        }
    }

    public func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours {
        try await asked("aroundTheClockHours", LogFields(contract: contract), {
            ["isTraded": $0.isTraded, "intervals": $0.intervals.count]
        }) { try await base.aroundTheClockHours(for: contract) }
    }

    public func volatilityHistory(for contract: Contract, kind: VolatilityKind, lastDays: Int) async throws -> [VolatilityPoint] {
        try await asked(
            "volatilityHistory", LogFields(contract: contract).with(["which": String(describing: kind), "days": lastDays]),
            { ["found": $0.count] }
        ) { try await base.volatilityHistory(for: contract, kind: kind, lastDays: lastDays) }
    }

    public func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] {
        try await asked("volumeProfile", LogFields(contract: contract).with(["regularHoursOnly": regularHoursOnly]), { ["found": $0.count] }) {
            try await base.volumeProfile(contract: contract, regularHoursOnly: regularHoursOnly)
        }
    }

    // MARK: - Options

    public func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        try await asked("optionExpirations", ["symbol": underlying], { ["found": $0.count] }) {
            try await base.optionExpirations(underlying: underlying)
        }
    }

    public func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        try await asked("optionChain", ["symbol": underlying, "expiry": expiryId], { ["found": $0.rows.count] }) {
            try await base.optionChain(underlying: underlying, expiryId: expiryId)
        }
    }

    public func optionChainUpdates(underlying: String, expiryId: String) -> AsyncThrowingStream<OptionChainSnapshot, any Error> {
        let (stream, continuation) = AsyncThrowingStream<OptionChainSnapshot, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let question = Task {
            do {
                _ = try await asked(
                    "optionChain", ["symbol": underlying, "expiry": expiryId],
                    { (last: OptionChain?) in ["found": last?.listedStrikes.count, "open": last?.rows.count(where: \.isBeingLookedUp)] }
                ) {
                    var last: OptionChain?
                    for try await snapshot in base.optionChainUpdates(underlying: underlying, expiryId: expiryId) {
                        last = snapshot.chain
                        continuation.yield(snapshot)
                    }
                    return last
                }
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { _ in question.cancel() }
        return stream
    }

    public func calculateOptionModel(
        contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double
    ) async throws -> OptionModelQuote {
        try await asked("calculateOptionModel", LogFields(contract: contract).with(["price": optionPrice, "volatility": impliedVol, "spot": spot])) {
            try await base.calculateOptionModel(contract: contract, optionPrice: optionPrice, impliedVol: impliedVol, spot: spot)
        }
    }

    // MARK: - News, scanner, search

    public func newsProviders() async -> [NewsProvider] {
        await told("newsProviders", [:], { ["found": $0.count] }) { await base.newsProviders() }
    }

    public func newsProvidersAnswer() async -> [NewsProvider]? {
        await told("newsProviders", [:], { $0.map { ["found": $0.count] } ?? ["answered": false] }) { await base.newsProvidersAnswer() }
    }

    public func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        try await asked("headlines", ["symbol": symbol, "count": limit], { ["found": $0.count] }) {
            try await base.headlines(symbol: symbol, limit: limit)
        }
    }

    public func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        try await asked("newsArticle", ["provider": providerCode, "newsId": articleId]) {
            try await base.newsArticle(providerCode: providerCode, articleId: articleId)
        }
    }

    public func bulletins() async -> [ExchangeBulletin] {
        await told("bulletins", [:], { ["found": $0.count] }) { await base.bulletins() }
    }

    public func scannerDescriptors() async -> [ScannerDescriptor] {
        await told("scannerDescriptors", [:], { ["found": $0.count] }) { await base.scannerDescriptors() }
    }

    public func runScanner(code: String, limit: Int) async throws -> [ScannerRow] {
        try await asked("runScanner", ["scan": code, "count": limit], { ["symbols": $0.map(\.symbol)] }) {
            try await base.runScanner(code: code, limit: limit)
        }
    }

    /// What was typed is a search and not a symbol yet: only its length stands in the log.
    public func searchSymbols(query: String) async throws -> [SymbolSearchMatch] {
        try await asked("searchSymbols", ["queryLength": query.count], { ["found": $0.count] }) {
            try await base.searchSymbols(query: query)
        }
    }

    public func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        try await asked("contractMetadata", LogFields(contract: contract)) { try await base.contractMetadata(for: contract) }
    }

    public func followFigures(of contracts: [Contract]) async { await base.followFigures(of: contracts) }
    public func followColumns(_ figures: Set<LineFigures>, of contracts: [Contract]) async { await base.followColumns(figures, of: contracts) }

    public func nextEarnings(of contract: Contract) async throws -> EarningsSearch? {
        try await asked("nextEarnings", LogFields(contract: contract), { ["day": $0?.day?.isoDateString] }) {
            try await base.nextEarnings(of: contract)
        }
    }

    // MARK: - Orders

    private func order(_ contract: Contract) -> LogFields {
        LogFields(contract: contract).with(["tradeDate": contract.sessionSchedule().tradeDate(at: clock.now)])
    }

    public func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        try await asked("previewOrder", order(request.contract).with(LogFields(request: request)), { LogFields(preview: $0) }) {
            try await base.previewOrder(request)
        }
    }

    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        try await asked("placeOrder", order(request.contract).with(LogFields(request: request)), { ["orderId": $0.orderId, "status": $0.status] }) {
            try await base.placeOrder(request)
        }
    }

    public func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order {
        try await asked(
            "modifyOrder", LogFields(patch: patch).with(["id": id, "account": account]), { ["orderId": $0.orderId, "status": $0.status] }
        ) { try await base.modifyOrder(id: id, patch: patch, in: account) }
    }

    public func cancelOrder(id: String, in account: AccountNumber) async throws {
        try await asked("cancelOrder", ["id": id, "account": account]) { try await base.cancelOrder(id: id, in: account) }
    }

    public func cancelAllOrders(in account: AccountNumber) async throws {
        try await asked("cancelAllOrders", ["account": account]) { try await base.cancelAllOrders(in: account) }
    }

    public func findOrders(_ questions: [OrderQuestion], in account: AccountNumber) async throws -> [OrderFinding] {
        try await asked("findOrders", ["ids": questions.map(\.id), "account": account], { findings in
            ["found": findings.map { finding in
                switch finding {
                case .arrived: "arrived"
                case .notArrived: "not arrived"
                case .unknown: "unknown"
                }
            }]
        }) { try await base.findOrders(questions, in: account) }
    }

    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        try await asked("exerciseOption", order(request.contract).with([
            "action": String(describing: request.action), "quantity": request.quantity, "overrides": request.overrideAutomaticAction
        ])) { try await base.exerciseOption(request) }
    }
}
