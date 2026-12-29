import Foundation
import KeelDomain
import KeelWire

/// Translates orders between Keel's domain and IB's wire form.
///
/// - A price field counts only when the type of the order uses it: IB fills in the others as well (`GATEWAY-FACTS.md`).
/// - The legs of a combination carry the sides that are really traded. IB turns the legs of a *sold* combination around, so they are
///   turned around on the way out and on the way in; a sold combination with a positive price is a net credit.
/// - An offset in percent is a fraction on the wire and percentage points in Keel; the limit offset of a trailing order has a sign on
///   the wire and none in Keel.
public enum IBOrderMapper {
    static let limitTypes: Set<String> = ["LMT", "LOC", "STP LMT", "LIT"]
    static let capTypes: Set<String> = ["MIDPRICE", "REL"]
    static let auxTypes: Set<String> = ["STP", "STP LMT", "MIT", "LIT", "REL", "SNAP MID", "SNAP MKT"]
    static let trailTypes: Set<String> = ["TRAIL", "TRAIL LIMIT", "TRAIL MIT"]
    static let marketPricedTypes: Set<String> = ["MKT", "MTL", "MOC", "SNAP MID", "SNAP MKT"]

    // MARK: - From Keel to the wire

    /// The contract an order goes out with: the exchange EARLY for an order of the Early hour and the weekend alone, a bag for a combination, SMART otherwise.
    public static func wireContract(for request: BrokerOrderRequest) throws -> IBWireContract {
        guard request.comboLegs.isEmpty else {
            if let leg = request.comboLegs.first(where: { $0.conId <= 0 }) {
                throw BrokerError.unknownSymbol(leg.contract?.displayLabel ?? request.contract.symbol)
            }
            let legs = try wireLegs(request.comboLegs, side: request.side)
            return IBContractMapper.wire(combination: legs, on: request.contract)
        }
        return IBContractMapper.wire(request.contract, exchange: request.tradingHours == .earlyVenueOnly ? "EARLY" : nil)
    }

    /// The legs as IB wants them for an order with this side, and the other way round: turning them twice changes nothing.
    public static func wireLegs(_ legs: [ComboOrderLeg], side: OrderSide) throws -> [ComboOrderLeg] {
        guard side == .sell else { return legs }
        return try legs.map {
            try ComboOrderLeg(
                conId: $0.conId, ratio: $0.ratio, side: $0.side.opposite, exchange: $0.exchange, contract: $0.contract,
                perLegPrice: $0.perLegPrice
            )
        }
    }

