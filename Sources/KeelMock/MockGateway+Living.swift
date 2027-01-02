import Foundation
import KeelDomain

/// What a market that goes on by itself remembers. The same start gives the same prices in the same order every time.
struct LivingMarket: Sendable {
    /// The way of one stock.
    struct Walk: Sendable {
        var random: UInt64
        /// The price between bid and ask, with all its decimals.
        var middle: Double
        var last: Date
        var next: Date

        /// The next number from 0 to 1.
        mutating func number() -> Double {
            random &+= 0x9E37_79B9_7F4A_7C15
            var mixed = random
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((mixed ^ (mixed >> 31)) >> 11) / Double(UInt64(1) << 53)
        }

        /// A number around 0, normally distributed.
        mutating func normal() -> Double { (-2 * log(max(number(), 1e-12))).squareRoot() * cos(2 * .pi * number()) }
    }

    /// Something that the mock refused or did not answer.
    struct Refusal: Sendable, Equatable {
        let at: Date
        /// The number of the request it answers.
        let request: Int
        let code: Int
        let text: String

        /// Whether a rule about how much and how often one may ask was broken.
        var isBrokenRule: Bool {
            [100, 101, 309, 420, 10190, LivingMarket.searchTooSoon].contains(code) || code == 162 && text.contains("pacing")
        }
    }

    /// IB has no number for a search that it never answers.
    static let searchTooSoon = -1

    var walks: [Int: Walk] = [:]
    var isQuiet = false
    var nextSecond: Date
    var nextFive: Date
    var nextAccount: Date
    var nextLook: Date
    /// So many fills the account figures already tell.
    var toldFills = 0
    /// The price each stock had when its options were told last.
    var toldOptions: [Int: Double] = [:]
    var refusals: [Refusal] = []

    /// Farm messages, notices of the session and the note about delayed prices are no refusals.
    mutating func note(_ code: Int, _ text: String, of request: Int, at now: Date) {
        guard !(1_100...1_102).contains(code), !(2_100...2_199).contains(code), code != 10_167 else { return }
        refusals.append(Refusal(at: now, request: request, code: code, text: text))
    }
}

/// The market of a rehearsal (`docs/dev/PLAN.md` A77): it trades and quotes by itself for as long as somebody calls `live()`.
extension MockGateway {
    /// From now on `live()` moves the prices. Call it before the first client connects.
    public func startLiving() {
        let now = clock.now
        var living = LivingMarket(nextSecond: now, nextFive: Self.end(ofFiveSecondsAfter: now), nextAccount: now.addingTimeInterval(180), nextLook: now)
        for instrument in market.instruments.values where instrument.kind == .stock {
            var walk = LivingMarket.Walk(
                random: WirePath.seed(of: "living \(instrument.symbol)"), middle: instrument.quote.last, last: now, next: now
            )
            walk.next = now.addingTimeInterval(walk.number())
            living.walks[instrument.id] = walk
        }
        living.toldFills = book.fills.count
        self.living = living
    }

    /// Reads what a client sends and notes at once when it came. The answers of a real Gateway do not wait for each other; here they do,
    /// and IB's rules about how much one may ask in a second are about what was sent, not about when this Mac got round to it.
    func readerWithTimes(_ server: MockTransport, of id: Int) -> Task<Void, Never> {
        let clock = self.clock
        let (chunks, line) = AsyncStream.makeStream(of: (data: Data, at: Date).self)
        let reading = Task.detached {
            while let data = try? await server.receive() { line.yield((data, clock.now)) }
            line.finish()
        }
        return Task { [weak self] in
            await withTaskCancellationHandler {
                for await chunk in chunks { await self?.received(chunk.data, from: id, at: chunk.at) }
            } onCancel: {
                reading.cancel()
            }
            await self?.clientLeft(id)
        }
    }

