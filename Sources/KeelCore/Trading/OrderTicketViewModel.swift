import Foundation
import KeelDomain
import KeelStorage

/// The order window for one stock, ETF or option contract: the draft, what was typed, and what the window shows
/// (`TICKET.md`, `ORDER-WINDOW-TYPES.md` §2, `ticket.js`).
///
/// It is a value: each intent changes the draft through the domain's rules and works out `metrics` again. The window's
/// sections are read from it (`OrderTicketPresentation.swift`). Nothing here sends an order; the review does.
public struct OrderTicketViewModel: Sendable, Hashable {
    public private(set) var environment: OrderTicketEnvironment
    public private(set) var draft: OrderDraft
    /// The working order this window changes; nil for a new order.
    public let modifiedOrder: Order?
    /// The working order as a draft, before any edit.
    let originalDraft: OrderDraft?
    /// The day a `GTD` order ends. The draft carries it as IB's text only.
    public private(set) var goodTillDate: TradeDate?
    public private(set) var metrics: TicketMetrics
    public private(set) var focusedField: OrderTicketField?
    /// The reason of a refused choice, or what a new order type changed. It goes with the next edit.
    public private(set) var message: TicketNotice?
    public var isMoreFromIBOpen: Bool
    public private(set) var conditionEditor: TicketConditionEditor?

    private(set) var typedText: [OrderTicketField: String] = [:]
    private(set) var fieldErrors: [OrderTicketField: String] = [:]
    private(set) var fieldNotes: [OrderTicketField: String] = [:]
    /// `Starts at` goes on with the quote until it is set, but not under the cursor.
    private(set) var textAtFocus: String?

    // MARK: - Opening

    /// A window for a new order.
    public init(draft: OrderDraft, environment: OrderTicketEnvironment) {
        self.init(draft: draft, order: nil, environment: environment)
    }

    /// A window that changes a working order. Its side, type and trading hours stay as they are.
    public init(modifying order: Order, environment: OrderTicketEnvironment) {
        var draft = Self.draft(for: order)
        // The time alone would name the coming evening when IBKR's lies in the past: then its day stands with it.
        if let moment = order.goodAfterMoment { draft.goodAfterTime = TypedTime.label(of: moment, now: environment.now) }
        self.init(draft: draft, order: order, environment: environment)
    }

    private init(draft: OrderDraft, order: Order?, environment: OrderTicketEnvironment) {
        var environment = environment
        environment.contract = draft.contract
        environment.priceIncrementRule = Self.priceRule(of: environment, changing: order)
        self.environment = environment
        var draft = draft
        self.goodTillDate = Self.orderDay(in: &draft, phrases: environment.phrases)
        self.draft = draft
        self.modifiedOrder = order
        self.originalDraft = order == nil ? nil : draft
        self.metrics = Self.evaluate(
            draft, environment: environment, isWorkingOrder: order != nil, filled: order?.filledQuantity.wholeShares ?? 0
        )
        self.isMoreFromIBOpen = metrics.validation.moreFromIBSetCount > 0 && order == nil
    }

    /// The price steps for a change. Until IBKR has sent its own, a working order whose price lies between two of the usual steps
    /// proves that the contract has finer ones: IBKR took that price, so nothing here may round it.
    private static func priceRule(of environment: OrderTicketEnvironment, changing order: Order?) -> PriceIncrementRule? {
        if let rule = environment.priceIncrementRule { return rule }
        guard let order, !order.isCombo else { return nil }
        let prices = [order.relevantLimitPrice, order.relevantStopPrice, order.relevantTriggerPrice].compactMap { $0 }
        guard prices.contains(where: { OrderPriceGrid.offStepReason($0, contract: order.contract) != nil }) else { return nil }
        let isWhole = prices.allSatisfy { OrderPriceGrid.snap($0, increment: 0.01) == $0 }
        return try? PriceIncrementRule(ruleId: provenRuleId, bands: [PriceIncrementBand(lowEdge: 0, increment: isWhole ? 0.01 : 0.0001)])
    }

    /// The number of a rule that a working order proves and IBKR has not sent: no text may call it IBKR's.
    static let provenRuleId = -1

    public var isModifying: Bool { modifiedOrder != nil }
    public var isOption: Bool { draft.isOption }

    private static func evaluate(
        _ draft: OrderDraft,
        environment: OrderTicketEnvironment,
        isWorkingOrder: Bool,
        filled: Int = 0
    ) -> TicketMetrics {
        TicketCalculator.evaluate(
            draft,
            quote: environment.quote,
            account: environment.account,
            rule: environment.priceIncrementRule,
            position: environment.position,
            context: environment.validationContext(isWorkingOrder: isWorkingOrder),
            now: environment.now,
            schedule: environment.schedule,
            filled: filled
        )
    }

    private mutating func refresh() {
        metrics = Self.evaluate(
            draft, environment: environment, isWorkingOrder: isModifying, filled: modifiedOrder?.filledQuantity.wholeShares ?? 0
        )
    }

    // MARK: - Fresh Drafts

    /// A new draft with the defaults of Settings: hours, time in force, size mode, risk, stop and target (`settings.js`).
    public static func freshDraft(
        id: String = "draft-1",
        side: OrderSide = .buy,
        menuType: OrderMenuEntryId = .limit,
        environment: OrderTicketEnvironment
    ) -> OrderDraft {
        let settings = environment.settings
        var draft = OrderDraft.fresh(
            id: id,
            contract: environment.contract,
            side: side,
            menuType: menuType,
            quote: environment.quote,
            rule: environment.priceIncrementRule,
            defaultHours: settings.defaultTradingHours,
            defaultTif: settings.defaultTimeInForce,
            defaultRiskDollars: settings.riskPerTrade(in: environment.account.accountId)
        )
        guard !environment.isOption else { return draft }
        draft.sizeMode = settings.defaultQuantityMode
        if let entry = entryPrice(of: draft, environment: environment), draft.sizeMode == .dollars {
            draft.dollarAmount = (Double(draft.quantity) * entry * 100).rounded() / 100
        }
        draft.takesBracketFromSettings = settings.attachBracketByDefault && !isExit(menuType)
        return withBracketOfSettings(draft, in: environment)
    }

    /// Stop and target that Keel attaches by itself belong to an order that opens a position or adds to one; behind one that reduces a
    /// position they would buy or sell the shares back. Side, quantity, account and position can change while the draft is written, so the
    /// question is asked anew each time (`REH-O21`).
    private static func withBracketOfSettings(_ draft: OrderDraft, in environment: OrderTicketEnvironment) -> OrderDraft {
        guard draft.takesBracketFromSettings else { return draft }
        let opensOrAdds = !TicketCalculator.reducesPosition(side: draft.side, held: environment.heldQuantity)
        guard opensOrAdds != draft.hasBracket else { return draft }
        var next = draft
        if opensOrAdds {
            guard OrderValidator.check(draft, context: environment.validationContext(isWorkingOrder: false)).inert.bracket == nil,
                  attachDefaultBracket(to: &next, environment: environment) else { return draft }
            next.proposedPrices.formUnion([.bracketStop, .bracketTarget])
        } else if draft.follows(.bracketStop), draft.follows(.bracketTarget) {
            next.hasBracket = false
            next.bracketStopPrice = nil
            next.bracketTargetPrice = nil
        }
        return next
    }

