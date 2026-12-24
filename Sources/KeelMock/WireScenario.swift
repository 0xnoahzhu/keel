import Foundation
import KeelDomain

/// The quote of an instrument as the mock gateway keeps it. A missing side is written as IB does: price -1 with size 0.
public struct WireQuote: Sendable, Hashable {
    public var last: Double
    public var lastSize: Decimal = 100
    /// Where the last trade was, by name (`NASDAQ`).
    public var lastVenue = "NASDAQ"
    public var lastAt: Date
    public var bid: Double?
    public var bidSize: Decimal = 300
    public var ask: Double?
    public var askSize: Decimal = 400
    public var bidVenue = "NASDAQ"
    public var askVenue = "ARCA"
    public var open: Double
    public var high: Double
    public var low: Double
    /// The close of the trading day before.
    public var close: Double
    public var volume: Decimal
    public var trades: Int
    public var isHalted = false

    /// What a position in this instrument is worth.
    public var mark: Double {
        guard let bid, let ask else { return last }
        return min(max(last, bid), ask)
    }
}

/// One trade after the scenario's moment.
public struct WirePrint: Sendable, Hashable {
    public var at: Date
    public var price: Double
    public var size: Decimal
    public var venue: String
    public var conditions: String
    /// An average price or a late report goes over the tape and into the volume, and is no last price.
    public var countsAsLast = true
}

/// An instrument the scenario knows: a US stock, an ETF, an index or an option.
public struct WireInstrument: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable { case stock = "STK", index = "IND", option = "OPT" }

    /// What a request for live data gets.
    public enum Access: Sendable, Hashable {
        case live
        /// 10168 until the client asks for delayed data, then delayed ticks with the note 10167.
        case delayed
        /// 354, whatever the client asks for.
        case none
    }

    public struct Option: Sendable, Hashable {
        public var underlying: Int
        /// The last trade date (`20261218`).
        public var expiry: String
        public var strike: Double
        public var isCall: Bool
        public var volatility: Double
        /// The shares behind one contract; not 100 for one that a split or a merger adjusted.
        public var multiplier = 100.0
    }

    public var id: Int
    public var symbol: String
    public var kind: Kind
    public var name: String
    /// The exchange an instrument is listed on.
    public var listing: String
    public var tradingClass: String
    public var hours: WireHours
    public var access: Access = .live
    /// Whether IB trades it in the Early hour and at weekends. OTC stocks have no contract on `EARLY`.
    public var isTradedEarly = true
    public var isFund = false
    public var industry = ""
    public var category = ""
    public var subcategory = ""
    public var option: Option?
    public var quote: WireQuote
    /// The last price at the scenario's moment. The price path runs to it; `quote.last` follows the trades a test makes.
    public var openingLast: Double
    public var averageVolume = 0.0
    public var impliedVolatility = 0.3
    public var historicalVolatility = 0.28
    /// Whether IB has a volatility for its options: without it tick 24 and the figures of the option model do not come.
    public var hasImpliedVolatility = true
    public var low52 = 0.0
    public var high52 = 0.0
    /// IB's level: above 2.5 at least 1,000 shares can be borrowed.
    public var shortable = 3.0
    public var shortableShares = 0
    /// A fraction of a year: 0.0025 is 0.25 %.
    public var borrowFee = 0.0025
    /// Past year, next year, date and amount of the next one, as IB writes it: `0.83,0.92,20130219,0.23`.
    public var dividends = ""
    /// The figures of an auction in progress (`A92`). Nobody has recorded one yet: without them only two zeros go out.
    public var auction: WireAuction?
    /// The value of what a fund holds. Not recorded either; `nil` sends nothing.
    public var indicativeValue: Double?
    /// The next earnings, as the scanner knows them.
    public var earningsAt: Date?
    public var firstTrade = "19990122-14:30:00"
    /// Reasons why the account may not trade this, as pairs of number and text.
    public var ineligibility: [String: String] = [:]
    /// Trades since the scenario's moment, oldest first.
    public var prints: [WirePrint] = []

    public init(
        id: Int, symbol: String, kind: Kind, name: String, listing: String, tradingClass: String, hours: WireHours,
        access: Access = .live, option: Option? = nil, quote: WireQuote
    ) {
        self.id = id
        self.symbol = symbol
        self.kind = kind
        self.name = name
        self.listing = listing
        self.tradingClass = tradingClass
        self.hours = hours
        self.access = access
        self.option = option
        self.quote = quote
        openingLast = quote.last
    }

    public var priceStep: Double { 0.01 }

    /// Half of the distance between bid and ask, a cent at least.
    var halfSpread: Double {
        guard let bid = quote.bid, let ask = quote.ask else { return 0.01 }
        return max(0.01, WireNumber.rounded((ask - bid) / 2))
    }

    /// Every place a request may name for it.
    public var venues: [String] {
        switch kind {
        case .stock where !isTradedEarly: ["SMART", "PINK"]
        case .stock: ["SMART", "AMEX", "NYSE", "CBOE", "ARCA", "ISLAND", "NASDAQ", "BATS", "BYX", "IEX", "EDGEA", "MEMX", "IBKRATS", "EARLY", "OVERNIGHT"]
        case .option: ["SMART", "AMEX", "CBOE", "CBOE2", "PHLX", "ISE", "BOX", "NASDAQOM", "BATS", "MIAX"]
        case .index: [listing]
        }
    }

    /// The contract as the Gateway writes it. The exchange depends on the message: `SMART` in orders, the listing in positions.
    public func contract(exchange: String = "SMART", withListing: Bool = true) -> WireMessage {
        var contract = WireMessage("Contract", [
            "conId": id, "symbol": symbol, "secType": kind.rawValue, "currency": "USD",
            "localSymbol": localSymbol, "tradingClass": tradingClass
        ])
        if !exchange.isEmpty { contract.set("exchange", exchange) }
        if withListing, kind == .stock { contract.set("primaryExch", listing) }
        if let option {
            contract.set("lastTradeDateOrContractMonth", option.expiry)
            contract.set("strike", option.strike)
            contract.set("right", option.isCall ? "C" : "P")
            contract.set("multiplier", option.multiplier)
        }
        return contract
    }

    public var localSymbol: String {
        guard let option else { return symbol }
        let root = tradingClass.padding(toLength: 6, withPad: " ", startingAt: 0)
        let strike = String(format: "%08d", Int((option.strike * 1_000).rounded()))
        return "\(root)\(option.expiry.dropFirst(2))\(option.isCall ? "C" : "P")\(strike)"
    }
}

