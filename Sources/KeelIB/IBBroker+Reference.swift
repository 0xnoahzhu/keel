import Foundation
import KeelDomain
import KeelWire
import Synchronization

/// Contracts, option chains, news, scanners and search.
extension IBBroker {
    // MARK: - Contracts

    /// The contract as IB describes it. Asked for once, however many callers want it at the same moment.
    func resolved(_ contract: Contract) async throws -> Contract {
        if contract.kind == .option {
            if let conId = book.conId(of: contract), let known = book.contract(conId: conId) { return known }
        } else if let known = book.listing(contract.symbol), (known.kind == .index) == (contract.kind == .index) {
            return known
        }
        var wire = IBContractMapper.wire(contract)
        wire.conId = nil
        // The exchange of a listing the app has typed in is a guess. IB finds a US stock by its symbol.
        wire.primaryExch = nil
        if contract.kind != .index { wire.exchange = "SMART" }
        if let conId = contract.conId, conId > 0 {
            let numbered = IBWireContract(
                conId: Int32(clamping: conId), symbol: contract.symbol, secType: contract.kind.ibSecType,
                exchange: contract.kind == .index ? contract.exchange : "SMART", currency: contract.currency
            )
            // The number can be of another market or of a time before: what counts is what the person sees. Who asks without a number, or
            // with another one, does not wait for this answer.
            do {
                return try await look(up: numbered, asFor: wire, name: "\(contract.id)#\(conId)", primaryExchange: contract.primaryExchange)
            } catch BrokerError.unknownSymbol {
                log.write(.data, "number-of-another-contract", LogFields(contract: contract))
            }
        }
        return try await look(up: wire, asFor: wire, name: contract.id, primaryExchange: contract.primaryExchange)
    }

