import Foundation

/// Clock, quote, and schedule context for formatting plain-English order sentences and review rows (`ORDER-WINDOW-TYPES.md` §4).
public struct OrderDescriptionContext: Sendable, Hashable, Codable {
    public let quote: Quote?
    public let now: Date
    public let schedule: SessionSchedule?
    public let comboName: String?

    public init(
        quote: Quote? = nil,
        now: Date,
        schedule: SessionSchedule? = nil,
        comboName: String? = nil
    ) {
        self.quote = quote
        self.now = now
        self.schedule = schedule
        self.comboName = comboName
    }
}

/// Resolved opening or closing auction date and time for `MKT+OPG`, `LMT+OPG`, `MOC`, and `LOC`.
public struct OrderAuctionTiming: Sendable, Hashable, Codable {
    public let kind: OrderAuctionKind
    public let tradeDate: TradeDate
    public let timeLabel: String
    public let dayLabel: String
    public let isToday: Bool
    public let clauseWords: String

    public init(
        kind: OrderAuctionKind,
        tradeDate: TradeDate,
        timeLabel: String,
        dayLabel: String,
        isToday: Bool,
        clauseWords: String
    ) {
        self.kind = kind
        self.tradeDate = tradeDate
        self.timeLabel = timeLabel
        self.dayLabel = dayLabel
        self.isToday = isToday
        self.clauseWords = clauseWords
    }
}

/// Label-value detail row inserted beneath the review sentence for specific order types (`ORDER-WINDOW-TYPES.md` §3 & §4.2).
public struct ReviewDetailRow: Sendable, Hashable, Codable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Review warning item (`W1`–`W10` plus short-sale, large-size, outside-hours, close-cancel, and LIVE warnings; `ORDER-WINDOW-TYPES.md` §4.3 & §12).
public struct ReviewWarning: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let text: String
    /// True when the review sheet requires the trader to tick this warning's checkbox before `Confirm` can arm.
    public let mustTick: Bool
    /// True when this entry represents a hard block (such as an untradable index) rather than an acknowledgable warning.
    public let isBlocking: Bool

    public init(
        id: String,
        text: String,
        mustTick: Bool,
        isBlocking: Bool = false
    ) {
        self.id = id
        self.text = text
        self.mustTick = mustTick
        self.isBlocking = isBlocking
    }
}

/// Optional account, portfolio, and close-cancellation context when computing review warnings.
public struct ReviewWarningContext: Sendable, Hashable, Codable {
    public let accountNetLiquidation: Double?
    public let accountMode: AccountMode
    public let ordersCancelledByClose: [Order]
    public let priceIncrementRule: PriceIncrementRule?
    /// The moment of the review. An order that works already has none: its `Good after` has done its part.
    public let now: Date?
    /// The hours of the symbol at the broker, when they are known: they tell whether it is a weekend.
    public let schedule: SessionSchedule?

    public init(
        accountNetLiquidation: Double? = nil,
        accountMode: AccountMode = .paper,
        ordersCancelledByClose: [Order] = [],
        priceIncrementRule: PriceIncrementRule? = nil,
        now: Date? = nil,
        schedule: SessionSchedule? = nil
    ) {
        self.accountNetLiquidation = accountNetLiquidation
        self.accountMode = accountMode
        self.ordersCancelledByClose = ordersCancelledByClose
        self.priceIncrementRule = priceIncrementRule
        self.now = now
        self.schedule = schedule
    }
}

/// Full plain-English description of an order for tables, gallery tiles, Peek panels, notifications, and review sheets.
public struct OrderDescription: Sendable, Hashable, Codable {
    public let title: String
    public let detail: String
    public let chip: String
    public let tileFootLabel: String
    public let sentence: String
    public let distancePercent: Double
    public let distanceText: String
    public let state: String
    public let stateNote: String
    public let hoursChoice: TradingHoursChoice
    public let hoursMark: String
    public let hoursText: String

    public init(
        title: String,
        detail: String,
        chip: String,
        tileFootLabel: String,
        sentence: String,
        distancePercent: Double,
        distanceText: String,
        state: String,
        stateNote: String,
        hoursChoice: TradingHoursChoice,
        hoursMark: String,
        hoursText: String
    ) {
        self.title = title
        self.detail = detail
        self.chip = chip
        self.tileFootLabel = tileFootLabel
        self.sentence = sentence
        self.distancePercent = distancePercent
        self.distanceText = distanceText
        self.state = state
        self.stateNote = stateNote
        self.hoursChoice = hoursChoice
        self.hoursMark = hoursMark
        self.hoursText = hoursText
    }
}

/// Review confirmation arming state machine enforcing the mandatory 0.6 s delay and must-tick warning checkboxes (`FEATURE-SPEC.md` §8, `TICKET.md`).
public struct ReviewArmingState: Sendable, Hashable, Codable {
    /// Mandatory 0.6-second (600 ms) review arming delay before `Confirm` becomes active.
    public static let requiredArmingDelaySeconds: Double = 0.6
    public static let requiredArmingDuration: Duration = .milliseconds(600)

    public enum PreviewPhase: String, Sendable, Hashable, Codable {
        case asking
        case ready
        case refused
    }

    public var warnings: [ReviewWarning]
    public var tickedWarningIds: Set<String>
    public var elapsedSeconds: Double
    public var previewPhase: PreviewPhase
    public var refusalText: String?
    public var problems: [String]
    public var isSending: Bool
    public var tradingBlockedReason: String?

    public init(
        warnings: [ReviewWarning],
        tickedWarningIds: Set<String> = [],
        elapsedSeconds: Double = 0.0,
        previewPhase: PreviewPhase = .ready,
        refusalText: String? = nil,
        problems: [String] = [],
        isSending: Bool = false,
        tradingBlockedReason: String? = nil
    ) {
        self.warnings = warnings
        self.tickedWarningIds = tickedWarningIds
        self.elapsedSeconds = (elapsedSeconds.isFinite && elapsedSeconds >= 0) ? elapsedSeconds : 0.0
        self.previewPhase = previewPhase
        self.refusalText = refusalText
        self.problems = problems
        self.isSending = isSending
        self.tradingBlockedReason = tradingBlockedReason
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            warnings: try container.decode([ReviewWarning].self, forKey: .warnings),
            tickedWarningIds: try container.decodeIfPresent(Set<String>.self, forKey: .tickedWarningIds) ?? [],
            elapsedSeconds: try container.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0.0,
            previewPhase: try container.decodeIfPresent(PreviewPhase.self, forKey: .previewPhase) ?? .ready,
            refusalText: try container.decodeIfPresent(String.self, forKey: .refusalText),
            problems: try container.decodeIfPresent([String].self, forKey: .problems) ?? [],
            isSending: try container.decodeIfPresent(Bool.self, forKey: .isSending) ?? false,
            tradingBlockedReason: try container.decodeIfPresent(String.self, forKey: .tradingBlockedReason)
        )
    }

    public var hasWaitedArmingDelay: Bool {
        elapsedSeconds.isFinite && elapsedSeconds + 1e-9 >= Self.requiredArmingDelaySeconds
    }

    public var allRequiredWarningsTicked: Bool {
        warnings.allSatisfy { !$0.mustTick || tickedWarningIds.contains($0.id) }
    }

    public var hasBlockingWarning: Bool {
        warnings.contains(where: \.isBlocking)
    }

    /// True only when trading is permitted, preview succeeded, no problems or blocks remain, 0.6 s has elapsed, and every `mustTick` warning is ticked.
    public var isArmed: Bool {
        !isSending
            && tradingBlockedReason == nil
            && refusalText == nil
            && previewPhase == .ready
            && problems.isEmpty
            && !hasBlockingWarning
            && hasWaitedArmingDelay
            && allRequiredWarningsTicked
    }

    /// Verbatim status line shown next to Cancel / Confirm (`core.js` `arm`).
    public var statusReason: String {
        if isSending {
            return "Sending\u{2026}"
        }
        if let tradingBlockedReason {
            return tradingBlockedReason
        }
        if let refusalText {
            return refusalText
        }
        if let firstBlock = warnings.first(where: \.isBlocking) {
            return firstBlock.text
        }
        if let firstProblem = problems.first {
            return firstProblem
        }
        if previewPhase == .asking {
            return "Waiting for the IB preview\u{2026}"
        }
        if previewPhase == .refused {
            return refusalText ?? "IBKR did not accept this order."
        }
        if !hasWaitedArmingDelay {
            return "Confirm arms in a moment\u{2026}"
        }
        if !allRequiredWarningsTicked {
            return "Tick each warning to confirm."
        }
        return "Nothing is sent until you confirm."
    }

    public mutating func toggleTick(warningId: String) {
        guard warnings.contains(where: { $0.id == warningId && $0.mustTick }) else { return }
        if tickedWarningIds.contains(warningId) {
            tickedWarningIds.remove(warningId)
        } else {
            tickedWarningIds.insert(warningId)
        }
    }

    public mutating func advanceTime(by seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        if !elapsedSeconds.isFinite || elapsedSeconds < 0 {
            elapsedSeconds = 0.0
        }
        elapsedSeconds += seconds
    }

    /// Sleeps for the 0.6 s review arming delay on `clock` and returns an updated copy with `elapsedSeconds >= 0.6`.
    public func armedAfterDelay(using clock: any KeelClock) async throws -> ReviewArmingState {
        try await clock.sleep(for: Self.requiredArmingDuration)
        var copy = self
        copy.elapsedSeconds = max(copy.elapsedSeconds, Self.requiredArmingDelaySeconds)
        return copy
    }
}

