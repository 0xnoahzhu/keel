import Foundation
import KeelDomain

/// An order as the mock gateway keeps it. `contract` and `order` hold what the client sent, with the Gateway's own additions, so
/// that every field a client sets comes back to it.
public struct WireBookedOrder: Sendable, Hashable {
    /// What identifies an order everywhere, a restart of the Gateway included.
    public var permId: Int64
    /// `nil` for a finished order after a restart.
    public var clientId: Int?
    public var orderId: Int?
    public var conId: Int
    public var contract: WireMessage
    public var order: WireMessage
    public var status: String
    public var quantity: Decimal
    public var filled: Decimal = 0
    public var averagePrice = 0.0
    public var lastPrice = 0.0
    public var whyHeld = ""
    /// The price IBKR has capped the order at (`mktCapPrice`); 0 for none.
    public var priceCap = 0.0
    /// Set once the order is finished.
    public var completedAt: Date?
    /// `Cancelled by Trader`, `Filled Size: 100`
    public var completedStatus = ""
    /// Known until the Gateway restarts.
    public var commission: Double?
    /// What a stop or touched order became when its trigger was reached: `MKT` or `LMT`. Its type stays what the client sent.
    var worksAs: String?

    public var remaining: Decimal { max(0, quantity - filled) }
    public var isBuy: Bool { order.text("action") == "BUY" }
    public var type: String { order.text("orderType") }
    /// The parts of a combination, each with the side it is traded on by this order: selling a combination turns its legs round.
    /// Empty for an order in one instrument.
    var legs: [(conId: Int, ratio: Int, isBuy: Bool)] {
        contract.groups("comboLegs").map { (($0.integer("conId") ?? 0), $0.integer("ratio") ?? 1, ($0.text("action") == "BUY") == isBuy) }
    }
    var parentPermId: Int64? { order.integer("parentPermId").map(Int64.init) }
    var ocaGroup: String { order.text("ocaGroup") }

    public init(
        permId: Int64, clientId: Int?, orderId: Int?, conId: Int, contract: WireMessage, order: WireMessage, status: String
    ) {
        self.permId = permId
        self.clientId = clientId
        self.orderId = orderId
        self.conId = conId
        self.contract = contract
        self.order = order
        self.status = status
        quantity = order.quantity("totalQuantity") ?? 0
    }
}

/// One execution with its commission report. The fill of a combination comes as one for the whole, which has contract number 0 and
/// no commission, and one for each leg.
public struct WireFill: Sendable, Hashable {
    public var execution: String
    public var at: Date
    public var permId: Int64
    public var clientId: Int
    public var orderId: Int
    public var conId: Int
    public var contract: WireMessage
    public var isBuy: Bool
    public var shares: Decimal
    public var price: Double
    public var venue: String
    public var cumulative: Decimal
    public var averagePrice: Double
    /// 1 added, 2 removed, 3 routed out.
    public var liquidity = 2
    public var orderRef = ""
    public var commission: Double
    /// `nil` on a fill that opens a position.
    public var realized: Double?
    public var isLiquidation = false
}

/// The orders, fills and positions of the mock gateway, and what it answers when they change.
///
/// The engine only decides; it sends nothing. Each call returns what a Gateway would say, in the order a real one said it on
/// Dec 22 2026 (`GATEWAY-FACTS.md`, "Previews" and "Real orders"). What a real one said a moment later is a `Step` to take later.
public struct WireOrderBookEngine: Sendable {
    /// Something to say or to do after a decision.
    public enum Effect: Sendable, Hashable {
        /// `openOrder` and `orderStatus`, to the client that placed the order.
        case order(WireBookedOrder)
        /// `orderStatus` alone.
        case status(WireBookedOrder)
        /// The answer to a preview: `openOrder` without a status.
        case preview(clientId: Int, WireMessage)
        case error(clientId: Int, orderId: Int, code: Int, text: String)
        case execution(WireFill)
        case commission(WireFill)
        /// The position in this instrument changed: everybody who follows positions hears it.
        case position(Int)
        case later(Pause, Step)
    }

    /// Which of the recorded pauses lies in front of a step.
    public enum Pause: Sendable, Hashable { case previewMargins, previewRefusal, refusal, change, cancellation, cost }

    public enum Step: Sendable, Hashable {
        case finishCancellation(Int64, reason: String)
        case finishChange(Int64)
        case setCost(conId: Int, Double)
        case say([Effect])
    }

    public private(set) var working: [WireBookedOrder]
    /// Oldest first.
    public private(set) var finished: [WireBookedOrder]
    public internal(set) var fills: [WireFill]
    public private(set) var positions: [WirePosition]
    public private(set) var realizedToday: Double
    public private(set) var cash = 0.0
    /// Orders sent with `transmit` off, waiting for the last one of their family.
    private var parked: [WireBookedOrder] = []
    private var nextPermId: Int64
    private var nextExecution = 1
    /// What a test wants refused next: code and text, once.
    var nextRefusal: (code: Int, text: String)?
    /// The highest number that came in a new order, a preview or an exercise of each client.
    private(set) var lastNumbers: [Int: Int] = [:]

    public init(_ scenario: WireScenario) {
        working = scenario.workingOrders
        finished = scenario.finishedOrders
        fills = scenario.fills
        positions = scenario.positions
        realizedToday = scenario.account.realizedToday
        let known = (scenario.workingOrders + scenario.finishedOrders).map(\.permId) + scenario.fills.map(\.permId)
        nextPermId = max(1_000_000_000, (known.max() ?? 0) + 1)
    }

    /// The working order with this number of this client.
    public func order(_ orderId: Int, of clientId: Int) -> WireBookedOrder? {
        working.first { $0.orderId == orderId && $0.clientId == clientId }
    }

    public func order(_ permId: Int64) -> WireBookedOrder? {
        working.first { $0.permId == permId } ?? finished.last { $0.permId == permId }
    }

    public func position(_ conId: Int) -> WirePosition? {
        positions.first { $0.conId == conId }
    }

    // MARK: - Placing and changing

    /// Takes the number of something new. False when it is not above the last one of this client: IB answers with 103 then.
    mutating func takesNumber(_ orderId: Int, of clientId: Int) -> Bool {
        guard orderId > lastNumbers[clientId] ?? 0 else { return false }
        lastNumbers[clientId] = orderId
        return true
    }

