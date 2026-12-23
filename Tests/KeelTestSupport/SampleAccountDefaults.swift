import Foundation
import KeelCore
import KeelDomain
import KeelStorage

/// The account of the tests that do not care whose account it is. Until `A49` this was a default value of the domain itself, where a
/// forgotten account went unseen. The app cannot reach any of it: there, what belongs to an account names it.
extension AccountNumber {
    public static let sample = AccountNumber(written: "DU0000000")
}

/// A number that a test writes down. The app has to read one.
extension AccountNumber: ExpressibleByStringLiteral {
    public init(stringLiteral value: StaticString) {
        self.init(written: value)
    }
}

extension Order {
    public init(
        id: String? = nil, orderId: Int, permId: Int? = nil, clientId: Int = 0, parentId: Int? = nil, parentPermId: Int? = nil,
        contract: Contract, comboLegs: [ComboOrderLeg] = [], side: OrderSide, orderType: String, totalQuantity: Decimal? = nil,
        filledQuantity: Decimal = 0, limitPrice: Double? = nil, auxPrice: Double? = nil, trailingPercent: Double? = nil,
        trailStopPrice: Double? = nil, limitPriceOffset: Double? = nil, percentOffset: Double? = nil,
        averageFillPrice: Double? = nil, marketCapPrice: Double? = nil, tif: TimeInForce = .day, goodTillDate: String? = nil,
        goodAfterTime: String? = nil, tradingHours: String = "regular", outsideRth: Bool = false, includeEarly: Bool = false,
        displaySize: Int? = nil, allOrNone: Bool = false, hidden: Bool = false, sweepToFill: Bool = false,
        discretionaryAmount: Double? = nil, triggerMethod: Int = 0, ocaGroup: String? = nil, ocaType: Int? = nil,
        transmit: Bool = true, whatIf: Bool = false, algoStrategy: String? = nil, algoParams: [String: String] = [:],
        conditions: [OrderConditionSpec] = [], hasUnshownCondition: Bool = false, conditionsCancelOrder: Bool = false,
        conditionsIgnoreRth: Bool = false, adjustedOrderType: String? = nil, adjustedTriggerPrice: Double? = nil,
        adjustedStopPrice: Double? = nil, adjustedStopLimitPrice: Double? = nil, adjustedTrailingAmount: Double? = nil,
        adjustableTrailingUnit: Int? = nil, orderRef: String? = nil, status: IBOrderStatus = .submitted,
        whyHeld: String? = nil, rejectReason: String? = nil
    ) throws(DomainScopeError) {
        try self.init(
            id: id, orderId: orderId, permId: permId, clientId: clientId, parentId: parentId, parentPermId: parentPermId,
            accountId: .sample, contract: contract, comboLegs: comboLegs, side: side, orderType: orderType,
            totalQuantity: totalQuantity, filledQuantity: filledQuantity, limitPrice: limitPrice, auxPrice: auxPrice,
            trailingPercent: trailingPercent, trailStopPrice: trailStopPrice, limitPriceOffset: limitPriceOffset,
            percentOffset: percentOffset, averageFillPrice: averageFillPrice, marketCapPrice: marketCapPrice, tif: tif,
            goodTillDate: goodTillDate, goodAfterTime: goodAfterTime, tradingHours: tradingHours, outsideRth: outsideRth,
            includeEarly: includeEarly, displaySize: displaySize, allOrNone: allOrNone, hidden: hidden, sweepToFill: sweepToFill,
            discretionaryAmount: discretionaryAmount, triggerMethod: triggerMethod, ocaGroup: ocaGroup, ocaType: ocaType,
            transmit: transmit, whatIf: whatIf, algoStrategy: algoStrategy, algoParams: algoParams, conditions: conditions,
            hasUnshownCondition: hasUnshownCondition, conditionsCancelOrder: conditionsCancelOrder,
            conditionsIgnoreRth: conditionsIgnoreRth, adjustedOrderType: adjustedOrderType,
            adjustedTriggerPrice: adjustedTriggerPrice, adjustedStopPrice: adjustedStopPrice,
            adjustedStopLimitPrice: adjustedStopLimitPrice, adjustedTrailingAmount: adjustedTrailingAmount,
            adjustableTrailingUnit: adjustableTrailingUnit, orderRef: orderRef, status: status, whyHeld: whyHeld,
            rejectReason: rejectReason
        )
    }
}

