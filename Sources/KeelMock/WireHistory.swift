import Foundation
import KeelDomain

/// What a Gateway answers to a request for the past: bars, sessions, ticks. Computed from the scenario's price paths and from
/// the trades a test made since; the same request always has the same answer.
struct WireHistory {
    struct Refusal: Error {
        let code: Int
        let text: String

        init(_ code: Int, _ text: String) {
            self.code = code
            self.text = text
        }

        static func service(_ text: String) -> Refusal {
            Refusal(162, "Historical Market Data Service error message:\(text)")
        }
    }

    enum Size: Hashable {
        case seconds(Int), day, week, month

        init?(_ text: String) {
            if text == "1W" { self = .week; return }
            if text == "1M" { self = .month; return }
            let words = text.split(separator: " ")
            guard words.count == 2, let count = Int(words[0]) else { return nil }
            switch (count, words[1]) {
            case (1, "secs"), (5, "secs"), (10, "secs"), (15, "secs"), (30, "secs"): self = .seconds(count)
            case (1, "min"), (2, "mins"), (3, "mins"), (5, "mins"), (10, "mins"), (15, "mins"), (20, "mins"), (30, "mins"):
                self = .seconds(count * 60)
            case (1, "hour"), (2, "hours"), (3, "hours"), (4, "hours"), (8, "hours"): self = .seconds(count * 3_600)
            case (1, "day"): self = .day
            case (1, "week"): self = .week
            case (1, "month"): self = .month
            default: return nil
            }
        }
    }

    let market: WireScenario
    let now: Date

    // MARK: - Prices of the past

    func path(of instrument: WireInstrument) -> WirePath {
        let source = instrument.option.flatMap { market.instruments[$0.underlying] } ?? instrument
        let hours: WireHours = instrument.kind == .index ? instrument.hours : .stock
        // Nothing is traded after the last session: its last trade is the last price of the quote (A118).
        let lastTrade = market.calendar.lastTraded(hours, isTradedEarly: hours == .stock && source.isTradedEarly, at: market.moment)
        return WirePath(
            seed: WirePath.seed(of: source.symbol), last: source.openingLast, previousClose: source.quote.close,
            volatility: source.kind == .index ? 0.16 : source.impliedVolatility,
            averageVolume: instrument.kind == .option ? NSDecimalNumber(decimal: instrument.quote.volume).doubleValue : source.averageVolume,
            step: 0.01, moment: lastTrade, calendar: market.calendar, hours: hours
        )
    }

    /// The price of an option from the price of the path it follows; `nil` for anything else.
    func pricing(of instrument: WireInstrument) -> ((Double, Date) -> Double)? {
        guard let option = instrument.option else { return nil }
        return { price, instant in
            WireOptionMath.figures(
                spot: price, strike: option.strike, isCall: option.isCall, years: market.years(until: option.expiry, from: instant),
                volatility: option.volatility
            ).price
        }
    }

    /// What the instrument cost at a moment of the past, or `nil` before the path begins.
    func price(of instrument: WireInstrument, at instant: Date) -> Double? {
        if let trade = instrument.prints.last(where: { $0.at <= instant }) { return trade.price }
        let path = path(of: instrument)
        let date = market.calendar.tradeDate(at: instant)
        let distance = market.calendar.tradeDate(at: market.moment).mockDayOffset - date.mockDayOffset
        guard distance >= 0, distance < 4_000, let day = path.days(distance + 1).first(where: { $0.date == date }) else { return nil }
        let price = day.price(at: instant)
        return WireNumber.rounded(pricing(of: instrument)?(price, instant) ?? price, 2)
    }

    // MARK: - Bars

