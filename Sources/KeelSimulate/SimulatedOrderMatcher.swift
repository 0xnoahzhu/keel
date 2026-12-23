import Foundation
import KeelDomain

///Mutable simulation wrapper around an immutable `Order` tracking tick-level placement, partial fills, stop activation, pending cancellation, and deferred margin rejection.
public struct SimulatedWorkingOrderEntry: Sendable, Hashable {
    public var order: Order
    public var placedTick: Int
    public var placedAt: Date?
    public var lastFillTick: Int?
    public var cancelRequestedTick: Int?
    public var pendingMarginRejectReason: String?
    public var isStopTriggered: Bool
    public var isHeldForParent: Bool
    public var closesPosition: Bool

    public init(
        order: Order,
        placedTick: Int,
        placedAt: Date? = nil,
        lastFillTick: Int? = nil,
        cancelRequestedTick: Int? = nil,
        pendingMarginRejectReason: String? = nil,
        isStopTriggered: Bool = false,
        isHeldForParent: Bool = false,
        closesPosition: Bool = false
    ) {
        self.order = order
        self.placedTick = placedTick
        self.placedAt = placedAt
        self.lastFillTick = lastFillTick
        self.cancelRequestedTick = cancelRequestedTick
        self.pendingMarginRejectReason = pendingMarginRejectReason
        self.isStopTriggered = isStopTriggered
        self.isHeldForParent = isHeldForParent
        self.closesPosition = closesPosition
    }
}

/// Atomic execution slice produced when `SimulatedOrderMatcher` fills all or part of an order.
public struct SimulatedFillSlice: Sendable, Hashable {
    public let orderId: String
    public let ibOrderId: Int
    public let clientId: Int
    public let contract: Contract
    public let side: OrderSide
    public let quantity: Int
    public let price: Double
    public let venue: String
    public let isComboLeg: Bool
    public let auctionSession: SessionKind?
    public let auctionTimestamp: Date?

    public init(
        orderId: String,
        ibOrderId: Int,
        clientId: Int,
        contract: Contract,
        side: OrderSide,
        quantity: Int,
        price: Double,
        venue: String,
        isComboLeg: Bool = false,
        auctionSession: SessionKind? = nil,
        auctionTimestamp: Date? = nil
    ) {
        self.orderId = orderId
        self.ibOrderId = ibOrderId
        self.clientId = clientId
        self.contract = contract
        self.side = side
        self.quantity = quantity
        self.price = price
        self.venue = venue
        self.isComboLeg = isComboLeg
        self.auctionSession = auctionSession
        self.auctionTimestamp = auctionTimestamp
    }
}

/// Output of evaluating one deterministic simulation tick across all working orders.
public struct SimulatedTickMatchOutcome: Sendable {
    public let entries: [SimulatedWorkingOrderEntry]
    public let updatedOrders: [Order]
    public let fillSlices: [SimulatedFillSlice]
    public let rejections: [(order: Order, code: Int, reason: String)]
    public let cancellations: [(order: Order, reason: String)]

    public init(
        entries: [SimulatedWorkingOrderEntry],
        updatedOrders: [Order],
        fillSlices: [SimulatedFillSlice],
        rejections: [(order: Order, code: Int, reason: String)],
        cancellations: [(order: Order, reason: String)]
    ) {
        self.entries = entries
        self.updatedOrders = updatedOrders
        self.fillSlices = fillSlices
        self.rejections = rejections
        self.cancellations = cancellations
    }

    public var totalOrderFillEvents: Int {
        Set(fillSlices.map(\.orderId)).count
    }
}

/// Context passed into `SimulatedOrderMatcher.evaluateTick(...)` for a single simulation tick.
public struct SimulatedMatchContext: Sendable {
    public let tick: Int
    public let timestamp: Date?
    public let previousTimestamp: Date?
    public let dayOffset: Int
    public let minuteET: Int
    public let previousDayOffset: Int?
    public let previousMinuteET: Int?
    public let session: SessionKind
    public let isTradingDay: Bool
    public let regularCloseMinuteET: Int
    public let accountCushion: Double
    public let quoteForContract: @Sendable (Contract) -> Quote?

    public init(
        tick: Int,
        timestamp: Date? = nil,
        dayOffset: Int,
        minuteET: Int,
        previousMinuteET: Int? = nil,
        session: SessionKind,
        isTradingDay: Bool,
        regularCloseMinuteET: Int,
        accountCushion: Double,
        quoteForContract: @escaping @Sendable (Contract) -> Quote?
    ) {
        self.init(
            tick: tick,
            timestamp: timestamp,
            previousTimestamp: nil,
            dayOffset: dayOffset,
            minuteET: minuteET,
            previousDayOffset: nil,
            previousMinuteET: previousMinuteET,
            session: session,
            isTradingDay: isTradingDay,
            regularCloseMinuteET: regularCloseMinuteET,
            accountCushion: accountCushion,
            quoteForContract: quoteForContract
        )
    }

    public init(
        tick: Int,
        timestamp: Date? = nil,
        previousTimestamp: Date? = nil,
        dayOffset: Int,
        minuteET: Int,
        previousDayOffset: Int? = nil,
        previousMinuteET: Int? = nil,
        session: SessionKind,
        isTradingDay: Bool,
        regularCloseMinuteET: Int,
        accountCushion: Double,
        quoteForContract: @escaping @Sendable (Contract) -> Quote?
    ) {
        self.tick = tick
        self.timestamp = timestamp
        self.previousTimestamp = previousTimestamp
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.previousDayOffset = previousDayOffset
        self.previousMinuteET = previousMinuteET
        self.session = session
        self.isTradingDay = isTradingDay
        self.regularCloseMinuteET = regularCloseMinuteET
        self.accountCushion = accountCushion
        self.quoteForContract = quoteForContract
    }

    public var isOpeningAuctionMoment: Bool {
        guard isTradingDay else { return false }
        if session == .regular && minuteET == 570 {
            return true
        }
        let openTimestamp = BarGenerator.easternTimestamp(dayOffset: dayOffset, minuteET: 570)
        if let prevTs = previousTimestamp, let ts = timestamp {
            return prevTs < openTimestamp && ts >= openTimestamp
        }
        if session == .regular,
           let prev = previousMinuteET,
           (previousDayOffset == nil || previousDayOffset == dayOffset),
           prev < 570,
           minuteET >= 570 {
            return true
        }
        return false
    }

    public var isClosingAuctionMoment: Bool {
        guard isTradingDay else { return false }
        if minuteET == regularCloseMinuteET {
            return true
        }
        let closeTimestamp = BarGenerator.easternTimestamp(dayOffset: dayOffset, minuteET: regularCloseMinuteET)
        if let prevTs = previousTimestamp, let ts = timestamp {
            return prevTs < closeTimestamp && ts >= closeTimestamp
        }
        if let prev = previousMinuteET,
           (previousDayOffset == nil || previousDayOffset == dayOffset),
           prev < regularCloseMinuteET,
           minuteET >= regularCloseMinuteET {
            return true
        }
        return false
    }
}

/// Deterministic matching, ratcheting, condition-evaluation, partial-fill (`>= 500` units -> `30%` first slice), and OCA bracket engine for all 18 stock/ETF types, 10 option types, and `BAG` combinations (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`, `core.js`).
public enum SimulatedOrderMatcher: Sendable {
    private static let pennyOptionRoots: Set<String> = ["SPY", "QQQ", "IWM"]

    // MARK: - Price Increment & Initial Placement Pricing

    /// Returns IB's valid price increment for `contract` at `referencePrice` (`0.01` for stocks/ETFs and `SPY`/`QQQ`/`IWM` options; `0.01` below `$3.00` and `0.05` from `$3.00` for other US options).
    public static func priceIncrement(for contract: Contract, at referencePrice: Double) -> Double {
        if contract.kind == .option {
            if pennyOptionRoots.contains(contract.symbol) {
                return 0.01
            }
            return abs(referencePrice) >= 3.0 ? 0.05 : 0.01
        }
        let rawTick = contract.minTick
        return rawTick > 0 ? rawTick : 0.01
    }

    /// Snaps `rawPrice` onto `contract`'s valid price grid (handling option `$3.00` tier boundaries and exact tick decimals).
    public static func snapPrice(for contract: Contract, rawPrice: Double) -> Double {
        guard rawPrice.isFinite else { return 0.0 }
        return OrderPriceGrid.snap(rawPrice, contract: contract)
    }