    public mutating func place(
        orderId: Int, clientId: Int, contract: WireMessage, order: WireMessage, in market: WireScenario, serverVersion: Int, at now: Date
    ) -> [Effect] {
        let refuse = { (code: Int, text: String) in [Effect.error(clientId: clientId, orderId: orderId, code: code, text: text)] }
        let isPreview = order.flag("whatIf")
        if !isPreview, let known = self.order(orderId, of: clientId) {
            return change(known, contract, order, in: market, serverVersion: serverVersion, at: now)
        }
        if !isPreview, let done = finished.last(where: { $0.orderId == orderId && $0.clientId == clientId }) {
            return done.status == "Filled"
                ? refuse(104, "Cannot modify a filled order.") : refuse(103, "Duplicate order id")
        }
        guard takesNumber(orderId, of: clientId) else { return refuse(103, "Duplicate order id") }
        if let nextRefusal {
            self.nextRefusal = nil
            return refused(nextRefusal, orderId, clientId, contract, order, isPreview: isPreview)
        }
        let legs: [WireLeg]
        switch legsOf(contract, in: market, serverVersion: serverVersion, at: now) {
        case .success(let found): legs = found
        case .failure(let refusal): return refuse(refusal.code, refusal.text)
        }
        if let refusal = refusal(of: order, contract, legs, in: market, isPreview: isPreview) {
            return refuse(refusal.code, refusal.text)
        }
        if isPreview {
            return preview(orderId, clientId, contract, order, legs, in: market, at: now)
        }

        var booked = WireBookedOrder(
            permId: nextPermId, clientId: clientId, orderId: orderId, conId: legs.count == 1 ? legs[0].instrument.id : 0,
            contract: contract, order: order, status: "PreSubmitted"
        )
        nextPermId += 1
        if legs.count == 1 { booked.contract = legs[0].instrument.contract(exchange: contract.text("exchange")) }
        complete(&booked, in: market)
        let margins = margins(of: order, legs, at: now, in: market)
        if margins.isTooLarge {
            booked.status = "Inactive"
            return [.order(booked), .later(.refusal, .say(refuse(201, margins.refusal)))]
        }
        if let parent = order.integer("parentId"), parent != 0 {
            guard let entry = parked.first(where: { $0.orderId == parent && $0.clientId == clientId }) ?? self.order(parent, of: clientId) else {
                return refuse(135, "Can't find order with id =\(parent)")
            }
            // The two orders behind an entry share a group with its number as name, and shrink with each other.
            booked.order.set("parentPermId", entry.permId)
            if booked.ocaGroup.isEmpty { booked.order.set("ocaGroup", String(entry.permId)) }
            booked.order.set("ocaType", 3)
        }
        parked.append(booked)
        guard order["transmit"] != .flag(false) else { return [] }
        return release(familyOf: booked, in: market, at: now) + ignoredHours(order, orderId, clientId)
    }

    /// What the Gateway fills in by itself, also in fields that the type of the order does not use.
    private func complete(_ booked: inout WireBookedOrder, in market: WireScenario) {
        booked.order.set("clientId", booked.clientId)
        booked.order.set("orderId", booked.orderId)
        booked.order.set("permId", booked.permId)
        booked.order.set("account", market.accountId)
        booked.order.set("transmit", nil)
        booked.order.set("whatIf", nil)
        if booked.order.text("tif").isEmpty { booked.order.set("tif", "DAY") }
        let price = booked.order.real("lmtPrice") ?? booked.order.real("auxPrice") ?? market.instruments[booked.conId]?.quote.last ?? 0
        if !booked.type.hasPrefix("TRAIL") {
            booked.order.set("trailStopPrice", WireNumber.rounded(booked.isBuy ? price + 1 : max(0, price - 1)))
        } else if booked.order.real("trailStopPrice") == nil, let last = market.instruments[booked.conId]?.quote.last {
            booked.order.set("trailStopPrice", WireNumber.rounded(trailed(booked, from: last)))
        }
        if booked.type == "STP" { booked.order.set("lmtPrice", WireNumber.rounded(price - 0.05)) }
    }

    /// Orders wait until one of their family says `transmit`; then all of them go out, the entry first.
    private mutating func release(familyOf last: WireBookedOrder, in market: WireScenario, at now: Date) -> [Effect] {
        let head = last.parentPermId ?? last.permId
        let family = parked.filter { $0.permId == head || $0.parentPermId == head }
        parked.removeAll { member in family.contains { $0.permId == member.permId } }
        var effects: [Effect] = []
        for var member in family.sorted(by: { $0.permId < $1.permId }) {
            settle(&member, in: market, at: now)
            working.append(member)
            effects.append(.order(member))
        }
        for member in family { effects += fillIfPossible(member.permId, in: market, at: now) }
        return effects
    }

    /// Status and reason of an order that rests.
    private func settle(_ booked: inout WireBookedOrder, in market: WireScenario, at now: Date) {
        let isChild = booked.parentPermId.map { parent in working.contains { $0.permId == parent } } ?? false
        let waitsForPrice = Self.triggered.contains(booked.type)
        booked.whyHeld = [isChild ? "child" : nil, waitsForPrice ? "trigger" : nil].compactMap { $0 }.joined(separator: ",")
        let isOpen = canTradeNow(booked.order, booked.contract, booked.legs.first?.conId ?? booked.conId, in: market, at: now)
        let isHeld = Self.isHeld(booked.order, in: market, at: now)
        booked.status = isChild || waitsForPrice || !isOpen || isHeld ? "PreSubmitted" : "Submitted"
    }

    /// Whether the conditions of an order or its `goodAfterTime` still hold it back. The mock knows the price of a stock; every other
    /// condition stays open. Not seen at a real Gateway: IB's documentation calls such an order `PreSubmitted`.
    static func isHeld(_ order: WireMessage, in market: WireScenario, at now: Date) -> Bool {
        // `20261222 14:30:00 US/Eastern`, as Keel writes it.
        let time = order.text("goodAfterTime").split(separator: " ").map(String.init)
        if time.count > 1, let day = TradeDate(yyyymmdd: time[0]), let minute = TypedTime.minuteOfDay(time[1]),
           day.easternDate(minuteOfDay: minute) > now { return true }
        let conditions = order.groups("conditions")
        guard !conditions.isEmpty, !order.flag("conditionsCancelOrder") else { return false }
        var isMet = true, joinsWithAnd = true
        for condition in conditions {
            let last = condition.integer("conId").flatMap { market.instrument($0, at: now)?.quote.last }
            let isTrue = last.flatMap { last in
                condition.real("price").map { condition.integer("type") == 1 && (condition.flag("isMore") ? last >= $0 : last <= $0) }
            } ?? false
            isMet = joinsWithAnd ? isMet && isTrue : isMet || isTrue
            joinsWithAnd = condition.flag("isConjunctionConnection")
        }
        return !isMet
    }

