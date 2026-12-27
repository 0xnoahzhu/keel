import Foundation

// MARK: - Alert Subject

/// High-level subject category determining which condition groups appear in the `New Alert` grid (`ALERTS2.md`, `alertwin.js` `subjOf`).
public enum AlertSubjectCategory: String, Sendable, Hashable, Codable, CaseIterable {
    case symbol = "sym"
    case stockPosition = "pos"
    case option = "opt"
    case account = "acct"
}

/// Target instrument, position, option contract, or account watched by an alert (`ALERTS2.md`, `ALERTS.md` §2.3, `ANSWERS.md` Q2).
public enum AlertSubject: Sendable, Hashable, Codable {
    /// A US stock or ETF symbol (or US index only when explicitly enabled via setting `allowIndexAlerts: true`).
    case symbol(Contract)
    /// A held US stock or ETF position (`"My NVDA Position"`).
    case stockPosition(Position)
    /// A listed US option contract, optionally paired with the user's held option position (`"TSLA Dec 18 340 P"`).
    case option(contract: Contract, position: Position?)
    /// The connected IB trading account (`"My Account"`).
    case account

    /// Validates and constructs an `AlertSubject` for a contract, rejecting indices unless `allowIndex` is `true` (`ANSWERS.md` Q2 & Q5).
    public static func forContract(
        _ contract: Contract,
        position: Position? = nil,
        allowIndex: Bool = false
    ) throws(DomainScopeError) -> AlertSubject {
        if contract.kind == .index && !allowIndex {
            throw .indexCannotCarryAlert(symbol: contract.symbol)
        }
        if contract.kind == .option {
            return .option(contract: contract, position: position)
        }
        if let position, position.contract.kind != .option {
            return .stockPosition(position)
        }
        return .symbol(contract)
    }

    /// Convenience factory building a US stock `AlertSubject` (`SMART`, `USD`).
    public static func stock(_ symbol: String, name: String? = nil, minTick: Double = 0.01) throws(DomainScopeError) -> AlertSubject {
        let contract = try Contract(symbol: symbol, name: name, kind: .stock, minTick: minTick)
        return .symbol(contract)
    }

    /// Convenience factory building an `AlertSubject` from a held `Position` (routing stock/ETF positions to `.stockPosition` and option positions to `.option`).
    public static func forPosition(_ position: Position) -> AlertSubject {
        if position.contract.kind == .option {
            return .option(contract: position.contract, position: position)
        }
        return .stockPosition(position)
    }

    /// Validates this subject against `allowIndexAlerts` (`ANSWERS.md` Q2).
    public func validateScope(allowIndexAlerts: Bool = false) throws(DomainScopeError) {
        if let contract, contract.kind == .index && !allowIndexAlerts {
            throw .indexCannotCarryAlert(symbol: contract.symbol)
        }
    }

    /// Subject category governing group visibility and ordering in the `New Alert` sheet (`alertwin.js` `groupsFor`).
    public var category: AlertSubjectCategory {
        switch self {
        case .symbol:
            return .symbol
        case .stockPosition:
            return .stockPosition
        case .option:
            return .option
        case .account:
            return .account
        }
    }

    /// Primary `Contract` associated with this subject (`nil` for `.account`).
    public var contract: Contract? {
        switch self {
        case .symbol(let contract):
            return contract
        case .stockPosition(let position):
            return position.contract
        case .option(let contract, _):
            return contract
        case .account:
            return nil
        }
    }

    /// Held `Position` associated with this subject, if any.
    public var position: Position? {
        switch self {
        case .symbol, .account:
            return nil
        case .stockPosition(let position):
            return position
        case .option(_, let position):
            return position
        }
    }

    /// Underlying US ticker symbol (`"NVDA"`, `"TSLA"`), or `nil` for `.account`.
    public var underlyingSymbol: String? {
        contract?.symbol
    }

    /// Minimum tick increment for price rounding and re-arm band calculations.
    public var minTick: Double {
        let tick = contract?.minTick ?? 0.01
        return (tick.isFinite && tick > 0) ? tick : 0.01
    }