/// The options of one underlying: which strikes exist for which last trade date.
public struct WireChain: Sendable, Hashable {
    public var underlying: Int
    public var tradingClass: String
    public var hours: WireHours
    /// Strikes by last trade date. The list a Gateway sends is the union of all of them.
    public var strikes: [String: [Double]]
    /// The first contract number; the others follow in the order of date, strike and right.
    public var firstNumber: Int
    /// Contract numbers that do not follow the order, by local symbol.
    public var ownNumbers: [String: Int] = [:]
    /// The volatility of a last trade date that has one of its own, as the week of the earnings has.
    public var volatility: [String: Double] = [:]

    public var expirations: [String] { strikes.keys.sorted() }
}

public struct WirePosition: Sendable, Hashable {
    public var conId: Int
    public var quantity: Decimal
    /// Per share, or per contract for an option (its multiplier included), with the commission in it.
    public var averageCost: Double

    public init(conId: Int, quantity: Decimal, averageCost: Double) {
        self.conId = conId
        self.quantity = quantity
        self.averageCost = averageCost
    }
}

public struct WireHeadline: Sendable, Hashable {
    public var at: Date
    public var provider: String
    public var article: String
    /// As the Gateway sends it, the block of metadata in front included.
    public var text: String
    public var symbols: [String]
    public var body: String
    /// 0 for text or HTML, 1 for a PDF as Base64.
    public var articleType: Int

    public init(
        at: Date, provider: String, article: String, text: String, symbols: [String], body: String, articleType: Int = 0
    ) {
        self.at = at
        self.provider = provider
        self.article = article
        self.text = text
        self.symbols = symbols
        self.body = body
        self.articleType = articleType
    }
}

public struct WireBulletin: Sendable, Hashable {
    public var number: Int
    /// 1 a bulletin, 2 an exchange not available, 3 available again.
    public var kind: Int
    public var text: String
    public var exchange: String

    public init(number: Int, kind: Int = 1, text: String, exchange: String) {
        self.number = number
        self.kind = kind
        self.text = text
        self.exchange = exchange
    }
}

/// Ticks 34, 35, 36 and 61.
public struct WireAuction: Sendable, Hashable {
    public var shares: Decimal
    public var price: Double?
    public var imbalance: Decimal
    public var regulatoryImbalance: Decimal?