    static let triggered: Set<String> = ["STP", "STP LMT", "TRAIL", "TRAIL LIMIT", "TRAIL MIT", "TRAIL LIT", "MIT", "LIT"]
    /// The market orders, and what becomes one, are held until 9:30 AM as well (A114): IBKR's 2109 says that it ignores the attribute.
    static let regularOnly: Set<String> = ["MOC", "LOC", "MIT", "MTL", "MIDPRICE", "MKT", "STP", "TRAIL", "TRAIL MIT"]

    /// Whether an order could execute at this moment: its hours are open. The hours of an order come from the venue and two flags.
    func canTradeNow(_ order: WireMessage, _ contract: WireMessage, _ conId: Int, in market: WireScenario, at now: Date) -> Bool {
        let hours = market.instrument(conId, at: now)?.hours ?? .optionShort
        let venue = contract.text("exchange")
        if order.text("tif") == "OPG" || order.text("orderType") == "MOC" || order.text("orderType") == "LOC" { return false }
        if venue == "EARLY" { return market.calendar.isOpen(hours, at: now, venue: "EARLY") }
        if order.flag("includeEarly"), market.calendar.isOpen(hours, at: now, venue: "EARLY") { return true }
        let isExtended = (order.flag("outsideRth") || order.flag("includeEarly")) && !Self.regularOnly.contains(order.text("orderType"))
        return market.calendar.isOpen(hours, at: now, regularOnly: !isExtended)
    }

    /// 2109: the wish for extended hours is dropped, the order goes on.
    private func ignoredHours(_ order: WireMessage, _ orderId: Int, _ clientId: Int) -> [Effect] {
        guard order.flag("outsideRth"),
              Self.regularOnly.contains(order.text("orderType")) || ["IOC", "FOK", "OPG"].contains(order.text("tif")) else { return [] }
        let text = "Order Event Warning:Attribute 'Outside Regular Trading Hours' is ignored based on the order type and destination. "
            + "PlaceOrder is now being processed."
        return [.error(clientId: clientId, orderId: orderId, code: 2109, text: text)]
    }

    private mutating func change(
        _ known: WireBookedOrder, _ contract: WireMessage, _ order: WireMessage, in market: WireScenario, serverVersion: Int, at now: Date
    ) -> [Effect] {
        let (clientId, orderId) = (known.clientId ?? 0, known.orderId ?? 0)
        let refuse = { (code: Int, text: String) -> [Effect] in
            // The unchanged order comes back first, then the reason.
            [.order(known), .later(.refusal, .say([.error(clientId: clientId, orderId: orderId, code: code, text: text)]))]
        }
        if let nextRefusal {
            self.nextRefusal = nil
            return refuse(nextRefusal.code, nextRefusal.text)
        }
        let tif = order.text("tif").isEmpty ? "DAY" : order.text("tif")
        let before = known.order.text("tif")
        if tif != before, !(["DAY", "GTC"].contains(tif) && ["DAY", "GTC"].contains(before)), tif != "IOC" {
            return refuse(462, "Cannot change to the new Time in Force: \(tif)")
        }
        if contract.text("exchange") != known.contract.text("exchange") {
            return refuse(105, "Order being modified does not match original order")
        }
        if order.flag("includeEarly") != known.order.flag("includeEarly") {
            return refuse(462, "Cannot change to the new Time in Force: \(tif)")
        }
        switch legsOf(contract, in: market, serverVersion: serverVersion, at: now) {
        case .failure(let refusal): return refuse(refusal.code, refusal.text)
        case .success(let legs):
            if let refusal = refusal(of: order, contract, legs, in: market, isPreview: false) { return refuse(refusal.code, refusal.text) }
            if margins(of: order, legs, at: now, in: market).isTooLarge {
                return refuse(201, margins(of: order, legs, at: now, in: market).refusal)
            }
        }
        // A change replaces the whole order; only what ties it to its family stays.
        guard let place = working.firstIndex(where: { $0.permId == known.permId }) else { return [] }
        var changed = known
        changed.order = order
        for tie in ["parentPermId", "ocaGroup", "ocaType", "parentId"] where !order.has(tie) { changed.order[tie] = known.order[tie] }
        changed.quantity = order.quantity("totalQuantity") ?? known.quantity
        complete(&changed, in: market)
        changed.status = "PendingSubmit"
        working[place] = changed
        return [.order(changed), .later(.change, .finishChange(changed.permId))]
    }

    // MARK: - Refusals

    struct Refusal: Error { let code: Int; let text: String }
    struct WireLeg { let instrument: WireInstrument; let ratio: Int; let isBuy: Bool }

    /// The instruments of an order: one, or those of a combination with the side each is traded on when the combination is bought.
    private func legsOf(
        _ contract: WireMessage, in market: WireScenario, serverVersion: Int, at now: Date
    ) -> Result<[WireLeg], Refusal> {
        guard contract.text("secType") == "BAG" else {
            switch market.find(contract, serverVersion: serverVersion, at: now) {
            case .refused(let code, let text): return .failure(Refusal(code: code, text: text))
            case .found(let found):
                guard found.count == 1, let one = found.first else {
                    return .failure(Refusal(code: 200, text: "The contract description specified for \(contract.text("symbol")) is ambiguous."))
                }
                return .success([WireLeg(instrument: one, ratio: 1, isBuy: true)])
            }
        }
        var legs: [WireLeg] = []
        for leg in contract.groups("comboLegs") {
            guard let conId = leg.integer("conId"), let instrument = market.instrument(conId, at: now) else {
                return .failure(Refusal(code: 200, text: "Contract not found for a leg: conId \(leg.text("conId"))"))
            }
            legs.append(WireLeg(instrument: instrument, ratio: leg.integer("ratio") ?? 1, isBuy: leg.text("action") == "BUY"))
        }
        guard legs.count > 1 else { return .failure(Refusal(code: 321, text: "Error validating request.-'bN' : cause - Invalid combo legs")) }
        return .success(legs)
    }