extension OrderExecution {
    public init(
        id: String? = nil, execId: String, orderId: Int, clientId: Int = 0, contract: Contract, side: OrderSide, quantity: Decimal,
        price: Double, venue: String, timestamp: Date, session: String? = nil, tradeDayOffset: Int? = nil,
        commission: Double? = nil, realizedPnL: Double? = nil, isLiquidation: Bool = false, pendingPriceRevision: Bool = false
    ) throws(DomainScopeError) {
        try self.init(
            id: id, execId: execId, orderId: orderId, clientId: clientId, accountId: .sample, contract: contract, side: side,
            quantity: quantity, price: price, venue: venue, timestamp: timestamp, session: session, tradeDayOffset: tradeDayOffset,
            commission: commission, realizedPnL: realizedPnL, isLiquidation: isLiquidation,
            pendingPriceRevision: pendingPriceRevision
        )
    }
}

extension AccountFigures {
    public init(
        mode: AccountMode? = nil, currency: String = "USD", netLiquidation: Double, dayPnL: Double, unrealizedPnL: Double,
        realizedPnL: Double, excessLiquidity: Double, buyingPower: Double, initialMargin: Double, maintenanceMargin: Double,
        cash: Double, stockMarketValue: Double, optionMarketValue: Double, equityWithLoan: Double, availableFunds: Double,
        leverage: Double, accruedDividends: Double = 0, accruedInterest: Double = 0, sma: Double = 0, cushion: Double? = nil,
        dayTradesRemaining: Int, dayTradesRemainingWindow: [Int] = [], asOfLabel: String? = nil, asOfMinuteET: Int? = nil,
        asOfTimestamp: Date? = nil, lookAhead: MarginLookAhead? = nil, postExpiration: PostExpirationOutlook? = nil
    ) throws(DomainScopeError) {
        try self.init(
            accountId: .sample, mode: mode, currency: currency, netLiquidation: netLiquidation, dayPnL: dayPnL,
            unrealizedPnL: unrealizedPnL, realizedPnL: realizedPnL, excessLiquidity: excessLiquidity, buyingPower: buyingPower,
            initialMargin: initialMargin, maintenanceMargin: maintenanceMargin, cash: cash, stockMarketValue: stockMarketValue,
            optionMarketValue: optionMarketValue, equityWithLoan: equityWithLoan, availableFunds: availableFunds,
            leverage: leverage, accruedDividends: accruedDividends, accruedInterest: accruedInterest, sma: sma, cushion: cushion,
            dayTradesRemaining: dayTradesRemaining, dayTradesRemainingWindow: dayTradesRemainingWindow, asOfLabel: asOfLabel,
            asOfMinuteET: asOfMinuteET, asOfTimestamp: asOfTimestamp, lookAhead: lookAhead, postExpiration: postExpiration
        )
    }
}

extension Position {
    public init(
        id: String? = nil, contract: Contract, quantity: Decimal, averagePrice: Double, marketPrice: Double? = nil,
        previousClose: Double? = nil, dayPnL: Double? = nil, unrealizedPnL: Double? = nil, realizedPnL: Double? = nil,
        greeks: OptionGreeks? = nil
    ) throws(DomainScopeError) {
        try self.init(
            id: id, accountId: .sample, contract: contract, quantity: quantity, averagePrice: averagePrice,
            marketPrice: marketPrice, previousClose: previousClose, dayPnL: dayPnL, unrealizedPnL: unrealizedPnL,
            realizedPnL: realizedPnL, greeks: greeks
        )
    }
}

