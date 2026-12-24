import Foundation
import KeelDomain
import KeelWire

/// Puts the account together from the four places IB keeps it in: the account summary with the `$LEDGER` rows (every three minutes),
/// the account values (every three minutes), the live profit and loss, and the clock of the last delivery.
///
/// Every tag is optional: a real Gateway leaves out `Leverage` and `DayTradesRemaining` (`GATEWAY-FACTS.md`). Rows in other
/// currencies than USD and BASE are not read, except the one that says what the account is kept in: then there are no figures at all,
/// because every amount of it, and `BASE` too, would be in that currency. The cushion is computed, because one source gives it as a fraction and another in percent.
public struct IBAccountAggregator: Sendable {
    private struct Key: Hashable, Sendable {
        let tag: String
        let currency: String
    }

    private var rows: [Key: RawIBAccountTagValue] = [:]
    private var order: [Key] = []
    /// What came since the account was asked for again.
    private var listed: Set<Key>?
    /// `false` while IB says that the values it sends can be old or wrong (`AccountReady`), as in the daily reset.
    public private(set) var isReady = true
    /// The figures from before that. They count until IB sends each of them anew after the reset.
    private var rowsOfBefore: [Key: RawIBAccountTagValue]?
    private var orderOfBefore: [Key] = []
    /// The currency the account is kept in, when it is not the US dollar.
    public private(set) var foreignCurrency: String?
    public private(set) var livePnL = LiveAccountPnLUpdate()
    public private(set) var updatedAt: Date?
    public let accountId: AccountNumber

    /// The tags Keel asks the account summary for.
    public static let summaryTags = [
        "AccountType", "NetLiquidation", "TotalCashValue", "SettledCash", "AccruedCash", "BuyingPower", "EquityWithLoanValue",
        "GrossPositionValue", "RegTEquity", "RegTMargin", "SMA", "InitMarginReq", "MaintMarginReq", "AvailableFunds", "ExcessLiquidity",
        "Cushion", "LookAheadNextChange", "LookAheadInitMarginReq", "LookAheadMaintMarginReq", "LookAheadAvailableFunds",
        "LookAheadExcessLiquidity", "HighestSeverity", "DayTradesRemaining", "Leverage", "$LEDGER"
    ].joined(separator: ",")

    public init(accountId: AccountNumber) { self.accountId = accountId }

    public mutating func apply(_ value: IBAccountValueEvent, at now: Date) {
        guard value.accountName.isEmpty || value.accountName == accountId.text else { return }
        store(key: value.key, value: value.value, currency: value.currency, at: now)
    }

    public mutating func apply(_ row: IBAccountSummaryEvent, at now: Date) {
        guard row.account.isEmpty || row.account == accountId.text else { return }
        store(key: row.tag, value: row.value, currency: row.currency, at: now)
    }

    /// A figure IB leaves out of a delivery keeps the value it had.
    @discardableResult
    public mutating func apply(_ pnl: IBPnLEvent) -> LiveAccountPnLUpdate {
        livePnL = LiveAccountPnLUpdate(
            dayPnL: pnl.dailyPnL ?? livePnL.dayPnL, unrealizedPnL: pnl.unrealizedPnL ?? livePnL.unrealizedPnL,
            realizedPnL: pnl.realizedPnL ?? livePnL.realizedPnL
        )
        return livePnL
    }

    private mutating func store(key raw: String, value: String, currency: String, at now: Date) {
        let currency = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard currency.isEmpty || currency == "USD" || currency == "BASE" else {
            if raw.caseInsensitiveCompare("NetLiquidation") == .orderedSame { foreignCurrency = currency }
            return
        }
        let tag = raw.replacingOccurrences(of: "$LEDGER-", with: "").trimmingCharacters(in: .whitespaces)
        let key = Key(tag: tag.uppercased(), currency: currency)
        if key.tag == "ACCOUNTREADY" { noteReady(value.lowercased() == "true") }
        if rows[key] == nil { order.append(key) }
        rows[key] = RawIBAccountTagValue(key: tag, value: value, currency: currency)
        if key.tag == "NETLIQUIDATION", currency == "USD" { foreignCurrency = nil }
        listed?.insert(key)
        // What is shown is as old as it was.
        if rowsOfBefore == nil { updatedAt = now }
    }

    private mutating func noteReady(_ isReady: Bool) {
        guard self.isReady != isReady else { return }
        self.isReady = isReady
        if !isReady {
            guard hasFigures else { return }
            (rowsOfBefore, orderOfBefore) = (rows, order)
        } else if let rowsOfBefore {
            (rows, order) = (rowsOfBefore, orderOfBefore)
            self.rowsOfBefore = nil
        }
    }

    /// A new connection sends the account anew: what it does not name any more at `endList` is gone.
    mutating func beginList() { listed = [] }

    /// Nothing is sent anew after all: IB kept its subscriptions.
    mutating func keepList() { listed = nil }

    mutating func endList() {
        guard let listed else { return }
        self.listed = nil
        order.removeAll { !listed.contains($0) }
        rows = rows.filter { listed.contains($0.key) }
    }

    /// Whether enough has come to show an account at all.
    public var hasFigures: Bool { order.contains { $0.tag.hasPrefix("NETLIQUIDATION") } }

