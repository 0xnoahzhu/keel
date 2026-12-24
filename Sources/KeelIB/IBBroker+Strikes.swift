import Foundation
import KeelDomain
import KeelWire
import Synchronization

// Which strikes an expiry has (`PLAN.md` `A113`). The contracts of a whole expiry are never asked for: that question can hang for more than a
// minute, and every other one about the same stock's options with it (`GATEWAY-FACTS.md`). One strike without a side is answered in two
// seconds, dozens of them at once too.

/// The strikes of one expiry on their way to those who look at its chain.
struct StrikeSearch {
    let listing: Contract
    let day: TradeDate
    /// The price of the stock when somebody last opened the expiry; 0 while nobody knows one.
    var spot: Double
    /// It has been asked for and has not come yet. The strikes do not wait for it, but nothing is over without it.
    var isPriceOpen: Bool
    var schedule: SessionSchedule
    /// What an adjusted class alone lists: asked for when the expiry turns out to have no standard contract.
    var strikesOfOtherClasses: [Double]
    var followers: [UUID: AsyncThrowingStream<OptionChainSnapshot, any Error>.Continuation] = [:]
    /// Asked and not answered yet.
    var asked: Set<Double> = []
    var questions = 0
    /// How often a strike got no answer in time.
    var late: [Double: Int] = [:]
    /// Strikes whose quote has come: there is such an option, whatever its number is.
    var quoted: Set<Double> = []
    var isTelling = false
    var isChanged = false
}

extension IBBroker {
    /// So many strikes are asked for together while those around the price are not known, and so many of the others.
    static let strikesAtFirst = 40
    static let strikesAtOnce = 30
    /// The same while somebody waits for an exact option.
    static let strikesBesideAnother = 5
    static let trialsForAStrike = 2
    /// Answers that come together are told together.
    static let secondsUntilStrikesAreTold = 0.1
    /// How long the strikes wait for a price that has to be asked for. Without a subscription it takes eleven seconds, and none comes.
    static let secondsForThePrice: TimeInterval = 1

    static func listingKey(_ symbol: String, _ expiry: String) -> String { "\(symbol)-\(expiry)" }

    // MARK: - Reading a chain

    public nonisolated func optionChainUpdates(underlying: String, expiryId: String) -> AsyncThrowingStream<OptionChainSnapshot, any Error> {
        let (stream, continuation) = AsyncThrowingStream<OptionChainSnapshot, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        let question = Task { [weak self] in
            do { try await self?.followStrikes(of: underlying, expiryId: expiryId, as: id, continuation) } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { [weak self] _ in
            question.cancel()
            Task { [weak self] in await self?.leaveStrikes(id) }
        }
        return stream
    }

    public func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        var last: OptionChainSnapshot?
        for try await snapshot in optionChainUpdates(underlying: underlying, expiryId: expiryId) { last = snapshot }
        try Task.checkCancellation()
        guard let last else { throw BrokerError.noAnswerInTime }
        return last
    }

    private func followStrikes(
        of underlying: String, expiryId: String, as id: UUID, _ continuation: AsyncThrowingStream<OptionChainSnapshot, any Error>.Continuation
    ) async throws {
        try requireConnected()
        let listing = try await resolved(listing: underlying)
        guard listing.kind != .index else { throw BrokerError.scopeViolation(.indexNotTradable(symbol: listing.symbol)) }
        guard let day = TradeDate(yyyymmdd: String(expiryId.prefix(8))) else { throw BrokerError.unknownSymbol(expiryId) }
        let key = Self.listingKey(listing.symbol, day.yyyymmdd)
        let answer = PriceAnswer()
        async let waited: Void = waitForPrice(of: listing, key, answer)
        let others = try await prepareListing(of: listing, on: day)
        let schedule = await self.schedule(for: listing)
        await waited
        try Task.checkCancellation()
        // From here on nothing comes in between: the price is known, or `priceCame` finds the search.
        let price = answer.price.withLock { $0 }
        let spot = price ?? 0
        for contract in ownContracts() where contract.symbol == listing.symbol && contract.option?.expiry == day.yyyymmdd {
            optionListings[key]?.add(contract)
        }
        if strikeSearches[key] == nil {
            strikeSearches[key] = StrikeSearch(
                listing: listing, day: day, spot: spot, isPriceOpen: price == nil, schedule: schedule, strikesOfOtherClasses: others
            )
        } else {
            // It was left before every strike was known: the price is that of now, and what was not answered then is asked for again.
            if spot > 0 { strikeSearches[key]?.spot = spot }
            strikeSearches[key]?.isPriceOpen = price == nil
            strikeSearches[key]?.schedule = schedule
            if strikeSearches[key]?.followers.isEmpty == true { strikeSearches[key]?.late = [:] }
        }
        strikeSearches[key]?.followers[id] = continuation
        // The page can show the expiry at once, whatever is known of it.
        if let snapshot = chainSnapshot(key), !snapshot.rows.isEmpty { continuation.yield(snapshot) }
        askForStrikes(key)
    }

