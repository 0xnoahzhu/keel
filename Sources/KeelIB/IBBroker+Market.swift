import Foundation
import KeelDomain
import KeelWire

/// Quotes, order books and the tape.
extension IBBroker {
    /// One instrument the app reads the quote of. The app may know an ETF as a stock before IB has said what it is: events go out
    /// under the name the app asked with.
    struct QuoteLine {
        let contract: Contract
        var target: IBSubscriptionTarget?
        var readers: [IBQuoteConsumerRole: Int] = [:]
        var isOpening = false
        var snapshot = IBLiveQuoteSnapshot()
        var greeks: OptionGreeks?
        var vwap: Double?
        var openInterest: Int?
        var week52High: Double?
        var week52Low: Double?
        var historicalVolatility: Double?
        var impliedVolatility: Double?
        var shortableShares: Int?
        var shortableLevel: Double?
        var dividend: DividendInfo?
        var direction = 0
        var hasAskedForDelayed = false
        var published: Quote?

        var isWanted: Bool { readers.values.contains { $0 > 0 } }
    }

    struct DepthLine {
        let contract: Contract
        var target: IBSubscriptionTarget?
        let rows: Int
        var bids: [DepthLevel] = []
        var asks: [DepthLevel] = []
        var limitation: OrderBookLimitation?
        var note: String?
        var readers = 1
    }

    struct TapeLine {
        let contract: Contract
        var target: IBSubscriptionTarget?
        var readers = 1
    }

    /// Average volume and 52 weeks (165), mark price (221), volume and VWAP (233), shortable shares (236), last regular price (318),
    /// real-time historical volatility (411), dividends (456), implied volatility (106), news (292).
    private static let stockTicks = "106,165,221,233,236,292,318,411,456"
    /// Option volume (100), open interest (101), implied volatility (106), mark price (221).
    private static let optionTicks = "100,101,106,221"

    // MARK: - Quotes

    public func subscribeQuotes(_ contracts: [Contract]) async { await subscribeQuotes(contracts, for: .foreground) }

