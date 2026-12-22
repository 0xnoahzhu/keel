import Foundation
import KeelDomain
import Synchronization

// MARK: - Canonical Dataset Value Types

/// Complete US instrument entry in the deterministic `KeelSimulate` universe (`DATA-KIT.md` + `KD-FIX.md` + `LOCK-SYMBOLS.md`).
public struct CanonicalInstrument: Sendable, Hashable, Codable, Identifiable {
    public let symbol: String
    public let name: String
    public let kind: AssetKind
    public let conId: Int
    public let primaryExchange: String
    public let last: Double
    public let changePercent: Double
    public let previousClose: Double
    public let beta: Double?
    public let impliedVolatility: Double
    public let strikeStep: Double?
    public let averageVolume: Int
    public let industry: String
    public let category: String
    public let subcategory: String
    public let dividend: DividendInfo?
    public let earnings: EarningsEstimate?
    public let shortableShares: Int?
    public let shortableLevel: Double?
    public let borrowFeeRate: Double?
    public let proxyETFSymbol: String?
    public let feedKind: MarketDataFeedKind
    public let isCoreSymbol: Bool
    public let isDataKitUniverseSymbol: Bool
    public let isLockBuiltInSymbol: Bool
    public let isLockSearchSymbol: Bool
    public let ineligibilityReasons: [String]

    public var id: String { symbol }
}

/// Lock-screen candle scale and live-last-bar anchor for one of the 35 `LOCK-SYMBOLS.md` US stocks/ETFs (`lock.js` `SC`).
public struct CanonicalLockScreenScale: Sendable, Hashable, Codable, Identifiable {
    public let symbol: String
    public let visibleLow: Double
    public let visibleHigh: Double
    public let lastBarOpen: Double
    public let lastBarHigh: Double
    public let lastBarLow: Double
    public let lastBarClose: Double

    public var id: String { symbol }
}

/// One cell of the read-only Market Strip (`SPX`, `NDX`, `RUT`, `VIX`, switching to `SPY`, `QQQ`, `IWM` ETF proxies outside regular hours; `KD.strip`).
public struct CanonicalStripCell: Sendable, Hashable, Codable, Identifiable {
    public let symbol: String
    public let baseSymbol: String
    public let name: String
    public let last: Double
    public let change: Double
    public let changePercent: Double
    public let decimals: Int
    public let isInverse: Bool
    public let session: SessionKind
    public let isClosed: Bool
    public let proxyForSymbol: String?
    public let tickDirection: Int

    public var id: String { baseSymbol }
}

/// Canonical cancelled-order history entry across trade dates (`KD.CANCELLED`).
public struct CanonicalCancelledOrder: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let orderId: Int
    public let dayOffset: Int
    public let tradeDayOffset: Int
    public let minuteET: Int
    public let timestamp: Date
    public let contract: Contract
    public let side: OrderSide
    public let orderType: String
    public let limitPrice: Double?
    public let auxPrice: Double?
    public let quantity: Int
    public let tif: TimeInForce
    public let reason: String
    public let source: DataSourceTag
}

/// Historical replay account point (`KD.accountAt`).
public struct CanonicalReplayAccountPoint: Sendable, Hashable, Codable {
    public let dayOffset: Int
    public let minuteET: Int
    public let tradeDayOffset: Int
    public let timestamp: Date
    public let netLiquidation: Double
    public let dayPnL: Double
    public let realizedPnL: Double
    public let isTradingDay: Bool
}

/// One session descriptor inside `CanonicalTradeDayInfo` (`KD.dayInfo(offset).sessions`).
public struct CanonicalTradeDaySession: Sendable, Hashable, Codable {
    public let session: SessionKind
    public let label: String
    public let startDayOffset: Int
    public let startMinuteET: Int
    public let endDayOffset: Int
    public let endMinuteET: Int
    public let timeRangeText: String
    public let durationHours: Double
}

/// Summary metadata for a single trade date (`KD.dayInfo`).
public struct CanonicalTradeDayInfo: Sendable, Hashable, Codable {
    public let offset: Int
    public let tradeDate: TradeDate
    public let label: String
    public let shortLabel: String
    public let isTradingDay: Bool
    public let isHalfDay: Bool
    public let holidayName: String?
    public let closeMinuteET: Int?
    public let dayPnL: Double?
    public let fillsCount: Int
    public let eventsCount: Int
    public let source: DataSourceTag
    public let startsAt: EasternWallTime?
    public let startsLabel: String?
    public let sessions: [CanonicalTradeDaySession]
}

/// One day cell in the monthly replay P&L calendar (`KD.calendar`).
public struct CanonicalCalendarDayCell: Sendable, Hashable, Codable {
    public let dayOfMonth: Int
    public let dayOffset: Int
    public let tradeDate: TradeDate
    public let isTradingDay: Bool
    public let isHalfDay: Bool
    public let holidayName: String?
    public let dayPnL: Double?
    public let isInDisplayedMonth: Bool
}

/// Event kind on the 24-hour Day Replay timeline bar (`KD.events`).
public enum CanonicalTimelineEventKind: String, Sendable, Hashable, Codable, CaseIterable {
    case fill
    case order
    case cancel
    case alert
    case connection
    case news
}

/// Pin event on the 24-hour Day Replay timeline bar (`KD.events`).
public struct CanonicalTimelineEvent: Sendable, Hashable, Codable, Identifiable {
    public let dayOffset: Int
    public let minuteET: Int
    public let timestamp: Date
    public let kind: CanonicalTimelineEventKind
    public let symbol: String?
    public let text: String
    public let referenceId: String

    public var id: String { "\(kind.rawValue)-\(referenceId)-\(dayOffset)-\(minuteET)" }
}

// MARK: - CanonicalMarket (`DATA-KIT` v1.1 + `KD-FIX.md` + `LOCK-SYMBOLS.md`)

/// Deterministic port of `keel-data.js` (`DATA-KIT` v1.1 + `r13/KD-FIX.md`) and `locklist.js` (`r13/LOCK-SYMBOLS.md`) at `Fri Dec 4 2026, 1:52 PM ET` for account `DU0000000` (`RULES.md` Rule 11).
public enum CanonicalMarket: Sendable {
    // MARK: - Canonical Time & Account Constants

    public static let version: String = "1.1"
    public static let accountId: String = AccountFigures.defaultMockAccountId // "DU0000000"
    public static let accountMode: AccountMode = .paper
    public static let canonicalTradeDate: TradeDate = .canonicalMockToday // Fri, Dec 4 2026
    public static let canonicalDayOffset: Int = 0
    public static let canonicalMinuteET: Int = 832 // 1:52 PM ET
    public static let accountAsOfMinuteET: Int = 830 // 1:50 PM ET
    public static let accountAsOfLabel: String = "1:50 PM"
    public static let canonicalNetLiquidation: Double = 248_840.30
    public static let canonicalDayPnL: Double = 5_640.20

    public static var canonicalTimestamp: Date {
        BarGenerator.easternTimestamp(dayOffset: canonicalDayOffset, minuteET: canonicalMinuteET)
    }

    public static var accountAsOfTimestamp: Date {
        BarGenerator.easternTimestamp(dayOffset: canonicalDayOffset, minuteET: accountAsOfMinuteET)
    }

    public static let alertProvenanceNote: String =
        "Keel watches this while it is open. To act while Keel is closed, make it an order at IB with a price condition."

    // MARK: - Raw Instrument Table (44 `KD.UNIVERSE` + 5 `LOCK-SYMBOLS` Extra Stocks = 49 US Instruments)

    internal struct RawInstrumentSpec: Sendable {
        let symbol: String
        let name: String
        let kind: AssetKind
        let conId: Int
        let primaryExchange: String
        let last: Double
        let chgPercent: Double
        let prevClose: Double
        let beta: Double?
        let iv: Double
        let decimals: Int
        let minTick: Double
        let averageVolume: Int
        let industry: String
        let category: String
        let subcategory: String
        let dividend: DividendInfo?
        let earnings: EarningsEstimate?
        let shortableShares: Int?
        let shortableLevel: Double?
        let feeRate: Double?
        let proxySymbol: String?
        let meanReverting: Bool
        let feedKind: MarketDataFeedKind
        let isCore: Bool
        let isDataKitUniverse: Bool
        let isLockBuiltIn: Bool
        let isLockCatalog: Bool
        let ineligibilityReasons: [String]
    }

    /// The 15 core `DATA-KIT` US stocks and ETFs (`KD.ROWS`).
    public static let coreSymbols: [String] = [
        "NVDA", "AAPL", "MSFT", "AMZN", "META",
        "TSLA", "AMD", "SPY", "QQQ", "AVGO",
        "TSM", "IWM", "GOOGL", "NFLX", "INTC"
    ]

    /// The 25 wider `DATA-KIT` US stocks and ETFs (`KD.UNI`).
    public static let widerDataKitSymbols: [String] = [
        "MU", "QCOM", "ARM", "SMCI", "MRVL",
        "PLTR", "COIN", "COST", "RIVN", "SOFI",
        "ORCL", "CRM", "UBER", "DIS", "JPM",
        "BAC", "XOM", "F", "NIO", "PFE",
        "DIA", "GLD", "SOXL", "SMH", "TLT"
    ]

    /// All 40 tradable US stocks and ETFs in `KD.STOCKS`.
    public static let dataKitStockAndETFSymbols: [String] = coreSymbols + widerDataKitSymbols

    /// The 4 read-only US market indices (`KD.INDS`, `FEATURE-SPEC.md` §9.1).
    public static let indexSymbols: [String] = ["SPX", "NDX", "RUT", "VIX"]

    /// All 44 symbols of `KD.UNIVERSE` in canonical order (`15` core + `25` wider + `4` indices).
    public static let dataKitUniverseSymbols: [String] = dataKitStockAndETFSymbols + indexSymbols

    /// The 9 immutable built-in Lock Screen US stocks (`LOCK-SYMBOLS.md`, `ANSWERS.md` Q3, `locklist.js` `BUILT`).
    public static let lockBuiltInSymbols: [String] = [
        "AAPL", "AMZN", "AVGO", "GOOGL", "META", "MSFT", "NVDA", "TSLA", "TSM"
    ]

    /// Default user-added Lock Screen symbols in the mockup (`locklist.js` `MINE0`).
    public static let lockDefaultUserSymbols: [String] = ["AMD", "SPY"]

    /// The 26 addable US stocks and ETFs in the Lock Screen search catalog (`locklist.js` `CAT`).
    public static let lockAddableSymbols: [String] = [
        "AMD", "ARM", "BAC", "BRK B", "COST", "CRM", "DIA", "DIS", "INTC", "IWM",
        "JPM", "LLY", "MRVL", "MU", "NFLX", "ORCL", "PFE", "PLD", "PLTR", "QCOM",
        "QQQ", "SPY", "UBER", "V", "WMT", "XOM"
    ]

    /// All 35 US stocks and ETFs in the Lock Screen stock catalog (`9` built-in + `26` addable; `LOCK-SYMBOLS.md` §4).
    public static let lockSearchSymbols: [String] = lockBuiltInSymbols + lockAddableSymbols

    /// The 5 US stocks present in `LOCK-SYMBOLS.md` outside the original 44-symbol `KD.UNIVERSE`.
    public static let lockExtraStockSymbols: [String] = ["BRK B", "LLY", "PLD", "V", "WMT"]

    /// Complete 49-instrument US symbol list (`44` `KD.UNIVERSE` + `5` extra lock-search stocks).
    public static let allSymbols: [String] = dataKitUniverseSymbols + lockExtraStockSymbols

    /// The four option trading-hours classifications recorded on the paper Gateway (`GATEWAY-FACTS.md` §Hours "Which options trade when", `PLAN.md` T23 §7).
    public enum CanonicalOptionSessionGroup: String, Sendable, Hashable, Codable, CaseIterable {
        /// `7:30–9:25 AM` and `9:30 AM–4:15 PM` ET, regular session until `4:00 PM` ET (`19` stocks).
        case extendedRegular400
        /// `7:30–9:25 AM` and `9:30 AM–4:15 PM` ET, regular session until `4:15 PM` ET (`SPY`, `QQQ`, `IWM`, `GLD`).
        case extendedRegular415
        /// `9:30 AM–4:15 PM` ET only, all of it regular (`DIA`, `SOXL`, `SMH`, `TLT`).
        case regularOnly415
        /// `9:30 AM–4:00 PM` ET only (explicitly listed Group-4 underlyings plus any symbol not in Groups 1–3).
        case regularOnly400

        public var hasExtendedSession: Bool {
            self == .extendedRegular400 || self == .extendedRegular415
        }
    }

    /// Group 1: `7:30–9:25 AM` and `9:30 AM–4:15 PM` ET, regular session until `4:00 PM` ET (`GATEWAY-FACTS.md` §Hours).
    public static let extendedRegular400OptionUnderlyings: Set<String> = [
        "NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "AVGO", "TSM", "GOOGL",
        "NFLX", "INTC", "MU", "MRVL", "PLTR", "ORCL", "BAC", "F", "PFE"
    ]

    /// Group 2: `7:30–9:25 AM` and `9:30 AM–4:15 PM` ET, regular session until `4:15 PM` ET (`GATEWAY-FACTS.md` §Hours).
    public static let extendedRegular415OptionUnderlyings: Set<String> = [
        "SPY", "QQQ", "IWM", "GLD"
    ]

    /// Group 3: `9:30 AM–4:15 PM` ET only, all of it regular (`GATEWAY-FACTS.md` §Hours).
    public static let regular415OnlyOptionUnderlyings: Set<String> = [
        "DIA", "SOXL", "SMH", "TLT"
    ]

    /// Group 4 explicitly listed underlyings: `9:30 AM–4:00 PM` ET only (`GATEWAY-FACTS.md` §Hours; unlisted symbols also fall back to this group).
    public static let listedRegular400OnlyOptionUnderlyings: Set<String> = [
        "QCOM", "ARM", "SMCI", "COIN", "COST", "RIVN", "SOFI", "CRM",
        "UBER", "DIS", "JPM", "XOM", "NIO", "ANT", "KO", "VST"
    ]

    /// All underlyings whose listed US options carry the extended option session (Groups 1 and 2, `7:30–9:25 AM` and `9:30 AM–4:15 PM` ET).
    public static let extendedSessionOptionUnderlyings: Set<String> =
        extendedRegular400OptionUnderlyings.union(extendedRegular415OptionUnderlyings)

    /// Classifies `rawSymbol` into one of the four `GATEWAY-FACTS.md` option session groups (defaulting any unlisted symbol to `9:30 AM–4:00 PM` `.regularOnly400`).
    public static func optionSessionGroup(underlying rawSymbol: String) -> CanonicalOptionSessionGroup {
        let normalizedOpt: String? = Contract.isAlreadyNormalizedUSSymbol(rawSymbol)
            ? rawSymbol
            : (try? Contract.normalizeUSSymbol(rawSymbol))
        guard let normalized = normalizedOpt else {
            return .regularOnly400
        }
        if extendedRegular400OptionUnderlyings.contains(normalized) {
            return .extendedRegular400
        }
        if extendedRegular415OptionUnderlyings.contains(normalized) {
            return .extendedRegular415
        }
        if regular415OnlyOptionUnderlyings.contains(normalized) {
            return .regularOnly415
        }
        return .regularOnly400
    }

