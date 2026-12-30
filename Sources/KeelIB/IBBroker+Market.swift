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
        /// The roles the client counts a reader for: one each, however many there are here.
        var held: Set<IBQuoteConsumerRole> = []
        /// `false` while the quote waits for a line.
        var hasLine = true
        /// Somebody has opened the instrument while it waited.
        var claimsLine = false
        /// A price has come over the line that is open now. Until then `before` stands, the last quote of the line before.
        var isCurrent = false
        var before: Quote?
        var snapshot = IBLiveQuoteSnapshot()
        var greeks: OptionGreeks?
        var vwap: Double?
        var openInterest: Int?
        var week52High: Double?
        var week52Low: Double?
        var historicalVolatility: Double?
        var impliedVolatility: Double?
        /// Options of this stock traded today, which IB counts by side, and on an average day.
        var callOptionVolume: Int?
        var putOptionVolume: Int?
        var averageOptionVolume: Int?
        var shortableShares: Int?
        var shortableLevel: Double?
        var dividend: DividendReport?
        /// The code of the map that names its exchanges (`tickReqParams`).
        var venueCode: String?
        /// The line also asks for the figures of an auction and of a fund's value (`A92`).
        var hasFigures = false
        var auctionShares: Int?
        var auctionPrice: Double?
        var auctionImbalance: Int?
        var regulatoryImbalance: Int?
        var indicativeValue: Double?
        /// What the columns of the positions count (`A123`), and what the line was asked for beside its usual ticks because of them.
        var statistics = QuoteStatistics()
        var columnFigures: Set<LineFigures> = []
        var direction = 0
        var hasAskedForDelayed = false
        /// A price has come since the line was refused last.
        var hasPriceSinceRefusal = false
        /// A bid or an ask has come over the line that is open now, or the word that there is none.
        var hasBidOrAsk = false
        /// IBKR's reason why nothing comes, as it was told.
        var refusal: String?
        var published: Quote?

        var isWanted: Bool { readers.values.contains { $0 > 0 } }

        /// Calls and puts together. One side alone would be a number that is too small.
        var optionVolumeToday: Int? {
            guard let callOptionVolume, let putOptionVolume else { return nil }
            return callOptionVolume + putOptionVolume
        }

        /// The figures of an auction and of a fund's value are of now or they are none.
        mutating func forgetFigures() {
            (auctionShares, auctionPrice, auctionImbalance, regulatoryImbalance, indicativeValue) = (nil, nil, nil, nil, nil)
            (statistics.navHigh, statistics.navLow, statistics.tradesPerMinute, statistics.volumePerMinute) = (nil, nil, nil, nil)
            (statistics.volume3Minutes, statistics.volume5Minutes, statistics.volume10Minutes) = (nil, nil, nil)
        }
    }

    struct DepthLine {
        let contract: Contract
        var target: IBSubscriptionTarget?
        let rows: Int
        var isHeld = false
        var hasLine = true
        /// The request number this book is built from (`A183`), or `nil` before a request has begun on this connection.
        var reqId: Int32?
        /// Highest retired request number on this connection; rows with `reqId <= retiredReqId` are passed over (`A183`).
        var retiredReqId: Int32?
        var bids: [DepthLevel] = []
        var asks: [DepthLevel] = []
        /// Per side, whether an insert at 0 has been seen since the last subscribe, renew, or reset (`A177`).
        var bidsBegun = false
        var asksBegun = false
        /// Set when an incoming delta proves the initial book was missed or has a true gap; cleared on reset/resubscribe or newer request (`A177`, `A183`).
        var lostBeginning = false
        var hasPublishedRows = false
        /// When a true gap last triggered `renewMarketDepth` for this line (`A183`).
        var lastGapRenewalAt: Date?
        /// Deferred renewal task when a second gap occurs within one minute (`A183`).
        var gapRenewalTask: Task<Void, Never>?
        var limitation: OrderBookLimitation?
        var note: String?
        var readers = 1

        var highestKnownReqId: Int32? {
            switch (reqId, retiredReqId) {
            case (let current?, let retired?): max(current, retired)
            case (let current?, nil): current
            case (nil, let retired?): retired
            case (nil, nil): nil
            }
        }

        func isOlderRequest(_ incoming: Int32) -> Bool {
            if let retired = retiredReqId, incoming <= retired { return true }
            if let current = reqId, incoming < current { return true }
            return false
        }

        mutating func resetBook() {
            bids = []
            asks = []
            bidsBegun = false
            asksBegun = false
            lostBeginning = false
            hasPublishedRows = false
        }

        mutating func retireCurrentRequest() {
            if let reqId { retire(reqId: reqId) }
        }

        mutating func retire(reqId number: Int32) {
            retiredReqId = retiredReqId.map { max($0, number) } ?? number
            if let current = reqId, current <= number { reqId = nil }
        }

        mutating func noteSubscribed(reqId number: Int32) {
            if let retired = retiredReqId, number <= retired { return }
            if let current = reqId, number <= current { return }
            reqId = number
        }

        mutating func cancelGapRenewal() {
            gapRenewalTask?.cancel()
            gapRenewalTask = nil
        }

        mutating func forgetConnectionRequests() {
            reqId = nil
            retiredReqId = nil
            lastGapRenewalAt = nil
            cancelGapRenewal()
        }
    }

    enum DepthApplyOutcome: Equatable {
        case updated
        case ignored
        case lostBeginning(side: String, place: Int, count: Int)
    }

    struct TapeLine {
        let contract: Contract
        var target: IBSubscriptionTarget?
        var readers = 1
        var isHeld = false
        var hasLine = true
        /// The time of the newest print: a tape that opens again begins with prints of before.
        var newest: Int64 = 0
        /// When the last print came (`A110`).
        var cameAt: Date?
        /// The prints of before, which IBKR sends first, have not come since the line was opened (`A116`).
        var awaitsEarlier = false
        /// The newest print of before, as long as those after it are missing.
        var missingSince: Int64?
    }

    /// A line whose contract could not be looked up is asked for again after a pause that grows, as long as somebody reads it.
    static let lookupPauses: [TimeInterval] = [5, 15, 60, 300]

    /// What the readers here want, and what the client has, are brought in step one line at a time.
    enum LineKey: Hashable {
        case quote(String), book(String), tape(String)
    }

    /// Option volume by side (100) and on an average day (105), average volume and 52 weeks (165), mark price (221), volume and VWAP (233), shortable shares (236), last regular price (318),
    /// real-time historical volatility (411), dividends (456), implied volatility (106), news (292).
    static let stockTicks = "100,105,106,165,221,233,236,292,318,411,456"
    /// Option volume (100), open interest (101), mark price (221). Not 106: that is the volatility of the underlying. The option's own
    /// comes with its model.
    private static let optionTicks = "100,101,221"

    // MARK: - Quotes

    public func subscribeQuotes(_ contracts: [Contract]) async { await subscribeQuotes(contracts, for: .foreground) }

    public func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        let role = Self.consumer(role)
        for contract in contracts {
            var line = quoteLines[contract.id] ?? QuoteLine(contract: contract)
            line.readers[role, default: 0] += 1
            if !line.hasLine, role != .alert { line.claimsLine = true }
            quoteLines[contract.id] = line
            if let quote = line.published { hub.publish(.quoteUpdated(contractId: contract.id, quote: quote)) }
            if !line.hasLine { tellQuoteLine(contract.id, hasLine: false) }
        }
        await settle(contracts.map { .quote($0.id) })
    }

    public func unsubscribeQuotes(_ contracts: [Contract]) async { await unsubscribeQuotes(contracts, for: .foreground) }

    public func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        let role = Self.consumer(role)
        for contract in contracts {
            guard let count = quoteLines[contract.id]?.readers[role], count > 0 else { continue }
            quoteLines[contract.id]?.readers[role] = count - 1
        }
        await settle(contracts.map { .quote($0.id) })
    }

    // MARK: Who gets a line (`A97`)

    public func rankQuotes(_ places: [String: QuotePlace]) async {
        quotePlaces = places
        await tellPlaces()
    }

    /// The client knows a line by its target: that is known once the contract has been looked up.
    /// Serialized so concurrent `rankQuotes` and `openQuote` callers always deliver the newest ranking last (`A228`).
    private func tellPlaces() async {
        placesVersion &+= 1
        if let running = placesTask {
            await running.value
            return
        }
        let task = Task {
            while sentPlacesVersion != placesVersion {
                sentPlacesVersion = placesVersion
                var byTarget: [String: QuotePlace] = [:]
                for (id, line) in quoteLines {
                    guard let key = line.target?.key, let place = quotePlaces[id] else { continue }
                    byTarget[key] = byTarget[key].map { min($0, place) } ?? place
                }
                try? await client.rankMarketData(byTarget)
            }
            placesTask = nil
        }
        placesTask = task
        await task.value
    }

    /// The highest place first, for what is opened together.
    private func quotesByPlace() -> [LineKey] {
        let last = QuotePlace(.left, order: .min)
        return quoteLines.keys.sorted { (quotePlaces[$0] ?? last, $0) < (quotePlaces[$1] ?? last, $1) }.map { .quote($0) }
    }

    private static func consumer(_ role: QuoteReaderRole) -> IBQuoteConsumerRole {
        switch role {
        case .foreground: .foreground
        case .alert: .alert
        case .order: .order
        }
    }

    /// Brings lines in step and returns when they are. Each line has one task that works on it, so two readers never open it twice; the
    /// task belongs to none of them, so a reader that leaves cannot stop it halfway.
    func settle(_ keys: [LineKey]) async {
        // In the order given: the first of them asks first.
        for key in keys {
            unsettled.insert(key)
            if case .quote(let id) = key { quoteIsOpening(id) }
            if settlers[key] == nil { settlers[key] = Task { await self.work(on: key) } }
        }
        for key in Set(keys) { await settlers[key]?.value }
    }

    private func work(on key: LineKey) async {
        while unsettled.remove(key) != nil {
            switch key {
            case .quote(let id):
                await stepQuote(id)
                quoteStepsAside(id)
            case .book(let id): await stepBook(id)
            case .tape(let id): await stepTape(id)
            }
        }
        settlers[key] = nil
    }

    /// Whether the contract is known now. When the question for it was not answered, it is put again later: nobody else would.
    private func known(_ contract: Contract, for key: LineKey) async -> Contract? {
        do {
            let known = try await resolved(contract)
            lookupFailures[key] = nil
            return known
        } catch {
            guard connection.isConnected else { return nil }
            if case BrokerError.unknownSymbol = error {
                refuse(key, code: 200, message: "IBKR does not know \(contract.displayLabel).")
                return nil
            }
            let failures = lookupFailures[key, default: 0]
            lookupFailures[key] = failures + 1
            if failures > 0 { refuse(key, code: -1, message: "IBKR has not said what \(contract.displayLabel) is. Keel asks again.") }
            let pause = Self.lookupPauses[min(failures, Self.lookupPauses.count - 1)]
            let clock = self.clock
            log.write(.line, "asks-again-later", LogFields(contract: contract).with(["why": String(describing: error), "pause": pause]))
            Task { [weak self] in
                guard (try? await clock.sleep(seconds: pause)) != nil else { return }
                await self?.settle([key])
            }
            return nil
        }
    }

    /// Says beside the instrument why nothing comes.
    private func refuse(_ key: LineKey, code: Int, message: String?) {
        switch key {
        case .quote(let id):
            guard quoteLines[id] != nil, quoteLines[id]?.refusal != message else { return }
            quoteLines[id]?.refusal = message
            publishLine(.marketLineRefused(contractId: id, line: .quote, code: code, message: message))
        case .book(let id):
            guard depthLines[id] != nil else { return }
            depthLines[id]?.note = message
            publishBook(id)
            publishLine(.marketLineRefused(contractId: id, line: .book, code: code, message: message))
        case .tape(let id):
            guard tapeLines[id] != nil else { return }
            publishLine(.marketLineRefused(contractId: id, line: .trades, code: code, message: message))
        }
    }

    private func refuseQuotes(_ target: IBSubscriptionTarget, _ error: IBClassifiedError) {
        guard !error.isNonFailingNotice else { return }
        if error.isAboutSubscription { noteSeen(.refused, on: target) }
        for id in quoteIds(of: target) { refuse(.quote(id), code: error.code, message: error.message) }
    }

    /// IBKR knows no option of this description: there is none, or there are two. Its number tells (`A113`). The strikes are being asked for
    /// at the same time, and mostly say it first.
    private func descriptionRefused(_ target: IBSubscriptionTarget) {
        let clock = self.clock
        freeRefusedLine(target)
        for id in quoteIds(of: target) {
            numberedOnly.insert(id)
            Task { [weak self] in
                try? await clock.sleep(seconds: Self.secondsUntilTheNumber)
                await self?.lookUpRefused(id, target)
            }
        }
    }

    private static let secondsUntilTheNumber: TimeInterval = 3

    private func lookUpRefused(_ id: String, _ target: IBSubscriptionTarget) async {
        guard let line = quoteLines[id], line.target?.key == target.key else { return }
        clearTarget(of: id)
        quoteLines[id]?.held = []
        for role in line.held { try? await client.unsubscribeMarketData(target: target, role: role) }
        await settle([.quote(id)])
    }

    private func stepQuote(_ id: String) async {
        if connection.isConnected { await leaveOldVenue(id) }
        guard let line = quoteLines[id] else { return }
        if line.isWanted, connection.isConnected {
            await openQuote(id)
            await widenQuote(id)
        }
        guard let target = quoteLines[id]?.target else {
            if quoteLines[id]?.isWanted == false {
                quoteLines[id] = nil
                hub.forgetMarketLine(.quote, contractId: id)
            }
            return
        }
        for role in IBQuoteConsumerRole.allCases {
            guard let now = quoteLines[id], now.held.contains(role), now.readers[role, default: 0] == 0 else { continue }
            quoteLines[id]?.held.remove(role)
            // Out of the list first: a reader that comes from now on finds a new line.
            if now.held.count == 1 {
                clearTarget(of: id)
                if !now.isWanted {
                    quoteLines[id] = nil
                    hub.forgetMarketLine(.quote, contractId: id)
                }
            }
            try? await client.unsubscribeMarketData(target: target, role: role)
        }
        if let remaining = quoteLines[id], remaining.held.isEmpty, !remaining.isWanted {
            clearTarget(of: id)
            quoteLines[id] = nil
            hub.forgetMarketLine(.quote, contractId: id)
        }
    }

    /// The line of a stock moves between SMART and `EARLY` with the hour. The price stands until the new exchange sends one.
    private func leaveOldVenue(_ id: String) async {
        guard let line = quoteLines[id], let target = line.target,
              (target.wireContract.exchange == Self.earlyVenue) != (quoteVenue(for: line.contract) == Self.earlyVenue) else { return }
        log.write(.line, "changes-exchange", LogFields(contract: line.contract).with(["to": quoteVenue(for: line.contract) ?? "SMART"]))
        standStill(id)
        quoteLines[id]?.snapshot = IBLiveQuoteSnapshot()
        clearTarget(of: id)
        quoteLines[id]?.held = []
        quoteLines[id]?.hasLine = true
        quoteLines[id]?.hasFigures = false
        quoteLines[id]?.columnFigures = []
        quoteLines[id]?.forgetFigures()
        quoteLines[id]?.hasAskedForDelayed = false
        quoteLines[id]?.hasBidOrAsk = false
        for role in line.held { try? await client.unsubscribeMarketData(target: target, role: role) }
    }

    private func openQuote(_ id: String) async {
        guard let line = quoteLines[id] else { return }
        if line.target == nil {
            let wire: IBWireContract, target: IBSubscriptionTarget
            if let described = described(line.contract), !isKnownToBeMissing(line.contract) {
                (wire, target) = (Self.describedWire(described), IBSubscriptionTarget(wireContract: Self.describedWire(described), contractId: described.id))
            } else {
                // A contract that IBKR has to be asked about lets the others go first.
                if !isInTheBook(line.contract) { quoteStepsAside(id) }
                guard let known = await known(line.contract, for: .quote(id)) else { return }
                guard quoteLines[id]?.isWanted == true else { return }
                wire = IBContractMapper.wire(known, exchange: quoteVenue(for: known))
                target = IBSubscriptionTarget(wireContract: wire, contractId: known.id)
            }
            // The same instrument may be open under another name: its line has said everything already.
            if let twin = quoteIds(of: target).first.flatMap({ quoteLines[$0] }) {
                quoteLines[id]?.snapshot = twin.snapshot
                quoteLines[id]?.isCurrent = twin.isCurrent
                quoteLines[id]?.before = twin.before
                quoteLines[id]?.greeks = twin.greeks
                quoteLines[id]?.hasBidOrAsk = twin.hasBidOrAsk
                quoteLines[id]?.callOptionVolume = twin.callOptionVolume
                quoteLines[id]?.putOptionVolume = twin.putOptionVolume
                quoteLines[id]?.averageOptionVolume = twin.averageOptionVolume
                quoteLines[id]?.venueCode = twin.venueCode
                quoteLines[id]?.dividend = twin.dividend
                quoteLines[id]?.hasFigures = twin.hasFigures
                quoteLines[id]?.statistics = twin.statistics
                quoteLines[id]?.columnFigures = twin.columnFigures
                quoteLines[id]?.hasLine = twin.hasLine
                giveTarget(target, to: id)
                if twin.published != nil { publishQuote(id) }
                if !twin.hasLine {
                    tellQuoteLine(id, hasLine: false)
                } else if quotesToldWithoutLine.contains(id) {
                    tellQuoteLine(id, hasLine: true)
                }
            }
            giveTarget(target, to: id)
        }
        let asks = quoteLines[id].map { now in IBQuoteConsumerRole.allCases.contains { now.readers[$0, default: 0] > 0 && !now.held.contains($0) } } == true
        let turn = asks ? await takeTurn(id) : nil
        defer { if let turn { endTurn(turn) } }
        guard let target = quoteLines[id]?.target else { return }
        let ticks = target.isIndex ? "" : target.isOption ? Self.optionTicks : Self.stockTicks
        // Before the line is asked for: it may cost another quote its own only by its place.
        if quoteLines[id]?.held.isEmpty == true, quotePlaces[id] != nil { await tellPlaces() }
        for role in IBQuoteConsumerRole.allCases {
            guard let now = quoteLines[id], now.readers[role, default: 0] > 0, !now.held.contains(role) else { continue }
            do {
                _ = try await client.subscribeMarketData(target: target, role: role, genericTickList: ticks)
                quoteLines[id]?.held.insert(role)
            } catch {
                break
            }
        }
        if quoteLines[id]?.held.isEmpty == true { clearTarget(of: id) }
        guard quoteLines[id]?.claimsLine == true else { return }
        quoteLines[id]?.claimsLine = false
        if quoteLines[id]?.hasLine == false { try? await client.claimMarketData(target: target) }
    }

    private func giveTarget(_ target: IBSubscriptionTarget, to id: String) {
        if let oldKey = quoteLines[id]?.target?.key, oldKey != target.key {
            removeTargetIndex(id: id, key: oldKey)
        }
        quoteLines[id]?.target = target
        quoteIdsByTarget[target.key, default: []].insert(id)
    }

    private func clearTarget(of id: String) {
        if let oldKey = quoteLines[id]?.target?.key {
            removeTargetIndex(id: id, key: oldKey)
        }
        quoteLines[id]?.target = nil
    }

    private func removeTargetIndex(id: String, key: String) {
        guard var ids = quoteIdsByTarget[key] else { return }
        ids.remove(id)
        quoteIdsByTarget[key] = ids.isEmpty ? nil : ids
    }

    /// Every message of a quote asks for this: only the lines that once got this target are looked at, not all there are.
    func quoteIds(of target: IBSubscriptionTarget) -> [String] {
        // One instrument may have two names here: an ETF, and the same symbol before IB said that it is one.
        guard let once = quoteIdsByTarget[target.key] else { return [] }
        let now = once.filter { quoteLines[$0]?.target?.key == target.key }
        if now.count < once.count { quoteIdsByTarget[target.key] = now.isEmpty ? nil : now }
        return Array(now)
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
            if isAnnounced { hub.publish(.gatewayInfoUpdated(makeGatewayInfo())) }
        }
    }

    func publishQuote(_ id: String) {
        guard let line = quoteLines[id] else { return }
        let price = if let before = line.before {
            line.isCurrent ? Self.quote(of: line).withFigures(of: before) : before.standing
        } else {
            Self.quote(of: line)
        }
        let quote = price.with(extras(of: line))
        guard quote != line.published else { return }
        quoteLines[id]?.published = quote
        publishLine(.quoteUpdated(contractId: id, quote: quote))
        tradeCame(contractId: id, at: quote.lastTradeTimestamp)
    }

    /// The price stands: nothing keeps it up to date until the next one comes.
    private func standStill(_ id: String) {
        guard let line = quoteLines[id], let published = line.published,
              published.hasPrice || published.previousClose != nil || published.markPrice != nil else { return }
        if line.isCurrent || line.before == nil { quoteLines[id]?.before = published }
        quoteLines[id]?.isCurrent = false
        publishQuote(id)
    }

    /// The other session of the login has taken the data: the lines stay, and nothing comes over them.
    func quotesPaused() {
        for id in quoteLines.keys { standStill(id) }
    }

    /// IB has no price for this one contract at the moment.
    func quoteStopped(_ target: IBSubscriptionTarget) {
        for id in quoteIds(of: target) { standStill(id) }
    }

    // MARK: - Lines that come and go

    func lineChanged(_ owner: IBLineOwner, hasLine: Bool, reqId: Int32? = nil) {
        switch owner {
        case .quote(let target):
            for id in quoteIds(of: target) {
                let had = quoteLines[id]?.hasLine ?? true
                quoteLines[id]?.hasLine = hasLine
                standStill(id)
                if hasLine {
                    quoteLines[id]?.snapshot = IBLiveQuoteSnapshot()
                    quoteLines[id]?.greeks = nil
                    hub.forgetMarketLineGreeks(contractId: id)
                    quoteLines[id]?.hasBidOrAsk = false
                    // What was asked for over the line before, and has not come again, counts no more.
                    quoteLines[id]?.forgetFigures()
                    if symbolsWithOpenFacts.contains(target.symbol) || columnFigures[target.symbol] != nil { Task { [weak self] in await self?.widenQuote(id) } }
                }
                if had != hasLine || (hasLine && quotesToldWithoutLine.contains(id)) {
                    tellQuoteLine(id, hasLine: hasLine)
                }
            }
            if !hasLine { tellNoLine(101, "No market data line is left for \(target.symbol).") }
        case .depth(let target):
            guard let (id, line) = depthLines.first(where: { $0.value.target?.key == target.key }) else { return }
            if hasLine, let reqId {
                if line.isOlderRequest(reqId) { return }
                if line.reqId != reqId {
                    depthLines[id]?.retireCurrentRequest()
                    depthLines[id]?.resetBook()
                    depthLines[id]?.cancelGapRenewal()
                    depthLines[id]?.reqId = reqId
                    hub.forgetMarketLine(.book, contractId: id)
                }
            } else {
                depthLines[id]?.retireCurrentRequest()
                depthLines[id]?.resetBook()
                depthLines[id]?.cancelGapRenewal()
                hub.forgetMarketLine(.book, contractId: id)
            }
            depthLines[id]?.hasLine = hasLine
            guard line.hasLine != hasLine || (hasLine && depthsToldWithoutLine.contains(id)) else { return }
            depthLines[id]?.note = hasLine ? nil : "IBKR allows \(budget.depthLinesLimit) order books at a time."
            tellDepthLine(id, hasLine: hasLine)
            if !hasLine { publishBook(id) }
        case .tape(let target):
            guard let (id, line) = tapeLines.first(where: { $0.value.target?.key == target.key }),
                  line.hasLine != hasLine || (hasLine && tapesToldWithoutLine.contains(id)) else { return }
            tapeLines[id]?.hasLine = hasLine
            tellTapeLine(id, hasLine: hasLine)
            if !hasLine {
                tellNoLine(10_190, "IBKR allows \(budget.tickByTickStreamsLimit) tapes at a time: the one of \(target.symbol) waits.")
            }
        case .bars(let key): barLineChanged(key, hasLine: hasLine)
        case .position: break
        }
    }

    private func tellQuoteLine(_ id: String, hasLine: Bool) {
        if hasLine { quotesToldWithoutLine.remove(id) } else { quotesToldWithoutLine.insert(id) }
        publishLine(.marketLineChanged(contractId: id, line: .quote, hasLine: hasLine))
    }

    private func tellDepthLine(_ id: String, hasLine: Bool) {
        if hasLine { depthsToldWithoutLine.remove(id) } else { depthsToldWithoutLine.insert(id) }
        publishLine(.marketLineChanged(contractId: id, line: .book, hasLine: hasLine))
    }

    private func tellTapeLine(_ id: String, hasLine: Bool) {
        if hasLine { tapesToldWithoutLine.remove(id) } else { tapesToldWithoutLine.insert(id) }
        publishLine(.marketLineChanged(contractId: id, line: .trades, hasLine: hasLine))
    }

    func tellNoLine(_ code: Int, _ message: String) {
        publishLine(.brokerNotice(code: code, message: message, timestamp: clock.now))
    }

    /// The Gateway does not give this book or this tape: whoever opens it next asks again.
    func lineRefused(_ owner: IBLineOwner, _ error: IBClassifiedError) {
        switch owner {
        case .depth(let target):
            guard let id = depthLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
            depthLines[id]?.isHeld = false
            depthLines[id]?.target = nil
            depthLines[id]?.retireCurrentRequest()
            depthLines[id]?.resetBook()
            depthLines[id]?.cancelGapRenewal()
            depthLines[id]?.note = error.message
            publishBook(id)
            noteRefusedBook(error)
            publishLine(.marketLineRefused(contractId: id, line: .book, code: error.code, message: error.message))
        case .tape(let target):
            guard let id = tapeLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
            tapeLines[id]?.isHeld = false
            tapeLines[id]?.target = nil
            refuse(.tape(id), code: error.code, message: error.message)
        case .quote, .bars, .position: break
        }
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
            shortableLevel: line.shortableLevel, indicativeNAV: line.indicativeValue, greeks: line.greeks, isHalted: now.isHalted, tickDirection: line.direction,
            feedKind: now.effectiveFeedKind,
            lastTradeTimestamp: now.lastTradeTimestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            optionVolumeToday: line.optionVolumeToday, optionVolumeAverage: line.averageOptionVolume
        ).awaitingPrices(!line.hasBidOrAsk)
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
            if figuresRefused(target, error) { return }
            if error.category == .unknownContract, target.wireContract.exchange == Self.earlyVenue {
                earlyQuoteRefused(target, ids: quoteIds(of: target))
            } else if error.category == .unknownContract, target.isOption, target.wireContract.conId == nil {
                descriptionRefused(target)
            } else if error.shouldFallbackToDelayedMarketData {
                if hasAskedForDelayed(target) {
                    for id in quoteIds(of: target) { standStill(id) }
                    refusedTwice.insert(target.key)
                } else { askForDelayed(target) }
                tellWhenNoneCome(target, error)
            } else {
                if !error.isNonFailingNotice { for id in quoteIds(of: target) { standStill(id) } }
                // 101: the line waits for a free one, and says that itself.
                if error.category != .maxMarketDataLinesReached { refuseQuotes(target, error) }
                tellLineError(error)
                if error.category == .unknownContract { freeRefusedLine(target) }
            }
            return
        }
        if case .marketDataType(let type) = event, let kind = type.kind {
            for id in quoteIds(of: target) { quoteLines[id]?.snapshot.applyMarketDataType(kind) }
            if (kind == .delayed || kind == .delayedFrozen),
               quoteIds(of: target).contains(where: { quoteLines[$0]?.isCurrent == true }) {
                noteSeen(.delayed, on: target)
            }
            return
        }
        if case .tickPrice(let tick) = event, tick.rawPrice ?? 0 > 0 {
            let isDelayed = tick.tickKind?.isDelayed == true || quoteIds(of: target).contains { quoteLines[$0]?.snapshot.isDelayed == true }
            let isTradable = tick.tickKind?.isTradable == true
            if isTradable || tick.tickKind?.isDelayed == true {
                for id in quoteIds(of: target) {
                    quoteLines[id]?.hasPriceSinceRefusal = true
                    refuse(.quote(id), code: 0, message: nil)
                    if target.isOption, target.wireContract.conId == nil, let contract = quoteLines[id]?.contract { strikeIsQuoted(contract) }
                }
            }
            // Of an index or option IBKR may have nothing but a delayed close; a delayed line never proves live permission.
            if let kind = tick.tickKind, isTradable || (target.isIndex || target.isOption) && kind.isDelayed {
                noteSeen(isDelayed ? .delayed : .live, on: target)
            }
        }
        if case .tickPrice(let tick) = event, tick.tickKind?.isBidOrAsk == true {
            for id in quoteIds(of: target) { quoteLines[id]?.hasBidOrAsk = true }
        }
        if case .tickPrice(let tick) = event,
           tick.tickKind?.isTradable == true
            || (target.isIndex && (tick.tickKind == .close || tick.tickKind == .delayedClose) && (tick.rawPrice ?? 0) > 0) {
            for id in quoteIds(of: target) { quoteLines[id]?.isCurrent = true }
        }
        if case .tickReqParams(let first) = event {
            noteVenueCode(target, first.bboExchange)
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
                publishLine(.optionGreeksUpdated(contract: line.contract, greeks: greeks))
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
            case .high26Week: line.statistics.week26High = Self.said(tick.price)
            case .low26Week: line.statistics.week26Low = Self.said(tick.price)
            case .high13Week: line.statistics.week13High = Self.said(tick.price)
            case .low13Week: line.statistics.week13Low = Self.said(tick.price)
            case .etfNavHigh: line.statistics.navHigh = Self.said(tick.price)
            case .etfNavLow: line.statistics.navLow = Self.said(tick.price)
            case .auctionPrice: line.auctionPrice = tick.price
            case .etfNavLast, .etfFrozenNavLast: line.indicativeValue = tick.price.flatMap { $0 > 0 ? $0 : nil }
            default: return false
            }
        case .tickSize(let tick):
            let size = IBOrderMapper.whole(tick.size)
            switch tick.tickKind {
            case .shortableShares: line.shortableShares = size
            case .auctionVolume: line.auctionShares = size
            case .auctionImbalance: line.auctionImbalance = size
            case .regulatoryImbalance: line.regulatoryImbalance = size
            // IB sends the figures of calls and puts together: on an option only its own side counts.
            case .optionCallOpenInterest where line.contract.option?.right == .call: line.openInterest = size
            case .optionPutOpenInterest where line.contract.option?.right == .put: line.openInterest = size
            case .optionCallOpenInterest where line.contract.kind != .option: line.statistics.callOpenInterest = size
            case .optionPutOpenInterest where line.contract.kind != .option: line.statistics.putOpenInterest = size
            case .shortTermVolume3Min: line.statistics.volume3Minutes = size
            case .shortTermVolume5Min: line.statistics.volume5Minutes = size
            case .shortTermVolume10Min: line.statistics.volume10Minutes = size
            // On the line of an option they would be the volume of that contract, which comes as its volume.
            case .optionCallVolume where line.contract.kind != .option: line.callOptionVolume = size
            case .optionPutVolume where line.contract.kind != .option: line.putOptionVolume = size
            case .avgOptVolume where line.contract.kind != .option: line.averageOptionVolume = size
            default: return false
            }
        case .tickGeneric(let tick):
            switch tick.tickKind {
            case .shortable: line.shortableLevel = tick.value
            case .optionImpliedVol where line.contract.kind != .option: line.impliedVolatility = tick.value
            case .optionHistoricalVol, .rtHistoricalVol: line.historicalVolatility = tick.value
            case .tradeCount: line.statistics.trades = tick.value.flatMap { $0 >= 0 && $0 < 1e12 ? Int($0) : nil }
            case .tradeRate: line.statistics.tradesPerMinute = tick.value.flatMap { $0 >= 0 ? $0 : nil }
            case .volumeRate: line.statistics.volumePerMinute = tick.value.flatMap { $0 >= 0 ? $0 : nil }
            default: return false
            }
        case .tickString(let tick):
            switch tick.tickKind {
            case .rtVolume, .rtTrdVolume:
                // "price;size;time;total volume;VWAP;single trade"
                let parts = tick.value.split(separator: ";", omittingEmptySubsequences: false)
                guard parts.count > 4, let vwap = Double(parts[4]), vwap > 0 else { return false }
                line.vwap = vwap
            case .ibDividends:
                guard let report = dividendReport(tick.value) else { return false }
                line.dividend = report
            // The exchanges are in the snapshot, which came before: here they only cause the quote to be told.
            case .bidExch, .askExch, .lastExch: break
            default: return false
            }
        case .tickOptionComputation(let tick):
            if tick.tickKind?.isDelayed == true { line.snapshot.isDelayed = true }
            guard tick.tickKind == .modelOption || tick.tickKind == .delayedModelOption else { return tick.tickKind?.isDelayed == true }
            line.greeks = greeks(tick)
        default: return false
        }
        return true
    }

    /// IBKR writes -1 or 0 where there is no price.
    private static func said(_ price: Double?) -> Double? { price.flatMap { $0 > 0 ? $0 : nil } }

    static func greeks(_ tick: IBTickOptionComputationEvent) -> OptionGreeks {
        OptionGreeks(
            impliedVolatility: tick.impliedVol, delta: tick.delta, gamma: tick.gamma, theta: tick.theta, vega: tick.vega,
            optionPrice: tick.optPrice, underlyingPrice: tick.undPrice
        ).with(presentValueOfDividends: tick.pvDividend)
    }

    /// Without a subscription IB gives delayed data when it is asked for it (`354`, `10168`, `10089`). The type counts for every request after
    /// it, and live data stays live.
    private func askForDelayed(_ target: IBSubscriptionTarget) {
        let ids = quoteIds(of: target)
        guard ids.contains(where: { quoteLines[$0]?.hasAskedForDelayed == false }) else { return }
        for id in ids { quoteLines[id]?.hasAskedForDelayed = true }
        let client = self.client
        let expectedLoad = loadNumber
        // Every renewed quote waits until reqMarketDataType(.delayed) has left, so concurrent refusals never race it (`PRF-candles-13`).
        let switched: Task<Void, Never>
        if let existing = delayedTypeTask {
            switched = existing
        } else {
            isAskingForDelayed = true
            let task = Task<Void, Never> { _ = try? await client.setMarketDataType(.delayed) }
            delayedTypeTask = task
            switched = task
        }
        Task { [weak self] in
            await switched.value
            await self?.renewDelayedQuote(target, expectedLoad: expectedLoad)
        }
    }

    private func renewDelayedQuote(_ target: IBSubscriptionTarget, expectedLoad: Int) async {
        guard loadNumber == expectedLoad, connection.isConnected else { return }
        try? await client.renewMarketData(target: target)
    }

    private func hasAskedForDelayed(_ target: IBSubscriptionTarget) -> Bool {
        quoteIds(of: target).allSatisfy { quoteLines[$0]?.hasAskedForDelayed == true }
    }

    /// Delayed prices were asked for. When none come, whether IBKR refuses them too or says nothing more, the person is told why, once.
    private func tellWhenNoneCome(_ target: IBSubscriptionTarget, _ error: IBClassifiedError) {
        for id in quoteIds(of: target) { quoteLines[id]?.hasPriceSinceRefusal = false }
        guard awaitedDelayed.insert(target).inserted else { return }
        let clock = self.clock
        let seconds = configuration.delayedPriceSeconds
        let expectedLoad = loadNumber
        Task { [weak self] in
            guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
            await self?.tellWhenStillWithoutPrices(target, error, expectedLoad: expectedLoad)
        }
    }

    private func tellWhenStillWithoutPrices(_ target: IBSubscriptionTarget, _ error: IBClassifiedError, expectedLoad: Int) {
        guard loadNumber == expectedLoad else { return }
        awaitedDelayed.remove(target)
        guard connection.isConnected, quoteIds(of: target).contains(where: { quoteLines[$0]?.hasPriceSinceRefusal == false }) else { return }
        refuseQuotes(target, error)
        tellLineError(error)
        // Neither live nor delayed: it holds none of the lines. Without a second refusal the question is still open.
        if refusedTwice.remove(target.key) != nil { freeRefusedLine(target) }
    }

    private func freeRefusedLine(_ target: IBSubscriptionTarget) {
        Task { try? await client.noteRefusedQuote(target: target) }
    }

    private func tellLineError(_ error: IBClassifiedError) {
        guard !error.isNonFailingNotice else { return }
        publishLine(.brokerNotice(code: error.code, message: error.message, timestamp: clock.now))
    }

    // MARK: - Order book

    /// Minimum interval between automatic gap-triggered book renewals for a single line (`A183`).
    static let bookGapRenewalSeconds: TimeInterval = 60
    private static let retiredDepthReqIdCap = 64

    func setBeforeDepthRenew(_ hook: (@Sendable (String) async -> Void)?) {
        onBeforeDepthRenew = hook
    }

    func hasPendingDepthGapRenewal(for contractId: String) -> Bool {
        depthLines[contractId]?.gapRenewalTask != nil
    }

    func forgetDepthConnectionRequests() {
        retiredDepthReqIds.removeAll()
        for id in depthLines.keys {
            depthLines[id]?.forgetConnectionRequests()
        }
    }

    private func rememberRetiredDepthReqId(_ reqId: Int32, for id: String) {
        retiredDepthReqIds[id] = retiredDepthReqIds[id].map { max($0, reqId) } ?? reqId
        if retiredDepthReqIds.count > Self.retiredDepthReqIdCap,
           let oldest = retiredDepthReqIds.min(by: { $0.value < $1.value })?.key {
            retiredDepthReqIds.removeValue(forKey: oldest)
        }
    }

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        let id = contract.id
        if depthLines[id] != nil {
            depthLines[id]?.readers += 1
            if depthLines[id]?.lostBeginning != true { publishBook(id) }
            if depthLines[id]?.hasLine == false { tellDepthLine(id, hasLine: false) }
        } else {
            depthLines[id] = DepthLine(
                contract: contract, rows: max(1, rows), retiredReqId: retiredDepthReqIds.removeValue(forKey: id)
            )
            if contract.kind == .index {
                depthLines[id]?.limitation = .indexHasNoOrderBook
                depthLines[id]?.note = OrderBookLimitation.indexHasNoOrderBook.note
                publishBook(id)
            }
        }
        await settle([.book(id)])
    }

    public func unsubscribeDepth(_ contract: Contract) async {
        guard let readers = depthLines[contract.id]?.readers, readers > 0 else { return }
        depthLines[contract.id]?.readers = readers - 1
        await settle([.book(contract.id)])
    }

    private func stepBook(_ id: String) async {
        guard let line = depthLines[id] else { return }
        guard line.readers > 0 else {
            if let retired = line.highestKnownReqId { rememberRetiredDepthReqId(retired, for: id) }
            depthLines[id]?.cancelGapRenewal()
            depthLines[id] = nil
            hub.forgetMarketLine(.book, contractId: id)
            if line.isHeld, let target = line.target { try? await client.unsubscribeMarketDepth(target: target) }
            return
        }
        guard !line.isHeld, connection.isConnected, line.contract.kind != .index, let known = await known(line.contract, for: .book(id)),
              (depthLines[id]?.readers ?? 0) > 0 else { return }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(known), contractId: known.id)
        depthLines[id]?.target = target
        depthLines[id]?.note = nil
        depthLines[id]?.resetBook()
        depthLines[id]?.isHeld = true
        do {
            let entry = try await client.subscribeMarketDepth(target: target, numRows: Int32(clamping: line.rows))
            if let reqId = entry?.reqId {
                if connection.isConnected {
                    depthLines[id]?.noteSubscribed(reqId: reqId)
                } else {
                    depthLines[id]?.retire(reqId: reqId)
                }
            }
        } catch {
            depthLines[id]?.isHeld = false
            depthLines[id]?.target = nil
        }
    }

    private func handleDepth(_ target: IBSubscriptionTarget, _ event: IBEvent) {
        guard let id = depthLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
        switch event {
        case .marketDepth(let row):
            let hadRows = depthLines[id]?.hasPublishedRows == true
            switch Self.apply(row.row, reqId: row.reqId, to: &depthLines[id]) {
            case .ignored:
                return
            case .lostBeginning(let side, let place, let count):
                if let line = depthLines[id] {
                    log.write(.line, "book-gap", [
                        "symbol": line.contract.symbol,
                        "side": side,
                        "place": place,
                        "count": count
                    ])
                }
                hub.forgetMarketLine(.book, contractId: id)
                if hadRows, let line = depthLines[id] {
                    depthLines[id]?.hasPublishedRows = false
                    publishLine(.depthUpdated(contractId: id, book: OrderBookSnapshot(
                        symbol: line.contract.symbol, bids: [], asks: [], isFullDepthSubscribed: false, limitation: nil, note: nil
                    )))
                }
                scheduleGapRenewal(id, brokenReqId: row.reqId)
                return
            case .updated:
                depthLines[id]?.cancelGapRenewal()
                if let venue = row.row.marketMaker { noteDepth(from: venue) }
                let hasRows = !(depthLines[id]?.bids.isEmpty == true && depthLines[id]?.asks.isEmpty == true)
                depthLines[id]?.hasPublishedRows = hasRows
            }
        case .errorMessage(let message):
            let error = IBErrorClassifier.classify(message)
            // 316 and 317: the book is stopped or starts anew, and what is in it counts no more.
            if error.code == 316 || error.code == 317 {
                if let line = depthLines[id], line.isOlderRequest(message.id) { return }
                if error.code == 316 { depthLines[id]?.retire(reqId: message.id) }
                depthLines[id]?.resetBook()
                depthLines[id]?.cancelGapRenewal()
                hub.forgetMarketLine(.book, contractId: id)
                if let line = depthLines[id] {
                    publishLine(.depthUpdated(contractId: id, book: OrderBookSnapshot(
                        symbol: line.contract.symbol, bids: [], asks: [], isFullDepthSubscribed: false, limitation: nil, note: nil
                    )))
                }
                return
            } else {
                // What becomes of the line itself comes as `lineChanged` or `lineRefused`.
                tellLineError(error)
                return
            }
        default: return
        }
        publishBook(id)
    }

    private func scheduleGapRenewal(_ id: String, brokenReqId: Int32) {
        guard let line = depthLines[id],
              line.lostBeginning,
              line.reqId == brokenReqId,
              line.isHeld, line.hasLine, line.target != nil,
              connection.isConnected else { return }
        let now = clock.now
        let wait: TimeInterval
        if let last = line.lastGapRenewalAt {
            wait = min(Self.bookGapRenewalSeconds, Self.bookGapRenewalSeconds - now.timeIntervalSince(last))
        } else {
            wait = 0
        }
        if wait <= 0 {
            depthLines[id]?.cancelGapRenewal()
            depthLines[id]?.lastGapRenewalAt = now
            Task { [weak self] in await self?.performGapRenewal(id, expectedReqId: brokenReqId) }
        } else if line.gapRenewalTask == nil {
            let clock = self.clock
            depthLines[id]?.gapRenewalTask = Task { [weak self] in
                guard (try? await clock.sleep(seconds: wait)) != nil else { return }
                await self?.fireDeferredGapRenewal(id, expectedReqId: brokenReqId)
            }
        }
    }

    private func fireDeferredGapRenewal(_ id: String, expectedReqId: Int32) async {
        depthLines[id]?.gapRenewalTask = nil
        await performGapRenewal(id, expectedReqId: expectedReqId)
    }

    private func performGapRenewal(_ id: String, expectedReqId: Int32) async {
        guard let line = depthLines[id],
              line.lostBeginning,
              line.reqId == expectedReqId,
              line.isHeld, line.hasLine,
              let target = line.target,
              connection.isConnected else { return }
        depthLines[id]?.lastGapRenewalAt = clock.now
        log.write(.line, "book-gap-renew", [
            "symbol": line.contract.symbol,
            "request": Int(expectedReqId)
        ])
        try? await client.renewMarketDepth(target: target)
    }

    /// Applies one incremental depth delta per side, scoped to `reqId` (`A177`, `A183`).
    ///
    /// - Rows from an older or retired request are passed over without modifying the book, publishing, or logging.
    /// - The first valid row of a newer request starts the book anew by itself, even if the previous request had `lostBeginning`.
    /// - Within one request: negative places, places at/above `rows` on a begun side, and deletes at `count` on a begun side are passed over;
    ///   updates, deletes, or inserts above `0` on a side that has not begun, or any place `> count` below `rows` on a begun side,
    ///   prove rows are missing: clears the book and returns `.lostBeginning` once until reset, resubscribed, or superseded by a newer request.
    @discardableResult
    static func apply(_ row: IBMarketDepthRow, reqId: Int32 = 0, to line: inout DepthLine?) -> DepthApplyOutcome {
        guard var changed = line else { return .ignored }
        if changed.isOlderRequest(reqId) { return .ignored }
        guard let operation = row.operationKind, let side = row.sideKind else { return .ignored }
        let place = Int(row.position)
        guard place >= 0 else { return .ignored }

        if let current = changed.reqId, reqId > current {
            changed.resetBook()
            changed.reqId = reqId
        } else if changed.reqId == nil {
            changed.reqId = reqId
        }

        guard !changed.lostBeginning else { return .ignored }
        let begun = side == .bid ? changed.bidsBegun : changed.asksBegun
        var levels = side == .bid ? changed.bids : changed.asks
        let count = levels.count
        let limit = changed.rows

        func failBeginning() -> DepthApplyOutcome {
            changed.resetBook()
            changed.lostBeginning = true
            line = changed
            return .lostBeginning(side: side == .bid ? "bid" : "ask", place: place, count: count)
        }

        if !begun {
            guard operation == .insert, place == 0 else { return failBeginning() }
            if side == .bid { changed.bidsBegun = true } else { changed.asksBegun = true }
            let level = DepthLevel(price: row.price, size: IBOrderMapper.whole(row.size) ?? 0, marketMaker: row.marketMaker ?? "")
            levels.insert(level, at: 0)
            if levels.count > limit { levels.removeLast(levels.count - limit) }
            if side == .bid { changed.bids = levels } else { changed.asks = levels }
            line = changed
            return .updated
        }

        if place >= limit { return .ignored }
        if place > count { return failBeginning() }

        switch operation {
        case .insert:
            let level = DepthLevel(price: row.price, size: IBOrderMapper.whole(row.size) ?? 0, marketMaker: row.marketMaker ?? "")
            levels.insert(level, at: place)
            if levels.count > limit { levels.removeLast(levels.count - limit) }
        case .update:
            let level = DepthLevel(price: row.price, size: IBOrderMapper.whole(row.size) ?? 0, marketMaker: row.marketMaker ?? "")
            if place == count {
                levels.append(level)
            } else {
                levels[place] = level
            }
        case .delete:
            if place == count { return .ignored }
            levels.remove(at: place)
        }
        if side == .bid { changed.bids = levels } else { changed.asks = levels }
        line = changed
        return .updated
    }

    /// IB names the exchanges whose depth the account does not get, and those that give no more than their best price (`2152`).
    func noteMissingDepth(_ target: IBSubscriptionTarget, reqId: Int32? = nil, exchanges: [String], topOnly: Int) {
        guard let id = depthLines.first(where: { $0.value.target?.key == target.key })?.key else { return }
        if let reqId, let line = depthLines[id], line.isOlderRequest(reqId) { return }
        let missing = exchanges.isEmpty ? nil : "Without the depth of \(exchanges.joined(separator: ", "))."
        let top = topOnly == 0 ? nil : "Best bid and ask only: \(topOnly) more."
        let words = [missing, top].compactMap(\.self)
        depthLines[id]?.note = words.isEmpty ? nil : words.joined(separator: " ")
        if depthLines[id]?.lostBeginning != true { publishBook(id) }
    }

    private func publishBook(_ id: String) {
        guard let line = depthLines[id] else { return }
        publishLine(.depthUpdated(contractId: id, book: OrderBookSnapshot(
            symbol: line.contract.symbol, bids: line.bids, asks: line.asks,
            isFullDepthSubscribed: line.limitation == nil && line.target != nil && line.hasLine, limitation: line.limitation, note: line.note
        )))
    }

    // MARK: - Tape

    /// How many prints from before IB sends first.
    private static let earlierPrints: Int32 = 50

    public func subscribeTimeAndSales(_ contract: Contract) async {
        guard contract.kind != .index else { return }
        if let line = tapeLines[contract.id], line.readers > 0 {
            tapeLines[contract.id]?.readers += 1
            if !line.hasLine { tellTapeLine(contract.id, hasLine: false) }
        } else {
            tapeLines[contract.id, default: TapeLine(contract: contract, newest: newestPrints[contract.id] ?? 0)].readers = 1
            // The quote at the moment of a print tells whether it was bought or sold.
            await subscribeQuotes([contract])
        }
        await settle([.tape(contract.id)])
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        guard let readers = tapeLines[contract.id]?.readers, readers > 0 else { return }
        tapeLines[contract.id]?.readers = readers - 1
        await settle([.tape(contract.id)])
        if readers == 1 { await unsubscribeQuotes([contract]) }
    }

    private func stepTape(_ id: String) async {
        guard let line = tapeLines[id] else { return }
        guard line.readers > 0 else {
            tapeLines[id] = nil
            hub.forgetMarketLine(.trades, contractId: id)
            if line.isHeld, let target = line.target { try? await client.unsubscribeTickByTick(target: target) }
            return
        }
        guard !line.isHeld, connection.isConnected, let known = await known(line.contract, for: .tape(id)), (tapeLines[id]?.readers ?? 0) > 0
        else { return }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(known), contractId: known.id)
        tapeLines[id]?.target = target
        tapeLines[id]?.isHeld = true
        tapeLines[id]?.awaitsEarlier = true
        if (try? await client.subscribeTickByTick(target: target, numberOfTicks: Self.earlierPrints)) == nil {
            tapeLines[id]?.isHeld = false
            tapeLines[id]?.target = nil
        }
    }

    private func handleTape(_ target: IBSubscriptionTarget, _ event: IBEvent) {
        guard let (id, line) = tapeLines.first(where: { $0.value.target?.key == target.key }) else { return }
        switch event {
        case .historicalTicksLast(let ticks):
            // Nobody knows the quote of that moment any more: these have no side.
            // They reach back so far only: when the oldest is newer than the last one the app has, some between them are missing.
            // A second part of the same answer follows the first one without a break.
            if line.awaitsEarlier, let oldest = ticks.ticks.map(\.time).min() {
                tapeLines[id]?.awaitsEarlier = false
                if line.newest > 0, Int64(oldest) > line.newest { tapeLines[id]?.missingSince = line.newest }
            }
            for tick in ticks.ticks where tick.time > line.newest { publishPrint(tick, id: id, contract: line.contract, side: .unknown) }
        case .tickByTick(let tick):
            guard case .trade(_, let trade) = tick.payload else { return }
            if line.awaitsEarlier {
                // IBKR has sent nothing of before: what was traded since the last print the app has is missing.
                tapeLines[id]?.awaitsEarlier = false
                if line.newest > 0, Int64(trade.time) > line.newest + 1 { tapeLines[id]?.missingSince = line.newest }
            }
            let quote = quoteLines[id]?.snapshot
            let side: PrintSide = switch (quote?.bid, quote?.ask) {
            case (_, let ask?) where trade.price >= ask: .buy
            case (let bid?, _) where trade.price <= bid: .sell
            case (_?, _?): .mid
            default: .unknown
            }
            publishPrint(trade, id: id, contract: line.contract, side: side)
        case .errorMessage(let message): tellLineError(IBErrorClassifier.classify(message))
        default: break
        }
    }

    private func publishPrint(_ tick: IBHistoricalTickLast, id: String, contract: Contract, side: PrintSide) {
        if let newest = tapeLines[id]?.newest {
            tapeLines[id]?.newest = max(newest, Int64(tick.time))
            newestPrints[id] = max(newest, Int64(tick.time))
        }
        tapeLines[id]?.cameAt = clock.now
        // The app counts whole shares; a print of less than one is left out.
        guard let size = IBOrderMapper.whole(tick.size), size > 0 else { return }
        let moment = Date(timeIntervalSince1970: TimeInterval(tick.time))
        var print = TradePrint(
            timestamp: moment, price: tick.price, size: size, venue: tick.exchange, side: side,
            session: contract.sessionSchedule().session(at: moment).rawValue, isPastLimit: tick.attrib.pastLimit,
            isUnreported: tick.attrib.unreported
        )
        print.missingSince = tapeLines[id]?.missingSince.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        tapeLines[id]?.missingSince = nil
        publishLine(.tradePrint(contractId: id, print: print))
        tradePrinted(print, contractId: id)
    }

    // MARK: - After connecting

    /// Clears dead-socket line handles before a new connection publishes itself so lines opened right after `load` are not reset.
    /// On a new login, resets every per-login field while preserving only the app's active reader counts.
    func prepareMarketLinesForNewConnection(isNewLogin: Bool) {
        var cleared: [BrokerEvent] = []
        isAskingForDelayed = false
        delayedTypeTask?.cancel()
        delayedTypeTask = nil
        for id in quoteLines.keys {
            if quoteLines[id]?.refusal != nil {
                cleared.append(.marketLineRefused(contractId: id, line: .quote, code: 0, message: nil))
            }
            if quoteLines[id]?.hasLine == false || quotesToldWithoutLine.contains(id) {
                quotesToldWithoutLine.remove(id)
                cleared.append(.marketLineChanged(contractId: id, line: .quote, hasLine: true))
            }
            clearTarget(of: id)
            if isNewLogin, let existing = quoteLines[id] {
                var fresh = QuoteLine(contract: existing.contract)
                fresh.readers = existing.readers
                quoteLines[id] = fresh
            } else {
                quoteLines[id]?.held = []
                quoteLines[id]?.hasLine = true
                quoteLines[id]?.refusal = nil
                quoteLines[id]?.hasBidOrAsk = false
                quoteLines[id]?.hasFigures = false
                quoteLines[id]?.columnFigures = []
                quoteLines[id]?.hasPriceSinceRefusal = false
                quoteLines[id]?.hasAskedForDelayed = false
                quoteLines[id]?.snapshot = IBLiveQuoteSnapshot()
                quoteLines[id]?.forgetFigures()
                if let line = quoteLines[id], let published = line.published,
                   published.hasPrice || published.previousClose != nil || published.markPrice != nil {
                    if line.isCurrent || line.before == nil { quoteLines[id]?.before = published }
                    quoteLines[id]?.isCurrent = false
                    quoteLines[id]?.published = published.standing
                }
            }
        }
        for id in depthLines.keys {
            depthLines[id]?.target = nil
            depthLines[id]?.isHeld = false
            depthLines[id]?.hasLine = true
            depthLines[id]?.forgetConnectionRequests()
            depthLines[id]?.resetBook()
            if isNewLogin, depthLines[id]?.limitation == nil { depthLines[id]?.note = nil }
        }
        retiredDepthReqIds.removeAll()
        for id in tapeLines.keys {
            tapeLines[id]?.target = nil
            tapeLines[id]?.isHeld = false
            tapeLines[id]?.hasLine = true
            if isNewLogin {
                tapeLines[id]?.newest = 0
                tapeLines[id]?.cameAt = nil
                tapeLines[id]?.awaitsEarlier = false
                tapeLines[id]?.missingSince = nil
            }
        }
        if isNewLogin {
            newestPrints.removeAll()
            hub.forgetAllMarketLines()
        }
        if !cleared.isEmpty { publishLines(cleared) }
    }

    /// Opens every line the app reads and that is not open: all of them after a new connection.
    func openLinesAgain(all: Bool) async {
        for id in quoteLines.keys where !all || quoteLines[id]?.held.isEmpty == true {
            quoteLines[id]?.hasAskedForDelayed = false
        }
        await settle(quotesByPlace() + depthLines.keys.map { .book($0) } + tapeLines.keys.map { .tape($0) })
        if all { await openBarsAgain() }
        planQuoteVenues()
    }

    /// A quote asked for in the moment IB's servers went away was never answered, and `1102` keeps only what was running.
    func renewSilentQuotes() async {
        for line in quoteLines.values where line.published == nil {
            if let target = line.target { try? await client.renewMarketData(target: target, endingOld: true) }
        }
    }

    /// `1102` keeps the lines of the books and sends their next changes only: a book that was put away meanwhile comes whole when it is
    /// asked for anew.
    func renewBooks() async {
        for (id, line) in depthLines where line.isHeld && line.hasLine {
            guard let target = line.target else { continue }
            depthLines[id]?.retireCurrentRequest()
            depthLines[id]?.resetBook()
            depthLines[id]?.cancelGapRenewal()
            hub.forgetMarketLine(.book, contractId: id)
            if let hook = onBeforeDepthRenew { await hook(id) }
            try? await client.renewMarketDepth(target: target)
        }
    }

    /// IB has lost a farm that sends prices (`2103`): the lines stay, and each price is live again with the next one that comes over it.
    /// The options have a farm of their own; which other farm carries which stock is not known, so all of those stand still.
    func farmChanged(_ status: BrokerDataFarmStatus, from before: BrokerFarmConnectivity?) {
        guard status.connectivity == .broken, before != .broken, status.sendsPrices else { return }
        for (id, line) in quoteLines where status.sendsPrices(of: line.contract.kind) { standStill(id) }
    }

    /// The connection is lost: each price stands until its line has sent a new one, also when IB kept the line (`1102`). Nothing is
    /// published: the change of the connection says it.
    func quotesOutlivedTheConnection() {
        for (id, line) in quoteLines {
            guard let published = line.published else { continue }
            if line.isCurrent || line.before == nil { quoteLines[id]?.before = published }
            quoteLines[id]?.isCurrent = false
            quoteLines[id]?.published = published.standing
        }
    }

    /// A lost line leaves an order book that nothing keeps up to date.
    func clearBooks() {
        for id in depthLines.keys {
            depthLines[id]?.retireCurrentRequest()
            depthLines[id]?.resetBook()
            depthLines[id]?.cancelGapRenewal()
            hub.forgetMarketLine(.book, contractId: id)
        }
    }
}