    /// Holds the price of the stock as soon as it is known or has been asked for in vain (0).
    private final class PriceAnswer: Sendable { let price = Mutex<Double?>(nil) }

    /// Waits a moment for the price of the stock. When it comes later, the search is told.
    private func waitForPrice(of listing: Contract, _ key: String, _ answer: PriceAnswer) async {
        let known = knownLevel(of: listing).spot
        guard known == 0 else { return answer.price.withLock { $0 = known } }
        let arrival = Milestone.mark(UUID())
        await reach(arrival, within: Self.secondsForThePrice) {
            let spot = await self.marketLevel(of: listing).spot
            answer.price.withLock { $0 = spot }
            await self.arrive(arrival)
            await self.priceCame(spot, key)
        }
    }

    private func priceCame(_ spot: Double, _ key: String) {
        guard strikeSearches[key]?.isPriceOpen == true else { return }
        strikeSearches[key]?.isPriceOpen = false
        if spot > 0 {
            strikeSearches[key]?.spot = spot
            tellChainSoon(key)
        }
        askForStrikes(key)
    }

    private func leaveStrikes(_ id: UUID) {
        for key in strikeSearches.keys where strikeSearches[key]?.followers[id] != nil {
            strikeSearches[key]?.followers[id] = nil
            // What has been asked is used when it comes, and nothing more is asked.
            if strikeSearches[key]?.followers.isEmpty == true { keepListing(key) }
        }
    }

    /// Makes sure that there is a list of the strikes the expiry may have. Returns those that only an adjusted class lists.
    private func prepareListing(of listing: Contract, on day: TradeDate) async throws -> [Double] {
        let key = Self.listingKey(listing.symbol, day.yyyymmdd)
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        if optionListings[key]?.tradeDate != today {
            optionListings[key] = nil
            if let kept = await listingKeeper?.listing(of: listing.symbol, expiry: day.yyyymmdd, on: today), optionListings[key] == nil {
                optionListings[key] = kept
                for contract in kept.contracts where contract.conId != nil && book.contract(conId: contract.conId ?? 0) == nil {
                    book.learn(contract, details: nil)
                }
            }
        }
        // Whole without a standard contract: what an adjusted class lists may still be missing.
        if let known = optionListings[key], known.isWhole, known.contracts.contains(where: { !Self.isAdjusted($0) }) { return [] }
        let parts = try await optionClasses(of: listing).filter { $0.expirations.contains(day.yyyymmdd) }
        let standard = Set(parts.filter { Self.isStandard($0, of: listing) }.flatMap(\.strikes))
        let all = Set(parts.flatMap(\.strikes))
        if optionListings[key] == nil { optionListings[key] = OptionListing(symbol: listing.symbol, expiry: day.yyyymmdd, tradeDate: today) }
        let strikes = standard.isEmpty ? all : standard
        let known = optionListings[key]?.strikes ?? []
        optionListings[key]?.strikes = strikes.union(known).sorted()
        guard optionListings[key]?.strikes.isEmpty == false else { throw BrokerError.unknownSymbol("\(listing.symbol) \(day.fullLabel)") }
        return all.subtracting(optionListings[key]?.strikes ?? []).sorted()
    }

    // MARK: - Asking

