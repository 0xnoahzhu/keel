import Foundation

/// Asynchronous event stream emitted by `KeelBroker.events()` (`PLAN.md` §1.2, `T21`).
///
/// Everything above the broker boundary (`KeelCore` and `KeelApp`) observes live connection transitions,
/// outage recovery counts, 3-minute account snapshots & live P&L ticks, position updates, working/completed
/// orders & fills, quotes, Level 2 depth books, Time & Sales prints, keep-up-to-date bars, option greeks,
/// news headlines, system/exchange bulletins, and data-budget telemetry exclusively through this stream.
///
/// Every market-data event carries its canonical `Contract.id` (or `Contract`), never a bare underlying symbol,
/// so stock and option streams for the same root ticker never collide. Every message that belongs to an account names it (`accountId`):
/// one of another account than the one on show is left out (`A49`).
public enum BrokerEvent: Sendable, Hashable, Codable {
    case connectionChanged(BrokerConnectionState)
    case outageRecovered(BrokerOutageRecoverySummary)
    case nightlyRestart(restartedAt: Date, reconnectedAt: Date)
    case gatewayInfoUpdated(GatewayInfoSnapshot)
    case accountUpdated(AccountFigures)
    case accountPnLUpdated(accountId: AccountNumber, pnl: LiveAccountPnLUpdate)
    case positionsUpdated(accountId: AccountNumber, positions: [Position])
    case positionPnLUpdated(
        accountId: AccountNumber,
        positionId: String,
        marketPrice: Double?,
        dayPnL: Double?,
        unrealizedPnL: Double?,
        realizedPnL: Double?
    )
    case orderUpdated(Order)
    case ordersSnapshot(accountId: AccountNumber, open: [Order], completed: [CompletedOrder])
    case orderRejected(accountId: AccountNumber, orderId: String, code: Int?, reason: String)
    /// IBKR refused a change after it had seemed to take it. The order works on as it was.
    case orderChangeRefused(accountId: AccountNumber, orderId: String, code: Int?, reason: String)
    /// What became of an order, or of a change, whose answer was lost with the connection (`BrokerError.answerUnknown`).
    /// `order` is the order as IBKR has it. `nil`: IBKR does not know it, so it never arrived.
    case sentOrderResolved(accountId: AccountNumber, orderId: String, isChange: Bool, hasArrived: Bool, order: Order?)
    case executionRecorded(OrderExecution)
    /// A fill told before, with its commission or the corrected price that came later.
    case executionUpdated(OrderExecution)
    case orderCancelled(accountId: AccountNumber, orderId: String, reason: String, timestamp: Date)
    case quoteUpdated(contractId: String, quote: Quote)
    case depthUpdated(contractId: String, book: OrderBookSnapshot)
    case tradePrint(contractId: String, print: TradePrint)
    case liveBarUpdated(contract: Contract, interval: BarInterval, extendedHours: Bool, bar: Bar)
    case optionGreeksUpdated(contract: Contract, greeks: OptionGreeks)
    case headlineReceived(NewsHeadline)
    case bulletinReceived(ExchangeBulletin)
    case dataBudgetUpdated(BrokerDataBudget)
    /// An instrument that is read has lost its line, or has got it back. What was read over it before stands still in between.
    case marketLineChanged(contractId: String, line: MarketLineKind, hasLine: Bool)
    case brokerNotice(code: Int, message: String, timestamp: Date)

    /// The account a message belongs to; `nil` for those about the market, the connection and Keel.
    public var accountId: AccountNumber? {
        switch self {
        case .accountUpdated(let figures): figures.accountId
        case .orderUpdated(let order): order.accountId
        case .executionRecorded(let execution), .executionUpdated(let execution): execution.accountId
        case .accountPnLUpdated(let number, _), .positionsUpdated(let number, _), .positionPnLUpdated(let number, _, _, _, _, _),
             .ordersSnapshot(let number, _, _), .orderRejected(let number, _, _, _), .orderChangeRefused(let number, _, _, _),
             .sentOrderResolved(let number, _, _, _, _), .orderCancelled(let number, _, _, _):
            number
        case .connectionChanged, .outageRecovered, .nightlyRestart, .gatewayInfoUpdated, .quoteUpdated, .depthUpdated, .tradePrint,
             .liveBarUpdated, .optionGreeksUpdated, .headlineReceived, .bulletinReceived, .dataBudgetUpdated, .marketLineChanged,
             .brokerNotice:
            nil
        }
    }

    /// Canonical `Contract.id` for market-data events (`nil` for non-contract events).
    public var marketDataContractId: String? {
        switch self {
        case .quoteUpdated(let contractId, _),
             .depthUpdated(let contractId, _),
             .tradePrint(let contractId, _),
             .marketLineChanged(let contractId, _, _):
            return contractId
        case .liveBarUpdated(let contract, _, _, _),
             .optionGreeksUpdated(let contract, _):
            return contract.id
        default:
            return nil
        }
    }
}