    /// Returns `true` when options on `rawSymbol` carry the extended option session (Groups 1 and 2), and `false` for Groups 3 and 4.
    public static func optionHasExtendedSession(underlying rawSymbol: String) -> Bool {
        optionSessionGroup(underlying: rawSymbol).hasExtendedSession
    }

    /// Builds IB-format `tradingHours` and `liquidHours` schedule strings for options on `rawSymbol` starting from `anchorDate` (`GATEWAY-FACTS.md` §Hours, `PLAN.md` T23 §7).
    public static func optionScheduleStrings(
        underlying rawSymbol: String,
        anchorDate: TradeDate = canonicalTradeDate,
        tradingDaysCount: Int = 5
    ) -> (tradingHours: String, liquidHours: String) {
        let group = optionSessionGroup(underlying: rawSymbol)

        var tradingEntries: [String] = []
        var liquidEntries: [String] = []
        var cursorOffset = anchorDate.mockDayOffset
        var collected = 0
        var scanned = 0
        while collected < max(1, tradingDaysCount) && scanned < 21 {
            let td = TradeDate(mockDayOffset: cursorOffset)
            let dStr = td.yyyymmdd
            if BarGenerator.isTradingDay(dayOffset: cursorOffset) {
                let isHalf = BarGenerator.isHalfDay(dayOffset: cursorOffset)
                switch group {
                case .extendedRegular400:
                    let extCloseHHMM = isHalf ? "1315" : "1615"
                    let liqCloseHHMM = isHalf ? "1300" : "1600"
                    tradingEntries.append("\(dStr):0730-\(dStr):0925")
                    tradingEntries.append("\(dStr):0930-\(dStr):\(extCloseHHMM)")
                    liquidEntries.append("\(dStr):0930-\(dStr):\(liqCloseHHMM)")
                case .extendedRegular415:
                    let extCloseHHMM = isHalf ? "1315" : "1615"
                    let liqCloseHHMM = isHalf ? "1300" : "1615"
                    tradingEntries.append("\(dStr):0730-\(dStr):0925")
                    tradingEntries.append("\(dStr):0930-\(dStr):\(extCloseHHMM)")
                    liquidEntries.append("\(dStr):0930-\(dStr):\(liqCloseHHMM)")
                case .regularOnly415:
                    let regCloseHHMM = isHalf ? "1300" : "1615"
                    tradingEntries.append("\(dStr):0930-\(dStr):\(regCloseHHMM)")
                    liquidEntries.append("\(dStr):0930-\(dStr):\(regCloseHHMM)")
                case .regularOnly400:
                    let regCloseHHMM = isHalf ? "1300" : "1600"
                    tradingEntries.append("\(dStr):0930-\(dStr):\(regCloseHHMM)")
                    liquidEntries.append("\(dStr):0930-\(dStr):\(regCloseHHMM)")
                }
                collected += 1
            } else if td.weekday.isWeekday {
                tradingEntries.append("\(dStr):CLOSED")
                liquidEntries.append("\(dStr):CLOSED")
            }
            cursorOffset += 1
            scanned += 1
        }
        return (
            tradingHours: tradingEntries.joined(separator: ";"),
            liquidHours: liquidEntries.joined(separator: ";")
        )
    }

    /// Builds a simulated US option `Contract` populated with its underlying's paper-Gateway `tradingHours` and `liquidHours`.
    public static func optionContract(
        underlying: String,
        expiry: String,
        strike: Double,
        right: OptionRight,
        multiplier: Int = 100,
        conId: Int? = nil,
        exchange: String = "SMART",
        tradingClass: String? = nil,
        minTick: Double = 0.01
    ) throws(DomainScopeError) -> Contract {
        let hours = optionScheduleStrings(underlying: underlying)
        return try Contract.option(
            underlying: underlying,
            expiry: expiry,
            strike: strike,
            right: right,
            multiplier: multiplier,
            conId: conId,
            exchange: exchange,
            tradingClass: tradingClass,
            minTick: minTick,
            tradingHours: hours.tradingHours,
            liquidHours: hours.liquidHours
        )
    }

    private static let equityTradingHoursText =
        "Mon\u{2013}Fri ET \u{00B7} Early 8:00\u{2013}9:00 PM the evening before (Sunday from 6:00 PM) \u{00B7} overnight 9:00 PM\u{2013}4:00 AM \u{00B7} pre-market 4:00\u{2013}9:30 AM \u{00B7} regular 9:30 AM\u{2013}4:00 PM \u{00B7} after-hours 4:00\u{2013}8:00 PM"

    private static let indexTradingHoursText =
        "Mon\u{2013}Fri ET \u{00B7} regular 9:30 AM\u{2013}4:00 PM (an index is calculated in regular hours only)"

    private static let defaultStockOrderTypes: [String] = [
        "LMT", "MKT", "MTL", "MIDPRICE", "STP", "STP LMT",
        "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "MIT", "LIT",
        "MOC", "LOC", "REL", "SNAP MID", "SNAP MKT"
    ]