    /// The refusals a real Gateway gave, by the form of the order.
    private func refusal(
        of order: WireMessage, _ contract: WireMessage, _ legs: [WireLeg], in market: WireScenario, isPreview: Bool
    ) -> Refusal? {
        let type = order.text("orderType")
        let tif = order.text("tif")
        let venue = contract.text("exchange")
        let isOption = legs.allSatisfy { $0.instrument.kind == .option }
        let unsupported = Refusal(code: 387, text: "Unsupported order type for this exchange and security type.")
        func invalid(_ reason: String) -> Refusal { Refusal(code: 201, text: "Order rejected - reason:\(reason)") }

        if legs.contains(where: { $0.instrument.kind == .index }) { return invalid("No trading permissions.") }
        guard let quantity = order.quantity("totalQuantity"), quantity > 0 else {
            return Refusal(code: 434, text: "The order size cannot be zero.")
        }
        var whole = Decimal()
        var copy = quantity
        NSDecimalRound(&whole, &copy, 0, .plain)
        if whole != quantity { return Refusal(code: 10243, text: "Fractional-sized order cannot be placed via API.") }
        if legs.count > 1, isPreview, market.answers.refusesPreviewOfCombinations {
            return Refusal(code: 360, text: "No what-if check support for this combo order.")
        }
        if venue == "OVERNIGHT" {
            return Refusal(code: 10375, text: "OVERNIGHT is not supported for API version 228 and higher. Use EARLY instead.")
        }
        if order.flag("includeOvernight") {
            return Refusal(code: 10376, text: "includeOvernight is not supported for API version 228 and higher. Use includeEarly instead.")
        }
        if !["SMART", "EARLY"].contains(venue), market.answers.refusesDirectRouting {
            return Refusal(code: 10329, text: "This order will be directly routed to \(venue). Direct routed orders may result in higher trade fees. "
                + "Restriction is specified in Precautionary Settings of Global Configuration/API.")
        }
        if ["MKT PRT", "STP PRT", "PEG MKT", "PASSV REL"].contains(type) { return unsupported }
        if isOption, ["MIDPRICE", "MOC", "LOC"].contains(type) { return unsupported }
        if type == "MIDPRICE", order.flag("outsideRth") {
            return Refusal(code: 321, text: "Error validating request.-'bW' : cause - Midprice orders cannot be placed outside of Regular Trading Hours.")
        }
        if !isOption, tif == "FOK" { return invalid("The time-in-force FOK is invalid for this combination of exchange and security type.") }
        let hasConditions = !order.groups("conditions").isEmpty
        if venue == "EARLY" {
            if type != "LMT" { return unsupported }
            if !["", "DAY", "GTC"].contains(tif) {
                return invalid("The time-in-force \(tif) is invalid for this combination of exchange and security type.")
            }
            if (order.integer("displaySize") ?? 0) > 0 { return Refusal(code: 10255, text: "Iceberg orders are not supported for this combination of exchange and security type.") }
            if order.flag("allOrNone") { return Refusal(code: 10257, text: "All-or-none orders are not supported for this combination of exchange and security type.") }
            if order.flag("sweepToFill") { return Refusal(code: 10267, text: "Sweep-to-fill orders are not supported for this combination of exchange and security type.") }
        }
        if order.flag("includeEarly") {
            if market.answers.refusesEarlyAndDay || isOption || legs.contains(where: { !$0.instrument.isTradedEarly }) { return Refusal(code: 10378, text: "EARLY order is not supported.") }
            if !["", "DAY", "GTC"].contains(tif) { return Refusal(code: 10052, text: "Invalid time in force:\(tif)") }
            if type != "LMT" { return invalid("The order type \(type) is not supported in the EARLY session.") }
            func unfit(_ what: String) -> Refusal { invalid("\(what) not supported for this combination of exchange and security type.") }
            if hasConditions { return unfit("Conditional orders") }
            if (order.integer("displaySize") ?? 0) > 0 { return unfit("Iceberg orders") }
            if order.flag("allOrNone") { return unfit("All-or-none orders") }
            if !order.text("goodAfterTime").isEmpty { return unfit("Good-after-time orders") }
        }
        if hasConditions, order.flag("conditionsIncludeEarly") {
            return Refusal(code: 10379, text: "Conditions in the EARLY session are not supported.")
        }
        for price in [order.real("lmtPrice"), Self.triggered.contains(type) ? order.real("auxPrice") : nil].compactMap({ $0 }) where legs.count == 1 {
            let ticks = price / legs[0].instrument.priceStep
            if abs(ticks - ticks.rounded()) > 0.000_1 {
                return Refusal(code: 110, text: "The price does not conform to the minimum price variation for this contract.")
            }
        }
        return nil
    }

    /// A refusal a test asked for. A preview hears only the reason; a real order comes back `Inactive` first.
    private mutating func refused(
        _ refusal: (code: Int, text: String), _ orderId: Int, _ clientId: Int, _ contract: WireMessage, _ order: WireMessage, isPreview: Bool
    ) -> [Effect] {
        let reason = Effect.error(clientId: clientId, orderId: orderId, code: refusal.code, text: refusal.text)
        if isPreview { return [reason] }
        var booked = WireBookedOrder(
            permId: nextPermId, clientId: clientId, orderId: orderId, conId: contract.integer("conId") ?? 0,
            contract: contract, order: order, status: "Inactive"
        )
        nextPermId += 1
        booked.order.set("permId", booked.permId)
        booked.order.set("clientId", clientId)
        booked.order.set("orderId", orderId)
        return [.order(booked), .later(.refusal, .say([reason]))]
    }

    // MARK: - Margins and previews

    struct Margins {
        var initialBefore = 0.0, initialAfter = 0.0
        var maintenanceBefore = 0.0, maintenanceAfter = 0.0
        var equityBefore = 0.0, equityAfter = 0.0
        /// What the options of the order cost; below zero when the order brings money in.
        var premium = 0.0
        var commission = 0.0
        var suggested: Int?
        /// An order that takes risk away is never too large.
        var isTooLarge: Bool { equityAfter < initialAfter && (initialAfter > initialBefore || premium > 0) }
        var refusal: String {
            "YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION YOUR EQUITY WITH LOAN VALUE "
                + "[\(WireNumber.money(equityAfter)) USD] MUST EXCEED THE INITIAL MARGIN [\(WireNumber.money(initialAfter)) USD]"
        }
    }