    /// The strikes in sight first, from the price outwards, then the others.
    private func nextStrikes(_ search: StrikeSearch, _ listing: OptionListing) -> [Double] {
        let open = listing.open.filter { !search.asked.contains($0) && search.late[$0, default: 0] < Self.trialsForAStrike }
        guard !open.isEmpty else { return [] }
        let middle = search.spot > 0 ? search.spot : listing.strikes[listing.strikes.count / 2]
        let inSight = Set(quotePlaces.filter { $0.value.tier == .strikes }.keys.compactMap { id -> Double? in
            guard let option = quoteLines[id]?.contract.option, option.expiry == listing.expiry, quoteLines[id]?.contract.symbol == listing.symbol else { return nil }
            return option.strike
        })
        func rank(_ strike: Double) -> (Int, Int, Double) { (search.late[strike, default: 0], inSight.contains(strike) ? 0 : 1, abs(strike - middle)) }
        return open.sorted { rank($0) < rank($1) }
    }

    /// Asks for as many strikes as may be on their way together. It is called again with every answer.
    private func askForStrikes(_ key: String) {
        guard let search = strikeSearches[key], !search.followers.isEmpty, let listing = optionListings[key] else { return }
        let next = nextStrikes(search, listing)
        let atOnce = search.questions < Self.strikesAtFirst ? Self.strikesAtFirst : exactQuestions > 0 ? Self.strikesBesideAnother : Self.strikesAtOnce
        for strike in next.prefix(max(0, atOnce - search.asked.count)) {
            strikeSearches[key]?.asked.insert(strike)
            strikeSearches[key]?.questions += 1
            let wire = IBWireContract(
                symbol: listing.symbol, secType: "OPT", lastTradeDateOrContractMonth: listing.expiry, strike: strike, exchange: "SMART", currency: "USD"
            )
            let client = self.client
            let seconds = configuration.optionAnswerSeconds
            Task {
                do { try self.strikeAnswered(key, strike, .success(await client.fetchContractDetails(wire, within: seconds).filter {
                    Self.isAnswer($0.contract, to: wire)
                })) } catch { self.strikeAnswered(key, strike, .failure(error)) }
            }
        }
        if strikeSearches[key]?.asked.isEmpty == true, strikeSearches[key]?.isPriceOpen == false { strikesAreKnown(key) }
    }

    /// Somebody no longer waits for an exact option: the strikes get their places back.
    func strikesMayGoOn() {
        for key in strikeSearches.keys { askForStrikes(key) }
    }

    private func strikeAnswered(_ key: String, _ strike: Double, _ answer: Result<[IBContractDataEvent], any Error>) {
        strikeSearches[key]?.asked.remove(strike)
        switch answer {
        case .success(let rows):
            let contracts = rows.compactMap { row -> Contract? in
                guard let contract = try? IBContractMapper.contract(from: row.contract, details: row.contractDetails) else { return nil }
                book.learn(contract, details: row.contractDetails)
                return contract
            }
            optionListings[key]?.learn(contracts, at: strike)
        case .failure(IBClientError.classifiedGatewayError(let error)) where error.category == .unknownContract:
            optionListings[key]?.learn([], at: strike)
        case .failure(IBClientError.answerTimedOut), .failure(IBClientError.classifiedGatewayError):
            strikeSearches[key]?.late[strike, default: 0] += 1
            askForStrikes(key)
            return
        case .failure(let error):
            // The connection has gone, and with it every question.
            endStrikeSearch(key, error)
            return
        }
        strikeSearches[key]?.isChanged = true
        tellChainSoon(key)
        askForStrikes(key)
    }

    /// A quote has come for an option by its description alone: the strike exists.
    func strikeIsQuoted(_ contract: Contract) {
        guard let option = contract.option, !contract.isAdjustedOption else { return }
        let key = Self.listingKey(contract.symbol, option.expiry)
        guard strikeSearches[key]?.quoted.contains(option.strike) == false, optionListings[key]?.answered.contains(option.strike) == false else { return }
        strikeSearches[key]?.quoted.insert(option.strike)
        tellChainSoon(key)
    }

    // MARK: - Telling

    private func tellChainSoon(_ key: String) {
        guard strikeSearches[key]?.isTelling == false, strikeSearches[key]?.followers.isEmpty == false else { return }
        strikeSearches[key]?.isTelling = true
        let clock = self.clock
        Task { [weak self] in
            try? await clock.sleep(seconds: Self.secondsUntilStrikesAreTold)
            await self?.tellChain(key)
        }
    }

    private func tellChain(_ key: String) {
        guard strikeSearches[key]?.isTelling == true else { return }
        strikeSearches[key]?.isTelling = false
        guard let search = strikeSearches[key], let snapshot = chainSnapshot(key), !snapshot.rows.isEmpty else { return }
        for follower in search.followers.values { follower.yield(snapshot) }
    }