    public func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        let role: IBQuoteConsumerRole = role == .alert ? .alert : .foreground
        var fresh: [String] = []
        for contract in contracts {
            var line = quoteLines[contract.id] ?? QuoteLine(contract: contract)
            line.readers[role, default: 0] += 1
            let isFirstOfRole = line.readers[role] == 1
            quoteLines[contract.id] = line
            if let target = line.target {
                if isFirstOfRole { await openRole(role, target: target, of: contract.id) }
                if let quote = line.published { hub.publish(.quoteUpdated(contractId: contract.id, quote: quote)) }
            } else {
                fresh.append(contract.id)
            }
        }
        await openQuotes(fresh)
    }

    public func unsubscribeQuotes(_ contracts: [Contract]) async { await unsubscribeQuotes(contracts, for: .foreground) }

    public func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        let role: IBQuoteConsumerRole = role == .alert ? .alert : .foreground
        for contract in contracts {
            guard var line = quoteLines[contract.id], let count = line.readers[role], count > 0 else { continue }
            line.readers[role] = count - 1
            quoteLines[contract.id] = line.isWanted ? line : nil
            if count == 1, let target = line.target { try? await client.unsubscribeMarketData(target: target, role: role) }
        }
    }

    func openQuotes(_ ids: [String]) async {
        guard connection.isConnected else { return }
        await withTaskGroup(of: Void.self) { group in
            for id in ids { group.addTask { await self.openQuote(id) } }
        }
    }

    private func openQuote(_ id: String) async {
        guard let line = quoteLines[id], line.target == nil, !line.isOpening else { return }
        quoteLines[id]?.isOpening = true
        defer { quoteLines[id]?.isOpening = false }
        let known: Contract
        do {
            known = try await resolved(line.contract)
        } catch {
            if case BrokerError.unknownSymbol = error {
                hub.publish(.brokerNotice(code: 200, message: "IBKR does not know \(line.contract.displayLabel).", timestamp: clock.now))
            }
            return
        }
        guard quoteLines[id]?.isWanted == true else { return }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(known), contractId: known.id)
        quoteLines[id]?.target = target
        for role in IBQuoteConsumerRole.allCases where (quoteLines[id]?.readers[role] ?? 0) > 0 {
            await openRole(role, target: target, of: id)
        }
    }

    private func openRole(_ role: IBQuoteConsumerRole, target: IBSubscriptionTarget, of id: String) async {
        let ticks = target.isIndex ? "" : target.isOption ? Self.optionTicks : Self.stockTicks
        do {
            _ = try await client.subscribeMarketData(target: target, role: role, genericTickList: ticks)
        } catch {
            quoteLines[id]?.target = nil
            return
        }
        // Everybody left while the request was on its way.
        if (quoteLines[id]?.readers[role] ?? 0) == 0 { try? await client.unsubscribeMarketData(target: target, role: role) }
    }

    private func quoteIds(of target: IBSubscriptionTarget) -> [String] {
        // One instrument may have two names here: an ETF, and the same symbol before IB said that it is one.
        quoteLines.filter { $0.value.target?.key == target.key }.map(\.key)
    }

    func quoteChanged(_ target: IBSubscriptionTarget, _ snapshot: IBLiveQuoteSnapshot) {
        for id in quoteIds(of: target) {
            guard var line = quoteLines[id] else { continue }
            if let old = line.snapshot.last, let new = snapshot.last, new != old { line.direction = new > old ? 1 : -1 }
            line.snapshot = snapshot
            quoteLines[id] = line
            publishQuote(id)
        }
        if target.isStockOrETF || target.isIndex, snapshot.isDelayed != delayedSymbols.contains(target.symbol) {
            if snapshot.isDelayed { delayedSymbols.insert(target.symbol) } else { delayedSymbols.remove(target.symbol) }
            hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
        }
    }

    private func publishQuote(_ id: String) {
        guard let line = quoteLines[id] else { return }
        let quote = Self.quote(of: line)
        guard quote != line.published else { return }
        quoteLines[id]?.published = quote
        hub.publish(.quoteUpdated(contractId: id, quote: quote))
    }

    static func quote(of line: QuoteLine) -> Quote {
        let now = line.snapshot
        return Quote(
            symbol: line.contract.symbol, last: now.last, lastSize: IBOrderMapper.whole(now.lastSize), bid: now.bid, ask: now.ask,
            bidSize: IBOrderMapper.whole(now.bidSize), askSize: IBOrderMapper.whole(now.askSize), open: now.open, high: now.high,
            low: now.low, previousClose: now.close, regularClose: now.regularSessionClose, markPrice: now.markPrice, vwap: line.vwap,
            volume: IBOrderMapper.whole(now.volume), averageVolume: IBOrderMapper.whole(now.averageVolume), openInterest: line.openInterest,
            week52High: line.week52High, week52Low: line.week52Low, historicalVolatility: line.historicalVolatility,
            optionImpliedVolatility: line.impliedVolatility ?? line.greeks?.impliedVolatility, shortableShares: line.shortableShares,
            shortableLevel: line.shortableLevel, greeks: line.greeks, isHalted: now.isHalted, tickDirection: line.direction,
            feedKind: MarketDataFeedKind(ibMarketDataType: Int(now.marketDataType.rawValue)) ?? .live,
            lastTradeTimestamp: now.lastTradeTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    // MARK: - Events of a line

    func handleLine(_ owner: IBLineOwner, _ event: IBEvent) {
        switch owner {
        case .quote(let target): handleQuote(target, event)
        case .depth(let target): handleDepth(target, event)
        case .tape(let target): handleTape(target, event)
        case .bars(let key): handleBars(key, event)
        case .position(let conId): if case .pnlSingle(let pnl) = event { positionProfitChanged(conId: conId, pnl) }
        }
    }

    private func handleQuote(_ target: IBSubscriptionTarget, _ event: IBEvent) {
        if case .errorMessage(let message) = event {
            let error = IBErrorClassifier.classify(message)
            if error.shouldFallbackToDelayedMarketData { askForDelayed(target) } else { tellLineError(error) }
            return
        }
        if case .tickNews(let news) = event {
            headlineCame(news, symbol: target.symbol)
            return
        }
        for id in quoteIds(of: target) {
            guard var line = quoteLines[id], Self.apply(event, to: &line) else { continue }
            quoteLines[id] = line
            if case .tickOptionComputation = event, let greeks = line.greeks {
                hub.publish(.optionGreeksUpdated(contract: line.contract, greeks: greeks))
            }
            publishQuote(id)
        }
    }

    /// The ticks beside the prices. Returns whether something changed.
    static func apply(_ event: IBEvent, to line: inout QuoteLine) -> Bool {
        switch event {
        case .tickPrice(let tick):
            switch tick.tickKind {
            case .high52Week: line.week52High = tick.price
            case .low52Week: line.week52Low = tick.price
            default: return false
            }
        case .tickSize(let tick):
            let size = IBOrderMapper.whole(tick.size)
            switch tick.tickKind {
            case .shortableShares: line.shortableShares = size
            // IB sends the figures of calls and puts together: on an option only its own side counts.
            case .optionCallOpenInterest where line.contract.option?.right == .call: line.openInterest = size
            case .optionPutOpenInterest where line.contract.option?.right == .put: line.openInterest = size
            default: return false
            }
        case .tickGeneric(let tick):
            switch tick.tickKind {
            case .shortable: line.shortableLevel = tick.value
            case .optionImpliedVol: line.impliedVolatility = tick.value
            case .optionHistoricalVol, .rtHistoricalVol: line.historicalVolatility = tick.value
            default: return false
            }
        case .tickString(let tick):
            switch tick.tickKind {
            case .rtVolume, .rtTrdVolume:
                // "price;size;time;total volume;VWAP;single trade"
                let parts = tick.value.split(separator: ";", omittingEmptySubsequences: false)
                guard parts.count > 4, let vwap = Double(parts[4]), vwap > 0 else { return false }
                line.vwap = vwap
            case .ibDividends: line.dividend = dividend(tick.value)
            default: return false
            }
        case .tickOptionComputation(let tick):
            guard tick.tickKind == .modelOption || tick.tickKind == .delayedModelOption else { return false }
            line.greeks = greeks(tick)
        default: return false
        }
        return true
    }

    static func greeks(_ tick: IBTickOptionComputationEvent) -> OptionGreeks {
        OptionGreeks(
            impliedVolatility: tick.impliedVol, delta: tick.delta, gamma: tick.gamma, theta: tick.theta, vega: tick.vega,
            optionPrice: tick.optPrice, underlyingPrice: tick.undPrice
        )
    }

    /// `"0.83,0.92,20270219,0.23"`: the last twelve months, the next twelve, the next ex-date and its amount.
    static func dividend(_ text: String) -> DividendInfo? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 4, let past = Double(parts[0]), let next = Double(parts[1]), let day = TradeDate(yyyymmdd: String(parts[2])),
              let amount = Double(parts[3]) else { return nil }
        return DividendInfo(
            trailingTwelveMonths: past, nextTwelveMonths: next, nextExDate: day.fullLabel, nextExTradeDate: day, nextAmount: amount
        )
    }

    /// Without a subscription IB gives delayed data when it is asked for it (`354`, `10168`). The type counts for every request after
    /// it, and live data stays live.
    private func askForDelayed(_ target: IBSubscriptionTarget) {
        let ids = quoteIds(of: target)
        guard ids.contains(where: { quoteLines[$0]?.hasAskedForDelayed == false }) else { return }
        for id in ids { quoteLines[id]?.hasAskedForDelayed = true }
        let client = self.client
        let isFirst = !isAskingForDelayed
        isAskingForDelayed = true
        Task {
            if isFirst { try? await client.setMarketDataType(.delayed) }
            try? await client.renewMarketData(target: target)
        }
    }

    private func tellLineError(_ error: IBClassifiedError) {
        guard !error.isNonFailingNotice else { return }
        hub.publish(.brokerNotice(code: error.code, message: error.message, timestamp: clock.now))
    }

    // MARK: - Order book

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        if depthLines[contract.id] != nil {
            depthLines[contract.id]?.readers += 1
            publishBook(contract.id)
            return
        }
        var line = DepthLine(contract: contract, rows: max(1, rows))
        if contract.kind == .index {
            line.limitation = .indexHasNoOrderBook
            line.note = OrderBookLimitation.indexHasNoOrderBook.note
        }
        depthLines[contract.id] = line
        if contract.kind == .index { publishBook(contract.id) } else { await openDepth(contract.id) }
    }

    func openDepth(_ id: String) async {
        guard connection.isConnected, let line = depthLines[id], line.target == nil, line.contract.kind != .index,
              let known = try? await resolved(line.contract), depthLines[id] != nil else { return }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(known), contractId: known.id)
        depthLines[id]?.target = target
        do {
            guard try await client.subscribeMarketDepth(target: target, numRows: Int32(clamping: line.rows)) != nil else {
                depthLines[id]?.target = nil
                depthLines[id]?.note = "IBKR allows \(budget.depthLinesLimit) order books at a time."
                publishBook(id)
                return
            }
        } catch {
            depthLines[id]?.target = nil
            return
        }
        if depthLines[id] == nil { try? await client.unsubscribeMarketDepth(target: target) }
    }

    public func unsubscribeDepth(_ contract: Contract) async {
        guard let line = depthLines[contract.id] else { return }
        guard line.readers <= 1 else {
            depthLines[contract.id]?.readers -= 1
            return
        }
        depthLines[contract.id] = nil
        if let target = line.target { try? await client.unsubscribeMarketDepth(target: target) }
    }

    private func handleDepth(_ target: IBSubscriptionTarget, _ event: IBEvent) {
        guard let id = depthLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
        switch event {
        case .marketDepth(let row): Self.apply(row.row, to: &depthLines[id])
        case .errorMessage(let message):
            let error = IBErrorClassifier.classify(message)
            // 316 and 317: the book is stopped or starts anew, and what is in it counts no more.
            if error.code == 316 || error.code == 317 {
                depthLines[id]?.bids = []
                depthLines[id]?.asks = []
            } else if !error.isNonFailingNotice {
                depthLines[id]?.note = error.message
                tellLineError(error)
            }
        default: return
        }
        publishBook(id)
    }

    static func apply(_ row: IBMarketDepthRow, to line: inout DepthLine?) {
        guard var changed = line, let operation = row.operationKind, let side = row.sideKind else { return }
        let place = Int(row.position)
        var levels = side == .bid ? changed.bids : changed.asks
        switch operation {
        case .insert, .update:
            let level = DepthLevel(price: row.price, size: IBOrderMapper.whole(row.size) ?? 0, marketMaker: row.marketMaker ?? "")
            if operation == .update, levels.indices.contains(place) {
                levels[place] = level
            } else if place <= levels.count {
                levels.insert(level, at: max(0, place))
            } else {
                levels.append(level)
            }
            if levels.count > changed.rows { levels.removeLast(levels.count - changed.rows) }
        case .delete:
            if levels.indices.contains(place) { levels.remove(at: place) }
        }
        if side == .bid { changed.bids = levels } else { changed.asks = levels }
        line = changed
    }

    /// IB names the exchanges whose depth the account does not get (`2152`).
    func noteMissingDepth(_ target: IBSubscriptionTarget, exchanges: [String]) {
        guard let id = depthLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
        let isNYSE = book.listing(target.symbol)?.primaryExchange == "NYSE" && exchanges.contains { $0.uppercased().contains("NYSE") }
        depthLines[id]?.limitation = isNYSE ? .nyseTopOfBookOnly : nil
        depthLines[id]?.note = isNYSE ? OrderBookLimitation.nyseTopOfBookOnly.note
            : exchanges.isEmpty ? nil : "Without the depth of \(exchanges.joined(separator: ", "))."
        publishBook(id)
    }

    private func publishBook(_ id: String) {
        guard let line = depthLines[id] else { return }
        hub.publish(.depthUpdated(contractId: id, book: OrderBookSnapshot(
            symbol: line.contract.symbol, bids: line.bids, asks: line.asks,
            isFullDepthSubscribed: line.limitation == nil && line.target != nil, limitation: line.limitation, note: line.note
        )))
    }

    // MARK: - Tape

    /// How many prints from before IB sends first.
    private static let earlierPrints: Int32 = 50

    public func subscribeTimeAndSales(_ contract: Contract) async {
        guard contract.kind != .index else { return }
        if tapeLines[contract.id] != nil {
            tapeLines[contract.id]?.readers += 1
            return
        }
        tapeLines[contract.id] = TapeLine(contract: contract)
        // The quote at the moment of a print tells whether it was bought or sold.
        await subscribeQuotes([contract])
        await openTape(contract.id)
    }

    func openTape(_ id: String) async {
        guard connection.isConnected, let line = tapeLines[id], line.target == nil, let known = try? await resolved(line.contract),
              tapeLines[id] != nil else { return }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(known), contractId: known.id)
        tapeLines[id]?.target = target
        do {
            if try await client.subscribeTickByTick(target: target, numberOfTicks: Self.earlierPrints) == nil {
                tapeLines[id]?.target = nil
                hub.publish(.brokerNotice(
                    code: 10_190, message: "IBKR allows \(budget.tickByTickStreamsLimit) tapes at a time.", timestamp: clock.now
                ))
            }
        } catch {
            tapeLines[id]?.target = nil
        }
        if tapeLines[id] == nil { try? await client.unsubscribeTickByTick(target: target) }
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        guard let line = tapeLines[contract.id] else { return }
        guard line.readers <= 1 else {
            tapeLines[contract.id]?.readers -= 1
            return
        }
        tapeLines[contract.id] = nil
        if let target = line.target { try? await client.unsubscribeTickByTick(target: target) }
        await unsubscribeQuotes([contract])
    }

    private func handleTape(_ target: IBSubscriptionTarget, _ event: IBEvent) {
        guard let (id, line) = tapeLines.first(where: { $0.value.target?.key == target.key }) else { return }
        switch event {
        case .historicalTicksLast(let ticks):
            // Nobody knows the quote of that moment any more: these have no side.
            for tick in ticks.ticks { publishPrint(tick, id: id, contract: line.contract, side: .mid) }
        case .tickByTick(let tick):
            guard case .trade(_, let trade) = tick.payload else { return }
            let quote = quoteLines[id]?.snapshot
            let side: PrintSide = if let ask = quote?.ask, trade.price >= ask { .buy } else if let bid = quote?.bid, trade.price <= bid { .sell } else { .mid }
            publishPrint(trade, id: id, contract: line.contract, side: side)
        case .errorMessage(let message): tellLineError(IBErrorClassifier.classify(message))
        default: break
        }
    }

    private func publishPrint(_ tick: IBHistoricalTickLast, id: String, contract: Contract, side: PrintSide) {
        // The app counts whole shares; a print of less than one is left out.
        guard let size = IBOrderMapper.whole(tick.size), size > 0 else { return }
        let moment = Date(timeIntervalSince1970: TimeInterval(tick.time))
        hub.publish(.tradePrint(contractId: id, print: TradePrint(
            timestamp: moment, price: tick.price, size: size, venue: tick.exchange, side: side,
            session: contract.sessionSchedule().session(at: moment).rawValue, isPastLimit: tick.attrib.pastLimit,
            isUnreported: tick.attrib.unreported
        )))
    }

    // MARK: - After connecting

    /// Opens every line the app reads and that is not open: all of them after a new connection.
    func openLinesAgain(all: Bool) async {
        if all {
            for id in quoteLines.keys { quoteLines[id]?.target = nil }
            for id in depthLines.keys { depthLines[id]?.target = nil }
            for id in tapeLines.keys { tapeLines[id]?.target = nil }
            isAskingForDelayed = false
        }
        for id in quoteLines.keys { quoteLines[id]?.hasAskedForDelayed = false }
        await openQuotes(quoteLines.filter { $0.value.target == nil }.map(\.key))
        for id in Array(depthLines.keys) { await openDepth(id) }
        for id in Array(tapeLines.keys) { await openTape(id) }
        if all { await openBarsAgain() }
    }

    /// A quote asked for in the moment IB's servers went away was never answered, and `1102` keeps only what was running.
    func renewSilentQuotes() async {
        for line in quoteLines.values where line.published == nil {
            if let target = line.target { try? await client.renewMarketData(target: target) }
        }
    }

    /// A lost line leaves an order book that nothing keeps up to date.
    func clearBooks() {
        for id in depthLines.keys {
            depthLines[id]?.bids = []
            depthLines[id]?.asks = []
        }
    }
}
