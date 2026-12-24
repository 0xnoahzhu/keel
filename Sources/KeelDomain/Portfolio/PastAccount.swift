import Foundation

/// Reconstructed account valuation, daily P&L, and realized P&L at a historical or intraday moment (`PLAN.md` `T26`).
public struct PastAccountPoint: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let netLiquidation: Double
    public let dayPnL: Double
    public let realizedPnL: Double
    public let unrealizedPnL: Double
    public let cashBalance: Double
    public let isTradingDay: Bool

    public init(
        timestamp: Date,
        tradeDate: TradeDate,
        netLiquidation: Double,
        dayPnL: Double,
        realizedPnL: Double,
        unrealizedPnL: Double,
        cashBalance: Double,
        isTradingDay: Bool
    ) {
        self.timestamp = timestamp
        self.tradeDate = tradeDate
        self.netLiquidation = netLiquidation
        self.dayPnL = dayPnL
        self.realizedPnL = realizedPnL
        self.unrealizedPnL = unrealizedPnL
        self.cashBalance = cashBalance
        self.isTradingDay = isTradingDay
    }
}

/// Complete reconstructed account point and held positions at a past moment (`PLAN.md` `T26`).
public struct PastAccountSnapshot: Sendable, Hashable, Codable {
    public let account: PastAccountPoint
    public let positions: [Position]
    /// `Contract.id`s whose average cost at the moment cannot be known, because the fill that closed the holding came without its realized P&L.
    ///
    /// Quantity, market value, day P&L and net liquidation of these holdings are right; their average price, unrealized P&L and
    /// realized P&L (and so the account's unrealized P&L) are not known and belong on screen as a dash.
    public let contractIdsWithUnknownCost: Set<String>

    public init(
        account: PastAccountPoint,
        positions: [Position],
        contractIdsWithUnknownCost: Set<String> = []
    ) {
        self.account = account
        self.positions = positions
        self.contractIdsWithUnknownCost = contractIdsWithUnknownCost
    }
}

/// Outcome of evaluating `PastAccount` at a moment (`PLAN.md` `T26`).
///
/// Distinguishes a trade date whose fills are not completely known (`.unknownTradeDate`) from an empty portfolio
/// (`.ready` with `positions == []`), and reports `.missingPrices` if a required contract price has not arrived yet.
public enum PastAccountEvaluation: Sendable, Hashable {
    case ready(PastAccountSnapshot)
    case unknownTradeDate(TradeDate)
    case missingPrices([Contract])

    public var snapshot: PastAccountSnapshot? {
        if case .ready(let snapshot) = self {
            return snapshot
        }
        return nil
    }

    public var isKnownTradeDate: Bool {
        if case .unknownTradeDate = self {
            return false
        }
        return true
    }
}

/// What the fills alone say of a moment, whatever prices are missing (`A108`).
public struct PastHoldings: Sendable, Hashable {
    /// Every holding with its quantity. What hangs on a price that has not come is `nil`.
    public let positions: [Position]
    public let realizedPnL: Double
}

/// Pure historical portfolio and account reconstructor (`PLAN.md` `T26`).
///
/// Computes positions, trade-date daily P&L, realized P&L, and net liquidation at any past moment strictly out of:
/// - the held `positionsNow` and `accountNow` at `now`,
/// - the `executions` recorded since then,
/// - the `knownTradeDates` for which all fills are known (from the Gateway or an imported IB statement), and
/// - a contract price lookup at the requested moment.
///
/// A trade date whose fills are not completely known (or separated from `today` by any unknown trading day) is reported
/// as unknown — never as an empty portfolio or zero P&L.
///
/// Commissions: IB's average cost includes them and they leave the account with the fill (`GATEWAY-FACTS.md`, "Real orders"),
/// so both are taken back when a fill is undone. Day P&L is the movement of prices without them, as in `PortfolioCalculator`.
///
/// What IB's API does not report is not in the result either: deposits, withdrawals, dividends, interest, splits, and options
/// that expired or were assigned without an execution.
public struct PastAccount: Sendable {
    private struct UnwoundHolding: Sendable {
        var quantity: Decimal
        /// Signed share-unit cost basis (`Double(quantity) * averagePrice`, prior to multiplying by `contract.multiplier`).
        var totalUnitCost: Double
        /// False once a closing fill without a realized P&L had to be undone: the cost before it is not known.
        var isCostKnown: Bool = true