    /// A price of this subject as Keel shows it. The price decides, not the step of the contract (`A115`).
    public func priceText(_ price: Double?) -> String {
        KeelFormat.price(price, isOption: contract?.kind == .option)
    }

    /// Header title in the `New Alert` sheet (`"NVDA"`, `"My NVDA Position"`, `"TSLA Dec 18 340 P"`, `"My Account"`).
    public var title: String {
        switch self {
        case .symbol(let contract):
            return contract.displayLabel
        case .stockPosition(let position):
            return "My \(position.contract.symbol) Position"
        case .option(let contract, _):
            return contract.displayLabel
        case .account:
            return "My Account"
        }
    }

    /// Inline lowercase/short label (`"NVDA"`, `"My NVDA position"`, `"TSLA Dec 18 340 P"`, `"My account"`).
    public var shortTitle: String {
        switch self {
        case .symbol(let contract):
            return contract.displayLabel
        case .stockPosition(let position):
            return "My \(position.contract.symbol) position"
        case .option(let contract, _):
            return contract.displayLabel
        case .account:
            return "My account"
        }
    }
}

// MARK: - Condition Primitives & Parameter Values

/// Quote price field watched by a price-based alert (`ALERTS.md` §2.2, §4.1).
public enum AlertPriceBasis: String, Sendable, Hashable, Codable, CaseIterable {
    case last = "last"
    case bid = "bid"
    case ask = "ask"
    case midpoint = "mid"
    case mark = "mark"

    public var label: String {
        switch self {
        case .last: return "Last"
        case .bid: return "Bid"
        case .ask: return "Ask"
        case .midpoint: return "Mid"
        case .mark: return "IB Mark"
        }
    }

    public var proseWords: String {
        switch self {
        case .last: return "last price"
        case .bid: return "bid"
        case .ask: return "ask"
        case .midpoint: return "midpoint"
        case .mark: return "IB mark"
        }
    }

    /// Resolves the watched price from a `Quote` (`0` or negative bid/ask is treated as absent per `ALERT-CONDITIONS.md`).
    public func extractPrice(from quote: Quote) -> Double? {
        switch self {
        case .last:
            guard let v = quote.last, v > 0 else { return nil }
            return v
        case .bid:
            guard let v = quote.bid, v > 0 else { return nil }
            return v
        case .ask:
            guard let v = quote.ask, v > 0 else { return nil }
            return v
        case .midpoint:
            return quote.midpoint
        case .mark:
            guard let v = quote.markPrice, v > 0 else { return nil }
            return v
        }
    }
}

/// Indicator evaluation timing (`ALERTS.md` §2.3, `ALERT-CONDITIONS.md` §Indicators).
public enum AlertIndicatorTriggerTiming: String, Sendable, Hashable, Codable, CaseIterable {
    case onBarClose = "close"
    case live = "live"

    public var label: String {
        switch self {
        case .onBarClose: return "When a Bar Closes"
        case .live: return "Live"
        }
    }
}

/// Scheduled reminder choices for the `At a Time` (`time`) event condition (`ALERTS2.md`, `alertwin.js`).
public enum AlertReminderTiming: String, Sendable, Hashable, Codable, CaseIterable {
    case minutesBeforeClose15 = "close15"
    case minutesBeforeClose30 = "close30"
    case minutesBeforeOpen5 = "open5"
    case at1530ET = "t1530"

    /// How many minutes a reminder can be late, because Keel was just started or came back from an outage.
    static let graceMinutes = 5

    public var sentencePhrase: String {
        switch self {
        case .minutesBeforeClose15: return "15 minutes before the close"
        case .minutesBeforeClose30: return "30 minutes before the close"
        case .minutesBeforeOpen5: return "5 minutes before the open"
        case .at1530ET: return "at 3:30 PM ET"
        }
    }