    /// Computes initial snapped limit or initial trailing stop/trigger at the moment IB receives `request` (`SNAP MID`, `SNAP MKT`, `TRAIL`, `TRAIL LIMIT`, `TRAIL MIT`).
    public static func initialPlacementPrices(
        for request: BrokerOrderRequest,
        quote: Quote?,
        isActiveSession: Bool = true
    ) -> (limitPrice: Double?, trailStopPrice: Double?, initialStatus: IBOrderStatus, whyHeld: String?) {
        let type = request.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let buy = request.side == .buy

        var resolvedLimit = request.limitPrice
        var resolvedTrailStop = request.trailStopPrice

        if let quote {
            let bid = quote.bid ?? quote.last ?? 0.0
            let ask = quote.ask ?? quote.last ?? bid
            let last = quote.last ?? quote.midpoint ?? bid
            let mid = (bid + ask) / 2.0

            switch type {
            case "SNAP MID":
                let off = max(0.0, request.auxPrice ?? 0.0)
                let raw = buy ? (mid - off) : (mid + off)
                resolvedLimit = max(0.01, snapPrice(for: request.contract, rawPrice: raw))
            case "SNAP MKT":
                let off = max(0.0, request.auxPrice ?? 0.0)
                let near = buy ? ask : bid
                let raw = buy ? (near - off) : (near + off)
                resolvedLimit = max(0.01, snapPrice(for: request.contract, rawPrice: raw))
            case "TRAIL", "TRAIL LIMIT":
                if resolvedTrailStop == nil || (resolvedTrailStop ?? 0) <= 0 {
                    let amt = trailingDollarDistance(
                        auxPrice: request.auxPrice,
                        trailingPercent: request.trailingPercent,
                        lastPrice: last
                    )
                    if amt > 0 {
                        let raw = last + (buy ? amt : -amt)
                        resolvedTrailStop = max(0.01, snapPrice(for: request.contract, rawPrice: raw))
                    }
                }
            case "TRAIL MIT":
                if resolvedTrailStop == nil || (resolvedTrailStop ?? 0) <= 0 {
                    let amt = trailingDollarDistance(
                        auxPrice: request.auxPrice,
                        trailingPercent: request.trailingPercent,
                        lastPrice: last
                    )
                    if amt > 0 {
                        let raw = last + (buy ? -amt : amt)
                        resolvedTrailStop = max(0.01, snapPrice(for: request.contract, rawPrice: raw))
                    }
                }
            default:
                break
            }
        }

        let hasSendCondition = !request.conditions.isEmpty && !request.conditionsCancelOrder
        let hasGoodAfter = !(request.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isHeldType = isTriggerHeldOrderType(type)

        let initialStatus: IBOrderStatus
        let whyHeld: String?
        if hasSendCondition {
            initialStatus = .preSubmitted
            whyHeld = "condition"
        } else if hasGoodAfter {
            initialStatus = .preSubmitted
            whyHeld = "goodAfterTime"
        } else if isHeldType {
            initialStatus = .preSubmitted
            whyHeld = "trigger"
        } else if !isActiveSession {
            // Regular-hours or closed-session order placed outside its hours: IB returns `PreSubmitted` with no `whyHeld` (`GATEWAY-FACTS.md` §Real orders).
            initialStatus = .preSubmitted
            whyHeld = nil
        } else {
            initialStatus = .submitted
            whyHeld = nil
        }

        return (resolvedLimit, resolvedTrailStop, initialStatus, whyHeld)
    }

    public static func isTriggerHeldOrderType(_ rawType: String) -> Bool {
        switch rawType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STP", "STP LMT", "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "MIT", "LIT":
            return true
        default:
            return false
        }
    }

    public static func trailingDollarDistance(
        auxPrice: Double?,
        trailingPercent: Double?,
        lastPrice: Double
    ) -> Double {
        if let aux = auxPrice, aux > 0 {
            return aux
        }
        if let pct = trailingPercent, pct > 0, lastPrice > 0 {
            return lastPrice * (pct / 100.0)
        }
        return 0.0
    }

    // MARK: - Reference Price for What-If Preview & Margin Checks

    /// Resolves the per-share (or net combo per-share) preview reference price for `request` (`ORDER-WINDOW-TYPES.md` §2.2, `review.js` S3).
    public static func previewReferencePrice(
        for request: BrokerOrderRequest,
        contextQuote: @Sendable (Contract) -> Quote?
    ) -> Double {
        if !request.comboLegs.isEmpty {
            if let explicit = request.limitPrice, abs(explicit) > 0 {
                return abs(explicit)
            }
            let net = comboNetDebitMid(legs: request.comboLegs, quoteForContract: contextQuote) ?? 0.0
            return abs(net)
        }

        let quote = contextQuote(request.contract)
        let buy = request.side == .buy
        let bid = quote?.bid ?? quote?.last ?? 0.0
        let ask = quote?.ask ?? quote?.last ?? bid
        let last = quote?.last ?? quote?.midpoint ?? bid
        let mid = (bid + ask) / 2.0
        let near = buy ? ask : bid
        let type = request.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        func capped(_ raw: Double) -> Double {
            guard let cap = request.limitPrice, cap > 0 else { return raw }
            return buy ? min(raw, cap) : max(raw, cap)
        }

        switch type {
        case "LMT", "LOC":
            return request.limitPrice ?? near
        case "MKT", "MTL":
            return near
        case "MOC":
            return last
        case "MIDPRICE":
            return KDMath.rd(capped(mid), 3)
        case "STP":
            return request.auxPrice ?? request.limitPrice ?? last
        case "STP LMT", "LIT":
            return request.limitPrice ?? request.auxPrice ?? near
        case "MIT":
            return request.auxPrice ?? last
        case "TRAIL", "TRAIL LIMIT":
            if let start = request.trailStopPrice, start > 0 {
                return start
            }
            let amt = trailingDollarDistance(
                auxPrice: request.auxPrice,
                trailingPercent: request.trailingPercent,
                lastPrice: last
            )
            return max(0.01, snapPrice(for: request.contract, rawPrice: last + (buy ? amt : -amt)))
        case "TRAIL MIT":
            if let start = request.trailStopPrice, start > 0 {
                return start
            }
            let amt = trailingDollarDistance(
                auxPrice: request.auxPrice,
                trailingPercent: request.trailingPercent,
                lastPrice: last
            )
            return max(0.01, snapPrice(for: request.contract, rawPrice: last + (buy ? -amt : amt)))
        case "REL":
            let base = buy ? bid : ask
            let rawOff: Double
            if let pct = request.percentOffset, pct > 0 {
                rawOff = base * (pct / 100.0)
            } else {
                rawOff = max(0.0, request.auxPrice ?? 0.0)
            }
            let peg = snapPrice(for: request.contract, rawPrice: buy ? (base + rawOff) : (base - rawOff))
            return max(0.01, capped(peg))
        case "SNAP MID":
            let off = max(0.0, request.auxPrice ?? 0.0)
            return max(0.01, snapPrice(for: request.contract, rawPrice: buy ? (mid - off) : (mid + off)))
        case "SNAP MKT":
            let off = max(0.0, request.auxPrice ?? 0.0)
            return max(0.01, snapPrice(for: request.contract, rawPrice: buy ? (near - off) : (near + off)))
        default:
            return request.limitPrice ?? request.auxPrice ?? near
        }
    }

    /// Computes signed net debit midpoint per 100-share combo unit (`> 0` net debit when bought, `< 0` net credit).
    public static func comboNetDebitMid(
        legs: [ComboOrderLeg],
        quoteForContract: @Sendable (Contract) -> Quote?
    ) -> Double? {
        guard !legs.isEmpty else { return nil }
        var signedSum = 0.0
        for leg in legs {
            guard let legContract = leg.contract else { return nil }
            let legMid: Double
            if let perLeg = leg.perLegPrice, perLeg > 0 {
                legMid = perLeg
            } else if let q = quoteForContract(legContract) {
                legMid = q.midpoint ?? q.markPrice ?? q.last ?? 0.0
            } else {
                return nil
            }
            let sign: Double = (leg.side == .buy) ? 1.0 : -1.0
            let scale = Double(leg.ratio * legContract.multiplier) / 100.0
            signedSum += sign * legMid * scale
        }
        return KDMath.r2(signedSum)
    }

    // MARK: - Tick Matching Engine

