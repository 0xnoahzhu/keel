import Foundation

/// Asynchronous event stream emitted by `KeelBroker.events()` (`PLAN.md` §1.2).
///
/// Everything above the broker boundary (`KeelCore` and `KeelApp`) observes live connection transitions,
/// outage recovery counts, 3-minute account snapshots & live P&L ticks, position updates, working/completed
/// orders & fills, quotes, Level 2 depth books, Time & Sales prints, keep-up-to-date bars, option greeks,
/// news headlines, system/exchange bulletins, and data-budget telemetry exclusively through this stream.
public enum BrokerEvent: Sendable, Hashable, Codable {
    case connectionChanged(BrokerConnectionState)
    case outageRecovered(BrokerOutageRecoverySummary)
    case nightlyRestart(restartedAt: Date, reconnectedAt: Date)
    case gatewayInfoUpdated(GatewayInfoSnapshot)
    case accountUpdated(AccountFigures)
    case accountPnLUpdated(LiveAccountPnLUpdate)
    case positionsUpdated([Position])
    case positionPnLUpdated(
        positionId: String,
        marketPrice: Double?,
        dayPnL: Double?,
        unrealizedPnL: Double?,
        realizedPnL: Double?
    )
    case orderUpdated(Order)
    case ordersSnapshot(open: [Order], completed: [Order])
    case orderRejected(orderId: String, code: Int?, reason: String)
    case executionRecorded(OrderExecution)
    case orderCancelled(orderId: String, reason: String, timestamp: Date)
    case quoteUpdated(Quote)
    case depthUpdated(OrderBookSnapshot)
    case tradePrint(symbol: String, print: TradePrint)
    case liveBarUpdated(contract: Contract, interval: BarInterval, bar: Bar)
    case optionGreeksUpdated(contract: Contract, greeks: OptionGreeks)
    case headlineReceived(NewsHeadline)
    case bulletinReceived(ExchangeBulletin)
    case dataBudgetUpdated(BrokerDataBudget)
    case brokerNotice(code: Int, message: String, timestamp: Date)
}