    private static func isExit(_ type: OrderMenuEntryId) -> Bool {
        type.entry.bracketInertReason != nil
    }

    private static func entryPrice(of draft: OrderDraft, environment: OrderTicketEnvironment) -> Double? {
        let price = TicketCalculator.levels(
            for: draft,
            quote: environment.quote,
            rule: environment.priceIncrementRule
        ).referencePrice
        return price.isFinite && price > 0 ? price : nil
    }

    /// Puts the stop and target at the distances of Settings: `2%`, `2R` or an amount in dollars. False when the stop
    /// distance is not usable.
    @discardableResult
    private static func attachDefaultBracket(
        to draft: inout OrderDraft,
        environment: OrderTicketEnvironment
    ) -> Bool {
        guard let entry = entryPrice(of: draft, environment: environment) else { return false }
        let stopGap = distance(environment.settings.defaultBracketStopDistance, entry: entry, risk: 0)
        guard stopGap > 0, stopGap < entry else { return false }
        let direction = draft.side == .buy ? 1.0 : -1.0
        let targetGap = distance(environment.settings.defaultBracketTargetDistance, entry: entry, risk: stopGap)
        let target = entry + direction * targetGap
        func snapped(_ price: Double) -> Double {
            OrderPriceGrid.snap(price, contract: environment.contract, rule: environment.priceIncrementRule)
        }
        draft.hasBracket = true
        draft.bracketStopPrice = snapped(entry - direction * stopGap)
        draft.bracketTargetPrice = targetGap > 0 && target > 0 ? snapped(target) : nil
        return true
    }

