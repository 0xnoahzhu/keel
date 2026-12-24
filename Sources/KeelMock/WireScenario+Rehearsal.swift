import Foundation
import KeelDomain

/// The day of a rehearsal (`docs/dev/PLAN.md` A77): the prices and names of `paperDay()` at any moment, with the hours that IBKR has
/// since December 2026 and with something on every page.
extension WireScenarioBuilder {
    /// - Parameters:
    ///   - moment: the moment the program starts at. History ends there, and the living market goes on from there.
    ///   - clientId: the client number of Keel. The orders of the day are its own, but for the one of another program.
    public static func rehearsalDay(at moment: Date, clientId: Int) -> WireScenario {
        var scenario = paperDay()
        let designDay = scenario.calendar.tradeDate(at: scenario.moment)
        var calendar = WireCalendar.usEquities(longDaysFrom: TradeDate(year: 2026, month: 12, day: 7))
        calendar.weekendsFrom = TradeDate(year: 2026, month: 12, day: 18)
        scenario.moment = moment
        scenario.calendar = calendar
        scenario.clientId = clientId
        scenario.optionsTradeWithTheirStock = true
        (scenario.positions, scenario.workingOrders, scenario.finishedOrders, scenario.fills) = ([], [], [], [])
        // The one option with a number of its own belongs to the chains of December 4.
        for option in scenario.instruments.values where option.kind == .option { scenario.instruments[option.id] = nil }
        for instrument in scenario.instruments.values {
            let isEarly = instrument.hours == .stock && instrument.isTradedEarly
            let lastTrade = calendar.lastTraded(instrument.hours, isTradedEarly: isEarly, at: moment)
            // A second before the end of a session: at the end itself nothing is traded any more.
            scenario.instruments[instrument.id]?.quote.lastAt = lastTrade < moment ? lastTrade.addingTimeInterval(-1) : moment
            scenario.instruments[instrument.id]?.prints = []
            // Venues whose rows the book has.
            scenario.instruments[instrument.id]?.quote.bidVenue = "BATS"
            scenario.instruments[instrument.id]?.quote.askVenue = "IEX"
        }
        let today = calendar.tradeDate(at: moment)
        scenario.chains = scenario.chains.map { chain in
            guard let underlying = scenario.instruments[chain.underlying] else { return chain }
            return .listed(for: underlying, hours: chain.hours, firstNumber: chain.firstNumber, from: today, in: calendar)
        }
        scenario.finishBuilding()
        // Options that do not trade stand where their stock stood when they did.
        let past = WireHistory(market: scenario, now: moment)
        for chain in scenario.chains where !calendar.isOpen(chain.hours, at: moment) {
            guard let stock = scenario.instruments[chain.underlying] else { continue }
            scenario.optionSpots[stock.id] = past.price(of: stock, at: calendar.lastOpen(chain.hours, at: moment))
        }
        scenario.moveNews(from: designDay)
        scenario.fillRehearsalAccount(today: today)
        // Every stock has its next earnings within the next four months, at one of the two hours IBKR names or without one.
        for (place, id) in scenario.instruments.values.filter({ $0.kind == .stock }).map(\.id).sorted().enumerated() {
            let minutes = [960, 570, 0]
            scenario.instruments[id]?.earningsAt = today.addingCalendarDays(9 + place * 17 % 100).easternDate(minuteOfDay: minutes[place % 3])
        }
        return scenario
    }
}

extension WireScenario {
    /// The headlines of the design day and of the day before it, at the same minutes of this day and the one before.
    fileprivate mutating func moveNews(from designDay: TradeDate) {
        let wall = EasternWallTime(date: moment).calendarDate
        let day = calendar.isTradingDay(wall) ? wall : calendar.tradingDay(before: wall)
        let before = calendar.tradingDay(before: day)
        headlines = headlines.compactMap { headline in
            let old = EasternWallTime(date: headline.at)
            var headline = headline
            headline.at = (old.calendarDate == designDay ? day : before).easternDate(minuteOfDay: old.minuteOfDay)
            return headline.at <= moment ? headline : nil
        }
    }