    /// Made-up but consistent margins: 30 % of a stock at first and 25 % later, nothing for an option held, 20 % of the
    /// underlying for one owed that nothing covers, its largest loss for a spread.
    func margins(of order: WireMessage, _ legs: [WireLeg], at now: Date, in market: WireScenario) -> Margins {
        let isBuy = order.text("action") == "BUY"
        let quantity = NSDecimalNumber(decimal: order.quantity("totalQuantity") ?? 0).doubleValue
        func need(_ held: Double, _ instrument: WireInstrument) -> (initial: Double, maintenance: Double) {
            if instrument.kind == .option {
                guard var held = Optional(held), let option = instrument.option else { return (0, 0) }
                // Shares cover the calls sold on them.
                if held < 0, option.isCall, legs.count == 1 { held += cover(of: option, beside: [instrument.id], in: market) }
                guard held < 0 else { return (0, 0) }
                let base = (0.2 * (market.instruments[option.underlying]?.quote.last ?? option.strike) + instrument.quote.mark) * 100
                return (-held * base, -held * base * 0.9)
            }
            return (abs(held) * instrument.quote.mark * 0.30, abs(held) * instrument.quote.mark * 0.25)
        }
        var initial = 0.0
        var maintenance = 0.0
        var paid = 0.0
        for leg in legs {
            let turn = (leg.isBuy == isBuy ? 1.0 : -1.0) * quantity * Double(leg.ratio)
            let held = NSDecimalNumber(decimal: position(leg.instrument.id)?.quantity ?? 0).doubleValue
            if leg.instrument.kind == .option { paid += turn * leg.instrument.quote.mark * 100 }
            if legs.count == 1 {
                let (before, after) = (need(held, leg.instrument), need(held + turn, leg.instrument))
                initial += after.initial - before.initial
                maintenance += after.maintenance - before.maintenance
            }
        }
        var equityPaid = max(0, paid)
        if legs.count > 1 {
            let whole = needOfCombination(legs, isBuy: isBuy, quantity: quantity, in: market, need: need)
            (initial, maintenance) = (whole.initial, whole.maintenance)
            // A spread needs its largest loss (A118): what it can owe with what is paid for it, or without what it brings in.
            if whole.isLimited, initial + paid > 0 {
                (initial, maintenance) = (initial + paid, maintenance + paid)
                equityPaid = 0
            }
        }
        var result = Margins()
        result.commission = legs.reduce(0) { sum, leg in
            sum + Self.commission(
                of: leg.instrument.kind, isBuy: leg.isBuy == isBuy, shares: quantity * Double(leg.ratio), price: leg.instrument.quote.mark
            )
        }
        result.initialBefore = market.account.money["InitMarginReq"] ?? 0
        result.maintenanceBefore = market.account.money["MaintMarginReq"] ?? 0
        result.equityBefore = market.account.money["EquityWithLoanValue"] ?? 0
        result.initialAfter = result.initialBefore + initial
        result.maintenanceAfter = result.maintenanceBefore + maintenance
        result.premium = paid
        result.equityAfter = result.equityBefore - equityPaid - result.commission
        let load = max(0, initial) + equityPaid
        if result.isTooLarge, quantity > 0, load > 0 {
            result.suggested = max(0, Int((result.equityBefore - result.initialBefore) / (load / quantity)))
        }
        return result
    }

    /// The shares and calls of an underlying that are held beside `options` and cover calls sold on it, in contracts.
    private func cover(of option: WireInstrument.Option, beside numbers: Set<Int>, in market: WireScenario) -> Double {
        let sum = positions.reduce(0.0) { sum, held in
            guard !numbers.contains(held.conId) else { return sum }
            let size = NSDecimalNumber(decimal: held.quantity).doubleValue
            if held.conId == option.underlying { return sum + (size / 100).rounded(.down) }
            guard let other = market.instrument(held.conId)?.option, other.underlying == option.underlying, other.isCall else { return sum }
            return sum + min(0, size)
        }
        return max(0, sum)
    }

    /// A combination needs the most that its options can owe at their expiry: the wider wing of a condor, nothing for a spread that is paid
    /// for. `isLimited`: only options, and none of them naked; `margins` counts what it costs or brings in. Its shares need what shares need, and cover the calls sold on them. Calls
    /// and puts with nothing above or below them need what a naked one does.
    private func needOfCombination(
        _ legs: [WireLeg], isBuy: Bool, quantity: Double, in market: WireScenario,
        need: (Double, WireInstrument) -> (initial: Double, maintenance: Double)
    ) -> (initial: Double, maintenance: Double, isLimited: Bool) {
        typealias Part = (instrument: WireInstrument, held: Double, turn: Double)
        let parts: [Part] = legs.map { leg in
            (
                leg.instrument, NSDecimalNumber(decimal: position(leg.instrument.id)?.quantity ?? 0).doubleValue,
                (leg.isBuy == isBuy ? 1.0 : -1.0) * quantity * Double(leg.ratio)
            )
        }
        let numbers = Set(parts.map(\.instrument.id))
        let covered = parts.lazy.compactMap(\.instrument.option).first.map { cover(of: $0, beside: numbers, in: market) } ?? 0
        func whole(_ size: (Part) -> Double) -> (owed: Double, initial: Double, maintenance: Double) {
            let options = parts.compactMap { part in part.instrument.option.map { (terms: $0, size: size(part), instrument: part.instrument) } }
            var result = (owed: 0.0, initial: 0.0, maintenance: 0.0), shares = 0.0
            for part in parts where part.instrument.kind != .option {
                let own = need(size(part), part.instrument)
                result.initial += own.initial
                result.maintenance += own.maintenance
                shares += size(part) / 100
            }
            result.owed = options.map(\.terms.strike).map { spot in
                -options.reduce(0) { $0 + $1.size * 100 * max(0, $1.terms.isCall ? spot - $1.terms.strike : $1.terms.strike - spot) }
            }.reduce(0, max)
            // With shares over it a call sold owes nothing more.
            if shares > 0, options.allSatisfy(\.terms.isCall) { result.owed = 0 }
            var naked = (initial: 0.0, maintenance: 0.0)
            for isCall in [true, false] {
                let side = options.filter { $0.terms.isCall == isCall }
                let open = side.reduce(0) { $0 + $1.size } + (isCall ? covered + max(0, shares) : 0)
                guard open < 0, let sold = side.filter({ $0.size < 0 }).max(by: { $0.instrument.quote.mark < $1.instrument.quote.mark }) else { continue }
                let one = need(open, sold.instrument)
                naked = (max(naked.initial, one.initial), max(naked.maintenance, one.maintenance))
            }
            result.initial += naked.initial
            result.maintenance += naked.maintenance
            return result
        }
        let before = whole(\.held), after = whole { $0.held + $0.turn }
        let owed = after.owed - before.owed
        let isLimited = after.initial == 0 && before.initial == 0 && parts.allSatisfy { $0.instrument.kind == .option }
        return (after.initial - before.initial + owed, after.maintenance - before.maintenance + owed, isLimited)
    }

