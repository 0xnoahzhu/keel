import Foundation
import KeelDomain

/// The two scenarios the tests start from. Both are plain values: change what a test needs before giving them to `MockGateway`.
public enum WireScenarioBuilder {
    /// Friday, December 4 2026, 1:52 PM New York time: the day of Keel's design data, with the prices, positions, working orders
    /// and fills the simulated broker also has. `TestClock.canonicalNow` is its moment.
    public static func paperDay() -> WireScenario { paper }

    /// Tuesday, December 22 2026, 2:20 AM New York time: the night in which a real paper Gateway was asked. The hours, the price
    /// steps, the option groups and the two orders of that night come out as `GATEWAY-FACTS.md` records them; prices that are not
    /// recorded are made up.
    public static func recordedNight() -> WireScenario { night }

    /// Tuesday, December 22 2026, 9:40 PM New York time: the same Gateway after its upgrade, with weekends and with a stock that is
    /// not traded around the clock (`GATEWAY-FACTS.md`, "Upgrade to build 10.50.1l").
    public static func upgradedEvening() -> WireScenario { upgraded }

    // Building one computes a year of prices for each symbol, so each is built once.
    private static let paper = buildPaperDay()
    private static let night = buildRecordedNight()
    private static let upgraded = buildUpgradedEvening()

    private static func buildPaperDay() -> WireScenario {
        let day = TradeDate(year: 2026, month: 12, day: 4)
        // The design data has the 23-hour day on every day, also before it really began.
        let calendar = WireCalendar.usEquities(longDaysFrom: TradeDate(year: 2020, month: 1, day: 1))
        var scenario = WireScenario(moment: day.easternDate(minuteOfDay: 832), calendar: calendar, account: paperDayAccount)
        for row in core + others { scenario.add(row) }
        for row in indices { scenario.add(row) }
        scenario.finishBuilding()

        let held = WireInstrument.Option(underlying: 76_792_991, expiry: "20261218", strike: 340, isCall: false, volatility: 0)
        scenario.nameOption(767_929_910, held, price: 8.95, close: 8.85)
        scenario.positions = [
            WirePosition(conId: 4_815_747, quantity: 600, averageCost: 176.20),
            WirePosition(conId: 265_598, quantity: 300, averageCost: 214.50),
            WirePosition(conId: 272_093, quantity: 120, averageCost: 430.10),
            WirePosition(conId: 107_113_386, quantity: 40, averageCost: 588.00),
            WirePosition(conId: 756_733, quantity: 200, averageCost: 571.30),
            WirePosition(conId: 320_227_571, quantity: 100, averageCost: 498.00),
            WirePosition(conId: 4_391, quantity: 400, averageCost: 129.40),
            WirePosition(conId: 767_929_910, quantity: -2, averageCost: 980.00)
        ]
        scenario.book(4_021, "NVDA", "SELL", 600, "STP", stop: 172.00, tif: "GTC", status: "PreSubmitted", whyHeld: "trigger")
        scenario.book(4_188, "AMD", "BUY", 200, "LMT", limit: 134.00, tif: "GTC", outside: true, status: "Submitted")
        scenario.book(4_102, "AAPL", "SELL", 100, "LMT", limit: 238.00, tif: "GTC", status: "Submitted")
        scenario.book(4_191, "META", "BUY", 20, "LMT", limit: 596.00, tif: "DAY", status: "Submitted")
        scenario.book(4_152, "META", "BUY", 20, "LMT", limit: 590.00, tif: "DAY", cancelledAt: day.easternDate(minuteOfDay: 622))
        scenario.book(4_151, "NVDA", "SELL", 100, "LMT", limit: 195.00, tif: "GTC", cancelledAt: day.easternDate(minuteOfDay: 665))
        scenario.fill(3_903, "AMD", "BUY", 50, 138.90, "ARCA", at: day.easternDate(minuteOfDay: 375), commission: 0.35)
        scenario.fill(3_902, "NVDA", "BUY", 100, 181.20, "NASDAQ", at: day.easternDate(minuteOfDay: 581), commission: 0.50)
        scenario.fill(3_901, "AAPL", "SELL", 50, 222.80, "ARCA", at: day.easternDate(minuteOfDay: 768), commission: 2.40, realized: 412.60)
        addNews(to: &scenario, day: day)
        return scenario
    }