    public var shortPhrase: String {
        switch self {
        case .minutesBeforeClose15: return "15 min before the close"
        case .minutesBeforeClose30: return "30 min before the close"
        case .minutesBeforeOpen5: return "5 min before the open"
        case .at1530ET: return "at 3:30 PM ET"
        }
    }

    /// Computes the Eastern minute-of-day (`0..<1440`) on `tradeDate`, honoring 1:00 PM half-days (`780`) and custom schedules (`ALERTS2.md`).
    public func targetMinuteET(on tradeDate: TradeDate, schedule: SessionSchedule = .usEquities) -> Int? {
        guard schedule.isTradingDay(tradeDate) else { return nil }
        switch self {
        case .minutesBeforeClose15:
            guard let close = schedule.regularCloseMinute(on: tradeDate) else { return nil }
            return close - 15
        case .minutesBeforeClose30:
            guard let close = schedule.regularCloseMinute(on: tradeDate) else { return nil }
            return close - 30
        case .minutesBeforeOpen5:
            guard let open = schedule.regularOpenMinute(on: tradeDate) else { return nil }
            return open - 5
        case .at1530ET:
            return 15 * 60 + 30
        }
    }
}

/// Complete parsed timing for `.reminderAtTime`, supporting the four fixed choices, any custom `tHHMM` time in New York
/// (`t0000`..`t2359`, with `t1530` identical to `.at1530ET`), and preserving unknown future values without silent fallback (`A162`).
public enum AlertReminderSpec: Sendable, Hashable {
    case minutesBeforeClose15
    case minutesBeforeClose30
    case minutesBeforeOpen5
    case atMinuteET(Int)
    case unknown(String)

    /// Parses the `.choice(raw)` stored in `AlertFieldKey.value`.
    /// - `nil` (missing parameter on a newly constructed rule) defaults to `.minutesBeforeClose15`.
    /// - Any unrecognized non-nil string (e.g. `"t9999"` from a newer version) returns `.unknown(raw)` and never fires.
    public static func parse(_ raw: String?) -> AlertReminderSpec {
        guard let raw else { return .minutesBeforeClose15 }
        switch raw {
        case AlertReminderTiming.minutesBeforeClose15.rawValue:
            return .minutesBeforeClose15
        case AlertReminderTiming.minutesBeforeClose30.rawValue:
            return .minutesBeforeClose30
        case AlertReminderTiming.minutesBeforeOpen5.rawValue:
            return .minutesBeforeOpen5
        default:
            if let minute = parseCustomChoice(raw) {
                return .atMinuteET(minute)
            }
            return .unknown(raw)
        }
    }

    /// Parses `"tHHMM"` (`0000`...`2359`) into Eastern minute-of-day (`0..<1440`).
    public static func parseCustomChoice(_ raw: String) -> Int? {
        let bytes = Array(raw.utf8)
        guard bytes.count == 5, bytes[0] == UInt8(ascii: "t") else { return nil }
        for i in 1..<5 where bytes[i] < UInt8(ascii: "0") || bytes[i] > UInt8(ascii: "9") {
            return nil
        }
        let hour = Int(bytes[1] - UInt8(ascii: "0")) * 10 + Int(bytes[2] - UInt8(ascii: "0"))
        let minute = Int(bytes[3] - UInt8(ascii: "0")) * 10 + Int(bytes[4] - UInt8(ascii: "0"))
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    /// Canonical stored `.choice` value for an Eastern minute-of-day (`"t0945"`, `"t1530"`, `"t2100"`).
    public static func choiceValue(forMinuteET minute: Int) -> String {
        let norm = ((minute % 1_440) + 1_440) % 1_440
        let h = norm / 60
        let m = norm % 60
        let hh = h < 10 ? "0\(h)" : "\(h)"
        let mm = m < 10 ? "0\(m)" : "\(m)"
        return "t\(hh)\(mm)"
    }

    /// Fixed choice when this spec is one of the four built-in menu entries.
    public var fixedTiming: AlertReminderTiming? {
        switch self {
        case .minutesBeforeClose15: return .minutesBeforeClose15
        case .minutesBeforeClose30: return .minutesBeforeClose30
        case .minutesBeforeOpen5: return .minutesBeforeOpen5
        case .atMinuteET(930): return .at1530ET
        default: return nil
        }
    }

    public var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }

    public var customMinuteET: Int? {
        if case .atMinuteET(let minute) = self { return minute }
        return nil
    }

    /// Canonical English sentence phrase (always New York 12-hour; converted at the display door).
    public var sentencePhrase: String {
        switch self {
        case .minutesBeforeClose15: return AlertReminderTiming.minutesBeforeClose15.sentencePhrase
        case .minutesBeforeClose30: return AlertReminderTiming.minutesBeforeClose30.sentencePhrase
        case .minutesBeforeOpen5: return AlertReminderTiming.minutesBeforeOpen5.sentencePhrase
        case .atMinuteET(let m): return "at \(KeelFormat.timeOfDay(minute: m)) ET"
        case .unknown: return "cannot be read"
        }
    }

    /// Canonical English short phrase used in `AlertRule.summaryText`.
    public var shortPhrase: String {
        switch self {
        case .minutesBeforeClose15: return AlertReminderTiming.minutesBeforeClose15.shortPhrase
        case .minutesBeforeClose30: return AlertReminderTiming.minutesBeforeClose30.shortPhrase
        case .minutesBeforeOpen5: return AlertReminderTiming.minutesBeforeOpen5.shortPhrase
        case .atMinuteET(let m): return "at \(KeelFormat.timeOfDay(minute: m)) ET"
        case .unknown: return "cannot be read"
        }
    }

    /// Single source of truth for the exact `Date` when this reminder is due on `tradeDate`, shared by the evaluator,
    /// missed-alert scanner, alert sentence, and New Alert next-sounding line (`A162`).
    ///
    /// - Returns `nil` on non-trading days or for `.unknown`.
    /// - Fixed close/open choices resolve on `tradeDate` honoring early closes.
    /// - Custom `tHHMM` resolves inside `tradeDate` via `schedule.momentInsideTradeDate(_:minuteET:)`:
    ///   evening times (e.g. 8:00 PM–11:59 PM ET) lie on the evening before `tradeDate` (Sunday for Monday,
    ///   holiday evening for the day after a holiday; Friday evening has no trading day).
    public func dueDate(on tradeDate: TradeDate, schedule: SessionSchedule = .usEquities) -> Date? {
        guard schedule.isTradingDay(tradeDate) else { return nil }
        switch self {
        case .minutesBeforeClose15:
            guard let min = AlertReminderTiming.minutesBeforeClose15.targetMinuteET(on: tradeDate, schedule: schedule) else { return nil }
            return tradeDate.easternDate(minuteOfDay: min)
        case .minutesBeforeClose30:
            guard let min = AlertReminderTiming.minutesBeforeClose30.targetMinuteET(on: tradeDate, schedule: schedule) else { return nil }
            return tradeDate.easternDate(minuteOfDay: min)
        case .minutesBeforeOpen5:
            guard let min = AlertReminderTiming.minutesBeforeOpen5.targetMinuteET(on: tradeDate, schedule: schedule) else { return nil }
            return tradeDate.easternDate(minuteOfDay: min)
        case .atMinuteET(let minute):
            return schedule.momentInsideTradeDate(tradeDate, minuteET: minute)
        case .unknown:
            return nil
        }
    }

    /// The next trading day and exact `Date` strictly after `now` when this reminder will sound (`A162`).
    public func nextDue(after now: Date, schedule: SessionSchedule = .usEquities) -> (tradeDate: TradeDate, due: Date)? {
        guard !isUnknown else { return nil }
        var td = schedule.tradeDate(at: now)
        for _ in 0..<14 {
            if let due = dueDate(on: td, schedule: schedule), due > now {
                return (td, due)
            }
            td = schedule.nextTradingDay(after: td)
        }
        return nil
    }
}