    /// Reads a distance of Settings: a percentage of the entry, a multiple of the risk (`R`) or dollars.
    static func distance(_ text: String, entry: Double, risk: Double) -> Double {
        let lowered = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " $"))
        let digits = lowered.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard let value = Double(digits), value.isFinite, value > 0 else { return 0 }
        if lowered.contains("%") { return entry * value / 100 }
        if lowered.contains("r") { return risk * value }
        return value
    }

    // MARK: - Updates From Outside

    /// The draft with the prices that Keel proposed at the market of this moment; what the user set stays.
    static func following(_ written: OrderDraft, in environment: OrderTicketEnvironment) -> OrderDraft {
        let draft = withBracketOfSettings(written, in: environment)
        guard let quote = environment.quote else { return draft }
        var next = draft.followingQuote(quote, rule: environment.priceIncrementRule)
        guard next.hasBracket, draft.follows(.bracketStop) || draft.follows(.bracketTarget) else { return next }
        attachDefaultBracket(to: &next, environment: environment)
        if !draft.follows(.bracketStop) { next.bracketStopPrice = draft.bracketStopPrice }
        if !draft.follows(.bracketTarget) { next.bracketTargetPrice = draft.bracketTargetPrice }
        return next
    }

    /// The working order as IBKR has it now. The fields that were not edited follow it, the edited ones stay. Returns whether anything about
    /// it has changed that the window shows (A114).
    @discardableResult
    public mutating func renew(modified order: Order) -> Bool {
        guard let old = modifiedOrder, old.id == order.id, let originalDraft else { return false }
        var fresh = OrderTicketViewModel(modifying: order, environment: environment)
        guard fresh.originalDraft != originalDraft || order.filledQuantity != old.filledQuantity else { return false }
        fresh.take(patch)
        fresh.focusedField = focusedField
        fresh.isMoreFromIBOpen = isMoreFromIBOpen
        fresh.conditionEditor = conditionEditor
        for field in OrderTicketField.allCases where field == focusedField || fieldErrors[field] != nil {
            fresh.typedText[field] = typedText[field]
            fresh.fieldErrors[field] = fieldErrors[field]
        }
        fresh.textAtFocus = textAtFocus
        self = fresh
        return true
    }

    /// Takes new prices, figures and time. What Keel proposed follows the quote; a draft under review keeps its prices.
    public mutating func receive(_ newEnvironment: OrderTicketEnvironment, isUnderReview: Bool = false) {
        guard newEnvironment.contract.id == draft.contract.id else { return }
        environment = newEnvironment
        environment.priceIncrementRule = Self.priceRule(of: newEnvironment, changing: modifiedOrder)
        if !isModifying, !isUnderReview {
            draft = Self.following(draft, in: environment)
        }
        conditionEditor = conditionEditor.map { Self.withPrice($0, last: conditionQuote($0.symbolText)?.last) }
        refresh()
    }

    /// Takes a draft that changed elsewhere: undo, a parked draft, or a fix chosen in the review. What is being typed stays
    /// in the fields whose value did not change.
    public mutating func receive(draft newDraft: OrderDraft) {
        guard newDraft != draft, newDraft.contract.id == draft.contract.id else { return }
        let before = OrderTicketField.allCases.map(storedText)
        draft = newDraft
        goodTillDate = Self.orderDay(in: &draft, phrases: environment.phrases)
        let after = OrderTicketField.allCases.map(storedText)
        forgetTypedText(zip(OrderTicketField.allCases, zip(before, after)).filter { $1.0 != $1.1 }.map(\.0))
        message = nil
        refresh()
    }

    // MARK: - Editing Helpers

    private mutating func edit(_ change: (inout OrderDraft) -> Void) {
        let before = draft
        draft = draft.editing(change)
        if let originalDraft, draft.trailing != before.trailing, draft.initialStop == before.initialStop {
            // The stop of a working order that trails belongs to its distance: a new distance sets it anew from the last price.
            if draft.trailing == originalDraft.trailing {
                draft.initialStop = originalDraft.initialStop
            } else if draft.initialStop == originalDraft.initialStop {
                draft.initialStop = nil
            }
        }
        if !isModifying { draft = Self.following(draft, in: environment) }
        message = nil
        refresh()
    }

    private mutating func refuse(_ reason: String) {
        message = TicketNotice(environment.phrases.text(reason), isRefusal: true)
    }

    private mutating func forgetTypedText(_ fields: [OrderTicketField] = OrderTicketField.allCases) {
        for field in fields {
            typedText[field] = nil
            fieldErrors[field] = nil
            fieldNotes[field] = nil
        }
    }

    private func snapped(_ price: Double) -> Double {
        OrderPriceGrid.snap(price, contract: draft.contract, rule: environment.priceIncrementRule)
    }

    /// The price step at `price`, or at the draft's own price.
    func priceIncrement(at price: Double? = nil) -> Double {
        OrderPriceGrid.increment(
            forPrice: price ?? metrics.price,
            contract: draft.contract,
            rule: environment.priceIncrementRule
        )
    }

    var lastPrice: Double? {
        environment.quote?.last.flatMap { $0 > 0 ? $0 : nil }
    }

    // MARK: - Side and Size

    /// Switches between buying and selling. An untouched draft takes the prices of its new side.
    public mutating func chooseSide(_ side: OrderSide) {
        guard !isModifying, side != draft.side else { return }
        guard !draft.isTouched else {
            edit {
                $0.side = side
                // The other side does not close the position: it is an order like any other, with its warnings.
                $0.isClosingPosition = false
            }
            return
        }
        draft = Self.freshDraft(
            id: draft.id,
            side: side,
            menuType: draft.menuEntryId ?? .limit,
            environment: environment
        )
        forgetTypedText()
        message = nil
        refresh()
    }

    /// Sizes the order in shares, dollars or dollars at risk, and converts the size it had.
    public mutating func chooseSizeMode(_ mode: OrderSizeMode) {
        guard !isModifying, !isOption, mode != draft.sizeMode else { return }
        let converted = currentSize.flatMap { size in
            OrderPriceGrid.convertSize(
                from: draft.sizeMode,
                to: mode,
                value: size,
                entryPrice: metrics.price > 0 ? metrics.price : nil,
                stopPrice: draft.hasBracket ? draft.bracketStopPrice : nil
            )
        }
        edit { draft in
            draft.sizeMode = mode
            guard let converted, converted.isFinite, converted > 0, converted < 1e9 else { return }
            switch mode {
            case .shares: draft.quantity = max(1, Int(converted))
            case .dollars: draft.dollarAmount = converted
            case .riskDollars: draft.riskDollars = converted
            }
        }
        forgetTypedText([.size])
    }

    /// The size in the unit the draft counts in.
    var currentSize: Double? {
        switch draft.sizeMode {
        case .shares: return Double(draft.quantity)
        case .dollars: return draft.dollarAmount
        case .riskDollars: return draft.riskDollars
        }
    }

    /// Attaches the default stop, which a size in dollars at risk needs.
    public mutating func addStop() {
        setBracket(true)
    }

    // MARK: - Order Type

    /// Chooses an order type. A type that does not fit keeps the draft and says why.
    public mutating func chooseType(_ type: OrderMenuEntryId) {
        if let reason = typeReason(type) {
            message = TicketNotice(reason, isRefusal: true)
            return
        }
        guard type != draft.menuEntryId else { return }
        let result = draft.switchingMenuType(
            to: type,
            quote: environment.quote,
            rule: environment.priceIncrementRule
        )
        draft = result.draft
        message = result.notice.map { TicketNotice(environment.phrases.text($0)) }
        forgetTypedText(OrderTicketField.allCases.filter { $0 != .size })
        refresh()
    }

    /// Why `type` cannot be chosen now, in the user's language.
    func typeReason(_ type: OrderMenuEntryId) -> String? {
        guard type != draft.menuEntryId else { return nil }
        if isModifying { return environment.phrases.text(OrderMenu.workingOrderKeepsTypeReason) }
        return metrics.validation.inert.types[type].map(environment.phrases.text)
    }

    /// The first type, from the top of the menu, that can be chosen and starts with what was typed.
    public func typeSelect(prefix: String) -> OrderMenuEntryId? {
        let query = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return nil }
        let phrases = environment.phrases
        return OrderMenu.entries.first { entry in
            typeReason(entry.id) == nil
                && (phrases.typeLabel(entry.id).lowercased().hasPrefix(query) || entry.label.lowercased().hasPrefix(query))
        }?.id
    }

    // MARK: - Typed Fields

    /// Moves the focus. The field that loses it is read; a price that Keel proposed stops following the quote when it gets it.
    public mutating func focus(_ field: OrderTicketField?) {
        if let current = focusedField, current != field {
            commit(current)
        }
        focusedField = field
        textAtFocus = field == .initialStop ? storedText(for: .initialStop) : nil
        guard let price = field?.proposedPrice, !isModifying, draft.follows(price) else { return }
        edit { $0.proposedPrices.remove(price) }
    }

    /// Takes typed text. A plain number or `bid`, `ask`, `mid`, `last` counts at once; anything else waits for `commit`.
    public mutating func type(_ text: String, in field: OrderTicketField) {
        guard lockedReason(for: field) == nil else { return }
        typedText[field] = text
        fieldErrors[field] = nil
        fieldNotes[field] = nil
        guard Self.isPlainInput(text), case .success(let input) = read(text, in: field) else { return }
        write(input.value, to: field)
        typedText[field] = text
    }

    /// Reads what was typed: on Return, on leaving the field, or before the review. False when it cannot be read; the
    /// field then keeps the text and says what is wrong.
    @discardableResult
    public mutating func commit(_ field: OrderTicketField) -> Bool {
        guard let text = typedText[field] else { return fieldErrors[field] == nil }
        switch read(text, in: field) {
        case .success(let input):
            write(input.value, to: field)
            typedText[field] = nil
            fieldErrors[field] = nil
            fieldNotes[field] = input.note.isEmpty ? nil : input.note
            return true
        case .failure(let problem):
            fieldErrors[field] = problem.text
            return false
        }
    }

    /// Whether `field` holds typed text that was not taken yet by Return or by leaving the field.
    public func hasUnreadText(in field: OrderTicketField) -> Bool { typedText[field] != nil }

    /// The price fields that hold text which is no price.
    var unreadPriceFields: Set<OrderTicketField> { Set(fieldErrors.keys).subtracting([.size, .displaySize, .goodAfterTime]) }

    /// Reads every field that still holds typed text. False when one of them cannot be read.
    @discardableResult
    public mutating func commitAll() -> Bool {
        var isReadable = true
        for field in OrderTicketField.allCases where typedText[field] != nil {
            isReadable = commit(field) && isReadable
        }
        return isReadable
    }

    /// Moves a field by one step, or by ten (Shift): the price step, one share, `$100`, a quarter of an hour.
    public mutating func step(_ field: OrderTicketField, direction: Int, isLarge: Bool = false) {
        guard direction != 0, lockedReason(for: field) == nil, commit(field) else { return }
        let sign = Double(direction.signum())
        let next: Double
        switch field {
        case .size:
            next = steppedSize(sign: sign, isLarge: isLarge)
        case .trailing:
            let current = draft.trailing?.value ?? 0
            let unit = draft.trailing?.mode == .percent ? (isLarge ? 1 : 0.1) : priceIncrement() * (isLarge ? 10 : 1)
            next = max(draft.trailing?.mode == .percent ? 0.1 : priceIncrement(), Self.rounded(current + sign * unit))
        case .limitOffset:
            next = max(0, Self.rounded((draft.limitOffset ?? 0) + sign * priceIncrement() * (isLarge ? 10 : 1)))
        case .offset:
            let unit = draft.offsetMode == .percent ? 0.01 : priceIncrement()
            next = max(0, Self.rounded((draft.offsetValue ?? 0) + sign * unit * (isLarge ? 10 : 1)))
        case .goodAfterTime:
            let shownClock = environment.localizer.clock
            if let existing = draft.goodAfterTime, !existing.isEmpty,
               let resolved = TypedTime.resolved(easternText: existing, in: shownClock, now: environment.now) {
                let nextLocal = TypedTime.steppedMinute(from: resolved.minuteOfDay, direction: direction.signum(), step: 15)
                next = Double(TypedTime.easternMinuteOfDay(forLocalMinute: nextLocal, in: shownClock, now: environment.now))
            } else {
                next = Double(firstGoodAfterMinute)
            }
        case .displaySize:
            next = max(1, Double(draft.displaySize ?? 0) + sign * (isLarge ? 100 : 10))
        default:
            next = OrderPriceGrid.step(
                price(in: field) ?? metrics.levels.referencePrice,
                direction: direction.signum(),
                contract: draft.contract,
                rule: environment.priceIncrementRule,
                isLargeStep: isLarge
            )
        }
        write(next, to: field)
        fieldNotes[field] = nil
    }

    /// Where an empty `Good after` starts: 10:00 AM while that is ahead, then the next quarter of an hour. A time that is over holds
    /// nothing back.
    private var firstGoodAfterMinute: Int {
        let now = EasternWallTime(date: environment.now)
        guard environment.schedule.tradeDate(at: environment.now) == now.calendarDate, now.minuteOfDay >= 600 else { return 600 }
        return min(1_425, (now.minuteOfDay / 15 + 1) * 15)
    }

    private func steppedSize(sign: Double, isLarge: Bool) -> Double {
        let size = currentSize ?? 0
        if draft.sizeMode == .shares {
            return max(1, size + sign * (isOption ? (isLarge ? 10 : 1) : (isLarge ? 100 : 1)))
        }
        return max(100, size + sign * (isLarge ? 1_000 : 100))
    }

    /// `Bid`, `Mid`, `Ask` for a limit, or a share of the position for the size.
    public mutating func pick(_ pickId: String, in field: OrderTicketField) {
        guard lockedReason(for: field) == nil else { return }
        if field == .size {
            guard let share = Double(pickId), environment.heldQuantity.wholeShares != 0 else { return }
            let units = max(1, Int((Double(abs(environment.heldQuantity)) * share / 100).rounded(.down)))
            edit { draft in
                draft.sizeMode = .shares
                draft.quantity = units
            }
            forgetTypedText([.size])
        } else {
            typedText[field] = pickId
            commit(field)
        }
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }

    /// Why a field is read-only; nil when it can be edited.
    func lockedReason(for field: OrderTicketField) -> String? {
        guard isModifying else { return nil }
        switch field {
        case .bracketStop, .bracketTarget:
            return environment.localizer.string("ticket.bracket.newOrdersOnly")
        case .goodAfterTime, .displaySize, .adjustTrigger, .adjustStop:
            return environment.localizer.string("ticket.more.lockedWhileWorking")
        case .offset where draft.menuEntryId == .snapToMidpoint || draft.menuEntryId == .snapToMarket:
            return environment.phrases.text("The market sets this order\u{2019}s price: only its quantity can change here.")
        default:
            return nil
        }
    }

    // MARK: - Distances

    /// Counts the trail in dollars or in percent of the last price, and converts it.
    public mutating func chooseTrailingUnit(_ mode: OrderOffsetMode) {
        guard let trailing = draft.trailing, trailing.mode != mode, let last = lastPrice else { return }
        let value: TrailingDistance = mode == .percent
            ? .percent(max(0.01, (trailing.value / last * 10_000).rounded() / 100))
            : .amount(max(priceIncrement(), snapped(last * trailing.value / 100)))
        edit { $0.trailing = value }
        forgetTypedText([.trailing])
    }

    /// Counts the offset of a relative order in dollars or in percent of the price it follows.
    public mutating func chooseOffsetUnit(_ mode: OrderOffsetMode) {
        guard draft.menuEntryId == .relative, mode != draft.offsetMode else { return }
        let base = draft.side == .buy ? environment.quote?.bid : environment.quote?.ask
        let value = draft.offsetValue ?? 0
        // The smallest offset that the other unit can say: 0.00% is refused, and dollars stand on the price step.
        let converted: Double
        switch (mode, base) {
        case (.percent, let base?) where base > 0: converted = max(0.01, (value / base * 10_000).rounded() / 100)
        case (.percent, _): converted = 0.01
        case (.amount, let base?) where base > 0: converted = max(priceIncrement(), snapped(base * value / 100))
        case (.amount, _): converted = priceIncrement()
        }
        edit { draft in
            draft.offsetMode = mode
            draft.offsetValue = converted
        }
        forgetTypedText([.offset])
    }

    // MARK: - Stop and Target

    /// Attaches or removes the stop and target. Bare ones take the distances of Settings.
    public mutating func setBracket(_ isOn: Bool) {
        guard isOn != draft.hasBracket else { return }
        guard isOn else {
            edit {
                $0.hasBracket = false
                $0.takesBracketFromSettings = false
            }
            forgetTypedText([.bracketStop, .bracketTarget])
            return
        }
        if let reason = bracketReason {
            message = TicketNotice(reason, isRefusal: true)
            return
        }
        var next = draft
        if next.bracketStopPrice == nil, next.bracketTargetPrice == nil {
            guard Self.attachDefaultBracket(to: &next, environment: environment) else {
                message = TicketNotice(environment.localizer.string("ticket.bracket.badDefault"), isRefusal: true)
                return
            }
        }
        next.hasBracket = true
        let isProposal = draft.bracketStopPrice == nil && draft.bracketTargetPrice == nil
        edit { draft in
            draft.hasBracket = true
            draft.takesBracketFromSettings = false
            draft.bracketStopPrice = next.bracketStopPrice
            draft.bracketTargetPrice = next.bracketTargetPrice
        }
        if isProposal { draft.proposedPrices.formUnion([.bracketStop, .bracketTarget]) }
    }

    var bracketReason: String? {
        if isModifying { return environment.localizer.string("ticket.bracket.newOrdersOnly") }
        if isOption { return environment.localizer.string("ticket.bracket.notForOptions") }
        return metrics.validation.inert.bracket.map(environment.phrases.text)
    }

    // MARK: - Time in Force and Hours

    public mutating func chooseTimeInForce(_ tif: TimeInForce) {
        guard tif != draft.tif else { return }
        if let reason = metrics.validation.inert.tifs[tif] {
            refuse(reason)
            return
        }
        edit { $0.tif = tif }
        if tif == .gtd, goodTillDate == nil, let date = goodTillDates.dropFirst(4).first ?? goodTillDates.last {
            chooseGoodTillDate(date)
        }
    }

    /// The days a `GTD` order can end on: the next ten trading days.
    var goodTillDates: [TradeDate] {
        var dates: [TradeDate] = []
        var day = environment.schedule.tradeDate(at: environment.now)
        for _ in 0..<10 {
            day = environment.schedule.nextTradingDay(after: day)
            dates.append(day)
        }
        return dates
    }

    public mutating func chooseGoodTillDate(_ date: TradeDate) {
        goodTillDate = date
        edit { $0.goodTillDate = date.yyyymmdd }
    }

    /// The day a draft ends on. The draft carries it as the broker takes it, `20261211`; what a person reads is made from it.
    private static func orderDay(in draft: inout OrderDraft, phrases: TradingPhrases) -> TradeDate? {
        guard let day = draft.goodTillDate.flatMap(phrases.parsedDay) else { return nil }
        draft.goodTillDate = day.yyyymmdd
        return day
    }

    public mutating func chooseHours(_ hours: TradingHoursChoice) {
        guard hours != draft.tradingHours else { return }
        if let reason = metrics.validation.inert.hours[hours] {
            refuse(reason)
            return
        }
        edit { draft in
            draft.tradingHours = hours
            draft.rawTradingHoursKey = nil
        }
    }

    // MARK: - More From IB

    public mutating func setAdaptive(_ isOn: Bool) {
        guard !isModifying else { return }
        if isOn, let reason = metrics.validation.inert.algo {
            refuse(reason)
            return
        }
        edit { draft in
            draft.algoStrategy = isOn ? "Adaptive" : nil
            draft.adaptivePriority = isOn ? (draft.adaptivePriority ?? .normal) : nil
        }
    }

    public mutating func chooseAdaptivePriority(_ priority: AdaptivePriority) {
        guard !isModifying, draft.algoStrategy != nil else { return }
        edit { $0.adaptivePriority = priority }
    }

    /// Opens the condition editor with the condition the draft has, or with SPY.
    public mutating func openConditionEditor() {
        guard !isModifying else { return }
        let current = draft.cancelCondition ?? draft.conditions.first
        let symbol = current?.symbol ?? "SPY"
        conditionEditor = TicketConditionEditor(
            kind: draft.cancelCondition == nil ? .sendOnlyWhen : .cancelIf,
            symbolText: symbol,
            operator: current?.operator ?? .above,
            priceText: current?.threshold.map { KeelFormat.typedPrice($0) } ?? ""
        )
        isMoreFromIBOpen = true
    }

    public mutating func updateConditionEditor(_ change: (inout TicketConditionEditor) -> Void) {
        guard var editor = conditionEditor else { return }
        let (symbol, price) = (editor.symbolText, editor.priceText)
        change(&editor)
        editor.symbolText = editor.symbolText.uppercased()
        if !editor.priceText.isEmpty { editor.hadPrice = true }
        if editor.priceText != price {
            editor.awaitsPrice = nil
        } else if editor.symbolText != symbol, !price.isEmpty {
            editor.awaitsPrice = true
        }
        conditionEditor = Self.withPrice(editor, last: conditionQuote(editor.symbolText)?.last)
    }

    private static func withPrice(_ editor: TicketConditionEditor, last: Double?) -> TicketConditionEditor {
        guard editor.awaitsPrice == true, let last else { return editor }
        var editor = editor
        editor.priceText = KeelFormat.price(last)
        editor.awaitsPrice = nil
        return editor
    }

    public mutating func closeConditionEditor() {
        conditionEditor = nil
    }

    /// Takes the condition of the editor. False when the symbol or the price is not usable.
    @discardableResult
    public mutating func commitConditionEditor() -> Bool {
        guard let editor = conditionEditor, conditionProblem(editor) == nil,
              let contract = conditionContract(editor.symbolText),
              let condition = conditionSpec(editor, contract: contract) else { return false }
        edit { draft in
            draft.conditions = editor.kind == .sendOnlyWhen ? [condition] : []
            draft.cancelCondition = editor.kind == .cancelIf ? condition : nil
        }
        conditionEditor = nil
        return true
    }

    public mutating func removeCondition() {
        guard !isModifying else { return }
        edit { draft in
            draft.conditions = []
            draft.cancelCondition = nil
        }
        conditionEditor = nil
    }

    func conditionContract(_ symbol: String) -> Contract? {
        let wanted = SymbolDirectory.normalizeSymbol(symbol)
        return environment.conditionContracts.first { $0.symbol == wanted && $0.kind != .option }
    }

    func conditionQuote(_ symbol: String) -> Quote? {
        conditionContract(symbol).flatMap { environment.conditionQuotes[$0.id] }
    }

    private func conditionSpec(_ editor: TicketConditionEditor, contract: Contract) -> OrderConditionSpec? {
        guard let price = Self.number(editor.priceText), price > 0 else { return nil }
        return OrderConditionSpec(
            kind: .price,
            operator: editor.operator,
            symbol: contract.symbol,
            threshold: price
        )
    }

    /// IBKR has not said yet whether it knows the symbol that stands in the editor now.
    func isLookingUpCondition(_ editor: TicketConditionEditor) -> Bool {
        let symbol = SymbolDirectory.normalizeSymbol(editor.symbolText)
        guard !symbol.isEmpty, conditionContract(symbol) == nil, let lookup = environment.conditionLookup else { return false }
        return lookup.symbol != symbol || lookup.answer == .waiting
    }

    /// What is wrong with the condition being written; nil when it can be used.
    func conditionProblem(_ editor: TicketConditionEditor) -> String? {
        let inert = metrics.validation.inert
        if let reason = editor.kind == .sendOnlyWhen ? inert.sendCondition : inert.cancelCondition {
            return environment.phrases.text(reason)
        }
        if conditionContract(editor.symbolText) == nil {
            let symbol = SymbolDirectory.normalizeSymbol(editor.symbolText)
            if symbol.isEmpty { return environment.localizer.string("ticket.condition.enterSymbol") }
            if isLookingUpCondition(editor) { return environment.localizer.format("ticket.condition.lookingUp", symbol) }
            if case .refused(let reason)? = environment.conditionLookup?.answer { return reason }
            return environment.localizer.string("ticket.condition.unknownSymbol")
        }
        guard let price = Self.number(editor.priceText) else {
            return environment.localizer.string(
                editor.priceText.allSatisfy(\.isWhitespace) ? "ticket.condition.enterPrice" : "ticket.condition.badPrice"
            )
        }
        return price > 0 ? nil : environment.phrases.text("A price has to be above zero.")
    }

    // MARK: - Chart Lines

    /// Moves a line of the chart to `price`; the field beside it follows. False when that line does not move.
    @discardableResult
    public mutating func drag(_ line: TicketChartLineId, to price: Double) -> Bool {
        guard price.isFinite, price > 0, let shown = chart.line(line), shown.isDraggable else { return false }
        let target = snapped(price)
        switch line {
        case .entry, .trigger:
            write(target, to: entryField)
        case .limit:
            if draft.menuEntryId == .trailingStopLimit {
                guard let start = metrics.levels.start else { return false }
                write(Self.rounded(abs(target - start)), to: .limitOffset)
            } else {
                write(target, to: .limitPrice)
            }
        case .trailing:
            guard let last = lastPrice, let trailing = draft.trailing else { return false }
            let gap = abs(price - last)
            guard gap >= priceIncrement(at: last) - 1e-9 else { return false }
            edit { draft in
                draft.trailing = trailing.mode == .percent
                    ? .percent(max(0.01, (gap / last * 10_000).rounded() / 100))
                    : .amount(abs(target - last) < 1e-9 ? gap : Self.rounded(abs(target - last)))
                draft.initialStop = nil
            }
            forgetTypedText([.trailing, .initialStop])
            return true
        case .priceCap:
            write(target, to: .priceCap)
        case .bracketStop:
            write(target, to: .bracketStop)
        case .bracketTarget:
            write(target, to: .bracketTarget)
        case .marker:
            return false
        }
        forgetTypedText()
        return true
    }

    /// The field that the order's first line on the chart stands for.
    private var entryField: OrderTicketField {
        switch draft.menuEntryId {
        case .stop, .stopLimit: return .stopPrice
        case .marketIfTouched, .limitIfTouched: return .triggerPrice
        default: return .limitPrice
        }
    }

    // MARK: - Clear, Discard and Keys

    /// Puts a fresh ticket in place of the draft and returns the old one, so that the store can offer Undo.
    public mutating func clear() -> OrderDraft {
        let old = draft
        if let originalDraft {
            draft = originalDraft
        } else {
            draft = Self.freshDraft(id: draft.id, side: draft.side, environment: environment)
        }
        goodTillDate = Self.orderDay(in: &draft, phrases: environment.phrases)
        conditionEditor = nil
        message = nil
        forgetTypedText()
        refresh()
        return old
    }

    /// What a key asks the window's owner to do.
    public enum KeyOutcome: Sendable, Hashable {
        case ignored
        case handled
        case review
        case close
    }

    /// `B` and `S` choose the side, the arrows step the focused field, Return asks for the review and Esc closes the
    /// window; the draft stays. No key sends an order (`FEATURE-SPEC.md` §8).
    public mutating func handleKey(_ event: KeyInputEvent) -> KeyOutcome {
        guard event.modifiers.subtracting([.shift]).isEmpty else { return .ignored }
        switch event.key {
        case .escape:
            guard conditionEditor == nil else {
                closeConditionEditor()
                return .handled
            }
            return .close
        case .return:
            guard conditionEditor == nil else {
                commitConditionEditor()
                return .handled
            }
            guard commitAll(), reviewDisabledReason == nil else { return .handled }
            return .review
        case .arrowUp, .arrowDown:
            guard let field = focusedField else { return .ignored }
            step(field, direction: event.key == .arrowUp ? 1 : -1, isLarge: event.modifiers.contains(.shift))
            return .handled
        case .character(let key) where !event.isEditingText && key.uppercased() == "B":
            chooseSide(.buy)
            return .handled
        case .character(let key) where !event.isEditingText && key.uppercased() == "S":
            chooseSide(.sell)
            return .handled
        default:
            return .ignored
        }
    }
}