    func bars(for request: WireMessage, of instrument: WireInstrument) -> Result<[WireBar], Refusal> {
        guard let size = Size(request.text("barSizeSetting")) else {
            return .failure(Refusal(321, "Error validating request.-'bP' : cause - Historical data bar size setting is invalid. "
                + "Legal ones are: 1 secs, 5 secs, 10 secs, 15 secs, 30 secs, 1 min, 2 mins, 3 mins, 5 mins, 10 mins, 15 mins, 20 mins, "
                + "30 mins, 1 hour, 2 hours, 3 hours, 4 hours, 8 hours, 1 day, 1W, 1M"))
        }
        let show = request.text("whatToShow")
        if instrument.kind == .option {
            if case .seconds = size {} else {
                return .failure(.service("No data of type EODChart is available for the exchange 'BEST' and the security type 'Option'"))
            }
        }
        if size == .seconds(1), let length = Self.seconds(of: request.text("duration")), length > 2_000 {
            return .failure(.service("Time length exceed max."))
        }
        guard var end = end(of: request) else { return .failure(.service("invalid end date and time")) }
        // Up to now means with what was traded at this very moment.
        if request.text("endDateTime").isEmpty { end.addTimeInterval(0.001) }
        let isRegular = request.flag("useRTH")
        let venue = request.group("contract")?.text("exchange") ?? "SMART"
        guard let dates = dates(request.text("duration"), end: end, instrument, venue: venue, isRegular: isRegular) else {
            return .failure(Refusal(321, "Error validating request.-'bP' : cause - Historical data query duration is invalid."))
        }
        guard let first = dates.first, let last = dates.last else { return .failure(.service("HMDS query returned no data")) }

        let path = path(of: instrument)
        let count = market.calendar.tradeDate(at: market.moment).mockDayOffset - first.mockDayOffset + 1
        var days = path.days(max(1, count)).filter { first <= $0.date && $0.date <= last }
        if let start = TradeDate(yyyymmdd: String(instrument.firstTrade.prefix(8))) { days.removeAll { $0.date < start } }
        var result: [WireBar] = []
        // A duration in seconds needs only the end of what the days hold.
        var missing = Self.seconds(of: request.text("duration")).map(Double.init) ?? .infinity
        for day in days.reversed() where missing > 0 {
            var spans = market.calendar.sessions(of: instrument.hours, on: day.date, venue: venue, regularOnly: isRegular)
            switch size {
            case .seconds(let seconds):
                for (place, span) in spans.enumerated().reversed() {
                    let stop = min(span.end, end, day.end)
                    let start = stop.timeIntervalSince1970 - max(0, missing)
                    let grid = Date(timeIntervalSince1970: missing.isFinite ? floor(start / 3_600) * 3_600 : 0)
                    spans[place] = DateInterval(start: min(span.end, max(span.start, grid)), end: span.end)
                    missing -= max(0, stop.timeIntervalSince(span.start))
                }
                result = path.bars(of: day, spans: spans, seconds: seconds, pricing: pricing(of: instrument)) + result
            case .day, .week, .month:
                guard var whole = path.whole(of: day, spans: spans) else { continue }
                whole.start = day.date.easternDate(minuteOfDay: 0)
                result.append(whole)
            }
        }
        if case .seconds = size {} else { result.reverse() }
        result = withTrades(result, of: instrument, size: size, venue: venue, isRegular: isRegular, end: end)
        if size == .week || size == .month { result = joined(result, by: size) }
        if case .seconds = size {
            result.removeAll { $0.start >= end }
            if let length = Self.seconds(of: request.text("duration")) { result = lastSeconds(length, of: result, until: end, size: size) }
        }
        result = shown(show, result, instrument)
        return result.isEmpty ? .failure(.service("HMDS query returned no data")) : .success(result)
    }

    /// True when `text` specifies an explicit time zone that disagrees with `instrumentZone` (IB refuses with `10314`).
    /// Empty strings and UTC (`yyyyMMdd-HH:mm:ss`, `UTC`, `GMT`) are accepted for every instrument.
    static func hasWrongZone(_ text: String, instrumentZone: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let words = trimmed.split(separator: " ").map(String.init)
        guard words.count == 3 else { return false }
        let upper = words[2].uppercased()
        if upper == "UTC" || upper == "GMT" || upper == "ETC/UTC" || upper == "ETC/GMT" { return false }
        guard let sent = TimeZone(identifier: words[2]), let expected = TimeZone(identifier: instrumentZone) else { return true }
        return sent.identifier != expected.identifier
    }