extension GatewayInfoSnapshot {
    public init(
        host: String = "127.0.0.1", port: Int = 4_002, clientId: Int = 0, accountMode: AccountMode? = nil,
        serverVersion: Int = GatewayInfoSnapshot.defaultMockServerVersion,
        gatewayVersionLabel: String = GatewayInfoSnapshot.defaultGatewayVersionLabel, isReadOnlyAPI: Bool = false,
        nightlyRestartMinuteET: Int? = nil, nightlyRestartLabel: String? = "11:45 PM ET", autoReconnect: Bool = true,
        usEquitiesPermission: BrokerMarketDataPermission? = nil, usEquitiesPermissionLabel: String? = nil,
        usOptionsPermission: BrokerMarketDataPermission? = nil, usOptionsPermissionLabel: String? = nil,
        delayedSymbols: [String] = ["F", "PFE"], farms: [BrokerDataFarmStatus] = [],
        budget: BrokerDataBudget = BrokerDataBudget(), unreadMessages: Int = 0
    ) {
        self.init(
            host: host, port: port, clientId: clientId, accountId: .sample, accountMode: accountMode, serverVersion: serverVersion,
            gatewayVersionLabel: gatewayVersionLabel, isReadOnlyAPI: isReadOnlyAPI, nightlyRestartMinuteET: nightlyRestartMinuteET,
            nightlyRestartLabel: nightlyRestartLabel, autoReconnect: autoReconnect, usEquitiesPermission: usEquitiesPermission,
            usEquitiesPermissionLabel: usEquitiesPermissionLabel, usOptionsPermission: usOptionsPermission,
            usOptionsPermissionLabel: usOptionsPermissionLabel, delayedSymbols: delayedSymbols, farms: farms, budget: budget,
            unreadMessages: unreadMessages
        )
    }
}

extension BrokerOrderRequest {
    public init(
        clientId: Int = 0, contract: Contract, comboLegs: [ComboOrderLeg] = [], nonGuaranteedCombo: Bool = false,
        side: OrderSide, orderType: String, quantity: Int, limitPrice: Double? = nil, auxPrice: Double? = nil,
        trailingPercent: Double? = nil, trailStopPrice: Double? = nil, limitPriceOffset: Double? = nil,
        percentOffset: Double? = nil, tif: TimeInForce = .day, goodTillDate: String? = nil, goodAfterTime: String? = nil,
        tradingHours: TradingHoursChoice = .regular, displaySize: Int? = nil, allOrNone: Bool = false,
        algoStrategy: String? = nil, adaptivePriority: AdaptivePriority? = nil, conditions: [OrderConditionSpec] = [],
        conditionsCancelOrder: Bool = false, conditionsIgnoreRth: Bool = false, adjustableStop: OneTimeStopAdjustment? = nil,
        bracket: BrokerBracketAttachment? = nil, ocaGroup: String? = nil, orderRef: String? = nil,
        closesPosition: Bool = false, cancelsWorkingOrderIds: [String] = []
    ) {
        self.init(
            accountId: .sample, clientId: clientId, contract: contract, comboLegs: comboLegs,
            nonGuaranteedCombo: nonGuaranteedCombo, side: side, orderType: orderType, quantity: quantity, limitPrice: limitPrice,
            auxPrice: auxPrice, trailingPercent: trailingPercent, trailStopPrice: trailStopPrice,
            limitPriceOffset: limitPriceOffset, percentOffset: percentOffset, tif: tif, goodTillDate: goodTillDate,
            goodAfterTime: goodAfterTime, tradingHours: tradingHours, displaySize: displaySize, allOrNone: allOrNone,
            algoStrategy: algoStrategy, adaptivePriority: adaptivePriority, conditions: conditions,
            conditionsCancelOrder: conditionsCancelOrder, conditionsIgnoreRth: conditionsIgnoreRth, adjustableStop: adjustableStop,
            bracket: bracket, ocaGroup: ocaGroup, orderRef: orderRef, closesPosition: closesPosition,
            cancelsWorkingOrderIds: cancelsWorkingOrderIds
        )
    }
}

extension BrokerOrderRequest {
    public init(
        draft: OrderDraft, resolvedQuantity: Int? = nil, clientId: Int = 0, bracketStopType: String = "STP LMT",
        cancelsWorkingOrderIds: [String] = [], quote: Quote? = nil, rule: PriceIncrementRule? = nil
    ) {
        self.init(
            draft: draft, resolvedQuantity: resolvedQuantity, accountId: .sample, clientId: clientId,
            bracketStopType: bracketStopType, cancelsWorkingOrderIds: cancelsWorkingOrderIds, quote: quote, rule: rule
        )
    }
}

extension OptionExerciseRequest {
    public init(
        contract: Contract, action: OptionExerciseAction = .exercise, quantity: Int, overrideAutomaticAction: Bool = true
    ) {
        self.init(
            accountId: .sample, contract: contract, action: action, quantity: quantity,
            overrideAutomaticAction: overrideAutomaticAction
        )
    }
}