    /// The commission of a fill. The two recorded ones come out to the last digit: 1.000003 for buying 1 share and 1.791361
    /// for selling 100 at 384.01.
    public static func commission(of kind: WireInstrument.Kind, isBuy: Bool, shares: Double, price: Double) -> Double {
        let units = kind == .option ? shares * 100 : shares
        let own = kind == .option ? max(1, 0.65 * shares) : max(1, 0.005 * shares)
        let exchangeFees = 0.000_003 * units + (isBuy ? 0 : 0.000_020_6 * units * price)
        return WireNumber.rounded(own + exchangeFees, 6)
    }

    /// The beginning is recorded; the rest of IB's sentence is not.
    static let notAtOnce = "If your order is not immediately executable, it may be rejected later when its price is too far from the market."

    /// How an order comes back: a day order around the clock with the time in force `EARLY + DAY`.
    static func reported(_ order: WireMessage) -> WireMessage {
        guard order.flag("includeEarly"), ["", "DAY"].contains(order.text("tif")) else { return order }
        var order = order
        order.set("tif", "EARLY + DAY")
        return order
    }

    private func preview(
        _ orderId: Int, _ clientId: Int, _ contract: WireMessage, _ order: WireMessage, _ legs: [WireLeg],
        in market: WireScenario, at now: Date
    ) -> [Effect] {
        let margins = margins(of: order, legs, at: now, in: market)
        var shown = Self.reported(order)
        shown.set("clientId", clientId)
        shown.set("orderId", orderId)
        shown.set("account", market.accountId)
        let shownContract = legs.count == 1 ? legs[0].instrument.contract(exchange: contract.text("exchange")) : contract
        func answer(_ state: WireMessage) -> Effect {
            .preview(clientId: clientId, WireMessage("OpenOrder", [
                "orderId": orderId, "contract": shownContract, "order": shown, "orderState": state
            ]))
        }
        var state = WireMessage("OrderState", [
            "status": "PreSubmitted",
            "initMarginBefore": WireNumber.rounded(margins.initialBefore),
            "maintMarginBefore": WireNumber.rounded(margins.maintenanceBefore),
            "equityWithLoanBefore": WireNumber.rounded(margins.equityBefore),
            "initMarginChange": WireNumber.rounded(margins.initialAfter - margins.initialBefore),
            "maintMarginChange": WireNumber.rounded(margins.maintenanceAfter - margins.maintenanceBefore),
            "equityWithLoanChange": WireNumber.rounded(margins.equityAfter - margins.equityBefore),
            "initMarginAfter": WireNumber.rounded(margins.initialAfter),
            "maintMarginAfter": WireNumber.rounded(margins.maintenanceAfter),
            "equityWithLoanAfter": WireNumber.rounded(margins.equityAfter),
            "commissionAndFeesCurrency": "USD", "marginCurrency": "USD"
        ])
        if order.text("orderType") == "LMT" {
            // For a limit the Gateway gives a range instead of one figure.
            state.set("minCommissionAndFees", margins.commission)
            state.set("maxCommissionAndFees", WireNumber.rounded(margins.commission * 1.35, 6))
        } else {
            state.set("commissionAndFees", margins.commission)
        }
        if margins.isTooLarge {
            state.set("suggestedSize", Decimal(margins.suggested ?? 0))
            let reason = Effect.error(clientId: clientId, orderId: orderId, code: 201, text: margins.refusal)
            return [answer(state), .later(.previewRefusal, .say([reason]))]
        }
        let isOpen = legs.allSatisfy { canTradeNow(order, contract, $0.instrument.id, in: market, at: now) }
        if isOpen, legs.count == 1, legs[0].instrument.kind != .option { return [answer(state)] }
        // Two answers: first only the notice with a commission of 0, then the margins.
        let notice = WireMessage("OrderState", ["status": "PreSubmitted", "commissionAndFees": 0.0, "warningText": Self.notAtOnce])
        return [answer(notice), .later(.previewMargins, .say([answer(state)]))]
    }

    // MARK: - Filling

    /// Fills `shares` of a working order at a price a test names.
    public mutating func fill(
        _ permId: Int64, shares: Decimal? = nil, price: Double, venue: String, liquidity: Int = 2, in market: WireScenario, at now: Date
    ) -> [Effect] {
        guard let place = working.firstIndex(where: { $0.permId == permId }) else { return [] }
        var booked = working[place]
        let size = min(shares ?? booked.remaining, booked.remaining)
        guard size > 0 else { return [] }
        booked.averagePrice = (booked.averagePrice * number(booked.filled) + price * number(size)) / number(booked.filled + size)
        booked.filled += size
        booked.lastPrice = price

        var trades: [WireFill] = []
        var later: [Effect] = []
        func trade(_ conId: Int, _ contract: WireMessage, isBuy: Bool, ratio: Int, at price: Double, average: Double) -> WireFill {
            WireFill(
                execution: executionNumber(at: now), at: now, permId: permId, clientId: booked.clientId ?? 0, orderId: booked.orderId ?? 0,
                conId: conId, contract: contract.setting("exchange", venue), isBuy: isBuy, shares: size * Decimal(ratio), price: price,
                venue: venue, cumulative: booked.filled * Decimal(ratio), averagePrice: average, liquidity: liquidity,
                orderRef: booked.order.text("orderRef"), commission: 0
            )
        }
        let legs = booked.legs.compactMap { leg in market.instrument(leg.conId, at: now).map { (instrument: $0, ratio: leg.ratio, isBuy: leg.isBuy) } }
        if legs.isEmpty {
            trades = [trade(booked.conId, booked.contract, isBuy: booked.isBuy, ratio: 1, at: price, average: booked.averagePrice)]
        } else {
            // The whole first, then each leg at its own price; the first leg takes what makes the prices add up to that of the whole.
            fills.append(trade(0, booked.contract, isBuy: booked.isBuy, ratio: 1, at: price, average: booked.averagePrice))
            let net = legs.dropFirst().reduce(booked.isBuy ? price : -price) { rest, leg in
                rest - (leg.isBuy ? 1 : -1) * Double(leg.ratio) * leg.instrument.quote.mark
            }
            for (index, leg) in legs.enumerated() {
                let own = index == 0 ? WireNumber.rounded(net / Double(leg.ratio) * (leg.isBuy ? 1 : -1), 4) : leg.instrument.quote.mark
                trades.append(trade(leg.instrument.id, leg.instrument.contract(), isBuy: leg.isBuy, ratio: leg.ratio, at: own, average: own))
            }
        }
        for index in trades.indices { later += settleMoney(of: &trades[index], in: market, at: now) }
        booked.commission = WireNumber.rounded((booked.commission ?? 0) + trades.reduce(0) { $0 + $1.commission }, 6)

        var effects: [Effect] = legs.isEmpty ? [] : fills.suffix(1).map(Effect.execution)
        effects += trades.map(Effect.execution)
        fills += trades
        if booked.remaining == 0 {
            booked.status = "Filled"
            booked.whyHeld = ""
            finish(&booked, at: now, "Filled Size: \(WireNumber.text(booked.filled))")
            working.remove(at: place)
            finished.append(booked)
        } else {
            booked.status = "Submitted"
            booked.whyHeld = ""
            working[place] = booked
        }
        effects.append(.order(booked))
        for trade in trades { effects += [.position(trade.conId), .commission(trade)] }
        return effects + later + familyAfterFill(of: booked, by: size, in: market, at: now)
    }