    /// The order itself. `now` fills in the date of a time of day.
    public static func wireOrder(for request: BrokerOrderRequest, account: AccountNumber, now: Date) throws -> IBWireOrder {
        let type = OrderMenuEntryId.canonicalAPIOrderType(request.orderType)
        var order = IBWireOrder(action: request.side.rawValue, totalQuantity: Decimal(request.quantity), orderType: type)
        order.account = account.text
        order.transmit = true
        order.orderRef = request.orderRef

        if limitTypes.contains(type) || capTypes.contains(type) { order.lmtPrice = request.limitPrice }
        if type == "STP" {
            order.auxPrice = request.auxPrice ?? request.limitPrice
        } else if type == "REL" {
            if let percent = request.percentOffset, percent > 0 {
                order.percentOffset = IBOrderOffsetConvention.wireRelativePercentOffset(fromUIPercentagePoints: percent)
            } else {
                order.auxPrice = request.auxPrice
            }
        } else if type.hasPrefix("SNAP") {
            order.auxPrice = request.auxPrice.map(IBOrderOffsetConvention.wireSnapOffset(fromUIOffset:))
        } else if trailTypes.contains(type) {
            if let percent = request.trailingPercent, percent > 0 {
                order.trailingPercent = percent
            } else {
                order.auxPrice = request.auxPrice
            }
            order.trailStopPrice = request.trailStopPrice
            if type == "TRAIL LIMIT" {
                order.lmtPriceOffset = request.limitPriceOffset.map {
                    IBOrderOffsetConvention.wireTrailLimitPriceOffset(fromUILimitOffset: $0, side: request.side)
                }
            }
        } else if auxTypes.contains(type) {
            order.auxPrice = request.auxPrice
        }

        order.tif = request.tif.rawValue
        if request.tif == .gtd {
            guard let raw = request.goodTillDate,
                  let stamp = goodTillStamp(raw, hours: request.tradingHours, contract: request.contract, now: now)
            else { throw BrokerError.invalidOrderRequest("GTD needs a date in the future.") }
            order.goodTillDate = stamp
        }
        if let raw = request.goodAfterTime, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let moment = IBTimeText.moment(typed: raw, now: now) else {
                throw BrokerError.invalidOrderRequest("Good after needs a time.")
            }
            order.goodAfterTime = IBTimeText.eastern(moment)
        }
        setHours(request.tradingHours, on: &order)
        order.displaySize = request.displaySize.map(Int32.init(clamping:))
        if request.allOrNone { order.allOrNone = true }
        // No trigger method: IBKR's own one is the last price for stocks and the double bid and ask for options, as the review says.
        if let group = request.ocaGroup, !group.isEmpty {
            order.ocaGroup = group
            order.ocaType = 1
        }
        if request.algoStrategy == "Adaptive" || request.adaptivePriority != nil {
            order.algoStrategy = "Adaptive"
            order.algoParams = ["adaptivePriority": (request.adaptivePriority ?? .normal).rawValue]
        } else if let strategy = request.algoStrategy, !strategy.isEmpty {
            order.algoStrategy = strategy
        }
        order.conditions = try request.conditions.map { try wireCondition($0, now: now) }
        if !order.conditions.isEmpty {
            order.conditionsCancelOrder = request.conditionsCancelOrder
            order.conditionsIgnoreRth = request.conditionsIgnoreRth
        }
        if let stop = request.adjustableStop, stop.isConfigured {
            order.adjustedOrderType = "STP"
            order.triggerPrice = stop.triggerPrice
            order.adjustedStopPrice = stop.adjustedStopPrice
        }
        if !request.comboLegs.isEmpty, request.nonGuaranteedCombo { order.smartComboRoutingParams = ["NonGuaranteed": "1"] }
        return order
    }

    /// The stop and the target that wait at IB until the entry fills, in this order. They keep the hours of the entry; when one
    /// fills in part, the other shrinks with it (OCA type 3).
    public static func wireChildren(of request: BrokerOrderRequest, account: AccountNumber, parentId: Int32) -> [IBWireOrder] {
        guard request.comboLegs.isEmpty, let bracket = request.bracket else { return [] }
        func child(_ type: String) -> IBWireOrder {
            var order = IBWireOrder(
                action: request.side.opposite.rawValue, totalQuantity: Decimal(request.quantity), orderType: type
            )
            order.account = account.text
            order.parentId = parentId
            order.tif = bracket.tif.rawValue
            order.ocaType = 3
            order.transmit = true
            setHours(request.tradingHours, on: &order)
            return order
        }
        var children: [IBWireOrder] = []
        if let stop = bracket.stopPrice, stop > 0 {
            var order = child(bracket.stopOrderType == "STP" ? "STP" : "STP LMT")
            order.auxPrice = stop
            if order.orderType == "STP LMT" { order.lmtPrice = bracket.stopLimitPrice ?? stop }
            children.append(order)
        }
        if let target = bracket.targetPrice, target > 0 {
            var order = child("LMT")
            order.lmtPrice = target
            children.append(order)
        }
        return children
    }

    static func setHours(_ hours: TradingHoursChoice, on order: inout IBWireOrder) {
        order.outsideRth = hours.outsideRth
        order.includeEarly = hours.includeEarly ? true : nil
    }

    /// The end of the last day of a GTD order: the close of the regular session, or 8:00 PM with extended hours. `nil` when the text
    /// is no date, or a date that is over.
    static func goodTillStamp(_ raw: String, hours: TradingHoursChoice, contract: Contract, now: Date) -> String? {
        let moment: Date
        if let full = IBTimeText.moment(raw) {
            moment = full
        } else {
            let today = SessionSchedule.usEquities.tradeDate(at: now)
            guard let day = IBTimeText.day(typed: raw, today: today) else { return nil }
            let schedule = contract.sessionSchedule()
            let close = hours.closingMinute(on: day, schedule: schedule)
            moment = day.easternDate(minuteOfDay: close)
        }
        return moment > now ? IBTimeText.eastern(moment) : nil
    }

    static func wireCondition(_ condition: OrderConditionSpec, now: Date) throws -> IBWireOrderCondition {
        var wire = IBWireOrderCondition(domainCondition: condition)
        switch condition.kind {
        case .time:
            guard let moment = condition.timeString.flatMap({ IBTimeText.moment(typed: $0, now: now) }) else {
                throw BrokerError.invalidOrderRequest("The condition needs a time.")
            }
            wire.time = IBTimeText.eastern(moment)
        case .price, .percent, .volume:
            guard condition.threshold != nil else { throw BrokerError.invalidOrderRequest("The condition needs a value.") }
            guard condition.conId.map({ $0 > 0 }) == true else {
                throw BrokerError.unknownSymbol(condition.symbol ?? "the condition's symbol")
            }
        case .margin:
            guard condition.threshold != nil else { throw BrokerError.invalidOrderRequest("The condition needs a value.") }
        }
        return wire
    }

    // MARK: - From the wire to Keel

    /// What is known about an order besides its own fields.
    struct Context {
        var id: String
        /// The account when the order does not name one.
        var accountId: AccountNumber
        var orderId: Int32?
        var clientId: Int32?
        var status: IBOrderStatus
        var filled: Decimal?
        var averageFillPrice: Double?
        var whyHeld: String?
        /// The size from before, for a finished order that comes without one.
        var knownTotal: Decimal?
        var rejectReason: String?
    }

    static func order(
        from wire: IBWireOrder, contract wireContract: IBWireContract, context: Context, book: IBContractBook
    ) throws -> Order {
        if let cashQty = wire.cashQty, cashQty > 0, (quantity(wire.totalQuantity) ?? 0) <= 0 {
            throw DomainScopeError.invalidQuantity("Cash-quantity orders are not supported.")
        }
        let contract = try book.resolve(wireContract)
        let type = OrderMenuEntryId.canonicalAPIOrderType(wire.orderType)
        let side: OrderSide = wire.action.uppercased().hasPrefix("B") ? .buy : .sell
        let filled = max(quantity(context.filled) ?? 0, quantity(wire.filledQuantity) ?? 0)
        let total = max(quantity(wire.totalQuantity) ?? 0, filled)
        let isPercentTrail = trailTypes.contains(type) && (wire.trailingPercent ?? 0) > 0
        let isPercentOffset = type == "REL" && (wire.percentOffset ?? 0) > 0
        let aux = (auxTypes.contains(type) && !isPercentOffset) || (trailTypes.contains(type) && !isPercentTrail) ? wire.auxPrice : nil
        let cap = capTypes.contains(type) ? wire.lmtPrice.flatMap { $0 > 0 ? $0 : nil } : nil
        let conditions = wire.conditions.map { condition($0, book: book) }
        let adjusted = wire.adjustedOrderType.flatMap { $0.isEmpty || $0.uppercased() == "NONE" ? nil : $0 }
        let hours: TradingHoursChoice = wire.includeEarly == true ? .always
            : wireContract.exchange.uppercased() == "EARLY" ? .earlyVenueOnly : wire.outsideRth == true ? .extended : .regular
        return try Order(
            id: context.id,
            orderId: Int(context.orderId ?? wire.orderId ?? 0),
            permId: wire.permId.map(Int.init),
            clientId: Int(context.clientId ?? wire.clientId ?? 0),
            parentId: wire.parentId.map(Int.init),
            parentPermId: wire.parentPermId.map(Int.init),
            accountId: try IBContractMapper.text(wire.account).map { try AccountNumber($0) } ?? context.accountId,
            contract: contract,
            comboLegs: legs(of: wireContract, side: side, book: book),
            side: side,
            orderType: type,
            totalQuantity: total > 0 ? total : context.knownTotal,
            filledQuantity: filled,
            limitPrice: limitTypes.contains(type) ? wire.lmtPrice : cap,
            auxPrice: aux,
            trailingPercent: isPercentTrail ? wire.trailingPercent : nil,
            trailStopPrice: trailTypes.contains(type) ? wire.trailStopPrice : nil,
            limitPriceOffset: type == "TRAIL LIMIT"
                ? wire.lmtPriceOffset.map(IBOrderOffsetConvention.uiTrailLimitPriceOffset(fromWireLimitOffset:)) : nil,
            percentOffset: isPercentOffset
                ? wire.percentOffset.map(IBOrderOffsetConvention.uiRelativePercentagePoints(fromWirePercentOffset:)) : nil,
            averageFillPrice: context.averageFillPrice.flatMap { $0 > 0 ? $0 : nil },
            marketCapPrice: cap,
            tif: wire.tif.flatMap { TimeInForce(rawValue: $0.uppercased()) } ?? .day,
            goodTillDate: IBContractMapper.text(wire.goodTillDate).map { String($0.prefix(8)) },
            goodAfterTime: IBContractMapper.text(wire.goodAfterTime).map(clockLabel),
            goodAfterMoment: IBContractMapper.text(wire.goodAfterTime).flatMap(IBTimeText.moment),
            tradingHours: hours.rawValue,
            outsideRth: wire.outsideRth ?? false,
            includeEarly: wire.includeEarly ?? false,
            displaySize: wire.displaySize.flatMap { $0 > 0 ? Int($0) : nil },
            allOrNone: wire.allOrNone ?? false,
            hidden: wire.hidden ?? false,
            sweepToFill: wire.sweepToFill ?? false,
            discretionaryAmount: wire.discretionaryAmt.flatMap { $0 > 0 ? $0 : nil },
            triggerMethod: Int(wire.triggerMethod ?? 0),
            ocaGroup: IBContractMapper.text(wire.ocaGroup),
            ocaType: wire.ocaType.flatMap { $0 > 0 ? Int($0) : nil },
            transmit: wire.transmit ?? true,
            whatIf: false,
            algoStrategy: IBContractMapper.text(wire.algoStrategy),
            algoParams: wire.algoParams,
            conditions: conditions.compactMap { $0 },
            hasUnshownCondition: conditions.contains { $0 == nil },
            conditionsCancelOrder: wire.conditionsCancelOrder ?? false,
            conditionsIgnoreRth: wire.conditionsIgnoreRth ?? false,
            adjustedOrderType: adjusted,
            adjustedTriggerPrice: adjusted == nil ? nil : wire.triggerPrice,
            adjustedStopPrice: adjusted == nil ? nil : wire.adjustedStopPrice,
            adjustedStopLimitPrice: adjusted == nil ? nil : wire.adjustedStopLimitPrice,
            adjustedTrailingAmount: adjusted == nil ? nil : wire.adjustedTrailingAmount,
            adjustableTrailingUnit: adjusted == nil ? nil : wire.adjustableTrailingUnit.map(Int.init),
            orderRef: IBContractMapper.text(wire.orderRef),
            status: context.status,
            whyHeld: IBContractMapper.text(context.whyHeld),
            rejectReason: IBContractMapper.text(context.rejectReason)
        )
    }

    /// The legs with the sides that are really traded.
    static func legs(of wire: IBWireContract, side: OrderSide, book: IBContractBook) -> [ComboOrderLeg] {
        let raw = wire.comboLegs.compactMap { leg in
            try? ComboOrderLeg(
                conId: Int(leg.conId), ratio: Int(leg.ratio), side: leg.action.uppercased().hasPrefix("B") ? .buy : .sell,
                exchange: leg.exchange.isEmpty ? "SMART" : leg.exchange, contract: book.contract(conId: Int(leg.conId)),
                perLegPrice: leg.perLegPrice
            )
        }
        return (try? wireLegs(raw, side: side)) ?? raw
    }

    /// `nil` for a condition Keel has no words for: one about another order's execution, or a kind it does not know.
    static func condition(_ wire: IBWireOrderCondition, book: IBContractBook) -> OrderConditionSpec? {
        let kind: OrderConditionKind
        var threshold: Double?
        switch wire.type {
        case .price: (kind, threshold) = (.price, wire.price)
        case .percentChange: (kind, threshold) = (.percent, wire.changePercent)
        case .volume: (kind, threshold) = (.volume, wire.volume.map(Double.init))
        case .margin: (kind, threshold) = (.margin, wire.percent.map(Double.init))
        case .time: kind = .time
        case .execution, .unknown: return nil
        }
        // Without its number or its time it says nothing: it counts as one that Keel cannot show.
        guard kind == .time ? wire.time.flatMap(IBTimeText.moment) != nil : threshold?.isFinite == true else { return nil }
        let conId = wire.conId.flatMap { $0 > 0 ? Int($0) : nil }
        return OrderConditionSpec(
            kind: kind, operator: wire.isMore == false ? .below : .above,
            symbol: wire.symbol ?? conId.flatMap { book.contract(conId: $0)?.symbol }, conId: conId, exchange: wire.exchange,
            threshold: threshold, timeString: wire.time, conjunctionIsAnd: wire.isConjunctionConnection
        )
    }

    /// `"20261222 10:00:00 US/Eastern"` as Keel writes a time of day, with the day in front of it.
    static func clockLabel(_ raw: String) -> String {
        guard let moment = IBTimeText.moment(raw) else { return raw }
        return KeelFormat.timeOfDay(minute: EasternWallTime(date: moment).minuteOfDay)
    }

    /// A quantity as IB sent it, a part of a share included.
    static func quantity(_ value: Decimal?) -> Decimal? {
        value.flatMap { $0.isNaN || !Double($0).isFinite ? nil : $0 }
    }

    static func whole(_ value: Decimal?) -> Int? {
        guard let value, !value.isNaN else { return nil }
        return Int(exactly: NSDecimalNumber(decimal: value).doubleValue.rounded(.towardZero))
    }

    // MARK: - Changing a working order

    /// The wire order with the change in it, or the reason why this order does not take it. Fields its type does not use are taken
    /// out: IB fills them in on the orders it reports and refuses some of them when they come back.
    static func applying(
        _ patch: BrokerOrderPatch, to wire: IBWireOrder, of order: Order, contract: Contract, now: Date
    ) throws -> IBWireOrder {
        func refuse(_ reason: String) -> BrokerError { .orderNotModifiable(id: order.id, reason: reason) }
        func positive(_ value: Double, _ label: String) throws -> Double {
            guard value.isFinite, value > 0 else { throw refuse("Enter a \(label) above zero.") }
            return value
        }
        func notNegative(_ value: Double, _ label: String) throws -> Double {
            guard value.isFinite, value >= 0 else { throw refuse("Enter \(label) of 0 or more.") }
            return value
        }
        func percent(_ value: Double) throws -> Double {
            guard value.isFinite, value > 0, value < 100 else { throw refuse("Enter a percentage above 0 and under 100.") }
            return value
        }
        let type = order.orderType
        let hours = order.effectiveTradingHoursChoice
        guard !patch.isEmpty else { throw refuse("No change: the order already has these values.") }
        if let next = patch.tradingHours, next != hours { throw refuse(HoursSentences.workingOrderKeepsHours) }

        var changed = sanitized(wire)
        if let tif = patch.tif, tif != order.tif {
            if (type == "MOC" || type == "LOC") && tif != .day {
                throw refuse("\(type == "MOC" ? "Market on Close" : "Limit on Close") is a DAY order only.")
            }
            if hours.reachesEarlyVenue && tif != .day && tif != .gtc { throw refuse(HoursSentences.alwaysDayAndGTCOnly) }
            switch (order.tif, tif) {
            case (.day, .gtc), (.gtc, .day), (.day, .ioc), (.gtc, .ioc), (.gtd, .ioc): break
            default: throw refuse(HoursSentences.workingOrderTifChangeRule)
            }
            changed.tif = tif.rawValue
            changed.goodTillDate = nil
        }
        if let raw = patch.goodTillDate, raw != order.goodTillDate {
            guard order.tif == .gtd, patch.tif == nil || patch.tif == .gtd else {
                throw refuse(HoursSentences.workingOrderTifChangeRule)
            }
            guard let stamp = goodTillStamp(raw, hours: hours, contract: contract, now: now) else {
                throw refuse("GTD needs a date in the future.")
            }
            changed.goodTillDate = stamp
        }
        if let quantity = patch.quantity {
            guard quantity >= 1 else { throw refuse("Order quantity must be at least 1.") }
            guard Decimal(quantity) > order.filledQuantity else {
                throw refuse("The quantity must be more than the \(KeelFormat.quantity(order.filledQuantity)) already filled.")
            }
            changed.totalQuantity = Decimal(quantity)
        }
        let hasPercentOffset = (order.percentOffset ?? 0) > 0
        if type == "REL", let mode = patch.offsetMode, (mode == .percent) != hasPercentOffset {
            throw refuse("Relative order offset mode cannot change on a working order (201).")
        }
        let changesPrice = patch.limitPrice != nil || patch.stopPrice != nil || patch.triggerPrice != nil || patch.trailing != nil
            || patch.initialStop != nil || patch.limitPriceOffset != nil || patch.offsetValue != nil || patch.priceCap != nil
            || patch.removesPriceCap
        if marketPricedTypes.contains(type), changesPrice {
            throw refuse("The market sets this order\u{2019}s price: only its quantity can change here.")
        }

        switch type {
        case "LMT", "LOC":
            if let limit = patch.limitPrice {
                if order.isCombo {
                    guard limit.isFinite else { throw refuse("Enter a limit price.") }
                    changed.lmtPrice = limit
                } else {
                    changed.lmtPrice = try positive(limit, "limit price")
                }
            }
        case "STP":
            if let stop = patch.stopPrice ?? patch.limitPrice { changed.auxPrice = try positive(stop, "stop price") }
        case "STP LMT":
            if let stop = patch.stopPrice { changed.auxPrice = try positive(stop, "stop price") }
            if let limit = patch.limitPrice { changed.lmtPrice = try positive(limit, "limit price") }
        case "MIT", "LIT":
            if let trigger = patch.triggerPrice ?? patch.stopPrice { changed.auxPrice = try positive(trigger, "trigger price") }
            if type == "LIT", let limit = patch.limitPrice { changed.lmtPrice = try positive(limit, "limit price") }
        case "MIDPRICE", "REL":
            if patch.removesPriceCap {
                // As a new order without a cap is sent.
                changed.lmtPrice = nil
            } else if let cap = patch.priceCap ?? patch.limitPrice {
                changed.lmtPrice = try positive(cap, "price cap")
            }
            if type == "REL", let offset = patch.offsetValue {
                if hasPercentOffset {
                    changed.percentOffset = IBOrderOffsetConvention.wireRelativePercentOffset(
                        fromUIPercentagePoints: try percent(offset)
                    )
                } else {
                    changed.auxPrice = try notNegative(offset, "an offset")
                }
            }
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            if let trailing = patch.trailing {
                switch trailing.mode {
                case .amount:
                    changed.auxPrice = try positive(trailing.value, "trailing amount")
                    changed.trailingPercent = nil
                case .percent:
                    changed.trailingPercent = try percent(trailing.value)
                    changed.auxPrice = nil
                }
                // The Gateway sets the stop anew from the new distance unless it is given one.
                if patch.initialStop == nil { changed.trailStopPrice = nil }
            }
            if let stop = patch.initialStop { changed.trailStopPrice = try positive(stop, "starting stop") }
            if type == "TRAIL LIMIT", let offset = patch.limitPriceOffset {
                changed.lmtPriceOffset = IBOrderOffsetConvention.wireTrailLimitPriceOffset(
                    fromUILimitOffset: try notNegative(offset, "a limit offset"), side: order.side
                )
            }
        default: break
        }
        if let size = patch.displaySize { changed.displaySize = size > 0 ? Int32(clamping: size) : nil }
        if let stop = patch.adjustableStop {
            changed.adjustedOrderType = stop.isConfigured ? "STP" : nil
            changed.triggerPrice = stop.isConfigured ? stop.triggerPrice : nil
            changed.adjustedStopPrice = stop.isConfigured ? stop.adjustedStopPrice : nil
        }
        return changed
    }

    /// Whether `echo` still shows an order as it was before a change: everything the change touches has its old value. IB answers a
    /// change it refuses with the unchanged order first, and says no later.
    static func isUnchanged(_ echo: IBWireOrder, by change: IBOrderRegistry.Entry.Change) -> Bool {
        func parts(_ wire: IBWireOrder) -> [String] {
            let order = sanitized(wire)
            let numbers = [
                order.lmtPrice, order.auxPrice, order.trailingPercent, order.lmtPriceOffset, order.percentOffset, order.triggerPrice,
                order.adjustedStopPrice, order.displaySize.map(Double.init)
            ].map { $0.map { String($0) } ?? "" }
            return numbers + [
                order.totalQuantity.map { "\($0)" } ?? "", order.tif ?? "", order.goodTillDate ?? "", order.adjustedOrderType ?? ""
            ]
        }
        let (old, new, now) = (parts(change.old), parts(change.new), parts(echo))
        let touched = old.indices.filter { old[$0] != new[$0] }
        guard touched.isEmpty else { return touched.allSatisfy { now[$0] == old[$0] } }
        // The stop of a trailing order also moves by itself: only when nothing else changes does it say anything.
        guard let before = change.old.trailStopPrice, let after = change.new.trailStopPrice, before != after,
              let stop = echo.trailStopPrice else { return false }
        return abs(stop - before) < abs(stop - after)
    }

    /// A reported order made fit to be sent again.
    static func sanitized(_ wire: IBWireOrder) -> IBWireOrder {
        let type = OrderMenuEntryId.canonicalAPIOrderType(wire.orderType)
        var order = wire
        let isTrail = trailTypes.contains(type)
        if !limitTypes.contains(type), !capTypes.contains(type) { order.lmtPrice = nil }
        if !auxTypes.contains(type), !isTrail { order.auxPrice = nil }
        if isTrail, (wire.trailingPercent ?? 0) > 0 { order.auxPrice = nil } else { order.trailingPercent = nil }
        if !isTrail { order.trailStopPrice = nil }
        if type != "TRAIL LIMIT" { order.lmtPriceOffset = nil }
        if type == "REL", (wire.percentOffset ?? 0) > 0 { order.auxPrice = nil } else { order.percentOffset = nil }
        if IBContractMapper.text(wire.adjustedOrderType).map({ $0.uppercased() == "NONE" }) ?? true {
            order.adjustedOrderType = nil
            order.triggerPrice = nil
            order.adjustedStopPrice = nil
            order.adjustedStopLimitPrice = nil
            order.adjustedTrailingAmount = nil
            order.adjustableTrailingUnit = nil
        }
        // A day order around the clock comes back as `EARLY + DAY`.
        if wire.tif?.uppercased().hasPrefix("EARLY") == true { order.tif = TimeInForce.day.rawValue }
        order.filledQuantity = nil
        order.whatIf = nil
        order.transmit = true
        return order
    }
}