    static let wrongZoneRefusal = Refusal(
        10_314,
        "End Date/Time: The date, time, or time-zone entered is invalid. The correct format is yyyymmdd hh:mm:ss xx/xxxx "
            + "where yyyymmdd and xx/xxxx are optional. You can also provide yyyymmdd-hh:mm:ss time is in UTC."
    )

    /// `endDateTime`: empty is now. A text without a zone is read as New York time; the caller warns with 2174.
    func end(of request: WireMessage) -> Date? {
        let text = request.text("endDateTime")
        if text.isEmpty { return now }
        return WireTime.date(from: text) ?? WireTime.date(from: "\(text) US/Eastern")
    }

    /// The seconds in a duration given in seconds, else `nil`.
    static func seconds(of duration: String) -> Int? {
        let words = duration.split(separator: " ")
        return words.count == 2 && words[1] == "S" ? Int(words[0]) : nil
    }

    /// The trade dates a duration covers, oldest first. "N D" are the last N sessions that have begun.
    private func dates(
        _ duration: String, end: Date, _ instrument: WireInstrument, venue: String, isRegular: Bool
    ) -> [TradeDate]? {
        let words = duration.split(separator: " ")
        guard words.count == 2, let count = Int(words[0]), count > 0 else { return nil }
        let calendar = market.calendar
        func begins(_ day: TradeDate) -> Date? {
            calendar.sessions(of: instrument.hours, on: day, venue: venue, regularOnly: isRegular).first?.start
        }
        var newest = calendar.tradeDate(at: end)
        var tries = 0
        while begins(newest).map({ $0 >= end }) ?? true {
            newest = calendar.tradingDay(before: newest)
            tries += 1
            // Before the first long day there is no Early hour at all.
            if tries > 10 { return [] }
        }
        let anchor = EasternWallTime(date: end).calendarDate
        let oldest: TradeDate
        switch words[1] {
        case "S":
            guard count <= 86_400 else { return nil }
            // Session time counted backwards, a day too many rather than one too few.
            return calendar.tradingDays(count / 21_600 + 2, upTo: newest)
        case "D":
            guard count <= 365 else { return nil }
            return calendar.tradingDays(count, upTo: newest)
        case "W":
            guard count <= 52 else { return nil }
            oldest = anchor.addingCalendarDays(-7 * count)
        case "M":
            guard count <= 12 else { return nil }
            oldest = back(anchor, months: count)
        case "Y":
            // An assumption: no real Gateway was asked for so many (`A205`).
            guard count <= 68 else { return nil }
            oldest = back(anchor, months: 12 * count)
        default: return nil
        }
        return calendar.tradingDays(max(1, newest.mockDayOffset - oldest.mockDayOffset), upTo: newest).filter { $0 > oldest }
    }

    private func back(_ day: TradeDate, months: Int) -> TradeDate {
        let total = day.year * 12 + day.month - 1 - months
        return TradeDate(year: total / 12, month: total % 12 + 1, day: min(day.day, 28))
    }

    /// Weeks and months carry the date of their last day.
    private func joined(_ days: [WireBar], by size: Size) -> [WireBar] {
        var result: [WireBar] = []
        var group = -1
        for day in days {
            let date = EasternWallTime(date: day.start).calendarDate
            // Monday, November 30 2026 begins a week.
            let monday = date.mockDayOffset + 4
            let next = size == .week ? (monday >= 0 ? monday / 7 : (monday - 6) / 7) : date.year * 12 + date.month
            if next == group, var last = result.last {
                last.add(day)
                last.start = day.start
                result[result.count - 1] = last
            } else {
                result.append(day)
                group = next
            }
        }
        return result
    }