// MARK: - Reading Fields

extension OrderTicketField {
    /// The price in this field that Keel can propose.
    var proposedPrice: ProposedPrice? {
        switch self {
        case .limitPrice: return .limit
        case .stopPrice: return .stop
        case .triggerPrice: return .trigger
        case .bracketStop: return .bracketStop
        case .bracketTarget: return .bracketTarget
        default: return nil
        }
    }
}

/// Typed text that cannot be read, in the user's words.
struct TicketInputProblem: Error, Sendable, Hashable {
    let text: String
}

extension OrderTicketViewModel {
    struct FieldInput: Sendable, Hashable {
        /// nil empties an optional field.
        let value: Double?
        let note: String
    }

    /// A number, a number with `k`, `m` or `%`, or a word for a price: it counts while it is typed (`keel-ui.js` `SURE`).
    static func isPlainInput(_ text: String) -> Bool {
        let cleaned = KeelFormat.normalizeMinus(text.lowercased().trimmingCharacters(in: .whitespaces))
        let pattern = #/^([$+\-\u{2212}]?[\d.,]+\s*[km%]?|(bid|ask|mid|last)([+\-\u{2212}][\d.,]+%?)?)$/#
        return cleaned.wholeMatch(of: pattern) != nil
    }

    static func number(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: CharacterSet(charactersIn: " $%\u{00A0}"))
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        guard let value = Double(cleaned), value.isFinite, value < 1e12 else { return nil }
        return value
    }

    /// The price a field holds now.
    func price(in field: OrderTicketField) -> Double? {
        switch field {
        case .limitPrice: return draft.limitPrice
        case .stopPrice: return draft.stopPrice
        case .triggerPrice: return draft.triggerPrice
        case .initialStop: return draft.initialStop ?? metrics.levels.start
        case .priceCap: return draft.priceCap
        case .bracketStop: return draft.bracketStopPrice
        case .bracketTarget: return draft.bracketTargetPrice
        case .adjustTrigger: return draft.adjustableStop?.triggerPrice
        case .adjustStop: return draft.adjustableStop?.adjustedStopPrice
        default: return nil
        }
    }

    func read(_ text: String, in field: OrderTicketField) -> Result<FieldInput, TicketInputProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let phrases = environment.phrases
        func problem(_ key: String) -> Result<FieldInput, TicketInputProblem> {
            .failure(TicketInputProblem(text: environment.localizer.string(key)))
        }
        switch field {
        case .size:
            return isOption ? readContracts(trimmed) : readSize(trimmed)
        case .trailing:
            let isPercent = trimmed.hasSuffix("%") || (draft.trailing?.mode == .percent && !trimmed.hasPrefix("$"))
            guard let value = Self.number(trimmed), value > 0, !isPercent || value < 100 else {
                return .failure(TicketInputProblem(text: phrases.text(
                    isPercent ? "Enter a percentage above 0 and under 100." : "Enter a trailing amount above zero."
                )))
            }
            return .success(FieldInput(value: value, note: ""))
        case .limitOffset, .offset:
            guard let value = Self.number(trimmed) else {
                return .failure(TicketInputProblem(text: phrases.text(
                    field == .limitOffset ? "Enter a limit offset of 0 or more." : "Enter an offset of 0 or more."
                )))
            }
            return .success(FieldInput(value: value, note: ""))
        case .goodAfterTime:
            if trimmed.isEmpty { return .success(FieldInput(value: nil, note: "")) }
            let shownClock = environment.localizer.clock
            if let rawDraft = draft.goodAfterTime,
               (trimmed == rawDraft || trimmed == storedText(for: .goodAfterTime)),
               let dated = TypedTime.dated(rawDraft),
               let existingMin = Self.minute(ofClockText: dated.clock) {
                return .success(FieldInput(value: Double(existingMin), note: ""))
            }
            let clockText = trimmed == draft.goodAfterTime ? TypedTime.dated(trimmed)?.clock ?? trimmed : trimmed
            guard let localMinute = TypedTime.parseMinute(clockText, clock: shownClock) else {
                return problem(shownClock.is24Hour ? "time.ticket.more.goodAfterBad24" : "ticket.more.goodAfterBad")
            }
            let easternMinute = TypedTime.easternMinuteOfDay(forLocalMinute: localMinute, in: shownClock, now: environment.now)
            return .success(FieldInput(value: Double(easternMinute), note: ""))
        case .displaySize:
            if trimmed.isEmpty { return .success(FieldInput(value: nil, note: "")) }
            guard let value = Self.number(trimmed), value >= 1, value == value.rounded() else {
                return .failure(TicketInputProblem(text: phrases.text("Show only size must be 1 or more.")))
            }
            return .success(FieldInput(value: value, note: ""))
        default:
            let isOptional = field != .limitPrice && field != .stopPrice && field != .triggerPrice
            if trimmed.isEmpty {
                guard !isOptional else { return .success(FieldInput(value: nil, note: "")) }
                return .failure(TicketInputProblem(text: phrases.text(
                    field == .limitPrice ? "Enter a limit price."
                        : field == .stopPrice ? "Enter a stop price." : "Enter a trigger price."
                )))
            }
            let isExit = field == .bracketStop || field == .bracketTarget
            switch OrderPriceGrid.parsePriceInput(
                trimmed,
                quote: environment.quote,
                referencePrice: isExit && metrics.price > 0 ? metrics.price : nil,
                contract: draft.contract,
                rule: environment.priceIncrementRule
            ) {
            case .success(let parsed):
                return .success(FieldInput(value: parsed.value, note: phrases.priceNote(parsed.note)))
            case .failure(let error):
                if case .invalidPrice(let reason) = error {
                    return .failure(TicketInputProblem(text: phrases.text(reason)))
                }
                return .failure(TicketInputProblem(text: phrases.text(OrderPriceGrid.invalidPriceInputMessage)))
            }
        }
    }

    private func readContracts(_ text: String) -> Result<FieldInput, TicketInputProblem> {
        guard let value = Self.number(text), !text.contains("$"), !text.contains("%") else {
            return .failure(TicketInputProblem(text: environment.localizer.string("ticket.size.enterContracts")))
        }
        guard value >= 1, value == value.rounded(), value <= 1_000_000 else {
            return .failure(TicketInputProblem(text: environment.localizer.string("ticket.size.wholeContracts")))
        }
        return .success(FieldInput(value: value, note: ""))
    }

    /// Reads `100`, `1.5k`, `$5000` and `25%` (`FEATURE-SPEC.md` §4, `keel-ui.js` `qty`). A percentage is one of the
    /// position, or of the buying power without a position.
    private func readSize(_ text: String) -> Result<FieldInput, TicketInputProblem> {
        let localizer = environment.localizer
        func problem(_ key: String) -> Result<FieldInput, TicketInputProblem> {
            .failure(TicketInputProblem(text: localizer.string(key)))
        }
        let mode = draft.sizeMode
        guard !text.isEmpty else { return problem(mode == .shares ? "ticket.size.enterQuantity" : "ticket.size.enterAmount") }
        let cleaned = text.lowercased()
        guard let match = cleaned.wholeMatch(of: #/\+?(\$?)([\d.,]+) ?([km]?)(%?)/#),
              let digits = Self.number(String(match.2)),
              match.1.isEmpty || match.4.isEmpty else {
            return problem("ticket.size.unreadable")
        }
        let scale = match.3 == "k" ? 1_000.0 : match.3 == "m" ? 1_000_000.0 : 1
        let typed = digits * scale
        let entry = metrics.price > 0 ? metrics.price : lastPrice
        let stop = draft.hasBracket ? draft.bracketStopPrice : nil
        let held = abs(environment.heldQuantity)

        func converted(_ value: Double, from source: OrderSizeMode) -> Double? {
            OrderPriceGrid.convertSize(from: source, to: mode, value: value, entryPrice: entry, stopPrice: stop)
        }
        var note = ""
        let value: Double?
        if !match.4.isEmpty {
            let share = KeelFormat.percent(digits, decimals: digits == digits.rounded() ? 0 : 1, signed: false)
            if held > 0 {
                value = converted((Double(held) * typed / 100).rounded(.down), from: .shares)
                let key = held == 1 ? "ticket.size.shareOfOne" : "ticket.size.shareOfPosition"
                note = localizer.format(key, share, KeelFormat.quantity(held))
            } else if environment.account.buyingPower > 0, !environment.account.missing.contains(.buyingPower) {
                value = converted(environment.account.buyingPower * typed / 100, from: .dollars)
                note = localizer.format("ticket.size.shareOfBuyingPower", share)
            } else {
                return problem("ticket.size.noBase")
            }
        } else if !match.1.isEmpty, mode == .shares {
            value = converted(typed, from: .dollars)
            note = localizer.format("ticket.size.dollarsAt", KeelFormat.usd(typed), environment.phrases.price(entry ?? 0))
        } else {
            value = typed
            if scale > 1 {
                note = mode == .shares
                    ? localizer.format("ticket.size.shares", KeelFormat.integer(Int(min(typed, 1e12))))
                    : KeelFormat.usd(typed)
            }
        }
        guard let value, value.isFinite else {
            return problem(mode == .riskDollars ? "ticket.size.needsEntryAndStop" : "ticket.size.noPrice")
        }
        if mode == .shares {
            let whole = value.rounded(.down)
            // In a change a number with decimals is a price in the wrong field: 534.10 is no order for 534 shares (`PRF-orders-2`).
            guard !isModifying || whole == value || !match.4.isEmpty || !match.1.isEmpty else { return problem(draft.isCombo ? "ticket.size.wholeContracts" : "ticket.change.wholeShares") }
            guard whole >= 1 else { return problem("ticket.size.belowOne") }
            guard whole <= 1_000_000_000 else { return problem("ticket.size.unreadable") }
            if note.isEmpty, whole != value { note = localizer.format("ticket.size.roundedDown", KeelFormat.integer(Int(whole))) }
            return .success(FieldInput(value: whole, note: note))
        }
        let cents = (value * 100).rounded() / 100
        guard cents > 0 else { return problem("ticket.size.amountNotPositive") }
        return .success(FieldInput(value: cents, note: note))
    }

    /// Reads `10`, `9:45`, `3:45 PM`, `3p`. An hour under 8 without a.m. or p.m. is in the afternoon.
    static func minute(ofClockText text: String) -> Int? {
        let cleaned = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard let match = cleaned.wholeMatch(of: #/(\d{1,2})(?::(\d{2}))? ?(am|pm|a|p)?/#),
              var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        guard minute < 60 else { return nil }
        if let half = match.3 {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half.hasPrefix("p") ? 12 : 0)
        } else if hour < 8 {
            hour += 12
        }
        guard hour < 24 else { return nil }
        return hour * 60 + minute
    }

    /// Writes a value that was read, stepped or dragged into the draft.
    mutating func write(_ value: Double?, to field: OrderTicketField) {
        edit { draft in
            switch field {
            case .size:
                guard let value else { return }
                switch draft.sizeMode {
                case .shares: draft.quantity = Int(value)
                case .dollars: draft.dollarAmount = value
                case .riskDollars: draft.riskDollars = value
                }
            case .limitPrice: draft.limitPrice = value
            case .stopPrice: draft.stopPrice = value
            case .triggerPrice: draft.triggerPrice = value
            case .trailing:
                guard let value else { return }
                draft.trailing = TrailingDistance(mode: draft.trailing?.mode ?? .amount, value: value)
            case .initialStop: draft.initialStop = value
            case .limitOffset: draft.limitOffset = value
            case .offset: draft.offsetValue = value
            case .priceCap: draft.priceCap = value
            case .bracketStop: draft.bracketStopPrice = value
            case .bracketTarget: draft.bracketTargetPrice = value
            case .goodAfterTime:
                let clock = value.map { KeelFormat.timeOfDay(minute: Int($0)) }
                // The field was left as it was: its day stays.
                if let old = draft.goodAfterTime.flatMap(TypedTime.dated), old.clock == clock { break }
                draft.goodAfterTime = clock
            case .displaySize: draft.displaySize = value.map { Int($0) }
            case .adjustTrigger, .adjustStop:
                let current = draft.adjustableStop
                let next = OneTimeStopAdjustment(
                    triggerPrice: field == .adjustTrigger ? value : current?.triggerPrice,
                    adjustedStopPrice: field == .adjustStop ? value : current?.adjustedStopPrice
                )
                draft.adjustableStop = next.triggerPrice == nil && next.adjustedStopPrice == nil ? nil : next
            }
        }
    }
}