    /// The strike of the chain that is nearest to `ratio` times the price, on the first monthly date at least ten days away.
    private func near(_ symbol: String, _ ratio: Double, isCall: Bool, today: TradeDate) -> WireInstrument? {
        guard let stock = instrument(symbol), let chain = chain(ofUnderlying: stock.id) else { return nil }
        let first = today.addingCalendarDays(10)
        let monthly = chain.expirations.first { text in
            // A third Friday, or the Thursday before when that one is a holiday.
            TradeDate(yyyymmdd: text).map { $0 >= first && (14...21).contains($0.day) } ?? false
        }
        guard let monthly, let strike = chain.strikes[monthly]?.min(by: {
            abs($0 - stock.quote.last * ratio) < abs($1 - stock.quote.last * ratio)
        }) else { return nil }
        return option(symbol, monthly, strike, isCall: isCall, at: moment)
    }

    fileprivate mutating func fillRehearsalAccount(today: TradeDate) {
        let held: [(symbol: String, shares: Decimal, cost: Double)] = [
            ("NVDA", 600, 176.20), ("AAPL", 300, 214.50), ("MSFT", 120, 430.10), ("META", 40, 588.00), ("SPY", 200, 571.30),
            ("QQQ", 100, 498.00), ("AMD", 400, 129.40), ("TSM", -150, 203.40)
        ]
        positions = held.compactMap { row in instrument(row.symbol).map { WirePosition(conId: $0.id, quantity: row.shares, averageCost: row.cost) } }
        // Calls and puts, bought and sold, and a vertical: two calls on SPY with one date.
        let options: [(symbol: String, ratio: Double, isCall: Bool, contracts: Decimal, paid: Double)] = [
            ("NVDA", 1.04, true, 3, 0.86), ("TSLA", 0.96, false, -2, 1.18), ("SPY", 1.01, true, 5, 0.92), ("SPY", 1.03, true, -5, 1.05)
        ]
        for row in options {
            guard let option = near(row.symbol, row.ratio, isCall: row.isCall, today: today) else { continue }
            let cost = WireNumber.rounded(option.quote.last * 100 * row.paid)
            positions.append(WirePosition(conId: option.id, quantity: row.contracts, averageCost: cost))
        }
        bookTheDay(today: today)
        settleAccount()
    }

    /// Working orders, what was cancelled and what was filled today, at prices that the stock had at that moment.
    private mutating func bookTheDay(today: TradeDate) {
        func price(_ symbol: String, _ ratio: Double) -> Double { WireNumber.rounded((instrument(symbol)?.quote.last ?? 0) * ratio) }
        // A day order that nobody lets work outside the regular hours is over by the evening.
        let hasEnded = !calendar.isOpen(.stock, at: moment, regularOnly: true) && EasternWallTime(date: moment).minuteOfDay >= 960
        book(4_021, "NVDA", "SELL", 600, "STP", stop: price("NVDA", 0.94), tif: "GTC", status: "PreSubmitted", whyHeld: "trigger")
        book(4_188, "AMD", "BUY", 200, "LMT", limit: price("AMD", 0.95), tif: "GTC", outside: true, status: "Submitted")
        book(4_102, "AAPL", "SELL", 100, "LMT", limit: price("AAPL", 1.07), tif: "GTC", status: "Submitted")
        book(4_191, "META", "BUY", 20, "LMT", limit: price("META", 0.98), tif: hasEnded ? "GTC" : "DAY", status: "Submitted")
        if let call = near("NVDA", 1.04, isCall: true, today: today) {
            bookOption(4_195, call, "SELL", 3, limit: WireNumber.rounded(call.quote.last * 1.6))
        }
        // An order that a person placed in TWS or on a phone has no number of a client.
        book(0, clientId: 0, "MSFT", "SELL", 40, "LMT", limit: price("MSFT", 1.05), tif: "GTC", status: "Submitted")

        let begin = (calendar.sessions(of: .stock, on: today, venue: "EARLY") + calendar.sessions(of: .stock, on: today)).map(\.start).min() ?? moment
        /// So many minutes ago, or nearer when the day is younger than that.
        func ago(_ minutes: Double) -> Date {
            let length = max(0, moment.timeIntervalSince(begin))
            let seconds = length > 200 * 60 ? minutes * 60 : length * minutes / 200
            return Date(timeIntervalSince1970: (moment.timeIntervalSince1970 - seconds).rounded(.down))
        }
        book(4_152, "META", "BUY", 20, "LMT", limit: price("META", 0.97), tif: "DAY", cancelledAt: ago(100))
        book(4_151, "NVDA", "SELL", 100, "LMT", limit: price("NVDA", 1.05), tif: "GTC", cancelledAt: ago(62))
        let past = WireHistory(market: self, now: moment)
        func paid(_ symbol: String, _ at: Date) -> Double {
            guard let stock = instrument(symbol) else { return 0 }
            return past.price(of: stock, at: at) ?? stock.quote.last
        }
        fill(3_903, "AMD", "BUY", 50, paid("AMD", ago(170)), "ARCA", at: ago(170), commission: 0.35)
        fill(3_902, "NVDA", "BUY", 100, paid("NVDA", ago(48)), "NASDAQ", at: ago(48), commission: 0.50)
        let sold = paid("AAPL", ago(12))
        fill(3_901, "AAPL", "SELL", 50, sold, "ARCA", at: ago(12), commission: 2.40, realized: WireNumber.rounded((sold - 214.50) * 50 - 2.40))
        account.realizedToday = fills.reduce(0) { $0 + ($1.realized ?? 0) }
    }