/// Plain-English order sentence generator, review detail rows, and `W1`–`W10` warning engine (`ORDER-WINDOW-TYPES.md` §4 & §12).
public enum OrderDescriber: Sendable {
    public static let closingAuctionCutoffWarning =
        "IBKR must pass it on before the exchange’s closing-auction cut-off: Nasdaq 3:55 PM ET; NYSE 3:50 PM ET, which IBKR passes on at 3:45 PM ET. On a half day the cut-off is earlier; the IB preview checks it."
    public static let anyHourWarning =
        "Can fill at any hour, weekends too, when few trade and spreads are wide."
    public static let outsideRegularHoursWarning =
        "Can fill outside regular hours, when prices jump and spreads are wide."
    public static let liveAccountWarning =
        "LIVE account: this order trades real money."
    public static let optionDefaultTriggerWarning =
        "Option stops trigger on the bid and ask (double bid/ask), IBKR’s default for options."

    // MARK: - Required Public Entry Points (`PLAN.md` T03)

    /// Formats the canonical plain-English order sentence for a domain `Order` (`ORDER-WINDOW-TYPES.md` §4.1 & §12).
    public static func sentence(
        _ order: Order,
        context: OrderDescriptionContext
    ) -> String {
        describe(order, context: context).sentence
    }

    /// Formats the canonical plain-English order sentence for an `OrderDraft` (`ORDER-WINDOW-TYPES.md` §4.1 & §12).
    public static func sentence(
        _ draft: OrderDraft,
        context: OrderDescriptionContext
    ) -> String {
        describe(draft, context: context).sentence
    }

    /// Computes review-sheet warnings (`W1`–`W10` and short-sale/index checks) for a domain `Order` (`PLAN.md` T03).
    public static func warnings(
        _ order: Order,
        quoteAtReview: Quote?,
        position: Position? = nil
    ) -> [ReviewWarning] {
        warnings(order, quoteAtReview: quoteAtReview, position: position, context: .init())
    }

    /// Computes review-sheet warnings (`W1`–`W10` and short-sale/index checks) for an `OrderDraft` (`PLAN.md` T03).
    public static func warnings(
        _ draft: OrderDraft,
        quoteAtReview: Quote?,
        position: Position? = nil
    ) -> [ReviewWarning] {
        warnings(draft, quoteAtReview: quoteAtReview, position: position, context: .init())
    }

    // MARK: - Extended Warnings, Descriptions, and Review Rows

    /// Extended review-warning evaluator for `Order` accepting account net liquidation, `PAPER`/`LIVE` mode, and close-cancellation orders.
    public static func warnings(
        _ order: Order,
        quoteAtReview: Quote?,
        position: Position?,
        context: ReviewWarningContext
    ) -> [ReviewWarning] {
        evaluateWarnings(
             descriptorInput(from: order, quote: quoteAtReview, comboName: nil),
            quoteAtReview: quoteAtReview,
            position: position,
            isClosingPosition: false,
            context: context
        )
    }

    /// Extended review-warning evaluator for `OrderDraft` accepting account net liquidation, `PAPER`/`LIVE` mode, and close-cancellation orders.
    public static func warnings(
        _ draft: OrderDraft,
        quoteAtReview: Quote?,
        position: Position?,
        context: ReviewWarningContext
    ) -> [ReviewWarning] {
        let warnings = evaluateWarnings(
            descriptorInput(from: draft, quote: quoteAtReview, rule: context.priceIncrementRule),
            quoteAtReview: quoteAtReview,
            position: position,
            isClosingPosition: draft.isClosingPosition,
            context: context
        )
        let held = position?.contract.id == draft.contract.id ? position?.quantity ?? 0 : 0
        guard let text = TicketCalculator.reenteringBracketText(of: draft, units: draft.quantity, held: held) else { return warnings }
        return [ReviewWarning(id: "reenter", text: text, mustTick: true)] + warnings
    }

    /// Produces the full `OrderDescription` (`title`, `detail`, `chip`, `tileFootLabel`, `sentence`, `distanceText`, `state`, `stateNote`) for `order`.
    public static func describe(
        _ order: Order,
        context: OrderDescriptionContext
    ) -> OrderDescription {
        buildDescription(
            descriptorInput(from: order, quote: context.quote, comboName: context.comboName ?? order.strategyName),
            context: context
        )
    }

    /// Produces the full `OrderDescription` for `draft`.
    public static func describe(
        _ draft: OrderDraft,
        context: OrderDescriptionContext
    ) -> OrderDescription {
        buildDescription(
            descriptorInput(from: draft, quote: context.quote, rule: nil),
            context: context
        )
    }

    /// Builds the type-specific label–value detail rows placed beneath the review sentence (`ORDER-WINDOW-TYPES.md` §3 & §4.2).
    public static func reviewRows(
        _ draft: OrderDraft,
        context: OrderDescriptionContext,
        rule: PriceIncrementRule? = nil
    ) -> [ReviewDetailRow] {
        buildReviewRows(
            descriptorInput(from: draft, quote: context.quote, rule: rule),
            context: context,
            rule: rule
        )
    }

    /// Builds the type-specific label–value detail rows placed beneath the review sentence for `order`.
    public static func reviewRows(
        _ order: Order,
        context: OrderDescriptionContext,
        rule: PriceIncrementRule? = nil
    ) -> [ReviewDetailRow] {
        buildReviewRows(
            descriptorInput(from: order, quote: context.quote, comboName: context.comboName ?? order.strategyName),
            context: context,
            rule: rule
        )
    }

    /// Resolves the opening or closing auction date, time, and clause words for `entryId` at `now` (`ORDER-WINDOW-TYPES.md` §2.2, §4.1).
    public static func auctionTiming(
        for entryId: OrderMenuEntryId,
        now: Date,
        schedule: SessionSchedule = .usEquities
    ) -> OrderAuctionTiming? {
        guard let auctionKind = entryId.entry.auctionKind else { return nil }
        let wall = EasternWallTime(date: now)
        let calDay = wall.calendarDate
        let minute = wall.minuteOfDay

        switch auctionKind {
        case .opening:
            let openMinToday = schedule.regularOpenMinute(on: calDay) ?? 570
            let isSameDay = schedule.isTradingDay(calDay) && minute < openMinToday
            let targetDate = isSameDay ? calDay : schedule.nextTradingDay(after: calDay)
            let openMin = schedule.regularOpenMinute(on: targetDate) ?? 570
            let timeStr = KeelFormat.timeOfDay(minute: openMin)
            let dayStr = targetDate.label(relativeToYear: calDay.year)
            return OrderAuctionTiming(
                kind: .opening,
                tradeDate: targetDate,
                timeLabel: timeStr,
                dayLabel: dayStr,
                isToday: isSameDay,
                clauseWords: "in the opening auction at \(timeStr) ET on \(dayStr)"
            )
        case .closing:
            let closeMinToday = schedule.regularCloseMinute(on: calDay) ?? 960
            let isSameDay = schedule.isTradingDay(calDay) && minute < closeMinToday
            let targetDate = isSameDay ? calDay : schedule.nextTradingDay(after: calDay)
            let closeMin = schedule.regularCloseMinute(on: targetDate) ?? 960
            let timeStr = KeelFormat.timeOfDay(minute: closeMin)
            let dayStr = targetDate.label(relativeToYear: calDay.year)
            let clause = isSameDay
                ? "in today’s closing auction at \(timeStr) ET"
                : "in the closing auction at \(timeStr) ET on \(dayStr)"
            return OrderAuctionTiming(
                kind: .closing,
                tradeDate: targetDate,
                timeLabel: timeStr,
                dayLabel: dayStr,
                isToday: isSameDay,
                clauseWords: clause
            )
        }
    }

    // MARK: - Internal Normalized Input & Formatting