// MARK: - Changing a Working Order

extension OrderTicketViewModel {
    /// A working order as a draft, with only the prices its type uses.
    public static func draft(for order: Order) -> OrderDraft {
        let type = order.menuEntryId
        var trailing: TrailingDistance?
        if type?.entry.group == .trailing {
            if let percent = order.trailingPercent, percent > 0 {
                trailing = .percent(percent)
            } else if let amount = order.auxPrice, amount > 0 {
                trailing = .amount(amount)
            }
        }
        var offset: Double?
        var offsetMode = OrderOffsetMode.amount
        if type?.entry.fields.contains(.pegOffset) == true {
            if type == .relative, let percent = order.percentOffset, percent > 0 {
                offset = percent
                offsetMode = .percent
            } else {
                offset = abs(order.auxPrice ?? 0)
            }
        }
        var draft = OrderDraft(
            id: "modify-\(order.id)",
            contract: order.contract,
            comboLegs: order.comboLegs,
            comboName: order.strategyName,
            side: order.side,
            orderType: order.orderType,
            quantity: order.totalQuantity.wholeShares,
            riskDollars: nil,
            limitPrice: order.relevantLimitPrice,
            stopPrice: order.relevantStopPrice,
            triggerPrice: order.relevantTriggerPrice,
            trailing: trailing,
            initialStop: order.relevantTrailStopPrice,
            limitOffset: order.limitPriceOffset.map(abs),
            offsetValue: offset,
            offsetMode: offsetMode,
            priceCap: order.relevantPriceCap,
            tif: order.tif,
            goodTillDate: order.goodTillDate,
            tradingHours: order.effectiveTradingHoursChoice,
            algoStrategy: order.algoStrategy,
            adaptivePriority: order.algoParams["adaptivePriority"].flatMap(AdaptivePriority.init(rawValue:)),
            conditions: order.conditionsCancelOrder ? [] : order.conditions,
            cancelCondition: order.conditionsCancelOrder ? order.conditions.first : nil,
            goodAfterTime: order.goodAfterTime,
            displaySize: order.displaySize,
            adjustableStop: OneTimeStopAdjustment(of: order),
            isTouched: true
        )
        if order.conditionsCancelOrder { draft.furtherCancelConditions = Array(order.conditions.dropFirst()) }
        return draft
    }