    internal static let rawSpecsBySymbol: [String: RawInstrumentSpec] = {
        let explicitEarnings: [String: (year: Int, month: Int, day: Int, beforeOpen: Bool)] = [
            "AVGO": (2026, 12, 10, false),
            "TSM": (2027, 1, 14, true),
            "NFLX": (2027, 1, 19, false),
            "TSLA": (2027, 1, 20, false),
            "MSFT": (2027, 1, 26, false),
            "META": (2027, 1, 27, false),
            "AAPL": (2027, 1, 28, false),
            "INTC": (2027, 1, 28, false),
            "AMD": (2027, 2, 2, false),
            "GOOGL": (2027, 2, 2, false),
            "AMZN": (2027, 2, 4, false),
            "NVDA": (2027, 2, 24, false)
        ]

        func dateString(forOffset d: Int) -> String {
            let td = TradeDate(mockDayOffset: d)
            return "\(td.shortLabel) \(td.year)"
        }

        func makeEarnings(symbol: String) -> EarningsEstimate {
            var d: Int
            let beforeOpen: Bool
            if let pinned = explicitEarnings[symbol] {
                d = TradeDate(year: pinned.year, month: pinned.month, day: pinned.day).mockDayOffset
                beforeOpen = pinned.beforeOpen
            } else {
                let h = KDMath.seedOf(symbol)
                let a = TradeDate(year: 2027, month: 1, day: 12).mockDayOffset
                let b = TradeDate(year: 2027, month: 2, day: 26).mockDayOffset
                d = a + Int(floor(KDMath.hs(h, 7) * Double(b - a + 1)))
                beforeOpen = KDMath.hs(h, 8) < 0.4
            }
            while !BarGenerator.isTradingDay(dayOffset: d) {
                d += 1
            }
            let td = TradeDate(mockDayOffset: d)
            return EarningsEstimate(
                tradeDate: td,
                dateLabel: "\(td.shortLabel) \(td.year)",
                shortLabel: td.shortLabel,
                daysToEarnings: d,
                timing: beforeOpen ? .beforeOpen : .afterClose,
                isEstimated: true
            )
        }

        let builtSet = Set(lockBuiltInSymbols)
        let lockSet = Set(lockSearchSymbols)
        var map: [String: RawInstrumentSpec] = [:]

        struct CoreRow {
            let sym: String
            let name: String
            let last: Double
            let chg: Double
            let beta: Double
            let iv: Double
            let kind: AssetKind
            let exch: String
            let conId: Int
            let ind: (String, String, String)
            let avgVol: Int
            let div: DividendInfo?
            let shortShares: Int
            let fee: Double
        }

        let semi = ("Technology", "Semiconductors", "Electronic Compo-Semicon")
        let fund = ("Funds", "Equity Fund")
        let coreRows: [CoreRow] = [
            CoreRow(sym: "NVDA", name: "NVIDIA Corp", last: 184.35, chg: 3.34, beta: 1.72, iv: 0.48, kind: .stock, exch: "NASDAQ", conId: 4_815_747, ind: semi, avgVol: 182_400_000, div: DividendInfo(trailingTwelveMonths: 0.04, nextTwelveMonths: 0.04, nextExDate: "Mar 10 2027", nextAmount: 0.01), shortShares: 68_400_000, fee: 0.25),
            CoreRow(sym: "AAPL", name: "Apple Inc", last: 221.26, chg: -2.14, beta: 1.12, iv: 0.27, kind: .stock, exch: "NASDAQ", conId: 265_598, ind: ("Technology", "Computers", "Computers"), avgVol: 54_200_000, div: DividendInfo(trailingTwelveMonths: 1.04, nextTwelveMonths: 1.06, nextExDate: "Feb 8 2027", nextAmount: 0.26), shortShares: 112_700_000, fee: 0.25),
            CoreRow(sym: "MSFT", name: "Microsoft Corp", last: 451.55, chg: 0.81, beta: 0.94, iv: 0.24, kind: .stock, exch: "NASDAQ", conId: 272_093, ind: ("Technology", "Software", "Applications Software"), avgVol: 21_600_000, div: DividendInfo(trailingTwelveMonths: 3.40, nextTwelveMonths: 3.64, nextExDate: "Feb 18 2027", nextAmount: 0.91), shortShares: 58_300_000, fee: 0.25),
            CoreRow(sym: "AMZN", name: "Amazon.com Inc", last: 217.61, chg: 2.07, beta: 1.21, iv: 0.33, kind: .stock, exch: "NASDAQ", conId: 3_691_937, ind: ("Communications", "Internet", "E-Commerce/Products"), avgVol: 38_500_000, div: nil, shortShares: 74_900_000, fee: 0.25),
            CoreRow(sym: "META", name: "Meta Platforms Inc", last: 602.78, chg: -0.84, beta: 1.28, iv: 0.36, kind: .stock, exch: "NASDAQ", conId: 107_113_386, ind: ("Communications", "Internet", "Internet Content-Entmnt"), avgVol: 13_400_000, div: DividendInfo(trailingTwelveMonths: 2.10, nextTwelveMonths: 2.10, nextExDate: "Dec 14 2026", nextAmount: 0.525), shortShares: 21_200_000, fee: 0.25),
            CoreRow(sym: "TSLA", name: "Tesla Inc", last: 346.77, chg: -0.35, beta: 2.05, iv: 0.46, kind: .stock, exch: "NASDAQ", conId: 76_792_991, ind: ("Consumer, Cyclical", "Auto Manufacturers", "Auto-Cars/Light Trucks"), avgVol: 96_300_000, div: nil, shortShares: 31_600_000, fee: 0.31),
            CoreRow(sym: "AMD", name: "Advanced Micro Devices", last: 141.12, chg: 3.16, beta: 1.85, iv: 0.52, kind: .stock, exch: "NASDAQ", conId: 4_391, ind: semi, avgVol: 41_800_000, div: nil, shortShares: 39_500_000, fee: 0.25),
            CoreRow(sym: "SPY", name: "SPDR S&P 500 ETF Trust", last: 613.30, chg: 1.12, beta: 1.00, iv: 0.15, kind: .etf, exch: "ARCA", conId: 756_733, ind: (fund.0, fund.1, "Growth&Income-Large Cap"), avgVol: 62_100_000, div: DividendInfo(trailingTwelveMonths: 7.38, nextTwelveMonths: 7.52, nextExDate: "Dec 18 2026", nextAmount: 1.97), shortShares: 44_800_000, fee: 0.26),
            CoreRow(sym: "QQQ", name: "Invesco QQQ Trust", last: 535.33, chg: 1.46, beta: 1.14, iv: 0.19, kind: .etf, exch: "NASDAQ", conId: 320_227_571, ind: (fund.0, fund.1, "Growth-Large Cap"), avgVol: 39_400_000, div: DividendInfo(trailingTwelveMonths: 3.12, nextTwelveMonths: 3.20, nextExDate: "Dec 21 2026", nextAmount: 0.84), shortShares: 27_300_000, fee: 0.27),
            CoreRow(sym: "AVGO", name: "Broadcom Inc", last: 171.40, chg: 1.92, beta: 1.45, iv: 0.42, kind: .stock, exch: "NASDAQ", conId: 313_130_367, ind: semi, avgVol: 24_700_000, div: DividendInfo(trailingTwelveMonths: 2.42, nextTwelveMonths: 2.60, nextExDate: "Dec 21 2026", nextAmount: 0.65), shortShares: 18_900_000, fee: 0.25),
            CoreRow(sym: "TSM", name: "Taiwan Semiconductor ADR", last: 196.80, chg: 2.41, beta: 1.33, iv: 0.38, kind: .stock, exch: "NYSE", conId: 6_223_250, ind: ("Technology", "Semiconductors", "Semicon Compo-Intg Circu"), avgVol: 14_100_000, div: DividendInfo(trailingTwelveMonths: 3.34, nextTwelveMonths: 3.60, nextExDate: "Dec 10 2026", nextAmount: 0.84), shortShares: 23_500_000, fee: 0.25),
            CoreRow(sym: "IWM", name: "iShares Russell 2000 ETF", last: 236.20, chg: 0.88, beta: 1.18, iv: 0.21, kind: .etf, exch: "ARCA", conId: 9_579_970, ind: (fund.0, fund.1, "Growth&Income-Small Cap"), avgVol: 28_600_000, div: DividendInfo(trailingTwelveMonths: 2.48, nextTwelveMonths: 2.52, nextExDate: "Dec 16 2026", nextAmount: 0.71), shortShares: 19_400_000, fee: 0.42),
            CoreRow(sym: "GOOGL", name: "Alphabet Inc Class A", last: 192.44, chg: 1.12, beta: 1.08, iv: 0.30, kind: .stock, exch: "NASDAQ", conId: 208_813_719, ind: ("Communications", "Internet", "Web Portals/ISP"), avgVol: 27_900_000, div: DividendInfo(trailingTwelveMonths: 0.84, nextTwelveMonths: 0.84, nextExDate: "Dec 7 2026", nextAmount: 0.21), shortShares: 61_800_000, fee: 0.25),
            CoreRow(sym: "NFLX", name: "Netflix Inc", last: 928.10, chg: -0.42, beta: 1.20, iv: 0.34, kind: .stock, exch: "NASDAQ", conId: 15_124_833, ind: ("Communications", "Internet", "Internet Content-Entmnt"), avgVol: 3_400_000, div: nil, shortShares: 6_200_000, fee: 0.25),
            CoreRow(sym: "INTC", name: "Intel Corp", last: 24.18, chg: 1.60, beta: 1.10, iv: 0.44, kind: .stock, exch: "NASDAQ", conId: 270_639, ind: semi, avgVol: 71_500_000, div: nil, shortShares: 86_100_000, fee: 0.28)
        ]

        for r in coreRows {
            map[r.sym] = RawInstrumentSpec(
                symbol: r.sym,
                name: r.name,
                kind: r.kind,
                conId: r.conId,
                primaryExchange: r.exch,
                last: r.last,
                chgPercent: r.chg,
                prevClose: KDMath.r2(r.last / (1.0 + r.chg / 100.0)),
                beta: r.beta,
                iv: r.iv,
                decimals: 2,
                minTick: 0.01,
                averageVolume: r.avgVol,
                industry: r.ind.0,
                category: r.ind.1,
                subcategory: r.ind.2,
                dividend: r.div,
                earnings: r.kind == .stock ? makeEarnings(symbol: r.sym) : nil,
                shortableShares: r.shortShares,
                shortableLevel: 3.0,
                feeRate: r.fee,
                proxySymbol: nil,
                meanReverting: false,
                feedKind: .live,
                isCore: true,
                isDataKitUniverse: true,
                isLockBuiltIn: builtSet.contains(r.sym),
                isLockCatalog: lockSet.contains(r.sym),
                ineligibilityReasons: []
            )
        }

        let industriesByCode: [String: (String, String, String)] = [
            "S": semi,
            "C": ("Technology", "Computers", "Computers"),
            "W": ("Technology", "Software", "Applications Software"),
            "N": ("Communications", "Internet", "Internet Application Sftwr"),
            "M": ("Communications", "Media", "Multimedia"),
            "A": ("Consumer, Cyclical", "Auto Manufacturers", "Auto-Cars/Light Trucks"),
            "R": ("Consumer, Cyclical", "Retail", "Retail-Discount"),
            "B": ("Financial", "Banks", "Money Center Banks"),
            "D": ("Financial", "Diversified Finan Serv", "Finance-Other Services"),
            "E": ("Energy", "Oil&Gas", "Oil Comp-Integrated"),
            "P": ("Consumer, Non-cyclical", "Pharmaceuticals", "Medical-Drugs"),
            "F": (fund.0, fund.1, "Growth&Income-Large Cap"),
            "X": (fund.0, fund.1, "Sector Fund-Technology"),
            "G": ("Funds", "Commodity Fund", "Precious Metals"),
            "T": ("Funds", "Bond Fund", "Government-Long Term"),
            "I": ("Financial", "REITS", "REITS-Warehouse/Industr")
        ]

        struct WiderRow {
            let sym: String
            let name: String
            let last: Double
            let chg: Double
            let avgVol: Int
            let iv: Double
            let beta: Double
            let code: String
            let yieldPct: Double
            let kind: AssetKind
            let exch: String
            let isDataKit: Bool
        }

        let widerRows: [WiderRow] = [
            // KD.UNI (25):
            WiderRow(sym: "MU", name: "Micron Technology", last: 118.42, chg: 4.87, avgVol: 24_000_000, iv: 0.45, beta: 1.48, code: "S", yieldPct: 0.39, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "QCOM", name: "Qualcomm Inc", last: 172.35, chg: 2.21, avgVol: 8_500_000, iv: 0.36, beta: 1.25, code: "S", yieldPct: 2.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "ARM", name: "Arm Holdings ADR", last: 148.90, chg: 4.10, avgVol: 9_000_000, iv: 0.51, beta: 1.90, code: "S", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "SMCI", name: "Super Micro Computer", last: 46.28, chg: 7.82, avgVol: 38_000_000, iv: 0.92, beta: 2.20, code: "C", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "MRVL", name: "Marvell Technology", last: 96.14, chg: 5.41, avgVol: 15_000_000, iv: 0.47, beta: 1.60, code: "S", yieldPct: 0.25, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "PLTR", name: "Palantir Technologies", last: 78.55, chg: 2.96, avgVol: 55_000_000, iv: 0.47, beta: 2.10, code: "W", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "COIN", name: "Coinbase Global", last: 268.40, chg: 3.05, avgVol: 9_500_000, iv: 0.78, beta: 2.60, code: "D", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "COST", name: "Costco Wholesale Corp", last: 988.40, chg: -0.66, avgVol: 1_900_000, iv: 0.21, beta: 0.80, code: "R", yieldPct: 0.5, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "RIVN", name: "Rivian Automotive", last: 13.27, chg: -5.08, avgVol: 31_000_000, iv: 0.81, beta: 2.00, code: "A", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "SOFI", name: "SoFi Technologies", last: 15.93, chg: 3.72, avgVol: 42_000_000, iv: 0.47, beta: 1.80, code: "D", yieldPct: 0.0, kind: .stock, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "ORCL", name: "Oracle Corp", last: 188.72, chg: 0.94, avgVol: 9_000_000, iv: 0.31, beta: 1.05, code: "W", yieldPct: 0.9, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "CRM", name: "Salesforce Inc", last: 341.10, chg: -1.86, avgVol: 6_500_000, iv: 0.33, beta: 1.20, code: "W", yieldPct: 0.5, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "UBER", name: "Uber Technologies", last: 71.36, chg: -2.48, avgVol: 19_000_000, iv: 0.41, beta: 1.35, code: "N", yieldPct: 0.0, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "DIS", name: "Walt Disney Co", last: 112.84, chg: -1.12, avgVol: 9_500_000, iv: 0.27, beta: 1.15, code: "M", yieldPct: 0.9, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "JPM", name: "JPMorgan Chase & Co", last: 248.61, chg: 0.72, avgVol: 9_000_000, iv: 0.22, beta: 1.05, code: "B", yieldPct: 2.2, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "BAC", name: "Bank of America Corp", last: 46.92, chg: 0.58, avgVol: 36_000_000, iv: 0.26, beta: 1.30, code: "B", yieldPct: 2.3, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "XOM", name: "Exxon Mobil Corp", last: 108.25, chg: -1.94, avgVol: 14_000_000, iv: 0.23, beta: 0.85, code: "E", yieldPct: 3.6, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "F", name: "Ford Motor Co", last: 10.84, chg: -3.21, avgVol: 52_000_000, iv: 0.39, beta: 1.50, code: "A", yieldPct: 5.5, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "NIO", name: "NIO Inc ADR", last: 4.62, chg: -4.55, avgVol: 44_000_000, iv: 0.84, beta: 2.30, code: "A", yieldPct: 0.0, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "PFE", name: "Pfizer Inc", last: 25.71, chg: -2.87, avgVol: 33_000_000, iv: 0.28, beta: 0.65, code: "P", yieldPct: 6.6, kind: .stock, exch: "NYSE", isDataKit: true),
            WiderRow(sym: "DIA", name: "SPDR Dow Jones Industrial ETF", last: 448.30, chg: 0.74, avgVol: 3_200_000, iv: 0.13, beta: 0.95, code: "F", yieldPct: 1.5, kind: .etf, exch: "ARCA", isDataKit: true),
            WiderRow(sym: "GLD", name: "SPDR Gold Shares", last: 251.66, chg: -0.31, avgVol: 7_000_000, iv: 0.16, beta: 0.15, code: "G", yieldPct: 0.0, kind: .etf, exch: "ARCA", isDataKit: true),
            WiderRow(sym: "SOXL", name: "Direxion Daily Semiconductor Bull 3X", last: 31.84, chg: 9.12, avgVol: 72_000_000, iv: 1.05, beta: 4.50, code: "X", yieldPct: 0.3, kind: .etf, exch: "ARCA", isDataKit: true),
            WiderRow(sym: "SMH", name: "VanEck Semiconductor ETF", last: 262.75, chg: 3.02, avgVol: 6_500_000, iv: 0.34, beta: 1.50, code: "X", yieldPct: 0.4, kind: .etf, exch: "NASDAQ", isDataKit: true),
            WiderRow(sym: "TLT", name: "iShares 20+ Year Treasury Bond ETF", last: 91.48, chg: 0.38, avgVol: 28_000_000, iv: 0.15, beta: -0.20, code: "T", yieldPct: 4.2, kind: .etf, exch: "NASDAQ", isDataKit: true),
            // 5 additional Lock Screen search US stocks (`LOCK-SYMBOLS.md`, `locklist.js` `CAT`, `lock.js` `SC`):
            WiderRow(sym: "BRK B", name: "Berkshire Hathaway Inc Class B", last: 481.30, chg: 0.61, avgVol: 3_800_000, iv: 0.18, beta: 0.86, code: "D", yieldPct: 0.0, kind: .stock, exch: "NYSE", isDataKit: false),
            WiderRow(sym: "LLY", name: "Eli Lilly & Co", last: 912.40, chg: -1.01, avgVol: 3_100_000, iv: 0.31, beta: 0.62, code: "P", yieldPct: 0.65, kind: .stock, exch: "NYSE", isDataKit: false),
            WiderRow(sym: "PLD", name: "Prologis Inc", last: 118.62, chg: 0.72, avgVol: 3_600_000, iv: 0.24, beta: 1.04, code: "I", yieldPct: 3.25, kind: .stock, exch: "NYSE", isDataKit: false),
            WiderRow(sym: "V", name: "Visa Inc Class A", last: 342.18, chg: 0.97, avgVol: 5_900_000, iv: 0.21, beta: 0.93, code: "D", yieldPct: 0.69, kind: .stock, exch: "NYSE", isDataKit: false),
            WiderRow(sym: "WMT", name: "Walmart Inc", last: 104.27, chg: 0.40, avgVol: 14_800_000, iv: 0.19, beta: 0.55, code: "R", yieldPct: 0.90, kind: .stock, exch: "NASDAQ", isDataKit: false)
        ]

        for r in widerRows {
            let h = KDMath.seedOf(r.sym)
            let ttm = KDMath.r2((r.last * r.yieldPct) / 100.0)
            let n12 = KDMath.r2(ttm * 1.02)
            let hard = r.iv > 0.75
            var ex = 3 + Int(floor(KDMath.hs(h, 4) * 90.0))
            while !BarGenerator.isTradingDay(dayOffset: ex) {
                ex += 1
            }
            let conId = 1_000_000 + Int(floor(KDMath.hs(h, 5) * 600_000_000.0))
            let ind = industriesByCode[r.code] ?? semi
            let div: DividendInfo? = ttm > 0
                ? DividendInfo(
                    trailingTwelveMonths: ttm,
                    nextTwelveMonths: n12,
                    nextExDate: dateString(forOffset: ex),
                    nextExTradeDate: TradeDate(mockDayOffset: ex),
                    nextAmount: KDMath.r2(n12 / 4.0)
                  )
                : nil
            let shortShares = Int(KDMath.jsRound((Double(r.avgVol) * (0.3 + 0.6 * KDMath.hs(h, 6))) / 100_000.0)) * 100_000
            let shortLevel: Double = hard ? 2.0 : 3.0
            let fee = hard ? KDMath.r2(1.0 + 6.0 * KDMath.hs(h, 9)) : (0.25 + KDMath.r2(KDMath.hs(h, 9) * 0.1))
            let feed: MarketDataFeedKind = (r.sym == "F" || r.sym == "PFE") ? .delayed : .live
            let inelig = (r.sym == "SOXL") ? ["Leveraged ETFs need the complex products permission."] : []

            map[r.sym] = RawInstrumentSpec(
                symbol: r.sym,
                name: r.name,
                kind: r.kind,
                conId: conId,
                primaryExchange: r.exch,
                last: r.last,
                chgPercent: r.chg,
                prevClose: KDMath.r2(r.last / (1.0 + r.chg / 100.0)),
                beta: r.beta,
                iv: r.iv,
                decimals: 2,
                minTick: 0.01,
                averageVolume: r.avgVol,
                industry: ind.0,
                category: ind.1,
                subcategory: ind.2,
                dividend: div,
                earnings: r.kind == .stock ? makeEarnings(symbol: r.sym) : nil,
                shortableShares: shortShares,
                shortableLevel: shortLevel,
                feeRate: fee,
                proxySymbol: nil,
                meanReverting: false,
                feedKind: feed,
                isCore: false,
                isDataKitUniverse: r.isDataKit,
                isLockBuiltIn: builtSet.contains(r.sym),
                isLockCatalog: lockSet.contains(r.sym),
                ineligibilityReasons: inelig
            )
        }

        let indexRows: [(String, String, Double, Double, Double, String, Int, Double?, String?)] = [
            ("SPX", "S&P 500 Index", 6_151.40, 1.12, 0.14, "CBOE", 416_904, 1.00, "SPY"),
            ("NDX", "Nasdaq 100 Index", 21_604.55, 1.46, 0.18, "NASDAQ", 416_843, 1.14, "QQQ"),
            ("RUT", "Russell 2000 Index", 2_410.33, 0.88, 0.20, "RUSSELL", 416_888, 1.18, "IWM"),
            ("VIX", "CBOE Volatility Index", 15.82, 3.10, 0.95, "CBOE", 13_455_763, nil, nil)
        ]

        for (sym, name, last, chg, vol, exch, conId, beta, proxy) in indexRows {
            map[sym] = RawInstrumentSpec(
                symbol: sym,
                name: name,
                kind: .index,
                conId: conId,
                primaryExchange: exch,
                last: last,
                chgPercent: chg,
                prevClose: KDMath.r2(last / (1.0 + chg / 100.0)),
                beta: beta,
                iv: vol,
                decimals: 2,
                minTick: 0.01,
                averageVolume: 0,
                industry: "Indices",
                category: sym == "VIX" ? "Volatility Index" : "Equity Index",
                subcategory: sym == "VIX" ? "Volatility" : "Broad Market",
                dividend: nil,
                earnings: nil,
                shortableShares: nil,
                shortableLevel: nil,
                feeRate: nil,
                proxySymbol: proxy,
                meanReverting: sym == "VIX",
                feedKind: .live,
                isCore: false,
                isDataKitUniverse: true,
                isLockBuiltIn: false,
                isLockCatalog: false,
                ineligibilityReasons: []
            )
        }

        return map
    }()