        var averagePrice: Double {
            guard quantity != 0 else { return 0.0 }
            return max(0.0, BarStatistics.roundHalfUp(totalUnitCost / Double(quantity), decimals: 4))
        }
    }

    public let accountNow: AccountFigures
    public let positionsNow: [Position]
    public let executions: [OrderExecution]
    public let knownTradeDates: Set<TradeDate>
    public let now: Date
    public let schedule: SessionSchedule
    /// Whether commissions are part of the average cost and of the cash (`true` for IB; the invented history of the sample leaves them out).
    public let countsCommissions: Bool
    /// What the account holds beside its positions, as it was worked out once; `nil` works it out from the figures of now. Those are up to
    /// three minutes old and the prices are not, so a moment that stands would move with every price (`A110`).
    public var balance: Double?

    public init(
        accountNow: AccountFigures,
        positionsNow: [Position],
        executions: [OrderExecution],
        knownTradeDates: Set<TradeDate>,
        now: Date,
        schedule: SessionSchedule = .usEquities,
        countsCommissions: Bool = true
    ) {
        self.accountNow = accountNow
        self.positionsNow = positionsNow.filter { $0.accountId == accountNow.accountId }
        self.executions = executions
        self.knownTradeDates = knownTradeDates
        self.now = now
        self.schedule = schedule
        self.countsCommissions = countsCommissions
    }

    public init(
        accountNow: AccountFigures,
        positionsNow: [Position],
        executions: [OrderExecution],
        knownTradeDates: Set<TradeDate>,
        clock: any KeelClock,
        schedule: SessionSchedule = .usEquities,
        countsCommissions: Bool = true
    ) {
        self.init(
            accountNow: accountNow,
            positionsNow: positionsNow,
            executions: executions,
            knownTradeDates: knownTradeDates,
            now: clock.now,
            schedule: schedule,
            countsCommissions: countsCommissions
        )
    }

    // MARK: - Known Trade-Date Reachability

    /// Today's active `TradeDate` at `now` according to `schedule`.
    public var today: TradeDate {
        schedule.tradeDate(at: now)
    }

    /// Every trading day `<= today` that can be reconstructed without crossing any trading day whose fills are unknown.
    public var reachableKnownTradeDates: Set<TradeDate> {
        let currentToday = today
        guard isAnswered(currentToday) else {
            return []
        }
        let earliestCandidate = knownTradeDates.min() ?? currentToday

        var reachable: Set<TradeDate> = [currentToday]
        var cursor = currentToday
        while cursor > earliestCandidate {
            let prev = schedule.previousTradingDay(before: cursor)
            guard prev < cursor, knownTradeDates.contains(prev) else {
                break
            }
            reachable.insert(prev)
            cursor = prev
        }
        return reachable
    }

    /// Returns `true` when `tradeDate` is a trading day `<= today` and every trading day from `tradeDate` through `today` has complete fill history.
    public func isTradeDateKnown(_ tradeDate: TradeDate) -> Bool {
        let currentToday = today
        guard tradeDate <= currentToday, schedule.isTradingDay(tradeDate) else {
            return false
        }
        var cursor = tradeDate
        while cursor <= currentToday {
            if schedule.isTradingDay(cursor) && !isAnswered(cursor) {
                return false
            }
            cursor = cursor.addingCalendarDays(1)
        }
        return true
    }

    /// All fills of `tradeDate` are known: it was answered, or it is a coming day whose first session has not begun (the weekend before a Monday).
    private func isAnswered(_ tradeDate: TradeDate) -> Bool {
        if knownTradeDates.contains(tradeDate) {
            return true
        }
        guard let firstStart = schedule.segments(for: tradeDate).first(where: { $0.kind != .closed })?.start else {
            return false
        }
        return now < firstStart.toDate()
    }

    // MARK: - Reconstruction at a Past Moment

    /// Evaluates positions, daily P&L, realized P&L, and net liquidation at `moment`.
    public func evaluate(
        at moment: Date,
        priceAt: (Contract, Date) -> Double?,
        greeksAt: ((Contract, Date) -> OptionGreeks?)? = nil
    ) -> PastAccountEvaluation {
        var holdings: PastHoldings?
        return evaluate(at: moment, priceAt: priceAt, greeksAt: greeksAt, holdings: &holdings, needsHoldings: false)
    }