    private static func end(ofFiveSecondsAfter now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 5).rounded(.down) * 5 + 5)
    }

    /// Everything that the market did since the last call. Ten calls a second are a steady flow.
    public func live() {
        guard let start = living, !isHung else { return }
        performDue()
        let now = clock.now
        // Options that do not trade stand still where their stock stood when they did.
        for chain in market.chains where market.optionSpots[chain.underlying] == nil || market.calendar.isOpen(chain.hours, at: now) {
            market.optionSpots[chain.underlying] = market.instruments[chain.underlying]?.quote.last
        }
        if !start.isQuiet { for conId in start.walks.keys.sorted() { walk(conId, until: now) } }
        if now >= start.nextSecond {
            living?.nextSecond = now.addingTimeInterval(1)
            if !start.isQuiet, !isServerLost, !hasCompetitor, !isPriceFarmLost {
                moveIndices()
                tellOptions()
            }
            if !isServerLost { tellProfits() }
        }
        if now >= start.nextFive {
            living?.nextFive = Self.end(ofFiveSecondsAfter: now)
            if !start.isQuiet, !isServerLost, !hasCompetitor { endFiveSeconds() }
        }
        if !isServerLost, now >= start.nextAccount || book.fills.count != start.toldFills {
            // IB sends the account every three minutes, and after a fill at once.
            living?.nextAccount = now.addingTimeInterval(180)
            living?.toldFills = book.fills.count
            setAccount()
        }
        if now >= start.nextLook {
            living?.nextLook = now.addingTimeInterval(15)
            timePassed()
        }
        flush()
    }

    // MARK: - Stocks

    /// How often a stock is traded, in trades a second: several for NVDA and SPY, one a minute for a quiet one. 0 while it is closed.
    static func pace(of stock: WireInstrument, at now: Date, in calendar: WireCalendar) -> Double {
        let busy = 4 * pow(stock.averageVolume / 182_400_000, 1.3) * (stock.isFund ? 2 : 1)
        if calendar.isOpen(stock.hours, at: now, regularOnly: true) { return min(5, max(1.0 / 60, busy)) }
        guard calendar.isOpen(stock.hours, at: now) || stock.isTradedEarly && calendar.isOpen(stock.hours, at: now, venue: "EARLY") else { return 0 }
        return max(1.0 / 90, busy * 0.12)
    }

    private func walk(_ conId: Int, until now: Date) {
        // After a pause of the Mac the market goes on, it does not catch up.
        if let next = living?.walks[conId]?.next, now.timeIntervalSince(next) > 60 { living?.walks[conId]?.next = now }
        while let walk = living?.walks[conId], walk.next <= now { step(conId, walk) }
    }

    /// One new quote, and in half of the cases a trade at its bid or ask.
    private func step(_ conId: Int, _ before: LivingMarket.Walk) {
        guard let stock = market.instruments[conId] else { return }
        var walk = before
        let pace = Self.pace(of: stock, at: walk.next, in: market.calendar)
        guard pace > 0, !stock.quote.isHalted else {
            walk.last = walk.next
            walk.next = walk.next.addingTimeInterval(pace > 0 ? 1 : 5)
            living?.walks[conId] = walk
            return
        }
        let seconds = min(600, walk.next.timeIntervalSince(walk.last))
        // The seconds of the regular sessions of a year.
        let wander = stock.quote.last * stock.impliedVolatility * (seconds / 5_896_800).squareRoot()
        walk.middle = max(0.05, walk.middle + walk.normal() * wander)
        let width = max(0.01, WireNumber.rounded(walk.middle * 0.00006 * (0.5 + walk.number())))
        let bid = max(0.01, WireNumber.rounded(walk.middle - width / 2))
        let ask = WireNumber.rounded(bid + width)
        let sizes = (Decimal(Int(walk.number() * 12) + 1) * 100, Decimal(Int(walk.number() * 12) + 1) * 100)
        let isTrade = walk.number() < 0.5
        let isRegular = market.calendar.isOpen(stock.hours, at: walk.next, regularOnly: true)
        // As many shares in an hour as the bars of the past have.
        let shares = stock.averageVolume * (isRegular ? 0.94 / 23_400 : 0.06 / 59_400) / pace * (0.2 + 1.6 * walk.number())
        let price = walk.number() < 0.5 ? bid : ask
        let venue = Self.venues[Int(walk.number() * Double(Self.venues.count))]
        // The best venues are those of the first rows of the book (A118).
        let shown = Self.venues.filter { !market.missingDepth.contains($0) }
        let (bidVenue, askVenue) = (shown[Int(walk.number() * Double(shown.count))], shown[Int(walk.number() * Double(shown.count))])
        let isLate = walk.number() < 0.02
        walk.last = walk.next
        walk.next = walk.next.addingTimeInterval(-log(max(walk.number(), 1e-9)) / (2 * pace))
        living?.walks[conId] = walk

        let hasReaders = sessions.values.contains { $0.depths.values.contains { $0.conId == conId } }
        books[conId] = hasReaders ? rows(stock, bid, ask, sizes, (bidVenue, askVenue), walk) : nil
        quote(stock.symbol, bid: bid, ask: ask, bidSize: sizes.0, askSize: sizes.1, bidVenue: bidVenue, askVenue: askVenue)
        guard isTrade else { return }
        let size = Decimal(shares > 300 ? Int(shares / 100) * 100 : max(1, Int(shares)))
        trade(conId: conId, price: price, size: size, venue: venue)
        if isLate { reportUncounted(stock.symbol, price: price, size: size) }
    }

    private static let venues = ["NASDAQ", "ARCA", "BATS", "IEX", "NYSE", "MEMX", "EDGEA"]

    /// Ten rows a side behind the quote; a few of their sizes change with every quote.
    private func rows(
        _ stock: WireInstrument, _ bid: Double, _ ask: Double, _ sizes: (Decimal, Decimal), _ best: (String, String),
        _ walk: LivingMarket.Walk
    ) -> (bids: [BookRow], asks: [BookRow]) {
        let venues = Self.venues.filter { !market.missingDepth.contains($0) }
        func side(_ first: Double, _ size: Decimal, _ venue: String, _ step: Double, _ salt: UInt64) -> [BookRow] {
            (0..<10).map { index in
                let price = WireNumber.rounded(max(0.01, first + step * Double(index)))
                let cents = UInt64((price * 100).rounded())
                let shares = Decimal(100 * (1 + Int(WirePath.noise(UInt64(stock.id), cents, salt, walk.random % 4) * 12)))
                return BookRow(price, index == 0 ? size : shares, index == 0 ? venue : venues[Int((cents + salt) % UInt64(venues.count))])
            }
        }
        return (side(bid, sizes.0, best.0, -0.01, 0), side(ask, sizes.1, best.1, 0.01, 1))
    }

    // MARK: - What follows the stocks

    /// The indexes move with the funds that hold them, the volatility index against them.
    private func moveIndices() {
        for (symbol, fund) in [("SPX", "SPY"), ("NDX", "QQQ"), ("RUT", "IWM"), ("VIX", "SPY")] {
            guard let index = market.instrument(symbol), let leader = market.instrument(fund),
                  market.calendar.isOpen(index.hours, at: clock.now, regularOnly: false) else { continue }
            let change = leader.quote.last / leader.openingLast - 1
            let price = WireNumber.rounded(index.openingLast * (symbol == "VIX" ? max(0.3, 1 - 6 * change) : 1 + change))
            if price != index.quote.last { trade(conId: index.id, price: price, size: 0, venue: index.listing) }
        }
    }

    /// Options that somebody follows, each about every third second and only when its stock has moved: a new quote and new greeks, and
    /// now and then a trade.
    private func tellOptions() {
        let now = clock.now
        let second = Int(now.timeIntervalSince1970)
        var moved: [Int: Bool] = [:]
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) where (reqId + second) % 3 == 0 {
                guard let option = ([line.conId] + line.legs.map(\.conId)).lazy.compactMap({ self.market.instrument($0) }).first(where: { $0.option != nil }),
                      let stock = option.option?.underlying, market.calendar.isOpen(option.hours, at: now) else { continue }
                let key = stock * 3 + second % 3
                if moved[stock] == nil {
                    let price = market.instruments[stock]?.quote.last
                    moved[stock] = living?.toldOptions[key] != price
                    living?.toldOptions[key] = price
                }
                guard moved[stock] == true else { continue }
                if line.carriesOnlyStanding {
                    sendMarkAndShortable(reqId, line, to: id)
                } else {
                    let isTraded = line.legs.isEmpty && WirePath.noise(UInt64(option.id), UInt64(second)) < 0.12
                    sendQuote(reqId, line, to: id, parts: isTraded ? [.book, .model, .trade, .day] : [.book, .model])
                }
            }
            for (reqId, line) in (sessions[id]?.bars ?? [:]).sorted(by: { $0.key < $1.key }) where (reqId + second) % 5 == 0 {
                guard let option = market.instrument(line.conId, at: now), option.option != nil,
                      market.calendar.isOpen(option.hours, at: now) else { continue }
                extend(reqId, line, with: WirePrint(at: now, price: option.quote.last, size: 1, venue: "CBOE", conditions: ""), on: id)
            }
        }
    }

    // MARK: - What a person says to it

    /// No prices any more, or prices again: the market stands still, it does not catch up.
    public func setQuiet(_ isQuiet: Bool) {
        living?.isQuiet = isQuiet
        guard !isQuiet else { return }
        let now = clock.now
        for conId in living?.walks.keys.sorted() ?? [] {
            guard var walk = living?.walks[conId] else { continue }
            walk.last = now
            walk.next = now.addingTimeInterval(walk.number())
            living?.walks[conId] = walk
        }
    }

    /// A trade far away, from where the stock goes on. `false` when there is no such stock.
    public func jump(_ symbol: String, to price: Double) -> Bool {
        guard let stock = market.instrument(symbol), living?.walks[stock.id] != nil, price > 0 else { return false }
        living?.walks[stock.id]?.middle = price
        books[stock.id] = nil
        quote(symbol, bid: max(0.01, WireNumber.rounded(price - 0.01)), ask: WireNumber.rounded(price + 0.01))
        trade(symbol, price: price)
        return true
    }

    /// The farm for prices is gone (2103) or back (2104). A client that connects meanwhile hears the same.
    public func setPriceFarm(isConnected: Bool) {
        let old = isConnected ? 2_103 : 2_104
        for place in market.farmMessages.indices where market.farmMessages[place].code == old {
            let name = market.farmMessages[place].text.split(separator: ":").last.map(String.init) ?? "usfarm"
            let message = isConnected ? (2_104, "Market data farm connection is OK:\(name)") : (2_103, "Market data farm connection is broken:\(name)")
            market.farmMessages[place] = message
            notify(message.0, message.1)
        }
        isPriceFarmLost = !isConnected
        if isConnected {
            for place in quotesWithoutFarm.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                guard let line = sessions[place[0]]?.quotes[place[1]] else { continue }
                if !line.isDelayed {
                    let code = instrument(of: line)?.kind == .option ? Self.exchangesOfOptions : "9c0001"
                    send(WireMessage("TickReqParams", ["reqId": place[1], "minTick": "0.01", "bboExchange": code, "snapshotPermissions": 3]), to: place[0])
                }
                send(WireMessage("MarketDataType", ["reqId": place[1], "marketDataType": line.isDelayed ? 3 : 1]), to: place[0])
                sendQuote(place[1], line, to: place[0], parts: QuotePart.all)
            }
            quotesWithoutFarm = []
            flush()
        }
        setQuiet(!isConnected)
    }

    /// The farm for history is gone (2105) or back (2106). While it is gone every question for history fails.
    public func setHistoryFarm(isConnected: Bool) {
        isHistoryLost = !isConnected
        isHistoryMute = false
        let message = isConnected ? (2_106, "HMDS data farm connection is OK:ushmds") : (2_105, "HMDS data farm connection is broken:ushmds")
        for place in market.farmMessages.indices where [2_105, 2_106].contains(market.farmMessages[place].code) { market.farmMessages[place] = message }
        notify(message.0, message.1)
    }

    /// What 1102 and 1101 say of the farms; nothing where all are there, as an older Gateway.
    static func namesOfFarms(withoutHistory: Bool) -> String {
        guard withoutHistory else { return "" }
        return " The following farms are connected: usfarm.nj; hfarm; usopt; usfarm; apachmds; secdefhk. The following farms are not connected: ushmds."
    }

    /// Questions are answered again, and nobody is told.
    func answersHistoryAgain() { isHistoryMute = false }

    /// The farm of the history is away: each running series hears it (165) and stands still, and a client that connects is told 2105.
    func losesHistory() {
        isHistoryMute = true
        let broken = (2_105, "HMDS data farm connection is broken:ushmds")
        for place in market.farmMessages.indices where [2_105, 2_106].contains(market.farmMessages[place].code) { market.farmMessages[place] = broken }
        for id in sessions.keys.sorted() {
            for reqId in (sessions[id]?.bars ?? [:]).keys.sorted() {
                refuse(id, reqId, 165, "Historical Market Data Service query message:HMDS server disconnect occurred.  Attempting reconnection...")
            }
            sessions[id]?.bars = [:]
        }
    }

    /// The working order of this symbol that has the smallest number, an order of another program included.
    public func workingOrder(of symbol: String) -> WireBookedOrder? {
        book.working.filter { $0.contract.text("symbol") == symbol }.min { ($0.orderId ?? 0, $0.permId) < ($1.orderId ?? 0, $1.permId) }
    }

    // MARK: - What one can look at

    /// Whether a message places, changes, cancels or exercises, or changes the settings of the Gateway. A preview changes nothing.
    static func changes(_ message: WireMessage) -> Bool {
        switch message.name {
        case "PlaceOrderRequest": message.group("order")?.flag("whatIf") != true
        case "CancelOrderRequest", "GlobalCancelRequest", "ExerciseOptionsRequest", "UpdateConfigRequest": true
        default: false
        }
    }

    /// Each kind of message that came in, with its number, the ones that change something first.
    public var messageCounts: [(name: String, count: Int, isChange: Bool)] {
        var counts: [String: (count: Int, isChange: Bool)] = [:]
        for request in requests {
            let isChange = Self.changes(request.message)
            let name = request.message.name == "PlaceOrderRequest" && !isChange ? "PlaceOrderRequest (preview)" : request.message.name
            counts[name] = ((counts[name]?.count ?? 0) + 1, isChange)
        }
        return counts.map { ($0.key, $0.value.count, $0.value.isChange) }.sorted { ($0.isChange ? 0 : 1, $0.name) < ($1.isChange ? 0 : 1, $1.name) }
    }

    /// The most messages that came in within one second, a refused one included. IB takes fifty.
    public var mostMessagesInASecond: Int {
        var (most, first) = (0, 0)
        for (place, request) in requests.enumerated() {
            while request.at.timeIntervalSince(requests[first].at) >= 1 { first += 1 }
            most = max(most, place - first + 1)
        }
        return most
    }

    /// The rules of IB that were broken: too many messages in a second, too many lines, too many questions for history.
    public var brokenRules: [String] { told(living?.refusals.filter(\.isBrokenRule) ?? []) }

    /// Everything else that was refused. Some of it is right: a stock without permission, an option that does not exist.
    public var otherRefusals: [String] { told(living?.refusals.filter { !$0.isBrokenRule } ?? []) }

    private func told(_ refusals: [LivingMarket.Refusal]) -> [String] {
        refusals.map { refusal in
            let code = refusal.code == LivingMarket.searchTooSoon ? "-" : String(refusal.code)
            let asked = requests.last { ($0.message.integer("reqId") ?? $0.message.integer("orderId")) == refusal.request && $0.at <= refusal.at }
            return "\(WireTime.text(refusal.at, "HH:mm:ss", "US/Eastern")) \(code) \(refusal.text)" + (asked.map { " <- " + Self.words(for: $0.message) } ?? "")
        }
    }

    /// Enough of a request to find the place in Keel that made it.
    private static func words(for message: WireMessage) -> String {
        let contract = message.group("contract")
        let parts = [contract?.text("symbol"), contract?.integer("conId").map(String.init), contract?.text("exchange")]
            + ["endDateTime", "duration", "barSizeSetting", "whatToShow", "pattern"].map { message.text($0) }
        return ([message.name] + parts.compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " ")
    }
}