    public func figures(postExpirationDate: TradeDate? = nil) throws(DomainScopeError) -> AccountFigures {
        if let foreignCurrency { throw .unsupportedCurrency(foreignCurrency) }
        let wall = updatedAt.map { EasternWallTime(date: $0) }
        let figures = try AccountProjection.normalizeIBAccountTags(
            accountId: accountId,
            tags: rowsOfBefore.map { before in orderOfBefore.compactMap { before[$0] } } ?? order.compactMap { rows[$0] },
            livePnL: livePnL,
            postExpirationLabel: postExpirationDate?.label ?? "Upcoming expiry",
            postExpirationDate: postExpirationDate,
            asOfLabel: wall.map { KeelFormat.timeOfDay(minute: $0.minuteOfDay) },
            asOfMinuteET: wall?.minuteOfDay,
            asOfTimestamp: updatedAt
        ).figures
        return figures.marked(missing: figures.missing, isAccountReady: isReady)
    }
}

/// The positions as IB pushes them, with prices, day and open profit from the lines beside them. What a closed part of a position earned
/// today is the sum of its commission reports: the realized figure of the single position lines is not that (`GATEWAY-FACTS.md`).
struct IBPositionBook {
    struct Row {
        var contract: IBWireContract
        var size: Decimal
        var averageCost: Double
        var marketPrice: Double?
        var dayPnL: Double?
        var unrealizedPnL: Double?
    }

    /// `nil` before the Gateway has named an account. No position belongs to anybody then.
    let accountId: AccountNumber?
    private(set) var rows: [Int: Row] = [:]
    private var order: [Int] = []
    /// The positions named since the list was asked for. `nil` when it is complete.
    private var listed: Set<Int>? = []

    init(accountId: AccountNumber?) { self.accountId = accountId }

    /// The positions are asked for anew: the answer replaces what is here. Their prices are those of before, and count as none (A114).
    mutating func beginList() {
        listed = []
        for conId in rows.keys { rows[conId]?.marketPrice = nil }
    }

    /// Nothing is sent anew after all: IB kept its subscriptions.
    mutating func keepList() { listed = nil }

    /// The list is complete. A position it did not name is gone. Returns whether there was one.
    mutating func endList() -> Bool {
        guard let listed else { return false }
        self.listed = nil
        let count = order.count
        order.removeAll { !listed.contains($0) }
        rows = rows.filter { listed.contains($0.key) }
        return order.count != count
    }

    /// The conIds of the positions that are open, in the order they came.
    var openConIds: [Int] { order.filter { rows[$0].map { $0.size != 0 } ?? false } }

    mutating func apply(_ event: IBPositionEvent) {
        guard event.account.isEmpty || event.account == accountId?.text else { return }
        store(event.contract, size: event.position ?? 0) { $0.averageCost = event.avgCost }
    }

    /// The account's own list carries the price a position is valued at.
    mutating func apply(_ event: IBPortfolioValueEvent) {
        guard event.accountName.isEmpty || event.accountName == accountId?.text, let conId = event.contract.conId.map(Int.init),
              rows[conId] != nil else { return }
        rows[conId]?.marketPrice = event.marketPrice > 0 ? event.marketPrice : nil
        if let open = event.unrealizedPNL { rows[conId]?.unrealizedPnL = open }
    }

    mutating func apply(_ event: IBPnLSingleEvent, conId: Int, multiplier: Int) {
        guard var row = rows[conId] else { return }
        if let day = event.dailyPnL { row.dayPnL = day }
        if let open = event.unrealizedPnL { row.unrealizedPnL = open }
        // The value belongs to the size it came with: after a fill it can be here before the position is.
        let size = event.position.flatMap { $0 == 0 ? nil : $0 } ?? row.size
        if let value = event.value, size != 0, multiplier > 0 {
            let price = value / (NSDecimalNumber(decimal: size).doubleValue * Double(multiplier))
            if price.isFinite, price >= 0 { row.marketPrice = price }
        }
        rows[conId] = row
    }

    mutating func removeAll() {
        rows = [:]
        order = []
    }

    private mutating func store(_ contract: IBWireContract, size: Decimal, change: (inout Row) -> Void) {
        guard let conId = contract.conId.map(Int.init), conId > 0, IBContractMapper.isInScope(contract) else { return }
        listed?.insert(conId)
        if rows[conId] == nil { order.append(conId) }
        var row = rows[conId] ?? Row(contract: contract, size: size, averageCost: 0)
        row.contract = contract
        row.size = size
        if size == 0 { (row.dayPnL, row.unrealizedPnL) = (nil, nil) }
        change(&row)
        rows[conId] = row
    }

    func positions(book: IBContractBook, realized: (Contract) -> Double?, greeks: (Contract) -> OptionGreeks?) -> [Position] {
        guard let accountId else { return [] }
        return openConIds.compactMap { conId in
            guard let row = rows[conId], let contract = try? book.resolve(row.contract), contract.canHoldPosition,
                  let size = IBOrderMapper.quantity(row.size), size != 0 else { return nil }
            return try? Position(
                accountId: accountId, contract: contract, quantity: size,
                averagePrice: max(0, row.averageCost) / Double(contract.multiplier), marketPrice: row.marketPrice, dayPnL: row.dayPnL,
                unrealizedPnL: row.unrealizedPnL, realizedPnL: realized(contract), greeks: greeks(contract)
            )
        }
    }
}