    /// What the account holds beside its positions, from the net liquidation and the prices of now; `nil` while a price is missing.
    /// IBKR's own value of the positions belongs to the same moment as its net liquidation: it goes first where it has one.
    public func balanceNow(priceAt: (Contract, Date) -> Double?) -> Double? {
        var value = 0.0
        for position in positionsNow {
            guard let price = position.marketPrice ?? priceAt(position.contract, now), price.isFinite else { return nil }
            value += Double(position.quantity) * Double(position.multiplier) * price
        }
        let named = accountNow.stockMarketValue + accountNow.optionMarketValue
        // After a trade the positions are ahead of the account, whose figures come up to three minutes later.
        let isBeforeATrade = accountNow.asOfTimestamp.map { sent in
            executions.contains { $0.accountId == accountNow.accountId && $0.timestamp > sent }
        } ?? false
        let isOfThese = named != 0 && !isBeforeATrade && abs(named - value) <= 0.05 * max(abs(named), abs(value))
        return accountNow.netLiquidation - (isOfThese ? named : value)
    }

    /// The holdings at `moment` also when a price is missing; `nil` only while the fills of its trade date are not known.
    public func holdings(
        at moment: Date,
        priceAt: (Contract, Date) -> Double?,
        greeksAt: ((Contract, Date) -> OptionGreeks?)? = nil
    ) -> PastHoldings? {
        var holdings: PastHoldings?
        _ = evaluate(at: moment, priceAt: priceAt, greeksAt: greeksAt, holdings: &holdings, needsHoldings: true)
        return holdings
    }