    /// Evaluates one deterministic simulation tick across `entries`.
    public static func evaluateTick(
        entries initialEntries: [SimulatedWorkingOrderEntry],
        context: SimulatedMatchContext
    ) -> SimulatedTickMatchOutcome {
        var entries = initialEntries
        var updatedOrdersById: [String: Order] = [:]
        var updatedOrderSequence: [String] = []
        var fillSlices: [SimulatedFillSlice] = []
        var rejections: [(order: Order, code: Int, reason: String)] = []
        var cancellations: [(order: Order, reason: String)] = []

        func recordOrderUpdate(_ order: Order) {
            if updatedOrdersById[order.id] == nil {
                updatedOrderSequence.append(order.id)
            }
            updatedOrdersById[order.id] = order
        }

        func cancelEntry(at index: Int, reason: String) {
            let cancelled = copyOrder(
                entries[index].order,
                status: .cancelled,
                whyHeld: .some(nil)
            )
            entries[index].order = cancelled
            entries[index].cancelRequestedTick = nil
            entries[index].isHeldForParent = false
            recordOrderUpdate(cancelled)
            cancellations.append((cancelled, reason))
        }

        func ocaGroupHasFilledOrder(_ group: String, excluding orderId: String) -> Bool {
            entries.contains { candidate in
                candidate.order.ocaGroup == group
                    && candidate.order.id != orderId
                    && candidate.order.status == .filled
            }
        }

        func findParentIndex(for child: Order) -> Int? {
            if let parentOrderId = child.parentId, parentOrderId != 0,
               let idx = entries.firstIndex(where: {
                   $0.order.clientId == child.clientId && $0.order.orderId == parentOrderId
               }) {
                return idx
            }
            if let parentPerm = child.parentPermId, parentPerm != 0,
               let idx = entries.firstIndex(where: { $0.order.permId == parentPerm }) {
                return idx
            }
            return nil
        }

        for i in entries.indices {
            guard entries[i].order.status.isWorking else { continue }

            // 1. Held bracket child orders wait for their parent entry order (`core.js` line 330).
            if entries[i].isHeldForParent {
                if let parentIdx = findParentIndex(for: entries[i].order) {
                    let parentStatus = entries[parentIdx].order.status
                    if parentStatus == .filled {
                        let childIsTrigger = isTriggerHeldOrderType(entries[i].order.orderType)
                        let activatedStatus: IBOrderStatus = entries[i].order.status == .pendingCancel
                            ? .pendingCancel
                            : (childIsTrigger ? .preSubmitted : .submitted)
                        let activatedWhyHeld: String? = childIsTrigger ? "trigger" : nil
                        let activated = copyOrder(
                            entries[i].order,
                            status: activatedStatus,
                            whyHeld: .some(activatedWhyHeld)
                        )
                        entries[i].order = activated
                        entries[i].isHeldForParent = false
                        entries[i].placedTick = context.tick
                        recordOrderUpdate(activated)
                    } else if !parentStatus.isWorking {
                        cancelEntry(at: i, reason: "Cancelled with its entry order")
                    }
                } else {
                    cancelEntry(at: i, reason: "Cancelled with its entry order")
                }
                continue
            }

            // 2. OCA sibling check (`core.js` line 331).
            if let ocaGroup = entries[i].order.ocaGroup,
               ocaGroupHasFilledOrder(ocaGroup, excluding: entries[i].order.id) {
                cancelEntry(at: i, reason: "Cancelled by IBKR: the other side of the bracket filled")
                continue
            }

            // 3. Deferred margin rejection 1 tick after `PreSubmitted` (`PLAN.md` T14, `core.js` lines 332–335).
            if let rejectReason = entries[i].pendingMarginRejectReason {
                guard context.tick > entries[i].placedTick else { continue }
                let rejected = copyOrder(
                    entries[i].order,
                    status: .inactive,
                    whyHeld: .some(nil),
                    rejectReason: .some(rejectReason)
                )
                entries[i].order = rejected
                entries[i].pendingMarginRejectReason = nil
                entries[i].cancelRequestedTick = nil
                recordOrderUpdate(rejected)
                rejections.append((rejected, 201, rejectReason))
                continue
            }

            // 4. PendingCancel: 1 tick after cancel request, marketable orders fill first, otherwise confirm cancel (`core.js` lines 339–344).
            if let cancelTick = entries[i].cancelRequestedTick {
                guard context.tick > cancelTick else { continue }
                if context.tick > entries[i].placedTick {
                    _ = attemptMatchAndFill(
                        index: i,
                        entries: &entries,
                        context: context,
                        fillSlices: &fillSlices,
                        recordOrderUpdate: recordOrderUpdate
                    )
                }
                if entries[i].order.status != .filled {
                    cancelEntry(at: i, reason: "Cancelled by Trader")
                }
                continue
            }

            // Newly placed or modified orders wait 1 tick before matching (`core.js` line 333).
            guard context.tick > entries[i].placedTick else { continue }

            // 5. Activate session-waiting non-trigger `PreSubmitted` orders once their session opens, and run stop adjustment / trailing ratchets.
            if isSessionEligible(order: entries[i].order, placedAt: entries[i].placedAt, context: context) {
                if entries[i].order.status == .preSubmitted,
                   entries[i].order.whyHeld == nil,
                   !isTriggerHeldOrderType(entries[i].order.orderType) {
                    let opened = copyOrder(entries[i].order, status: .submitted)
                    entries[i].order = opened
                    recordOrderUpdate(opened)
                }
                if let quote = context.quoteForContract(entries[i].order.contract),
                   let last = quote.last ?? quote.markPrice ?? quote.midpoint {
                    applyOneTimeStopAdjustmentIfReached(
                        index: i,
                        lastPrice: last,
                        entries: &entries,
                        recordOrderUpdate: recordOrderUpdate
                    )
                    applyTrailingRatchetIfNeeded(
                        index: i,
                        lastPrice: last,
                        entries: &entries,
                        recordOrderUpdate: recordOrderUpdate
                    )
                }
            }

            // 6. Good-after-time & server-side order conditions (`ORDER-TYPES.md` §5.3).
            if let goodAfter = entries[i].order.goodAfterTime,
               !goodAfter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !isGoodAfterReached(goodAfter, placedAt: entries[i].placedAt, context: context) {
                    continue
                }
                if entries[i].order.whyHeld == "goodAfterTime" {
                    let hasPendingSendCondition = !entries[i].order.conditions.isEmpty && !entries[i].order.conditionsCancelOrder
                    let isTriggerHeld = isTriggerHeldOrderType(entries[i].order.orderType)
                    let releasedStatus: IBOrderStatus = (hasPendingSendCondition || isTriggerHeld)
                        ? .preSubmitted
                        : .submitted
                    let nextWhyHeld: String? = hasPendingSendCondition
                        ? "condition"
                        : (isTriggerHeld ? "trigger" : nil)
                    let released = copyOrder(
                        entries[i].order,
                        status: releasedStatus,
                        whyHeld: .some(nextWhyHeld)
                    )
                    entries[i].order = released
                    recordOrderUpdate(released)
                }
            }

            if !entries[i].order.conditions.isEmpty {
                let conditionsMet = evaluateConditions(
                    entries[i].order.conditions,
                    ignoreRth: entries[i].order.conditionsIgnoreRth,
                    anchorDate: entries[i].placedAt,
                    context: context
                )
                if entries[i].order.conditionsCancelOrder {
                    if conditionsMet {
                        cancelEntry(at: i, reason: "Cancelled by IBKR: order condition met")
                        continue
                    }
                } else {
                    if !conditionsMet {
                        continue
                    }
                    if entries[i].order.whyHeld == "condition" {
                        let isTriggerHeld = isTriggerHeldOrderType(entries[i].order.orderType)
                        let releasedStatus: IBOrderStatus = isTriggerHeld
                            ? .preSubmitted
                            : .submitted
                        let released = copyOrder(
                            entries[i].order,
                            status: releasedStatus,
                            whyHeld: .some(isTriggerHeld ? "trigger" : nil)
                        )
                        entries[i].order = released
                        recordOrderUpdate(released)
                    }
                }
            }

            // 7. Match against live quote / auction / combo midpoint (at most one fill slice per tick).
            let gateTick = entries[i].lastFillTick ?? entries[i].placedTick
            guard context.tick > gateTick else { continue }

            let tif = entries[i].order.tif
            if tif == .fok {
                guard isSessionEligible(order: entries[i].order, placedAt: entries[i].placedAt, context: context) else {
                    if let expiryReason = expirationReasonIfEnded(
                        order: entries[i].order,
                        placedAt: entries[i].placedAt,
                        context: context
                    ) {
                        cancelEntry(at: i, reason: expiryReason)
                    }
                    continue
                }
                let canFillInFull = entries[i].order.totalQuantity < 500 || entries[i].order.isCombo
                let didFill = canFillInFull && attemptMatchAndFill(
                    index: i,
                    entries: &entries,
                    context: context,
                    fillSlices: &fillSlices,
                    recordOrderUpdate: recordOrderUpdate
                )
                if !didFill || entries[i].order.status != .filled {
                    cancelEntry(at: i, reason: "Cancelled by IBKR: Fill or Kill could not fill in full at once")
                }
                continue
            }

            let participatedInOpeningAuction = (tif == .opg)
                && isOpeningAuctionEligible(placedAt: entries[i].placedAt, context: context)
            let orderTypeUpper = entries[i].order.orderType.uppercased()
            let participatedInClosingAuction = (orderTypeUpper == "MOC" || orderTypeUpper == "LOC")
                && isClosingAuctionEligible(placedAt: entries[i].placedAt, context: context)

            let matched = attemptMatchAndFill(
                index: i,
                entries: &entries,
                context: context,
                fillSlices: &fillSlices,
                recordOrderUpdate: recordOrderUpdate
            )

            if tif == .ioc && isSessionEligible(order: entries[i].order, placedAt: entries[i].placedAt, context: context) {
                if !matched {
                    cancelEntry(at: i, reason: "Cancelled by IBKR: Immediate or Cancel could not fill at once")
                } else if entries[i].order.status != .filled {
                    cancelEntry(at: i, reason: "Cancelled by IBKR: Immediate or Cancel remainder")
                }
            } else if entries[i].order.status.isWorking {
                if participatedInOpeningAuction && !matched {
                    cancelEntry(at: i, reason: "Cancelled by IBKR: opening auction ended without a fill")
                } else if participatedInClosingAuction && !matched {
                    cancelEntry(at: i, reason: CompletedOrder.expiredWithItsDay)
                } else if let expiryReason = expirationReasonIfEnded(
                    order: entries[i].order,
                    placedAt: entries[i].placedAt,
                    context: context
                ) {
                    cancelEntry(at: i, reason: expiryReason)
                }
            }
        }