    /// The change of a working order was dropped or came back: its fields hold that change and nothing else.
    public mutating func write(_ change: BrokerOrderPatch?) {
        guard isModifying else { return }
        _ = clear()
        if let change { take(change) }
    }

    /// Takes a change that was written elsewhere, so that `patch` is that change again.
    mutating func take(_ patch: BrokerOrderPatch) {
        guard isModifying else { return }
        edit { draft in
            draft.quantity = patch.quantity ?? draft.quantity
            draft.limitPrice = patch.limitPrice ?? draft.limitPrice
            draft.stopPrice = patch.stopPrice ?? draft.stopPrice
            draft.triggerPrice = patch.triggerPrice ?? draft.triggerPrice
            draft.trailing = patch.trailing ?? draft.trailing
            draft.initialStop = patch.initialStop ?? draft.initialStop
            draft.limitOffset = patch.limitPriceOffset ?? draft.limitOffset
            draft.offsetValue = patch.offsetValue ?? draft.offsetValue
            draft.offsetMode = patch.offsetMode ?? draft.offsetMode
            draft.priceCap = patch.removesPriceCap ? nil : patch.priceCap ?? draft.priceCap
            draft.tif = patch.tif ?? draft.tif
            draft.goodTillDate = patch.goodTillDate ?? draft.goodTillDate
        }
        goodTillDate = Self.orderDay(in: &draft, phrases: environment.phrases)
    }

