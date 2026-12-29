import Foundation
import KeelDomain
import KeelWire

/// The estimated date of the next earnings, out of the earnings scan (`A92`; `IB-CAPABILITIES.md`, "Earnings date by bisection"). No
/// official page names the scan: a Gateway that does not know it gives no date.
extension IBBroker {
    private static let earningsScan = "SCAN_nextEarningsDateTime_ASC"
    /// So many searches at a time, each with one scan open. IBKR allows ten scans, and the lists of the person need theirs.
    private static let mostEarningsSearches = 3

    public func nextEarnings(of contract: Contract) async throws -> EarningsSearch? {
        try requireConnected()
        let known = try await resolved(contract)
        guard known.kind == .stock, let conId = known.conId else { return nil }
        await takeEarningsPlace()
        defer { giveEarningsPlaceBack() }
        try Task.checkCancellation()
        // Behind quotes, orders and everything that is looked at.
        return try await BrokerAsker.$attention.withValue(BrokerAttention(.outOfSight)) {
            let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
            let price = await priceForScan(of: known)
            guard price > 0 else { throw BrokerError.gatewayError(code: 0, message: "No price of \(known.symbol) yet.") }
            var finder = EarningsFinder { [self] days, width in
                try await scanEarnings(of: known.symbol, conId: conId, from: today, days: days, price: price, width: width)
            }
            do {
                let day = try await finder.day()
                log.write(.broker, "earnings-found", ["symbol": known.symbol, "inDays": day, "scans": finder.scans])
                return EarningsSearch(searchedOn: today, day: day.map(today.addingCalendarDays))
            } catch BrokerError.gatewayError(let code, let message) where code == 162 && message.localizedCaseInsensitiveContains("scanner type") {
                // This Gateway has no such scan. That is an answer for today.
                return EarningsSearch(searchedOn: today, day: nil)
            } catch is EarningsFinder.Failure {
                throw BrokerError.gatewayError(code: 0, message: "The earnings scan of \(known.symbol) did not end.")
            }
        }
    }

    private func scanEarnings(
        of symbol: String, conId: Int, from today: TradeDate, days: Range<Int>, price: Double, width: Double
    ) async throws -> EarningsFinder.Answer {
        func midnight(_ day: Int) -> Int { Int(today.addingCalendarDays(day).easternDate(hour: 0, minute: 0).timeIntervalSince1970) }
        let reach = max(price * width, 0.05)
        let subscription = IBScannerSubscription(
            numberOfRows: 50, instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: Self.earningsScan,
            abovePrice: ((price - reach) * 100).rounded(.down) / 100, belowPrice: ((price + reach) * 100).rounded(.up) / 100,
            stockTypeFilter: "ALL",
            // One second earlier on both sides: a date without a time stands at midnight, and whether a bound counts itself is not known.
            scannerSubscriptionFilterOptions: [
                "nextEarningsDateTimeAbove": String(midnight(days.lowerBound) - 1), "nextEarningsDateTimeBelow": String(midnight(days.upperBound) - 1)
            ]
        )
        let rows: [IBScannerDataElement]
        do { rows = try await client.runScannerSnapshot(subscription, priority: .background) } catch { throw Self.brokerError(error) }
        if rows.contains(where: { $0.contract.conId.map(Int.init) == conId }) { return .named }
        return rows.count >= 50 ? .cutOff : .absent
    }

    // MARK: - Places

    private func takeEarningsPlace() async {
        if earningsScans < Self.mostEarningsSearches {
            earningsScans += 1
        } else {
            await withCheckedContinuation { earningsWaiters.append($0) }
        }
    }

    /// The next one takes over the place, so nobody comes in between.
    private func giveEarningsPlaceBack() {
        if earningsWaiters.isEmpty { earningsScans -= 1 } else { earningsWaiters.removeFirst().resume() }
    }
}