    /// Whether IB's answer is the instrument that was asked for: the kind and the symbol, and for an option also expiry, strike and right.
    /// What the question left open is not compared.
    package static func isAnswer(_ answer: IBWireContract, to wanted: IBWireContract) -> Bool {
        func plain(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        func symbol(_ text: String) -> String { (try? Contract.normalizeUSSymbol(text)) ?? plain(text) }
        guard plain(wanted.secType).isEmpty || plain(answer.secType) == plain(wanted.secType),
              plain(wanted.symbol).isEmpty || symbol(answer.symbol) == symbol(wanted.symbol) else { return false }
        if let expiry = wanted.lastTradeDateOrContractMonth, !expiry.isEmpty {
            guard plain(answer.lastTradeDateOrContractMonth).prefix(8) == plain(expiry).prefix(8) else { return false }
        }
        if let strike = wanted.strike, strike > 0 {
            guard let found = answer.strike, abs(found - strike) < 0.000_1 else { return false }
        }
        guard !plain(wanted.right).isEmpty else { return true }
        return plain(answer.right).prefix(1) == plain(wanted.right).prefix(1)
    }

    /// A stock, an ETF or one of Keel's four indices by its symbol.
    func resolved(listing symbol: String) async throws -> Contract {
        let symbol = try Contract.normalizeUSSymbol(symbol)
        if let known = book.listing(symbol) { return known }
        if let index = Contract.builtInIndices.first(where: { $0.symbol == symbol }) { return try await resolved(index) }
        return try await resolved(try Contract.stock(symbol))
    }

    /// `asFor`: what the answer has to be. An answer about something else is none.
    private func look(up wire: IBWireContract, asFor wanted: IBWireContract, name: String, primaryExchange: String?) async throws -> Contract {
        if let running = contractLookups[name] { return try await running.value }
        let client = self.client
        let lookup = Task { () throws -> Contract in
            do {
                let answers = try await client.fetchContractDetails(wire).filter { Self.isAnswer($0.contract, to: wanted) }
                let best = answers.first { primaryExchange != nil && $0.contract.primaryExch == primaryExchange } ?? Self.best(of: answers, for: wanted)
                guard let best else { throw BrokerError.unknownSymbol(wire.symbol) }
                let contract = try IBContractMapper.contract(from: best.contract, details: best.contractDetails)
                self.book.learn(contract, details: best.contractDetails)
                return contract
            } catch let error as DomainScopeError {
                throw BrokerError.scopeViolation(error)
            } catch IBClientError.classifiedGatewayError(let error) where error.category == .unknownContract {
                throw BrokerError.unknownSymbol(wire.symbol)
            } catch {
                throw Self.brokerError(error)
            }
        }
        contractLookups[name] = lookup
        defer { contractLookups[name] = nil }
        return try await lookup.value
    }

    /// Orders, positions and fills name an ETF like a stock and an option without its settlement. IB is asked once for every
    /// contract that is new; then all three carry the same description of it.
    @discardableResult
    func learnGuessedContracts() async -> Bool {
        var unknown: [Int32: IBWireContract] = [:]
        var symbols: Set<String> = []
        func add(_ wire: IBWireContract) {
            guard IBContractMapper.isInScope(wire) else { return }
            if wire.secType.uppercased() == "BAG" {
                for leg in wire.comboLegs where book.contract(conId: Int(leg.conId)) == nil {
                    unknown[leg.conId] = IBWireContract(conId: leg.conId, symbol: "", secType: "", exchange: "SMART", currency: "")
                }
                if let symbol = try? Contract.normalizeUSSymbol(wire.symbol), book.listing(symbol) == nil { symbols.insert(symbol) }
            } else if let conId = wire.conId, conId > 0, book.contract(conId: Int(conId)) == nil {
                unknown[conId] = IBWireContract(
                    conId: conId, symbol: wire.symbol, secType: wire.secType, exchange: "SMART", currency: wire.currency
                )
            }
        }
        for conId in positionBook.openConIds { if let row = positionBook.rows[conId] { add(row.contract) } }
        for wire in registry.contracts { add(wire) }
        for fill in fills.values {
            let contract = fill.execution.contract
            if let conId = contract.conId, book.contract(conId: conId) == nil { add(IBContractMapper.wire(contract)) }
        }
        let wanted = unknown.filter { !unknownConIds.contains($0.key) }
        guard !wanted.isEmpty || !symbols.isEmpty else { return false }
        let missing = await withTaskGroup(of: Int32?.self) { group in
            for (conId, wire) in wanted {
                group.addTask {
                    do { _ = try await self.look(up: wire, asFor: wire, name: "conId-\(conId)", primaryExchange: nil) } catch {
                        return if case BrokerError.unknownSymbol = error { conId } else { nil }
                    }
                    return nil
                }
            }
            for symbol in symbols {
                group.addTask {
                    _ = try? await self.resolved(listing: symbol)
                    return nil
                }
            }
            // Only what IBKR does not know is not asked for again. An answer that did not come may come the next time.
            var missing: Set<Int32> = []
            for await conId in group { if let conId { missing.insert(conId) } }
            return missing
        }
        unknownConIds.formUnion(missing)
        registry.remap(book: book)
        for (key, fill) in fills {
            let old = fill.execution
            guard let conId = old.contract.conId, let contract = book.contract(conId: conId), contract != old.contract,
                  let execution = try? OrderExecution(
                    id: old.id, execId: old.execId, orderId: old.orderId, clientId: old.clientId, accountId: old.accountId,
                    contract: contract, side: old.side, quantity: old.quantity, price: old.price, venue: old.venue,
                    timestamp: old.timestamp, session: old.session, tradeDayOffset: old.tradeDayOffset, commission: old.commission,
                    realizedPnL: old.realizedPnL, isLiquidation: old.isLiquidation, pendingPriceRevision: old.pendingPriceRevision
                  ) else { continue }
            fills[key]?.execution = execution.withPermId(old.permId)
        }
        return true
    }

    /// The hours of a contract from its details. They reach a week ahead, so a new trade date asks for them again.
    func schedule(for contract: Contract) async -> SessionSchedule {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        if let known = schedules[contract.id], known.day == today { return known.schedule }
        var details = book.details(of: contract)
        if details == nil || schedules[contract.id] != nil {
            let wire = IBContractMapper.wire(contract)
            if let fresh = try? await client.fetchContractDetails(wire).first { details = fresh.contractDetails }
        }
        guard let details else { return contract.sessionSchedule() }
        let underlying = contract.kind == .option ? try? await resolved(listing: contract.symbol) : nil
        let (schedule, _) = await client.resolveContractSchedule(
            for: contract, details: details, wireContract: IBContractMapper.wire(contract),
            underlyingForOptionSchedule: underlying.map { IBContractMapper.wire($0) }
        )
        schedules[contract.id] = (today, schedule)
        return schedule
    }

    public func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        try requireConnected()
        let known = try await resolved(contract)
        let details = book.details(of: known)
        let rule = try await priceRule(of: known)
        let schedule = await self.schedule(for: known)
        let fee = known.kind == .stock || known.kind == .etf ? await borrowFee(known) : (percent: nil, isOpen: false)
        let line = quoteLines[contract.id] ?? quoteLines[known.id]
        var metadata = ContractMetadata(
            contract: known,
            // The mapper has turned the hours of `known` into New York time.
            timeZoneId: "America/New_York",
            schedule: schedule,
            priceIncrementRule: rule,
            validExchanges: IBContractMapper.list(details?.validExchanges),
            ineligibilityReasons: (details?.ineligibilityReasonList ?? []).map(\.description),
            averageVolume: IBOrderMapper.whole(line?.snapshot.averageVolume),
            week52High: line?.week52High, week52Low: line?.week52Low, optionImpliedVolatility: line?.impliedVolatility,
            historicalVolatility: line?.historicalVolatility, shortableShares: line?.shortableShares, shortableLevel: line?.shortableLevel,
            borrowFeeRate: fee.percent,
            feedKind: line?.published?.feedKind ?? .live,
            isCoreUniverseSymbol: false
        )
        if let report = line?.dividend { metadata = metadata.with(report) }
        if fee.isOpen { metadata.isBorrowFeeOpen = true }
        return metadata
    }

    /// The price steps of a contract. Without a rule its smallest step counts at every price.
    private func priceRule(of contract: Contract) async throws -> PriceIncrementRule {
        if let id = contract.marketRuleIds.first {
            if let known = priceRules[id] { return known }
            if let number = Int32(exactly: id) {
                let answer = try? await ask(.reqMarketRule(IBMarketRuleRequest(marketRuleId: number))) { event in
                    if case .marketRule(let rule) = event, rule.marketRuleId == number { .takeLast } else { .pass }
                }
                if case .marketRule(let wire)? = answer?.first {
                    let bands = wire.priceIncrements.compactMap { try? PriceIncrementBand(lowEdge: $0.lowEdge, increment: $0.increment) }
                    if let rule = try? PriceIncrementRule(ruleId: id, bands: bands) {
                        priceRules[id] = rule
                        return rule
                    }
                }
            }
        }
        do {
            return try PriceIncrementRule(
                ruleId: contract.marketRuleIds.first ?? 0, bands: [try PriceIncrementBand(lowEdge: 0, increment: contract.minTick)]
            )
        } catch {
            throw Self.brokerError(error)
        }
    }