    private static func buildUpgradedEvening() -> WireScenario {
        buildRecordedNight(
            at: TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 1_300), weekendsFrom: TradeDate(year: 2026, month: 12, day: 18)
        )
    }

    private static func buildRecordedNight(
        at moment: Date = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 140), weekendsFrom: TradeDate? = nil
    ) -> WireScenario {
        var calendar = WireCalendar.usEquities(longDaysFrom: TradeDate(year: 2026, month: 12, day: 7))
        calendar.weekendsFrom = weekendsFrom
        let day = calendar.tradeDate(at: moment)
        var account = paperDayAccount
        account.money = [
            "NetLiquidation": 262_430.00, "EquityWithLoanValue": 262_430.00, "PreviousDayEquityWithLoanValue": 262_010.40,
            "TotalCashValue": 223_980.00, "SettledCash": 223_980.00, "AccruedCash": 214.06, "AccruedDividend": 0,
            "GrossPositionValue": 38_450.00, "InitMarginReq": 64_558.00, "MaintMarginReq": 64_558.00,
            "AvailableFunds": 197_872.00, "ExcessLiquidity": 197_872.00, "BuyingPower": 791_488.00, "SMA": 210_960.00,
            "LookAheadInitMarginReq": 64_558.00, "LookAheadMaintMarginReq": 64_558.00,
            "LookAheadAvailableFunds": 197_872.00, "LookAheadExcessLiquidity": 197_872.00,
            "PostExpirationMargin": 0, "PostExpirationExcess": 0
        ]
        account.plain["Leverage-S"] = "0.15"
        account.plain["Cushion"] = "1"
        for tag in account.plain.keys where tag.hasPrefix("DayTradesRemaining") { account.plain[tag] = nil }
        account.realizedToday = 0

        var scenario = WireScenario(moment: moment, calendar: calendar, account: account)
        for row in core + others { scenario.add(row) }
        if weekendsFrom != nil { scenario.add(overTheCounter) }
        for row in nightly { scenario.add(row) }
        for row in indices { scenario.add(row) }
        scenario.setLast("TSLA", 384.50, close: 381.12)
        scenario.finishBuilding()
        scenario.missingDepth = ["NYSE", "ARCA", "NASDAQ"]
        scenario.positions = [WirePosition(conId: 76_792_991, quantity: 100, averageCost: 370.538_703)]
        addNews(to: &scenario, day: day)
        return scenario
    }

    // MARK: - Instruments

    struct Row {
        let id: Int
        let symbol: String
        let name: String
        let last: Double
        /// Since the close before, in percent.
        let change: Double
        let volatility: Double
        let listing: String
        /// Shares a day, in millions.
        let volume: Double
        let industry: (String, String, String)
        let hours: WireHours
        var dividends = ""
        /// Millions of shares that can be borrowed, and the yearly fee in percent.
        var lendable = 20.0
        var fee = 0.25
        var isFund = false
        var isTradedEarly = true
    }

    private static let semiconductors = ("Technology", "Semiconductors", "Electronic Compo-Semicon")
    private static let internet = ("Communications", "Internet", "Internet Content-Entmnt")
    private static func fund(_ kind: String) -> (String, String, String) { ("Funds", "Equity Fund", kind) }

    private static let core: [Row] = [
        Row(id: 4_815_747, symbol: "NVDA", name: "NVIDIA CORP", last: 184.35, change: 3.34, volatility: 0.48, listing: "NASDAQ",
            volume: 182.4, industry: semiconductors, hours: .optionLong, dividends: "0.04,0.04,20270310,0.01", lendable: 68.4),
        Row(id: 265_598, symbol: "AAPL", name: "APPLE INC", last: 221.26, change: -2.14, volatility: 0.27, listing: "NASDAQ",
            volume: 54.2, industry: ("Technology", "Computers", "Computers"), hours: .optionLong,
            dividends: "1.04,1.06,20270208,0.26", lendable: 112.7),
        Row(id: 272_093, symbol: "MSFT", name: "MICROSOFT CORP", last: 451.55, change: 0.81, volatility: 0.24, listing: "NASDAQ",
            volume: 21.6, industry: ("Technology", "Software", "Applications Software"), hours: .optionLong,
            dividends: "3.40,3.64,20270218,0.91", lendable: 58.3),
        Row(id: 3_691_937, symbol: "AMZN", name: "AMAZON.COM INC", last: 217.61, change: 2.07, volatility: 0.33, listing: "NASDAQ",
            volume: 38.5, industry: ("Communications", "Internet", "E-Commerce/Products"), hours: .optionLong, lendable: 74.9),
        Row(id: 107_113_386, symbol: "META", name: "META PLATFORMS INC-CLASS A", last: 602.78, change: -0.84, volatility: 0.36,
            listing: "NASDAQ", volume: 13.4, industry: internet, hours: .optionLong, dividends: "2.10,2.10,20261214,0.525", lendable: 21.2),
        Row(id: 76_792_991, symbol: "TSLA", name: "TESLA INC", last: 346.77, change: -0.35, volatility: 0.46, listing: "NASDAQ",
            volume: 96.3, industry: ("Consumer, Cyclical", "Auto Manufacturers", "Auto-Cars/Light Trucks"), hours: .optionLong,
            lendable: 31.6, fee: 0.31),
        Row(id: 4_391, symbol: "AMD", name: "ADVANCED MICRO DEVICES", last: 141.12, change: 3.16, volatility: 0.52, listing: "NASDAQ",
            volume: 41.8, industry: semiconductors, hours: .optionLong, lendable: 39.5),
        Row(id: 756_733, symbol: "SPY", name: "SS SPDR S&P 500 ETF TRUST-US", last: 613.30, change: 1.12, volatility: 0.15, listing: "ARCA",
            volume: 62.1, industry: fund("Growth&Income-Large Cap"), hours: .optionLongFund,
            dividends: "7.38,7.52,20261218,1.97", lendable: 44.8, fee: 0.26, isFund: true),
        Row(id: 320_227_571, symbol: "QQQ", name: "INVESCO QQQ TRUST SERIES 1", last: 535.33, change: 1.46, volatility: 0.19,
            listing: "NASDAQ", volume: 39.4, industry: fund("Growth-Large Cap"), hours: .optionLongFund,
            dividends: "3.12,3.20,20261221,0.84", lendable: 27.3, fee: 0.27, isFund: true),
        Row(id: 313_130_367, symbol: "AVGO", name: "BROADCOM INC", last: 171.40, change: 1.92, volatility: 0.42, listing: "NASDAQ",
            volume: 24.7, industry: semiconductors, hours: .optionLong, dividends: "2.42,2.60,20261221,0.65", lendable: 18.9),
        Row(id: 6_223_250, symbol: "TSM", name: "TAIWAN SEMICONDUCTOR-SP ADR", last: 196.80, change: 2.41, volatility: 0.38, listing: "NYSE",
            volume: 14.1, industry: ("Technology", "Semiconductors", "Semicon Compo-Intg Circu"), hours: .optionLong,
            dividends: "3.34,3.60,20261210,0.84", lendable: 23.5),
        Row(id: 9_579_970, symbol: "IWM", name: "ISHARES RUSSELL 2000 ETF", last: 236.20, change: 0.88, volatility: 0.21, listing: "ARCA",
            volume: 28.6, industry: fund("Growth&Income-Small Cap"), hours: .optionLongFund,
            dividends: "2.48,2.52,20261216,0.71", lendable: 19.4, fee: 0.42, isFund: true),
        Row(id: 208_813_719, symbol: "GOOGL", name: "ALPHABET INC-CL A", last: 192.44, change: 1.12, volatility: 0.30, listing: "NASDAQ",
            volume: 27.9, industry: ("Communications", "Internet", "Web Portals/ISP"), hours: .optionLong,
            dividends: "0.84,0.84,20261207,0.21", lendable: 61.8),
        Row(id: 15_124_833, symbol: "NFLX", name: "NETFLIX INC", last: 928.10, change: -0.42, volatility: 0.34, listing: "NASDAQ",
            volume: 3.4, industry: internet, hours: .optionLong, lendable: 6.2),
        Row(id: 270_639, symbol: "INTC", name: "INTEL CORP", last: 24.18, change: 1.60, volatility: 0.44, listing: "NASDAQ",
            volume: 71.5, industry: semiconductors, hours: .optionLong, lendable: 86.1, fee: 0.28)
    ]

    /// One symbol for each other group of option hours, a share class, and one that is hard to borrow. The contract numbers of
    /// these are made up.
    private static let others: [Row] = [
        Row(id: 910_000_001, symbol: "KO", name: "COCA-COLA CO/THE", last: 71.24, change: 0.35, volatility: 0.16, listing: "NYSE", volume: 15.2,
            industry: ("Consumer, Non-cyclical", "Beverages", "Beverages-Non-alcoholic"), hours: .optionShort,
            dividends: "2.04,2.12,20270312,0.53"),
        Row(id: 910_000_002, symbol: "TLT", name: "ISHARES 20+ YEAR TREASURY BD", last: 91.48, change: 0.38, volatility: 0.15, listing: "NASDAQ",
            volume: 28.0, industry: ("Funds", "Debt Fund", "Government/Agency"), hours: .optionFund, isFund: true),
        Row(id: 910_000_003, symbol: "BRK B", name: "BERKSHIRE HATHAWAY INC-CL B", last: 481.30, change: 0.61, volatility: 0.18, listing: "NYSE",
            volume: 3.8, industry: ("Financial", "Insurance", "Reinsurance"), hours: .optionShort),
        Row(id: 910_000_004, symbol: "SMCI", name: "SUPER MICRO COMPUTER INC", last: 46.28, change: 7.82, volatility: 0.92, listing: "NASDAQ",
            volume: 38.0, industry: ("Technology", "Computers", "Computers-Integrated Sys"), hours: .optionShort, lendable: 0.4, fee: 6.8)
    ]

    /// A made-up OTC stock. The real ones trade from 8:00 AM to 4:00 PM; this one has the hours of the others.
    private static let overTheCounter = Row(
        id: 910_000_007, symbol: "OTCEX", name: "OVER THE COUNTER EXAMPLE", last: 12.40, change: 0.40, volatility: 0.35, listing: "PINK",
        volume: 0.2, industry: ("Industrial", "Miscellaneous", "Miscellaneous"), hours: .optionShort, isTradedEarly: false
    )

    /// The two symbols of the recorded real orders besides TSLA.
    private static let nightly: [Row] = [
        Row(id: 910_000_005, symbol: "ANT", name: "ANT", last: 145.55, change: 0.80, volatility: 0.40, listing: "NYSE", volume: 2.0,
            industry: ("Industrial", "Electronics", "Electronic Measur Instr"), hours: .optionShort),
        Row(id: 910_000_006, symbol: "VST", name: "VISTRA CORP", last: 146.02, change: -0.60, volatility: 0.45, listing: "NYSE", volume: 5.1,
            industry: ("Utilities", "Electric", "Independ Power Producer"), hours: .optionShort)
    ]

    private static let indices: [Row] = [
        Row(id: 416_904, symbol: "SPX", name: "S&P 500 Stock Index", last: 6_151.40, change: 1.12, volatility: 0.14, listing: "CBOE",
            volume: 0, industry: ("Indices", "Broad Range Equity Index", "*"), hours: .index),
        Row(id: 416_843, symbol: "NDX", name: "NASDAQ 100 Stock Index", last: 21_604.55, change: 1.46, volatility: 0.18, listing: "NASDAQ",
            volume: 0, industry: ("Indices", "Broad Range Equity Index", "*"), hours: .index),
        Row(id: 416_888, symbol: "RUT", name: "Russell 2000 Stock Index", last: 2_410.33, change: 0.88, volatility: 0.20, listing: "RUSSELL",
            volume: 0, industry: ("Indices", "Broad Range Equity Index", "*"), hours: .index),
        Row(id: 13_455_763, symbol: "VIX", name: "CBOE Volatility Index", last: 15.82, change: 3.10, volatility: 0.95, listing: "CBOE",
            volume: 0, industry: ("Indices", "Volatility Index", "*"), hours: .indexExtended)
    ]

    // MARK: - Account

    private static let paperDayAccount = WireAccount(
        money: [
            "NetLiquidation": 248_840.30, "EquityWithLoanValue": 248_840.50, "PreviousDayEquityWithLoanValue": 243_200.10,
            "TotalCashValue": -237_295.70, "SettledCash": -237_295.70, "AccruedCash": -42.38, "AccruedDividend": 42.18,
            "GrossPositionValue": 489_716.20, "InitMarginReq": 153_278.00, "MaintMarginReq": 126_782.00,
            "AvailableFunds": 95_562.50, "ExcessLiquidity": 122_059.00, "BuyingPower": 382_250.00, "SMA": 96_410.00,
            "LookAheadInitMarginReq": 168_410.00, "LookAheadMaintMarginReq": 131_940.00,
            "LookAheadAvailableFunds": 80_430.50, "LookAheadExcessLiquidity": 116_900.30,
            "PostExpirationMargin": 117_180.00, "PostExpirationExcess": 131_660.30
        ],
        plain: [
            "AccountType": "INDIVIDUAL", "AccountReady": "true", "Cushion": "0.490511", "Leverage-S": "1.97",
            "LookAheadNextChange": "1796418000", "DayTradesRemaining": "3", "DayTradesRemainingT+1": "3", "DayTradesRemainingT+2": "4",
            "DayTradesRemainingT+3": "4", "DayTradesRemainingT+4": "4", "SegmentTitle-S": "US Securities", "TradingType-S": "STKNOPT"
        ],
        otherCurrencies: ["EUR"],
        missingInSummary: ["Leverage", "DayTradesRemaining", "DayTradesRemainingT+1", "DayTradesRemainingT+2", "DayTradesRemainingT+3",
                           "DayTradesRemainingT+4", "PreviousEquityWithLoanValue", "PreviousDayEquityWithLoanValue"],
        realizedToday: 412.60
    )

    // MARK: - News

    private static func addNews(to scenario: inout WireScenario, day: TradeDate) {
        scenario.newsProviders = [
            ("BRFG", "Briefing.com General Market Columns"), ("BRFUPDN", "Briefing.com Analyst Actions"), ("DJNL", "Dow Jones Newsletters")
        ]
        let before = scenario.calendar.tradingDay(before: day)
        // Minute, provider, symbols, headline. The first ten are of today, the others of the trading day before.
        let rows: [(Int, String, [String], String)] = [
            (820, "BRFG", ["SPY", "QQQ"], "Midday: major indices hold their gains as the rally broadens"),
            (775, "DJNL", ["NVDA", "AMD", "AVGO", "TSM"], "Semiconductors lead the Nasdaq higher at midday"),
            (730, "BRFG", ["AAPL"], "Apple shares lag as the rest of large-cap technology advances"),
            (695, "DJNL", [], "Volatility index edges up even as stocks climb"),
            (665, "BRFG", ["IWM"], "Small caps join the advance; Russell 2000 up more than 1%"),
            (630, "DJNL", ["TLT"], "Long-dated Treasury ETF dips in early trade"),
            (602, "BRFUPDN", [], "Analyst actions: morning summary of rating and price-target changes"),
            (576, "BRFG", ["SPY", "QQQ"], "Opening bell: stocks open higher with technology out front"),
            (525, "BRFG", [], "Pre-market: index ETFs point to a firmer open"),
            (430, "DJNL", [], "Early pre-market: index ETFs trade higher after the overnight session"),
            (980, "BRFG", ["SPY", "QQQ"], "Closing summary: large caps end a quiet session slightly lower as small caps edge up"),
            (915, "DJNL", ["MSFT"], "Software shares slip into the close"),
            (810, "BRFG", ["NVDA", "AMD"], "Chip stocks mixed in afternoon trade as the Nasdaq slips"),
            (680, "DJNL", ["TSLA"], "Automakers mixed at midday; Tesla little changed"),
            (605, "BRFUPDN", [], "Analyst actions: mid-morning summary of rating changes"),
            (578, "BRFG", [], "Opening bell: a quiet start as traders wait for direction")
        ]
        for (index, row) in rows.enumerated() {
            let at = (index < 10 ? day : before).easternDate(minuteOfDay: row.0)
            guard at <= scenario.moment else { continue }
            // Some headlines come with a block of metadata in front, some without.
            let block = row.2.isEmpty ? "" : "{A:8000\(15 + index):L:en}\(index % 2 == 0 ? "!" : "")"
            scenario.headlines.append(WireHeadline(
                at: at, provider: row.1, article: "\(row.1)$\(String(format: "%08x", 0x1a2b_0000 + rows.count - index))",
                text: block + row.3, symbols: row.2,
                body: "<html><body><p>\(row.3).</p><p>Prices are those of the mock gateway's scenario.</p></body></html>"
            ))
        }
        scenario.bulletins = [
            WireBulletin(number: 1, kind: 1, text: "IB Gateway restarts every night at 11:45 PM ET", exchange: ""),
            WireBulletin(number: 2, kind: 1, text: "US stock markets close at 1:00 PM ET on Dec 24 and stay closed on Dec 25.", exchange: "NYSE")
        ]
    }
}