    private func evaluate(
        at moment: Date,
        priceAt: (Contract, Date) -> Double?,
        greeksAt: ((Contract, Date) -> OptionGreeks?)?,
        holdings: inout PastHoldings?,
        needsHoldings: Bool
    ) -> PastAccountEvaluation {
        let clampedMoment = min(moment, now)
        let currentToday = today
        let targetTradeDate = schedule.tradeDate(at: clampedMoment)

        guard isTradeDateKnown(targetTradeDate) else {
            return .unknownTradeDate(targetTradeDate)
        }

        // 1. Determine current non-position equity (`cashBalance` + accruals) at `now`.
        var missingAtNow: [Contract] = []
        var positionValueNow = 0.0
        var positionsNowByContractId: [String: Position] = [:]
        var orderedContractIds: [String] = []
        var contractsById: [String: Contract] = [:]
        var positionRecordIdsByContractId: [String: String] = [:]

        for pos in positionsNow {
            let cid = pos.contract.id
            positionsNowByContractId[cid] = pos
            if contractsById[cid] == nil {
                orderedContractIds.append(cid)
                contractsById[cid] = pos.contract
                positionRecordIdsByContractId[cid] = pos.id
            }
            guard let pxNow = pos.marketPrice ?? priceAt(pos.contract, now), pxNow.isFinite else {
                missingAtNow.append(pos.contract)
                continue
            }
            positionValueNow += Double(pos.quantity) * Double(pos.multiplier) * pxNow
        }
        if !missingAtNow.isEmpty, !needsHoldings, balance == nil {
            return .missingPrices(deduplicateContracts(missingAtNow))
        }
        let nonPositionBalanceNow = balance ?? (accountNow.netLiquidation - positionValueNow)

        // 2. Filter relevant fills (`<= now` for `accountNow.accountId`) and sort newest-first for deterministic backward unwinding.
        let accountExecutions = executions
            .filter { $0.accountId == accountNow.accountId && $0.timestamp <= now }
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.timestamp != rhs.element.timestamp {
                    return lhs.element.timestamp > rhs.element.timestamp
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        for fill in accountExecutions {
            let cid = fill.contract.id
            if contractsById[cid] == nil {
                orderedContractIds.append(cid)
                contractsById[cid] = fill.contract
                positionRecordIdsByContractId[cid] = (fill.contract.kind == .option) ? cid : fill.contract.symbol
            }
        }

        // 3. Rewind holdings and cash from `now` back to `clampedMoment`, and further back to the start of `targetTradeDate`
        //    so we know exact carried quantities entering `targetTradeDate`.
        var stateAtMoment: [String: UnwoundHolding] = [:]
        for pos in positionsNow {
            stateAtMoment[pos.contract.id] = UnwoundHolding(
                quantity: pos.quantity,
                totalUnitCost: Double(pos.quantity) * pos.averagePrice
            )
        }

        var cashAtMoment = nonPositionBalanceNow
        for fill in accountExecutions where fill.timestamp > clampedMoment {
            let cid = fill.contract.id
            var holding = stateAtMoment[cid] ?? UnwoundHolding(quantity: 0, totalUnitCost: 0.0)
            unwindFill(fill, on: &holding)
            stateAtMoment[cid] = holding

            let signedFill = Self.signedQuantity(of: fill)
            cashAtMoment += Double(signedFill) * Double(fill.contract.multiplier) * fill.price
            if countsCommissions {
                cashAtMoment += Self.commission(of: fill)
            }
        }

        var stateAtTradeDateStart = stateAtMoment
        var activeFillsOnTargetDateByContract: [String: [OrderExecution]] = [:]
        var realizedByContract: [String: Double] = [:]
        var contractIdsWithUnknownCost = Set<String>()
        for fill in accountExecutions where fill.timestamp <= clampedMoment {
            let fillTD = schedule.tradeDate(at: fill.timestamp)
            if fillTD == targetTradeDate {
                let cid = fill.contract.id
                activeFillsOnTargetDateByContract[cid, default: []].append(fill)
                var holding = stateAtTradeDateStart[cid] ?? UnwoundHolding(quantity: 0, totalUnitCost: 0.0)
                unwindFill(fill, on: &holding)
                stateAtTradeDateStart[cid] = holding

                if let realized = realizedPnL(of: fill, before: holding) {
                    realizedByContract[cid, default: 0.0] += realized
                } else if Self.isClosing(fill, quantityBefore: holding.quantity) {
                    contractIdsWithUnknownCost.insert(cid)
                }
            }
        }

        // 4. Resolve prices at `clampedMoment` and previous-day regular closes for `targetTradeDate`.
        let priorTradingDay = schedule.previousTradingDay(before: targetTradeDate)
        var missingContracts: [Contract] = []
        var pricesAtMoment: [String: Double] = [:]
        var previousCloses: [String: Double] = [:]

        for cid in orderedContractIds {
            guard let contract = contractsById[cid] else { continue }
            let qtyAtMoment = stateAtMoment[cid]?.quantity ?? 0
            let carriedQty = stateAtTradeDateStart[cid]?.quantity ?? 0
            let activeFills = activeFillsOnTargetDateByContract[cid] ?? []

            guard qtyAtMoment != 0 || carriedQty != 0 || !activeFills.isEmpty else {
                continue
            }

            if qtyAtMoment != 0 {
                let resolvedCurrentPrice: Double?
                if clampedMoment == now, let nowMark = positionsNowByContractId[cid]?.marketPrice {
                    resolvedCurrentPrice = nowMark
                } else {
                    resolvedCurrentPrice = priceAt(contract, clampedMoment)
                }
                if let px = resolvedCurrentPrice, px.isFinite {
                    pricesAtMoment[cid] = px
                } else {
                    missingContracts.append(contract)
                }
            }

            let resolvedPrevClose: Double?
            if targetTradeDate == currentToday, let knownPrev = positionsNowByContractId[cid]?.previousClose {
                resolvedPrevClose = knownPrev
            } else {
                resolvedPrevClose = previousRegularCloseTimestamp(for: contract, on: priorTradingDay)
                    .flatMap { priceAt(contract, $0) }
            }

            if let prevPx = resolvedPrevClose, prevPx.isFinite {
                previousCloses[cid] = prevPx
            } else if carriedQty != 0 {
                missingContracts.append(contract)
            }
        }

        if !missingContracts.isEmpty, !needsHoldings {
            return .missingPrices(deduplicateContracts(missingContracts))
        }

        // 5. Build reconstructed positions and aggregate trade-date P&L, realized P&L, unrealized P&L, and net liquidation.
        var reconstructedPositions: [Position] = []
        var totalPositionMarketValue = 0.0
        var totalDayPnL = 0.0
        var totalUnrealizedPnL = 0.0

        for cid in orderedContractIds {
            guard let contract = contractsById[cid] else { continue }
            let holding = stateAtMoment[cid] ?? UnwoundHolding(quantity: 0, totalUnitCost: 0.0)
            let qty = holding.quantity
            let carriedQty = stateAtTradeDateStart[cid]?.quantity ?? 0
            let activeFills = activeFillsOnTargetDateByContract[cid] ?? []

            guard qty != 0 || carriedQty != 0 || !activeFills.isEmpty else {
                continue
            }

            let mult = contract.multiplier
            let knownPrice = pricesAtMoment[cid]
            let markPrice = knownPrice ?? 0.0
            let prevClose = previousCloses[cid]
            let isDayKnown = (qty == 0 || knownPrice != nil) && (carriedQty == 0 || prevClose != nil)
            let netFillCost = activeFills.reduce(0.0) { acc, f in
                let sq = Double(f.side == .buy ? f.quantity : -f.quantity)
                return acc + sq * f.price
            }
            let carriedBasis = Double(carriedQty) * (prevClose ?? 0.0)
            let contractDayPnL = BarStatistics.roundHalfUp(
                Double(mult) * (Double(qty) * markPrice - carriedBasis - netFillCost),
                decimals: 2
            )
            totalDayPnL += contractDayPnL

            guard qty != 0 else {
                continue
            }

            if !holding.isCostKnown {
                contractIdsWithUnknownCost.insert(cid)
            }
            let avgPrice = holding.averagePrice
            let unrealized = BarStatistics.roundHalfUp(
                (markPrice - avgPrice) * Double(qty) * Double(mult),
                decimals: 2
            )
            totalUnrealizedPnL += unrealized
            totalPositionMarketValue += Double(qty) * Double(mult) * markPrice

            let contractRealized: Double?
            if let sum = realizedByContract[cid] {
                contractRealized = BarStatistics.roundHalfUp(sum, decimals: 2)
            } else if clampedMoment == now {
                contractRealized = positionsNowByContractId[cid]?.realizedPnL
            } else {
                contractRealized = nil
            }

            let resolvedGreeks: OptionGreeks?
            if contract.kind == .option {
                if let customGreeks = greeksAt?(contract, clampedMoment) {
                    resolvedGreeks = customGreeks
                } else if clampedMoment == now {
                    resolvedGreeks = positionsNowByContractId[cid]?.greeks
                } else {
                    resolvedGreeks = nil
                }
            } else {
                resolvedGreeks = nil
            }

            if let builtPosition = try? Position(
                id: positionRecordIdsByContractId[cid] ?? contract.id,
                accountId: accountNow.accountId,
                contract: contract,
                quantity: qty,
                averagePrice: avgPrice,
                marketPrice: knownPrice,
                previousClose: prevClose,
                dayPnL: isDayKnown ? contractDayPnL : nil,
                unrealizedPnL: knownPrice == nil ? nil : unrealized,
                realizedPnL: contractRealized,
                greeks: resolvedGreeks
            ) {
                reconstructedPositions.append(builtPosition)
            }
        }

        let totalRealized: Double
        if clampedMoment == now {
            totalRealized = BarStatistics.roundHalfUp(accountNow.realizedPnL, decimals: 2)
        } else {
            totalRealized = BarStatistics.roundHalfUp(realizedByContract.values.reduce(0.0, +), decimals: 2)
        }

        if needsHoldings { holdings = PastHoldings(positions: reconstructedPositions, realizedPnL: totalRealized) }
        let missing = missingAtNow.isEmpty ? missingContracts : missingAtNow
        guard missing.isEmpty else { return .missingPrices(deduplicateContracts(missing)) }

        let wall = EasternWallTime(date: clampedMoment)
        let point = PastAccountPoint(
            timestamp: clampedMoment,
            tradeDate: targetTradeDate,
            netLiquidation: BarStatistics.roundHalfUp(cashAtMoment + totalPositionMarketValue, decimals: 2),
            dayPnL: BarStatistics.roundHalfUp(totalDayPnL, decimals: 2),
            realizedPnL: totalRealized,
            unrealizedPnL: BarStatistics.roundHalfUp(totalUnrealizedPnL, decimals: 2),
            cashBalance: BarStatistics.roundHalfUp(cashAtMoment, decimals: 2),
            isTradingDay: schedule.isTradingDay(wall.calendarDate)
        )

        return .ready(
            PastAccountSnapshot(
                account: point,
                positions: reconstructedPositions,
                contractIdsWithUnknownCost: contractIdsWithUnknownCost
            )
        )
    }

    /// Returns the reconstructed `PastAccountSnapshot` at `moment`, or `nil` when `moment`'s trade date is unknown or required prices are missing.
    public func snapshot(
        at moment: Date,
        priceAt: (Contract, Date) -> Double?,
        greeksAt: ((Contract, Date) -> OptionGreeks?)? = nil
    ) -> PastAccountSnapshot? {
        evaluate(at: moment, priceAt: priceAt, greeksAt: greeksAt).snapshot
    }

    /// Returns the reconstructed `PastAccountPoint` at `moment`, or `nil` when `moment`'s trade date is unknown or required prices are missing.
    public func accountAt(
        _ moment: Date,
        priceAt: (Contract, Date) -> Double?
    ) -> PastAccountPoint? {
        snapshot(at: moment, priceAt: priceAt)?.account
    }

    /// Returns the reconstructed `[Position]` at `moment`, or `nil` when `moment`'s trade date is unknown or required prices are missing.
    public func positionsAt(
        _ moment: Date,
        priceAt: (Contract, Date) -> Double?,
        greeksAt: ((Contract, Date) -> OptionGreeks?)? = nil
    ) -> [Position]? {
        snapshot(at: moment, priceAt: priceAt, greeksAt: greeksAt)?.positions
    }

    /// Dictionary-backed convenience overload of `accountAt` keyed by `Contract.id`.
    public func accountAt(
        _ moment: Date,
        pricesByContractId: [String: Double],
        previousClosesByContractId: [String: Double] = [:]
    ) -> PastAccountPoint? {
        let clamped = min(moment, now)
        return accountAt(clamped) { contract, instant in
            if instant == clamped {
                return pricesByContractId[contract.id]
            }
            if instant < clamped, let prev = previousClosesByContractId[contract.id] {
                return prev
            }
            return pricesByContractId[contract.id]
        }
    }

    /// Dictionary-backed convenience overload of `positionsAt` keyed by `Contract.id`.
    public func positionsAt(
        _ moment: Date,
        pricesByContractId: [String: Double],
        previousClosesByContractId: [String: Double] = [:],
        greeksByContractId: [String: OptionGreeks] = [:]
    ) -> [Position]? {
        let clamped = min(moment, now)
        return positionsAt(
            clamped,
            priceAt: { contract, instant in
                if instant == clamped {
                    return pricesByContractId[contract.id]
                }
                if instant < clamped, let prev = previousClosesByContractId[contract.id] {
                    return prev
                }
                return pricesByContractId[contract.id]
            },
            greeksAt: { contract, _ in
                greeksByContractId[contract.id]
            }
        )
    }

    /// Computes the whole-day P&L for a known `tradeDate` (`now` for `today`, or the end of `tradeDate` prior to the `8:00 PM` ET roll for past trading days; `nil` when `tradeDate` is unknown).
    public func dayPnL(
        on tradeDate: TradeDate,
        priceAt: (Contract, Date) -> Double?
    ) -> Double? {
        guard isTradeDateKnown(tradeDate) else {
            return nil
        }
        let evaluationInstant: Date
        if tradeDate == today {
            evaluationInstant = now
        } else {
            evaluationInstant = tradeDate.easternDate(
                minuteOfDay: TradeDate.rollMinuteET - 1,
                second: 59
            )
        }
        return accountAt(evaluationInstant, priceAt: priceAt)?.dayPnL
    }

    // MARK: - Private Unwinding & Schedule Helpers

    private static func commission(of fill: OrderExecution) -> Double {
        guard let commission = fill.commission, commission.isFinite, commission > 0.0 else { return 0.0 }
        return commission
    }

    private static func signedQuantity(of fill: OrderExecution) -> Decimal {
        (fill.side == .buy) ? fill.quantity : -fill.quantity
    }

    private static func isClosing(_ fill: OrderExecution, quantityBefore: Decimal) -> Bool {
        quantityBefore != 0 && (quantityBefore > 0) != (signedQuantity(of: fill) > 0)
    }

    /// The realized P&L IB reported with `fill`, or the same figure worked out from the average cost when the report has none; `nil` for an opening fill or an unknown cost.
    private func realizedPnL(
        of fill: OrderExecution,
        before holding: UnwoundHolding
    ) -> Double? {
        if let reported = fill.realizedPnL, reported.isFinite {
            return reported
        }
        guard Self.isClosing(fill, quantityBefore: holding.quantity), holding.isCostKnown else {
            return nil
        }
        let closed = min(fill.quantity, abs(holding.quantity))
        let direction = holding.quantity > 0 ? 1.0 : -1.0
        let average = holding.totalUnitCost / Double(holding.quantity)
        let closingCommission = Self.commission(of: fill) * Double(closed) / Double(fill.quantity)
        return (fill.price - average) * Double(closed) * Double(fill.contract.multiplier) * direction - closingCommission
    }

    /// Takes one fill back: `holding` is the state right after it and becomes the state right before it.
    private func unwindFill(_ fill: OrderExecution, on holding: inout UnwoundHolding) {
        guard fill.quantity > 0 else { return }
        let after = holding
        let signedFill = Self.signedQuantity(of: fill)
        let quantityBefore = after.quantity - signedFill

        // The fill opened the holding: nothing was held before it.
        guard quantityBefore != 0 else {
            holding = UnwoundHolding(quantity: 0, totalUnitCost: 0.0)
            return
        }

        let multiplier = Double(max(1, fill.contract.multiplier))

        // The fill added to the holding. A commission raises the cost of a long holding and lowers the proceeds of a short one:
        // in the signed cost it is an addition either way.
        guard Self.isClosing(fill, quantityBefore: quantityBefore) else {
            let commissionPerUnit = countsCommissions ? Self.commission(of: fill) / multiplier : 0.0
            let costBefore = after.totalUnitCost - Double(signedFill) * fill.price - commissionPerUnit
            let hasRightSign = (quantityBefore > 0) == (costBefore > 0.0)
            holding = UnwoundHolding(
                quantity: quantityBefore,
                totalUnitCost: hasRightSign ? costBefore : 0.0,
                isCostKnown: after.isCostKnown && hasRightSign
            )
            return
        }

        // The fill closed a part of the holding: closing leaves the average cost as it was.
        let closedOnlyAPart = after.quantity != 0 && (after.quantity > 0) == (quantityBefore > 0)
        if closedOnlyAPart && after.isCostKnown {
            let average = after.totalUnitCost / Double(after.quantity)
            holding = UnwoundHolding(quantity: quantityBefore, totalUnitCost: Double(quantityBefore) * average)
            return
        }

        // The fill closed all of it (or turned it around): the cost is in the realized P&L that IB reported with the fill.
        guard let realized = fill.realizedPnL, realized.isFinite else {
            holding = UnwoundHolding(
                quantity: quantityBefore,
                totalUnitCost: Double(quantityBefore) * fill.price,
                isCostKnown: false
            )
            return
        }
        let closed = min(fill.quantity, abs(quantityBefore))
        let direction = quantityBefore > 0 ? 1.0 : -1.0
        let closingCommission = Self.commission(of: fill) * Double(closed) / Double(fill.quantity)
        let average = max(0.0, fill.price - direction * (realized + closingCommission) / (Double(closed) * multiplier))
        holding = UnwoundHolding(quantity: quantityBefore, totalUnitCost: Double(quantityBefore) * average)
    }

    /// The regular close of `priorTradingDay`, by the contract's own hours where it has any (options on some ETFs close at 4:15 PM).
    private func previousRegularCloseTimestamp(for contract: Contract, on priorTradingDay: TradeDate) -> Date? {
        schedule.regularCloseMinute(of: contract, on: priorTradingDay).map { priorTradingDay.easternDate(minuteOfDay: $0) }
    }

    private func deduplicateContracts(_ list: [Contract]) -> [Contract] {
        var seen = Set<String>()
        var output: [Contract] = []
        for contract in list where seen.insert(contract.id).inserted {
            output.append(contract)
        }
        return output
    }
}

extension SessionSchedule {
    /// The minute the Regular session of `contract` ends on `date`, by its own hours where it has any.
    func regularCloseMinute(of contract: Contract, on date: TradeDate) -> Int? {
        guard contract.tradingHours != nil || contract.liquidHours != nil else { return regularCloseMinute(on: date) }
        let own = contract.sessionSchedule()
        guard own.isHalfDay(date) == isHalfDay(date), let ownClose = own.regularCloseMinute(on: date) else {
            return regularCloseMinute(on: date)
        }
        return ownClose
    }
}
