import Foundation
import KeelDomain

/// One order that filled in parts: IB Gateway reports every part, an Activity Statement writes one row for the whole order.
///
/// Such a row has no execution id. It is the same trade as recorded fills of its contract, side and trade date that add up to
/// its quantity at its average price around its time.
enum OrderParts {
    /// Statements write an average price with two decimals at the least.
    private static let priceTolerance = 0.005
    private static let timeTolerance: TimeInterval = 60

    /// The fills that the row stands for: those of one order, or a run of fills one after the other.
    static func indices(of row: OrderExecution, among fills: [OrderExecution], excluding used: Set<Int>) -> [Int]? {
        let candidates = fills.indices
            .filter { !used.contains($0) && canBePart(fills[$0], of: row) }
            .sorted { fills[$0].timestamp < fills[$1].timestamp }

        struct OrderKey: Hashable {
            let clientId: Int
            let orderId: Int
        }
        let byOrder = Dictionary(grouping: candidates.filter { fills[$0].orderId != 0 }) {
            OrderKey(clientId: fills[$0].clientId, orderId: fills[$0].orderId)
        }
        let whole = byOrder.values.filter { makeUp($0.map { fills[$0] }, row) }
        if let found = whole.min(by: { $0[0] < $1[0] }) { return found }

        for start in candidates.indices {
            var quantity = 0
            for end in start..<candidates.endIndex {
                quantity += fills[candidates[end]].quantity
                guard quantity <= row.quantity else { break }
                let run = candidates[start...end]
                if quantity == row.quantity, makeUp(run.map { fills[$0] }, row) { return Array(run) }
            }
        }
        return nil
    }

    /// Whether Keel has fills that may be parts of the row, and nobody can say which.
    static func mayBePartlyKnown(_ row: OrderExecution, among fills: [OrderExecution], excluding used: Set<Int>) -> Bool {
        let day = EasternWallTime(date: row.timestamp).calendarDate
        return fills.indices.contains { index in
            !used.contains(index)
                && fills[index].quantity < row.quantity
                && canBePart(fills[index], of: row)
                && EasternWallTime(date: fills[index].timestamp).calendarDate == day
        }
    }

    /// The same contract, side and account; the trade date is asked last, since it takes the longest.
    static func canBePart(_ fill: OrderExecution, of row: OrderExecution) -> Bool {
        fill.side == row.side
            && abs(fill.timestamp.timeIntervalSince(row.timestamp)) < 129_600
            && fill.accountId == row.accountId
            && isSameContract(fill.contract, row.contract)
            && !OrderLedger.isSyntheticStatementExecId(fill.execId)
            && OrderLedger.tradeDate(for: fill.contract, at: fill.timestamp) == OrderLedger.tradeDate(for: row.contract, at: row.timestamp)
    }

    static func isSameContract(_ lhs: Contract, _ rhs: Contract) -> Bool {
        lhs.id == rhs.id
            && lhs.multiplier == rhs.multiplier
            && (lhs.option?.tradingClass ?? lhs.symbol) == (rhs.option?.tradingClass ?? rhs.symbol)
    }

    private static func makeUp(_ parts: [OrderExecution], _ row: OrderExecution) -> Bool {
        guard let first = parts.map(\.timestamp).min(), let last = parts.map(\.timestamp).max(),
              parts.reduce(0, { $0 + $1.quantity }) == row.quantity else { return false }
        let average = parts.reduce(0) { $0 + $1.price * Double($1.quantity) } / Double(row.quantity)
        return abs(average - row.price) <= priceTolerance
            && row.timestamp >= first.addingTimeInterval(-timeTolerance)
            && row.timestamp <= last.addingTimeInterval(timeTolerance)
    }

    /// What the parts without a figure get of the row's: the rest after the parts that have one, by their quantity.
    static func shares(of total: Double?, over parts: [(quantity: Int, value: Double?)], scale: Int) -> [Double?] {
        guard let total else { return parts.map(\.value) }
        let missing = parts.filter { $0.value == nil }.reduce(0) { $0 + $1.quantity }
        guard missing > 0 else { return parts.map(\.value) }
        let known = parts.compactMap(\.value).reduce(Decimal.zero) { $0 + OrderLedger.exactDecimal(from: $1) }
        let rest = OrderLedger.exactDecimal(from: total) - known
        var given = Decimal.zero
        var quantityLeft = missing
        return parts.map { part in
            if let value = part.value { return value }
            quantityLeft -= part.quantity
            let share = quantityLeft == 0
                ? OrderLedger.roundDecimal(rest - given, scale: scale)
                : OrderLedger.roundDecimal(rest * Decimal(part.quantity) / Decimal(missing), scale: scale)
            given += OrderLedger.exactDecimal(from: share)
            return share
        }
    }
}