    /// What a trade does to cash, position and today's gain; its commission and gain are written into it. The cost of an opening
    /// trade comes twice, at first without the commission, then with it: the second word is returned.
    private mutating func settleMoney(of fill: inout WireFill, in market: WireScenario, at now: Date) -> [Effect] {
        let kind = market.instrument(fill.conId, at: now)?.kind ?? .stock
        let paid = Self.commission(of: kind, isBuy: fill.isBuy, shares: number(fill.shares), price: fill.price)
        fill.commission = paid
        let held = position(fill.conId)
        let before = held?.quantity ?? 0
        let change = fill.isBuy ? fill.shares : -fill.shares
        let closes = before != 0 && (before > 0) != fill.isBuy
        let price = fill.price * (kind == .option ? 100 : 1)
        cash -= number(change) * price + paid
        if closes {
            let cost = held?.averageCost ?? 0
            let gain = (before > 0 ? price - cost : cost - price) * number(min(abs(before), fill.shares)) - paid
            fill.realized = WireNumber.rounded(gain, 6)
            realizedToday += gain
        }
        setPosition(fill.conId, before + change, closes: closes, price: price)
        guard !closes, let now = position(fill.conId) else { return [] }
        let withFees = now.averageCost + (fill.isBuy ? paid : -paid) / number(abs(now.quantity))
        return [.later(.cost, .setCost(conId: fill.conId, WireNumber.rounded(withFees, 6)))]
    }

    private func number(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }

    private mutating func executionNumber(at now: Date) -> String {
        defer { nextExecution += 1 }
        return "0000e0d5.\(WireTime.text(now, "yyMMdd", "US/Eastern")).\(String(format: "%06d", nextExecution)).01"
    }

    private mutating func setPosition(_ conId: Int, _ quantity: Decimal, closes: Bool, price: Double) {
        let place = positions.firstIndex { $0.conId == conId }
        let old = place.map { positions[$0] } ?? WirePosition(conId: conId, quantity: 0, averageCost: 0)
        var new = WirePosition(conId: conId, quantity: quantity, averageCost: old.averageCost)
        if quantity == 0 {
            new.averageCost = 0
        } else if closes, (old.quantity > 0) != (quantity > 0) {
            // Through zero to the other side: what is left was opened at this price.
            new.averageCost = price
        } else if !closes {
            let added = number(abs(quantity) - abs(old.quantity))
            new.averageCost = WireNumber.rounded((old.averageCost * number(abs(old.quantity)) + price * added) / number(abs(quantity)), 6)
        }
        if let place { positions[place] = new } else { positions.append(new) }
    }

    private func finish(_ booked: inout WireBookedOrder, at now: Date, _ words: String) {
        booked.completedAt = now
        booked.completedStatus = words
    }

    /// An entry that is filled wakes the orders behind it; an order of a group shrinks or ends the others.
    private mutating func familyAfterFill(
        of booked: WireBookedOrder, by size: Decimal, in market: WireScenario, at now: Date
    ) -> [Effect] {
        var effects: [Effect] = []
        if booked.remaining == 0 {
            for place in working.indices where working[place].parentPermId == booked.permId {
                settle(&working[place], in: market, at: now)
                effects.append(.order(working[place]))
            }
        }
        guard !booked.ocaGroup.isEmpty else { return effects }
        let others = working.filter { $0.ocaGroup == booked.ocaGroup && $0.permId != booked.permId }
        for other in others {
            guard let place = working.firstIndex(where: { $0.permId == other.permId }) else { continue }
            if booked.remaining == 0 {
                working[place].status = "PendingCancel"
                effects += cancelled(other.permId, reason: "", at: now)
            } else if booked.order.integer("ocaType") != 1 {
                working[place].quantity -= size
                working[place].order.set("totalQuantity", working[place].quantity)
                effects.append(.order(working[place]))
            }
        }
        return effects
    }

    /// Fills an order at the other side of the market when its hours are open and its price is better than that side. A real
    /// limit at exactly the bid stayed unfilled for two minutes, so "equal" does not fill.
    private mutating func fillIfPossible(_ permId: Int64, in market: WireScenario, at now: Date) -> [Effect] {
        guard market.answers.fillsMarketableOrders, let booked = working.first(where: { $0.permId == permId }),
              booked.status == "Submitted", let instrument = market.instrument(booked.conId, at: now), !instrument.quote.isHalted,
              let side = booked.isBuy ? instrument.quote.ask : instrument.quote.bid else { return [] }
        let limit = booked.order.real("lmtPrice")
        switch booked.worksAs ?? booked.type {
        case "MKT", "MTL":
            break
        case "LMT":
            guard let limit, booked.isBuy ? limit > side : limit < side else {
                return booked.order.text("tif") == "IOC" ? cancelled(permId, reason: "", at: now) : []
            }
        default:
            return []
        }
        return fill(permId, price: side, venue: booked.isBuy ? instrument.quote.askVenue : instrument.quote.bidVenue, in: market, at: now)
    }

    /// The market moved: stops and touched orders wake, resting ones fill. `price` is the last trade, `nil` for a quote alone.
    public mutating func marketMoved(_ conId: Int, price: Double?, in market: WireScenario, at now: Date) -> [Effect] {
        var effects: [Effect] = []
        for permId in working.filter({ $0.conId == conId }).map(\.permId) {
            guard let place = working.firstIndex(where: { $0.permId == permId }) else { continue }
            if let price, working[place].status == "PreSubmitted", working[place].whyHeld == "trigger",
               canTradeNow(working[place].order, working[place].contract, conId, in: market, at: now),
               !Self.isHeld(working[place].order, in: market, at: now) {
                effects += wake(place, at: price)
            } else if working[place].status == "PreSubmitted" {
                // The bell: an order that waited for its hours goes to work.
                settle(&working[place], in: market, at: now)
                if working[place].status == "Submitted" { effects.append(.order(working[place])) }
            }
            effects += fillIfPossible(permId, in: market, at: now)
        }
        return effects
    }