    public init(shares: Decimal, price: Double? = nil, imbalance: Decimal = 0, regulatoryImbalance: Decimal? = nil) {
        (self.shares, self.price, self.imbalance, self.regulatoryImbalance) = (shares, price, imbalance, regulatoryImbalance)
    }
}

/// The figures of the account, by IB's names.
public struct WireAccount: Sendable, Hashable {
    /// In US dollars, by tag (`NetLiquidation`).
    public var money: [String: Double]
    /// Figures that are no money, as text (`AccountType`, `Leverage-S`, `Cushion`).
    public var plain: [String: String]
    /// Currencies other than the US dollar that the account values also have rows for. Their amounts are zero.
    public var otherCurrencies: [String]
    /// Tags a request for the account summary gets no answer to.
    public var missingInSummary: Set<String>
    public var realizedToday: Double
    /// The currency the account is kept in: that of `money`, and what `BASE` stands for.
    public var currency = "USD"

    public init(
        money: [String: Double], plain: [String: String], otherCurrencies: [String] = [], missingInSummary: Set<String> = [],
        realizedToday: Double = 0
    ) {
        self.money = money
        self.plain = plain
        self.otherCurrencies = otherCurrencies
        self.missingInSummary = missingInSummary
        self.realizedToday = realizedToday
    }
}

/// Everything the mock gateway knows when it starts. Change what a test needs before giving it to `MockGateway`.
public struct WireScenario: Sendable {
    /// How the Gateway answers orders and previews where a real one gave more than one answer, or where a test wants the other one.
    public struct OrderAnswers: Sendable, Hashable {
        /// 10378 for `includeEarly`, as the live account answered on Dec 8 2026. The paper Gateway of Dec 22 accepts it.
        public var refusesEarlyAndDay = false
        /// 360 for the preview of a combination, as IB's page on what-if says. The paper Gateway of Dec 22 gave its margin.
        public var refusesPreviewOfCombinations = false
        /// Orders that can execute are filled at once at the bid or ask.
        public var fillsMarketableOrders = true
        /// 10329 for an order to an exchange other than SMART and EARLY, as long as the bypass is off in the Gateway.
        public var refusesDirectRouting = false
    }

    /// The moment the prices, orders and fills belong to. Start the test clock here.
    public var moment: Date
    public var calendar: WireCalendar
    /// The price each underlying had when its options were open last, noted by the living market.
    var optionSpots: [Int: Double] = [:]
    public var accountId = "DU0000000"
    /// Further accounts of the same sign-in, with their cash and nothing else in them.
    public var cashAccounts: [(number: String, cash: Double)] = []

    /// The figures of such an account that are no money: they are its own, not those of the first one.
    func plainOfCashAccount() -> [String: String] {
        var plain = account.plain
        plain["Cushion"] = "1"
        plain["Leverage-S"] = "0.00"
        // The count of day trades is one of a margin account.
        for tag in plain.keys where tag.hasPrefix("DayTradesRemaining") { plain[tag] = nil }
        return plain
    }

    public var clientId = 0
    public var nextOrderId = 5_000
    public var instruments: [Int: WireInstrument] = [:]
    public var chains: [WireChain] = []
    public var positions: [WirePosition] = []
    public var account: WireAccount
    public var workingOrders: [WireBookedOrder] = []
    public var finishedOrders: [WireBookedOrder] = []
    public var fills: [WireFill] = []
    public var newsProviders: [(code: String, name: String)] = []
    public var headlines: [WireHeadline] = []
    public var bulletins: [WireBulletin] = []
    /// Symbols by scan code, best first.
    public var scans: [String: [String]] = [:]
    /// Rows a symbol search mixes in besides the instruments above: other kinds, other countries, delisted ones.
    public var otherSearchRows: [WireMessage] = []
    /// Exchanges whose depth the account has no subscription for: notice 2152 names them.
    public var missingDepth: [String] = []
    /// The Gateway does not know the ticks of a fund's value (577 and 623) and refuses the whole line, as it does with every tick it does not know.
    public var refusesFundValueTicks = false
    /// The answer to a `ConfigRequest`, without its request number.
    public var settings = WireMessage("ConfigResponse")
    public var answers = OrderAnswers()
    /// Code and text of the farm messages of a handshake, in order.
    public var farmMessages: [(code: Int, text: String)] = []
    /// Whether an option was traded whenever its stock was: then its bars go on behind `moment` like those of the stock (A77).
    public var optionsTradeWithTheirStock = false