        // Post-pass sweep: activate or cancel held bracket children and cancel OCA siblings on the same tick their parent/sibling transitioned.
        for i in entries.indices where entries[i].order.status.isWorking {
            if entries[i].isHeldForParent {
                if let parentIdx = findParentIndex(for: entries[i].order) {
                    let parentStatus = entries[parentIdx].order.status
                    if parentStatus == .filled {
                        let childIsTrigger = isTriggerHeldOrderType(entries[i].order.orderType)
                        let activatedStatus: IBOrderStatus = entries[i].order.status == .pendingCancel
                            ? .pendingCancel
                            : (childIsTrigger ? .preSubmitted : .submitted)
                        let activatedWhyHeld: String? = childIsTrigger ? "trigger" : nil
                        let activated = copyOrder(
                            entries[i].order,
                            status: activatedStatus,
                            whyHeld: .some(activatedWhyHeld)
                        )
                        entries[i].order = activated
                        entries[i].isHeldForParent = false
                        entries[i].placedTick = context.tick
                        recordOrderUpdate(activated)
                    } else if !parentStatus.isWorking {
                        cancelEntry(at: i, reason: "Cancelled with its entry order")
                    }
                } else {
                    cancelEntry(at: i, reason: "Cancelled with its entry order")
                }
            } else if let ocaGroup = entries[i].order.ocaGroup,
                      ocaGroupHasFilledOrder(ocaGroup, excluding: entries[i].order.id) {
                cancelEntry(at: i, reason: "Cancelled by IBKR: the other side of the bracket filled")
            }
        }