    /// What it costs to borrow a stock, in percent a year; the wire has a fraction. A history request, so once a day for each stock, and
    /// only while there is room for the history the app itself asks for.
    /// `isOpen`: it was not asked for, or IBKR did not answer. That is no answer for the day (`A92`).
    private func borrowFee(_ contract: Contract) async -> (percent: Double?, isOpen: Bool) {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        if let known = borrowFees[contract.symbol], known.day == today { return (known.percent, false) }
        guard budget.historyRequestsLast10Min * 2 < budget.historyRequestsPer10MinLimit else { return (nil, true) }
        if let asked = borrowFeesOnTheWay[contract.symbol] { return await asked.value }
        let answer = Task { await askBorrowFee(contract, on: today) }
        borrowFeesOnTheWay[contract.symbol] = answer
        defer { borrowFeesOnTheWay[contract.symbol] = nil }
        return await answer.value
    }

    private func askBorrowFee(_ contract: Contract, on today: TradeDate) async -> (percent: Double?, isOpen: Bool) {
        let bars: [VolatilityPoint]
        do { bars = try await dailyValues(contract, show: "FEE_RATE", days: 2) } catch {
            // "No data" is an empty list. Of what fails only a missing permission is an answer: the pace and a history that is away pass.
            guard case BrokerError.gatewayError(let code, let message) = error, code == 162, message.localizedCaseInsensitiveContains("permission")
            else { return (nil, true) }
            bars = []
        }
        let percent = bars.last.map { ($0.value * 1_000_000).rounded() / 10_000 }
        borrowFees[contract.symbol] = (today, percent)
        return (percent, false)
    }

    // MARK: - Option chains

    private func optionClasses(of listing: Contract) async throws -> [IBSecDefOptParameterEvent] {
        guard let conId = listing.conId.flatMap(Int32.init(exactly:)) else { throw BrokerError.unknownSymbol(listing.symbol) }
        let reqId = await client.allocateRequestId()
        let request = IBSecDefOptParamsRequest(
            reqId: reqId, underlyingSymbol: listing.symbol, futFopExchange: "", underlyingSecType: listing.kind.ibSecType,
            underlyingConId: conId
        )
        let answer = try await ask(.reqSecDefOptParams(request), reqId: reqId) { event in
            switch event {
            case .secDefOptParameter(let part) where part.reqId == reqId: .take
            case .secDefOptParameterEnd(let end) where end.reqId == reqId: .end
            default: .pass
            }
        }
        let classes = answer.compactMap { event -> IBSecDefOptParameterEvent? in
            if case .secDefOptParameter(let part) = event { part } else { nil }
        }
        let onSmart = classes.filter { $0.exchange == "SMART" }
        return onSmart.isEmpty ? classes : onSmart
    }