    public init(moment: Date, calendar: WireCalendar, account: WireAccount) {
        self.moment = moment
        self.calendar = calendar
        self.account = account
    }

    // MARK: - Finding instruments

    /// The stock, ETF or index with this symbol.
    public func instrument(_ symbol: String) -> WireInstrument? {
        instruments.values.first { $0.symbol == symbol && $0.kind != .option }
    }

    func chain(ofUnderlying conId: Int) -> WireChain? {
        chains.first { $0.underlying == conId }
    }

    /// One option of a chain, or `nil` when the chain has no such strike on that date. Its price follows its underlying.
    public func option(_ symbol: String, _ expiry: String, _ strike: Double, isCall: Bool, at now: Date? = nil) -> WireInstrument? {
        guard let underlying = instrument(symbol), let chain = chain(ofUnderlying: underlying.id),
              let strikes = chain.strikes[expiry], let place = strikes.firstIndex(of: strike),
              let date = chain.expirations.firstIndex(of: expiry) else { return nil }
        let number = chain.firstNumber + date * 2_000 + place * 2 + (isCall ? 0 : 1)
        return option(number, of: underlying, in: chain, expiry, strike, isCall, now ?? moment)
    }

    /// The instrument with this contract number, an option of a chain included.
    public func instrument(_ conId: Int, at now: Date? = nil) -> WireInstrument? {
        if let known = instruments[conId] {
            guard let option = known.option, let underlying = instruments[option.underlying] else { return known }
            return priced(known, option, underlying, now ?? moment)
        }
        for chain in chains where (chain.firstNumber..<chain.firstNumber + 100_000).contains(conId) {
            let offset = conId - chain.firstNumber
            let expirations = chain.expirations
            guard let underlying = instruments[chain.underlying], offset / 2_000 < expirations.count else { return nil }
            let expiry = expirations[offset / 2_000]
            guard let strikes = chain.strikes[expiry], offset % 2_000 / 2 < strikes.count else { return nil }
            return option(conId, of: underlying, in: chain, expiry, strikes[offset % 2_000 / 2], offset % 2 == 0, now ?? moment)
        }
        return nil
    }

    private func option(
        _ number: Int, of underlying: WireInstrument, in chain: WireChain, _ expiry: String, _ strike: Double, _ isCall: Bool, _ now: Date
    ) -> WireInstrument {
        // A smile: options away from the price cost a little more volatility.
        // While options do not trade it stands still with their quote.
        let spot = calendar.isOpen(chain.hours, at: now) ? underlying.quote.last : optionSpots[underlying.id] ?? underlying.quote.last
        let away = log(strike / spot)
        let volatility = WireNumber.rounded((chain.volatility[expiry] ?? underlying.impliedVolatility) * (1 + 0.6 * away * away - 0.12 * away), 4)
        let terms = WireInstrument.Option(
            underlying: underlying.id, expiry: expiry, strike: strike, isCall: isCall, volatility: volatility
        )
        var instrument = WireInstrument(
            id: number, symbol: underlying.symbol, kind: .option, name: underlying.name, listing: "", tradingClass: chain.tradingClass,
            hours: chain.hours, access: underlying.access, option: terms, quote: underlying.quote
        )
        if let own = chain.ownNumbers[instrument.localSymbol] {
            instrument.id = own
            if let known = instruments[own], let terms = known.option { return priced(known, terms, underlying, now) }
        }
        instrument.impliedVolatility = volatility
        instrument.historicalVolatility = underlying.historicalVolatility
        return priced(instrument, terms, underlying, now)
    }

    /// The option's quote from the price its underlying has now.
    private func priced(
        _ instrument: WireInstrument, _ option: WireInstrument.Option, _ underlying: WireInstrument, _ now: Date
    ) -> WireInstrument {
        var result = instrument
        let (years, spot) = standing(option, hours: instrument.hours, at: now)
        func price(_ spot: Double) -> Double {
            WireOptionMath.figures(
                spot: spot, strike: option.strike, isCall: option.isCall, years: years, volatility: option.volatility
            ).price
        }
        let middle = max(0.01, WireNumber.rounded(price(spot), 2))
        let half = max(0.01, WireNumber.rounded(middle * 0.006, 2))
        // An option the scenario names keeps the close it was given.
        let before = instruments[instrument.id] != nil
            ? instrument.quote.close : max(0.01, WireNumber.rounded(price(underlying.quote.close), 2))
        let near = max(0, 1 - abs(log(option.strike / spot)) * 6)
        result.openingLast = max(0.01, WireNumber.rounded(price(underlying.openingLast), 2))
        result.quote = WireQuote(
            last: middle, lastSize: 2, lastVenue: "CBOE", lastAt: min(underlying.quote.lastAt, calendar.lastOpen(instrument.hours, at: now)),
            bid: middle - half >= 0.01 ? WireNumber.rounded(middle - half, 2) : nil, bidSize: 24,
            ask: WireNumber.rounded(middle + half, 2), askSize: 31, bidVenue: "CBOE", askVenue: "AMEX",
            open: before, high: max(before, middle), low: min(before, middle), close: before,
            volume: Decimal(Int(near * 4_200) + 12), trades: Int(near * 600) + 3
        )
        return result
    }

