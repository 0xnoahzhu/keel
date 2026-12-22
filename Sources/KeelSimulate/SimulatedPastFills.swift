import Foundation
import KeelDomain

/// The sample account's past: Keel recorded yesterday itself, a statement covers the days before it back to the start of the year.
extension SimulatedBroker: BrokerPastFills {
    /// The first trade date the sample's statement covers.
    public static let firstStatementTradeDate = TradeDate(year: 2026, month: 1, day: 2)

    public func pastFillRecord() async -> PastFillRecord {
        let today = CanonicalMarket.canonicalTradeDate
        let yesterday = SessionSchedule.usEquities.previousTradingDay(before: today)
        var covered: Set<TradeDate> = []
        var day = Self.firstStatementTradeDate
        while day < yesterday {
            if SessionSchedule.usEquities.isTradingDay(day) {
                covered.insert(day)
            }
            day = day.addingCalendarDays(1)
        }
        let executions = CanonicalMarket.executions
        func fills(from source: DataSourceTag) -> [OrderExecution] {
            executions.filter { $0.source == source && ($0.tradeDayOffset ?? 0) < 0 }
        }
        return PastFillRecord(
            recordedFills: fills(from: .recordedByKeel),
            recordedTradeDates: [yesterday],
            statementFills: fills(from: .ibStatement),
            statementTradeDates: covered,
            // The invented history of the sample leaves commissions out of cash and average cost.
            countsCommissions: false
        )
    }
}