    private struct DescriptorInput {
        let contract: Contract
        let comboLegs: [ComboOrderLeg]
        let comboName: String?
        let side: OrderSide
        let orderType: String
        let menuEntryId: OrderMenuEntryId?
        let quantity: Decimal
        let filledQuantity: Decimal
        let limitPrice: Double?
        let stopPrice: Double?
        let triggerPrice: Double?
        let trailing: TrailingDistance?
        let initialStop: Double?
        let limitOffset: Double?
        let offsetValue: Double?
        let offsetMode: OrderOffsetMode
        let priceCap: Double?
        let tif: TimeInForce
        let goodTillDate: String?
        let tradingHours: TradingHoursChoice
        /// Extended hours were chosen, and the order fills in regular ones only.
        let ignoredHoursText: String?
        let algoStrategy: String?
        let adaptivePriority: String?
        let conditions: [OrderConditionSpec]
        let conditionsCancelOrder: Bool
        let goodAfterTime: String?
        let displaySize: Int?
        let adjustment: OneTimeStopAdjustment?
        let status: IBOrderStatus
        let whyHeld: String?
        let priceCapSentence: String?
        let rejectReason: String?
        let levels: OrderLevels
        /// Not sent yet.
        var isDraft = false

        var isOption: Bool { contract.kind == .option }
    }

    private static func descriptorInput(
        from draft: OrderDraft,
        quote: Quote?,
        rule: PriceIncrementRule?
    ) -> DescriptorInput {
        let levels = TicketCalculator.levels(for: draft, quote: quote, rule: rule)
        let resolvedQty = draft.resolvedUnitCount(levels: levels)
        let (activeConds, cancelFlag) = draft.allConditions
        return DescriptorInput(
            contract: draft.contract,
            comboLegs: draft.comboLegs,
            comboName: draft.comboName,
            side: draft.side,
            orderType: draft.orderType,
            menuEntryId: draft.menuEntryId,
            quantity: Decimal(resolvedQty),
            filledQuantity: 0,
            limitPrice: draft.limitPrice,
            stopPrice: draft.stopPrice,
            triggerPrice: draft.triggerPrice,
            trailing: draft.trailing,
            initialStop: levels.start ?? draft.initialStop,
            limitOffset: draft.limitOffset.map(abs),
            offsetValue: draft.offsetValue.map(abs),
            offsetMode: draft.offsetMode,
            priceCap: draft.priceCap,
            tif: draft.tif,
            goodTillDate: draft.goodTillDate,
            tradingHours: draft.fillingHours,
            ignoredHoursText: draft.ignoredHoursText,
            algoStrategy: draft.algoStrategy,
            adaptivePriority: draft.adaptivePriority?.rawValue,
            conditions: activeConds,
            conditionsCancelOrder: cancelFlag,
            goodAfterTime: draft.goodAfterTime,
            displaySize: draft.displaySize,
            adjustment: draft.adjustableStop,
            status: !activeConds.isEmpty ? .preSubmitted : .submitted,
            whyHeld: nil,
            priceCapSentence: nil,
            rejectReason: nil,
            levels: levels,
            isDraft: true
        )
    }

    private static func descriptorInput(
        from order: Order,
        quote: Quote?,
        comboName: String?
    ) -> DescriptorInput {
        let entryId = order.menuEntryId
        let hours = OrderValidator.inferTradingHours(of: order).choice

        let limitPrice: Double? = order.relevantLimitPrice
        let priceCap: Double? = order.relevantPriceCap
        let stopPrice: Double? = order.relevantStopPrice
        let triggerPrice: Double? = order.relevantTriggerPrice
        let relevantTrailStop: Double? = order.relevantTrailStopPrice

        let trailing: TrailingDistance?
        if entryId?.entry.group == .trailing {
            if let pct = order.trailingPercent, pct > 0 {
                trailing = .percent(pct)
            } else if let amt = order.auxPrice, amt > 0 {
                trailing = .amount(amt)
            } else {
                trailing = nil
            }
        } else {
            trailing = nil
        }

        let offsetValue: Double?
        let offsetMode: OrderOffsetMode
        if entryId == .relative {
            if let pctOff = order.percentOffset, pctOff > 0 {
                offsetValue = pctOff
                offsetMode = .percent
            } else {
                offsetValue = order.auxPrice.map(abs) ?? 0.0
                offsetMode = .amount
            }
        } else if entryId == .snapToMidpoint || entryId == .snapToMarket {
            offsetValue = order.auxPrice.map(abs) ?? 0.0
            offsetMode = .amount
        } else {
            offsetValue = nil
            offsetMode = .amount
        }

        let syntheticDraft = OrderDraft(
            contract: order.contract,
            comboLegs: order.comboLegs,
            comboName: comboName,
            side: order.side,
            orderType: order.orderType,
            quantity: order.totalQuantity.wholeShares,
            limitPrice: limitPrice,
            stopPrice: stopPrice,
            triggerPrice: triggerPrice,
            trailing: trailing,
            initialStop: relevantTrailStop,
            limitOffset: order.limitPriceOffset.map(abs),
            offsetValue: offsetValue,
            offsetMode: offsetMode,
            priceCap: priceCap,
            tif: order.tif,
            goodTillDate: order.goodTillDate,
            tradingHours: hours,
            algoStrategy: order.algoStrategy,
            adaptivePriority: order.algoParams["adaptivePriority"].flatMap(AdaptivePriority.init(rawValue:)),
            conditions: order.conditionsCancelOrder ? [] : order.conditions,
            cancelCondition: order.conditionsCancelOrder ? order.conditions.first : nil,
            goodAfterTime: order.goodAfterTime,
            displaySize: order.displaySize
        )
        let levels = TicketCalculator.levels(for: syntheticDraft, quote: quote, rule: nil)

        return DescriptorInput(
            contract: order.contract,
            comboLegs: order.comboLegs,
            comboName: comboName,
            side: order.side,
            orderType: order.orderType,
            menuEntryId: entryId,
            quantity: order.totalQuantity,
            filledQuantity: order.filledQuantity,
            limitPrice: limitPrice,
            stopPrice: stopPrice,
            triggerPrice: triggerPrice,
            trailing: trailing,
            initialStop: relevantTrailStop ?? levels.start,
            limitOffset: order.limitPriceOffset.map(abs),
            offsetValue: offsetValue,
            offsetMode: offsetMode,
            priceCap: priceCap,
            tif: order.tif,
            goodTillDate: order.goodTillDate,
            tradingHours: hours.filling(order.orderType),
            ignoredHoursText: HoursSentences.ignoredExtendedHours(of: order.orderType, chosen: hours),
            algoStrategy: order.algoStrategy,
            adaptivePriority: order.algoParams["adaptivePriority"],
            conditions: order.conditions,
            conditionsCancelOrder: order.conditionsCancelOrder,
            goodAfterTime: order.goodAfterTime,
            displaySize: order.displaySize,
            adjustment: OneTimeStopAdjustment(of: order),
            status: order.status,
            whyHeld: order.whyHeld,
            priceCapSentence: order.priceCapSentence,
            rejectReason: order.rejectReason,
            levels: levels
        )
    }

    /// Whether an order in `status` still has a session before it. One that works is not put off to the next day when its hours are over, and
    /// one that is finished has none.
    public static func waitsForItsHours(_ status: IBOrderStatus) -> Bool { !status.isTerminal && status != .submitted }

    private static func hoursClause(
        of input: DescriptorInput, in hours: TradingHoursChoice, context: OrderDescriptionContext, schedule: SessionSchedule
    ) -> String {
        guard input.isDraft || waitsForItsHours(input.status) else {
            return HoursSentences.reviewHoursClause(
                choice: hours, tif: input.tif, tradeDate: schedule.tradeDate(at: context.now), schedule: schedule
            )
        }
        return HoursSentences.reviewHoursClause(choice: hours, tif: input.tif, workingFrom: context.now, schedule: schedule)
    }

    /// The side and the type of an order: the same at every moment.
    private static func title(of input: DescriptorInput) -> String {
        let what = input.comboLegs.isEmpty
            ? formatTitleWhat(input)
            : "\(input.contract.symbol) \(input.comboName ?? "combination")"
        return "\(input.side.label) \(what)"
    }