    internal static func rawInstrumentSpec(for rawSymbol: String) -> RawInstrumentSpec? {
        if let direct = rawSpecsBySymbol[rawSymbol] {
            return direct
        }
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol) else {
            return nil
        }
        return rawSpecsBySymbol[normalized]
    }

    // MARK: - Public Instrument, Contract, Metadata, and Lock-Catalog Lookups

    /// All 49 `CanonicalInstrument` entries in canonical order (`44` `KD.UNIVERSE` + `5` lock-only US stocks).
    public static let allInstruments: [CanonicalInstrument] = allSymbols.compactMap { sym in
        instrument(for: sym)
    }

    /// The 44 `KD.UNIVERSE` `CanonicalInstrument` entries (`15` core + `25` wider + `4` indices).
    public static var dataKitUniverseInstruments: [CanonicalInstrument] {
        dataKitUniverseSymbols.compactMap { instrument(for: $0) }
    }

    /// The 35 `LOCK-SYMBOLS.md` US stock and ETF catalog entries (`9` built-in + `26` addable).
    public static var lockSearchCatalog: [CanonicalInstrument] {
        lockSearchSymbols.compactMap { instrument(for: $0) }
    }

    public static func instrument(for rawSymbol: String) -> CanonicalInstrument? {
        guard let spec = rawInstrumentSpec(for: rawSymbol) else { return nil }
        return CanonicalInstrument(
            symbol: spec.symbol,
            name: spec.name,
            kind: spec.kind,
            conId: spec.conId,
            primaryExchange: spec.primaryExchange,
            last: spec.last,
            changePercent: spec.chgPercent,
            previousClose: spec.prevClose,
            beta: spec.beta,
            impliedVolatility: spec.iv,
            strikeStep: spec.kind == .index ? nil : OptionChain.defaultStrikeStep(forSpot: spec.last),
            averageVolume: spec.averageVolume,
            industry: spec.industry,
            category: spec.category,
            subcategory: spec.subcategory,
            dividend: spec.dividend,
            earnings: spec.earnings,
            shortableShares: spec.shortableShares,
            shortableLevel: spec.shortableLevel,
            borrowFeeRate: spec.feeRate,
            proxyETFSymbol: spec.proxySymbol,
            feedKind: spec.feedKind,
            isCoreSymbol: spec.isCore,
            isDataKitUniverseSymbol: spec.isDataKitUniverse,
            isLockBuiltInSymbol: spec.isLockBuiltIn,
            isLockSearchSymbol: spec.isLockCatalog,
            ineligibilityReasons: spec.ineligibilityReasons
        )
    }

    /// Validated `Contract` for any canonical stock, ETF, or index symbol.
    public static func contract(for rawSymbol: String) -> Contract? {
        contract(for: rawSymbol, tradingHours: nil, liquidHours: nil)
    }

    private static func contract(for rawSymbol: String, tradingHours: String?, liquidHours: String?) -> Contract? {
        guard let spec = rawInstrumentSpec(for: rawSymbol) else { return nil }
        return try? Contract(
            conId: spec.conId,
            symbol: spec.symbol,
            name: spec.name,
            kind: spec.kind,
            currency: "USD",
            exchange: spec.kind == .index ? spec.primaryExchange : "SMART",
            primaryExchange: spec.primaryExchange,
            minTick: spec.minTick,
            marketRuleIds: spec.kind == .index ? [] : [26],
            tradingHours: tradingHours ?? (spec.kind == .index ? indexTradingHoursText : equityTradingHoursText),
            liquidHours: liquidHours,
            supportedOrderTypes: spec.kind == .index ? [] : defaultStockOrderTypes,
            industry: spec.industry,
            category: spec.category,
            subcategory: spec.subcategory,
            dividend: spec.dividend,
            earnings: spec.earnings,
            proxyETFSymbol: spec.proxySymbol
        )
    }

    /// Full `ContractMetadata` including 52-week range, 30-day historical volatility, `PriceIncrementRule`, and `SOXL` ineligibility notice (`KeelBroker.contractMetadata`).
    public static func contractMetadata(for inputContract: Contract) throws(BrokerError) -> ContractMetadata {
        if inputContract.kind == .option, let opt = inputContract.option {
            guard let underlyingSpec = rawInstrumentSpec(for: inputContract.symbol) else {
                throw .unknownSymbol(inputContract.symbol)
            }
            let pennyRoots: Set<String> = ["SPY", "QQQ", "IWM"]
            let bands: [PriceIncrementBand]
            do {
                if pennyRoots.contains(underlyingSpec.symbol) {
                    bands = [try PriceIncrementBand(lowEdge: 0.0, increment: 0.01)]
                } else {
                    bands = [
                        try PriceIncrementBand(lowEdge: 0.0, increment: 0.01),
                        try PriceIncrementBand(lowEdge: 3.0, increment: 0.05)
                    ]
                }
                let rule = try PriceIncrementRule(ruleId: 110, bands: bands)
                let optTypes = ["LMT", "MKT", "MTL", "STP", "STP LMT", "TRAIL", "TRAIL LIMIT", "MIT", "LIT", "REL"]
                let defaultHours = optionScheduleStrings(underlying: underlyingSpec.symbol)
                let resolvedTradingHours = inputContract.tradingHours ?? defaultHours.tradingHours
                let resolvedLiquidHours = inputContract.liquidHours ?? defaultHours.liquidHours
                let enrichedContract: Contract
                if inputContract.tradingHours == nil && inputContract.liquidHours == nil {
                    enrichedContract = try Contract(
                        conId: inputContract.conId,
                        symbol: inputContract.symbol,
                        name: inputContract.name,
                        kind: .option,
                        currency: inputContract.currency,
                        exchange: inputContract.exchange,
                        primaryExchange: inputContract.primaryExchange,
                        option: opt,
                        minTick: inputContract.minTick,
                        marketRuleIds: inputContract.marketRuleIds.isEmpty ? [110] : inputContract.marketRuleIds,
                        tradingHours: resolvedTradingHours,
                        liquidHours: resolvedLiquidHours,
                        supportedOrderTypes: inputContract.supportedOrderTypes.isEmpty ? optTypes : inputContract.supportedOrderTypes
                    )
                } else {
                    enrichedContract = inputContract
                }
                return ContractMetadata(
                    contract: enrichedContract,
                    timeZoneId: "America/New_York",
                    tradingHours: resolvedTradingHours,
                    liquidHours: resolvedLiquidHours,
                    schedule: BarGenerator.sessionSchedule(for: enrichedContract, timeZoneId: "America/New_York"),
                    priceIncrementRule: rule,
                    supportedOrderTypes: optTypes,
                    validExchanges: ["SMART", "CBOE"],
                    optionImpliedVolatility: ChainAndBookGenerator.optionImpliedVolatility(
                        underlying: underlyingSpec.symbol,
                        expiryId: opt.expiry,
                        strike: opt.strike,
                        right: opt.right
                    ),
                    feedKind: underlyingSpec.feedKind,
                    isCoreUniverseSymbol: underlyingSpec.isCore
                )
            } catch {
                throw .scopeViolation(error)
            }
        }

        // The hours a contract brings along are its own, as for an option above.
        guard let spec = rawInstrumentSpec(for: inputContract.symbol),
              let canonicalContract = contract(
                  for: spec.symbol,
                  tradingHours: inputContract.tradingHours,
                  liquidHours: inputContract.liquidHours
              ) else {
            throw .unknownSymbol(inputContract.symbol)
        }
        let w52 = BarGenerator.week52Range(symbol: spec.symbol)
        let hv = BarGenerator.volatilityHistory(symbol: spec.symbol, days: 1).last?.historicalVolatility
        let rule: PriceIncrementRule
        do {
            let band = try PriceIncrementBand(lowEdge: 0.0, increment: spec.minTick)
            rule = try PriceIncrementRule(ruleId: 26, bands: [band])
        } catch {
            throw .scopeViolation(error)
        }

        return ContractMetadata(
            contract: canonicalContract,
            timeZoneId: "America/New_York",
            tradingHours: canonicalContract.tradingHours,
            liquidHours: canonicalContract.liquidHours,
            schedule: BarGenerator.sessionSchedule(for: canonicalContract, timeZoneId: "America/New_York"),
            priceIncrementRule: rule,
            supportedOrderTypes: canonicalContract.supportedOrderTypes,
            validExchanges: spec.kind == .index ? [spec.primaryExchange] : ["SMART", spec.primaryExchange],
            ineligibilityReasons: spec.ineligibilityReasons,
            beta: spec.beta,
            averageVolume: spec.averageVolume > 0 ? spec.averageVolume : nil,
            week52High: w52?.high,
            week52Low: w52?.low,
            optionImpliedVolatility: spec.kind == .index ? nil : spec.iv,
            historicalVolatility: hv,
            strikeStep: spec.kind == .index ? nil : OptionChain.defaultStrikeStep(forSpot: spec.last),
            shortableShares: spec.shortableShares,
            shortableLevel: spec.shortableLevel,
            borrowFeeRate: spec.feeRate,
            dividend: spec.dividend,
            earnings: spec.earnings,
            feedKind: spec.feedKind,
            isCoreUniverseSymbol: spec.isCore
        )
    }

    // MARK: - Lock Screen `SC` Scales (`lock.js` line 11)

    /// Exact visible scale and last 15-minute bar anchor for all 35 `LOCK-SYMBOLS.md` stocks/ETFs (`lock.js` `SC`).
    public static let lockScreenScalesBySymbol: [String: CanonicalLockScreenScale] = [
        "AAPL": CanonicalLockScreenScale(symbol: "AAPL", visibleLow: 218.28, visibleHigh: 224.71, lastBarOpen: 221.19, lastBarHigh: 221.37, lastBarLow: 221.15, lastBarClose: 221.26),
        "AMZN": CanonicalLockScreenScale(symbol: "AMZN", visibleLow: 213.17, visibleHigh: 219.58, lastBarOpen: 218.38, lastBarHigh: 218.46, lastBarLow: 217.57, lastBarClose: 217.61),
        "AVGO": CanonicalLockScreenScale(symbol: "AVGO", visibleLow: 167.63, visibleHigh: 173.08, lastBarOpen: 171.86, lastBarHigh: 171.87, lastBarLow: 171.39, lastBarClose: 171.40),
        "GOOGL": CanonicalLockScreenScale(symbol: "GOOGL", visibleLow: 189.32, visibleHigh: 192.88, lastBarOpen: 192.22, lastBarHigh: 192.61, lastBarLow: 192.15, lastBarClose: 192.44),
        "META": CanonicalLockScreenScale(symbol: "META", visibleLow: 596.94, visibleHigh: 610.58, lastBarOpen: 602.73, lastBarHigh: 602.90, lastBarLow: 602.17, lastBarClose: 602.78),
        "MSFT": CanonicalLockScreenScale(symbol: "MSFT", visibleLow: 448.78, visibleHigh: 454.81, lastBarOpen: 450.07, lastBarHigh: 451.69, lastBarLow: 450.07, lastBarClose: 451.55),
        "NVDA": CanonicalLockScreenScale(symbol: "NVDA", visibleLow: 177.52, visibleHigh: 185.83, lastBarOpen: 185.04, lastBarHigh: 185.14, lastBarLow: 184.30, lastBarClose: 184.35),
        "TSLA": CanonicalLockScreenScale(symbol: "TSLA", visibleLow: 342.73, visibleHigh: 354.52, lastBarOpen: 346.45, lastBarHigh: 347.15, lastBarLow: 346.23, lastBarClose: 346.77),
        "TSM": CanonicalLockScreenScale(symbol: "TSM", visibleLow: 191.34, visibleHigh: 198.84, lastBarOpen: 196.72, lastBarHigh: 196.83, lastBarLow: 196.60, lastBarClose: 196.80),
        "AMD": CanonicalLockScreenScale(symbol: "AMD", visibleLow: 137.58, visibleHigh: 142.36, lastBarOpen: 141.61, lastBarHigh: 141.65, lastBarLow: 141.11, lastBarClose: 141.12),
        "ARM": CanonicalLockScreenScale(symbol: "ARM", visibleLow: 142.32, visibleHigh: 150.28, lastBarOpen: 148.40, lastBarHigh: 148.90, lastBarLow: 148.21, lastBarClose: 148.90),
        "BAC": CanonicalLockScreenScale(symbol: "BAC", visibleLow: 46.45, visibleHigh: 47.32, lastBarOpen: 46.87, lastBarHigh: 46.94, lastBarLow: 46.85, lastBarClose: 46.92),
        "BRK B": CanonicalLockScreenScale(symbol: "BRK B", visibleLow: 477.05, visibleHigh: 484.98, lastBarOpen: 482.70, lastBarHigh: 483.15, lastBarLow: 480.33, lastBarClose: 481.30),
        "COST": CanonicalLockScreenScale(symbol: "COST", visibleLow: 980.65, visibleHigh: 998.12, lastBarOpen: 987.53, lastBarHigh: 988.61, lastBarLow: 987.33, lastBarClose: 988.40),
        "CRM": CanonicalLockScreenScale(symbol: "CRM", visibleLow: 339.72, visibleHigh: 347.70, lastBarOpen: 341.00, lastBarHigh: 341.39, lastBarLow: 340.86, lastBarClose: 341.10),
        "DIA": CanonicalLockScreenScale(symbol: "DIA", visibleLow: 445.46, visibleHigh: 449.37, lastBarOpen: 447.80, lastBarHigh: 448.31, lastBarLow: 447.79, lastBarClose: 448.30),
        "DIS": CanonicalLockScreenScale(symbol: "DIS", visibleLow: 112.33, visibleHigh: 114.66, lastBarOpen: 112.44, lastBarHigh: 112.84, lastBarLow: 112.42, lastBarClose: 112.84),
        "INTC": CanonicalLockScreenScale(symbol: "INTC", visibleLow: 23.63, visibleHigh: 24.44, lastBarOpen: 24.25, lastBarHigh: 24.28, lastBarLow: 24.17, lastBarClose: 24.18),
        "IWM": CanonicalLockScreenScale(symbol: "IWM", visibleLow: 233.71, visibleHigh: 237.86, lastBarOpen: 236.48, lastBarHigh: 236.61, lastBarLow: 236.19, lastBarClose: 236.20),
        "JPM": CanonicalLockScreenScale(symbol: "JPM", visibleLow: 245.94, visibleHigh: 249.88, lastBarOpen: 248.92, lastBarHigh: 249.00, lastBarLow: 248.61, lastBarClose: 248.61),
        "LLY": CanonicalLockScreenScale(symbol: "LLY", visibleLow: 910.89, visibleHigh: 929.00, lastBarOpen: 913.62, lastBarHigh: 915.01, lastBarLow: 911.36, lastBarClose: 912.40),
        "MRVL": CanonicalLockScreenScale(symbol: "MRVL", visibleLow: 91.47, visibleHigh: 97.35, lastBarOpen: 96.10, lastBarHigh: 96.15, lastBarLow: 95.97, lastBarClose: 96.14),
        "MU": CanonicalLockScreenScale(symbol: "MU", visibleLow: 113.15, visibleHigh: 119.29, lastBarOpen: 118.51, lastBarHigh: 118.54, lastBarLow: 118.31, lastBarClose: 118.42),
        "NFLX": CanonicalLockScreenScale(symbol: "NFLX", visibleLow: 920.71, visibleHigh: 941.00, lastBarOpen: 929.77, lastBarHigh: 929.84, lastBarLow: 927.46, lastBarClose: 928.10),
        "ORCL": CanonicalLockScreenScale(symbol: "ORCL", visibleLow: 185.94, visibleHigh: 190.75, lastBarOpen: 188.52, lastBarHigh: 188.83, lastBarLow: 188.44, lastBarClose: 188.72),
        "PFE": CanonicalLockScreenScale(symbol: "PFE", visibleLow: 25.62, visibleHigh: 26.46, lastBarOpen: 25.68, lastBarHigh: 25.71, lastBarLow: 25.67, lastBarClose: 25.71),
        "PLD": CanonicalLockScreenScale(symbol: "PLD", visibleLow: 116.69, visibleHigh: 119.14, lastBarOpen: 117.43, lastBarHigh: 118.62, lastBarLow: 117.41, lastBarClose: 118.62),
        "PLTR": CanonicalLockScreenScale(symbol: "PLTR", visibleLow: 76.08, visibleHigh: 78.80, lastBarOpen: 78.52, lastBarHigh: 78.63, lastBarLow: 78.52, lastBarClose: 78.55),
        "QCOM": CanonicalLockScreenScale(symbol: "QCOM", visibleLow: 167.76, visibleHigh: 172.39, lastBarOpen: 172.27, lastBarHigh: 172.39, lastBarLow: 172.02, lastBarClose: 172.35),
        "QQQ": CanonicalLockScreenScale(symbol: "QQQ", visibleLow: 529.38, visibleHigh: 538.39, lastBarOpen: 535.83, lastBarHigh: 536.14, lastBarLow: 535.24, lastBarClose: 535.33),
        "SPY": CanonicalLockScreenScale(symbol: "SPY", visibleLow: 607.13, visibleHigh: 616.72, lastBarOpen: 613.83, lastBarHigh: 614.16, lastBarLow: 613.28, lastBarClose: 613.30),
        "UBER": CanonicalLockScreenScale(symbol: "UBER", visibleLow: 71.07, visibleHigh: 73.10, lastBarOpen: 71.79, lastBarHigh: 71.81, lastBarLow: 71.35, lastBarClose: 71.36),
        "V": CanonicalLockScreenScale(symbol: "V", visibleLow: 338.83, visibleHigh: 344.25, lastBarOpen: 341.77, lastBarHigh: 342.72, lastBarLow: 341.06, lastBarClose: 342.18),
        "WMT": CanonicalLockScreenScale(symbol: "WMT", visibleLow: 103.55, visibleHigh: 105.36, lastBarOpen: 104.59, lastBarHigh: 104.61, lastBarLow: 104.26, lastBarClose: 104.27),
        "XOM": CanonicalLockScreenScale(symbol: "XOM", visibleLow: 107.38, visibleHigh: 109.59, lastBarOpen: 108.17, lastBarHigh: 108.29, lastBarLow: 108.11, lastBarClose: 108.25)
    ]

    // MARK: - Symbol Search (`KD.search`, `KLL.search`)

    /// Normalizes a search query (`"brk.b"`, `"brk-b"`, `"brk/b"` -> `"BRK B"`, while preserving non-share-class punctuation such as `"Amazon.com"`, `GATEWAY-FACTS.md` §Search).
    public static func normalizeSearchQuery(_ raw: String) -> String {
        Contract.normalizeSymbolSearchQuery(raw).uppercased()
    }

    /// Searches US stocks/ETFs (`STK` in `USD` whose `primaryExchange` is not `VALUE`) and Keel's own built-in index list (`PLAN.md` T23 §6).
    ///
    /// When `includeLockOnlyStocks` is `true` (the default), includes all 49 US symbols (`44` `KD.UNIVERSE` + `5` lock-search stocks);
    /// pass `false` for exact 44-symbol `KD.search` membership.
    public static func searchSymbols(
        query rawQuery: String,
        limit: Int = 8,
        includeLockOnlyStocks: Bool = true
    ) -> [SymbolSearchMatch] {
        let u = normalizeSearchQuery(rawQuery)
        guard !u.isEmpty, limit > 0 else { return [] }

        let equityPool = (includeLockOnlyStocks ? allSymbols : dataKitUniverseSymbols)
            .filter { !indexSymbols.contains($0) }
        var ranked: [(rank: Int, order: Int, match: SymbolSearchMatch)] = []
        var orderCounter = 0

        for sym in equityPool {
            guard let spec = rawSpecsBySymbol[sym],
                  (spec.kind == .stock || spec.kind == .etf),
                  spec.primaryExchange.uppercased() != SymbolSearchMatch.delistedPrimaryExchange,
                  let contract = contract(for: sym),
                  contract.currency == "USD" else {
                continue
            }
            let match = SymbolSearchMatch(contract: contract)
            guard SymbolSearchMatch.isAllowedBrokerEquityMatch(match),
                  let r = SymbolSearchMatch.matchRank(symbol: spec.symbol, name: spec.name, normalizedUpperQuery: u) else {
                continue
            }
            ranked.append((r, orderCounter, match))
            orderCounter += 1
        }

        // Indexes come strictly from Keel's own list (`Contract.builtInIndices`, `PLAN.md` T23 §6).
        for builtInIndex in Contract.builtInIndices {
            let resolvedContract = contract(for: builtInIndex.symbol) ?? builtInIndex
            let indexMatch = SymbolSearchMatch(contract: resolvedContract, hasOptions: false)
            if let r = SymbolSearchMatch.matchRank(symbol: indexMatch.symbol, name: indexMatch.name, normalizedUpperQuery: u) {
                ranked.append((r, orderCounter, indexMatch))
                orderCounter += 1
            }
        }

        ranked.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.order < rhs.order
        }
        return Array(ranked.prefix(limit)).map(\.match)
    }

    /// Searches strictly the 35 `LOCK-SYMBOLS.md` US stocks and ETFs using `locklist.js` `KLL.search` rules (max `16` rows, exact ticker first, then ticker prefixes alphabetically, then `>= 2`-letter company-name word prefixes alphabetically).
    public static func searchLockCatalog(query rawQuery: String, limit: Int = 16) -> [SymbolSearchMatch] {
        let q = normalizeSearchQuery(rawQuery)
        guard !q.isEmpty, limit > 0 else { return [] }

        var byTicker: [String] = []
        var byName: [String] = []
        for sym in lockSearchSymbols {
            guard let spec = rawSpecsBySymbol[sym] else { continue }
            switch SymbolSearchMatch.matchRank(symbol: sym, name: spec.name, normalizedUpperQuery: q) {
            case 0, 1:
                byTicker.append(sym)
            case 2, 3:
                if q.count >= 2 { byName.append(sym) }
            default:
                break
            }
        }

        func lockCompare(_ a: String, _ b: String) -> Bool {
            if a == q && b != q { return true }
            if b == q && a != q { return false }
            return a < b
        }

        byTicker.sort(by: lockCompare)
        byName.sort(by: lockCompare)
        let combined = Array((byTicker + byName).prefix(min(limit, 16)))
        return combined.compactMap { sym in
            contract(for: sym).map { SymbolSearchMatch(contract: $0) }
        }
    }

    // MARK: - Canonical Fills (`KD.FILLS`), Positions (`KD.POSITIONS`), Account (`KD.ACCOUNT`), Orders, Cancelled, Alerts, Lists, Notifications

    internal struct RawFillEntry: Sendable {
        let id: String
        let dayOffset: Int
        let minuteET: Int
        let side: OrderSide
        let quantity: Int
        let symbolLabel: String
        let underlyingSymbol: String
        let positionId: String
        let price: Double
        let venue: String
        let commission: Double
        let realizedPnL: Double?
        let opensShortOption: Bool
        let tradeDayOffset: Int
        let session: SessionKind
        let source: DataSourceTag
        let orderId: Int

        /// What was traded: the held option, or the shares.
        var contract: Contract? {
            positionId == "TSLA-P340" ? CanonicalMarket.heldTSLAPutContract : CanonicalMarket.contract(for: underlyingSymbol)
        }
    }

    internal static let rawFills: [RawFillEntry] = {
        func sourceForTradeDay(_ td: Int) -> DataSourceTag {
            if td >= 0 { return .ibGateway }
            if td == -1 { return .recordedByKeel }
            return .ibStatement
        }

        let specs: [(String, Int, Int, OrderSide, Int, String, String, String, Double, String, Double, Double?, Bool, Int)] = [
            ("f1", 0, 768, .sell, 50, "AAPL", "AAPL", "AAPL", 222.80, "ARCA", 2.40, 412.60, false, 3_901),
            ("f2", 0, 581, .buy, 100, "NVDA", "NVDA", "NVDA", 181.20, "NASDAQ", 0.50, nil, false, 3_902),
            ("f3", 0, 375, .buy, 50, "AMD", "AMD", "AMD", 138.90, "ARCA", 0.35, nil, false, 3_903),
            ("f11", -1, 1_010, .buy, 50, "NVDA", "NVDA", "NVDA", 178.21, "ARCA", 0.50, nil, false, 3_911),
            ("f4", -1, 912, .sell, 50, "MSFT", "MSFT", "MSFT", 448.20, "NASDAQ", 1.00, 904.00, false, 3_904),
            ("f5", -1, 80, .buy, 200, "AMD", "AMD", "AMD", 136.40, "IBEOS", 1.00, nil, false, 3_905),
            ("f12", -2, 1_214, .buy, 50, "MSFT", "MSFT", "MSFT", 450.41, "IBEOS", 1.00, nil, false, 3_912),
            ("f6", -2, 845, .sell, 2, "TSLA Dec 18 340 P", "TSLA", "TSLA-P340", 9.80, "CBOE", 1.30, nil, true, 3_906),
            ("f7", -2, 631, .buy, 20, "META", "META", "META", 581.40, "NASDAQ", 1.00, nil, false, 3_907),
            ("f8", -3, 662, .buy, 100, "QQQ", "QQQ", "QQQ", 498.00, "ARCA", 1.00, nil, false, 3_908),
            ("f9", -4, 958, .sell, 100, "AMD", "AMD", "AMD", 131.20, "NASDAQ", 1.00, 1_429.00, false, 3_909),
            ("f10", -4, 585, .buy, 100, "SPY", "SPY", "SPY", 571.30, "ARCA", 1.00, nil, false, 3_910)
        ]

        return specs.map { id, day, minute, side, qty, symLab, und, posId, px, venue, comm, real, opens, ordId in
            let td = BarGenerator.tradeDateOffset(dayOffset: day, minuteET: minute)
            let sess = BarGenerator.session(dayOffset: day, minuteET: minute)
            return RawFillEntry(
                id: id,
                dayOffset: day,
                minuteET: minute,
                side: side,
                quantity: qty,
                symbolLabel: symLab,
                underlyingSymbol: und,
                positionId: posId,
                price: px,
                venue: venue,
                commission: comm,
                realizedPnL: real,
                opensShortOption: opens,
                tradeDayOffset: td,
                session: sess,
                source: sourceForTradeDay(td),
                orderId: ordId
            )
        }
    }()

    /// Contract of the canonical held `TSLA Dec 18 340 P` short put position (`conId: 767929910`).
    public static let heldTSLAPutContract: Contract = {
        if let built = try? optionContract(
            underlying: "TSLA",
            expiry: "20261218",
            strike: 340.0,
            right: .put,
            multiplier: 100,
            conId: 767_929_910,
            exchange: "SMART",
            tradingClass: "TSLA"
        ) {
            return built
        }
        preconditionFailure("Static TSLA Dec 18 340 P option contract must be valid.")
    }()

    /// All 12 canonical execution fills (`f1`..`f12`) grouped across trade dates `0, -1, -2, -3, -4` (`KD.FILLS`).
    public static let executions: [OrderExecution] = rawFills.compactMap { f in
        guard let fillContract = f.contract else { return nil }
        return try? OrderExecution(
            id: f.id,
            execId: "exec-\(f.id)",
            orderId: f.orderId,
            clientId: 0,
            accountId: accountId,
            contract: fillContract,
            side: f.side,
            quantity: f.quantity,
            price: f.price,
            venue: f.venue,
            timestamp: BarGenerator.easternTimestamp(dayOffset: f.dayOffset, minuteET: f.minuteET),
            session: f.session.rawValue,
            tradeDayOffset: f.tradeDayOffset,
            commission: f.commission,
            realizedPnL: f.realizedPnL,
            source: f.source
        )
    }

    /// Executions grouped by trade-date offset (`0, -1, -2, -3, -4`).
    public static let executionsByTradeDay: [Int: [OrderExecution]] = Dictionary(
        grouping: executions,
        by: { $0.tradeDayOffset ?? 0 }
    )

    internal struct RawPositionSeed: Sendable {
        let id: String
        let symbol: String
        let isOption: Bool
        let quantity: Int
        let averagePrice: Double
        let multiplier: Int
        let canonicalMark: Double
        let previousClose: Double
        let canonicalDayPnL: Double
        let canonicalUnrealized: Double
    }

    internal static let rawPositions: [RawPositionSeed] = {
        let baseSeeds: [(String, String, Bool, Int, Double, Int, Double)] = [
            ("NVDA", "NVDA", false, 600, 176.20, 1, 4_890.00),
            ("AAPL", "AAPL", false, 300, 214.50, 1, 2_028.00),
            ("MSFT", "MSFT", false, 120, 430.10, 1, 2_574.00),
            ("META", "META", false, 40, 588.00, 1, 591.20),
            ("SPY", "SPY", false, 200, 571.30, 1, 8_400.00),
            ("QQQ", "QQQ", false, 100, 498.00, 1, 3_733.00),
            ("AMD", "AMD", false, 400, 129.40, 1, 4_688.00),
            ("TSLA-P340", "TSLA", true, -2, 9.80, 100, 170.00)
        ]
        let todayFills = rawFills.filter { $0.tradeDayOffset == 0 }
        return baseSeeds.map { id, sym, isOpt, qty, avg, mult, unr in
            let spec = rawSpecsBySymbol[sym]
            let mark = isOpt ? ChainAndBookGenerator.heldOptionCanonicalMark : (spec?.last ?? avg)
            let prev = isOpt ? ChainAndBookGenerator.heldOptionPreviousClose : (spec?.prevClose ?? avg)
            let dayPnl = computePositionDayPnL(
                positionId: id,
                currentQuantity: qty,
                multiplier: mult,
                previousClose: prev,
                price: mark,
                fills: todayFills,
                upToLinearMinute: Int.max
            )
            return RawPositionSeed(
                id: id,
                symbol: sym,
                isOption: isOpt,
                quantity: qty,
                averagePrice: avg,
                multiplier: mult,
                canonicalMark: mark,
                previousClose: prev,
                canonicalDayPnL: dayPnl,
                canonicalUnrealized: unr
            )
        }
    }()

    /// Computes IB daily P&L for a position (`KD-FIX.md` §2 `dayPnlOf`).
    internal static func computePositionDayPnL(
        positionId: String,
        currentQuantity: Int,
        multiplier: Int,
        previousClose: Double,
        price: Double,
        fills: [RawFillEntry],
        upToLinearMinute cutoff: Int
    ) -> Double {
        let matching = fills.filter { $0.positionId == positionId }
        let signedTotal = matching.reduce(0) { acc, f in
            acc + (f.side == .buy ? f.quantity : -f.quantity)
        }
        let carriedQuantity = currentQuantity - signedTotal
        let activeFills = matching.filter { ($0.dayOffset * 1_440 + $0.minuteET) <= cutoff }
        let activeSignedQty = activeFills.reduce(0) { acc, f in
            acc + (f.side == .buy ? f.quantity : -f.quantity)
        }
        let netFillCost = activeFills.reduce(0.0) { acc, f in
            let sq = Double(f.side == .buy ? f.quantity : -f.quantity)
            return acc + sq * f.price
        }
        let qtyAtCutoff = Double(carriedQuantity + activeSignedQty)
        let raw = Double(multiplier) * (qtyAtCutoff * price - Double(carriedQuantity) * previousClose - netFillCost)
        return KDMath.r2(raw)
    }

    /// All 8 canonical positions (`7` US stocks/ETFs + `1` short `TSLA Dec 18 340 P`) valued at simulation `tick` (`KD.POSITIONS`, `KD.positionRows`).
    public static func positions(tick rawTick: Int = 0) -> [Position] {
        let k = max(0, rawTick)
        return rawPositions.compactMap { seed in
            let posContract: Contract? = seed.isOption ? heldTSLAPutContract : contract(for: seed.symbol)
            guard let posContract else { return nil }
            let underlyingLast = BarGenerator.lastPrice(symbol: seed.symbol, tick: k) ?? seed.canonicalMark
            let price = seed.isOption
                ? (k == 0 ? seed.canonicalMark : ChainAndBookGenerator.heldOptionLiveMark(spot: underlyingLast))
                : underlyingLast
            let dayPnL = KDMath.r2(
                seed.canonicalDayPnL + Double(seed.quantity * seed.multiplier) * (price - seed.canonicalMark)
            )
            let unrealized = KDMath.r2((price - seed.averagePrice) * Double(seed.quantity * seed.multiplier))
            let realizedToday: Double? = (seed.id == "AAPL") ? 412.60 : nil
            let greeks: OptionGreeks? = seed.isOption
                ? OptionGreeks(
                    impliedVolatility: KDMath.rd(ChainAndBookGenerator.heldOptionSolvedIV, 4),
                    delta: ChainAndBookGenerator.heldOptionDelta,
                    gamma: ChainAndBookGenerator.heldOptionGamma,
                    theta: ChainAndBookGenerator.heldOptionTheta,
                    vega: ChainAndBookGenerator.heldOptionVega,
                    optionPrice: price,
                    underlyingPrice: underlyingLast
                  )
                : nil

            return try? Position(
                id: seed.id,
                accountId: accountId,
                contract: posContract,
                quantity: seed.quantity,
                averagePrice: seed.averagePrice,
                marketPrice: price,
                previousClose: seed.previousClose,
                dayPnL: dayPnL,
                unrealizedPnL: unrealized,
                realizedPnL: realizedToday,
                greeks: greeks
            )
        }
    }

    /// Hover help explanations for all 18 account figures (`KD.ACCOUNT_HELP`).
    public static let accountHelpSentences: [AccountFigureId: String] = [
        .netLiquidation: "What the account would be worth if you closed everything now (IB: Net Liquidation Value).",
        .dayPnL: "What the account made or lost today, counted from yesterday\u{2019}s close (IB: Daily P&L).",
        .unrealizedPnL: "Gain or loss on what you still hold, against what you paid for it (IB: Unrealized P&L).",
        .realizedPnL: "Gain or loss locked in by today\u{2019}s closing trades, after commission (IB: Realized P&L).",
        .excessLiquidity: "How far the account is above its maintenance margin: at zero IB starts closing positions.",
        .buyingPower: "How much more stock you could buy on margin right now.",
        .initialMargin: "The margin IB asks for to open what you hold (IB: Initial Margin Requirement).",
        .maintenanceMargin: "The margin you must keep to hold what you have (IB: Maintenance Margin Requirement).",
        .cash: "Cash in the account; below zero it is a margin loan you pay interest on (IB: Total Cash Value).",
        .stockValue: "What your shares are worth at the last price (IB: Stock Market Value).",
        .optionValue: "What your options are worth at their marks; short options count against you (IB: Option Market Value).",
        .leverage: "Everything you hold, long and short, divided by net liquidation (IB: Gross Position Value over Net Liquidation).",
        .accruedDividends: "Dividends you have earned that IB has not paid in yet (IB: Accrued Dividend).",
        .sma: "A Reg T credit line that grows when your positions gain (IB: Special Memorandum Account).",
        .cushion: "Excess liquidity as a share of net liquidation: the room before a margin call.",
        .dayTradesLeft: "Day trades you can still make in five days before the pattern day trader rule applies (IB: Day Trades Remaining).",
        .lookAhead: "What the margin will be after the next margin change, at 4:00 PM today (IB: Look Ahead values).",
        .postExpiration: "What the margin and the excess would be if the options expiring Dec 18 expire as they stand (IB: Post-Expiration values)."
    ]

    /// Complete 18-figure `DU0000000` `PAPER` account snapshot (`KD.ACCOUNT`, `KD.account(tick)`).
    ///
    /// Static 3-minute `asOf` (`1:50 PM`) balances stay fixed across ticks while `dayPnL` and `unrealizedPnL` move live with `reqPnL`.
    public static func accountFigures(tick rawTick: Int = 0) -> AccountFigures {
        let k = max(0, rawTick)
        let livePositions = positions(tick: k)
        let liveDayPnL = KDMath.r2(livePositions.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) })
        let delta = KDMath.r2(liveDayPnL - canonicalDayPnL)
        let liveUnrealized = KDMath.r2(27_074.20 + delta)

        let lookAhead = MarginLookAhead(
            atLabel: "4:00 PM",
            atMinute: 960,
            initialMargin: 168_410.00,
            maintenanceMargin: 131_940.00,
            excessLiquidity: 116_900.30,
            availableFunds: 80_430.50
        )
        let postExpiry = PostExpirationOutlook(
            expiryLabel: "Dec 18",
            expiryDate: TradeDate(year: 2026, month: 12, day: 18),
            margin: 117_180.00,
            excessLiquidity: 131_660.30
        )

        if let built = try? AccountFigures(
            accountId: accountId,
            mode: accountMode,
            currency: "USD",
            netLiquidation: canonicalNetLiquidation,
            dayPnL: liveDayPnL,
            unrealizedPnL: liveUnrealized,
            realizedPnL: 412.60,
            excessLiquidity: 122_059.00,
            buyingPower: 382_250.00,
            initialMargin: 153_278.00,
            maintenanceMargin: 126_782.00,
            cash: -237_295.70,
            stockMarketValue: 487_926.20,
            optionMarketValue: -1_790.00,
            equityWithLoan: 248_840.50,
            availableFunds: 95_562.50,
            leverage: 1.97,
            accruedDividends: 42.18,
            accruedInterest: -42.38,
            sma: 96_410.00,
            cushion: AccountProjection.computeCushion(
                excessLiquidity: 122_059.00,
                netLiquidation: canonicalNetLiquidation
            ),
            dayTradesRemaining: 3,
            dayTradesRemainingWindow: [3, 3, 4, 4, 4],
            asOfLabel: accountAsOfLabel,
            asOfMinuteET: accountAsOfMinuteET,
            asOfTimestamp: accountAsOfTimestamp,
            lookAhead: lookAhead,
            postExpiration: postExpiry
        ) {
            return built
        }
        preconditionFailure("Canonical DU0000000 AccountFigures must be valid.")
    }

    internal struct RawWorkingOrderSeed: Sendable {
        let id: String
        let orderId: Int
        let symbol: String
        let side: OrderSide
        let orderType: String
        let price: Double
        let quantity: Int
        let tif: TimeInForce
        let hours: TradingHoursChoice
        let status: IBOrderStatus
    }

    internal static let rawWorkingOrders: [RawWorkingOrderSeed] = [
        RawWorkingOrderSeed(id: "o1", orderId: 4_021, symbol: "NVDA", side: .sell, orderType: "STP", price: 172.00, quantity: 600, tif: .gtc, hours: .regular, status: .preSubmitted),
        RawWorkingOrderSeed(id: "o2", orderId: 4_188, symbol: "AMD", side: .buy, orderType: "LMT", price: 134.00, quantity: 200, tif: .gtc, hours: .extended, status: .submitted),
        RawWorkingOrderSeed(id: "o3", orderId: 4_102, symbol: "AAPL", side: .sell, orderType: "LMT", price: 238.00, quantity: 100, tif: .gtc, hours: .regular, status: .submitted),
        RawWorkingOrderSeed(id: "o4", orderId: 4_191, symbol: "META", side: .buy, orderType: "LMT", price: 596.00, quantity: 20, tif: .day, hours: .regular, status: .submitted)
    ]

    /// All 4 canonical working orders (`o1`..`o4`, `KD.ORDERS`; no time of placing per `GATEWAY-FACTS.md` §Real orders & `PLAN.md` T23 §2).
    public static let openOrders: [Order] = rawWorkingOrders.compactMap { seed in
        guard let c = contract(for: seed.symbol) else { return nil }
        let isStop = (seed.orderType == "STP")
        return try? Order(
            id: seed.id,
            orderId: seed.orderId,
            permId: 100_000 + seed.orderId,
            clientId: 0,
            accountId: accountId,
            contract: c,
            side: seed.side,
            orderType: seed.orderType,
            totalQuantity: seed.quantity,
            filledQuantity: 0,
            limitPrice: isStop ? nil : seed.price,
            auxPrice: isStop ? seed.price : nil,
            tif: seed.tif,
            tradingHours: seed.hours.rawValue,
            outsideRth: seed.hours == .extended,
            status: seed.status,
            whyHeld: isStop ? "trigger" : nil
        )
    }

    /// Today's canonical cancelled orders reported by IBKR (`c1`..`c2` on trade date `0` only; earlier days do not exist, `PLAN.md` T23 §1).
    public static let cancelledOrders: [CanonicalCancelledOrder] = {
        let specs: [(String, Int, Int, Int, String, OrderSide, String, Double, Int, TimeInForce, String)] = [
            ("c1", 4_151, 0, 665, "NVDA", .sell, "LMT", 195.00, 100, .gtc, "Cancelled by Trader"),
            ("c2", 4_152, 0, 622, "META", .buy, "LMT", 590.00, 20, .day, "Cancelled by Trader")
        ]
        return specs.compactMap { id, ordId, day, minute, sym, side, type, px, qty, tif, reason in
            guard let c = contract(for: sym) else { return nil }
            let isStop = (type == "STP")
            let td = BarGenerator.tradeDateOffset(dayOffset: day, minuteET: minute)
            return CanonicalCancelledOrder(
                id: id,
                orderId: ordId,
                dayOffset: day,
                tradeDayOffset: td,
                minuteET: minute,
                timestamp: BarGenerator.easternTimestamp(dayOffset: day, minuteET: minute),
                contract: c,
                side: side,
                orderType: type,
                limitPrice: isStop ? nil : px,
                auxPrice: isStop ? px : nil,
                quantity: qty,
                tif: tif,
                reason: reason,
                source: .ibGateway
            )
        }
    }()

    /// Today's finished IB orders (filled + cancelled on trade date `0`, `KeelBroker.completedOrders()`, `PLAN.md` T23 §2).
    public static let completedOrdersToday: [CompletedOrder] = completedOrders(onTradeDay: 0, fills: rawFills, cancellations: cancelledOrders)

    /// The orders that finished on a trade date, which begins at 8:00 PM the evening before.
    internal static func completedOrders(
        onTradeDay tradeDay: Int,
        fills: [RawFillEntry],
        cancellations: [CanonicalCancelledOrder]
    ) -> [CompletedOrder] {
        var result: [CompletedOrder] = []
        for fill in fills where fill.tradeDayOffset == tradeDay {
            guard let c = fill.contract else { continue }
            let completedTime = BarGenerator.easternTimestamp(dayOffset: fill.dayOffset, minuteET: fill.minuteET)
            if let ord = try? Order(
                id: "done-\(fill.id)",
                orderId: fill.orderId,
                permId: 100_000 + fill.orderId,
                clientId: 0,
                accountId: accountId,
                contract: c,
                side: fill.side,
                orderType: "LMT",
                totalQuantity: nil,
                filledQuantity: fill.quantity,
                limitPrice: fill.price,
                averageFillPrice: fill.price,
                tif: .day,
                tradingHours: (fill.session == .regular ? TradingHoursChoice.regular : .extended).rawValue,
                outsideRth: fill.session != .regular,
                status: .filled
            ) {
                result.append(
                    CompletedOrder(
                        order: ord,
                        completedAt: completedTime,
                        outcome: .filled,
                        statusText: "Filled Size: \(fill.quantity)"
                    )
                )
            }
        }
        for canc in cancellations where canc.tradeDayOffset == tradeDay {
            if let ord = try? Order(
                id: canc.id,
                orderId: canc.orderId,
                permId: 100_000 + canc.orderId,
                clientId: 0,
                accountId: accountId,
                contract: canc.contract,
                side: canc.side,
                orderType: canc.orderType,
                totalQuantity: canc.quantity,
                filledQuantity: 0,
                limitPrice: canc.limitPrice,
                auxPrice: canc.auxPrice,
                tif: canc.tif,
                status: .cancelled
            ) {
                result.append(
                    CompletedOrder(
                        order: ord,
                        completedAt: canc.timestamp,
                        outcome: .cancelled,
                        statusText: canc.reason
                    )
                )
            }
        }
        return result
    }

    /// The 7 canonical shared Watchlist / Charts sets (`KD.LISTS`).
    public static let watchlists: [Watchlist] = {
        let mine = ["NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"]
        let macro = ["SPY", "QQQ", "IWM", "AAPL", "AMZN", "META"]
        let semis = ["NVDA", "AMD", "AVGO", "TSM"]
        let etfs = ["SPY", "QQQ", "IWM"]
        let held = ["NVDA", "AAPL", "MSFT", "META", "SPY", "QQQ", "AMD", "TSLA"]
        let withAlerts = ["NVDA", "AAPL", "TSLA"]
        return [
            Watchlist(id: "all", name: "All", symbols: mine + semis + macro, isAutomatic: true),
            Watchlist(id: "held", name: "Held", symbols: held, isAutomatic: true),
            Watchlist(id: "mine", name: "Mine", symbols: mine),
            Watchlist(id: "macro", name: "Macro", symbols: macro),
            Watchlist(id: "semis", name: "Semis", symbols: semis),
            Watchlist(id: "etfs", name: "Index ETFs", symbols: etfs),
            Watchlist(id: "alerts", name: "With alerts", symbols: withAlerts, isAutomatic: true)
        ]
    }()

    /// The 3 canonical active price alerts (`a1`..`a3`, `KD.ALERTS`).
    public static let alerts: [AlertRule] = {
        let seeds: [(String, String, Bool, Double, Int)] = [
            ("a1", "NVDA", true, 190.00, -4),
            ("a2", "AAPL", false, 215.00, -3),
            ("a3", "TSLA", false, 340.00, -2)
        ]
        return seeds.compactMap { id, sym, isAbove, px, day in
            guard let c = contract(for: sym) else { return nil }
            let subject = AlertSubject.symbol(c)
            let condition: AlertCondition = isAbove
                ? .priceAbove(px, basis: .last)
                : .priceBelow(px, basis: .last)
            return try? AlertRule(
                id: id,
                subject: subject,
                condition: condition,
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: BarGenerator.easternTimestamp(dayOffset: day, minuteET: 570)
            )
        }
    }()

    /// The 10 canonical notification entries (`n1`..`n10`, `KD.NOTIFS`), using `DU0000000` per Rule 11.
    public static let notifications: [NotificationItem] = {
        func fact(_ label: String, _ value: String) -> NotificationFact {
            NotificationFact(label: label, value: value)
        }
        return [
            NotificationItem(
                id: "n1",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 575),
                kind: .reject,
                symbol: "AAPL",
                title: "Order rejected \u{00B7} Sell 50 AAPL stop 220.00",
                body: "IBKR: the stop price is above the last price.",
                lead: "Your stop for 50 AAPL never went live. IBKR rejected it a second after Keel sent it: a sell stop must sit below the last price, and AAPL was at 218.40.",
                actionGuidance: "Your AAPL shares have no stop. Send it again with a stop under the last price, or decide to go without one.",
                destination: "ticketStop",
                actionLabel: "Fix and send again",
                facts: [
                    fact("Order", "Sell 50 AAPL \u{00B7} Stop 220.00 \u{00B7} GTC"),
                    fact("Last price then", "218.40"),
                    fact("IBKR said", "Error 201 \u{00B7} the stop price is above the last price"),
                    fact("Account", "\(accountId) \u{00B7} Paper")
                ],
                needsAction: true,
                isUnread: true
            ),
            NotificationItem(
                id: "n2",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 780),
                kind: .optionRisk,
                symbol: "TSLA",
                title: "TSLA Dec 18 340 P is 2.0% out of the money",
                body: "Short 2 puts \u{00B7} 14 days left \u{00B7} assignment would buy 200 TSLA at 340.",
                lead: "TSLA is 6.77 above your short 340 put. If it closes below 340 on Dec 18 you will likely be assigned 200 shares (68,000 in cash or margin).",
                actionGuidance: "Look at the chain: roll down / out, buy back, or keep it if you are happy to own TSLA at 340.",
                destination: "chain",
                actionLabel: "Open the option chain",
                facts: [
                    fact("Position", "Short 2 \u{00B7} TSLA Dec 18 340 P"),
                    fact("Underlying", "TSLA 346.77"),
                    fact("Delta", "\u{2212}0.38 per contract (IB model greeks)"),
                    fact("Assignment cost", "68,000.00")
                ],
                needsAction: true,
                isUnread: true
            ),
            NotificationItem(
                id: "n5",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 768),
                kind: .fill,
                symbol: "AAPL",
                title: "Sold 50 AAPL @ 222.80",
                body: "Realized +412.60 after 2.40 commission.",
                lead: "Your sell limit for 50 AAPL filled in full at 222.80 on ARCA.",
                destination: "filled",
                actionLabel: "Show in Filled",
                facts: [
                    fact("Fill", "SLD 50 AAPL @ 222.80 \u{00B7} ARCA"),
                    fact("Commission", "2.40"),
                    fact("Realized", "+412.60")
                ],
                needsAction: false,
                isUnread: true
            ),
            NotificationItem(
                id: "n3",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 692),
                kind: .priceAlert,
                symbol: "NVDA",
                title: "NVDA crossed above 183.00",
                body: "Watched by Keel while it was open.",
                lead: "NVDA traded through 183.00 at 11:32 AM. Keel was watching it, so this alert only fires while Keel is running.",
                actionGuidance: "If you want this level watched when Keel is closed, turn it into an IB price-conditioned order.",
                destination: "chart",
                actionLabel: "Open NVDA chart",
                facts: [
                    fact("Alert", "NVDA above 183.00"),
                    fact("Triggered", "11:32:08 AM at 183.04"),
                    fact("Watched by", "Keel (stops when Keel quits)")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n4",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 660),
                kind: .connection,
                symbol: nil,
                title: "IB Gateway connection lost for 0:42",
                body: "Reconnected at 11:00:42 AM. Nothing was missed.",
                lead: "Keel lost IB Gateway at 11:00:00 AM (error 1100) and reconnected 42 s later (1102). Prices on screen were frozen during the gap.",
                actionGuidance: "Nothing to do. Working orders stayed live at IBKR the whole time; executions were re-read on reconnect.",
                destination: "none",
                facts: [
                    fact("Lost", "11:00:00 AM \u{00B7} code 1100"),
                    fact("Restored", "11:00:42 AM \u{00B7} code 1102"),
                    fact("Retries", "3"),
                    fact("Backfilled", "8 bars \u{00B7} 0 fills")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n7",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 605),
                kind: .order,
                symbol: "AMD",
                title: "Buy limit 134.00 \u{00D7} 200 AMD placed",
                body: "GTC \u{00B7} working at IBKR.",
                lead: "A good-till-cancelled buy limit for 200 AMD at 134.00 is working at IBKR.",
                destination: "orders",
                actionLabel: "Show in Orders",
                facts: [
                    fact("Order", "Buy 200 AMD \u{00B7} Limit 134.00 \u{00B7} GTC"),
                    fact("IB order id", "4188")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n6",
                timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 581),
                kind: .fill,
                symbol: "NVDA",
                title: "Bought 100 NVDA @ 181.20",
                body: "Position now 600 shares.",
                lead: "Your buy limit for 100 NVDA filled at 181.20 on NASDAQ.",
                destination: "filled",
                actionLabel: "Show in Filled",
                facts: [
                    fact("Fill", "BOT 100 NVDA @ 181.20 \u{00B7} NASDAQ"),
                    fact("Commission", "0.50"),
                    fact("Position", "600 @ 176.20")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n9",
                timestamp: BarGenerator.easternTimestamp(dayOffset: -1, minuteET: 1_425),
                kind: .system,
                symbol: nil,
                title: "IB Gateway nightly restart",
                body: "Reconnected automatically at 11:47 PM.",
                lead: "IB Gateway restarted on its nightly schedule at 11:45 PM and Keel reconnected at 11:47 PM.",
                destination: "none",
                facts: [
                    fact("Restart", "11:45 PM"),
                    fact("Reconnected", "11:47 PM")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n8",
                timestamp: BarGenerator.easternTimestamp(dayOffset: -1, minuteET: 912),
                kind: .fill,
                symbol: "MSFT",
                title: "Sold 50 MSFT @ 448.20",
                body: "Realized +904.00.",
                lead: "Your sell limit for 50 MSFT filled at 448.20.",
                destination: "filled",
                actionLabel: "Show in Filled",
                facts: [
                    fact("Fill", "SLD 50 MSFT @ 448.20 \u{00B7} NASDAQ"),
                    fact("Realized", "+904.00")
                ],
                needsAction: false,
                isUnread: false
            ),
            NotificationItem(
                id: "n10",
                timestamp: BarGenerator.easternTimestamp(dayOffset: -3, minuteET: 640),
                kind: .priceAlert,
                symbol: "TSLA",
                title: "TSLA fell below 350.00",
                body: "Watched by Keel.",
                lead: "TSLA traded below 350.00 at 10:40 AM.",
                destination: "chart",
                actionLabel: "Open TSLA chart",
                facts: [
                    fact("Alert", "TSLA below 350.00"),
                    fact("Triggered", "10:40 AM at 349.96")
                ],
                needsAction: false,
                isUnread: false
            )
        ]
    }()

    // MARK: - Market Strip (`KD.strip`, `FEATURE-SPEC.md` §9.1)

    /// Read-only Market Strip cells (`SPX`, `NDX`, `RUT`, `VIX` during regular hours; `SPY`, `QQQ`, `IWM` ETF proxies and frozen `Closed` `VIX` outside regular hours).
    public static func marketStrip(
        tick rawTick: Int = 0,
        minuteET rawMinute: Int = canonicalMinuteET,
        dayOffset rawDay: Int = canonicalDayOffset
    ) -> [CanonicalStripCell] {
        let k = max(0, rawTick)
        let (d, m) = BarGenerator.normalizeMoment(dayOffset: rawDay, minuteET: rawMinute)
        let sess = BarGenerator.session(dayOffset: d, minuteET: m)
        let outsideRegular = (sess != .regular)
        let isLiveNow = (d > 0) || (d == 0 && m >= canonicalMinuteET)

        return indexSymbols.compactMap { baseSym in
            guard let baseSpec = rawSpecsBySymbol[baseSym] else { return nil }
            let proxySym = outsideRegular ? baseSpec.proxySymbol : nil
            let activeSym = proxySym ?? baseSym
            guard let activeSpec = rawSpecsBySymbol[activeSym] else { return nil }

            // An index stands still outside regular hours, and everything does while the market is closed.
            let isCellClosed = (outsideRegular && proxySym == nil) || sess == .closed
            let cellTick = isCellClosed ? 0 : k
            let liveQuote: Quote? = isLiveNow ? BarGenerator.quote(symbol: activeSym, tick: cellTick) : nil
            let frozenIndexCloseDay: Int? = (outsideRegular && proxySym == nil)
                ? ((BarGenerator.isTradingDay(dayOffset: d) && m >= 570) ? d : BarGenerator.previousTradingDay(before: d))
                : nil
            let refDay = BarGenerator.previousTradingDay(
                before: frozenIndexCloseDay ?? BarGenerator.tradeDateOffset(dayOffset: d, minuteET: m)
            )
            let last: Double
            if let qLast = liveQuote?.last {
                last = qLast
            } else if let frozenDay = frozenIndexCloseDay {
                last = BarGenerator.price(symbol: activeSym, dayOffset: frozenDay, minuteET: BarGenerator.closeMinuteET(dayOffset: frozenDay)) ?? activeSpec.last
            } else {
                last = BarGenerator.price(symbol: activeSym, dayOffset: d, minuteET: m) ?? activeSpec.last
            }
            let refPx = BarGenerator.price(
                symbol: activeSym,
                dayOffset: refDay,
                minuteET: BarGenerator.closeMinuteET(dayOffset: refDay)
            ) ?? activeSpec.prevClose

            let chg: Double
            let chgPct: Double
            if isLiveNow {
                chg = KDMath.rd(last - activeSpec.prevClose, activeSpec.decimals)
                chgPct = BarGenerator.quoteChangePercent(
                    symbol: activeSym,
                    tick: cellTick
                ) ?? activeSpec.chgPercent
            } else {
                chg = KDMath.rd(last - refPx, activeSpec.decimals)
                chgPct = refPx > 0 ? KDMath.rd((last / refPx - 1.0) * 100.0, 2) : 0.0
            }

            return CanonicalStripCell(
                symbol: activeSym,
                baseSymbol: baseSym,
                name: activeSpec.name,
                last: last,
                change: chg,
                changePercent: chgPct,
                decimals: activeSpec.decimals,
                isInverse: baseSym == "VIX",
                session: sess,
                isClosed: isCellClosed,
                proxyForSymbol: proxySym != nil ? baseSym : nil,
                tickDirection: isCellClosed ? 0 : (liveQuote?.tickDirection ?? 0)
            )
        }
    }

    // MARK: - 60-Day / 400-Day Historical Replay Curves (`KD.accountAt`, `KD.positionsAt`, `KD.dayInfo`, `KD.calendar`, `KD.events`)

    private static let netLiqAtTradingDayClose: [Double] = {
        let td = BarGenerator.tradingDayOffsets
        var nle = [Double](repeating: 0.0, count: BarGenerator.maxHistoricalDailyBars + 2)
        nle[0] = canonicalNetLiquidation
        for i in 1...(BarGenerator.maxHistoricalDailyBars + 1) {
            let pnl = BarGenerator.historicalDayPnL(dayOffset: td[i - 1]) ?? 0.0
            nle[i] = nle[i - 1] - pnl
        }
        return nle
    }()

    private struct HeldSnapshot {
        let seed: RawPositionSeed
        var quantity: Int
        var averagePrice: Double
    }

    private static func heldPositionsAt(dayOffset d: Int, minuteET m: Int) -> [HeldSnapshot] {
        var states: [(id: String, seed: RawPositionSeed, qty: Int, cost: Double)] = rawPositions.map { seed in
            (seed.id, seed, seed.quantity, Double(seed.quantity) * seed.averagePrice)
        }
        let sortedFills = rawFills.sorted { lhs, rhs in
            if lhs.tradeDayOffset != rhs.tradeDayOffset {
                return lhs.tradeDayOffset > rhs.tradeDayOffset
            }
            return (lhs.dayOffset * 1_440 + lhs.minuteET) > (rhs.dayOffset * 1_440 + rhs.minuteET)
        }
        for f in sortedFills {
            if f.dayOffset < d || (f.dayOffset == d && f.minuteET <= m) {
                continue
            }
            guard let idx = states.firstIndex(where: { $0.id == f.positionId }) else { continue }
            if f.side == .buy || f.opensShortOption {
                let q = (f.side == .buy) ? f.quantity : -f.quantity
                states[idx].cost -= Double(q) * f.price
                states[idx].qty -= q
            } else {
                let avgBefore = states[idx].qty != 0 ? (states[idx].cost / Double(states[idx].qty)) : 0.0
                states[idx].cost += Double(f.quantity) * avgBefore
                states[idx].qty += f.quantity
            }
        }
        return states.compactMap { entry in
            guard entry.qty != 0 else { return nil }
            return HeldSnapshot(
                seed: entry.seed,
                quantity: entry.qty,
                averagePrice: KDMath.rd(entry.cost / Double(entry.qty), 4)
            )
        }
    }

    private static func positionValueAt(_ seed: RawPositionSeed, dayOffset d: Int, minuteET m: Int) -> Double {
        if seed.isOption {
            return ChainAndBookGenerator.heldOptionMark(dayOffset: d, minuteET: m)
        }
        return BarGenerator.price(symbol: seed.symbol, dayOffset: d, minuteET: m) ?? seed.canonicalMark
    }

    private struct ReplayPlanRow {
        let id: String
        let held: HeldSnapshot
        let isToday: Bool
        let referencePrice: Double
        let endPnL: Double
        let scaleC: Double
        let weightW: Double
        let openingLinearMinute: Int
    }

    private static func buildReplayPlan(forTradingDay d: Int) -> (rows: [ReplayPlanRow], rest: Double) {
        if d == 0 {
            let rows = rawPositions.map { seed in
                ReplayPlanRow(
                    id: seed.id,
                    held: HeldSnapshot(seed: seed, quantity: seed.quantity, averagePrice: seed.averagePrice),
                    isToday: true,
                    referencePrice: seed.previousClose,
                    endPnL: 0.0,
                    scaleC: 1.0,
                    weightW: 0.0,
                    openingLinearMinute: Int.min
                )
            }
            return (rows, 0.0)
        }

        let prev = BarGenerator.previousTradingDay(before: d)
        let prevCloseMin = BarGenerator.closeMinuteET(dayOffset: prev)
        let endMin = BarGenerator.closeMinuteET(dayOffset: d)
        let beforeIds = Set(heldPositionsAt(dayOffset: prev, minuteET: 1_440).map { $0.seed.id })
        let heldEnd = heldPositionsAt(dayOffset: d, minuteET: 1_440)

        var rawRows: [ReplayPlanRow] = heldEnd.map { h in
            let wasHeldBefore = beforeIds.contains(h.seed.id)
            let ref = wasHeldBefore ? positionValueAt(h.seed, dayOffset: prev, minuteET: prevCloseMin) : h.averagePrice
            let endPx = positionValueAt(h.seed, dayOffset: d, minuteET: endMin)
            let en = Double(h.quantity * h.seed.multiplier) * (endPx - ref)
            let w = abs(Double(h.quantity * h.seed.multiplier) * ref)
            let openMinute: Int
            if wasHeldBefore {
                openMinute = -1_000_000_000
            } else if let fill = rawFills.first(where: { $0.dayOffset == d && $0.positionId == h.seed.id }) {
                openMinute = d * 1_440 + fill.minuteET
            } else {
                openMinute = -1_000_000_000
            }
            return ReplayPlanRow(
                id: h.seed.id,
                held: h,
                isToday: false,
                referencePrice: ref,
                endPnL: en,
                scaleC: 0.21,
                weightW: w,
                openingLinearMinute: openMinute
            )
        }

        let totalW = rawRows.reduce(0.0) { $0 + $1.weightW }
        let denom = totalW > 0 ? totalW : 1.0
        rawRows = rawRows.map { r in
            ReplayPlanRow(
                id: r.id,
                held: r.held,
                isToday: r.isToday,
                referencePrice: r.referencePrice,
                endPnL: r.endPnL,
                scaleC: r.scaleC,
                weightW: r.weightW / denom,
                openingLinearMinute: r.openingLinearMinute
            )
        }
        let targetDayPnL = BarGenerator.historicalDayPnL(dayOffset: d) ?? 0.0
        let rest = targetDayPnL - rawRows.reduce(0.0) { $0 + $1.scaleC * $1.endPnL }
        return (rawRows, rest)
    }

    private static func clampReplayMoment(dayOffset: Int, minuteET: Int) -> (day: Int, minute: Int) {
        let (d, m) = BarGenerator.normalizeMoment(dayOffset: dayOffset, minuteET: minuteET)
        if d > 0 || (d == 0 && m >= canonicalMinuteET) {
            return (0, canonicalMinuteET)
        }
        let oldest = BarGenerator.tradingDayOffsets[BarGenerator.maxHistoricalDailyBars]
        return (max(d, oldest), m)
    }

    private static func pnlByPositionAt(dayOffset d: Int, minuteET m: Int) -> (byId: [String: Double], baseNetLiq: Double) {
        let endOfD = (d == 0) ? canonicalMinuteET : BarGenerator.closeMinuteET(dayOffset: d)
        let N = (BarGenerator.isTradingDay(dayOffset: d) && m <= endOfD) ? d : BarGenerator.nextTradingDay(after: d)
        let L = buildReplayPlan(forTradingDay: N)
        let p = BarGenerator.previousTradingDay(before: N)
        let a = BarGenerator.tau(dayOffset: p, minuteET: Double(BarGenerator.closeMinuteET(dayOffset: p)))
        let endOfN = (N == 0) ? canonicalMinuteET : BarGenerator.closeMinuteET(dayOffset: N)
        let denom = BarGenerator.tau(dayOffset: N, minuteET: Double(endOfN)) - a
        let k = denom > 0 ? KDMath.clamp((BarGenerator.tau(dayOffset: d, minuteET: Double(m)) - a) / denom, 0.0, 1.0) : 0.0

        var map: [String: Double] = [:]
        let hasPriorDayAfterHours = (N != d && BarGenerator.isTradingDay(dayOffset: d) && m < 1_200)
        if hasPriorDayAfterHours {
            let Y = buildReplayPlan(forTradingDay: d)
            for r in Y.rows {
                map[r.id] = r.scaleC * r.endPnL + r.weightW * Y.rest
            }
        }

        let prevCloseLinear = BarGenerator.tradingDayOffsets[1] * 1_440 + BarGenerator.closeMinuteET(dayOffset: BarGenerator.tradingDayOffsets[1])
        let afterCloseFills = rawFills.filter { ($0.dayOffset * 1_440 + $0.minuteET) > prevCloseLinear }
        let todayFills = rawFills.filter { $0.tradeDayOffset == 0 }
        let cutoff = d * 1_440 + m

        for r in L.rows {
            let currentVal = positionValueAt(r.held.seed, dayOffset: d, minuteET: m)
            let contribution: Double
            if r.isToday {
                contribution = computePositionDayPnL(
                    positionId: r.id,
                    currentQuantity: r.held.seed.quantity,
                    multiplier: r.held.seed.multiplier,
                    previousClose: r.held.seed.previousClose,
                    price: currentVal,
                    fills: hasPriorDayAfterHours ? afterCloseFills : todayFills,
                    upToLinearMinute: cutoff
                )
            } else {
                let movePart = (cutoff < r.openingLinearMinute)
                    ? 0.0
                    : (r.scaleC * Double(r.held.quantity * r.held.seed.multiplier) * (currentVal - r.referencePrice))
                contribution = movePart + r.weightW * L.rest * k
            }
            map[r.id, default: 0.0] += contribution
        }

        let tdIndex = BarGenerator.tradingDayOffsets.firstIndex(of: N) ?? 0
        let priorDayAdjustment = hasPriorDayAfterHours ? (BarGenerator.historicalDayPnL(dayOffset: d) ?? 0.0) : 0.0
        let base = netLiqAtTradingDayClose[min(tdIndex + 1, netLiqAtTradingDayClose.count - 1)] - priorDayAdjustment
        return (map, base)
    }

    /// Reconstructs account net liquidation, trade-date daily P&L, and realized P&L at any historical replay moment (`KD.accountAt`).
    public static func accountAt(
        dayOffset rawDay: Int = 0,
        minuteET rawMinute: Int = canonicalMinuteET
    ) -> CanonicalReplayAccountPoint {
        let (d, m) = clampReplayMoment(dayOffset: rawDay, minuteET: rawMinute)
        let computed = pnlByPositionAt(dayOffset: d, minuteET: m)
        let totalPnL = computed.byId.values.reduce(0.0, +)
        let td = BarGenerator.tradeDateOffset(dayOffset: d, minuteET: m)
        let realized = rawFills.reduce(0.0) { acc, f in
            guard f.tradeDayOffset == td,
                  (f.dayOffset < d || (f.dayOffset == d && f.minuteET <= m)) else {
                return acc
            }
            return acc + (f.realizedPnL ?? 0.0)
        }
        return CanonicalReplayAccountPoint(
            dayOffset: d,
            minuteET: m,
            tradeDayOffset: td,
            timestamp: BarGenerator.easternTimestamp(dayOffset: d, minuteET: m),
            netLiquidation: KDMath.r2(computed.baseNetLiq + totalPnL),
            dayPnL: KDMath.r2(totalPnL),
            realizedPnL: KDMath.r2(realized),
            isTradingDay: BarGenerator.isTradingDay(dayOffset: d)
        )
    }

    /// Reconstructs the held positions as they stood at any historical replay moment (`KD.positionsAt`).
    public static func positionsAt(
        dayOffset rawDay: Int = 0,
        minuteET rawMinute: Int = canonicalMinuteET
    ) -> [Position] {
        let (d, m) = clampReplayMoment(dayOffset: rawDay, minuteET: rawMinute)
        let computed = pnlByPositionAt(dayOffset: d, minuteET: m)
        let held = heldPositionsAt(dayOffset: d, minuteET: m)
        let td = BarGenerator.tradeDateOffset(dayOffset: d, minuteET: m)
        let priorDay = BarGenerator.previousTradingDay(before: td)
        let priorCloseMinute = BarGenerator.closeMinuteET(dayOffset: priorDay)

        return held.compactMap { h in
            let posContract: Contract? = h.seed.isOption ? heldTSLAPutContract : contract(for: h.seed.symbol)
            guard let posContract else { return nil }
            let last = positionValueAt(h.seed, dayOffset: d, minuteET: m)
            let unrealized = KDMath.r2((last - h.averagePrice) * Double(h.quantity * h.seed.multiplier))
            let dayPnL = KDMath.r2(computed.byId[h.seed.id] ?? 0.0)
            let previousClose = td == 0
                ? h.seed.previousClose
                : positionValueAt(h.seed, dayOffset: priorDay, minuteET: priorCloseMinute)
            let realized = rawFills
                .filter { f in
                    f.positionId == h.seed.id && f.tradeDayOffset == td && (f.dayOffset, f.minuteET) <= (d, m)
                }
                .compactMap(\.realizedPnL)
            return try? Position(
                id: h.seed.id,
                accountId: accountId,
                contract: posContract,
                quantity: h.quantity,
                averagePrice: h.averagePrice,
                marketPrice: last,
                previousClose: previousClose,
                dayPnL: dayPnL,
                unrealizedPnL: unrealized,
                realizedPnL: realized.isEmpty ? nil : KDMath.r2(realized.reduce(0.0, +)),
                greeks: h.seed.isOption ? ChainAndBookGenerator.heldOptionGreeks(dayOffset: d, minuteET: m) : nil
            )
        }
    }

    /// The events of a trade date never change: each date is put together once.
    private static let timelineEventsCache = Mutex<[Int: [CanonicalTimelineEvent]]>([:])

    /// Timeline pin events for trade date `tradeDayOffset` (`8:00 PM` evening before to `8:00 PM` ET), oldest first (`KD.events`).
    public static func timelineEvents(tradeDayOffset: Int = 0) -> [CanonicalTimelineEvent] {
        if let cached = timelineEventsCache.withLock({ $0[tradeDayOffset] }) {
            return cached
        }

        var events: [CanonicalTimelineEvent] = []

        func appendIfMatching(
            day: Int,
            minute: Int,
            kind: CanonicalTimelineEventKind,
            symbol: String?,
            text: String,
            ref: String
        ) {
            guard BarGenerator.tradeDateOffset(dayOffset: day, minuteET: minute) == tradeDayOffset else {
                return
            }
            events.append(
                CanonicalTimelineEvent(
                    dayOffset: day,
                    minuteET: minute,
                    timestamp: BarGenerator.easternTimestamp(dayOffset: day, minuteET: minute),
                    kind: kind,
                    symbol: symbol,
                    text: text,
                    referenceId: ref
                )
            )
        }

        func typeWord(_ code: String) -> String {
            switch code {
            case "LMT": return "limit"
            case "MKT": return "market"
            case "STP": return "stop"
            case "STP LMT": return "stop limit"
            case "TRAIL": return "trailing stop"
            case "MOC": return "market on close"
            case "LOC": return "limit on close"
            default: return code
            }
        }

        for f in rawFills {
            let verb = (f.side == .buy) ? "Bought" : "Sold"
            appendIfMatching(
                day: f.dayOffset,
                minute: f.minuteET,
                kind: .fill,
                symbol: f.underlyingSymbol,
                text: "\(verb) \(f.quantity) \(f.symbolLabel) @ \(KeelFormat.decimal(f.price, decimals: 2))",
                ref: f.id
            )
        }

        // Cancelled orders exist for today (`tradeDayOffset == 0`) only; no past day ever carries a cancelled-order mark (`ANSWERS.md`, `PLAN.md` T23 §1).
        if tradeDayOffset == 0 {
            for c in cancelledOrders where c.dayOffset == 0 {
                let px = c.limitPrice ?? c.auxPrice
                let pxSuffix = px.map { " \(KeelFormat.decimal($0, decimals: 2))" } ?? ""
                appendIfMatching(
                    day: c.dayOffset,
                    minute: c.minuteET,
                    kind: .cancel,
                    symbol: c.contract.symbol,
                    text: "\(c.reason) \u{00B7} \(c.side.label) \(typeWord(c.orderType))\(pxSuffix) \u{00D7} \(c.quantity) \(c.contract.symbol)",
                    ref: c.id
                )
            }
        }

        for n in notifications {
            let mappedKind: CanonicalTimelineEventKind?
            switch n.kind {
            case .reject, .order: mappedKind = .order
            case .priceAlert, .optionRisk: mappedKind = .alert
            case .connection, .system: mappedKind = .connection
            case .fill: mappedKind = nil
            }
            guard let mappedKind else { continue }
            let wall = EasternWallTime(date: n.timestamp)
            appendIfMatching(
                day: wall.calendarDate.mockDayOffset,
                minute: wall.minuteOfDay,
                kind: mappedKind,
                symbol: n.symbol,
                text: n.title,
                ref: n.id
            )
        }

        for h in NewsAndScannerDataset.allHeadlines {
            appendIfMatching(
                day: h.dayOffset,
                minute: h.minuteET,
                kind: .news,
                symbol: h.relatedSymbols.first,
                text: h.headline,
                ref: h.id
            )
        }

        events.sort { lhs, rhs in
            if lhs.dayOffset != rhs.dayOffset { return lhs.dayOffset < rhs.dayOffset }
            return lhs.minuteET < rhs.minuteET
        }
        let finalized = events
        timelineEventsCache.withLock { $0[tradeDayOffset] = finalized }
        return finalized
    }

    /// Trade-date summary info (`KD.dayInfo`).
    public static func dayInfo(tradeDayOffset offset: Int = 0) -> CanonicalTradeDayInfo {
        let td = TradeDate(mockDayOffset: offset)
        let trading = BarGenerator.isTradingDay(dayOffset: offset)
        let source: DataSourceTag = offset >= 0 ? .ibGateway : (offset == -1 ? .recordedByKeel : .ibStatement)
        let prevDay = TradeDate(mockDayOffset: offset - 1)
        let eveMin = BarGenerator.eveningStartMinuteET(dayOffset: offset - 1)
        let startsAt = trading ? EasternWallTime(calendarDate: prevDay, minuteOfDay: eveMin) : nil
        let startsLabel = trading ? "\(prevDay.weekday.shortName) \(KeelFormat.timeOfDay(minute: eveMin))" : nil

        let sessionLabels: [SessionKind: String] = [
            .early: "Early",
            .overnight: "Overnight",
            .pre: "Pre-market",
            .regular: "Regular",
            .after: "After-hours"
        ]
        let sessions: [CanonicalTradeDaySession] = BarGenerator.tradeDateSessionSpans(forTradeDay: offset)
            .filter { $0.session != .closed }
            .map { span in
                let hoursLong = Double((span.endDay - span.startDay) * 1_440 + span.endMinute - span.startMinute) / 60.0
                return CanonicalTradeDaySession(
                    session: span.session,
                    label: sessionLabels[span.session] ?? span.session.rawValue,
                    startDayOffset: span.startDay,
                    startMinuteET: span.startMinute,
                    endDayOffset: span.endDay,
                    endMinuteET: span.endMinute,
                    timeRangeText: "\(KeelFormat.timeOfDay(minute: span.startMinute)) \u{2013} \(KeelFormat.timeOfDay(minute: span.endMinute))",
                    durationHours: hoursLong
                )
            }

        return CanonicalTradeDayInfo(
            offset: offset,
            tradeDate: td,
            label: td.label,
            shortLabel: td.shortLabel,
            isTradingDay: trading,
            isHalfDay: BarGenerator.isHalfDay(dayOffset: offset),
            holidayName: BarGenerator.holidayName(dayOffset: offset),
            closeMinuteET: trading ? BarGenerator.closeMinuteET(dayOffset: offset) : nil,
            dayPnL: BarGenerator.historicalDayPnL(dayOffset: offset),
            fillsCount: (executionsByTradeDay[offset] ?? []).count,
            eventsCount: timelineEvents(tradeDayOffset: offset).count,
            source: source,
            startsAt: startsAt,
            startsLabel: startsLabel,
            sessions: sessions
        )
    }

    /// Monthly replay P&L calendar grid (Sunday-first weeks; `month` is `1...12`, `KD.calendar`).
    public static func replayCalendar(year: Int = 2026, month: Int = 12) -> [[CanonicalCalendarDayCell]] {
        let clampedMonth = KDMath.clampInt(month, 1, 12)
        let firstOffset = TradeDate(year: year, month: clampedMonth, day: 1).mockDayOffset
        let endOffset = TradeDate(year: year, month: clampedMonth + 1, day: 1).mockDayOffset
        var weekStart = firstOffset - BarGenerator.weekdayIndex(dayOffset: firstOffset)
        var weeks: [[CanonicalCalendarDayCell]] = []

        while weekStart < endOffset {
            let week = (0..<7).map { i -> CanonicalCalendarDayCell in
                let d = weekStart + i
                let td = TradeDate(mockDayOffset: d)
                return CanonicalCalendarDayCell(
                    dayOfMonth: td.day,
                    dayOffset: d,
                    tradeDate: td,
                    isTradingDay: BarGenerator.isTradingDay(dayOffset: d),
                    isHalfDay: BarGenerator.isHalfDay(dayOffset: d),
                    holidayName: BarGenerator.holidayName(dayOffset: d),
                    dayPnL: BarGenerator.historicalDayPnL(dayOffset: d),
                    isInDisplayedMonth: d >= firstOffset && d < endOffset
                )
            }
            weeks.append(week)
            weekStart += 7
        }
        return weeks
    }
}