    /// The last bars that together make up `length` seconds of session time.
    private func lastSeconds(_ length: Int, of bars: [WireBar], until end: Date, size: Size) -> [WireBar] {
        guard case .seconds(let seconds) = size else { return bars }
        return Array(bars.suffix(max(1, (length + seconds - 1) / seconds)))
    }

    /// The trades a test made since the scenario's moment, put into the bars.
    private func withTrades(
        _ bars: [WireBar], of instrument: WireInstrument, size: Size, venue: String, isRegular: Bool, end: Date
    ) -> [WireBar] {
        var result = bars
        for trade in prints(of: instrument) where trade.at < end {
            guard market.calendar.isOpen(instrument.hours, at: trade.at, venue: venue, regularOnly: isRegular) else { continue }
            let start = Self.start(of: size, at: trade.at, in: market.calendar, hours: instrument.hours, venue: venue, isRegular: isRegular)
            let piece = WireBar(
                start: start, price: trade.price, volume: NSDecimalNumber(decimal: trade.size).doubleValue, trades: 1
            )
            if var last = result.last, last.start >= start {
                last.add(piece)
                result[result.count - 1] = last
            } else {
                result.append(piece)
            }
        }
        return result
    }

    /// The trades since the scenario's moment. An option of a rehearsal was traded with its stock, once in five seconds at most.
    private func prints(of instrument: WireInstrument) -> [WirePrint] {
        guard market.optionsTradeWithTheirStock, instrument.prints.isEmpty, let option = instrument.option,
              let stock = market.instruments[option.underlying], let pricing = pricing(of: instrument) else { return instrument.prints }
        var result: [WirePrint] = []
        for print in stock.prints where print.countsAsLast && print.at.timeIntervalSince(result.last?.at ?? .distantPast) >= 5 {
            var own = print
            own.price = max(0.01, WireNumber.rounded(pricing(print.price, print.at), 2))
            own.size = 1
            result.append(own)
        }
        return result
    }

    static func start(
        of size: Size, at instant: Date, in calendar: WireCalendar,
        hours: WireHours? = nil, venue: String = "SMART", isRegular: Bool = false
    ) -> Date {
        guard case .seconds(let seconds) = size else { return calendar.tradeDate(at: instant).easternDate(minuteOfDay: 0) }
        let grid = Date(timeIntervalSince1970: floor(instant.timeIntervalSince1970 / Double(seconds)) * Double(seconds))
        guard let hours else { return grid }
        let day = calendar.tradeDate(at: instant)
        if let span = calendar.sessions(of: hours, on: day, venue: venue, regularOnly: isRegular)
            .first(where: { $0.start <= instant && instant < $0.end }) {
            return max(grid, span.start)
        }
        return grid
    }

    /// Turns trade bars into the bars of another kind of data. IB has no volume for those and writes -1.
    private func shown(_ show: String, _ bars: [WireBar], _ instrument: WireInstrument) -> [WireBar] {
        let half = instrument.halfSpread
        func moved(_ bar: WireBar, _ by: Double) -> WireBar {
            WireBar(
                start: bar.start, open: WireNumber.rounded(bar.open + by, 4), high: WireNumber.rounded(bar.high + by, 4),
                low: WireNumber.rounded(bar.low + by, 4), close: WireNumber.rounded(bar.close + by, 4), volume: -1, average: -1, trades: -1
            )
        }
        switch show {
        case "MIDPOINT": return bars.map { moved($0, 0) }
        case "BID": return bars.map { moved($0, -half) }
        case "ASK": return bars.map { moved($0, half) }
        case "BID_ASK":
            return bars.map { bar in
                // Average bid, highest ask, lowest bid, average ask.
                WireBar(
                    start: bar.start, open: WireNumber.rounded(bar.average - half, 4), high: WireNumber.rounded(bar.high + half, 4),
                    low: WireNumber.rounded(bar.low - half, 4), close: WireNumber.rounded(bar.average + half, 4),
                    volume: -1, average: -1, trades: -1
                )
            }
        case "HISTORICAL_VOLATILITY": return level(instrument.historicalVolatility, 0.02, bars, key: 11)
        case "OPTION_IMPLIED_VOLATILITY": return level(instrument.impliedVolatility, 0.03, bars, key: 12)
        case "FEE_RATE": return level(instrument.borrowFee, 0.01, bars, key: 13)
        default: return bars
        }
    }