    /// The fields that differ from the working order. Empty when nothing was changed.
    public var patch: BrokerOrderPatch {
        var patch = BrokerOrderPatch()
        guard let old = originalDraft else { return patch }
        func changed(_ new: Double?, _ old: Double?) -> Double? {
            guard let new, abs(new - (old ?? 0)) > 1e-9 || old == nil else { return nil }
            return new
        }
        if draft.quantity != old.quantity { patch.quantity = draft.quantity }
        patch.limitPrice = changed(draft.limitPrice, old.limitPrice)
        patch.stopPrice = changed(draft.stopPrice, old.stopPrice)
        patch.triggerPrice = changed(draft.triggerPrice, old.triggerPrice)
        if draft.trailing != old.trailing { patch.trailing = draft.trailing }
        patch.initialStop = changed(draft.initialStop, old.initialStop)
        patch.limitPriceOffset = changed(draft.limitOffset, old.limitOffset)
        patch.offsetValue = changed(draft.offsetValue, old.offsetValue)
        if draft.offsetMode != old.offsetMode { patch.offsetMode = draft.offsetMode }
        patch.priceCap = changed(draft.priceCap, old.priceCap)
        patch.removesPriceCap = old.priceCap != nil && draft.priceCap == nil
        if draft.tif != old.tif { patch.tif = draft.tif }
        if draft.goodTillDate != old.goodTillDate, draft.tif == .gtd { patch.goodTillDate = draft.goodTillDate }
        return patch
    }