    /// Follows the price with a trailing stop, and turns an order whose trigger is reached into the order behind it.
    private mutating func wake(_ place: Int, at price: Double) -> [Effect] {
        var booked = working[place]
        let isAbove = isAboveMarket(booked)
        if booked.type.hasPrefix("TRAIL") {
            let follows = trailed(booked, from: price)
            let stop = booked.order.real("trailStopPrice") ?? follows
            booked.order.set("trailStopPrice", WireNumber.rounded(isAbove ? min(stop, follows) : max(stop, follows)))
            working[place] = booked
        }
        guard let trigger = booked.type.hasPrefix("TRAIL") ? booked.order.real("trailStopPrice") : booked.order.real("auxPrice"),
              isAbove ? price >= trigger : price <= trigger else { return [] }
        booked.worksAs = ["STP", "TRAIL", "MIT", "TRAIL MIT"].contains(booked.type) ? "MKT" : "LMT"
        booked.whyHeld = ""
        booked.status = "Submitted"
        working[place] = booked
        return [.order(booked)]
    }

    private func trailed(_ booked: WireBookedOrder, from price: Double) -> Double {
        let distance = booked.order.real("trailingPercent").map { price * $0 / 100 } ?? booked.order.real("auxPrice") ?? 0
        return isAboveMarket(booked) ? price + distance : price - distance
    }

    /// A stop to buy waits above the market. An order that is touched waits on the other side: one to buy waits for a lower price.
    private func isAboveMarket(_ booked: WireBookedOrder) -> Bool {
        booked.isBuy != (booked.type.hasSuffix("MIT") || booked.type.hasSuffix("LIT"))
    }

    /// The price IBKR caps an order at, or 0 to take that back.
    mutating func cap(orderId: Int, at price: Double) -> [Effect] {
        guard let place = working.firstIndex(where: { $0.orderId == orderId }) else { return [] }
        working[place].priceCap = price
        return [.status(working[place])]
    }

    // MARK: - Cancelling

    public mutating func cancel(orderId: Int, clientId: Int, at now: Date) -> [Effect] {
        guard let place = working.firstIndex(where: { $0.orderId == orderId && $0.clientId == clientId }) else {
            if let done = finished.last(where: { $0.orderId == orderId && $0.clientId == clientId }) {
                return [.error(
                    clientId: clientId, orderId: orderId, code: 10148,
                    text: "OrderId \(orderId) that needs to be cancelled cannot be cancelled, state: \(done.status)."
                )]
            }
            return [.error(
                clientId: clientId, orderId: orderId, code: 10147, text: "OrderId \(orderId) that needs to be cancelled is not found."
            )]
        }
        working[place].status = "PendingCancel"
        return [.status(working[place]), .later(.cancellation, .finishCancellation(working[place].permId, reason: "Cancelled by Trader"))]
    }

    /// Cancels an order from outside this client: another program, the exchange, or `reqGlobalCancel`.
    public mutating func cancel(permId: Int64, at now: Date) -> [Effect] {
        guard let place = working.firstIndex(where: { $0.permId == permId }) else { return [] }
        working[place].status = "PendingCancel"
        return [.status(working[place]), .later(.cancellation, .finishCancellation(permId, reason: "Cancelled by Trader"))]
    }

    /// Ends an order whose time is over: IB calls it cancelled, and only the words of the finished order tell the two apart.
    public mutating func expire(permId: Int64, at now: Date) -> [Effect] {
        cancelled(permId, reason: "Expired (5)", at: now)
    }

    /// Ends an order and what hangs behind it.
    private mutating func cancelled(_ permId: Int64, reason: String, at now: Date) -> [Effect] {
        guard let place = working.firstIndex(where: { $0.permId == permId }) else { return [] }
        var booked = working.remove(at: place)
        booked.status = "Cancelled"
        booked.whyHeld = ""
        finish(&booked, at: now, reason.isEmpty ? "Cancelled" : reason)
        finished.append(booked)
        var effects: [Effect] = [.status(booked)]
        if let clientId = booked.clientId, let orderId = booked.orderId {
            effects.append(.error(clientId: clientId, orderId: orderId, code: 202, text: "Order Canceled - reason:"))
        }
        for child in working.filter({ $0.parentPermId == permId }) where booked.filled == 0 {
            effects += cancelled(child.permId, reason: reason, at: now)
        }
        return effects
    }

    /// Takes a step whose pause is over.
    public mutating func take(_ step: Step, in market: WireScenario, at now: Date) -> [Effect] {
        switch step {
        case .say(let effects):
            return effects
        case .finishCancellation(let permId, let reason):
            return cancelled(permId, reason: reason, at: now)
        case .finishChange(let permId):
            guard let place = working.firstIndex(where: { $0.permId == permId && $0.status == "PendingSubmit" }) else { return [] }
            settle(&working[place], in: market, at: now)
            return [.order(working[place])] + fillIfPossible(permId, in: market, at: now)
        case .setCost(let conId, let cost):
            guard let place = positions.firstIndex(where: { $0.conId == conId }), positions[place].quantity != 0 else { return [] }
            positions[place].averageCost = cost
            return [.position(conId)]
        }
    }

    // MARK: - From outside

    /// An order of another program: it is there at once, and nobody is told.
    public mutating func add(_ order: WireBookedOrder) {
        var order = order
        if order.permId == 0 {
            order.permId = nextPermId
            order.order.set("permId", nextPermId)
        }
        nextPermId = max(nextPermId, order.permId) + 1
        working.append(order)
    }

    /// What a restart of the Gateway does to the book: finished orders lose the client's numbers and their commission.
    public mutating func restart() {
        for place in finished.indices {
            finished[place].clientId = nil
            finished[place].orderId = nil
            finished[place].commission = nil
            finished[place].order.set("clientId", nil)
            finished[place].order.set("orderId", nil)
        }
        parked = []
    }

    /// Changes a working order's quantity from outside (`A240`).
    mutating func resize(permId: Int64, quantity: Decimal) {
        guard let place = working.firstIndex(where: { $0.permId == permId }) else { return }
        working[place].quantity = quantity
        working[place].order.set("totalQuantity", quantity)
    }

    /// Positions with nothing left in them are told once and then forgotten.
    mutating func forgetEmptyPositions() {
        positions.removeAll { $0.quantity == 0 }
    }

    mutating func forgetPosition(_ conId: Int) {
        positions.removeAll { $0.conId == conId }
    }
}