// MARK: - Building steps

extension WireScenario {
    /// Adds a stock, an ETF or an index with a quote that fits its price path, and its option chain.
    mutating func add(_ row: WireScenarioBuilder.Row) {
        let isIndex = row.hours == .index || row.hours == .indexExtended
        let close = WireNumber.rounded(row.last / (1 + row.change / 100))
        let quote = WireQuote(
            last: row.last, lastVenue: isIndex ? row.listing : "NASDAQ", lastAt: moment, bid: isIndex ? nil : WireNumber.rounded(row.last - 0.01),
            ask: isIndex ? nil : WireNumber.rounded(row.last + 0.01), open: row.last, high: row.last, low: row.last, close: close,
            volume: 0, trades: 0
        )
        var instrument = WireInstrument(
            id: row.id, symbol: row.symbol, kind: isIndex ? .index : .stock, name: row.name, listing: row.listing,
            tradingClass: row.listing == "NASDAQ" && !isIndex ? "NMS" : row.symbol, hours: isIndex ? row.hours : .stock,
            access: isIndex ? .delayed : .live, quote: quote
        )
        instrument.isFund = row.isFund
        instrument.isTradedEarly = row.isTradedEarly
        (instrument.industry, instrument.category, instrument.subcategory) = row.industry
        instrument.averageVolume = row.volume * 1_000_000
        instrument.impliedVolatility = row.volatility
        instrument.historicalVolatility = WireNumber.rounded(row.volatility * 0.92, 4)
        instrument.dividends = row.dividends
        instrument.shortableShares = Int(row.lendable * 1_000_000)
        instrument.shortable = row.lendable >= 1 ? 3.0 : 2.0
        instrument.borrowFee = row.fee / 100
        if row.symbol == "AAPL" { instrument.firstTrade = "19801212-14:30:00" }
        instruments[row.id] = instrument
        guard !isIndex else { return }
        chains.append(WireChain.listed(
            for: instrument, hours: row.hours, firstNumber: 800_000_000 + chains.count * 100_000, from: calendar.tradeDate(at: moment), in: calendar
        ))
    }