        let orderedUpdates = updatedOrderSequence.compactMap { updatedOrdersById[$0] }
        return SimulatedTickMatchOutcome(
            entries: entries,
            updatedOrders: orderedUpdates,
            fillSlices: fillSlices,
            rejections: rejections,
            cancellations: cancellations
        )
    }

    // MARK: - Private Matching, Ratchet, Session, and Condition Helpers

    internal static func resolvedTradingHours(of order: Order) -> TradingHoursChoice {
        order.effectiveTradingHoursChoice
    }

    private static func isOpeningAuctionEligible(
        placedAt: Date?,
        context: SimulatedMatchContext
    ) -> Bool {
        guard context.isOpeningAuctionMoment else { return false }
        if let placedAt {
            let openEnd = BarGenerator.easternTimestamp(dayOffset: context.dayOffset, minuteET: 570, second: 59)
            if placedAt > openEnd {
                return false
            }
        }
        return true
    }

    private static func isClosingAuctionEligible(
        placedAt: Date?,
        context: SimulatedMatchContext
    ) -> Bool {
        guard context.isClosingAuctionMoment else { return false }
        if let placedAt {
            let closeEnd = BarGenerator.easternTimestamp(
                dayOffset: context.dayOffset,
                minuteET: context.regularCloseMinuteET,
                second: 59
            )
            if placedAt > closeEnd {
                return false
            }
        }
        return true
    }

    private static func isSessionEligible(
        order: Order,
        placedAt: Date? = nil,
        context: SimulatedMatchContext
    ) -> Bool {
        if order.isCombo {
            return context.session == .regular
        }
        let type = order.orderType.uppercased()
        let hours = resolvedTradingHours(of: order)

        if order.contract.kind == .option {
            let optSchedule = BarGenerator.sessionSchedule(for: order.contract)
            let optSession: SessionKind
            if let ts = context.timestamp {
                optSession = optSchedule.session(at: ts)
            } else {
                let wall = EasternWallTime(
                    calendarDate: TradeDate(mockDayOffset: context.dayOffset),
                    minuteOfDay: context.minuteET
                )
                optSession = optSchedule.session(wallTime: wall)
            }
            guard optSession != .closed else { return false }
            switch type {
            case "MKT", "MTL", "MIT":
                return optSession == .regular
            default:
                break
            }
            switch hours {
            case .regular:
                return optSession == .regular
            case .extended:
                return optSchedule.hasExtendedSessions
                    && (optSession == .pre || optSession == .regular || optSession == .after)
            case .early, .earlyDay:
                return false
            }
        }

        if order.tif == .opg {
            return isOpeningAuctionEligible(placedAt: placedAt, context: context)
        }
        if type == "MOC" || type == "LOC" {
            return isClosingAuctionEligible(placedAt: placedAt, context: context)
        }
        guard context.session != .closed else { return false }
        switch type {
        case "MKT", "MTL", "MIDPRICE", "TRAIL MIT", "MIT", "SNAP MKT":
            return context.session == .regular
        default:
            break
        }
        switch hours {
        case .regular:
            return context.session == .regular
        case .extended:
            return context.session == .overnight
                || context.session == .pre
                || context.session == .regular
                || context.session == .after
        case .early:
            return context.session == .early
        case .earlyDay:
            return context.session != .closed
        }
    }

    private static func applyOneTimeStopAdjustmentIfReached(
        index i: Int,
        lastPrice: Double,
        entries: inout [SimulatedWorkingOrderEntry],
        recordOrderUpdate: (Order) -> Void
    ) {
        let order = entries[i].order
        guard !entries[i].isStopTriggered,
              let adjTrigger = order.adjustedTriggerPrice,
              adjTrigger > 0 else {
            return
        }
        // For a sell stop protecting a long, price rising to `adjTrigger` moves the stop up;
        // for a buy stop protecting a short, price falling to `adjTrigger` moves the stop down.
        let reached = (order.side == .sell) ? (lastPrice >= adjTrigger) : (lastPrice <= adjTrigger)
        guard reached else { return }

        let nextType = (order.adjustedOrderType?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()).flatMap {
            $0.isEmpty ? nil : $0
        } ?? order.orderType
        let nextAux: Double?
        let nextTrailPct: Double?
        let nextTrailStop: Double?
        let nextLimit: Double?

        if nextType.hasPrefix("TRAIL") {
            if order.adjustableTrailingUnit == 1, let pct = order.adjustedTrailingAmount, pct > 0 {
                nextAux = nil
                nextTrailPct = pct
                let dist = lastPrice * (pct / 100.0)
                nextTrailStop = order.adjustedStopPrice
                    ?? snapPrice(for: order.contract, rawPrice: lastPrice + (order.side == .buy ? dist : -dist))
            } else {
                let amt = order.adjustedTrailingAmount ?? order.auxPrice ?? 0.0
                nextAux = amt > 0 ? amt : order.auxPrice
                nextTrailPct = nil
                nextTrailStop = order.adjustedStopPrice
                    ?? (amt > 0 ? snapPrice(for: order.contract, rawPrice: lastPrice + (order.side == .buy ? amt : -amt)) : order.trailStopPrice)
            }
            nextLimit = order.adjustedStopLimitPrice ?? order.limitPrice
        } else {
            nextAux = order.adjustedStopPrice ?? order.auxPrice
            nextTrailPct = nil
            nextTrailStop = nil
            nextLimit = (nextType == "STP LMT") ? (order.adjustedStopLimitPrice ?? order.adjustedStopPrice ?? order.limitPrice) : nil
        }

        let adjusted = copyOrder(
            order,
            orderType: nextType,
            limitPrice: .some(nextLimit),
            auxPrice: .some(nextAux),
            trailingPercent: .some(nextTrailPct),
            trailStopPrice: .some(nextTrailStop),
            adjustedOrderType: .some(nil),
            adjustedTriggerPrice: .some(nil),
            adjustedStopPrice: .some(nil),
            adjustedStopLimitPrice: .some(nil),
            adjustedTrailingAmount: .some(nil),
            adjustableTrailingUnit: .some(nil)
        )
        entries[i].order = adjusted
        recordOrderUpdate(adjusted)
    }

    private static func applyTrailingRatchetIfNeeded(
        index i: Int,
        lastPrice: Double,
        entries: inout [SimulatedWorkingOrderEntry],
        recordOrderUpdate: (Order) -> Void
    ) {
        let order = entries[i].order
        let type = order.orderType.uppercased()
        guard !entries[i].isStopTriggered,
              type == "TRAIL" || type == "TRAIL LIMIT" || type == "TRAIL MIT" else {
            return
        }
        let dist = trailingDollarDistance(
            auxPrice: order.auxPrice,
            trailingPercent: order.trailingPercent,
            lastPrice: lastPrice
        )
        guard dist > 0 else { return }

        // `TRAIL` / `TRAIL LIMIT`: Buy stop (`last + dist`) ratchets down (`min`); Sell stop (`last - dist`) ratchets up (`max`).
        // `TRAIL MIT`: Buy trigger (`last - dist`) ratchets up (`max`); Sell trigger (`last + dist`) ratchets down (`min`).
        let sitsAboveMarket = (type == "TRAIL MIT") ? (order.side == .sell) : (order.side == .buy)
        let candidate = max(0.01, snapPrice(for: order.contract, rawPrice: lastPrice + (sitsAboveMarket ? dist : -dist)))

        let nextStop: Double
        if let current = order.trailStopPrice, current > 0 {
            nextStop = sitsAboveMarket ? min(current, candidate) : max(current, candidate)
        } else {
            nextStop = candidate
        }

        if order.trailStopPrice == nil || abs((order.trailStopPrice ?? 0) - nextStop) > 1e-9 {
            let ratcheted = copyOrder(order, trailStopPrice: .some(nextStop))
            entries[i].order = ratcheted
            recordOrderUpdate(ratcheted)
        }
    }

    private static func attemptMatchAndFill(
        index i: Int,
        entries: inout [SimulatedWorkingOrderEntry],
        context: SimulatedMatchContext,
        fillSlices: inout [SimulatedFillSlice],
        recordOrderUpdate: (Order) -> Void
    ) -> Bool {
        let order = entries[i].order
        guard isSessionEligible(order: order, placedAt: entries[i].placedAt, context: context) else { return false }

        // Multi-leg `BAG` combination matching (`LMT` and `MKT`).
        if order.isCombo {
            return attemptComboMatchAndFill(
                index: i,
                entries: &entries,
                context: context,
                fillSlices: &fillSlices,
                recordOrderUpdate: recordOrderUpdate
            )
        }

        guard let quote = context.quoteForContract(order.contract),
              let last = quote.last ?? quote.markPrice ?? quote.midpoint else {
            return false
        }
        let bid = quote.bid ?? last
        let ask = quote.ask ?? last
        let mid = (bid + ask) / 2.0
        let buy = order.side == .buy
        let marketFillPx = buy ? ask : bid
        let isOption = order.contract.kind == .option

        // Option stops and touched types trigger on IB's double bid/ask default (`ORDER-WINDOW-TYPES.md` §1.4); stocks trigger on `last`.
        let stopTriggerProbe = isOption ? (buy ? ask : bid) : last
        let touchedTriggerProbe = isOption ? (buy ? bid : ask) : last

        let type = order.orderType.uppercased()
        var fillPrice: Double?

        if order.tif == .opg {
            let openPx = quote.open ?? marketFillPx
            if type == "MKT" {
                fillPrice = openPx
            } else if type == "LMT", let lim = order.limitPrice {
                if buy ? (lim >= openPx) : (lim <= openPx) {
                    fillPrice = openPx
                }
            }
        } else {
            switch type {
            case "MKT", "MTL":
                fillPrice = marketFillPx

            case "LMT", "SNAP MID", "SNAP MKT":
                if let lim = order.limitPrice,
                   buy ? (lim >= ask) : (lim <= bid) {
                    fillPrice = marketFillPx
                }

            case "MIDPRICE":
                let snappedMid = KDMath.rd(mid, 3)
                if let cap = order.limitPrice ?? order.marketCapPrice, cap > 0 {
                    if buy ? (snappedMid <= cap) : (snappedMid >= cap) {
                        fillPrice = snappedMid
                    }
                } else {
                    fillPrice = snappedMid
                }

            case "REL":
                let base = buy ? bid : ask
                let rawOff: Double
                if let pct = order.percentOffset, pct > 0 {
                    rawOff = base * (pct / 100.0)
                } else {
                    rawOff = max(0.0, order.auxPrice ?? 0.0)
                }
                let peg = snapPrice(for: order.contract, rawPrice: buy ? (base + rawOff) : (base - rawOff))
                let effectiveLimit: Double
                if let cap = order.limitPrice ?? order.marketCapPrice, cap > 0 {
                    effectiveLimit = buy ? min(peg, cap) : max(peg, cap)
                } else {
                    effectiveLimit = peg
                }
                if buy ? (effectiveLimit >= ask) : (effectiveLimit <= bid) {
                    fillPrice = marketFillPx
                }

            case "STP":
                if let stop = order.auxPrice ?? order.limitPrice,
                   buy ? (stopTriggerProbe >= stop) : (stopTriggerProbe <= stop) {
                    fillPrice = marketFillPx
                }

            case "STP LMT":
                if !entries[i].isStopTriggered,
                   let stop = order.auxPrice,
                   buy ? (stopTriggerProbe >= stop) : (stopTriggerProbe <= stop) {
                    entries[i].isStopTriggered = true
                    if entries[i].order.status == .preSubmitted {
                        let activated = copyOrder(entries[i].order, status: .submitted)
                        entries[i].order = activated
                        recordOrderUpdate(activated)
                    }
                }
                if entries[i].isStopTriggered,
                   let lim = entries[i].order.limitPrice,
                   buy ? (lim >= ask) : (lim <= bid) {
                    fillPrice = marketFillPx
                }

            case "TRAIL":
                if let stop = entries[i].order.trailStopPrice,
                   buy ? (stopTriggerProbe >= stop) : (stopTriggerProbe <= stop) {
                    fillPrice = marketFillPx
                }

            case "TRAIL LIMIT":
                if !entries[i].isStopTriggered,
                   let stop = entries[i].order.trailStopPrice,
                   buy ? (stopTriggerProbe >= stop) : (stopTriggerProbe <= stop) {
                    let offset = abs(entries[i].order.limitPriceOffset ?? 0.0)
                    let lockedLimit = max(
                        0.01,
                        snapPrice(for: order.contract, rawPrice: stop + (buy ? offset : -offset))
                    )
                    entries[i].isStopTriggered = true
                    let activated = copyOrder(
                        entries[i].order,
                        limitPrice: .some(lockedLimit),
                        status: .submitted
                    )
                    entries[i].order = activated
                    recordOrderUpdate(activated)
                }
                if entries[i].isStopTriggered,
                   let lim = entries[i].order.limitPrice,
                   buy ? (lim >= ask) : (lim <= bid) {
                    fillPrice = marketFillPx
                }

            case "TRAIL MIT":
                if let trigger = entries[i].order.trailStopPrice,
                   buy ? (touchedTriggerProbe <= trigger) : (touchedTriggerProbe >= trigger) {
                    fillPrice = marketFillPx
                }

            case "MIT":
                if let trigger = order.auxPrice,
                   buy ? (touchedTriggerProbe <= trigger) : (touchedTriggerProbe >= trigger) {
                    fillPrice = marketFillPx
                }

            case "LIT":
                if !entries[i].isStopTriggered,
                   let trigger = order.auxPrice,
                   buy ? (touchedTriggerProbe <= trigger) : (touchedTriggerProbe >= trigger) {
                    entries[i].isStopTriggered = true
                    if entries[i].order.status == .preSubmitted {
                        let activated = copyOrder(entries[i].order, status: .submitted)
                        entries[i].order = activated
                        recordOrderUpdate(activated)
                    }
                }
                if entries[i].isStopTriggered,
                   let lim = entries[i].order.limitPrice,
                   buy ? (lim >= ask) : (lim <= bid) {
                    fillPrice = marketFillPx
                }

            case "MOC":
                fillPrice = last

            case "LOC":
                if let lim = order.limitPrice,
                   buy ? (lim >= last) : (lim <= last) {
                    fillPrice = last
                }

            default:
                break
            }
        }

        guard let resolvedFillPrice = fillPrice, resolvedFillPrice > 0 else {
            return false
        }

        let currentOrder = entries[i].order
        let remaining = currentOrder.remainingQuantity.wholeShares
        guard remaining > 0 else { return false }

        // `>= 500`-unit partial fill rule for continuous-session orders (`core.js` line 292: `o.qty >= 500 && !o.filled ? floor(o.qty * 0.3) : rest`);
        // opening/closing auction orders (`OPG`, `MOC`, `LOC`) cross in a single print at the auction price.
        let isAuctionOrder = (currentOrder.tif == .opg || type == "MOC" || type == "LOC")
        let sliceQuantity: Int
        if !isAuctionOrder && currentOrder.totalQuantity >= 500 && currentOrder.filledQuantity == 0 {
            sliceQuantity = max(1, min(remaining, Int(floor(Double(currentOrder.totalQuantity) * 0.3))))
        } else {
            sliceQuantity = remaining
        }

        let newFilled = currentOrder.filledQuantity + Decimal(sliceQuantity)
        let isDone = newFilled >= currentOrder.totalQuantity
        let prevAvg = currentOrder.averageFillPrice ?? resolvedFillPrice
        let nextAvg = KDMath.rd(
            (prevAvg * Double(currentOrder.filledQuantity) + resolvedFillPrice * Double(sliceQuantity)) / Double(newFilled),
            4
        )

        // `MTL` converts its unfilled remainder into a working `LMT` at the first fill price (`ORDER-WINDOW-TYPES.md` §1.3).
        let isPartialMTL = (!isDone && type == "MTL")
        let nextOrderType = isPartialMTL ? "LMT" : currentOrder.orderType
        let nextLimitPrice: Double? = isPartialMTL ? resolvedFillPrice : currentOrder.limitPrice
        let nextStatus: IBOrderStatus = isDone
            ? .filled
            : (currentOrder.status == .pendingCancel ? .pendingCancel : .submitted)

        let venue: String
        if isOption {
            venue = "CBOE"
        } else if currentOrder.contract.exchange == "EARLY" || context.session == .early {
            venue = "IBEOS"
        } else {
            venue = currentOrder.contract.primaryExchange ?? "SMART"
        }

        let auctionSession: SessionKind? = isAuctionOrder ? .regular : nil
        let auctionTimestamp: Date? = isAuctionOrder
            ? BarGenerator.easternTimestamp(
                dayOffset: context.dayOffset,
                minuteET: currentOrder.tif == .opg ? 570 : context.regularCloseMinuteET,
                second: 0
            )
            : nil

        fillSlices.append(
            SimulatedFillSlice(
                orderId: currentOrder.id,
                ibOrderId: currentOrder.orderId,
                clientId: currentOrder.clientId,
                contract: currentOrder.contract,
                side: currentOrder.side,
                quantity: sliceQuantity,
                price: resolvedFillPrice,
                venue: venue,
                isComboLeg: false,
                auctionSession: auctionSession,
                auctionTimestamp: auctionTimestamp
            )
        )

        let updated = copyOrder(
            currentOrder,
            orderType: nextOrderType,
            filledQuantity: newFilled,
            limitPrice: .some(nextLimitPrice),
            averageFillPrice: .some(nextAvg),
            status: nextStatus,
            whyHeld: .some(nil)
        )
        entries[i].order = updated
        entries[i].lastFillTick = context.tick
        if isDone {
            entries[i].cancelRequestedTick = nil
        }
        recordOrderUpdate(updated)
        return true
    }

    private static func attemptComboMatchAndFill(
        index i: Int,
        entries: inout [SimulatedWorkingOrderEntry],
        context: SimulatedMatchContext,
        fillSlices: inout [SimulatedFillSlice],
        recordOrderUpdate: (Order) -> Void
    ) -> Bool {
        let order = entries[i].order
        let remaining = order.remainingQuantity.wholeShares
        guard remaining > 0,
              let rawDebitMid = comboNetDebitMid(legs: order.comboLegs, quoteForContract: context.quoteForContract) else {
            return false
        }

        let type = order.orderType.uppercased()
        let isMarketable: Bool
        if type == "MKT" {
            isMarketable = true
        } else if type == "LMT", let lim = order.limitPrice {
            if order.side == .buy {
                // `lim` may be positive (net debit limit) or negative/zero (IB signed net-credit limit).
                isMarketable = lim >= rawDebitMid
            } else {
                // `core.js` line 419 represents a net-credit spread with `side == .sell` and positive `lim` (demanded credit).
                // The market's net credit is `-rawDebitMid` (negative when the spread actually costs a net debit).
                let marketCreditMid = -rawDebitMid
                isMarketable = lim <= marketCreditMid
            }
        } else {
            isMarketable = false
        }
        guard isMarketable else { return false }

        var legSlices: [SimulatedFillSlice] = []
        for leg in order.comboLegs {
            guard let legContract = leg.contract else { return false }
            let legPx: Double
            if let perLeg = leg.perLegPrice, perLeg > 0 {
                legPx = perLeg
            } else if let q = context.quoteForContract(legContract) {
                legPx = KDMath.r2(q.midpoint ?? q.markPrice ?? q.last ?? 0.01)
            } else {
                return false
            }
            let venue = legContract.kind == .option
                ? "CBOE"
                : (legContract.primaryExchange ?? "SMART")
            legSlices.append(
                SimulatedFillSlice(
                    orderId: order.id,
                    ibOrderId: order.orderId,
                    clientId: order.clientId,
                    contract: legContract,
                    side: leg.side,
                    quantity: leg.ratio * remaining,
                    price: max(0.01, legPx),
                    venue: venue,
                    isComboLeg: true
                )
            )
        }

        fillSlices.append(contentsOf: legSlices)
        let netFillPrice = abs(rawDebitMid)
        let updated = copyOrder(
            order,
            filledQuantity: order.totalQuantity,
            averageFillPrice: .some(netFillPrice),
            status: .filled,
            whyHeld: .some(nil)
        )
        entries[i].order = updated
        entries[i].lastFillTick = context.tick
        entries[i].cancelRequestedTick = nil
        recordOrderUpdate(updated)
        return true
    }

    private static func evaluateConditions(
        _ conditions: [OrderConditionSpec],
        ignoreRth: Bool,
        anchorDate: Date? = nil,
        context: SimulatedMatchContext
    ) -> Bool {
        if !ignoreRth && context.session != .regular {
            return false
        }
        var accumulator: Bool?
        var pendingAnd = true

        for cond in conditions {
            let single = evaluateSingleCondition(cond, anchorDate: anchorDate, context: context)
            if let current = accumulator {
                accumulator = pendingAnd ? (current && single) : (current || single)
            } else {
                accumulator = single
            }
            pendingAnd = cond.conjunctionIsAnd
        }
        return accumulator ?? true
    }

    private static func evaluateSingleCondition(
        _ cond: OrderConditionSpec,
        anchorDate: Date?,
        context: SimulatedMatchContext
    ) -> Bool {
        let compareAbove = cond.operator == .above
        switch cond.kind {
        case .price:
            guard let sym = cond.symbol,
                  let c = CanonicalMarket.contract(for: sym),
                  let q = context.quoteForContract(c),
                  let px = q.last ?? q.midpoint,
                  let threshold = cond.threshold else {
                return false
            }
            return compareAbove ? (px >= threshold) : (px <= threshold)

        case .percent:
            guard let sym = cond.symbol,
                  let c = CanonicalMarket.contract(for: sym),
                  let q = context.quoteForContract(c),
                  let pct = q.changePercent,
                  let threshold = cond.threshold else {
                return false
            }
            return compareAbove ? (pct >= threshold) : (pct <= threshold)

        case .volume:
            guard let sym = cond.symbol,
                  let c = CanonicalMarket.contract(for: sym),
                  let q = context.quoteForContract(c),
                  let vol = q.volume,
                  let threshold = cond.threshold else {
                return false
            }
            return compareAbove ? (Double(vol) >= threshold) : (Double(vol) <= threshold)

        case .margin:
            guard let threshold = cond.threshold else { return false }
            let cushionPct = context.accountCushion <= 1.0 ? (context.accountCushion * 100.0) : context.accountCushion
            let targetPct = threshold <= 1.0 ? (threshold * 100.0) : threshold
            return compareAbove ? (cushionPct >= targetPct) : (cushionPct <= targetPct)

        case .time:
            guard let timeText = cond.timeString else {
                return false
            }
            let nowTs = context.timestamp
                ?? BarGenerator.easternTimestamp(dayOffset: context.dayOffset, minuteET: context.minuteET)
            guard let targetTs = resolveEasternTimeSpecification(
                timeText,
                anchorDate: anchorDate ?? nowTs
            ) else {
                return false
            }
            return compareAbove ? (nowTs >= targetTs) : (nowTs <= targetTs)
        }
    }

    private static func isGoodAfterReached(
        _ raw: String,
        placedAt: Date?,
        context: SimulatedMatchContext
    ) -> Bool {
        let nowTs = context.timestamp
            ?? BarGenerator.easternTimestamp(dayOffset: context.dayOffset, minuteET: context.minuteET)
        guard let targetTs = resolveEasternTimeSpecification(raw, anchorDate: placedAt ?? nowTs) else {
            return false
        }
        return nowTs >= targetTs
    }

    /// Parses either a full IB Eastern date-time (`"20261207 10:00:00 US/Eastern"`, `"20261207-10:00:00"`, `"2026-12-07 10:00"`)
    /// or an Eastern time-of-day (`"9:35 AM"`, `"14:30"`) anchored to `anchorDate`'s active `HOURS-SPEC` trade date (`8:00 PM` ET roll).
    internal static func resolveEasternTimeSpecification(
        _ raw: String,
        anchorDate: Date
    ) -> Date? {
        guard let parsed = parseEasternDateAndClock(raw) else { return nil }
        if let explicitDate = parsed.calendarDate {
            return explicitDate.easternDate(minuteOfDay: parsed.minuteET, second: parsed.second)
        }
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: anchorDate)
        let isPriorEveningSession = parsed.minuteET >= 1_200
            || (tradeDate.weekday == .monday && parsed.minuteET >= 1_080)
        let targetCalendarDate = isPriorEveningSession
            ? tradeDate.addingCalendarDays(-1)
            : tradeDate
        return targetCalendarDate.easternDate(minuteOfDay: parsed.minuteET, second: parsed.second)
    }

    internal static func parseEasternDateAndClock(
        _ raw: String
    ) -> (calendarDate: TradeDate?, minuteET: Int, second: Int)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Normalize IB hyphenated `"YYYYMMDD-HH:MM:SS"` while keeping ISO `"YYYY-MM-DD HH:MM:SS"` intact.
        var normalized = trimmed
        if normalized.count >= 14,
           let dashIdx = normalized.firstIndex(of: "-"),
           normalized.distance(from: normalized.startIndex, to: dashIdx) == 8,
           normalized.prefix(8).allSatisfy(\.isNumber) {
            normalized.replaceSubrange(dashIdx...dashIdx, with: " ")
        }

        let rawTokens = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !rawTokens.isEmpty else { return nil }

        var explicitDate: TradeDate?
        let first = rawTokens[0]
        if first.count == 8, first.allSatisfy(\.isNumber) {
            guard let td = TradeDate(yyyymmdd: first) else { return nil }
            explicitDate = td
        } else if first.contains("-") {
            let dp = first.split(separator: "-")
            if dp.count == 3,
               let y = Int(dp[0]),
               let m = Int(dp[1]),
               let d = Int(dp[2]),
               (1990...2100).contains(y),
               (1...12).contains(m),
               (1...31).contains(d) {
                let td = TradeDate(year: y, month: m, day: d)
                guard td.year == y && td.month == m && td.day == d else { return nil }
                explicitDate = td
            } else {
                return nil
            }
        }

        var clockIndex: Int?
        for (idx, tok) in rawTokens.enumerated() {
            if idx == 0 && explicitDate != nil { continue }
            let upper = tok.uppercased()
            if tok.contains(":") || upper.hasSuffix("AM") || upper.hasSuffix("PM") || (rawTokens.count == 1 && explicitDate == nil) {
                clockIndex = idx
                break
            }
        }
        guard let cIdx = clockIndex else { return nil }

        var clockPart = rawTokens[cIdx].uppercased()
        var isAM = false
        var isPM = false
        if clockPart.hasSuffix("AM") {
            isAM = true
            clockPart = String(clockPart.dropLast(2))
        } else if clockPart.hasSuffix("PM") {
            isPM = true
            clockPart = String(clockPart.dropLast(2))
        } else if cIdx + 1 < rawTokens.count {
            let nextUpper = rawTokens[cIdx + 1].trimmingCharacters(in: .punctuationCharacters).uppercased()
            if nextUpper == "AM" {
                isAM = true
            } else if nextUpper == "PM" {
                isPM = true
            }
        }

        let parts = clockPart.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              let rawHour = Int(parts[0]) else {
            return nil
        }
        let minute: Int
        if parts.count >= 2 {
            guard let m = Int(parts[1]), (0...59).contains(m) else { return nil }
            minute = m
        } else {
            minute = 0
        }
        let second: Int
        if parts.count == 3 {
            guard let s = Int(parts[2]), (0...59).contains(s) else { return nil }
            second = s
        } else {
            second = 0
        }

        let hour24: Int
        if isAM || isPM {
            guard (1...12).contains(rawHour) else { return nil }
            if isAM {
                hour24 = (rawHour == 12) ? 0 : rawHour
            } else {
                hour24 = (rawHour == 12) ? 12 : (rawHour + 12)
            }
        } else {
            guard (0...23).contains(rawHour) else { return nil }
            hour24 = rawHour
        }

        return (explicitDate, hour24 * 60 + minute, second)
    }

    internal static func parseEasternTimeMinute(_ raw: String) -> Int? {
        parseEasternDateAndClock(raw)?.minuteET
    }

    // MARK: - Session-End `Early`, `DAY`, and `GTD` Order Expiration (`HOURS-SPEC.md` §2, `ORDER-TYPES.md` §5.3)

    private static func expirationReasonIfEnded(
        order: Order,
        placedAt: Date?,
        context: SimulatedMatchContext
    ) -> String? {
        guard let nowTs = context.timestamp else { return nil }
        let anchorPlacedAt = placedAt ?? nowTs
        let hours = resolvedTradingHours(of: order)

        if hours == .early {
            if let earlyEnd = nextEarlySessionEnd(after: anchorPlacedAt), nowTs >= earlyEnd {
                return "Cancelled by IBKR: Early session ended at 9:00 PM ET"
            }
            return nil
        }

        if order.tif == .day {
            if let dayEnd = nextDaySessionClose(for: order, hours: hours, after: anchorPlacedAt), nowTs >= dayEnd {
                return CompletedOrder.expiredWithItsDay
            }
            return nil
        }

        if order.tif == .gtd,
           let gtdRaw = order.goodTillDate?.trimmingCharacters(in: .whitespacesAndNewlines),
           !gtdRaw.isEmpty,
           let gtdEnd = resolveGoodTillDateDeadline(gtdRaw, for: order, hours: hours, referenceDate: anchorPlacedAt),
           nowTs >= gtdEnd {
            return CompletedOrder.expiredOnItsDate
        }

        return nil
    }

    private static func nextEarlySessionEnd(after placedAt: Date) -> Date? {
        let startOffset = EasternWallTime(date: placedAt).calendarDate.mockDayOffset
        for d in startOffset...(startOffset + 14) {
            guard BarGenerator.isTradingDay(dayOffset: d + 1) else { continue }
            let endTs = BarGenerator.easternTimestamp(dayOffset: d, minuteET: 1_260)
            if endTs > placedAt {
                return endTs
            }
        }
        return nil
    }

    private static func nextDaySessionClose(
        for order: Order,
        hours: TradingHoursChoice,
        after placedAt: Date
    ) -> Date? {
        let startOffset = EasternWallTime(date: placedAt).calendarDate.mockDayOffset
        if order.contract.kind == .option {
            let optSchedule = BarGenerator.sessionSchedule(for: order.contract)
            for d in startOffset...(startOffset + 14) {
                let td = TradeDate(mockDayOffset: d)
                guard optSchedule.isTradingDay(td) else { continue }
                let closeMin: Int
                if hours == .extended && optSchedule.hasExtendedSessions {
                    closeMin = optSchedule.afterHoursCloseMinute(on: td) ?? optSchedule.defaultExtendedCloseMinute
                } else {
                    closeMin = optSchedule.regularCloseMinute(on: td) ?? 960
                }
                let closeTs = td.easternDate(minuteOfDay: closeMin, second: 0)
                if closeTs > placedAt {
                    return closeTs
                }
            }
            return nil
        }

        for d in startOffset...(startOffset + 14) {
            guard BarGenerator.isTradingDay(dayOffset: d) else { continue }
            let regClose = BarGenerator.closeMinuteET(dayOffset: d)
            let closeMin = (hours == .regular) ? regClose : (regClose + 240)
            let closeTs = BarGenerator.easternTimestamp(dayOffset: d, minuteET: closeMin)
            if closeTs > placedAt {
                return closeTs
            }
        }
        return nil
    }

    internal static func resolveGoodTillDateDeadline(
        _ raw: String,
        for order: Order,
        hours: TradingHoursChoice,
        referenceDate: Date
    ) -> Date? {
        if let full = parseEasternDateAndClock(raw), let explicitDate = full.calendarDate {
            return explicitDate.easternDate(minuteOfDay: full.minuteET, second: full.second)
        }
        let refTradeDate = EasternWallTime(date: referenceDate).calendarDate
        guard let targetDate = parseDateOnlyGoodTillDate(raw, referenceTradeDate: refTradeDate) else {
            return nil
        }
        let d = targetDate.mockDayOffset
        if order.contract.kind == .option {
            let optSchedule = BarGenerator.sessionSchedule(for: order.contract)
            let closeMin: Int
            if !optSchedule.isTradingDay(targetDate) {
                closeMin = 975
            } else if hours == .extended && optSchedule.hasExtendedSessions {
                closeMin = optSchedule.afterHoursCloseMinute(on: targetDate) ?? optSchedule.defaultExtendedCloseMinute
            } else {
                closeMin = optSchedule.regularCloseMinute(on: targetDate) ?? 960
            }
            return targetDate.easternDate(minuteOfDay: closeMin, second: 0)
        }
        let closeMin: Int
        if !BarGenerator.isTradingDay(dayOffset: d) {
            closeMin = (hours == .regular) ? 960 : 1_200
        } else {
            let regClose = BarGenerator.closeMinuteET(dayOffset: d)
            closeMin = (hours == .regular) ? regClose : (regClose + 240)
        }
        return targetDate.easternDate(minuteOfDay: closeMin, second: 0)
    }

    internal static func parseDateOnlyGoodTillDate(
        _ raw: String,
        referenceTradeDate: TradeDate
    ) -> TradeDate? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count == 8, trimmed.allSatisfy(\.isNumber) {
            return TradeDate(yyyymmdd: trimmed)
        }
        let dashParts = trimmed.split(separator: "-")
        if dashParts.count == 3,
           let y = Int(dashParts[0]),
           let m = Int(dashParts[1]),
           let d = Int(dashParts[2]),
           (1990...2100).contains(y),
           (1...12).contains(m),
           (1...31).contains(d) {
            let td = TradeDate(year: y, month: m, day: d)
            return (td.year == y && td.month == m && td.day == d) ? td : nil
        }
        let weekdayMap: [String: TradeDate.Weekday] = [
            "SUN": .sunday, "SUNDAY": .sunday,
            "MON": .monday, "MONDAY": .monday,
            "TUE": .tuesday, "TUES": .tuesday, "TUESDAY": .tuesday,
            "WED": .wednesday, "WEDNESDAY": .wednesday,
            "THU": .thursday, "THUR": .thursday, "THURS": .thursday, "THURSDAY": .thursday,
            "FRI": .friday, "FRIDAY": .friday,
            "SAT": .saturday, "SATURDAY": .saturday
        ]
        if let targetWeekday = weekdayMap[trimmed.uppercased()] {
            for offset in 0...7 {
                let candidate = referenceTradeDate.addingCalendarDays(offset)
                if candidate.weekday == targetWeekday {
                    return candidate
                }
            }
        }
        let monthMap: [String: Int] = [
            "JAN": 1, "JANUARY": 1, "FEB": 2, "FEBRUARY": 2, "MAR": 3, "MARCH": 3,
            "APR": 4, "APRIL": 4, "MAY": 5, "JUN": 6, "JUNE": 6,
            "JUL": 7, "JULY": 7, "AUG": 8, "AUGUST": 8, "SEP": 9, "SEPT": 9, "SEPTEMBER": 9,
            "OCT": 10, "OCTOBER": 10, "NOV": 11, "NOVEMBER": 11, "DEC": 12, "DECEMBER": 12
        ]
        let tokens = trimmed
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard (tokens.count == 2 || tokens.count == 3),
              let month = monthMap[tokens[0].uppercased()],
              let day = Int(tokens[1]),
              (1...31).contains(day) else {
            return nil
        }
        let year: Int
        if tokens.count == 3 {
            guard let explicitYear = Int(tokens[2]), (1990...2100).contains(explicitYear) else { return nil }
            year = explicitYear
        } else {
            let candidate = TradeDate(year: referenceTradeDate.year, month: month, day: day)
            year = (candidate < referenceTradeDate.addingCalendarDays(-30)) ? (referenceTradeDate.year + 1) : referenceTradeDate.year
        }
        let built = TradeDate(year: year, month: month, day: day)
        return (built.year == year && built.month == month && built.day == day) ? built : nil
    }

    // MARK: - Immutable `Order` Copy Helper

    public static func copyOrder(
        _ base: Order,
        orderType: String? = nil,
        totalQuantity: Decimal? = nil,
        filledQuantity: Decimal? = nil,
        limitPrice: Double?? = nil,
        auxPrice: Double?? = nil,
        trailingPercent: Double?? = nil,
        trailStopPrice: Double?? = nil,
        limitPriceOffset: Double?? = nil,
        percentOffset: Double?? = nil,
        averageFillPrice: Double?? = nil,
        marketCapPrice: Double?? = nil,
        tif: TimeInForce? = nil,
        goodTillDate: String?? = nil,
        goodAfterTime: String?? = nil,
        displaySize: Int?? = nil,
        adjustedOrderType: String?? = nil,
        adjustedTriggerPrice: Double?? = nil,
        adjustedStopPrice: Double?? = nil,
        adjustedStopLimitPrice: Double?? = nil,
        adjustedTrailingAmount: Double?? = nil,
        adjustableTrailingUnit: Int?? = nil,
        status: IBOrderStatus? = nil,
        whyHeld: String?? = nil,
        rejectReason: String?? = nil
    ) -> Order {
        let resolvedTotal = totalQuantity ?? base.totalQuantity
        let resolvedFilled = min(resolvedTotal, max(0, filledQuantity ?? base.filledQuantity))

        if let rebuilt = try? Order(
            id: base.id,
            orderId: base.orderId,
            permId: base.permId,
            clientId: base.clientId,
            parentId: base.parentId,
            parentPermId: base.parentPermId,
            accountId: base.accountId,
            contract: base.contract,
            comboLegs: base.comboLegs,
            side: base.side,
            orderType: orderType ?? base.orderType,
            totalQuantity: resolvedTotal,
            filledQuantity: resolvedFilled,
            limitPrice: limitPrice ?? base.limitPrice,
            auxPrice: auxPrice ?? base.auxPrice,
            trailingPercent: trailingPercent ?? base.trailingPercent,
            trailStopPrice: trailStopPrice ?? base.trailStopPrice,
            limitPriceOffset: limitPriceOffset ?? base.limitPriceOffset,
            percentOffset: percentOffset ?? base.percentOffset,
            averageFillPrice: averageFillPrice ?? base.averageFillPrice,
            marketCapPrice: marketCapPrice ?? base.marketCapPrice,
            tif: tif ?? base.tif,
            goodTillDate: goodTillDate ?? base.goodTillDate,
            goodAfterTime: goodAfterTime ?? base.goodAfterTime,
            tradingHours: base.tradingHours,
            outsideRth: base.outsideRth,
            includeEarly: base.includeEarly,
            displaySize: displaySize ?? base.displaySize,
            allOrNone: base.allOrNone,
            hidden: base.hidden,
            sweepToFill: base.sweepToFill,
            discretionaryAmount: base.discretionaryAmount,
            triggerMethod: base.triggerMethod,
            ocaGroup: base.ocaGroup,
            ocaType: base.ocaType,
            transmit: base.transmit,
            whatIf: base.whatIf,
            algoStrategy: base.algoStrategy,
            algoParams: base.algoParams,
            conditions: base.conditions,
            conditionsCancelOrder: base.conditionsCancelOrder,
            conditionsIgnoreRth: base.conditionsIgnoreRth,
            adjustedOrderType: adjustedOrderType ?? base.adjustedOrderType,
            adjustedTriggerPrice: adjustedTriggerPrice ?? base.adjustedTriggerPrice,
            adjustedStopPrice: adjustedStopPrice ?? base.adjustedStopPrice,
            adjustedStopLimitPrice: adjustedStopLimitPrice ?? base.adjustedStopLimitPrice,
            adjustedTrailingAmount: adjustedTrailingAmount ?? base.adjustedTrailingAmount,
            adjustableTrailingUnit: adjustableTrailingUnit ?? base.adjustableTrailingUnit,
            orderRef: base.orderRef,
            status: status ?? base.status,
            whyHeld: whyHeld ?? base.whyHeld,
            rejectReason: rejectReason ?? base.rejectReason
        ) {
            return rebuilt
        }
        return base
    }
}