extension OrderDraft {
    public func toOrder(
        orderId: Int = 1, resolvedUnits: Int? = nil, quote: Quote? = nil, rule: PriceIncrementRule? = nil, status: IBOrderStatus = .submitted
    ) throws(DomainScopeError) -> Order {
        try toOrder(orderId: orderId, accountId: .sample, resolvedUnits: resolvedUnits, quote: quote, rule: rule, status: status)
    }
}

extension KeelBroker {
    /// The account the broker shows; the one of the tests when it names none.
    private var shown: AccountNumber {
        get async {
            if let number = await connectionState().accountId { return number }
            return await gatewayInfo().accountId ?? .sample
        }
    }

    public func accountFigures() async -> AccountFigures {
        guard let figures = await accountFigures(of: shown) else { preconditionFailure("The broker has no figures of its account.") }
        return figures
    }

    public func positions() async -> [Position] { await positions(of: shown) }
    public func openOrders() async -> [Order] { await openOrders(of: shown) }
    public func completedOrders() async -> [CompletedOrder] { await completedOrders(of: shown) }
    public func executions() async -> [OrderExecution] { await executions(of: shown) }

    public func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order {
        try await modifyOrder(id: id, patch: patch, in: shown)
    }

    public func cancelOrder(id: String) async throws { try await cancelOrder(id: id, in: shown) }
    public func cancelAllOrders() async throws { try await cancelAllOrders(in: shown) }
}

/// In the account that the store shows.
@MainActor
extension KeelStore {
    @discardableResult
    public func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order {
        try await modifyOrder(id: id, patch: patch, in: shownAccount ?? .sample)
    }

    public func cancelOrder(id: String) async throws { try await cancelOrder(id: id, in: shownAccount ?? .sample) }
    public func cancelAllOrders() async throws { try await cancelAllOrders(in: shownAccount ?? .sample) }
}

/// What a test writes and reads without naming an account belongs to the one of the tests; a test about accounts names them.
extension NotificationStore {
    @discardableResult
    public func append(
        _ item: NotificationItem, isHandled: Bool = false, asOf now: Date? = nil
    ) async throws(StorageError) -> StoredNotificationEntry {
        try await append(item, of: .account(.sample), isHandled: isHandled, asOf: now)
    }

    public func appendAll(_ items: [NotificationItem], asOf now: Date? = nil) async throws(StorageError) {
        try await appendAll(items, for: .sample, asOf: now)
    }

    @discardableResult
    public func load(asOf now: Date? = nil) async throws(StorageError) -> [StoredNotificationEntry] { try await load(for: .sample, asOf: now) }

    public func allEntries(isLocked: Bool = false) async throws(StorageError) -> [StoredNotificationEntry] {
        try await allEntries(for: .sample, isLocked: isLocked)
    }

    public func allItems(isLocked: Bool = false) async throws(StorageError) -> [NotificationItem] {
        try await allItems(for: .sample, isLocked: isLocked)
    }

    @discardableResult
    public func markRead(id: String, isRead: Bool = true) async throws(StorageError) -> Bool { try await markRead(id: id, in: .sample, isRead: isRead) }

    @discardableResult
    public func markAllRead() async throws(StorageError) -> Int { try await markAllRead(in: .sample) }

    @discardableResult
    public func setHandled(id: String, isHandled: Bool = true) async throws(StorageError) -> StoredNotificationEntry? {
        try await setHandled(id: id, in: .sample, isHandled: isHandled)
    }

    @discardableResult
    public func dismiss(id: String) async throws(StorageError) -> StoredNotificationEntry? { try await dismiss(id: id, in: .sample) }

    public func badgeSummary(isConnectionUp: Bool = true) async throws(StorageError) -> NotificationBadgeSummary {
        try await badgeSummary(for: .sample, isConnectionUp: isConnectionUp)
    }

    public func popoverGroups(
        filter: NotificationPopoverFilter = .all, relativeTo now: Date, isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        try await popoverGroups(for: .sample, filter: filter, relativeTo: now, isLocked: isLocked)
    }

    public func pageGroups(
        category: NotificationPageCategory = .needsAction, relativeTo now: Date, isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        try await pageGroups(for: .sample, category: category, relativeTo: now, isLocked: isLocked)
    }
}