    /// Years until 4:00 PM of an option's last trade date, 1:00 PM on a half day.
    func years(until expiry: String, from now: Date) -> Double {
        guard let day = TradeDate(yyyymmdd: expiry) else { return 0 }
        let close = calendar.halfDays.contains(day) ? 780 : 960
        return max(0, day.easternDate(minuteOfDay: close).timeIntervalSince(now) / (365 * 86_400))
    }

    /// What an option is priced from: the time left and the price of its underlying, both of its last open moment while it does not trade.
    /// So its quote stands still at the weekend although the stock goes on (A104).
    func standing(_ option: WireInstrument.Option, hours: WireHours, at now: Date) -> (years: Double, spot: Double) {
        let last = instruments[option.underlying]?.quote.last ?? option.strike
        let open = calendar.lastOpen(hours, at: now)
        // Without a price noted while options were open there is none to stand still at.
        guard open < now, let spot = optionSpots[option.underlying] else { return (years(until: option.expiry, from: now), last) }
        return (years(until: option.expiry, from: open), spot)
    }

    public enum Lookup: Sendable {
        case found([WireInstrument])
        case refused(code: Int, text: String)
    }

    static let unknownContract = "No security definition has been found for the request"

    /// What a Gateway makes of the contract in a request. A contract number wins over everything else in it.
    func find(_ contract: WireMessage, serverVersion: Int, at now: Date) -> Lookup {
        let venue = contract.text("exchange")
        let nothing = Lookup.refused(code: 200, text: Self.unknownContract)
        if venue == "EARLY", serverVersion < 228 { return nothing }
        if let number = contract.integer("conId"), number > 0 {
            guard let one = instrument(number, at: now), venue.isEmpty || one.venues.contains(venue) else { return nothing }
            return .found([one])
        }
        let symbol = contract.text("symbol").uppercased()
        let currency = contract.text("currency")
        guard currency.isEmpty || currency == "USD", let main = instrument(symbol) else { return nothing }
        if contract.text("secType") == "OPT" {
            let found = options(of: main, matching: contract, at: now)
            return found.isEmpty ? nothing : .found(found)
        }
        guard contract.text("secType") == main.kind.rawValue, venue.isEmpty || main.venues.contains(venue) else { return nothing }
        return .found([main])
    }

    private func options(of main: WireInstrument, matching contract: WireMessage, at now: Date) -> [WireInstrument] {
        guard let chain = chain(ofUnderlying: main.id) else { return [] }
        let wanted = contract.text("lastTradeDateOrContractMonth")
        let strike = contract.real("strike") ?? 0
        let right = contract.text("right").prefix(1)
        let wantedClass = contract.text("tradingClass")
        let adjusted = instruments.values.filter { one in
            guard let option = one.option, option.underlying == main.id, one.tradingClass != chain.tradingClass else { return false }
            return option.expiry.hasPrefix(wanted) && (strike == 0 || option.strike == strike)
                && (right.isEmpty || right == (option.isCall ? "C" : "P")) && (wantedClass.isEmpty || wantedClass == one.tradingClass)
        }.sorted { $0.id < $1.id }
        guard wantedClass.isEmpty || wantedClass == chain.tradingClass else { return adjusted }
        return adjusted + chain.expirations.filter { $0.hasPrefix(wanted) }.flatMap { expiry in
            (chain.strikes[expiry] ?? []).filter { strike == 0 || $0 == strike }.flatMap { strike in
                [true, false].filter { right.isEmpty || right == ($0 ? "C" : "P") }.compactMap {
                    option(main.symbol, expiry, strike, isCall: $0, at: now)
                }
            }
        }
    }
}