    /// The expirations of the standard contracts, and of an adjusted class only where there is no standard one.
    public func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        try requireConnected()
        let listing = try await resolved(listing: underlying)
        guard listing.kind != .index else { return [] }
        let classes = try await optionClasses(of: listing)
        let schedule = await self.schedule(for: listing)
        // The expirations are there at once: what is not known yet of price and volatility the app fills in when it has come (`A82`).
        let market = knownLevel(of: listing)
        let now = clock.now
        let today = schedule.tradeDate(at: now)
        var byDay: [TradeDate: OptionExpirationSpec] = [:]
        for part in classes.sorted(by: { Self.isStandard($0, of: listing) && !Self.isStandard($1, of: listing) }) {
            for day in part.expirations.compactMap(TradeDate.init(yyyymmdd:)) where day >= today && byDay[day] == nil {
                byDay[day] = OptionExpirationSpec(
                    summary: summary(of: day, now: now, market: market, schedule: schedule),
                    strikes: part.strikes.sorted(), multiplier: Int(part.multiplier) ?? 100, tradingClass: part.tradingClass,
                    volatility: market.volatility
                )
            }
        }
        return byDay.values.sorted { $0.tradeDate < $1.tradeDate }
    }

    private static func isStandard(_ part: IBSecDefOptParameterEvent, of listing: Contract) -> Bool {
        part.multiplier == "100" && part.tradingClass == listing.symbol.filter { $0 != " " }
    }

    private func summary(
        of day: TradeDate, now: Date, market: (spot: Double, volatility: Double), schedule: SessionSchedule
    ) -> OptionExpirySummary {
        OptionExpirySummary.make(
            tradeDate: day, now: now, spot: market.spot, impliedVolatility: market.volatility, schedule: schedule
        )
    }

    /// The price of a listing and the implied volatility of its options, from its open line. 0 for what it does not say.
    private func knownLevel(of listing: Contract) -> (spot: Double, volatility: Double) {
        let line = quoteLines.values.first { $0.target?.contractId == listing.id }
        return (line?.snapshot.last ?? line?.snapshot.markPrice ?? 0, line?.impliedVolatility ?? 0)
    }

    /// The same with the price asked for once where no line has it: without it nobody knows which strikes are near.
    private func marketLevel(of listing: Contract) async -> (spot: Double, volatility: Double) {
        var level = knownLevel(of: listing)
        if level.spot == 0 {
            let quote = await snapshot(of: listing, isPriceEnough: true)
            level.spot = quote.last ?? quote.midpoint ?? quote.close ?? 0
        }
        return level
    }

    /// Around this price the earnings scan looks for the listing; 0 when nobody knows one.
    func priceForScan(of listing: Contract) async -> Double { await marketLevel(of: listing).spot }

    private func dailyValues(_ contract: Contract, show: String, days: Int) async throws -> [VolatilityPoint] {
        try await dailyPoints(IBContractMapper.wire(contract), show: show, days: days)
    }

    /// The strikes on each side of the price that tell the usual step.
    private static let nearStrikesEachSide = 15

    /// One expiration with every strike it is listed at, from the contract details: the strikes of the option parameters are those of
    /// all expirations together (`GATEWAY-FACTS.md`). It is there as soon as the contracts are known (`A97`): figures it has only
    /// where a line is open. The app gives the strikes in sight their lines and asks for the others with `quoteOnce`.
    public func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        try requireConnected()
        let listing = try await resolved(listing: underlying)
        guard listing.kind != .index else { throw BrokerError.scopeViolation(.indexNotTradable(symbol: listing.symbol)) }
        guard let day = TradeDate(yyyymmdd: String(expiryId.prefix(8))) else { throw BrokerError.unknownSymbol(expiryId) }
        async let level = marketLevel(of: listing)
        let contracts = try await contracts(of: listing, expiring: day)
        guard !contracts.isEmpty else { throw BrokerError.unknownSymbol("\(listing.symbol) \(day.fullLabel)") }
        let market = await level

        var pairs: [Double: (call: Contract?, put: Contract?)] = [:]
        let own = ownContractIds()
        // Without a standard contract the adjusted ones are the chain.
        let hasStandard = contracts.contains { !Self.isAdjusted($0) }
        for contract in contracts where !hasStandard || !Self.isAdjusted(contract) {
            guard let option = contract.option else { continue }
            if option.right == .call { pairs[option.strike, default: (nil, nil)].call = contract }
            else { pairs[option.strike, default: (nil, nil)].put = contract }
        }
        // Beside them only what is held or ordered gets a row, and it is one of its own (`A93`).
        let adjusted = contracts.filter { contract in
            guard let option = contract.option, Self.isAdjusted(contract), own.contains(contract.id) else { return false }
            let pair = pairs[option.strike]
            return (option.right == .call ? pair?.call : pair?.put)?.id != contract.id
        }
        let strikes = pairs.keys.sorted()
        let center = strikes.indices.min { abs(strikes[$0] - market.spot) < abs(strikes[$1] - market.spot) } ?? 0
        let near = strikes[max(0, center - Self.nearStrikesEachSide)...min(strikes.count - 1, center + Self.nearStrikesEachSide)]
        let quotes = contracts.reduce(into: [String: OptionSnapshot]()) { $0[$1.id] = quoteOfOpenLine($1.id) }

        let schedule = await self.schedule(for: listing)
        let now = clock.now
        let atmQuote = pairs[strikes[center]]?.call.flatMap { quotes[$0.id] }
        // The volatility of this expiry and no other: where its options give none the chain says so with 0, and the app takes the
        // figure for 30 days, as it stands then (`A93`).
        let volatility = atmQuote?.greeks?.impliedVolatility
            ?? pairs[strikes[center]]?.put.flatMap { quotes[$0.id]?.greeks?.impliedVolatility } ?? 0
        let summary = summary(
            of: day, now: now, market: (market.spot, volatility), schedule: schedule
        )
        let positions = currentPositions()
        let working = Set(registry.open.map(\.contract.id))
        func side(_ contract: Contract?) -> OptionChainQuote {
            let quote = contract.flatMap { quotes[$0.id] }
            return OptionChainQuote(
                bid: quote?.bid, ask: quote?.ask, last: quote?.last, mark: quote?.greeks?.optionPrice,
                impliedVolatility: quote?.greeks?.impliedVolatility, delta: quote?.greeks?.delta, gamma: quote?.greeks?.gamma,
                theta: quote?.greeks?.theta, vega: quote?.greeks?.vega, volume: quote?.volume,
                heldQuantity: contract.flatMap { held in positions.first { $0.contract.id == held.id }?.quantity.wholeShares } ?? 0,
                hasWorkingOrder: contract.map { working.contains($0.id) } ?? false,
                isAdjustedNonStandard: contract.map { Self.isAdjusted($0) } ?? false
            )
        }
        func row(_ strike: Double, _ call: Contract?, _ put: Contract?, at place: Double) -> OptionChainRow {
            OptionChainRow(
                strike: strike, call: side(call), put: side(put), spot: market.spot, expectedMove: summary.expectedMove,
                isAdjustedNonStandard: (call ?? put).map(Self.isAdjusted) ?? false, callContract: call, putContract: put, place: place
            )
        }
        var rows = strikes.map { row($0, pairs[$0]?.call, pairs[$0]?.put, at: $0) }
        var lastPlace: [Double: Double] = [:]
        for (_, contracts) in Dictionary(grouping: adjusted, by: { "\($0.option?.strike ?? 0) \($0.option?.tradingClass ?? "")" })
            .sorted(by: { $0.key < $1.key }) {
            guard let strike = contracts.first?.option?.strike else { continue }
            let place = (lastPlace[strike] ?? strike).nextUp
            lastPlace[strike] = place
            rows.append(row(
                strike, contracts.first { $0.option?.right == .call }, contracts.first { $0.option?.right == .put }, at: place
            ))
        }
        rows.sort { $0.place < $1.place }
        // Far from the price an expiration has wider steps: those around it are the ones people speak of.
        let step = zip(near.dropFirst(), near).map { $0 - $1 }.min() ?? 1
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: listing.symbol, expiryId: day.yyyymmdd, expiryDate: day, expiryLabel: summary.label, dte: summary.dte,
                spot: market.spot, impliedVolatility: volatility,
                // The rank needs 252 days of history. The page asks for them itself and shows the rank when they have come (`A82`).
                ivRank: 0,
                expectedMove: summary.expectedMove, strikeStep: step, rows: rows
            ),
            historicalVolatility: quoteLines.values.first { $0.target?.contractId == listing.id }?.historicalVolatility,
            feedKind: atmQuote?.feedKind ?? .live, asOfTimestamp: now
        )
    }

    public func quoteOnce(of contract: Contract) async -> Quote? {
        guard connection.isConnected, let known = try? await resolved(contract) else { return nil }
        let quote = await snapshot(of: known)
        guard quote.hasAnything else { return nil }
        return Quote(
            symbol: known.symbol, last: quote.last, bid: quote.bid, ask: quote.ask, previousClose: quote.close,
            markPrice: quote.greeks?.optionPrice, volume: quote.volume, optionImpliedVolatility: quote.greeks?.impliedVolatility,
            greeks: quote.greeks, feedKind: quote.feedKind
        )
    }

    /// What the account holds or has an order for.
    private func ownContractIds() -> Set<String> {
        Set(currentPositions().filter { $0.quantity != 0 }.map(\.contract.id) + registry.open.flatMap { order in
            [order.contract.id] + order.comboLegs.compactMap { $0.contract?.id }
        })
    }

    /// The quote of an option that somebody follows at this moment, once it is complete.
    private func quoteOfOpenLine(_ id: String) -> OptionSnapshot? {
        guard let line = quoteLines[id], line.isCurrent, line.hasLine, let greeks = line.greeks,
              let bid = line.snapshot.bid, let ask = line.snapshot.ask else { return nil }
        return OptionSnapshot(
            bid: bid, ask: ask, last: line.snapshot.last, close: line.snapshot.close, volume: IBOrderMapper.whole(line.snapshot.volume),
            greeks: greeks, feedKind: MarketDataFeedKind(ibMarketDataType: Int(line.snapshot.marketDataType.rawValue)) ?? .live
        )
    }

    static func isAdjusted(_ contract: Contract) -> Bool {
        contract.isAdjustedOption
    }

    /// Every option of one expiration, the adjusted ones too.
    private func contracts(of listing: Contract, expiring day: TradeDate) async throws -> [Contract] {
        let key = "\(listing.symbol)-\(day.yyyymmdd)"
        if let known = chains[key] { return known }
        let wire = IBWireContract(
            symbol: listing.symbol, secType: "OPT", lastTradeDateOrContractMonth: day.yyyymmdd, exchange: "SMART", currency: "USD"
        )
        let answers: [IBContractDataEvent]
        do {
            answers = try await client.fetchContractDetails(wire)
        } catch IBClientError.classifiedGatewayError(let error) where error.category == .unknownContract {
            return []
        } catch {
            throw Self.brokerError(error)
        }
        var contracts: [Contract] = []
        for answer in answers {
            guard let contract = try? IBContractMapper.contract(from: answer.contract, details: answer.contractDetails) else { continue }
            book.learn(contract, details: answer.contractDetails)
            contracts.append(contract)
        }
        chains[key] = contracts
        return contracts
    }

    /// A one-time quote.
    struct OptionSnapshot: Sendable {
        var bid: Double?
        var ask: Double?
        var last: Double?
        var close: Double?
        var volume: Int?
        var greeks: OptionGreeks?
        var feedKind = MarketDataFeedKind.live

        var hasAnything: Bool { bid != nil || ask != nil || last != nil || close != nil || volume != nil || greeks != nil }

        var midpoint: Double? {
            guard let bid, let ask else { return nil }
            return (bid + ask) / 2
        }

        mutating func apply(_ event: IBEvent) {
            switch event {
            case .tickPrice(let tick):
                switch tick.tickKind {
                case .bid, .delayedBid: bid = tick.hasNoData ? nil : tick.price
                case .ask, .delayedAsk: ask = tick.hasNoData ? nil : tick.price
                case .last, .delayedLast: last = tick.tradedPrice ?? last
                case .close, .delayedClose: close = tick.tradedPrice ?? close
                default: break
                }
            case .tickSize(let tick) where tick.tickKind == .volume || tick.tickKind == .delayedVolume:
                volume = IBOrderMapper.whole(tick.size)
            case .tickOptionComputation(let tick) where tick.tickKind == .modelOption || tick.tickKind == .delayedModelOption:
                greeks = IBBroker.greeks(tick)
            case .marketDataType(let type): feedKind = MarketDataFeedKind(ibMarketDataType: Int(type.marketDataType)) ?? .live
            default: break
            }
        }
    }

    private final class SnapshotBox: Sendable {
        let quote = Mutex(OptionSnapshot())
    }

    /// Asks for a quote once. The Gateway takes up to eleven seconds to say that nothing more comes; what has come by then counts, and
    /// an option with bid, ask and model is complete at once. `isPriceEnough`: so is whatever has a last price.
    func snapshot(of contract: Contract, isPriceEnough: Bool = false) async -> OptionSnapshot {
        let reqId = await client.allocateRequestId()
        await takeSnapshotPlace(reqId)
        defer { snapshotAnswered() }
        // Nobody waits any more: it is not asked, and holds no line.
        guard !Task.isCancelled else {
            giveBackSnapshot(reqId)
            return OptionSnapshot()
        }
        let box = SnapshotBox()
        let isOption = contract.kind == .option
        let request = IBMarketDataRequest(
            reqId: reqId, contract: IBContractMapper.wire(contract), genericTickList: "", snapshot: true, regulatorySnapshot: false
        )
        // Its line is free when the Gateway says so, or eleven seconds after the question, and not when Keel has read enough.
        let clock = self.clock
        Task { [weak self] in
            try? await clock.sleep(seconds: Self.snapshotSeconds)
            await self?.giveBackSnapshot(reqId)
        }
        do { _ = try await client.answer(to: .reqMktData(request), reqId: reqId, timeoutSeconds: 12) { event in
            let id: Int32? = switch event {
            case .tickPrice(let tick): tick.reqId
            case .tickSize(let tick): tick.reqId
            case .tickOptionComputation(let tick): tick.reqId
            case .marketDataType(let type): type.reqId
            case .tickSnapshotEnd(let end): end.reqId
            default: nil
            }
            guard id == reqId else { return .pass }
            if case .tickSnapshotEnd = event { return .end }
            return box.quote.withLock { quote in
                quote.apply(event)
                if isPriceEnough, quote.last != nil { return .end }
                return isOption && quote.bid != nil && quote.ask != nil && quote.greeks != nil && quote.volume != nil ? .end : .pass
            }
        } } catch IBClientError.answerTimedOut {} catch is CancellationError {} catch {
            // Refused, or there is no connection.
            giveBackSnapshot(reqId)
        }
        return box.quote.withLock { $0 }
    }

    /// How long the Gateway keeps a one-time quote open at most.
    private static let snapshotSeconds: TimeInterval = 11
    /// The lines of a login, those of other programs included.
    private static let linesOfLogin = 100

    /// One gate for every one-time quote, whoever asks: never more than `quotesAtOnce` wait for their answer, and together with the
    /// standing lines they never pass the lines of the login, in case the Gateway counts them as lines.
    private func takeSnapshotPlace(_ reqId: Int32) async {
        while snapshotsRunning >= max(1, configuration.quotesAtOnce)
            || (!snapshotsHeld.isEmpty && snapshotsHeld.count >= Self.linesOfLogin - budget.marketDataLinesUsed) {
            await withCheckedContinuation { snapshotWaiters.append($0) }
        }
        snapshotsRunning += 1
        snapshotsHeld.insert(reqId)
    }

    private func snapshotAnswered() {
        snapshotsRunning -= 1
        serveSnapshotWaiters()
    }

    func giveBackSnapshot(_ reqId: Int32) {
        guard snapshotsHeld.remove(reqId) != nil else { return }
        serveSnapshotWaiters()
    }

    /// The lines of the one-time quotes have gone with the connection.
    func giveBackAllSnapshots() {
        snapshotsHeld = []
        serveSnapshotWaiters()
    }

    private func serveSnapshotWaiters() {
        let waiters = snapshotWaiters
        snapshotWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// IB's own model: the volatility behind a price, or the price behind a volatility.
    public func calculateOptionModel(
        contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double
    ) async throws -> OptionModelQuote {
        try requireConnected()
        guard contract.kind == .option else { throw BrokerError.invalidOrderRequest("Only an option has a model price.") }
        guard spot > 0, impliedVol ?? optionPrice ?? 0 > 0 else {
            throw BrokerError.invalidOrderRequest("The model needs a price or a volatility.")
        }
        let known = try await resolved(contract)
        let reqId = await client.allocateRequestId()
        let wire = IBContractMapper.wire(known)
        let request: IBRequest = if let impliedVol, impliedVol > 0 {
            .calculateOptionPrice(IBCalculateOptionPriceRequest(reqId: reqId, contract: wire, volatility: impliedVol, underPrice: spot))
        } else {
            .calculateImpliedVolatility(IBCalculateImpliedVolatilityRequest(
                reqId: reqId, contract: wire, optionPrice: optionPrice ?? 0, underPrice: spot
            ))
        }
        let answer = try await ask(request, reqId: reqId) { event in
            if case .tickOptionComputation(let tick) = event, tick.reqId == reqId { .takeLast } else { .pass }
        }
        guard case .tickOptionComputation(let tick)? = answer.first else {
            throw BrokerError.gatewayError(code: 0, message: "IB gave no model price.")
        }
        return OptionModelQuote(
            contract: known, spot: spot, optionPrice: tick.optPrice ?? optionPrice, impliedVolatility: tick.impliedVol ?? impliedVol,
            greeks: Self.greeks(tick), source: .ibModel
        )
    }

    // MARK: - News

    public func newsProviders() async -> [NewsProvider] { await newsProvidersAnswer() ?? [] }

    public func newsProvidersAnswer() async -> [NewsProvider]? {
        if let providers { return providers }
        let answer = try? await ask(.reqNewsProviders) { event in if case .newsProviders = event { .takeLast } else { .pass } }
        guard case .newsProviders(let wire)? = answer?.first else { return nil }
        let list = wire.providers.map { NewsProvider(code: $0.providerCode, name: $0.providerName) }
        providers = list
        return list
    }

    /// IB keeps headlines with an instrument. For the market as a whole Keel takes those of its two broadest funds.
    public func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        try requireConnected()
        guard limit > 0 else { return [] }
        let codes = await newsProviders().map(\.code)
        guard !codes.isEmpty else { return [] }
        let asked = symbol.flatMap(IBContractMapper.text)
        var found: [String: NewsHeadline] = [:]
        for name in asked.map({ [$0] }) ?? ["SPY", "QQQ"] {
            let listing = try await resolved(listing: name)
            guard let conId = listing.conId.flatMap(Int32.init(exactly:)) else { continue }
            let reqId = await client.allocateRequestId()
            let request = IBHistoricalNewsRequest(
                reqId: reqId, conId: conId, providerCodes: codes.joined(separator: "+"), startDateTime: "", endDateTime: "",
                totalResults: Int32(clamping: min(limit, 300))
            )
            let answer = try await ask(.reqHistoricalNews(request), reqId: reqId) { event in
                switch event {
                case .historicalNews(let news) where news.reqId == reqId: .take
                case .historicalNewsEnd(let end) where end.reqId == reqId: .end
                default: .pass
                }
            }
            for case .historicalNews(let news) in answer {
                guard let moment = Self.newsMoment(news.time) else { continue }
                let headline = headline(
                    article: news.articleId, provider: news.providerCode, text: news.cleanedHeadline, at: moment,
                    symbol: asked == nil ? nil : listing.symbol
                )
                found[headline.id] = headline
            }
        }
        return Array(found.values.sorted { ($0.timestamp, $0.id) > ($1.timestamp, $1.id) }.prefix(limit))
    }

    /// `"2026-12-22 08:20:41.0"`, in UTC.
    static func newsMoment(_ raw: String) -> Date? {
        let digits = raw.prefix(10).filter(\.isNumber)
        let clock = raw.dropFirst(10).trimmingCharacters(in: .whitespaces).prefix(8)
        return IBTimeText.moment("\(digits)-\(clock)") ?? IBTimeText.moment(raw)
    }

    private func headline(article: String, provider: String, text: String, at moment: Date, symbol: String?) -> NewsHeadline {
        let wall = EasternWallTime(date: moment)
        let today = EasternWallTime(date: clock.now).calendarDate
        let headline = NewsHeadline(
            id: article, articleId: article, providerCode: provider,
            providerName: providers?.first { $0.code == provider }?.name ?? provider, timestamp: moment, tradeDate: wall.calendarDate,
            dayOffset: wall.calendarDate.calendarDays(from: today), minuteET: wall.minuteOfDay,
            timeLabel: KeelFormat.timeOfDay(minute: wall.minuteOfDay), headline: text, relatedSymbols: symbol.map { [$0] } ?? [],
            directlyMentionsQuerySymbol: symbol != nil
        )
        headlinesById[article] = headline
        return headline
    }

    func headlineCame(_ news: IBTickNewsEvent, symbol: String) {
        guard headlinesById[news.articleId] == nil else { return }
        let moment = Date(timeIntervalSince1970: TimeInterval(news.timestamp) / 1_000)
        hub.publish(.headlineReceived(headline(
            article: news.articleId, provider: news.providerCode, text: news.cleanedHeadline, at: moment, symbol: symbol
        )))
    }

    public func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        try requireConnected()
        let reqId = await client.allocateRequestId()
        let answer: [IBEvent]
        do {
            answer = try await ask(
                .reqNewsArticle(IBNewsArticleRequest(reqId: reqId, providerCode: providerCode, articleId: articleId)), reqId: reqId
            ) { event in if case .newsArticle(let article) = event, article.reqId == reqId { .takeLast } else { .pass } }
        } catch BrokerError.gatewayError(let code, _) where code == 10_172 || code == 321 {
            throw BrokerError.articleNotFound(providerCode: providerCode, articleId: articleId)
        }
        guard case .newsArticle(let article)? = answer.first else {
            throw BrokerError.articleNotFound(providerCode: providerCode, articleId: articleId)
        }
        // Type 1 is a PDF as Base64 (`IB-CAPABILITIES.md`, "News"): its letters are no text.
        guard article.articleType != 1 else { throw BrokerError.articleIsPDF }
        let known = headlinesById[articleId]
        let moment = known?.timestamp ?? clock.now
        let wall = EasternWallTime(date: moment)
        let paragraphs = Self.paragraphs(article.articleText)
        return NewsArticleBody(
            id: articleId, articleId: articleId, providerCode: providerCode,
            providerName: known?.providerName ?? providers?.first { $0.code == providerCode }?.name ?? providerCode, timestamp: moment,
            tradeDate: wall.calendarDate, dayOffset: known?.dayOffset ?? 0, minuteET: wall.minuteOfDay,
            timeLabel: KeelFormat.timeOfDay(minute: wall.minuteOfDay), headline: known?.headline ?? paragraphs.first ?? "",
            relatedSymbols: known?.relatedSymbols ?? [], paragraphs: paragraphs
        )
    }

    /// The paragraphs of an article, without its HTML.
    static func paragraphs(_ raw: String) -> [String] {
        var text = raw.replacing(#/<(script|style)[^>]*>.*?<\/(script|style)>/#.ignoresCase().dotMatchesNewlines(), with: "")
        text = text.replacing(#/<br\s*\/?>|<\/?(p|div|li|tr|h[1-6]|pre|table|ul|ol)[^>]*>/#.ignoresCase(), with: "\n")
        text = text.replacing(#/<[^>]+>/#, with: "")
        for (code, sign) in [
            ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")
        ] { text = text.replacingOccurrences(of: code, with: sign) }
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public func bulletins() async -> [ExchangeBulletin] { bulletinList }

    func bulletinCame(_ event: IBNewsBulletinEvent) {
        let id = "\(event.newsMsgId)"
        guard !bulletinList.contains(where: { $0.id == id }) else { return }
        let wall = EasternWallTime(date: clock.now)
        let text = event.newsMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let exchange = IBContractMapper.text(event.originatingExch)
        // 2: an exchange stops trading. 3: it trades again.
        let title = switch event.newsMsgType {
        case 2: "\(exchange ?? "Exchange") not available"
        case 3: "\(exchange ?? "Exchange") available again"
        default: String((text.split(whereSeparator: \.isNewline).first ?? "").prefix(80))
        }
        let bulletin = ExchangeBulletin(
            id: id, kind: event.newsMsgType == 2 || event.newsMsgType == 3 ? .exchange : .system, timestamp: clock.now,
            tradeDate: wall.calendarDate, dayOffset: 0, minuteET: wall.minuteOfDay, title: title, text: text, originatingExchange: exchange
        )
        bulletinList.insert(bulletin, at: 0)
        if isLoaded { hub.publish(.bulletinReceived(bulletin)) }
    }

    // MARK: - Scanners and search

    public func scannerDescriptors() async -> [ScannerDescriptor] {
        ScannerPresetCode.allCases.map { ScannerDescriptor(code: $0.rawValue, preset: $0) }
    }

    /// The names in a scanner's order. IB sends no prices with them: a row has those of the lines that are open.
    public func runScanner(code: String, limit: Int) async throws -> [ScannerRow] {
        try requireConnected()
        guard let preset = ScannerPresetCode(rawValue: code) else { throw BrokerError.scannerNotFound(code: code) }
        guard limit > 0 else { return [] }
        let subscription = IBScannerSubscription(
            numberOfRows: Int32(clamping: min(limit, 50)), instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: code
        )
        let found: [IBScannerDataElement]
        do { found = try await client.runScannerSnapshot(subscription) } catch { throw Self.brokerError(error) }
        return found.sorted { $0.rank < $1.rank }.compactMap { element in
            guard let contract = try? book.resolve(element.contract), contract.kind != .option else { return nil }
            let quote = quoteLines.values.first { $0.contract.symbol == contract.symbol && $0.contract.kind != .option }?.published
            let (last, close) = (quote?.last, quote?.previousClose)
            var change: Double?
            if let last, let close, close > 0 { change = (last / close - 1) * 100 }
            var extra: Double?
            switch preset.defaultExtraKind {
            case .priceChange: if let last, let close { extra = last - close }
            case .dollarVolume: if let last, let volume = quote?.volume { extra = last * Double(volume) }
            case .openGapPercent: if let open = quote?.open, let close, close > 0 { extra = (open / close - 1) * 100 }
            case .optionImpliedVolatility: extra = quote?.optionImpliedVolatility
            case .usualVolumeMultiple: break
            }
            return ScannerRow(
                scannerCode: code, preset: preset, rank: Int(element.rank) + 1, contract: contract, last: last, changePercent: change,
                volume: quote?.volume, extraKind: extra == nil ? nil : preset.defaultExtraKind, extraValue: extra
            )
        }
    }

    public func searchSymbols(query: String) async throws -> [SymbolSearchMatch] {
        try requireConnected()
        guard let pattern = IBContractMapper.text(query) else { return [] }
        let found: [IBWireContractDescription]
        do { found = try await client.searchSymbols(pattern: pattern) } catch { throw Self.brokerError(error) }
        let candidates = found.map { description in
            RawSymbolSearchCandidate(
                conId: description.contract.conId.map(Int.init), symbol: description.contract.symbol, secType: description.contract.secType,
                stockType: (try? Contract.normalizeUSSymbol(description.contract.symbol)).flatMap { book.listing($0) }?.kind == .etf
                    ? "ETF" : nil,
                name: description.contract.description, primaryExchange: description.contract.primaryExch ?? "",
                currency: description.contract.currency, derivativeSecTypes: description.derivativeSecTypes
            )
        }
        return SymbolSearchMatch.resolve(query: query, brokerCandidates: candidates)
    }
}