/// Editable parameter field keys used across the 33-cell / 44-kind `ALERTS2.md` catalog (`alertwin.js`).
public enum AlertFieldKey: String, Sendable, Hashable, Codable, CaseIterable {
    /// Primary numeric or choice value (`v` in `alertwin.js`).
    case value = "v"
    /// Lower bound of `Enters a Range` (`lo`).
    case low = "lo"
    /// Upper bound of `Enters a Range` (`hi`).
    case high = "hi"
    /// Direction choice (`"up"` / `"down"`).
    case direction = "d"
    /// Moving-average period (`n`, e.g. `20`).
    case period = "n"
    /// Intraday indicator bar interval (`"5m"` or `"1h"`).
    case interval = "iv"
    /// Fast-move window in minutes (`5` or `3`).
    case windowMinutes = "w"
}

/// Typed value stored for one `AlertFieldKey` inside `AlertParameterValues`.
public enum AlertParameterValue: Sendable, Hashable, Codable {
    case number(Double)
    case choice(String)

    public var numberValue: Double? {
        switch self {
        case .number(let x):
            return x
        case .choice(let s):
            return Double(s)
        }
    }

    public var choiceValue: String? {
        switch self {
        case .choice(let s):
            return s
        case .number(let x):
            if x.rounded() == x {
                return String(Int(x))
            }
            return String(x)
        }
    }
}

/// Dictionary-backed parameter bag for an `AlertCondition`, preserving `Sendable`, `Hashable`, and `Codable`.
public struct AlertParameterValues: Sendable, Hashable, Codable, ExpressibleByDictionaryLiteral {
    public private(set) var storage: [AlertFieldKey: AlertParameterValue]

    public init(_ storage: [AlertFieldKey: AlertParameterValue] = [:]) {
        self.storage = storage
    }

    public init(dictionaryLiteral elements: (AlertFieldKey, AlertParameterValue)...) {
        var map: [AlertFieldKey: AlertParameterValue] = [:]
        for (key, val) in elements {
            map[key] = val
        }
        self.storage = map
    }

    public subscript(key: AlertFieldKey) -> AlertParameterValue? {
        get { storage[key] }
        set { storage[key] = newValue }
    }

    public func number(for key: AlertFieldKey, default fallback: Double? = nil) -> Double? {
        storage[key]?.numberValue ?? fallback
    }

    public func int(for key: AlertFieldKey, default fallback: Int? = nil) -> Int? {
        if let num = storage[key]?.numberValue, num.isFinite {
            return Int(num.rounded())
        }
        return fallback
    }

    public func choice(for key: AlertFieldKey, default fallback: String? = nil) -> String? {
        storage[key]?.choiceValue ?? fallback
    }

    /// Merges overrides onto this parameter map.
    public func merging(_ overrides: AlertParameterValues) -> AlertParameterValues {
        var copy = storage
        for (k, v) in overrides.storage {
            copy[k] = v
        }
        return AlertParameterValues(copy)
    }
}

// MARK: - Alert Condition

/// Concrete alert condition pairing a catalog `AlertKindId` with its user-chosen parameters and reference snapshot (`ALERTS2.md`, `ALERTS.md`).
public struct AlertCondition: Sendable, Hashable, Codable {
    public let kind: AlertKindId
    public let parameters: AlertParameterValues
    public let priceBasis: AlertPriceBasis?
    public let indicatorTiming: AlertIndicatorTriggerTiming
    /// Optional fixed reference level captured when the alert was created (e.g. working stop price, option breakeven, or today's high/low).
    public let capturedReferencePrice: Double?

    public init(
        kind: AlertKindId,
        parameters: AlertParameterValues = [:],
        priceBasis: AlertPriceBasis? = nil,
        indicatorTiming: AlertIndicatorTriggerTiming = .onBarClose,
        capturedReferencePrice: Double? = nil
    ) {
        self.kind = kind
        self.parameters = parameters
        self.priceBasis = priceBasis
        self.indicatorTiming = indicatorTiming
        self.capturedReferencePrice = capturedReferencePrice
    }