    private mutating func bookOption(_ orderId: Int, _ option: WireInstrument, _ action: String, _ contracts: Decimal, limit: Double) {
        workingOrders.append(WireBookedOrder(
            permId: Int64(100_000 + orderId), clientId: clientId, orderId: orderId, conId: option.id, contract: option.contract(),
            order: WireMessage("Order", [
                "clientId": clientId, "orderId": orderId, "permId": 100_000 + orderId, "account": accountId, "action": action,
                "totalQuantity": contracts, "orderType": "LMT", "tif": "GTC", "lmtPrice": limit
            ]),
            status: "Submitted"
        ))
    }

    /// The figures of the account that belong to these positions; the liquidation value stays that of the design day.
    private mutating func settleAccount() {
        let liquidation = account.money["NetLiquidation"] ?? 0
        var (value, gross, stockGross, moved) = (0.0, 0.0, 0.0, 0.0)
        for position in positions {
            guard let instrument = instrument(position.conId, at: moment) else { continue }
            let units = NSDecimalNumber(decimal: position.quantity).doubleValue * (instrument.kind == .option ? 100 : 1)
            value += units * instrument.quote.last
            gross += abs(units * instrument.quote.last)
            if instrument.kind == .stock { stockGross += abs(units * instrument.quote.last) }
            moved += units * (instrument.quote.last - instrument.quote.close)
        }
        let cash = liquidation - value
        let (initial, maintenance) = (stockGross * 0.30, stockGross * 0.25)
        let figures = [
            "EquityWithLoanValue": liquidation, "PreviousDayEquityWithLoanValue": liquidation - moved, "TotalCashValue": cash, "SettledCash": cash,
            "GrossPositionValue": gross, "InitMarginReq": initial, "MaintMarginReq": maintenance, "AvailableFunds": liquidation - initial,
            "ExcessLiquidity": liquidation - maintenance, "BuyingPower": 4 * (liquidation - initial), "LookAheadInitMarginReq": initial * 1.06,
            "LookAheadMaintMarginReq": maintenance * 1.05, "LookAheadAvailableFunds": liquidation - initial * 1.06,
            "LookAheadExcessLiquidity": liquidation - maintenance * 1.05, "PostExpirationMargin": maintenance * 0.95,
            "PostExpirationExcess": liquidation - maintenance * 0.95
        ]
        for (tag, amount) in figures { account.money[tag] = WireNumber.rounded(amount) }
        account.plain["Cushion"] = WireNumber.text(WireNumber.rounded((liquidation - maintenance) / liquidation, 6))
        account.plain["Leverage-S"] = WireNumber.text(WireNumber.rounded(gross / liquidation))
        // The margin changes with the next close of the regular session.
        var close = EasternWallTime(date: moment).calendarDate
        while !calendar.isTradingDay(close) || close.easternDate(minuteOfDay: 960) <= moment { close = close.addingCalendarDays(1) }
        account.plain["LookAheadNextChange"] = String(Int(close.easternDate(minuteOfDay: 960).timeIntervalSince1970))
    }
}