    /// Adds a stock that the scenario does not have. Its numbers are made up from these few.
    public mutating func addStock(_ symbol: String, id: Int, last: Double, change: Double = 0, volatility: Double = 0.3, listing: String = "NASDAQ") {
        add(WireScenarioBuilder.Row(
            id: id, symbol: symbol, name: symbol, last: last, change: change, volatility: volatility, listing: listing, volume: 5,
            industry: ("Industrial", "Machinery-Diversified", "Machinery-General Indust"), hours: .optionShort
        ))
        settle(id)
    }

    /// Changes the price at the scenario's moment, before the gateway starts.
    public mutating func setLast(_ symbol: String, _ last: Double, close: Double? = nil) {
        guard var instrument = instrument(symbol) else { return }
        instrument.quote.last = last
        instrument.openingLast = last
        if let close { instrument.quote.close = close }
        if instrument.kind != .index {
            instrument.quote.bid = WireNumber.rounded(last - 0.01)
            instrument.quote.ask = WireNumber.rounded(last + 0.01)
        }
        instruments[instrument.id] = instrument
        settle(instrument.id)
    }

    /// Open, high, low and volume of the day and the range of the year, from the price path.
    private mutating func settle(_ id: Int) {
        guard var instrument = instruments[id] else { return }
        let path = WireHistory(market: self, now: moment).path(of: instrument)
        let days = path.days(252)
        guard let today = days.last else { return }
        let whole = path.whole(of: today, spans: calendar.sessions(of: instrument.hours, on: today.date))
        // Before the bell the day's figures are those of the night.
        let shown = path.whole(of: today, spans: calendar.sessions(of: instrument.hours, on: today.date, regularOnly: true)) ?? whole
        instrument.quote.open = shown?.open ?? instrument.quote.last
        instrument.quote.high = max(instrument.quote.last, shown?.high ?? 0)
        instrument.quote.low = min(instrument.quote.last, shown?.low ?? .infinity)
        instrument.quote.volume = Decimal(whole?.volume ?? 0)
        instrument.quote.trades = whole?.trades ?? 0
        instrument.high52 = max(instrument.quote.high, days.map(\.close).max() ?? 0)
        instrument.low52 = min(instrument.quote.low, days.map(\.close).min() ?? 0)
        instruments[id] = instrument
    }

