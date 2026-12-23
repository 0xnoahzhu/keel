import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate

// MARK: - Minimal Actor Stub Proving `KeelBroker` + `BrokerSimulationControl` Concurrency Boundary

private actor StubBrokerActor: KeelBroker, BrokerSimulationControl {
    private var simState = BrokerSimulationState()

    func simulationState() -> BrokerSimulationState {
        simState
    }

    func connect() async throws {}
    func disconnect() async {
        simState = BrokerSimulationState(
            tick: simState.tick,
            holdPrices: simState.holdPrices,
            isConnectionUp: false,
            isReadOnly: simState.isReadOnly
        )
    }

    nonisolated func events() -> AsyncStream<BrokerEvent> {
        AsyncStream { continuation in
            continuation.yield(.accountUpdated(CanonicalMarket.accountFigures(tick: 0)))
            continuation.finish()
        }
    }

    func connectionState() async -> BrokerConnectionState {
        guard simState.isConnectionUp else { return .disconnected }
        return .connected(
            accountId: CanonicalMarket.accountId,
            mode: CanonicalMarket.accountMode,
            serverVersion: GatewayInfoSnapshot.defaultMockServerVersion,
            readOnly: simState.isReadOnly,
            farms: [BrokerDataFarmStatus(name: "usfarm", connectivity: .connected, statusCode: 2_104)]
        )
    }

    func gatewayInfo() async -> GatewayInfoSnapshot {
        GatewayInfoSnapshot(isReadOnlyAPI: simState.isReadOnly)
    }

    func accountFigures() async -> AccountFigures {
        CanonicalMarket.accountFigures(tick: simState.holdPrices ? 0 : simState.tick)
    }

    func positions() async -> [Position] {
        CanonicalMarket.positions(tick: simState.holdPrices ? 0 : simState.tick)
    }

    func openOrders() async -> [Order] {
        CanonicalMarket.openOrders
    }

    func completedOrders() async -> [CompletedOrder] {
        CanonicalMarket.completedOrdersToday
    }

    func executions(lastNDays: Int) async -> [OrderExecution] {
        CanonicalMarket.executions.filter { ($0.tradeDayOffset ?? 0) > -max(1, lastNDays) }
    }

    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot? {
        ChainAndBookGenerator.quoteAtFill(contract: contract, at: at)
    }

    func subscribeQuotes(_ contracts: [Contract]) async {}
    func unsubscribeQuotes(_ contracts: [Contract]) async {}
    func subscribeDepth(_ contract: Contract, rows: Int) async {}
    func unsubscribeDepth(_ contract: Contract) async {}
    func subscribeTimeAndSales(_ contract: Contract) async {}
    func unsubscribeTimeAndSales(_ contract: Contract) async {}

    func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> [Bar] {
        BarGenerator.bars(contract: contract, interval: interval, query: query, extendedHours: extendedHours)
    }

    func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async {}

    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] {
        BarGenerator.volumeProfile(symbol: contract.symbol, regularHoursOnly: regularHoursOnly)
    }

    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        ChainAndBookGenerator.expirations(underlying: underlying, tick: simState.tick)
    }

    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        guard let chain = ChainAndBookGenerator.optionChain(underlying: underlying, expiryId: expiryId, tick: simState.tick) else {
            throw BrokerError.unknownSymbol(underlying)
        }
        return chain
    }

    func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) async throws -> OptionModelQuote {
        try ChainAndBookGenerator.calculateOptionModel(
            contract: contract,
            optionPrice: optionPrice,
            impliedVol: impliedVol,
            spot: spot
        )
    }

    func newsProviders() async -> [NewsProvider] {
        NewsAndScannerDataset.providers
    }

    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        NewsAndScannerDataset.headlines(symbol: symbol, limit: limit)
    }

    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        try NewsAndScannerDataset.article(providerCode: providerCode, articleId: articleId)
    }

    func bulletins() async -> [ExchangeBulletin] {
        NewsAndScannerDataset.bulletins
    }

    func scannerDescriptors() async -> [ScannerDescriptor] {
        NewsAndScannerDataset.scannerDescriptors
    }

    func runScanner(code: String, limit: Int) async throws -> [ScannerRow] {
        try NewsAndScannerDataset.runScanner(code: code, tick: simState.tick, limit: limit)
    }

    func searchSymbols(query: String) async throws -> [SymbolSearchMatch] {
        CanonicalMarket.searchSymbols(query: query)
    }

    func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        try CanonicalMarket.contractMetadata(for: contract)
    }

    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        OrderWhatIfPreview(
            initMarginBefore: 153_278.00,
            initMarginChange: 3_687.00,
            initMarginAfter: 156_965.00,
            maintMarginBefore: 126_782.00,
            maintMarginChange: 3_072.50,
            maintMarginAfter: 129_854.50,
            equityWithLoanBefore: 248_840.50,
            equityWithLoanChange: -1.00,
            equityWithLoanAfter: 248_839.50,
            commission: 1.00
        )
    }

    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        guard simState.isConnectionUp else { throw BrokerError.notConnected }
        guard !simState.isReadOnly else { throw BrokerError.readOnlyAPI() }
        if request.tradingHours == .earlyDay {
            throw BrokerError.earlyDayUnsupported()
        }
        return try Order(
            id: "stub-placed",
            orderId: 5_101,
            clientId: request.clientId,
            accountId: request.accountId,
            contract: request.contract,
            side: request.side,
            orderType: request.orderType,
            totalQuantity: request.quantity,
            limitPrice: request.limitPrice,
            auxPrice: request.auxPrice,
            tif: request.tif,
            tradingHours: request.tradingHours.rawValue,
            outsideRth: request.tradingHours != .regular,
            status: .submitted
        )
    }

    func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order {
        throw BrokerError.orderNotFound(id: id)
    }

    func cancelOrder(id: String) async throws {
        guard simState.isConnectionUp else { throw BrokerError.notConnected }
        guard !simState.isReadOnly else { throw BrokerError.readOnlyAPI() }
    }

    func cancelAllOrders() async throws {
        guard simState.isConnectionUp else { throw BrokerError.notConnected }
        guard !simState.isReadOnly else { throw BrokerError.readOnlyAPI() }
    }

    func exerciseOption(_ request: OptionExerciseRequest) async throws {
        guard simState.isConnectionUp else { throw BrokerError.notConnected }
        guard !simState.isReadOnly else { throw BrokerError.readOnlyAPI() }
    }

    func stepTick() async {
        guard !simState.holdPrices else { return }
        simState = BrokerSimulationState(
            tick: simState.tick + 1,
            holdPrices: simState.holdPrices,
            isConnectionUp: simState.isConnectionUp,
            isReadOnly: simState.isReadOnly
        )
    }

    func setHoldPrices(_ hold: Bool) async {
        simState = BrokerSimulationState(
            tick: simState.tick,
            holdPrices: hold,
            isConnectionUp: simState.isConnectionUp,
            isReadOnly: simState.isReadOnly
        )
    }

    func setConnectionUp(_ up: Bool) async {
        simState = BrokerSimulationState(
            tick: simState.tick,
            holdPrices: simState.holdPrices,
            isConnectionUp: up,
            isReadOnly: simState.isReadOnly
        )
    }

    func setReadOnly(_ readOnly: Bool) async {
        simState = BrokerSimulationState(
            tick: simState.tick,
            holdPrices: simState.holdPrices,
            isConnectionUp: simState.isConnectionUp,
            isReadOnly: readOnly
        )
    }

    func resetToCanonicalMoment() async {
        simState = BrokerSimulationState()
    }
}

// MARK: - CanonicalMarketTests Suite

@Suite("KeelSimulate T13 — KeelBroker Protocol and Canonical Market Dataset")
struct CanonicalMarketTests {

    // MARK: - 1. KeelBroker Boundary, BrokerModels, BrokerEvent, and OrderDraft Mapping