    /// The same differences as rows: what it is, what it is now, what it becomes.
    public var changes: [OrderChangeRow] {
        guard let old = originalDraft else { return [] }
        let localizer = environment.localizer
        let phrases = environment.phrases
        let patch = patch
        var rows: [OrderChangeRow] = []
        func add(_ id: String, _ before: String, _ after: String) {
            rows.append(OrderChangeRow(id: id, label: localizer.string("ticket.change.\(id)"), before: before, after: after))
        }
        func addPrice(_ id: String, _ before: Double?, _ after: Double?) {
            guard let after else { return }
            add(id, before.map(phrases.price) ?? KeelFormat.emDash, phrases.price(after))
        }
        addPrice("limitPrice", old.limitPrice, patch.limitPrice)
        addPrice("stopPrice", old.stopPrice, patch.stopPrice)
        addPrice("triggerPrice", old.triggerPrice, patch.triggerPrice)
        if patch.removesPriceCap {
            add("priceCap", old.priceCap.map(phrases.price) ?? KeelFormat.emDash, localizer.string("ticket.change.none"))
        } else {
            addPrice("priceCap", old.priceCap, patch.priceCap)
        }
        if let trailing = patch.trailing {
            add("trailing", phrases.distance(old.trailing), phrases.distance(trailing))
        }
        addPrice("initialStop", old.initialStop, patch.initialStop)
        addPrice("limitOffset", old.limitOffset, patch.limitPriceOffset)
        if patch.offsetValue != nil || patch.offsetMode != nil {
            add(
                "offset",
                phrases.distance(TrailingDistance(mode: old.offsetMode, value: old.offsetValue ?? 0)),
                phrases.distance(TrailingDistance(mode: draft.offsetMode, value: draft.offsetValue ?? 0))
            )
        }
        if let quantity = patch.quantity {
            add("quantity", KeelFormat.integer(old.quantity), KeelFormat.integer(quantity))
        }
        if let tif = patch.tif {
            add("tif", old.tif.rawValue, tif.rawValue)
        }
        if let date = patch.goodTillDate {
            add("goodTillDate", old.goodTillDate.map(phrases.dayText) ?? KeelFormat.emDash, phrases.dayText(date))
        }
        return rows
    }
}