    /// Nothing is on its way any more: every strike is answered, or IBKR has not answered about it.
    private func strikesAreKnown(_ key: String) {
        guard let search = strikeSearches[key], let listing = optionListings[key] else { return }
        if listing.isWhole, !search.strikesOfOtherClasses.isEmpty, !listing.contracts.contains(where: { !Self.isAdjusted($0) }) {
            // No standard contract after all.
            optionListings[key]?.strikes = (listing.strikes + search.strikesOfOtherClasses).sorted()
            strikeSearches[key]?.strikesOfOtherClasses = []
            askForStrikes(key)
            return
        }
        keepListing(key)
        let snapshot = chainSnapshot(key)
        strikeSearches[key] = nil
        for follower in search.followers.values {
            if let snapshot, !snapshot.rows.isEmpty {
                follower.yield(snapshot)
                follower.finish()
            } else {
                follower.finish(throwing: BrokerError.unknownSymbol("\(listing.symbol) \(search.day.fullLabel)"))
            }
        }
        if !listing.isWhole { log.write(.data, "strikes-without-answer", ["symbol": listing.symbol, "expiry": listing.expiry, "count": listing.open.count]) }
    }

    private func endStrikeSearch(_ key: String, _ error: any Error) {
        keepListing(key)
        guard let search = strikeSearches.removeValue(forKey: key) else { return }
        for follower in search.followers.values { follower.finish(throwing: Self.brokerError(error)) }
    }

    private func keepListing(_ key: String) {
        guard strikeSearches[key]?.isChanged == true, let listing = optionListings[key], let listingKeeper else { return }
        strikeSearches[key]?.isChanged = false
        Task { await listingKeeper.keep(listing) }
    }

    // MARK: - Exact options

    /// The answer about one contract. For an option the time is short, and it is asked for once more: it shares IBKR's queue with every other
    /// question about the options of its stock.
    func contractDetails(of wire: IBWireContract) async throws -> [IBContractDataEvent] {
        guard wire.secType.uppercased() == "OPT" else { return try await client.fetchContractDetails(wire) }
        exactQuestions += 1
        defer {
            exactQuestions -= 1
            if exactQuestions == 0 { strikesMayGoOn() }
        }
        do { return try await client.fetchContractDetails(wire, within: configuration.optionAnswerSeconds) } catch IBClientError.answerTimedOut {
            log.write(.data, "option-asked-again", ["symbol": wire.symbol, "expiry": wire.lastTradeDateOrContractMonth, "strike": wire.strike])
            return try await client.fetchContractDetails(wire, within: configuration.optionAnswerSeconds)
        }
    }

    /// An option that a quote can be asked for by what it is: it needs no number (`GATEWAY-FACTS.md`). An adjusted one needs its class, and
    /// so its number; nil for it, and for one whose number is known.
    func described(_ contract: Contract) -> Contract? {
        guard contract.kind == .option, !contract.isAdjustedOption, !numberedOnly.contains(contract.id) else { return nil }
        if let conId = book.conId(of: contract), book.contract(conId: conId) != nil { return nil }
        return contract
    }

    /// The wire form without number and class.
    static func describedWire(_ contract: Contract) -> IBWireContract {
        var wire = IBContractMapper.wire(contract)
        wire.conId = nil
        wire.primaryExch = nil
        wire.tradingClass = nil
        wire.exchange = "SMART"
        return wire
    }

    /// Whether IBKR has said today that there is no such option.
    func isKnownToBeMissing(_ contract: Contract) -> Bool {
        guard let option = contract.option, let listing = optionListings[Self.listingKey(contract.symbol, option.expiry)],
              listing.tradeDate == SessionSchedule.usEquities.tradeDate(at: clock.now) else { return false }
        return listing.lacks(contract)
    }

    // MARK: - The snapshot

    /// What the account holds or has an order for.
    func ownContracts() -> [Contract] {
        currentPositions().filter { $0.quantity != 0 }.map(\.contract) + registry.open.flatMap { order in
            [order.contract] + order.comboLegs.compactMap(\.contract)
        }.filter { $0.kind == .option }
    }