private extension IBTickType {
    /// The prices an order is judged by: they tell that a line is alive.
    var isTradable: Bool {
        switch self {
        case .bid, .ask, .last, .delayedBid, .delayedAsk, .delayedLast: true
        default: false
        }
    }

    var isBidOrAsk: Bool {
        switch self {
        case .bid, .ask, .delayedBid, .delayedAsk: true
        default: false
        }
    }
}

private extension Quote {
    /// The prices are this quote's own; the figures of the day that have not come yet are those of the quote before.
    func withFigures(of before: Quote) -> Quote {
        Quote(
            symbol: symbol, last: last, lastSize: lastSize, bid: bid, ask: ask, bidSize: bidSize, askSize: askSize,
            open: open ?? before.open, high: high ?? before.high, low: low ?? before.low, previousClose: previousClose ?? before.previousClose,
            regularClose: regularClose ?? before.regularClose, markPrice: markPrice, vwap: vwap, volume: volume ?? before.volume,
            averageVolume: averageVolume ?? before.averageVolume, openInterest: openInterest ?? before.openInterest,
            week52High: week52High ?? before.week52High, week52Low: week52Low ?? before.week52Low,
            historicalVolatility: historicalVolatility ?? before.historicalVolatility,
            optionImpliedVolatility: optionImpliedVolatility ?? before.optionImpliedVolatility, shortableShares: shortableShares,
            shortableLevel: shortableLevel, borrowFeeRate: borrowFeeRate, indicativeNAV: indicativeNAV, greeks: greeks, isHalted: isHalted,
            tickDirection: tickDirection, feedKind: feedKind, lastTradeTimestamp: lastTradeTimestamp,
            optionVolumeToday: optionVolumeToday ?? before.optionVolumeToday,
            optionVolumeAverage: optionVolumeAverage ?? before.optionVolumeAverage
        ).awaitingPrices(awaitsPrices).with(extras)
    }
}