    /// A slow series that ends at `value`.
    private func level(_ value: Double, _ change: Double, _ bars: [WireBar], key: UInt64) -> [WireBar] {
        let seed = WirePath.seed(of: "\(key)")
        var close = value
        var result: [WireBar] = []
        for bar in bars.reversed() {
            let index = UInt64(bitPattern: Int64(bar.start.timeIntervalSince1970))
            let open = WireNumber.rounded(close * (1 + (WirePath.noise(seed, index, key) - 0.5) * 2 * change), 6)
            result.append(WireBar(
                start: bar.start, open: open, high: max(open, close), low: min(open, close), close: close, volume: -1, average: -1, trades: -1
            ))
            close = open
        }
        return result.reversed()
    }

    /// One bar as the message carries it. Days have a date alone, whatever `formatDate` says.
    static func message(_ bar: WireBar, size: Size, formatDate: Int, zone: String) -> WireMessage {
        let date: String
        if case .seconds = size {
            date = formatDate == 2 ? String(Int(bar.start.timeIntervalSince1970)) : WireTime.stamp(bar.start, zone: zone)
        } else {
            date = EasternWallTime(date: bar.start).calendarDate.yyyymmdd
        }
        return WireMessage("HistoricalDataBar", [
            "date": date, "open": bar.open, "high": bar.high, "low": bar.low, "close": bar.close,
            "volume": WireNumber.text(bar.volume), "WAP": WireNumber.text(bar.average), "barCount": bar.trades
        ])
    }

    // MARK: - Sessions

    /// `SCHEDULE`: one row for each trading day; a holiday has none.
    func schedule(for request: WireMessage, of instrument: WireInstrument) -> Result<WireMessage, Refusal> {
        if instrument.kind == .option {
            return .failure(.service("No data of type EODChart is available for the exchange 'BEST' and the security type 'Option'"))
        }
        guard let end = end(of: request) else { return .failure(.service("invalid end date and time")) }
        let isRegular = request.flag("useRTH")
        let venue = request.group("contract")?.text("exchange") ?? "SMART"
        guard let dates = dates(request.text("duration"), end: end, instrument, venue: venue, isRegular: isRegular) else {
            return .failure(Refusal(321, "Error validating request.-'bP' : cause - Historical data query duration is invalid."))
        }
        guard !dates.isEmpty else {
            return .failure(.service("HMDS query returned no data"))
        }
        let zone = instrument.hours.zone
        func written(_ date: Date) -> String { WireTime.text(date, "yyyyMMdd-HH:mm:ss", zone) }
        var rows: [WireMessage] = []
        var spans: [DateInterval] = []
        for date in dates {
            guard let span = market.calendar.sessions(of: instrument.hours, on: date, venue: venue, regularOnly: isRegular).first else { continue }
            spans.append(span)
            rows.append(WireMessage("HistoricalSession", [
                "startDateTime": written(span.start), "endDateTime": written(span.end), "refDate": date.yyyymmdd
            ]))
        }
        guard let first = spans.first, let last = spans.last else { return .failure(.service("HMDS query returned no data")) }
        return .success(WireMessage("HistoricalSchedule", [
            "startDateTime": written(first.start), "endDateTime": written(last.end), "timeZone": zone, "historicalSessions": rows
        ]))
    }

    // MARK: - Ticks