    /// Everything that depends on all instruments: day figures, scans, search rows, settings, farm messages.
    mutating func finishBuilding() {
        for id in instruments.keys.sorted() { settle(id) }
        let stocks = instruments.values.filter { $0.kind == .stock }.sorted { $0.symbol < $1.symbol }
        func ranked(_ value: (WireInstrument) -> Double) -> [String] {
            stocks.sorted { value($0) > value($1) }.map(\.symbol)
        }
        func change(_ instrument: WireInstrument) -> Double { instrument.quote.last / instrument.quote.close - 1 }
        let volume = { (instrument: WireInstrument) in NSDecimalNumber(decimal: instrument.quote.volume).doubleValue }
        scans = [
            "TOP_PERC_GAIN": ranked(change).filter { instrument($0).map(change) ?? 0 > 0 },
            "TOP_PERC_LOSE": ranked { -change($0) }.filter { instrument($0).map(change) ?? 0 < 0 },
            "MOST_ACTIVE": ranked(volume),
            "HOT_BY_VOLUME": ranked { volume($0) / max(1, $0.averageVolume) },
            "TOP_OPEN_PERC_GAIN": ranked { $0.quote.last / $0.quote.open - 1 },
            "HIGH_OPT_IMP_VOLAT": ranked(\.impliedVolatility)
        ]
        otherSearchRows = Self.recordedSearchRows
        settings = Self.gatewaySettings
        farmMessages = [
            (2119, "Market data farm is connecting:usfarm"),
            (2104, "Market data farm connection is OK:usfarm.nj"),
            (2104, "Market data farm connection is OK:usopt"),
            (2104, "Market data farm connection is OK:usfarm"),
            (2107, "HMDS data farm connection is inactive but should be available upon demand.ushmds"),
            (2106, "HMDS data farm connection is OK:ushmds"),
            (2158, "Sec-def data farm connection is OK:secdefil")
        ]
    }