    /// Convenience constructor for `Rises Above` (`up`) or custom price basis (`bid`).
    public static func priceAbove(_ level: Double, basis: AlertPriceBasis = .last) -> AlertCondition {
        let kind: AlertKindId = (basis == .bid) ? .bidRisesAbove : .risesAbove
        return AlertCondition(
            kind: kind,
            parameters: [.value: .number(level)],
            priceBasis: basis
        )
    }

    /// Convenience constructor for `Falls Below` (`down`) or custom price basis (`ask`).
    public static func priceBelow(_ level: Double, basis: AlertPriceBasis = .last) -> AlertCondition {
        let kind: AlertKindId = (basis == .ask) ? .askFallsBelow : .fallsBelow
        return AlertCondition(
            kind: kind,
            parameters: [.value: .number(level)],
            priceBasis: basis
        )
    }

    /// Builds a one-gesture chart right-click / `⌥`-click `"Alert at <price>"` condition, snapping to `snapStep` (`0.05` default per `ALERTS2.md` §Choices) and choosing side from `currentLast`.
    public static func instantChartAlert(
        pointerPrice: Double,
        currentLast: Double,
        snapStep: Double = 0.05
    ) -> AlertCondition {
        let step = (snapStep.isFinite && snapStep > 0) ? snapStep : 0.05
        let safePointer = (pointerPrice.isFinite && pointerPrice > 0) ? pointerPrice : max(step, currentLast)
        let snapped = AlertKindCatalog.snapToTick(safePointer, minTick: step)
        if snapped >= currentLast {
            return .priceAbove(snapped, basis: .last)
        } else {
            return .priceBelow(snapped, basis: .last)
        }
    }

    /// Returns a copy with an updated parameter value (applying the `alertwin.js` RSI `70 <-> 30` smart toggle when switching `up <-> down`).
    public func updatingParameter(_ key: AlertFieldKey, to newValue: AlertParameterValue) -> AlertCondition {
        var next = parameters
        next[key] = newValue
        if kind == .rsi,
           key == .direction,
           let dir = newValue.choiceValue,
           let currentLevel = parameters.number(for: .value),
           (abs(currentLevel - 70.0) < 1e-9 || abs(currentLevel - 30.0) < 1e-9) {
            next[.value] = .number(dir == "up" ? 70.0 : 30.0)
        }
        return AlertCondition(
            kind: kind,
            parameters: next,
            priceBasis: priceBasis,
            indicatorTiming: indicatorTiming,
            capturedReferencePrice: capturedReferencePrice
        )
    }

    /// Indicator `BarInterval` (`5m` or `1h`, defaulting to `1h` per `ALERTS2.md`).
    public var indicatorBarInterval: BarInterval {
        switch parameters.choice(for: .interval) {
        case "5m":
            return .minute5
        case "15m":
            return .minute15
        case "1m":
            return .minute1
        case "1D":
            return .day1
        default:
            return .hour1
        }
    }
}

// MARK: - Subject Context for Smart Defaults, Sentences & Preview

/// Live market, position, order, account, and historical context for a single `AlertSubject` (`alertwin.js` `ctxOf`).
public struct AlertSubjectContext: Sendable, Hashable {
    public let subject: AlertSubject
    /// Quote for the stock/ETF (or option contract when `subject` is `.option` and `optionQuote` is omitted).
    public let quote: Quote?
    /// Explicit option quote when `subject` is `.option` (`quote` then holds the underlying stock/ETF quote).
    public let optionQuote: Quote?
    /// Held stock or option position (resolved from `subject.position` when omitted).
    public let position: Position?
    /// Price of a working stop or trailing-stop order protecting `position` (`nil` if none).
    public let workingStopPrice: Double?
    /// Account snapshot (`DU0000000`).
    public let account: AccountFigures?
    /// Up to 60 daily bars for 20-day average move and `MA`/`EMA` calculations.
    public let dailyBars: [Bar]
    /// Up to 10 trading days of 5-minute bars (filtered or raw) for fast-move defaults and preview warmup.
    public let fiveMinuteBars: [Bar]
    /// Today's 1-minute bars for 3-minute fast-move preview.
    public let oneMinuteBars: [Bar]
    /// Days to expiration for an option subject (`e.g. 14` for `TSLA Dec 18`).
    public let optionDaysToExpiry: Int?
    /// Short expiration label for an option subject (`e.g. "Dec 18"`).
    public let optionExpiryLabel: String?
    /// Enabled IB news provider codes (empty when the login has no news subscription, dimming `New Headline`).
    public let newsProviders: [String]
    /// Current New York trade date.
    public let currentTradeDate: TradeDate
    /// Schedule for the subject.
    public let schedule: SessionSchedule