    @Test("KeelBroker protocol, BrokerSimulationControl, BrokerModels, and BrokerEvent satisfy strict concurrency and Codable round-trips")
    func brokerProtocolModelsEventsAndOrderRequestMapping() async throws {
        let stub = StubBrokerActor()
        let broker: any KeelBroker = stub
        let control: any BrokerSimulationControl = stub

        try await broker.connect()
        let initialState = await broker.connectionState()
        #expect(initialState.isConnected)
        #expect(!initialState.isReadOnly)
        #expect(initialState.accountId == "DU0000000")
        #expect(initialState.mode == .paper)
        #expect(initialState.serverVersion == 228)
        #expect(initialState.farms.count == 1)
        #expect(initialState.farms.first?.connectivity.label == "Connected")

        let gw = await broker.gatewayInfo()
        #expect(gw.host == "127.0.0.1")
        #expect(gw.port > 0)
        #expect(gw.accountId == "DU0000000")
        #expect(gw.delayedSymbols == ["F", "PFE"])
        #expect(gw.budget.marketDataLinesLimit == 100)
        #expect(gw.budget.depthLinesLimit == 3)
        #expect(gw.budget.tickByTickStreamsLimit == 5)
        #expect(gw.budget.scannersLimit == 10)
        #expect(gw.budget.scannerRowsLimit == 50)
        #expect(gw.budget.historyRequestsPer10MinLimit == 60)
        #expect(gw.budget.accountRefreshMinutes == 3)

        var streamedEvents: [BrokerEvent] = []
        for await event in broker.events() {
            streamedEvents.append(event)
        }
        #expect(streamedEvents.count == 1)

        await control.stepTicks(5)
        let tickedAccount = await broker.accountFigures()
        #expect(tickedAccount.dayPnL == 5_743.60)

        await control.setReadOnly(true)
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let readOnlyReq = BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00)
        await #expect(throws: BrokerError.readOnlyAPI()) {
            _ = try await broker.placeOrder(readOnlyReq)
        }

        await control.resetToCanonicalMoment()
        let earlyDayReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 10,
            limitPrice: 184.00,
            tif: .day,
            tradingHours: .earlyDay
        )
        await #expect(throws: BrokerError.earlyDayUnsupported()) {
            _ = try await broker.placeOrder(earlyDayReq)
        }
        // Early alone is a session of its own, and a day order is what it takes.
        let earlyReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 10,
            limitPrice: 184.00,
            tif: .day,
            tradingHours: .early
        )
        #expect(try await broker.placeOrder(earlyReq).status == .submitted)

        // Verbatim error wording checks (`ORDER-TYPES.md`, `FEATURE-SPEC.md`).
        #expect(BrokerError.notConnected.description.contains("Not connected to IB Gateway"))
        #expect(BrokerError.readOnlyAPI().description.contains("Read-Only API is on in IB Gateway"))
        #expect(BrokerError.earlyDayUnsupported().description == "IB did not accept Early + Day for this order (10378). Choose Early or Extended hours.")
        #expect(BrokerError.foreignClientOrderCannotModifyOrSingleCancel(orderId: "o9", clientId: 7).description == "Placed in another app. Keel can only cancel it with Cancel all.")

        // Outage recovery summary formatting (`0:42`) & Exercise wire codes (`1`, `2`).
        let lostAt = BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 660, second: 0)
        let restoredAt = BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 660, second: 42)
        let outage = BrokerOutageRecoverySummary(
            lostAt: lostAt,
            restoredAt: restoredAt,
            retryAttempts: 3,
            backfilledBarsCount: 8,
            missedFillsCount: 0
        )
        #expect(outage.downDurationSeconds == 42)
        #expect(outage.formattedDuration == "0:42")
        #expect(OptionExerciseAction.exercise.ibActionCode == 1)
        #expect(OptionExerciseAction.lapse.ibActionCode == 2)

        // OrderDraft -> BrokerOrderRequest mappings across limit+bracket, trail limit %, relative %+cap, and LIT+cancel condition.
        let bracketDraft = OrderDraft(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 25,
            limitPrice: 183.50,
            hasBracket: true,
            bracketStopPrice: 178.00,
            bracketTargetPrice: 192.00,
            tif: .gtc,
            tradingHours: .extended,
            note: "breakout"
        )
        let mappedBracket = BrokerOrderRequest(draft: bracketDraft)
        #expect(mappedBracket.accountId == "DU0000000")
        #expect(mappedBracket.orderType == "LMT")
        #expect(mappedBracket.quantity == 25)
        #expect(mappedBracket.limitPrice == 183.50)
        #expect(mappedBracket.bracket?.stopPrice == 178.00)
        #expect(mappedBracket.bracket?.stopLimitPrice == 178.00)
        #expect(mappedBracket.bracket?.targetPrice == 192.00)
        #expect(mappedBracket.conditionsIgnoreRth)
        #expect(mappedBracket.orderRef == "breakout")

        let trailDraft = OrderDraft(
            contract: nvda,
            side: .sell,
            orderType: "TRAIL LIMIT",
            quantity: 50,
            trailing: .percent(1.5),
            initialStop: 181.50,
            limitOffset: 0.25
        )
        let mappedTrail = BrokerOrderRequest(draft: trailDraft)
        #expect(mappedTrail.trailingPercent == 1.5)
        #expect(mappedTrail.auxPrice == nil)
        #expect(mappedTrail.trailStopPrice == 181.50)
        #expect(mappedTrail.limitPriceOffset == 0.25)

        let relDraft = OrderDraft(
            contract: nvda,
            side: .buy,
            orderType: "REL",
            quantity: 100,
            offsetValue: 0.2,
            offsetMode: .percent,
            priceCap: 185.00
        )
        let mappedRel = BrokerOrderRequest(draft: relDraft)
        #expect(mappedRel.limitPrice == 185.00)
        #expect(mappedRel.percentOffset == 0.2)
        #expect(mappedRel.auxPrice == nil)

        let cancelCond = OrderConditionSpec(kind: .time, operator: .above, timeString: "3:45 PM")
        let litDraft = OrderDraft(
            contract: nvda,
            side: .sell,
            orderType: "LIT",
            quantity: 40,
            limitPrice: 186.00,
            triggerPrice: 186.20,
            cancelCondition: cancelCond
        )
        let mappedLit = BrokerOrderRequest(draft: litDraft)
        #expect(mappedLit.limitPrice == 186.00)
        #expect(mappedLit.auxPrice == 186.20)
        #expect(mappedLit.conditions == [cancelCond])
        #expect(mappedLit.conditionsCancelOrder)

        var patch = BrokerOrderPatch()
        #expect(patch.isEmpty)
        patch.limitPrice = 185.25
        #expect(!patch.isEmpty)

        // Codable round-trip on BrokerEvent cases.
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let sampleEvents: [BrokerEvent] = [
            .connectionChanged(initialState),
            .outageRecovered(outage),
            .accountUpdated(CanonicalMarket.accountFigures(tick: 0)),
            .quoteUpdated(contractId: nvda.id, quote: try #require(BarGenerator.quote(symbol: "NVDA", tick: 0))),
            .depthUpdated(contractId: nvda.id, book: ChainAndBookGenerator.orderBook(contract: nvda, tick: 0, levels: 3)),
            .tradePrint(contractId: nvda.id, print: try #require(ChainAndBookGenerator.timeAndSales(contract: nvda, tick: 0, count: 1).first)),
            .liveBarUpdated(
                contract: nvda,
                interval: .minute5,
                extendedHours: true,
                bar: try #require(BarGenerator.bars(contract: nvda, interval: .minute5, query: .latest(count: 1)).last)
            ),
            .headlineReceived(try #require(NewsAndScannerDataset.allHeadlines.first)),
            .bulletinReceived(try #require(NewsAndScannerDataset.bulletins.first)),
            .dataBudgetUpdated(gw.budget)
        ]
        let encoded = try encoder.encode(sampleEvents)
        let decoded = try decoder.decode([BrokerEvent].self, from: encoded)
        #expect(decoded == sampleEvents)
    }

    // MARK: - 2. Instrument Universe, US Scope, 35 Lock-Screen Symbols, Search, & Market Strip

    @Test("Universe enforces strict US stocks/ETFs/indices scope, KD-FIX canonical prices, 35 LOCK-SYMBOLS, and Market Strip ETF proxy rules")
    func universeScopeLockCatalogAndMarketStripParity() throws {
        #expect(CanonicalMarket.coreSymbols.count == 15)
        #expect(CanonicalMarket.widerDataKitSymbols.count == 25)
        #expect(CanonicalMarket.dataKitStockAndETFSymbols.count == 40)
        #expect(CanonicalMarket.indexSymbols == ["SPX", "NDX", "RUT", "VIX"])
        #expect(CanonicalMarket.dataKitUniverseSymbols.count == 44)
        #expect(CanonicalMarket.lockBuiltInSymbols == ["AAPL", "AMZN", "AVGO", "GOOGL", "META", "MSFT", "NVDA", "TSLA", "TSM"])
        #expect(CanonicalMarket.lockAddableSymbols.count == 26)
        #expect(CanonicalMarket.lockSearchSymbols.count == 35)
        #expect(Set(CanonicalMarket.lockSearchSymbols).count == 35)
        #expect(CanonicalMarket.lockExtraStockSymbols == ["BRK B", "LLY", "PLD", "V", "WMT"])
        #expect(CanonicalMarket.allSymbols.count == 49)
        #expect(CanonicalMarket.allInstruments.count == 49)

        // Strict US-only scope (`FEATURE-SPEC.md` §9.1): USD only; stocks, ETFs, and read-only US indices only; no 10Y yield, futures, FX, crypto, or bonds.
        for sym in ["TNX", "US10Y", "ES", "NQ", "EURUSD", "BTC", "ETH"] {
            #expect(CanonicalMarket.instrument(for: sym) == nil)
            #expect(CanonicalMarket.contract(for: sym) == nil)
        }
        for inst in CanonicalMarket.allInstruments {
            let contract = try #require(CanonicalMarket.contract(for: inst.symbol))
            #expect(contract.currency == "USD")
            #expect([AssetKind.stock, .etf, .index].contains(inst.kind))
            if inst.kind == .index {
                #expect(!contract.isTradable)
                #expect(contract.supportedOrderTypes.isEmpty)
            } else {
                #expect(contract.isTradable)
                #expect(contract.exchange == "SMART")
                #expect(!contract.supportedOrderTypes.isEmpty)
            }
            if inst.symbol == "F" || inst.symbol == "PFE" {
                #expect(inst.feedKind == .delayed)
            } else {
                #expect(inst.feedKind == .live)
            }
        }

        // Exact KD-FIX canonical prices, % changes, and previous closes.
        let expectedLevels: [(String, Double, Double, Double)] = [
            ("NVDA", 184.35, 3.34, 178.39),
            ("AAPL", 221.26, -2.14, 226.10),
            ("MSFT", 451.55, 0.81, 447.92),
            ("AMZN", 217.61, 2.07, 213.20),
            ("META", 602.78, -0.84, 607.89),
            ("TSLA", 346.77, -0.35, 347.99),
            ("AMD", 141.12, 3.16, 136.80),
            ("SPY", 613.30, 1.12, 606.51),
            ("QQQ", 535.33, 1.46, 527.63),
            ("IWM", 236.20, 0.88, 234.14),
            ("SPX", 6_151.40, 1.12, 6_083.27),
            ("NDX", 21_604.55, 1.46, 21_293.66),
            ("RUT", 2_410.33, 0.88, 2_389.30),
            ("VIX", 15.82, 3.10, 15.34),
            ("BRK B", 481.30, 0.61, 478.38),
            ("PLD", 118.62, 0.72, 117.77)
        ]
        for (sym, last, chg, prev) in expectedLevels {
            let inst = try #require(CanonicalMarket.instrument(for: sym))
            #expect(inst.last == last)
            #expect(inst.changePercent == chg)
            #expect(inst.previousClose == prev)
        }

        // ContractMetadata: SOXL complex-products notice & option penny-pilot rules.
        let soxl = try #require(CanonicalMarket.contract(for: "SOXL"))
        let soxlMeta = try CanonicalMarket.contractMetadata(for: soxl)
        #expect(soxlMeta.ineligibilityReasons == ["Leveraged ETFs need the complex products permission."])

        let spyCall = try Contract.option(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)
        let spyCallMeta = try CanonicalMarket.contractMetadata(for: spyCall)
        #expect(spyCallMeta.priceIncrementRule.increment(forPrice: 8.50) == 0.01)

        let aaplCall = try Contract.option(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let aaplCallMeta = try CanonicalMarket.contractMetadata(for: aaplCall)
        #expect(aaplCallMeta.priceIncrementRule.increment(forPrice: 2.45) == 0.01)
        #expect(aaplCallMeta.priceIncrementRule.increment(forPrice: 4.10) == 0.05)

        // All 35 Lock Screen `SC` scales exist and match canonical closes (`lock.js` `SC`).
        #expect(CanonicalMarket.lockScreenScalesBySymbol.count == 35)
        for sym in CanonicalMarket.lockSearchSymbols {
            let scale = try #require(CanonicalMarket.lockScreenScalesBySymbol[sym])
            let inst = try #require(CanonicalMarket.instrument(for: sym))
            #expect(scale.visibleLow < scale.visibleHigh)
            #expect(scale.lastBarClose == inst.last)
        }

        // Lock Screen search rules (`locklist.js` `KLL.search` + `LOCK-SYMBOLS.md`):
        #expect(CanonicalMarket.searchLockCatalog(query: "brk.b").first?.symbol == "BRK B")
        #expect(CanonicalMarket.searchLockCatalog(query: "brk-b").first?.symbol == "BRK B")
        #expect(CanonicalMarket.searchLockCatalog(query: "brk/b").first?.symbol == "BRK B")
        let singleLetterA = CanonicalMarket.searchLockCatalog(query: "a").map(\.symbol)
        #expect(singleLetterA == ["AAPL", "AMD", "AMZN", "ARM", "AVGO"])
        #expect(CanonicalMarket.searchLockCatalog(query: "berk").map(\.symbol) == ["BRK B"])
        #expect(CanonicalMarket.searchLockCatalog(query: "lilly").map(\.symbol) == ["LLY"])
        #expect(CanonicalMarket.searchLockCatalog(query: "prol").map(\.symbol) == ["PLD"])
        #expect(CanonicalMarket.searchLockCatalog(query: "in", limit: 25).count <= 16)
        // `SPX` is in `searchSymbols` (command palette / watchlist) but never in `searchLockCatalog` (stocks & ETFs only).
        #expect(CanonicalMarket.searchSymbols(query: "SPX").first?.symbol == "SPX")
        #expect(CanonicalMarket.searchLockCatalog(query: "SPX").isEmpty)
        #expect(CanonicalMarket.searchSymbols(query: "BRK.B", includeLockOnlyStocks: false).isEmpty)
        #expect(CanonicalMarket.searchSymbols(query: "BRK.B", includeLockOnlyStocks: true).first?.symbol == "BRK B")

        // Market Strip regular hours (`1:52 PM` ET) vs after-hours (`4:40 PM` ET = minute 1000).
        let regStrip = CanonicalMarket.marketStrip(tick: 0, minuteET: 832, dayOffset: 0)
        #expect(regStrip.map(\.symbol) == ["SPX", "NDX", "RUT", "VIX"])
        #expect(regStrip.allSatisfy { !$0.isClosed && $0.proxyForSymbol == nil && $0.session == .regular })
        #expect(regStrip.last?.isInverse == true)

        let afterStrip = CanonicalMarket.marketStrip(tick: 0, minuteET: 1_000, dayOffset: 0)
        #expect(afterStrip.map(\.symbol) == ["SPY", "QQQ", "IWM", "VIX"])
        #expect(afterStrip[0].proxyForSymbol == "SPX")
        #expect(afterStrip[0].changePercent == 1.12)
        #expect(afterStrip[1].proxyForSymbol == "NDX")
        #expect(afterStrip[1].changePercent == 1.46)
        #expect(afterStrip[2].proxyForSymbol == "RUT")
        #expect(afterStrip[2].changePercent == 0.88)
        #expect(afterStrip[3].symbol == "VIX")
        #expect(afterStrip[3].isClosed)
    }

    // MARK: - 3. Account DU0000000, 8 Positions, 4 Working Orders, 12 Fills, 4 Cancelled, Lists, Alerts, & Notifications

    @Test("DU0000000 account, 8 positions, 4 working orders, 12 multi-day fills, watchlists, alerts, and notifications match KD-FIX and Rule 11")
    func accountPositionsOrdersFillsAndRule11Compliance() throws {
        // Rule 11: DU0000000 everywhere, zero `U•••` anywhere.
        #expect(CanonicalMarket.accountId == "DU0000000")
        let acct = CanonicalMarket.accountFigures(tick: 0)
        #expect(acct.accountId == "DU0000000")
        #expect(acct.mode == .paper)
        #expect(acct.currency == "USD")
        #expect(acct.netLiquidation == 248_840.30)
        #expect(acct.dayPnL == 5_640.20)
        #expect(acct.unrealizedPnL == 27_074.20)
        #expect(acct.realizedPnL == 412.60)
        #expect(acct.excessLiquidity == 122_059.00)
        #expect(acct.buyingPower == 382_250.00)
        #expect(acct.initialMargin == 153_278.00)
        #expect(acct.maintenanceMargin == 126_782.00)
        #expect(acct.cash == -237_295.70)
        #expect(acct.stockMarketValue == 487_926.20)
        #expect(acct.optionMarketValue == -1_790.00)
        #expect(acct.leverage == 1.97)
        #expect(acct.accruedDividends == 42.18)
        #expect(acct.sma == 96_410.00)
        #expect(acct.cushion == 0.490511)
        #expect(acct.dayTradesRemaining == 3)
        #expect(acct.dayTradesRemainingWindow == [3, 3, 4, 4, 4])
        #expect(acct.asOfLabel == "1:50 PM")
        #expect(acct.lookAhead?.atLabel == "4:00 PM")
        #expect(acct.lookAhead?.initialMargin == 168_410.00)
        #expect(acct.postExpiration?.expiryLabel == "Dec 18")
        #expect(acct.postExpiration?.excessLiquidity == 131_660.30)
        #expect(CanonicalMarket.accountHelpSentences.count == 18)
        for figureId in AccountFigureId.allCases {
            #expect(CanonicalMarket.accountHelpSentences[figureId] == figureId.helpText(postExpirationLabel: "Dec 18"))
        }

        // Exact KD-FIX §3 day P&Ls and unrealized P&Ls across all 8 positions.
        let positions = CanonicalMarket.positions(tick: 0)
        #expect(positions.count == 8)
        let expectedPosPnL: [(String, Int, Double, Double, Double)] = [
            ("NVDA", 600, 184.35, 3_295.00, 4_890.00),
            ("AAPL", 300, 221.26, -1_617.00, 2_028.00),
            ("MSFT", 120, 451.55, 435.60, 2_574.00),
            ("META", 40, 602.78, -204.40, 591.20),
            ("SPY", 200, 613.30, 1_358.00, 8_400.00),
            ("QQQ", 100, 535.33, 770.00, 3_733.00),
            ("AMD", 400, 141.12, 1_623.00, 4_688.00),
            ("TSLA-P340", -2, 8.95, -20.00, 170.00)
        ]
        for (idx, expected) in expectedPosPnL.enumerated() {
            let p = positions[idx]
            #expect(p.id == expected.0)
            #expect(p.accountId == "DU0000000")
            #expect(p.quantity == expected.1)
            #expect(p.marketPrice == expected.2)
            #expect(p.dayPnL == expected.3)
            #expect(p.unrealizedPnL == expected.4)
        }
        let sumDayPnL = (positions.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) } * 100.0).rounded() / 100.0
        let sumUnrPnL = (positions.reduce(0.0) { $0 + ($1.unrealizedPnL ?? 0.0) } * 100.0).rounded() / 100.0
        #expect(sumDayPnL == acct.dayPnL)
        #expect(sumUnrPnL == acct.unrealizedPnL)

        // Live simulation ticks (`keel-data.js`: tick 1 -> 5542.40, tick 5 -> 5743.60, tick 17 -> 5582.20) move dayPnL/unrealized while 1:50 PM `asOf` balances stay fixed.
        let acctTick1 = CanonicalMarket.accountFigures(tick: 1)
        let acctTick5 = CanonicalMarket.accountFigures(tick: 5)
        let acctTick17 = CanonicalMarket.accountFigures(tick: 17)
        #expect(acctTick1.dayPnL == 5_542.40)
        #expect(acctTick5.dayPnL == 5_743.60)
        #expect(acctTick17.dayPnL == 5_582.20)
        #expect(acctTick17.netLiquidation == 248_840.30)
        #expect(acctTick17.cash == -237_295.70)
        #expect(acctTick17.asOfLabel == "1:50 PM")

        // 4 working orders, 12 multi-day fills (with 8:00 PM ET trade-date roll on f12), 4 cancelled orders, 5 completed orders today.
        #expect(CanonicalMarket.openOrders.count == 4)
        #expect(CanonicalMarket.openOrders.map(\.id) == ["o1", "o2", "o3", "o4"])
        #expect(CanonicalMarket.openOrders.allSatisfy { $0.accountId == "DU0000000" && $0.status.isWorking })
        #expect(CanonicalMarket.openOrders[0].status == .preSubmitted)
        #expect(CanonicalMarket.openOrders[1].outsideRth)

        #expect(CanonicalMarket.executions.count == 12)
        #expect(CanonicalMarket.executions.allSatisfy { $0.accountId == "DU0000000" })
        #expect(CanonicalMarket.executionsByTradeDay[0]?.count == 3)
        #expect(CanonicalMarket.executionsByTradeDay[-1]?.count == 4) // f11, f4, f5, and Wed 8:14 PM f12!
        #expect(CanonicalMarket.executionsByTradeDay[-2]?.count == 2)
        #expect(CanonicalMarket.executionsByTradeDay[-3]?.count == 1)
        #expect(CanonicalMarket.executionsByTradeDay[-4]?.count == 2)

        let f12 = try #require(CanonicalMarket.executions.first(where: { $0.id == "f12" }))
        #expect(f12.tradeDayOffset == -1)
        #expect(f12.session == SessionKind.early.rawValue)
        #expect(f12.source == .recordedByKeel)

        let f6 = try #require(CanonicalMarket.executions.first(where: { $0.id == "f6" }))
        #expect(f6.contract.kind == .option)
        #expect(f6.source == .ibStatement)

        #expect(CanonicalMarket.cancelledOrders.count == 2)
        #expect(CanonicalMarket.cancelledOrders.allSatisfy { $0.dayOffset == 0 && $0.reason == "Cancelled by Trader" })
        #expect(CanonicalMarket.completedOrdersToday.count == 5)
        #expect(CanonicalMarket.completedOrdersToday.filter { $0.outcome == .filled }.count == 3)
        #expect(CanonicalMarket.completedOrdersToday.filter { $0.outcome == .cancelled }.count == 2)
        #expect(CanonicalMarket.timelineEvents(tradeDayOffset: 0).filter { $0.kind == .cancel }.count == 2)
        for pastOffset in -59..<0 {
            #expect(!CanonicalMarket.timelineEvents(tradeDayOffset: pastOffset).contains(where: { $0.kind == .cancel }))
        }
        #expect(CanonicalMarket.watchlists.count == 7)
        #expect(CanonicalMarket.alerts.count == 3)
        #expect(CanonicalMarket.notifications.count == 10)
        #expect(CanonicalMarket.notifications.filter(\.isUnread).count == 3)
        #expect(CanonicalMarket.notifications.filter(\.needsAction).count == 2)

        // Verify zero `U•••` personal/legacy redacted account strings anywhere in notifications.
        for item in CanonicalMarket.notifications {
            #expect(!item.title.contains("U\u{2022}"))
            #expect(!item.body.contains("U\u{2022}"))
            for fact in item.facts {
                #expect(!fact.value.contains("U\u{2022}"))
            }
        }
        let n1AccountFact = CanonicalMarket.notifications.first(where: { $0.id == "n1" })?.facts.first(where: { $0.label == "Account" })
        #expect(n1AccountFact?.value == "DU0000000 \u{00B7} Paper")
    }

    // MARK: - 4. BarGenerator Continuity, 5-Session Intraday Bars, 400 Daily Bars, Volume Profile, Option Bars, & Lock Candles

    @Test("BarGenerator matches canonical endpoints, 5-session non-overlapping bars, 400-day history, half-days/holidays, option intraday bars, and PLD lock-screen gaps")
    func barGeneratorSessionsContinuityAndLockCandles() throws {
        // Endpoint & story-anchor invariants across all 49 symbols.
        for inst in CanonicalMarket.allInstruments {
            #expect(BarGenerator.price(symbol: inst.symbol, dayOffset: 0, minuteET: 832) == inst.last)
            #expect(BarGenerator.price(symbol: inst.symbol, dayOffset: -1, minuteET: 960) == inst.previousClose)
            #expect(BarGenerator.lastPrice(symbol: inst.symbol, tick: 0) == inst.last)
        }
        #expect(BarGenerator.price(symbol: "NVDA", dayOffset: 0, minuteET: 581) == 181.20)
        #expect(BarGenerator.price(symbol: "NVDA", dayOffset: 0, minuteET: 693) == 183.12)
        #expect(BarGenerator.price(symbol: "AAPL", dayOffset: 0, minuteET: 575) == 218.40)
        #expect(BarGenerator.price(symbol: "AAPL", dayOffset: 0, minuteET: 768) == 222.80)
        #expect(BarGenerator.price(symbol: "AMD", dayOffset: 0, minuteET: 375) == 138.90)

        // Non-overlapping 5-session 1-minute bars on trade date 0 (`Thu 8:00 PM ET -> Fri 1:52 PM ET` = 1,072 minutes).
        let nvda1m = BarGenerator.bars(symbol: "NVDA", interval: .minute1, dayOffset: 0, extendedHours: true)
        #expect(nvda1m.count == 1_072)
        #expect(nvda1m.first?.session == SessionKind.early.rawValue)
        #expect(nvda1m.last?.session == SessionKind.regular.rawValue)
        #expect(nvda1m.last?.close == 184.35)

        var seenSessions: [String] = []
        for idx in nvda1m.indices {
            let b = nvda1m[idx]
            #expect(b.low <= min(b.open, b.close))
            #expect(b.high >= max(b.open, b.close))
            #expect(b.tradeDayOffset == 0)
            // Guards keep NVDA strictly below 190 alert and above 172 working stop.
            #expect(b.close < 190.0 && b.close > 172.0)
            if idx > 0 {
                #expect(nvda1m[idx - 1].timestamp < b.timestamp)
            }
            if let sess = b.session, seenSessions.last != sess {
                seenSessions.append(sess)
            }
        }
        #expect(seenSessions == ["early", "overnight", "pre", "regular"])

        // Sum of 1-minute trade-day volumes equals canonical quote volume at tick 0.
        let nvdaQuote0 = try #require(BarGenerator.quote(symbol: "NVDA", tick: 0))
        let total1mVol = nvda1m.reduce(0) { $0 + $1.volume }
        #expect(nvdaQuote0.volume == total1mVol)

        // Yesterday (`dayOffset == -1`) includes all 5 sessions (`early`, `overnight`, `pre`, `regular`, `after`).
        let nvdaPrev5m = BarGenerator.bars(symbol: "NVDA", interval: .minute5, dayOffset: -1, extendedHours: true)
        #expect(nvdaPrev5m.count == 288)
        let prevSessions = Set(nvdaPrev5m.compactMap(\.session))
        #expect(prevSessions == Set(["early", "overnight", "pre", "regular", "after"]))

        // Index bars (`SPX`) only appear in regular hours with 0 volume even when extendedHours == true.
        let spx5m = BarGenerator.bars(symbol: "SPX", interval: .minute5, dayOffset: 0, extendedHours: true)
        #expect(!spx5m.isEmpty)
        #expect(spx5m.allSatisfy { $0.session == SessionKind.regular.rawValue && $0.volume == 0 })

        // Half-day (`Fri Nov 27 2026`, offset -7) closes regular hours at 1:00 PM ET; Thanksgiving (`Thu Nov 26 2026`, offset -8) is a holiday.
        let nov27Offset = TradeDate(year: 2026, month: 11, day: 27).mockDayOffset
        let nov26Offset = TradeDate(year: 2026, month: 11, day: 26).mockDayOffset
        #expect(BarGenerator.isHalfDay(dayOffset: nov27Offset))
        #expect(BarGenerator.closeMinuteET(dayOffset: nov27Offset) == 780)
        let halfDayReg = BarGenerator.bars(symbol: "SPY", interval: .minute30, dayOffset: nov27Offset, extendedHours: false)
        #expect(halfDayReg.count == 7) // 9:30 AM..1:00 PM ET = 210 minutes = 7 x 30m bars
        #expect(BarGenerator.holidayName(dayOffset: nov26Offset) == "Thanksgiving")
        #expect(BarGenerator.dayStats(symbol: "SPY", dayOffset: nov26Offset) == nil)
        #expect(BarGenerator.bars(symbol: "SPY", interval: .minute5, dayOffset: nov26Offset, extendedHours: true).isEmpty)

        // 400 daily bars (`1D`), 104 weekly bars (`1W`), 24 monthly bars (`1M`), sub-minute (`15s`), sparkline, volume profile, and vol history.
        let daily400 = BarGenerator.bars(symbol: "SPY", interval: .day1, count: 400)
        #expect(daily400.count == 400)
        #expect(daily400.last?.close == 613.30)
        #expect(BarGenerator.bars(symbol: "SPY", interval: .week1).count == 84)
        #expect(BarGenerator.bars(symbol: "SPY", interval: .month1).count == 20)
        let sec15 = BarGenerator.bars(symbol: "NVDA", interval: .second15, count: 16)
        #expect(sec15.count == 16)

        let spark = BarGenerator.sparkline(symbol: "NVDA", count: 40)
        #expect(spark.count == 40)
        #expect(spark.last == 184.35)

        let profile = BarGenerator.volumeProfile(symbol: "NVDA", dayOffset: 0, bins: 24, regularHoursOnly: true)
        let regStats = try #require(BarGenerator.dayStats(symbol: "NVDA", dayOffset: 0))
        #expect(profile.count == 24)
        #expect(Int(profile.reduce(0.0) { $0 + $1.size }.rounded()) == regStats.volume)

        let volHist = BarGenerator.volatilityHistory(symbol: "TSLA", days: 60)
        #expect(volHist.count == 60)
        #expect(volHist.last?.impliedVolatility == 0.46)

        // Option bars: TSLA has extended option sessions (7:30–9:25 AM pre + regular), while `extendedHours: false` returns regular only; `1D` daily EOD option bars return `[]`.
        let opt5mExt = BarGenerator.bars(contract: CanonicalMarket.heldTSLAPutContract, interval: .minute5, query: .latest())
        #expect(!opt5mExt.isEmpty)
        #expect(opt5mExt.contains { $0.session == SessionKind.pre.rawValue })
        #expect(opt5mExt.last?.session == SessionKind.regular.rawValue)
        #expect(opt5mExt.last?.close == 8.95)
        let opt5mRth = BarGenerator.bars(contract: CanonicalMarket.heldTSLAPutContract, interval: .minute5, query: .latest(), extendedHours: false)
        #expect(!opt5mRth.isEmpty)
        #expect(opt5mRth.allSatisfy { $0.session == SessionKind.regular.rawValue })
        #expect(opt5mRth.last?.close == 8.95)
        let opt1D = BarGenerator.bars(contract: CanonicalMarket.heldTSLAPutContract, interval: .day1, query: .dailyHistory(days: 30))
        #expect(opt1D.isEmpty)

        // Lock-screen 15m SMART candles (`68` bars from Thu 9:00 PM ET; `PLD` has exact 12 zero-volume overnight buckets).
        for sym in CanonicalMarket.lockSearchSymbols {
            let lockBars = BarGenerator.lockScreenBars(symbol: sym, dayOffset: 0)
            #expect(lockBars.count == 68)
            #expect(lockBars.first?.session == SessionKind.overnight.rawValue)
            #expect(lockBars.last?.close == CanonicalMarket.instrument(for: sym)?.last)
        }
        let pldLockBars = BarGenerator.lockScreenBars(symbol: "PLD", dayOffset: 0)
        let emptyOvernightIndices = Set(pldLockBars.enumerated().compactMap { idx, bar in
            bar.volume == 0 ? idx : nil
        })
        #expect(emptyOvernightIndices == BarGenerator.pldEmptyOvernight15mIndices)
        for idx in emptyOvernightIndices {
            let b = pldLockBars[idx]
            #expect(b.open == b.close && b.high == b.low && b.open == b.high)
        }
    }

    // MARK: - 5. ChainAndBookGenerator Expirations, Option Chains, Model Solver, Order Book, & Time and Sales

    @Test("ChainAndBookGenerator matches TSLA Dec 18 340 P chain figures, Black-Scholes model solver, SMART vs NYSE/Index books, and Time & Sales")
    func chainBookAndTimeAndSalesParity() throws {
        // Expirations (`[0, 7, 14, 20, 27, 42, 77, 105]` DTE, AVGO Dec 10 earnings flag, empty for indices).
        let avgoExps = ChainAndBookGenerator.expirations(underlying: "AVGO")
        #expect(avgoExps.map(\.dte) == [0, 7, 14, 20, 27, 42, 77, 105])
        #expect(!avgoExps[0].spansEarnings) // Dec 4 (0 DTE) is before Dec 10 earnings
        #expect(avgoExps[1].spansEarnings)  // Dec 11 (7 DTE) spans Dec 10 earnings
        #expect(avgoExps[2].id == "20261218")
        #expect(avgoExps[2].kind == .monthly)
        #expect(ChainAndBookGenerator.expirations(underlying: "SPX").isEmpty)

        // Exact TSLA 20261218 option chain parity with `keel-data.js`.
        let tslaChain = try #require(ChainAndBookGenerator.optionChain(underlying: "TSLA", expiryId: "20261218", tick: 0))
        #expect(tslaChain.symbol == "TSLA")
        #expect(tslaChain.dte == 14)
        #expect(tslaChain.spot == 346.77)
        #expect(tslaChain.strikeStep == 5.0)
        #expect(tslaChain.ivRank == 35)
        #expect(tslaChain.rows.count == 19)
        #expect(tslaChain.atmIndex == 9)
        #expect(tslaChain.rows[tslaChain.atmIndex].strike == 345.0)

        let row340 = try #require(tslaChain.rows.first(where: { $0.strike == 340.0 }))
        #expect(row340.put.bid == 8.86)
        #expect(row340.put.ask == 9.04)
        #expect(row340.put.mid == 8.95)
        #expect(row340.put.last == 9.01)
        #expect(row340.put.impliedVolatility == 0.4558)
        #expect(row340.put.delta == -0.38)
        #expect(row340.put.gamma == 0.012)
        #expect(row340.put.theta == -0.29)
        #expect(row340.put.vega == 0.31)
        #expect(row340.put.openInterest == 64_563)
        #expect(row340.put.volume == 4_267)
        #expect(row340.put.heldQuantity == -2)
        #expect(row340.call.heldQuantity == 0)
        #expect(ChainAndBookGenerator.optionChain(underlying: "SPX", expiryId: "20261218") == nil)

        // Held option historical mark (`8.85` at Thu close, `8.95` at canonical now) & single-contract quote / model calculator.
        #expect(ChainAndBookGenerator.heldOptionMark(dayOffset: -1, minuteET: 960) == 8.85)
        #expect(ChainAndBookGenerator.heldOptionMark(dayOffset: 0, minuteET: 832) == 8.95)
        let optQuote = try #require(ChainAndBookGenerator.optionQuote(underlying: "TSLA", expiryId: "20261218", strike: 340.0, right: .put))
        #expect(optQuote.markPrice == 8.95)
        #expect(optQuote.previousClose == 8.85)

        let solvedFromPrice = try ChainAndBookGenerator.calculateOptionModel(
            contract: CanonicalMarket.heldTSLAPutContract,
            optionPrice: 8.95,
            impliedVol: nil,
            spot: 346.77
        )
        #expect(solvedFromPrice.optionPrice == 8.95)
        #expect(solvedFromPrice.impliedVolatility == 0.4558)
        let pricedFromIV = try ChainAndBookGenerator.calculateOptionModel(
            contract: CanonicalMarket.heldTSLAPutContract,
            optionPrice: nil,
            impliedVol: ChainAndBookGenerator.heldOptionSolvedIV,
            spot: 346.77
        )
        #expect(pricedFromIV.optionPrice == 8.95)

        // Order book: 10-level SMART depth for NASDAQ/ARCA, 1-level top-of-book for NYSE, empty note for indices.
        let nvdaBook = ChainAndBookGenerator.orderBook(symbol: "NVDA", tick: 0, levels: 10)
        let nvdaQuote = try #require(BarGenerator.quote(symbol: "NVDA", tick: 0))
        #expect(nvdaBook.isFullDepthSubscribed)
        #expect(nvdaBook.note == nil)
        #expect(nvdaBook.bids.count == 10)
        #expect(nvdaBook.asks.count == 10)
        #expect(nvdaBook.bids.first?.price == nvdaQuote.bid)
        #expect(nvdaBook.asks.first?.price == nvdaQuote.ask)
        let bestBidSum = nvdaBook.bids.prefix(3).filter { $0.price == nvdaBook.bids.first?.price }.reduce(0) { $0 + $1.size }
        let bestAskSum = nvdaBook.asks.prefix(3).filter { $0.price == nvdaBook.asks.first?.price }.reduce(0) { $0 + $1.size }
        #expect(bestBidSum == nvdaQuote.bidSize)
        #expect(bestAskSum == nvdaQuote.askSize)

        for nyseSym in ["TSM", "F", "BRK B"] {
            let nyseBook = ChainAndBookGenerator.orderBook(symbol: nyseSym, tick: 0, levels: 10)
            #expect(!nyseBook.isFullDepthSubscribed)
            #expect(nyseBook.bids.count == 1)
            #expect(nyseBook.asks.count == 1)
            #expect(nyseBook.note == "Top of book only. A full book needs NYSE OpenBook at IB.")
        }

        let spxBook = ChainAndBookGenerator.orderBook(symbol: "SPX", tick: 0, levels: 10)
        #expect(spxBook.bids.isEmpty && spxBook.asks.isEmpty)
        #expect(spxBook.note == "An index has no order book.")

        // Time & Sales (`30` prints newest-first) and `quoteAtFill`.
        let prints = ChainAndBookGenerator.timeAndSales(symbol: "NVDA", tick: 0, count: 30)
        #expect(prints.count == 30)
        #expect(prints.first?.price == nvdaQuote.last)
        #expect(prints.first?.size == nvdaQuote.lastSize)
        for idx in 1..<prints.count {
            #expect(prints[idx - 1].timestamp >= prints[idx].timestamp)
        }
        #expect(ChainAndBookGenerator.timeAndSales(symbol: "SPX", tick: 0, count: 30).isEmpty)

        let f1 = try #require(CanonicalMarket.executions.first(where: { $0.id == "f1" }))
        let fillSnap = try #require(ChainAndBookGenerator.quoteAtFill(contract: f1.contract, at: f1.timestamp))
        #expect(fillSnap.bid <= 222.80 && fillSnap.ask >= 222.80)
        let spxContract = try #require(CanonicalMarket.contract(for: "SPX"))
        #expect(ChainAndBookGenerator.quoteAtFill(contract: spxContract, at: f1.timestamp) == nil)
    }

    // MARK: - 6. News, Bulletins, 6 Market Scanners, and 60-Day Historical Replay Curves

    @Test("News providers, 16 articles, 2 bulletins, 6 scanners, and 60-day historical replay curves match keel-data.js and KD-FIX")
    func newsScannersAndSixtyDayReplayParity() throws {
        // 3 providers, 16 headlines, 16 market-colour articles agreeing with KD-FIX levels, 2 bulletins.
        #expect(NewsAndScannerDataset.providers.map(\.code) == ["BRFG", "BRFUPDN", "DJNL"])
        #expect(NewsAndScannerDataset.allHeadlines.count == 16)
        #expect(NewsAndScannerDataset.bulletins.count == 2)

        let nvdaNews = NewsAndScannerDataset.headlines(symbol: "NVDA", limit: 5)
        #expect(nvdaNews.count == 5)
        #expect(nvdaNews[0].id == "h2" && nvdaNews[0].directlyMentionsQuerySymbol)
        #expect(nvdaNews[1].id == "h13" && nvdaNews[1].directlyMentionsQuerySymbol)
        #expect(!nvdaNews[2].directlyMentionsQuerySymbol)

        for headline in NewsAndScannerDataset.allHeadlines {
            let body = try NewsAndScannerDataset.article(providerCode: headline.providerCode, articleId: headline.articleId)
            #expect(body.paragraphs.count >= 2)
        }
        let h1 = try #require(NewsAndScannerDataset.article(id: "h1"))
        #expect(h1.paragraphs[0].contains("6,154.21 (+1.17%)"))
        let h11 = try #require(NewsAndScannerDataset.article(id: "h11"))
        #expect(h11.paragraphs[0].hasPrefix("At the close the S&P 500 stood at 6,083.27 (\u{2212}0.48%)"))
        #expect(throws: BrokerError.articleNotFound(providerCode: "DJNL", articleId: "h1")) {
            _ = try NewsAndScannerDataset.article(providerCode: "DJNL", articleId: "h1")
        }

        // All 6 scanners match `keel-data.js` (`KD-FIX` §5).
        #expect(NewsAndScannerDataset.scannerDescriptors.count == 6)
        let gainers = try NewsAndScannerDataset.runScanner(code: "TOP_PERC_GAIN")
        #expect(gainers.count == 8)
        #expect(gainers[0].symbol == "SOXL" && gainers[0].extraLabel == "+2.66")
        #expect(gainers[1].symbol == "SMCI" && gainers[1].extraLabel == "+3.36")

        let losers = try NewsAndScannerDataset.runScanner(code: "TOP_PERC_LOSE")
        #expect(losers[0].symbol == "RIVN" && losers[0].extraLabel == "\u{2212}0.71")
        #expect(losers[1].symbol == "NIO" && losers[1].extraLabel == "\u{2212}0.22")

        let active = try NewsAndScannerDataset.runScanner(code: "MOST_ACTIVE")
        #expect(active[0].symbol == "NVDA" && active[0].extraLabel == "$31.7B")
        #expect(active[6].symbol == "SPY" && active[6].extraLabel == "$28.4B")

        let hot = try NewsAndScannerDataset.runScanner(code: "HOT_BY_VOLUME")
        #expect(hot[0].symbol == "SOXL" && hot[0].extraLabel == "1.9\u{00D7} usual volume")
        #expect(!hot.map(\.symbol).contains("IWM"))

        let gapUp = try NewsAndScannerDataset.runScanner(code: "TOP_OPEN_PERC_GAIN")
        #expect(gapUp[0].symbol == "SMCI" && gapUp[0].extraLabel == "Opened +3.36%")
        #expect(gapUp[6].symbol == "PLTR" && gapUp[6].extraLabel == "Opened +1.56%")
        #expect(gapUp[7].symbol == "QQQ" && gapUp[7].extraLabel == "Opened +1.48%")

        let highIV = try NewsAndScannerDataset.runScanner(code: "HIGH_OPT_IMP_VOLAT")
        #expect(highIV[0].symbol == "SOXL" && highIV[0].extraLabel == "IV 105%")
        #expect(highIV[1].symbol == "SMCI" && highIV[1].extraLabel == "IV 92%")
        #expect(throws: BrokerError.scannerNotFound(code: "UNKNOWN_SCAN")) {
            _ = try NewsAndScannerDataset.runScanner(code: "UNKNOWN_SCAN")
        }

        // 60-day historical replay (`KD.accountAt`, `KD.positionsAt`, `KD.dayInfo`, `KD.calendar`, `KD.events`).
        let nowPt = CanonicalMarket.accountAt(dayOffset: 0, minuteET: 832)
        #expect(nowPt.netLiquidation == 248_840.30)
        #expect(nowPt.dayPnL == 5_640.20)
        #expect(nowPt.realizedPnL == 412.60)

        let openPt = CanonicalMarket.accountAt(dayOffset: 0, minuteET: 570)
        #expect(openPt.netLiquidation == 244_939.70)
        #expect(openPt.dayPnL == 1_739.60)
        #expect(openPt.realizedPnL == 0.00)

        let thuClosePt = CanonicalMarket.accountAt(dayOffset: -1, minuteET: 960)
        #expect(thuClosePt.netLiquidation == 243_200.10)
        #expect(thuClosePt.dayPnL == -972.28)
        #expect(thuClosePt.realizedPnL == 904.00)

        let thuAfterPt = CanonicalMarket.accountAt(dayOffset: -1, minuteET: 1_100)
        #expect(thuAfterPt.netLiquidation == 243_671.80)
        #expect(thuAfterPt.dayPnL == -500.58)
        #expect(thuAfterPt.realizedPnL == 904.00)

        // At Thu 8:00 PM ET (`-1, 1200`), trade date rolls to Friday (`0`) and realized P&L resets to `0.00`.
        let thuRollPt = CanonicalMarket.accountAt(dayOffset: -1, minuteET: 1_200)
        #expect(thuRollPt.tradeDayOffset == 0)
        #expect(thuRollPt.realizedPnL == 0.00)

        // Historical position reconstruction across fills: before f1 (`0, 768`) AAPL had 350 shares; before f6 (`-2, 845`) TSLA-P340 did not exist.
        let posBeforeF1 = CanonicalMarket.positionsAt(dayOffset: 0, minuteET: 700)
        #expect(posBeforeF1.first(where: { $0.id == "AAPL" })?.quantity == 350)
        let posBeforeF6 = CanonicalMarket.positionsAt(dayOffset: -2, minuteET: 800)
        #expect(posBeforeF6.first(where: { $0.id == "TSLA-P340" }) == nil)
        #expect(posBeforeF6.first(where: { $0.id == "NVDA" })?.quantity == 450)

        // Across 60 trading days, position day P&Ls at regular close reconcile with `accountAt` daily P&L within rounding pennies.
        for tdOffset in BarGenerator.tradingDayOffsets.prefix(60) {
            let endMin = (tdOffset == 0) ? 832 : BarGenerator.closeMinuteET(dayOffset: tdOffset)
            let acctPt = CanonicalMarket.accountAt(dayOffset: tdOffset, minuteET: endMin)
            let posPt = CanonicalMarket.positionsAt(dayOffset: tdOffset, minuteET: endMin)
            let posSum = posPt.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) }
            #expect(abs(posSum - acctPt.dayPnL) <= 0.05)
        }

        // `dayInfo`, `replayCalendar`, and `timelineEvents`.
        let todayInfo = CanonicalMarket.dayInfo(tradeDayOffset: 0)
        #expect(todayInfo.isTradingDay && !todayInfo.isHalfDay)
        #expect(todayInfo.startsLabel == "Thu 8:00 PM")
        #expect(todayInfo.fillsCount == 3)
        #expect(todayInfo.sessions.count == 5)
        #expect(todayInfo.sessions.reduce(0.0) { $0 + $1.durationHours } == 24.0)

        let dec25Offset = TradeDate(year: 2026, month: 12, day: 25).mockDayOffset
        let xmasInfo = CanonicalMarket.dayInfo(tradeDayOffset: dec25Offset)
        #expect(!xmasInfo.isTradingDay)
        #expect(xmasInfo.holidayName == "Christmas")
        #expect(xmasInfo.sessions.isEmpty)

        let decGrid = CanonicalMarket.replayCalendar(year: 2026, month: 12)
        #expect(decGrid.count == 5)
        #expect(decGrid.allSatisfy { $0.count == 7 })
        let flatDec = decGrid.flatMap { $0 }.filter(\.isInDisplayedMonth)
        #expect(flatDec.count == 31)
        #expect(flatDec.first(where: { $0.dayOfMonth == 4 })?.dayPnL == 5_640.20)
        #expect(flatDec.first(where: { $0.dayOfMonth == 24 })?.isHalfDay == true)
        #expect(flatDec.first(where: { $0.dayOfMonth == 25 })?.holidayName == "Christmas")

        let todayEvents = CanonicalMarket.timelineEvents(tradeDayOffset: 0)
        #expect(todayEvents.count == todayInfo.eventsCount)
        #expect(todayEvents.contains(where: { $0.kind == .fill && $0.referenceId == "f1" }))
        #expect(todayEvents.contains(where: { $0.kind == .connection && $0.referenceId == "n4" }))
        #expect(todayEvents.contains(where: { $0.kind == .news && $0.referenceId == "h1" }))
    }

    // MARK: - 7. T21 Historical ContractMetadata.schedule & Raw Values Beside Every Ready-Made Text

    @Test("ContractMetadata.schedule answers for past trade dates across all 400 daily bars (incl. Nov 26 holiday & Nov 27 half-day) and every dataset text carries its raw value")
    func contractMetadataHistoricalScheduleAndDatasetRawValues() throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let spy = try #require(CanonicalMarket.contract(for: "SPY"))
        let spx = try #require(CanonicalMarket.contract(for: "SPX"))
        let spyOption = try Contract.option(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)

        let nvdaMeta = try CanonicalMarket.contractMetadata(for: nvda)
        let spyMeta = try CanonicalMarket.contractMetadata(for: spy)
        let spxMeta = try CanonicalMarket.contractMetadata(for: spx)
        let spyOptMeta = try CanonicalMarket.contractMetadata(for: spyOption)

        // Thu Nov 26 2026 is Thanksgiving holiday; Fri Nov 27 2026 is Black Friday half-day.
        let nov26 = TradeDate(year: 2026, month: 11, day: 26)
        let nov27 = TradeDate(year: 2026, month: 11, day: 27)
        for meta in [nvdaMeta, spyMeta, spxMeta, spyOptMeta] {
            #expect(meta.schedule.holidayName(on: nov26) == "Thanksgiving")
            #expect(!meta.schedule.isTradingDay(nov26))
            #expect(!meta.schedule.isHalfDay(nov26))
            #expect(meta.schedule.segments(for: nov26).isEmpty)

            #expect(meta.schedule.isTradingDay(nov27))
            #expect(meta.schedule.isHalfDay(nov27))
            #expect(meta.schedule.holidayName(on: nov27) == nil)
            #expect(meta.schedule.regularOpenMinute(on: nov27) == 570)
            #expect(meta.schedule.regularCloseMinute(on: nov27) == 780)
        }
        #expect(nvdaMeta.schedule.afterHoursCloseMinute(on: nov27) == 1_020)
        #expect(spyOptMeta.schedule.regularCloseMinute(on: CanonicalMarket.canonicalTradeDate) == 975)

        // Historical coverage reaches back across all 400 daily bars (including 2025 holidays & half-days).
        let daily400 = BarGenerator.bars(symbol: "SPY", interval: .day1, count: 400)
        #expect(daily400.count == 400)
        let oldestBarDate = EasternWallTime(date: try #require(daily400.first?.timestamp)).calendarDate
        let covered = try #require(nvdaMeta.schedule.coveredOverrideRange)
        #expect(covered.lowerBound <= oldestBarDate)
        for bar in daily400 {
            let td = EasternWallTime(date: bar.timestamp).calendarDate
            #expect(nvdaMeta.schedule.isTradingDay(td))
            #expect(nvdaMeta.schedule.isHalfDay(td) == BarGenerator.isHalfDay(dayOffset: td.mockDayOffset))
        }
        let thanksgiving2025 = TradeDate(year: 2025, month: 11, day: 27)
        let blackFriday2025 = TradeDate(year: 2025, month: 11, day: 28)
        let memorial2025 = TradeDate(year: 2025, month: 5, day: 26)
        #expect(nvdaMeta.schedule.holidayName(on: thanksgiving2025) == "Thanksgiving")
        #expect(!nvdaMeta.schedule.isTradingDay(thanksgiving2025))
        #expect(nvdaMeta.schedule.isHalfDay(blackFriday2025))
        #expect(nvdaMeta.schedule.holidayName(on: memorial2025) == "Memorial Day")

        // Every ready-made English text in CanonicalMarket, ChainAndBookGenerator, and NewsAndScannerDataset has its raw value.
        let acct = CanonicalMarket.accountFigures(tick: 0)
        #expect(acct.asOfLabel == "1:50 PM" && acct.asOfMinuteET == 830 && acct.asOfTimestamp == CanonicalMarket.accountAsOfTimestamp)
        #expect(acct.lookAhead?.atLabel == "4:00 PM" && acct.lookAhead?.atMinute == 960)
        #expect(acct.postExpiration?.expiryLabel == "Dec 18" && acct.postExpiration?.expiryDate == TradeDate(year: 2026, month: 12, day: 18))

        let expirations = ChainAndBookGenerator.expirations(underlying: "NVDA")
        #expect(expirations.count == 8)
        for exp in expirations {
            #expect(exp.label == exp.tradeDate.shortLabel)
            #expect(exp.longLabel == "\(exp.tradeDate.shortLabel) \(exp.tradeDate.year)")
            #expect(exp.lastTradeTimeLabel == "Last trade \(KeelFormat.timeOfDay(minute: exp.lastTradeMinuteET)) ET")
        }
        let dec24Exp = try #require(expirations.first(where: { $0.tradeDate == TradeDate(year: 2026, month: 12, day: 24) }))
        #expect(dec24Exp.lastTradeMinuteET == 780 && dec24Exp.lastTradeTimeLabel == "Last trade 1:00 PM ET")

        let chainSnap = try #require(ChainAndBookGenerator.optionChain(underlying: "TSLA", expiryId: "20261218"))
        #expect(chainSnap.expiryDate == TradeDate(year: 2026, month: 12, day: 18))
        let modelQuote = try ChainAndBookGenerator.calculateOptionModel(
            contract: CanonicalMarket.heldTSLAPutContract,
            optionPrice: 8.95,
            impliedVol: nil,
            spot: 346.77
        )
        #expect(modelQuote.source == .ibModel && modelQuote.sourceLabel == "IB model")

        for headline in NewsAndScannerDataset.allHeadlines {
            #expect(headline.timeLabel == KeelFormat.timeOfDay(minute: headline.minuteET))
            #expect(headline.tradeDate == TradeDate(mockDayOffset: headline.dayOffset))
            let article = try NewsAndScannerDataset.article(providerCode: headline.providerCode, articleId: headline.articleId)
            #expect(article.timeLabel == KeelFormat.timeOfDay(minute: article.minuteET))
            #expect(article.tradeDate == TradeDate(mockDayOffset: article.dayOffset))
        }

        let expectedKinds: [ScannerPresetCode: ScannerExtraKind] = [
            .topPercGain: .priceChange,
            .topPercLose: .priceChange,
            .mostActive: .dollarVolume,
            .hotByVolume: .usualVolumeMultiple,
            .topOpenPercGain: .openGapPercent,
            .highOptImpVolat: .optionImpliedVolatility
        ]
        for desc in NewsAndScannerDataset.scannerDescriptors {
            let preset = try #require(desc.preset)
            let rows = try NewsAndScannerDataset.runScanner(code: desc.code)
            #expect(!rows.isEmpty)
            for row in rows {
                #expect(row.preset == preset)
                #expect(row.extraKind == expectedKinds[preset])
                #expect(row.extraValue != nil)
            }
        }
        let mostActiveRow = try #require(try NewsAndScannerDataset.runScanner(code: "MOST_ACTIVE").first)
        #expect(mostActiveRow.extraKind == .dollarVolume)
        #expect((mostActiveRow.extraValue ?? 0) > (mostActiveRow.metricValue ?? 0))

        let todayInfo = CanonicalMarket.dayInfo(tradeDayOffset: 0)
        #expect(todayInfo.startsAt == EasternWallTime(calendarDate: TradeDate(mockDayOffset: -1), minuteOfDay: 1_200))
    }

    // MARK: - 8. T22/T23 Four Simulated Option Session Groups (`GATEWAY-FACTS.md`) & Symbol Search Rules

    @Test("T23 simulated options follow all four GATEWAY-FACTS groups (plus unlisted 9:30-4:00 fallback) across metadata, bars, and quotes, and search keeps STK in USD (!= VALUE) plus built-in indexes")
    func simulatedOptionSessionGroupsAndSearch() throws {
        let group1Expected: Set<String> = [
            "NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "AVGO", "TSM", "GOOGL",
            "NFLX", "INTC", "MU", "MRVL", "PLTR", "ORCL", "BAC", "F", "PFE"
        ]
        let group2Expected: Set<String> = ["SPY", "QQQ", "IWM", "GLD"]
        let group3Expected: Set<String> = ["DIA", "SOXL", "SMH", "TLT"]
        let group4ListedExpected: Set<String> = [
            "QCOM", "ARM", "SMCI", "COIN", "COST", "RIVN", "SOFI", "CRM",
            "UBER", "DIS", "JPM", "XOM", "NIO", "ANT", "KO", "VST"
        ]

        #expect(CanonicalMarket.extendedRegular400OptionUnderlyings == group1Expected)
        #expect(CanonicalMarket.extendedRegular415OptionUnderlyings == group2Expected)
        #expect(CanonicalMarket.regular415OnlyOptionUnderlyings == group3Expected)
        #expect(CanonicalMarket.listedRegular400OnlyOptionUnderlyings == group4ListedExpected)
        #expect(CanonicalMarket.extendedSessionOptionUnderlyings == group1Expected.union(group2Expected))

        // Unlisted symbol (`BRK B`) falls back to Group 4 (`9:30 AM to 4:00 PM` regular only).
        #expect(CanonicalMarket.optionSessionGroup(underlying: "BRK B") == .regularOnly400)

        // 1. Metadata & schedules across all tradable stocks/ETFs in CanonicalMarket:
        let fri = CanonicalMarket.canonicalTradeDate
        for sym in CanonicalMarket.dataKitStockAndETFSymbols + CanonicalMarket.lockExtraStockSymbols {
            let opt = try Contract.option(underlying: sym, expiry: "20261218", strike: 100.0, right: .call)
            let meta = try CanonicalMarket.contractMetadata(for: opt)
            let group = CanonicalMarket.optionSessionGroup(underlying: sym)
            let expectedRegClose = (group == .extendedRegular415 || group == .regularOnly415) ? 975 : 960
            #expect(meta.schedule.hasExtendedSessions == group.hasExtendedSession, "Unexpected extended option flag for \(sym)")
            #expect(meta.contract.sessionSchedule().hasExtendedSessions == group.hasExtendedSession)
            #expect(meta.schedule.regularCloseMinute(on: fri) == expectedRegClose, "Unexpected regular close for \(sym)")
        }

        // 2. Completed trading day (`dayOffset == -1`, Thu Dec 3 2026) 5-minute option bars across all 4 groups:
        let thuDec3 = TradeDate(mockDayOffset: -1)
        let aaplCall = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let spyCall = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)
        let diaCall = try CanonicalMarket.optionContract(underlying: "DIA", expiry: "20261218", strike: 450.0, right: .call)
        let qcomCall = try CanonicalMarket.optionContract(underlying: "QCOM", expiry: "20261218", strike: 175.0, right: .call)

        // Group 1 (`AAPL`): 7:30–9:20 AM (`pre`, 23 bars) + 9:30 AM–3:55 PM (`regular`, 78 bars) + 4:00–4:10 PM (`after`, 3 bars).
        let aapl5m = BarGenerator.bars(contract: aaplCall, interval: .minute5, query: .tradeDay(thuDec3), extendedHours: true)
        let aaplMinutes = aapl5m.map { EasternWallTime(date: $0.timestamp).minuteOfDay }
        #expect(aaplMinutes.first == 450)
        #expect(aaplMinutes.contains(560))
        #expect(!aaplMinutes.contains(565))
        #expect(aaplMinutes.contains(570))
        #expect(aaplMinutes.last == 970)
        #expect(aapl5m.count == 23 + 78 + 3)
        #expect(aapl5m.first?.session == SessionKind.pre.rawValue)
        #expect(aapl5m.last?.session == SessionKind.after.rawValue)

        // Group 2 (`SPY`): 7:30–9:20 AM (`pre`, 23 bars) + 9:30 AM–4:10 PM (`regular` all the way to 4:15 PM, 81 bars, zero `.after`).
        let spy5m = BarGenerator.bars(contract: spyCall, interval: .minute5, query: .tradeDay(thuDec3), extendedHours: true)
        #expect(spy5m.count == 23 + 81)
        #expect(spy5m.first?.session == SessionKind.pre.rawValue)
        #expect(spy5m.last?.session == SessionKind.regular.rawValue)
        #expect(!spy5m.contains { $0.session == SessionKind.after.rawValue })

        // Group 3 (`DIA`): 9:30 AM–4:10 PM (`regular` only, 81 bars, no pre-market or after-hours).
        let dia5m = BarGenerator.bars(contract: diaCall, interval: .minute5, query: .tradeDay(thuDec3), extendedHours: true)
        let diaMinutes = dia5m.map { EasternWallTime(date: $0.timestamp).minuteOfDay }
        #expect(diaMinutes.first == 570)
        #expect(diaMinutes.last == 970)
        #expect(dia5m.count == 81)
        #expect(dia5m.allSatisfy { $0.session == SessionKind.regular.rawValue })

        // Group 4 (`QCOM`): 9:30 AM–3:55 PM (`regular` only, 78 bars).
        let qcom5m = BarGenerator.bars(contract: qcomCall, interval: .minute5, query: .tradeDay(thuDec3), extendedHours: true)
        let qcomMinutes = qcom5m.map { EasternWallTime(date: $0.timestamp).minuteOfDay }
        #expect(qcomMinutes.first == 570)
        #expect(qcomMinutes.last == 955)
        #expect(qcom5m.count == 78)
        #expect(qcom5m.allSatisfy { $0.session == SessionKind.regular.rawValue })

        // 3. Simulated option quotes across the 7 moments on Fri Dec 4 2026 (`7:29, 7:30, 9:25, 9:30 AM, 4:00, 4:14, 4:15 PM`):
        // Columns: `(hour, min, group1and2Open, group3Open, group4Open)`
        let quoteChecks: [(Int, Int, Bool, Bool, Bool)] = [
            (7, 29, false, false, false),
            (7, 30, true, false, false),
            (9, 25, false, false, false),
            (9, 30, true, true, true),
            (16, 0, true, true, false),
            (16, 14, true, true, false),
            (16, 15, false, false, false)
        ]
        for (h, m, g12Open, g3Open, g4Open) in quoteChecks {
            let ts = fri.easternDate(hour: h, minute: m)
            let aq = try #require(ChainAndBookGenerator.optionQuote(underlying: "AAPL", expiryId: "20261218", strike: 220.0, right: .call, at: ts))
            let dq = try #require(ChainAndBookGenerator.optionQuote(underlying: "DIA", expiryId: "20261218", strike: 450.0, right: .call, at: ts))
            let qq = try #require(ChainAndBookGenerator.optionQuote(underlying: "QCOM", expiryId: "20261218", strike: 175.0, right: .call, at: ts))
            if g12Open {
                #expect(aq.bid != nil && aq.ask != nil && (aq.bidSize ?? 0) > 0)
            } else {
                #expect(aq.bid == nil && aq.ask == nil && aq.bidSize == 0 && aq.askSize == 0 && aq.last != nil)
            }
            if g3Open {
                #expect(dq.bid != nil && dq.ask != nil && (dq.bidSize ?? 0) > 0)
            } else {
                #expect(dq.bid == nil && dq.ask == nil && dq.bidSize == 0 && dq.askSize == 0 && dq.last != nil)
            }
            if g4Open {
                #expect(qq.bid != nil && qq.ask != nil && (qq.bidSize ?? 0) > 0)
            } else {
                #expect(qq.bid == nil && qq.ask == nil && qq.bidSize == 0 && qq.askSize == 0 && qq.last != nil)
            }
        }

        // 4. Share-class search normalization, STK/USD (!= VALUE), and built-in index sourcing:
        for query in ["BRK.B", "BRK/B", "BRK-B", "BRK B", "brk.b", "berkshire"] {
            #expect(CanonicalMarket.searchSymbols(query: query).first?.symbol == "BRK B")
        }
        #expect(CanonicalMarket.normalizeSearchQuery("Amazon.com") == "AMAZON.COM")
        #expect(CanonicalMarket.searchSymbols(query: "Amazon.com").first?.symbol == "AMZN")

        for idx in ["SPX", "NDX", "RUT", "VIX"] {
            let matches = CanonicalMarket.searchSymbols(query: idx)
            #expect(matches.first?.symbol == idx)
            #expect(matches.first?.kind == .index)
        }
        let allMatches = CanonicalMarket.searchSymbols(query: "A", limit: 50)
        #expect(allMatches.allSatisfy { $0.primaryExchange.uppercased() != SymbolSearchMatch.delistedPrimaryExchange })
    }

    @Test("A14: the 52-week range, which draws only the days near the extremes, equals the range of all 252 daily bars")
    func week52RangeEqualsTheRangeOfAllDays() throws {
        // With barriers, held near a level, an index that follows a fund, a volatility index, an ordinary stock.
        for symbol in ["NVDA", "SPY", "SPX", "VIX", "AMZN", "PLD"] {
            let range = try #require(BarGenerator.week52Range(symbol: symbol))
            let days = BarGenerator.bars(symbol: symbol, interval: .day1, count: 252, extendedHours: false)
            #expect(days.count == 252)
            #expect(range.high == days.map(\.high).max(), "\(symbol)")
            #expect(range.low == days.map(\.low).min(), "\(symbol)")
            let quote = try #require(BarGenerator.quote(symbol: symbol))
            #expect(quote.week52High == range.high && quote.week52Low == range.low)
        }
    }
}
