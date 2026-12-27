import Foundation
import KeelDomain
import KeelWire

/// The Early hour and the weekend: IB trades them on an exchange of its own, `EARLY` (`GATEWAY-FACTS.md`, "Upgrade to build 10.50.1l").
extension IBBroker {
    static let earlyVenue = "EARLY"

    /// The hours of a stock on the exchange `EARLY`, asked for once for each trade date. IB answers 200 for one it does not trade there.
    public func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours {
        try requireConnected()
        guard contract.kind == .stock || contract.kind == .etf, isEarlyVenueKnown else { return .notTraded }
        let known = try await resolved(contract)
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        if let kept = aroundTheClock[known.id], kept.day == today { return kept.hours }
        let hours: AroundTheClockHours
        do {
            let details = try await client.fetchContractDetails(IBContractMapper.wire(known, exchange: Self.earlyVenue)).first?.contractDetails
            guard let details, let text = IBContractMapper.text(details.tradingHours) else {
                log.missed("a contract on EARLY without its hours", ["symbol": known.symbol])
                return .unnamed
            }
            hours = try AroundTheClockHours(tradingHours: text, timeZoneId: details.timeZoneId)
        } catch IBClientError.classifiedGatewayError(let error) where error.category == .unknownContract {
            hours = .notTraded
        } catch let error as HoursParseError {
            log.failed("read the hours on EARLY", error, ["symbol": known.symbol])
            return .unnamed
        } catch {
            throw Self.brokerError(error)
        }
        aroundTheClock[known.id] = (today, hours)
        noteHours(hours, of: known)
        return hours
    }

    /// Below version 228 there is no exchange `EARLY`.
    var isEarlyVenueKnown: Bool { (session.map { Int($0.serverVersion.rawValue) } ?? 0) >= HoursSentences.aroundTheClockServerVersion }

    /// Where the quote of `contract` comes from now: `EARLY` in the hour before 9:00 PM and at weekends, SMART (`nil`) at every other time.
    func quoteVenue(for contract: Contract) -> String? {
        guard contract.kind == .stock || contract.kind == .etf, isEarlyVenueKnown else { return nil }
        let kept = (book.listing(contract.symbol)?.id).flatMap { aroundTheClock[$0]?.hours }
        if kept?.isTraded == false { return nil }
        let schedule = kept.map { SessionSchedule.usEquities.applying(aroundTheClock: $0) } ?? .usEquities
        return [.early, .weekend].contains(schedule.session(at: clock.now)) ? Self.earlyVenue : nil
    }

    /// Takes every quote to the exchange that trades now, and comes back when that can change: at 8:00 and at 9:00 PM.
    func followQuoteVenues() async {
        planQuoteVenues()
        await settle(quoteLines.keys.map { .quote($0) })
        await followBarVenues()
    }

    func planQuoteVenues() {
        guard isEarlyVenueKnown else { return }
        let now = clock.now
        let today = EasternWallTime(date: now).calendarDate
        let edges = [today, today.addingCalendarDays(1)].flatMap { day in [1_200, 1_260].map { day.easternDate(minuteOfDay: $0) } }
        guard let next = edges.filter({ $0 > now }).min() else { return }
        later(.quoteVenues, after: next.timeIntervalSince(now) + 1)
    }

    /// IB does not know this stock on `EARLY`: its quote stays on SMART.
    func earlyQuoteRefused(_ target: IBSubscriptionTarget, ids: [String]) {
        log.write(.line, "stays-on-smart", ["symbol": target.symbol, "why": "IBKR does not know it on EARLY"])
        aroundTheClock[book.listing(target.symbol)?.id ?? target.contractId ?? target.symbol] =
            (SessionSchedule.usEquities.tradeDate(at: clock.now), .notTraded)
        Task { await self.settle(ids.map { .quote($0) }) }
    }

    /// The candles of the Early hour and of the weekend, which SMART does not have: its night begins at 9:00 PM. `nil` when they did
    /// not come, so that nobody takes a trade date without them for a whole one.
    func earlyVenueBars(of known: Contract, interval: BarInterval, plan: HistoryPlan, schedule: SessionSchedule) async -> [Bar]? {
        guard isEarlyVenueKnown, aroundTheClock[known.id]?.hours.isTraded != false else { return [] }
        return await earlyBarsOnce(of: known, interval: interval, plan: plan, schedule: schedule)
    }

    func askEarlyVenue(of known: Contract, interval: BarInterval, plan: HistoryPlan, schedule: SessionSchedule) async -> [Bar]? {
        let wire = IBContractMapper.wire(known, exchange: Self.earlyVenue)
        let plan = Self.earlyVenuePlan(plan, schedule: schedule, now: clock.now)
        guard let bars = try? await history(wire, interval: interval, plan: plan, extendedHours: true, schedule: schedule) else {
            // Nobody waits for them any more: that says nothing about the stock, and nothing further is asked.
            guard !Task.isCancelled else { return nil }
            // IB has no history of a stock that it does not trade there. Then nothing is missing.
            return (try? await aroundTheClockHours(for: known))?.isTraded == false ? [] : nil
        }
        return bars.filter { $0.session == SessionKind.early.rawValue || $0.session == SessionKind.weekend.rawValue }
    }

    /// A weekend is two days and more before the Monday it belongs to: the question reaches back to the evening on which the first
    /// trade date of `plan` begins, in days of the calendar, because nobody knows how IB counts the days of this exchange.
    static func earlyVenuePlan(_ plan: HistoryPlan, schedule: SessionSchedule, now: Date) -> HistoryPlan {
        if plan.duration.hasSuffix(" Y") { return plan }
        guard plan.duration.hasSuffix(" D"), let days = Int(plan.duration.dropLast(2)) else { return plan }
        let end = plan.end ?? now
        var first = plan.tradeDate ?? schedule.tradeDate(at: end.addingTimeInterval(-1))
        for _ in 1..<max(1, days) { first = schedule.previousTradingDay(before: first) }
        let evening = schedule.weekend(before: first)?.start.calendarDate ?? first.addingCalendarDays(-1)
        var plan = plan
        let calendarSpan = max(days, TradeDate(easternCalendarDateOf: end).calendarDays(from: evening))
        plan.duration = Self.daysDuration(calendarSpan, isCalendarDays: true)
        return plan
    }
}