    /// The kinds of rows a real search mixed in on Dec 22 2026: other kinds, prediction markets, bonds without a symbol, funds,
    /// other countries, delisted stocks.
    private static var recordedSearchRows: [WireMessage] {
        func row(
            _ id: Int, _ symbol: String, _ kind: String, _ exchange: String, _ currency: String, _ name: String
        ) -> WireMessage {
            WireMessage("ContractDescription", [
                "contract": WireMessage("Contract", [
                    "conId": id, "symbol": symbol, "secType": kind, "primaryExch": exchange, "currency": currency, "description": name
                ]),
                "derivativeSecTypes": [String]()
            ])
        }
        return [
            row(920_000_001, "AAPL", "STK", "MEXI", "MXN", "APPLE INC"),
            row(920_000_002, "APC", "STK", "IBIS", "EUR", "APPLE INC"),
            row(920_000_003, "", "BOND", "", "USD", "APPLE INC"),
            row(920_000_004, "AAPLU", "FUND", "FUNDSERV", "USD", "APPLE YIELD FUND"),
            row(920_000_005, "TSLAQ4", "IND", "KALSHI", "USD", "TESLA DELIVERIES Q4"),
            row(920_000_006, "TSLADEL", "IND", "FORECASTX", "USD", "TESLA DELIVERIES ABOVE 500K"),
            row(920_000_007, "BRKU", "STK", "NASDAQ", "USD", "DIREXION DAILY BRKB BULL 2X"),
            row(920_000_008, "BRKD", "STK", "NASDAQ", "USD", "DIREXION DAILY BRKB BEAR 1X"),
            row(920_000_009, "BRK A", "STK", "VALUE", "USD", "BERKSHIRE HATHAWAY INC-CL A OLD")
        ]
    }