    /// Up to 1,000 ticks, one a second, inside the hours the instrument trades.
    func ticks(for request: WireMessage, of instrument: WireInstrument) -> Result<WireMessage, Refusal> {
        let count = min(1_000, max(1, request.integer("numberOfTicks") ?? 1))
        let (from, to) = (request.text("startDateTime"), request.text("endDateTime"))
        if Self.hasWrongZone(from, instrumentZone: instrument.hours.zone) || Self.hasWrongZone(to, instrumentZone: instrument.hours.zone) {
            return .failure(Self.wrongZoneRefusal)
        }
        guard from.isEmpty != to.isEmpty, let anchor = WireTime.date(from: from + to) else {
            return .failure(Refusal(321, "Error validating request.-'cd' : cause - Specify one of start or end date and time."))
        }
        let step = from.isEmpty ? -1.0 : 1.0
        let isRegular = request.flag("useRTH")
        var moments: [Date] = []
        var instant = from.isEmpty ? anchor.addingTimeInterval(-1) : anchor
        while moments.count < count, instant <= now, abs(instant.timeIntervalSince(anchor)) < 100_000 {
            if market.calendar.isOpen(instrument.hours, at: instant, regularOnly: isRegular) { moments.append(instant) }
            instant.addTimeInterval(step)
        }
        moments.sort()
        let half = instrument.halfSpread
        let show = request.text("whatToShow")
        let rows = moments.compactMap { moment -> WireMessage? in
            guard let price = price(of: instrument, at: moment) else { return nil }
            let time = Int(moment.timeIntervalSince1970)
            let size = Int(1 + WirePath.noise(UInt64(time), 9) * 8) * 100
            switch show {
            case "BID_ASK":
                return WireMessage("HistoricalTickBidAsk", [
                    "time": time, "tickAttribBidAsk": WireMessage("TickAttribBidAsk"),
                    "priceBid": WireNumber.rounded(price - half), "priceAsk": WireNumber.rounded(price + half),
                    "sizeBid": Decimal(size), "sizeAsk": Decimal(size + 100)
                ])
            case "MIDPOINT":
                return WireMessage("HistoricalTick", ["time": time, "price": price, "size": Decimal(0)])
            default:
                return WireMessage("HistoricalTickLast", [
                    "time": time, "tickAttribLast": WireMessage("TickAttribLast"), "price": price, "size": Decimal(size),
                    "exchange": instrument.quote.lastVenue, "specialConditions": ""
                ])
            }
        }
        if rows.isEmpty { return .failure(.service("HMDS query returned no data")) }
        switch show {
        case "BID_ASK": return .success(WireMessage("HistoricalTicksBidAsk", ["historicalTicksBidAsk": rows, "isDone": true]))
        case "MIDPOINT": return .success(WireMessage("HistoricalTicks", ["historicalTicks": rows, "isDone": true]))
        default: return .success(WireMessage("HistoricalTicksLast", ["historicalTicksLast": rows, "isDone": true]))
        }
    }

    /// Shares traded at each price, one cent apart.
    func histogram(of instrument: WireInstrument, days text: String, isRegular: Bool) -> Result<[(price: Double, size: Decimal)], Refusal> {
        let words = text.split(separator: " ")
        guard let count = words.first.flatMap({ Int($0) }), count > 0, words.count == 2 else {
            return .failure(Refusal(321, "Error validating request.-'b3' : cause - Historical data query duration is invalid."))
        }
        let days = words[1].hasPrefix("w") ? count * 5 : count
        let path = path(of: instrument)
        var sizes: [Int: Double] = [:]
        for day in path.days(days) {
            let spans = market.calendar.sessions(of: instrument.hours, on: day.date, regularOnly: isRegular)
            for bar in path.bars(of: day, spans: spans, seconds: 300, pricing: pricing(of: instrument)) {
                let (low, high) = (Int((bar.low * 100).rounded()), Int((bar.high * 100).rounded()))
                for cents in low...max(low, high) { sizes[cents, default: 0] += (bar.volume / Double(high - low + 1)).rounded() }
            }
        }
        for trade in instrument.prints {
            sizes[Int((trade.price * 100).rounded()), default: 0] += NSDecimalNumber(decimal: trade.size).doubleValue
        }
        return .success(sizes.keys.sorted().map { (Double($0) / 100, Decimal(sizes[$0] ?? 0)) })
    }
}