    private static func buildDescription(
        _ input: DescriptorInput,
        context: OrderDescriptionContext
    ) -> OrderDescription {
        let schedule = context.schedule ?? SessionSchedule.schedule(for: input.contract)
        let tradeDate = schedule.tradeDate(at: context.now)
        let goodTillDay = input.goodTillDate.map { TradeDate.words(for: $0, relativeToYear: tradeDate.year) }
        let buy = input.side == .buy
        let sideWord = input.side.label

        if !input.comboLegs.isEmpty {
            let legWords = "\(input.comboLegs.count) \(input.comboLegs.count == 1 ? "leg" : "legs")"
            let priceWords: String
            if input.orderType == "MKT" {
                priceWords = "market"
            } else {
                let netVal = input.limitPrice ?? 0.0
                let netWord = buy ? "debit" : "credit"
                priceWords = "net \(netWord) \(KeelFormat.priceDistance(abs(netVal)))"
            }
            let hoursClause = hoursClause(of: input, in: .regular, context: context, schedule: schedule)
            let title = title(of: input)
            let detail = "\(legWords) \u{00B7} \(priceWords)"
            // Only a day order ends where the hours end; every other time in force is named.
            let lifetime = input.tif == .day ? "" : "\(tifWords(for: input.tif, until: goodTillDay)), "
            let sentence = "\(title), \(legWords), \(priceWords), \(lifetime)\(hoursClause)"
            return OrderDescription(
                title: title,
                detail: detail,
                chip: input.orderType == "MKT" ? "BAG MKT" : "BAG LMT",
                tileFootLabel: priceWords,
                sentence: sentence,
                distancePercent: 0,
                distanceText: "",
                state: input.status.displayLabel,
                stateNote: input.status.displayLabel,
                hoursChoice: .regular,
                hoursMark: "",
                hoursText: TradingHoursChoice.regular.label
            )
        }

        let entryId = input.menuEntryId
        let what = formatWhatClause(input, quote: context.quote)
        let title = title(of: input)

        // Instrument label: stocks use symbol; options use "NVDA Dec 11 185 Call(s)" in sentence and "NVDA Dec 11 185 C" in detail (`ORDER-WINDOW-TYPES.md` §4.1 & §12).
        let sentenceInstrument: String
        let detailInstrument: String
        if let opt = input.contract.option {
            let plural = input.quantity == 1 ? "" : "s"
            sentenceInstrument = "\(input.contract.symbol) \(opt.shortExpiryLabel) \(opt.strikeInFull) \(opt.right.label)\(plural)"
            detailInstrument = input.contract.displayLabel
        } else {
            sentenceInstrument = input.contract.symbol
            detailInstrument = input.contract.symbol
        }

        // Time-in-force and hours clause (or opening/closing auction clause).
        let tifAndHoursClause: String
        if let entryId, let auction = auctionTiming(for: entryId, now: context.now, schedule: schedule) {
            tifAndHoursClause = auction.clauseWords
        } else {
            let tifWords: String
            if input.tif == .gtd, let gtd = goodTillDay, !gtd.isEmpty {
                tifWords = "good till \(gtd)"
            } else {
                tifWords = Self.tifWords(for: input.tif)
            }
            let hoursClause = hoursClause(of: input, in: input.tradingHours, context: context, schedule: schedule)
            tifAndHoursClause = "\(tifWords), \(hoursClause)"
        }

        let algoClause: String?
        if let algo = input.algoStrategy, !algo.isEmpty {
            let prio: String
            if let explicitPrio = input.adaptivePriority, !explicitPrio.isEmpty {
                prio = explicitPrio
            } else {
                prio = "Normal"
            }
            algoClause = (algo == "Adaptive") ? "IB Adaptive (\(prio))" : algo
        } else {
            algoClause = nil
        }

        let conditionDescriptions = input.conditions.map { formatCondition($0, isCancel: input.conditionsCancelOrder) }
        let conditionClause: String?
        if !conditionDescriptions.isEmpty {
            let prefix = input.conditionsCancelOrder ? "cancel if " : "only if "
            conditionClause = prefix + joined(conditionDescriptions, input.conditions)
        } else {
            conditionClause = nil
        }

        var sentenceParts = [
            "\(sideWord) \(KeelFormat.quantity(input.quantity)) \(sentenceInstrument)",
            what,
            tifAndHoursClause
        ]
        let onlyParts = [
            input.goodAfterTime.flatMap { $0.isEmpty ? nil : "not before \($0) ET" },
            input.displaySize.flatMap { $0 > 0 ? "showing only \(KeelFormat.integer($0))" : nil },
            input.adjustment?.complete.map {
                adjustmentWords(
                    input.menuEntryId, stop: KeelFormat.price($0.stop, isOption: input.isOption),
                    trigger: KeelFormat.price($0.trigger, isOption: input.isOption)
                )
            }
        ].compactMap(\.self)
        sentenceParts += onlyParts
        if let algoClause { sentenceParts.append(algoClause) }
        if let conditionClause { sentenceParts.append(conditionClause) }
        let fullSentence = sentenceParts.joined(separator: ", ")

        let gtdSuffix: String
        if input.tif == .gtd, let gtd = goodTillDay, !gtd.isEmpty {
            gtdSuffix = " \(gtd)"
        } else {
            gtdSuffix = ""
        }
        var detailParts = ["\(KeelFormat.quantity(input.quantity)) \(detailInstrument)", "\(input.tif.rawValue)\(gtdSuffix)"]
        if !input.tradingHours.badgeMark.isEmpty {
            detailParts.append(input.tradingHours.reviewWords)
        }
        detailParts += onlyParts
        if let algoClause { detailParts.append(algoClause) }
        if let conditionClause { detailParts.append(conditionClause) }
        let detail = detailParts.joined(separator: " \u{00B7} ")

        // Distance from last price (stock/ETF orders only; option levels are premiums, §12 M3).
        let levelForDistance = primaryTriggerOrLimitLevel(input)
        let distancePct: Double
        let distanceText: String
        if input.contract.kind == .option {
            distancePct = 0.0
            distanceText = ""
        } else if let last = context.quote?.last, last > 0 {
            if let lvl = levelForDistance {
                distancePct = TicketCalculator.round2(((lvl / last) - 1.0) * 100.0)
                if abs(distancePct) < 0.05 {
                    distanceText = "at the market"
                } else {
                    distanceText = "\(KeelFormat.decimal(abs(distancePct), decimals: 1))% \(distancePct < 0 ? "below" : "above") the market"
                }
            } else {
                distancePct = 0.0
                distanceText = "at the market"
            }
        } else {
            distancePct = 0.0
            distanceText = ""
        }

        // State & stateNote (`FEATURE-SPEC.md` §2 partial fills, `IB-INTERFACES.md` §2.2 short locate).
        let isPartiallyFilled = input.filledQuantity > 0 && input.filledQuantity < input.quantity
        let isCancelling = input.status == .pendingCancel || input.status == .preCancelled
        let isShortLocateHeld = input.status.isWorking
            && (input.whyHeld?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().contains("locate") == true)
        let isChildHeld = input.status.isWorking
            && OrderWaitingReason.hasChildHold(input.whyHeld)
        let hasExplicitWhyHeld = !(input.whyHeld?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let activeSession = schedule.session(at: context.now)
        let requiresRegularSession = (input.tradingHours == .regular)
            || (entryId?.entry.isRegularHoursOnly == true)
        let waitingSessionChoice: TradingHoursChoice?
        if input.status == .preSubmitted && !hasExplicitWhyHeld {
            if requiresRegularSession && activeSession != .regular {
                waitingSessionChoice = .regular
            } else if !requiresRegularSession && !input.tradingHours.covers(activeSession) {
                waitingSessionChoice = input.tradingHours
            } else {
                waitingSessionChoice = nil
            }
        } else {
            waitingSessionChoice = nil
        }
        let goodAfter = input.goodAfterTime.flatMap { TypedTime.moment(of: $0, now: context.now) }.flatMap { $0 > context.now ? input.goodAfterTime : nil }
        let waitsForTime = goodAfter != nil && input.filledQuantity == 0
        let stateLabel: String
        if isPartiallyFilled && input.status.isWorking && !isCancelling {
            stateLabel = "Partial \(KeelFormat.quantity(input.filledQuantity)) / \(KeelFormat.quantity(input.quantity))"
        } else if input.status == .submitted, input.tif == .day, waitsForTime {
            // Its time is still to come, whatever its status says.
            stateLabel = IBOrderStatus.preSubmitted.displayLabel
        } else {
            stateLabel = input.status.displayLabel
        }
        let waitPrice = input.stopPrice ?? input.triggerPrice ?? input.initialStop
        let stateNote: String
        if input.status == .inactive {
            let reason: String
            if let reject = input.rejectReason, !reject.isEmpty {
                reason = reject
            } else {
                reason = "IBKR gave no reason"
            }
            stateNote = "Rejected by IBKR: \(reason)."
        } else if isCancelling {
            stateNote = "Cancelling: may still fill"
        } else if isShortLocateHeld {
            stateNote = "Held: IBKR is locating shares to borrow"
        } else if let cap = input.priceCapSentence {
            stateNote = cap
        } else if isChildHeld {
            stateNote = "Waits for the entry to fill"
        } else if isPartiallyFilled && input.status.isTerminal {
            stateNote = "\(KeelFormat.quantity(input.filledQuantity)) of \(KeelFormat.quantity(input.quantity)) filled"
        } else if isPartiallyFilled && input.status.isWorking {
            stateNote = stateLabel
        } else if input.status == .preSubmitted && !conditionDescriptions.isEmpty && !input.conditionsCancelOrder {
            // A condition that cancels the order does not hold it: the sentence says "cancel if", and below stands what holds it.
            stateNote = "Held at IB until \(joined(conditionDescriptions, input.conditions))" + (goodAfter.map { " and \($0) ET" } ?? "")
        } else if waitsForTime, input.status == .preSubmitted || (input.status == .submitted && input.tif == .day), let goodAfter {
            stateNote = "Waits until \(goodAfter) ET"
        } else if let waitingSessionChoice {
            stateNote = "Waits for \(schedule.nextOpenPhrase(for: waitingSessionChoice, from: context.now))"
        } else if input.status == .preSubmitted, let waitPrice {
            stateNote = "Working \u{00B7} held at IB until \(KeelFormat.price(waitPrice, isOption: input.isOption)) trades"
        } else {
            stateNote = stateLabel
        }

        // Chip & tile foot label (`ORDER-WINDOW-TYPES.md` §12 M3).
        let baseChip = entryId?.entry.chip ?? input.orderType
        let chipPrice: Double?
        switch entryId {
        case .midPrice, .relative, .snapToMidpoint, .snapToMarket, .market, .marketToLimit, .marketOnOpen, .marketOnClose:
            chipPrice = nil
        case .marketIfTouched:
            chipPrice = input.triggerPrice
        case .stop:
            chipPrice = input.stopPrice
        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            chipPrice = input.initialStop
        default:
            chipPrice = input.limitPrice
        }
        let chip = chipPrice.map { "\(baseChip) \(KeelFormat.price($0, isOption: input.isOption))" } ?? baseChip
        let tileFoot = formatTileFootLabel(input)

        return OrderDescription(
            title: title,
            detail: detail,
            chip: chip,
            tileFootLabel: tileFoot,
            sentence: fullSentence,
            distancePercent: distancePct,
            distanceText: distanceText,
            state: stateLabel,
            stateNote: stateNote,
            hoursChoice: input.tradingHours,
            hoursMark: input.tradingHours.badgeMark,
            hoursText: input.tradingHours.label
        )
    }

    private static func formatWhatClause(_ input: DescriptorInput, quote: Quote?) -> String {
        let buy = input.side == .buy
        guard let entryId = input.menuEntryId else {
            if let px = input.limitPrice ?? input.stopPrice {
                return "\(input.orderType.lowercased()) \(KeelFormat.price(px, isOption: input.isOption))"
            }
            return input.orderType.lowercased()
        }

        let capClause: String
        if let cap = input.priceCap, cap > 0 {
            capClause = ", at \(buy ? "most" : "least") \(KeelFormat.price(cap, isOption: input.isOption))"
        } else {
            capClause = ""
        }

        switch entryId {
        case .limit:
            return "limit \(KeelFormat.price(input.limitPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .market:
            return "market"
        case .marketToLimit:
            return "market to limit"
        case .midPrice:
            return "at the midpoint\(capClause)"
        case .stop:
            return "stop \(KeelFormat.price(input.stopPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .stopLimit:
            return "stop \(KeelFormat.price(input.stopPrice ?? 0, isOption: input.isOption)), then limit \(KeelFormat.price(input.limitPrice ?? 0, isOption: input.isOption))"
        case .trailingStop:
            let tr = formatTrailingDistance(input.trailing)
            let nowSuffix = input.initialStop.map { " (now \(KeelFormat.price($0, isOption: input.isOption)))" } ?? ""
            return "trailing stop \(tr) behind\(nowSuffix)"
        case .trailingStopLimit:
            let tr = formatTrailingDistance(input.trailing)
            let nowSuffix = input.initialStop.map { " (now \(KeelFormat.price($0, isOption: input.isOption)))" } ?? ""
            return "trailing stop \(tr) behind\(nowSuffix), then limit \(KeelFormat.priceDistance(input.limitOffset ?? 0)) past the stop"
        case .trailingMarketIfTouched:
            let tr = formatTrailingDistance(input.trailing)
            let nowSuffix = input.initialStop.map { " (trigger now \(KeelFormat.price($0, isOption: input.isOption)))" } ?? ""
            return "trailing market if touched \(tr)\(nowSuffix)"
        case .marketIfTouched:
            return "market if touched \(KeelFormat.price(input.triggerPrice ?? 0, isOption: input.isOption))"
        case .limitIfTouched:
            return "limit if touched \(KeelFormat.price(input.triggerPrice ?? 0, isOption: input.isOption)), then limit \(KeelFormat.price(input.limitPrice ?? 0, isOption: input.isOption))"
        case .marketOnOpen:
            return "market on open"
        case .limitOnOpen:
            return "limit on open \(KeelFormat.price(input.limitPrice ?? 0, isOption: input.isOption))"
        case .marketOnClose:
            return "market on close"
        case .limitOnClose:
            return "limit on close \(KeelFormat.price(input.limitPrice ?? 0, isOption: input.isOption))"
        case .relative:
            let offText = formatOffset(value: input.offsetValue, mode: input.offsetMode, allowPercent: true)
            let op = buy ? "bid +" : "ask \(KeelFormat.minusSign)"
            return "relative, the \(op) \(offText)\(capClause)"
        case .snapToMidpoint:
            // Section 12: zero offset is omitted ("snap to midpoint", never "− 0.00").
            let off = input.offsetValue ?? 0.0
            if off > 1e-9 {
                let sign = buy ? KeelFormat.minusSign : "+"
                return "snap to midpoint \(sign) \(KeelFormat.priceDistance(off))"
            }
            return "snap to midpoint"
        case .snapToMarket:
            let off = input.offsetValue ?? 0.0
            let anchor = buy ? "ask" : "bid"
            if off > 1e-9 {
                let sign = buy ? KeelFormat.minusSign : "+"
                return "snap to market, the \(anchor) \(sign) \(KeelFormat.priceDistance(off))"
            }
            return "snap to market, the \(anchor)"
        }
    }

    private static func formatTitleWhat(_ input: DescriptorInput) -> String {
        guard let entryId = input.menuEntryId else {
            return input.orderType
        }
        switch entryId {
        case .limit:
            return "limit \(KeelFormat.price(input.limitPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .market:
            return "market"
        case .stop:
            return "stop \(KeelFormat.price(input.stopPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .stopLimit:
            return "stop limit \(KeelFormat.price(input.limitPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .trailingStop:
            return "trailing stop \(formatTrailingDistance(input.trailing))"
        default:
            return formatWhatClause(input, quote: nil)
        }
    }

    private static func formatTileFootLabel(_ input: DescriptorInput) -> String {
        guard let entryId = input.menuEntryId else { return input.orderType }
        switch entryId {
        case .stop, .stopLimit, .trailingStop, .trailingStopLimit:
            let lvl = input.stopPrice ?? input.initialStop ?? input.levels.referencePrice
            return "Stop \(KeelFormat.price(lvl, isOption: input.isOption))"
        case .marketIfTouched, .limitIfTouched, .trailingMarketIfTouched:
            let lvl = input.triggerPrice ?? input.initialStop ?? input.levels.referencePrice
            return "Trigger \(KeelFormat.price(lvl, isOption: input.isOption))"
        case .relative:
            let off = formatOffset(value: input.offsetValue, mode: input.offsetMode, allowPercent: true)
            return "Relative \u{00B7} \(input.side == .buy ? "bid +" : "ask \(KeelFormat.minusSign)") \(off)"
        case .marketOnClose:
            return "At the close"
        case .limitOnClose:
            return "Limit on close \(KeelFormat.price(input.limitPrice ?? 0, isOption: input.isOption))"
        case .marketOnOpen, .limitOnOpen:
            return "At the open"
        case .midPrice:
            return "Midpoint"
        case .snapToMidpoint:
            return "Snap to midpoint"
        case .snapToMarket:
            return "Snap to market"
        case .limit:
            return "Limit \(KeelFormat.price(input.limitPrice ?? input.levels.referencePrice, isOption: input.isOption))"
        case .market, .marketToLimit:
            return entryId.entry.label
        }
    }

    private static func buildReviewRows(
        _ input: DescriptorInput,
        context: OrderDescriptionContext,
        rule: PriceIncrementRule?
    ) -> [ReviewDetailRow] {
        guard input.comboLegs.isEmpty,
              let entryId = input.menuEntryId,
              entryId != .limit,
              entryId != .market else {
            return []
        }

        let entry = entryId.entry
        let schedule = context.schedule ?? SessionSchedule.schedule(for: input.contract)
        let isOpt = input.contract.kind == .option
        let buy = input.side == .buy
        let q = context.quote
        let levels = input.levels

        var rows: [ReviewDetailRow] = []
        func addRow(_ label: String, _ value: String) {
            rows.append(ReviewDetailRow(label: label, value: value))
        }

        func awayFromLast(_ price: Double) -> String? {
            guard let last = q?.last, last > 0 else {
                return nil
            }
            let diff = price - last
            let pct = abs(diff / last) * 100.0
            let dir = diff >= 0 ? "above" : "below"
            return "\(KeelFormat.decimal(pct, decimals: 1)) % \(dir) the last price (\(KeelFormat.price(last, isOption: isOpt)))"
        }

        func priceWithDistance(_ price: Double) -> String {
            if let away = awayFromLast(price) {
                return "\(KeelFormat.price(price, isOption: isOpt)), \(away)"
            }
            return KeelFormat.price(price, isOption: isOpt)
        }

        let triggerDefaultText = isOpt
            ? "Double bid/ask (IBKR default for options)"
            : "Last (IBKR default for stocks)"
        let capText = levels.cap.map { KeelFormat.price($0, isOption: isOpt) } ?? "None"
        let trailText = formatTrailingDistance(input.trailing)

        switch entryId {
        case .limit, .market:
            break
        case .marketToLimit:
            let near = buy ? (q?.ask ?? levels.referencePrice) : (q?.bid ?? levels.referencePrice)
            addRow("Now", "about \(KeelFormat.price(near, isOption: isOpt)) (\(buy ? "the ask" : "the bid"))")
            addRow("Then", "what does not fill at once waits as a limit at its first price")
        case .midPrice:
            if let mid = levels.midpoint {
                addRow("Now", "midpoint \(KeelFormat.decimal(mid, decimals: midpointDecimals(mid)))")
            }
            addRow("Price cap", capText)
        case .stop:
            let stp = levels.stop ?? input.stopPrice ?? 0
            addRow("Stop", priceWithDistance(stp))
            addRow("Then", "a market order")
            addRow("Triggers on", triggerDefaultText)
        case .stopLimit:
            let stp = levels.stop ?? input.stopPrice ?? 0
            let lmt = levels.limit ?? input.limitPrice ?? 0
            addRow("Stop", priceWithDistance(stp))
            addRow("Then", "a limit order at \(KeelFormat.price(lmt, isOption: isOpt))")
            addRow("Triggers on", triggerDefaultText)
        case .trailingStop, .trailingStopLimit:
            let stp = levels.start ?? input.initialStop ?? 0
            addRow("Stop now", "\(KeelFormat.price(stp, isOption: isOpt)), \(trailText) behind")
            addRow("Moves", buy ? "down with the price, never up" : "up with the price, never down")
            if entryId == .trailingStop {
                addRow("Then", "a market order")
            } else {
                let lmtOff = input.limitOffset ?? 0
                let lmtNow = levels.limit ?? (stp + (buy ? lmtOff : -lmtOff))
                addRow("Then", "a limit order \(KeelFormat.priceDistance(lmtOff)) past the stop (\(KeelFormat.price(lmtNow, isOption: isOpt)) now)")
            }
        case .trailingMarketIfTouched:
            let trg = levels.start ?? input.initialStop ?? 0
            let dir: String
            if let last = q?.last {
                dir = trg > last ? "above" : "below"
            } else {
                dir = buy ? "below" : "above"
            }
            addRow("Trigger now", "\(KeelFormat.price(trg, isOption: isOpt)), \(trailText) \(dir)")
            addRow("Moves", buy ? "up with the price, never down" : "down with the price, never up")
            addRow("Then", "a market order")
        case .marketIfTouched:
            let trg = levels.trigger ?? input.triggerPrice ?? 0
            addRow("Trigger", priceWithDistance(trg))
            addRow("Then", "a market order")
        case .limitIfTouched:
            let trg = levels.trigger ?? input.triggerPrice ?? 0
            let lmt = levels.limit ?? input.limitPrice ?? 0
            addRow("Trigger", KeelFormat.price(trg, isOption: isOpt))
            addRow("Then", "a limit order at \(KeelFormat.price(lmt, isOption: isOpt))")
        case .marketOnOpen, .limitOnOpen:
            if let au = auctionTiming(for: entryId, now: context.now, schedule: schedule) {
                addRow("Auction", "opening, \(au.timeLabel) ET, \(au.dayLabel.replacingOccurrences(of: ",", with: ""))")
            }
            if entryId == .limitOnOpen, let lmt = input.limitPrice {
                addRow("Limit", KeelFormat.price(lmt, isOption: isOpt))
            }
        case .marketOnClose, .limitOnClose:
            if let au = auctionTiming(for: entryId, now: context.now, schedule: schedule) {
                let dayPart = au.isToday ? "today" : au.dayLabel.replacingOccurrences(of: ",", with: "")
                addRow("Auction", "closing, \(au.timeLabel) ET \(dayPart)")
            }
            if entryId == .limitOnClose, let lmt = input.limitPrice {
                addRow("Limit", KeelFormat.price(lmt, isOption: isOpt))
            }
        case .relative:
            let offText = (input.offsetMode == .percent)
                ? "\(KeelFormat.decimal(input.offsetValue ?? 0, decimals: 2)) %"
                : KeelFormat.priceDistance(input.offsetValue ?? 0)
            if let peg = levels.peg, let base = levels.base {
                let stepNote: String
                if input.offsetMode != .percent,
                   abs(abs(peg - base) - (input.offsetValue ?? 0)) > 1e-9 {
                    stepNote = ", on the \(KeelFormat.priceDistance(levels.priceIncrement)) price step"
                } else {
                    stepNote = ""
                }
                addRow(
                    "Now",
                    "\(KeelFormat.price(peg, isOption: isOpt)) (\(buy ? "bid" : "ask") \(KeelFormat.price(base, isOption: isOpt)) \(buy ? "+" : KeelFormat.minusSign) \(offText)\(stepNote))"
                )
            }
            addRow("Moves", "with the \(buy ? "bid" : "ask")")
            addRow("Price cap", capText)
        case .snapToMidpoint, .snapToMarket:
            if let peg = levels.peg {
                addRow("Set at", "about \(KeelFormat.price(peg, isOption: isOpt)) when IB receives it, then it does not move")
            }
        }

        if isOpt && (entryId == .trailingStop || entryId == .trailingStopLimit || entryId == .marketIfTouched || entryId == .limitIfTouched) {
            addRow("Triggers on", triggerDefaultText)
        }
        if entry.evidence == .paper {
            // Section 3 & W7: undocumented paper-accepted types carry "Checked by" row (no extra warning checkbox).
            addRow("Checked by", OrderMenu.reviewCheckedByPaperValue)
        }
        return rows
    }

    private static func evaluateWarnings(
        _ input: DescriptorInput,
        quoteAtReview: Quote?,
        position: Position?,
        isClosingPosition: Bool,
        context: ReviewWarningContext
    ) -> [ReviewWarning] {
        var out: [ReviewWarning] = []
        let isIndex = !input.contract.isTradable
        let isOpt = input.contract.kind == .option
        let buy = input.side == .buy

        if isIndex {
            out.append(
                ReviewWarning(
                    id: "index",
                    text: OrderValidator.indexNotTradableReason,
                    mustTick: false,
                    isBlocking: true
                )
            )
            return out
        }

        // W1: Market order (non-OPG; Market on Open uses W2 instead).
        if input.menuEntryId == .market {
            out.append(
                ReviewWarning(
                    id: "W1",
                    text: TicketCalculator.marketOrderNotice,
                    mustTick: true
                )
            )
        }

        // Outside regular hours warning (stocks/ETFs, and options with an extended session).
        if input.tradingHours != .regular && (!isOpt || input.contract.sessionSchedule().hasExtendedSessions) {
            let schedule = context.schedule ?? input.contract.sessionSchedule()
            let isAnyHour = input.tradingHours.reachesEarlyVenue
                && (input.tif == .gtc || context.now.map { schedule.session(at: $0) == .weekend } == true)
            out.append(
                ReviewWarning(
                    id: "hours",
                    text: isAnyHour ? anyHourWarning : outsideRegularHoursWarning,
                    mustTick: false
                )
            )
        }

        if let ignored = input.ignoredHoursText, !isOpt || input.contract.sessionSchedule().hasExtendedSessions {
            out.append(ReviewWarning(id: "hours", text: ignored, mustTick: false))
        }

        // Closing position cancels working orders on that position.
        if isClosingPosition {
            for working in context.ordersCancelledByClose
            where working.contract.id == input.contract.id && working.status.isWorking && working.remainingQuantity > 0 {
                out.append(
                    ReviewWarning(
                        id: "cancel-\(working.id)",
                        text: "Closing cancels your \(title(of: descriptorInput(from: working, quote: quoteAtReview, comboName: nil))) \u{00D7} \(KeelFormat.quantity(working.remainingQuantity)) on \(working.contract.displayLabel).",
                        mustTick: true
                    )
                )
            }
        }

        // Short sale / short option assignment warning (`ORDER-WINDOW-TYPES.md` §12).
        let held = (position?.contract.id == input.contract.id) ? (position?.quantity ?? 0) : 0
        if !buy && !isClosingPosition && input.comboLegs.isEmpty && input.quantity > max(0, held) {
            let excess = input.quantity - max(0, held)
            let text: String
            if isOpt, let opt = input.contract.option {
                let contractLabel = "\(input.contract.symbol) \(opt.shortExpiryLabel) \(opt.strikeLabel) \(opt.right.label)"
                text = held > 0
                    ? "Sells \(KeelFormat.quantity(excess)) more than you hold: that part opens a short option position, and IBKR may assign you."
                    : held < 0
                        ? addsToShortText(held: held, contract: input.contract)
                        : "You hold no \(contractLabel): this opens a short option position, and IBKR may assign you."
            } else {
                text = held > 0
                    ? "Sells \(KeelFormat.quantity(excess)) more than you hold: that part is a short sale."
                    : held < 0
                        ? addsToShortText(held: held, contract: input.contract)
                        : "You hold no \(input.contract.symbol): this is a short sale."
            }
            out.append(ReviewWarning(id: "short", text: text, mustTick: true))
        }

        // IBKR takes no part of a share over its interface: an order that takes every whole one leaves the rest.
        if input.comboLegs.isEmpty, !isOpt, buy ? held < 0 : held > 0, input.quantity == Decimal(abs(held.wholeShares)),
           let text = remainderText(of: held) {
            out.append(ReviewWarning(id: "W12", text: text, mustTick: false))
        }

        // `Good after` with a time that is over holds nothing back.
        if input.comboLegs.isEmpty, let now = context.now, let time = input.goodAfterTime, !TypedTime.namesDay(time) {
            if isOver(goodAfterTime: time, at: now) {
                out.append(ReviewWarning(id: "W11", text: "\(time) ET has passed today: IBKR works this order at once.", mustTick: true))
            } else if input.tif == .day, endsBefore(goodAfterTime: time, hours: input.tradingHours, of: input.contract, at: now) {
                out.append(ReviewWarning(id: "W11", text: dayEndsText(time), mustTick: true))
            }
        }

        if input.comboLegs.isEmpty, input.menuEntryId == .limit, let limit = input.limitPrice,
           let text = TicketCalculator.throughTheMarketText(side: input.side, limit: limit, quote: quoteAtReview) {
            // Far beyond it, somebody has typed another number than the one meant (`REH-O25`).
            out.append(ReviewWarning(
                id: "through", text: text,
                mustTick: TicketCalculator.isFarThroughTheMarket(side: input.side, limit: limit, quote: quoteAtReview)
            ))
        }

        // Large order (> 25% of net liquidation).
        if let netLiq = context.accountNetLiquidation, netLiq > 0 {
            let notional = Double(input.quantity) * Double(input.contract.multiplier) * abs(input.levels.referencePrice)
            let pct = (notional / netLiq) * 100.0
            if pct > 25.0 {
                out.append(
                    ReviewWarning(
                        id: "size",
                        text: "Large order: \(KeelFormat.decimal(pct, decimals: 1))% of net liquidation.",
                        mustTick: true
                    )
                )
            }
        }

        // LIVE account warning.
        if context.accountMode == .live {
            out.append(ReviewWarning(id: "live", text: liveAccountWarning, mustTick: true))
        }

        // W2–W10 menu type warnings (`ORDER-WINDOW-TYPES.md` §4.3).
        // Note: W7 is the grey "Checked by" review row in `reviewRows(_:context:)` and adds no warning line (§3 & §4.3).
        if let entryId = input.menuEntryId {
            let entry = entryId.entry

            if entryId == .marketOnOpen {
                out.append(
                    ReviewWarning(
                        id: "W2",
                        text: "Market on Open: it fills at the opening price, whatever it is.",
                        mustTick: true
                    )
                )
            } else if entryId == .marketOnClose {
                out.append(
                    ReviewWarning(
                        id: "W2",
                        text: "Market on Close: it fills at the closing price, whatever it is.",
                        mustTick: true
                    )
                )
            }

            if entryId == .marketToLimit {
                out.append(
                    ReviewWarning(
                        id: "W3",
                        text: "Market to limit: the part that does not fill at once waits as a limit at its first price.",
                        mustTick: false
                    )
                )
            }

            if (entryId == .marketIfTouched || entryId == .limitIfTouched),
               let trg = input.triggerPrice,
               trg > 0,
               let last = quoteAtReview?.last,
               last > 0,
               (buy ? trg >= last : trg <= last) {
                let kindWord = (entryId == .marketIfTouched) ? "market" : "limit"
                out.append(
                    ReviewWarning(
                        id: "W4",
                        text: "The trigger \(KeelFormat.price(trg, isOption: isOpt)) is already reached (last \(KeelFormat.price(last, isOption: isOpt))): this becomes a \(kindWord) order at once.",
                        mustTick: entryId == .marketIfTouched
                    )
                )
            }

            if entryId == .stopLimit || entryId == .limitIfTouched {
                let anchor = (entryId == .limitIfTouched) ? input.triggerPrice : input.stopPrice
                if let lmt = input.limitPrice, lmt > 0,
                   let anchor, anchor > 0,
                   (buy ? lmt < anchor : lmt > anchor) {
                    let anchorName = (entryId == .limitIfTouched) ? "trigger" : "stop"
                    let dir = buy ? "under" : "above"
                    // A stop is met by a price that goes away from the limit, a touched trigger by one that comes nearer to it.
                    let way = entryId == .stopLimit ? "comes back to" : buy ? "falls further, to" : "rises further, to"
                    out.append(
                        ReviewWarning(
                            id: "W5",
                            text: "The limit \(KeelFormat.price(lmt, isOption: isOpt)) is \(dir) the \(anchorName) \(KeelFormat.price(anchor, isOption: isOpt)): after the trigger it fills only if the price \(way) \(KeelFormat.price(lmt, isOption: isOpt)).",
                            mustTick: false
                        )
                    )
                }
            }

            if entryId == .marketOnClose || entryId == .limitOnClose {
                out.append(ReviewWarning(id: "W6", text: closingAuctionCutoffWarning, mustTick: false))
            }

            if (entryId == .midPrice || entryId == .relative),
               let cap = input.priceCap,
               cap > 0,
               let quoteAtReview {
                let benchmark: Double?
                let benchmarkWords: String
                let benchmarkDecimals: Int
                if entryId == .relative {
                    benchmark = buy ? quoteAtReview.bid : quoteAtReview.ask
                    benchmarkWords = buy ? "the bid" : "the ask"
                    benchmarkDecimals = KeelFormat.priceDecimals(benchmark, isOption: isOpt)
                } else {
                    benchmarkDecimals = midpointDecimals(quoteAtReview.midpoint)
                    benchmark = quoteAtReview.midpoint.map { OrderPriceGrid.cleanDecimal($0, decimals: benchmarkDecimals) }
                    benchmarkWords = "the midpoint"
                }
                if let benchmark, benchmark > 0, (buy ? cap < benchmark : cap > benchmark) {
                    let sideDir = buy ? "under" : "above"
                    let moveVerb = buy ? "falls" : "rises"
                    out.append(
                        ReviewWarning(
                            id: "W8",
                            text: "The price cap \(KeelFormat.price(cap, isOption: isOpt)) is \(sideDir) \(benchmarkWords) (\(KeelFormat.decimal(benchmark, decimals: benchmarkDecimals))): it waits until \(benchmarkWords) \(moveVerb) to it.",
                            mustTick: false
                        )
                    )
                }
            }

            if isOpt && entry.optionTriggerNote != nil {
                out.append(ReviewWarning(id: "W9", text: optionDefaultTriggerWarning, mustTick: false))
            }

            if !isOpt && input.tradingHours == .extended && entry.hasExtendedHoursUnrecordedNote {
                out.append(
                    ReviewWarning(
                        id: "W10",
                        text: "No IB answer is on record for \(entry.phrase) outside regular hours. The IB preview checks it.",
                        mustTick: false
                    )
                )
            }
        }

        return out
    }

    /// `0.0371 shares stay. IBKR sells them only in its own apps.`, for a holding that is not made of whole shares.
    public static func remainderText(of held: Decimal) -> String? {
        let rest = KeelFormat.quantity(held.shareFraction)
        guard rest != "0" else { return nil }
        return "\(rest) shares stay. IBKR sells them only in its own apps."
    }

    /// `You hold 0.5 NVDA. IBKR sells less than one share only in its own apps.`: why a holding of less than one share cannot be closed.
    public static func lessThanOneShareText(held: Decimal, contract: Contract) -> String? {
        guard held != 0, held.wholeShares == 0 else { return nil }
        return "You hold \(KeelFormat.quantity(abs(held))) \(shortName(of: contract)). IBKR sells less than one share only in its own apps."
    }

    /// What selling more of something that is sold short already does.
    static func addsToShortText(held: Decimal, contract: Contract) -> String {
        let count = KeelFormat.quantity(abs(held))
        guard contract.option != nil else {
            return "You are short \(count) \(contract.symbol) already: this adds to the short position."
        }
        return "You are short \(count) \(shortName(of: contract)) already: this adds to it, and IBKR may assign you."
    }

    /// `NVDA`, or `NVDA Dec 11 185 Call`.
    static func shortName(of contract: Contract) -> String {
        guard let option = contract.option else { return contract.symbol }
        return "\(contract.symbol) \(option.shortExpiryLabel) \(option.strikeLabel) \(option.right.label)"
    }

    /// Whether a time of day (`"3:45 PM"`) lies behind `now` in the trade date that runs.
    static func isOver(goodAfterTime raw: String, at now: Date) -> Bool {
        TypedTime.moment(of: raw, now: now).map { $0 <= now } ?? false
    }

    /// Whether a Day order has ended when the time comes that it waits for: at 2 PM, one that is to work after 9:30 PM.
    static func endsBefore(goodAfterTime raw: String, hours: TradingHoursChoice, of contract: Contract, at now: Date) -> Bool {
        guard let start = TypedTime.moment(of: raw, now: now), start > now else { return false }
        let schedule = SessionSchedule.schedule(for: contract)
        var day = schedule.tradeDate(at: now)
        var end = day.easternDate(minuteOfDay: hours.closingMinute(on: day, schedule: schedule))
        // Placed after the last session of its hours, it is an order for the next day.
        if end <= now {
            day = schedule.nextTradingDay(after: day)
            end = day.easternDate(minuteOfDay: hours.closingMinute(on: day, schedule: schedule))
        }
        return start >= end
    }

    private static func dayEndsText(_ time: String) -> String {
        "A Day order ends before \(time) ET: choose GTC to let it wait that long."
    }

    /// The auction that an order takes part in; `nil` for every other order.
    public static func auctionTiming(of draft: OrderDraft, schedule: SessionSchedule, now: Date) -> OrderAuctionTiming? {
        draft.menuEntryId.flatMap { auctionTiming(for: $0, now: now, schedule: schedule) }
    }

    /// When an order works: what the schedule says about its hours, and before that the time it is not to work before.
    public static func timing(of draft: OrderDraft, schedule: SessionSchedule, now: Date) -> (sentence: String, waitsForTime: Bool) {
        // Accepted at once, but it waits for the auction like the opening ones, which their time in force tells (`REH-O5`).
        if draft.fillingHours == .regular, let auction = auctionTiming(of: draft, schedule: schedule, now: now), auction.kind == .closing {
            let minute = schedule.regularCloseMinute(on: auction.tradeDate) ?? 960
            let when = schedule.relativeTimePhrase(
                fromDay: EasternWallTime(date: now).calendarDate,
                to: EasternWallTime(calendarDate: auction.tradeDate, minuteOfDay: minute), atPrefix: "at "
            )
            return ("Waits for the closing auction \(when).", true)
        }
        func status(at moment: Date) -> String { schedule.statusSentence(choice: draft.fillingHours, tif: draft.tif, now: moment) }
        let start = draft.goodAfterTime.flatMap { TypedTime.moment(of: $0, now: now) }.flatMap { $0 > now ? $0 : nil }
        // Conditions hold an order back in its hours too, each with its number (`REH-O22`).
        if !draft.conditions.isEmpty, !draft.allConditions.isCancel, let awaited = awaited(by: draft, now: now) {
            if let time = draft.goodAfterTime, start != nil, draft.tif == .day,
               endsBefore(goodAfterTime: time, hours: draft.fillingHours, of: draft.contract, at: now) {
                return (dayEndsText(time), true)
            }
            let hours = status(at: start ?? now)
            if let daily = hours.dropping(prefix: "Working now, and ") { return ("Waits for \(awaited), then \(daily)", true) }
            if let end = hours.dropping(prefix: "Working now. ") { return ("Waits for \(awaited). \(end)", true) }
            // The other sentences of its hours say that it works: nothing of that is true yet.
            return (hours.hasPrefix("Work") ? "Waits for \(awaited)." : "Waits for \(awaited). \(hours)", true)
        }
        guard let time = draft.goodAfterTime, let start else {
            return (status(at: now), false)
        }
        if draft.tif == .day, endsBefore(goodAfterTime: time, hours: draft.fillingHours, of: draft.contract, at: now) {
            return (dayEndsText(time), true)
        }
        let atStart = status(at: start)
        if let end = atStart.dropping(prefix: "Working now. ") { return ("Waits until \(time) ET. \(end)", true) }
        if let daily = atStart.dropping(prefix: "Working now, and ") { return ("Waits until \(time) ET, then \(daily)", true) }
        // Its hours are closed at that time as well: it starts with them.
        return (atStart.hasPrefix("Work") ? "Waits until \(time) ET." : atStart, true)
    }

    private static func primaryTriggerOrLimitLevel(_ input: DescriptorInput) -> Double? {
        guard let entryId = input.menuEntryId else {
            return input.limitPrice ?? input.stopPrice
        }
        switch entryId {
        case .market, .marketToLimit, .marketOnOpen, .marketOnClose, .midPrice, .relative, .snapToMidpoint, .snapToMarket:
            return nil
        case .stop:
            return input.stopPrice
        case .stopLimit:
            return input.stopPrice ?? input.limitPrice
        case .marketIfTouched, .limitIfTouched:
            return input.triggerPrice
        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            return input.initialStop
        case .limit, .limitOnOpen, .limitOnClose:
            return input.limitPrice
        }
    }

    /// The middle between bid and ask stands between two cents; below a dollar between two steps of 0.0001.
    private static func midpointDecimals(_ midpoint: Double?) -> Int {
        KeelFormat.averagePriceDecimals(midpoint) == 4 ? 4 : 3
    }

    private static func tifWords(for tif: TimeInForce, until date: String?) -> String {
        guard tif == .gtd, let date, !date.isEmpty else { return tifWords(for: tif) }
        return "good till \(date)"
    }

    private static func tifWords(for tif: TimeInForce) -> String {
        switch tif {
        case .day: return "day order"
        case .gtc: return "good till cancelled"
        case .ioc: return "immediate or cancel"
        case .fok: return "fill or kill"
        case .gtd: return "good till date"
        case .opg: return "at the open"
        }
    }

    internal static func formatTrailingDistance(_ trailing: TrailingDistance?) -> String {
        guard let trailing else { return "0.00" }
        switch trailing.mode {
        case .amount:
            return KeelFormat.priceDistance(trailing.value)
        case .percent:
            return "\(cleanCompactNumber(trailing.value)) %"
        }
    }

    internal static func formatOffset(
        value: Double?,
        mode: OrderOffsetMode,
        allowPercent: Bool
    ) -> String {
        let raw = value ?? 0.0
        if allowPercent && mode == .percent {
            return "\(cleanCompactNumber(raw)) %"
        }
        return KeelFormat.priceDistance(raw)
    }

    internal static func cleanCompactNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        let s = String(OrderPriceGrid.cleanDecimal(value, decimals: 4))
        return KeelFormat.normalizeMinus(s).replacingOccurrences(of: "-", with: KeelFormat.minusSign)
    }

    /// Each condition says how the next one is joined to it.
    private static func joined(_ words: [String], _ conditions: [OrderConditionSpec]) -> String {
        zip(words, conditions).enumerated().reduce("") { text, part in
            part.offset == 0 ? part.element.0
                : text + (conditions[part.offset - 1].conjunctionIsAnd ? " and " : " or ") + part.element.0
        }
    }

    /// Where the one-time move of a stop leads: IBKR makes a plain stop of every kind of stop.
    static func adjustmentWords(_ type: OrderMenuEntryId?, stop: String, trigger: String) -> String {
        switch type {
        case .stopLimit: "it becomes a plain stop at \(stop), without its limit, once the price reaches \(trigger)"
        case .trailingStop, .trailingStopLimit: "it becomes a fixed stop at \(stop) and stops trailing once the price reaches \(trigger)"
        default: "the stop moves to \(stop) once the price reaches \(trigger)"
        }
    }

    private static func formatCondition(_ condition: OrderConditionSpec, isCancel: Bool) -> String {
        condition.words(isCancel: isCancel)
    }
}

private extension String {
    func dropping(prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