    /// The parts of the settings that a real Gateway answered with.
    private static var gatewaySettings: WireMessage {
        WireMessage("ConfigResponse", [
            "lockAndExit": WireMessage("LockAndExitConfig", [
                "autoLogoffTime": "11:45", "autoLogoffPeriod": "PM", "autoLogoffType": "restart"
            ]),
            "api": WireMessage("ApiConfig", [
                "precautions": WireMessage("ApiPrecautionsConfig", ["bypassOrderPrecautions": true, "bypassRedirectOrderWarning": true]),
                "settings": WireMessage("ApiSettingsConfig", [
                    "readOnlyApi": false, "downloadOpenOrdersOnConnection": true, "prepareDailyPnL": true,
                    "exposeTradingScheduleToApi": true, "rejectMessagesAboveMaxRate": true, "maintainAndResubmitOrdersOnReconnect": true
                ])
            ]),
            "orders": WireMessage("OrdersConfig", [
                "smartRouting": WireMessage("OrdersSmartRoutingConfig", ["seekPriceImprovement": true, "doNotRouteToDarkPools": false])
            ])
        ])
    }

    /// Gives an option a contract number of its own and the prices the scenario wants; its volatility follows from them.
    public mutating func nameOption(_ id: Int, _ terms: WireInstrument.Option, price: Double, close: Double) {
        guard let underlying = instruments[terms.underlying], let place = chains.firstIndex(where: { $0.underlying == terms.underlying })
        else { return }
        var terms = terms
        terms.volatility = WireOptionMath.volatility(
            price: price, spot: underlying.quote.last, strike: terms.strike, isCall: terms.isCall, years: years(until: terms.expiry, from: moment)
        ) ?? underlying.impliedVolatility
        var quote = underlying.quote
        quote.last = price
        quote.close = close
        var option = WireInstrument(
            id: id, symbol: underlying.symbol, kind: .option, name: underlying.name, listing: "", tradingClass: chains[place].tradingClass,
            hours: chains[place].hours, access: underlying.access, option: terms, quote: quote
        )
        option.impliedVolatility = terms.volatility
        option.historicalVolatility = underlying.historicalVolatility
        chains[place].ownNumbers[option.localSymbol] = id
        instruments[id] = option
    }

    /// Lists one expiration in steps of a dollar, as IB lists the busy ones: a hundred strikes and more.
    public mutating func listEveryDollar(of symbol: String, on expiry: String, _ strikes: ClosedRange<Int>) {
        guard let underlying = instrument(symbol), let place = chains.firstIndex(where: { $0.underlying == underlying.id }) else { return }
        chains[place].strikes[expiry] = strikes.map(Double.init)
    }

    // MARK: - Orders and fills of the day

    /// Books a working order, or with `cancelledAt` one that a person cancelled.
    public mutating func book(
        _ orderId: Int, clientId: Int? = nil, _ symbol: String, _ action: String, _ quantity: Decimal, _ type: String,
        limit: Double? = nil, stop: Double? = nil, tif: String, outside: Bool = false, status: String = "Cancelled", whyHeld: String = "",
        cancelledAt: Date? = nil
    ) {
        guard let instrument = instrument(symbol) else { return }
        let client = clientId ?? self.clientId
        var booked = WireBookedOrder(
            permId: Int64(100_000 + orderId), clientId: client, orderId: orderId, conId: instrument.id, contract: instrument.contract(),
            order: WireMessage("Order", [
                "clientId": client, "orderId": orderId, "permId": 100_000 + orderId, "account": accountId, "action": action,
                "totalQuantity": quantity, "orderType": type, "tif": tif, "outsideRth": outside ? true : nil,
                "lmtPrice": limit ?? stop.map { WireNumber.rounded($0 - 0.05) }, "auxPrice": stop,
                "trailStopPrice": (limit ?? stop).map { WireNumber.rounded($0 + (action == "BUY" ? 1 : -1)) }
            ]),
            status: status
        )
        booked.whyHeld = whyHeld
        if let cancelledAt {
            booked.completedAt = cancelledAt
            booked.completedStatus = "Cancelled by Trader"
            finishedOrders.append(booked)
        } else {
            workingOrders.append(booked)
        }
    }