    public init(
        subject: AlertSubject,
        quote: Quote? = nil,
        optionQuote: Quote? = nil,
        position: Position? = nil,
        workingStopPrice: Double? = nil,
        account: AccountFigures? = nil,
        dailyBars: [Bar] = [],
        fiveMinuteBars: [Bar] = [],
        oneMinuteBars: [Bar] = [],
        optionDaysToExpiry: Int? = nil,
        optionExpiryLabel: String? = nil,
        newsProviders: [String] = ["BRFG", "DJNL", "BRFUPDN"],
        currentTradeDate: TradeDate,
        schedule: SessionSchedule? = nil
    ) {
        self.subject = subject
        self.quote = quote
        self.optionQuote = optionQuote
        self.position = position ?? subject.position
        self.workingStopPrice = workingStopPrice
        self.account = account
        self.dailyBars = dailyBars
        self.fiveMinuteBars = fiveMinuteBars
        self.oneMinuteBars = oneMinuteBars
        self.optionDaysToExpiry = optionDaysToExpiry
        self.optionExpiryLabel = optionExpiryLabel ?? subject.contract?.option?.shortExpiryLabel
        self.newsProviders = newsProviders
        self.currentTradeDate = currentTradeDate
        if let schedule {
            self.schedule = schedule
        } else if let contract = subject.contract {
            if contract.kind == .option && contract.tradingHours == nil && contract.liquidHours == nil {
                // Preview bars on an option subject are the underlying US stock/ETF's intraday bars (ALERTS2.md §Sentences).
                self.schedule = .usEquities
            } else {
                self.schedule = SessionSchedule.schedule(for: contract)
            }
        } else {
            self.schedule = .usEquities
        }
    }

    /// Underlying stock/ETF quote (`quote`).
    public var underlyingQuote: Quote? {
        quote
    }

    /// Option contract quote if `subject` is `.option`.
    public var resolvedOptionQuote: Quote? {
        optionQuote
    }

    /// Computed option breakeven price (`strike - premium` for Put, `strike + premium` for Call, `ALERTS2.md` §Defaults).
    /// `nil` while nobody has said what the option costs: the strike alone is no breakeven.
    public var optionBreakevenPrice: Double? {
        guard case .option(let contract, let pos) = subject,
              let opt = contract.option else {
            return nil
        }
        guard let premium = pos?.averagePrice ?? optionQuote?.midpoint ?? optionQuote?.markPrice ?? optionQuote?.last,
              premium.isFinite else { return nil }
        let raw = (opt.right == .put) ? (opt.strike - premium) : (opt.strike + premium)
        return (raw * 100.0).rounded() / 100.0
    }

    /// The days to the expiry as `OptionExpiryTime` counts them at the moment of the caller; without them, from `currentTradeDate`.
    public var resolvedDaysToExpiry: Int {
        if let optionDaysToExpiry {
            return max(0, optionDaysToExpiry)
        }
        if let expiryStr = subject.contract?.option?.expiry,
           let expiryDate = TradeDate(yyyymmdd: expiryStr) {
            return max(0, expiryDate.calendarDays(from: currentTradeDate))
        }
        return 7
    }
}