    /// The chain as far as it is known. Figures it has only where a line is open: the app gives the strikes in sight their lines and asks for
    /// the others with `quoteOnce` (`A97`).
    private func chainSnapshot(_ key: String) -> OptionChainSnapshot? {
        guard let search = strikeSearches[key], let known = optionListings[key] else { return nil }
        let (listing, day) = (search.listing, search.day)
        let contracts = known.contracts
        var pairs: [Double: (call: Contract?, put: Contract?)] = [:]
        let own = Set(ownContracts().map(\.id))
        let open = Set(known.open)
        // Without a standard contract the adjusted ones are the chain.
        let hasStandard = !open.isEmpty || contracts.contains { !Self.isAdjusted($0) }
        for contract in contracts where !hasStandard || !Self.isAdjusted(contract) {
            guard let option = contract.option else { continue }
            if option.right == .call { pairs[option.strike, default: (nil, nil)].call = contract }
            else { pairs[option.strike, default: (nil, nil)].put = contract }
        }
        // There is such a strike, and only its numbers are missing.
        for strike in open where search.quoted.contains(strike) || pairs[strike] != nil {
            func made(_ right: OptionRight) -> Contract? { try? .option(underlying: listing.symbol, expiry: known.expiry, strike: strike, right: right) }
            pairs[strike] = (pairs[strike]?.call ?? made(.call), pairs[strike]?.put ?? made(.put))
        }
        // Beside them only what is held or ordered gets a row, and it is one of its own (`A93`).
        let adjusted = contracts.filter { contract in
            guard let option = contract.option, Self.isAdjusted(contract), own.contains(contract.id) else { return false }
            let pair = pairs[option.strike]
            return (option.right == .call ? pair?.call : pair?.put)?.id != contract.id
        }
        let listed = pairs.keys.sorted()
        let strikes = open.union(listed).sorted()
        guard !strikes.isEmpty || !adjusted.isEmpty else { return nil }
        let spot = search.spot
        let counted = listed.isEmpty ? strikes : listed
        let center = counted.indices.min { abs(counted[$0] - spot) < abs(counted[$1] - spot) }
        let quotes = (contracts + pairs.values.flatMap { [$0.call, $0.put].compactMap(\.self) })
            .reduce(into: [String: OptionSnapshot]()) { $0[$1.id] = quoteOfOpenLine($1.id) }

        let now = clock.now
        let middle = center.flatMap { pairs[counted[$0]] }
        let atmQuote = middle?.call.flatMap { quotes[$0.id] }
        // The volatility of this expiry and no other: where its options give none the chain says so with 0, and the app takes the
        // figure for 30 days, as it stands then (`A93`).
        let volatility = atmQuote?.greeks?.impliedVolatility ?? middle?.put.flatMap { quotes[$0.id]?.greeks?.impliedVolatility } ?? 0
        let summary = OptionExpirySummary.make(tradeDate: day, now: now, spot: spot, impliedVolatility: volatility, schedule: search.schedule)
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
                strike: strike, call: side(call), put: side(put), spot: spot, expectedMove: summary.expectedMove,
                isAdjustedNonStandard: (call ?? put).map(Self.isAdjusted) ?? false, callContract: call, putContract: put, place: place,
                isBeingLookedUp: call == nil && put == nil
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
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: listing.symbol, expiryId: day.yyyymmdd, expiryDate: day, expiryLabel: summary.label, dte: summary.dte,
                spot: spot, impliedVolatility: volatility,
                // The rank needs 252 days of history. The page asks for them itself and shows the rank when they have come (`A82`).
                ivRank: 0,
                expectedMove: summary.expectedMove, strikeStep: Self.step(of: counted, around: center ?? 0), rows: rows
            ),
            historicalVolatility: quoteLines.values.first { $0.target?.contractId == listing.id }?.historicalVolatility,
            feedKind: atmQuote?.feedKind ?? .live, asOfTimestamp: now
        )
    }

    /// The strikes on each side of the price that tell the usual step. Far from the price an expiration has wider steps: those around it are
    /// the ones people speak of.
    private static let nearStrikesEachSide = 15

    static func step(of strikes: [Double], around center: Int) -> Double {
        guard strikes.indices.contains(center) else { return 1 }
        let near = strikes[max(0, center - nearStrikesEachSide)...min(strikes.count - 1, center + nearStrikesEachSide)]
        return zip(near.dropFirst(), near).map { $0 - $1 }.min() ?? 1
    }
}