    /// Books a whole order that was filled at once: its execution, its commission and the finished order.
    public mutating func fill(
        _ orderId: Int, clientId: Int? = nil, _ symbol: String, _ action: String, _ shares: Decimal, _ price: Double, _ venue: String,
        at: Date, commission: Double, realized: Double? = nil
    ) {
        guard let instrument = instrument(symbol) else { return }
        let client = clientId ?? self.clientId
        fills.append(WireFill(
            execution: "0000e0d5.\(WireTime.text(at, "yyMMdd", "US/Eastern")).\(orderId).01", at: at, permId: Int64(100_000 + orderId),
            clientId: client, orderId: orderId, conId: instrument.id, contract: instrument.contract(exchange: venue), isBuy: action == "BUY",
            shares: shares, price: price, venue: venue, cumulative: shares, averagePrice: price, commission: commission, realized: realized
        ))
        var booked = WireBookedOrder(
            permId: Int64(100_000 + orderId), clientId: client, orderId: orderId, conId: instrument.id, contract: instrument.contract(),
            order: WireMessage("Order", [
                "clientId": client, "orderId": orderId, "permId": 100_000 + orderId, "account": accountId, "action": action,
                "totalQuantity": shares, "orderType": "LMT", "lmtPrice": price, "tif": "DAY", "outsideRth": true
            ]),
            status: "Filled"
        )
        booked.filled = shares
        booked.averagePrice = price
        booked.lastPrice = price
        booked.completedAt = at
        booked.completedStatus = "Filled Size: \(WireNumber.text(shares))"
        booked.commission = commission
        finishedOrders.append(booked)
    }
}

extension WireChain {
    /// A chain with 22 expirations: eight weeks, the third Fridays of a year and three later ones. Near dates have few and narrow
    /// strikes, far ones many and wide, so the union a Gateway sends holds strikes that a single date does not have.
    static func listed(
        for underlying: WireInstrument, hours: WireHours, firstNumber: Int, from day: TradeDate, in calendar: WireCalendar
    ) -> WireChain {
        func moved(_ friday: TradeDate) -> String {
            // A Friday that is a holiday moves the last trade to the Thursday before.
            (calendar.isTradingDay(friday) ? friday : calendar.tradingDay(before: friday)).yyyymmdd
        }
        func thirdFriday(_ year: Int, _ month: Int) -> TradeDate {
            var candidate = TradeDate(year: year, month: month, day: 15)
            while candidate.weekday != .friday { candidate = candidate.addingCalendarDays(1) }
            return candidate
        }
        let last = underlying.quote.last
        let step = OptionChain.defaultStrikeStep(forSpot: last)
        let middle = (last / step).rounded()
        func strikes(_ range: ClosedRange<Double>, _ width: Double) -> [Double] {
            stride(from: (range.lowerBound / width).rounded(.up), through: (range.upperBound / width).rounded(.down), by: 1)
                .map { WireNumber.rounded($0 * width) }.filter { $0 > 0 }
        }
        var result: [String: [Double]] = [:]
        var friday = day
        while friday.weekday != .friday { friday = friday.addingCalendarDays(1) }
        for week in 0..<8 {
            result[moved(friday.addingCalendarDays(7 * week))] = strikes((middle - 20) * step...(middle + 20) * step, step)
        }
        let months = (0..<14).map { (year: day.year + (day.month - 1 + $0) / 12, month: (day.month - 1 + $0) % 12 + 1) }
        for (index, month) in months.enumerated() where result.count < 19 || index < 3 {
            let date = thirdFriday(month.year, month.month)
            if date >= day { result[moved(date)] = strikes(last * 0.4...last * 2.2, step) }
        }
        for far in [thirdFriday(day.year + 2, 1), thirdFriday(day.year + 2, 6), thirdFriday(day.year + 2, 12)] {
            result[moved(far)] = strikes(last * 0.1...last * 3, step * 4)
        }
        return WireChain(underlying: underlying.id, tradingClass: underlying.symbol, hours: hours, strikes: result, firstNumber: firstNumber)
    }
}
