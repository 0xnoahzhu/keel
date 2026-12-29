import Foundation
import KeelDomain
import KeelStorage

// The one review sheet: nothing is sent without it (`FEATURE-SPEC.md` §8, `TICKET.md`, `review.js`).

// MARK: - Pieces

public enum OrderReviewKind: String, Sendable, Hashable, Codable, CaseIterable {
    case place, modify, close, combo, exercise
}

/// One line with a label: what the order type adds, or a figure of the preview.
public struct OrderReviewRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let value: String
}

/// One leg of a combination.
public struct OrderReviewLeg: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let side: OrderSide
    /// Shares the account holds already: they are not traded and have no side.
    public let isHeld: Bool
    public let sideText: String
    public let quantityText: String
    public let instrumentText: String
    public let priceText: String
}

/// A warning line. One that must be ticked has a box, and Confirm waits for it.
public struct OrderReviewWarningRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let text: String
    public let mustTick: Bool
    public let isTicked: Bool
    public let isBlocking: Bool
}

/// A margin figure of the preview before the order, its change, and after it.
public struct OrderReviewMarginRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let before: String
    public let change: String
    public let after: String
}

/// A button that repairs a refused order: it changes the trading hours and asks for the preview again.
public struct OrderReviewFix: Sendable, Hashable, Codable, Identifiable {
    public let id: TradingHoursChoice
    public let title: String
}

public struct OrderReviewPreviewSection: Sendable, Hashable, Codable {
    public let caption: String
    /// While IBKR is asked.
    public let askingText: String?
    public let marginHeads: [String]
    public let marginRows: [OrderReviewMarginRow]
    public let lines: [OrderReviewRow]
    /// Margin outside regular hours, for an order that works there.
    public let outsideHoursText: String?
    public let refusalText: String?
    public let fixes: [OrderReviewFix]
    /// The button beside a preview that got no answer.
    public let askAgainTitle: String?
    public let askAgainText: String?
    /// The button of a closing order for which no price comes (A114).
    public var enterPriceTitle: String?
    public var enterPriceText: String?
    /// A refusal without a way out.
    public let cannotSendText: String?
    public let suggestionText: String?
    public let useSuggestionTitle: String?
    /// Not while the order is on its way.
    public let isSuggestionEnabled: Bool
}

extension OrderReviewPreviewSection {
    fileprivate func offering(_ price: (title: String, text: String)?) -> OrderReviewPreviewSection {
        var section = self
        (section.enterPriceTitle, section.enterPriceText) = (price?.title, price?.text)
        return section
    }
}

public struct OrderReviewHoursSection: Sendable, Hashable, Codable {
    /// Only stocks and ETFs; an option shows the sentence of its own hours.
    public let bar: TicketCoverageBar?
    public let status: String
    /// The order does not work yet: its hours have not begun.
    public let isWaiting: Bool
}

public struct OrderReviewFooterSection: Sendable, Hashable, Codable {
    /// Why Confirm is dimmed; empty when it is not.
    public let statusText: String
    public let cancelTitle: String
    public let confirmTitle: String
    public let confirmHelp: String
    public let isConfirmEnabled: Bool
    public let isCancelEnabled: Bool
    public let isLive: Bool
}

/// What a confirmed review hands to the broker.
public enum OrderReviewSubmission: Sendable, Hashable {
    case place(BrokerOrderRequest)
    case modify(orderId: String, patch: BrokerOrderPatch)
    case exercise(OptionExerciseRequest)
}

/// Why a review cannot be opened, in the user's words.
public struct OrderReviewRefusal: Error, Sendable, Hashable {
    public let text: String

    public init(_ text: String) {
        self.text = text
    }
}

/// A combination of the strategy builder on its way to the review.
public struct ComboReviewSubject: Sendable, Hashable {
    public let draft: OrderDraft
    /// The whole strategy, with the shares it takes from the account.
    public let legs: [StrategyLeg]
    /// Profit and loss at the price of the order.
    public let summary: StrategySummary
    /// The middle of the market for one combination, per share.
    public let marketPrice: Double
    /// The price was typed for a debit and the market now pays a credit, or the other way round.
    public let isMarketOnOtherSide: Bool
    /// The builder it came from: it counts again what covers the legs when the account changes (A105).
    var builder: StrategyBuilderViewModel?

    public init(
        draft: OrderDraft, legs: [StrategyLeg], summary: StrategySummary, marketPrice: Double? = nil, isMarketOnOtherSide: Bool = false
    ) {
        self.isMarketOnOtherSide = isMarketOnOtherSide
        self.draft = draft
        self.legs = legs
        self.summary = summary
        self.marketPrice = marketPrice ?? abs(summary.comboQuote.mid) / Double(max(1, draft.quantity))
    }
}

// MARK: - Review

/// The review of one order, change, closing order, combination or exercise.
///
/// It keeps the order as it was when the sheet opened. IBKR's preview comes in through `receive(preview:)`; Confirm arms
/// 0.6 seconds after the sheet opened, when the preview is there, the trade gate is open and every warning is ticked
/// (`ReviewArmingState`). `confirm()` returns what has to be sent, and only when all of that holds.
public struct OrderReviewViewModel: Sendable, Hashable {
    enum PreviewAnswer: Sendable, Hashable {
        case asking
        case ready(OrderWhatIfPreview)
        /// The Gateway cannot preview a combination: Keel's own figures stand in.
        case estimated
        case refused(OrderPreviewRefusal)
        /// An exercise has no preview.
        case notNeeded
    }

    public let kind: OrderReviewKind
    public private(set) var environment: OrderTicketEnvironment
    /// The order of a new order, a change or a closing order.
    public private(set) var ticket: OrderTicketViewModel?
    public private(set) var combo: ComboReviewSubject?
    public private(set) var exercise: OptionExerciseRequest?
    /// What was typed in the field for the number of contracts (`ExerciseOfSome.swift`).
    var typedContracts: String?
    public private(set) var arming: ReviewArmingState
    /// The quote of now, for the list beside the chart. The order and its figures keep the one of the moment the sheet opened.
    private var liveQuote: Quote?
    private(set) var answer: PreviewAnswer = .asking
    /// IBKR has seen this order and turned it down: that is no refused preview.
    private var wasRefusedAsSent = false
    /// It was sent and came to nothing, or to nothing known: what is said about that is no preview either (A104).
    private var hasFailedAsSent = false
    /// What the limit of a closing order rests on, and whether Confirm came too late for the limit before (A87).
    private var closingPrice: ClosingPrice?
    private var hasMovedAtConfirm = false
    private var isBeyondTheMarket = false
    /// The order left Keel and the connection broke before IBKR said a word: it may work already, so it is not offered again
    /// before the lists of the next connection were read.
    public private(set) var isAnswerUnknown = false
    /// The orders that were cancelled for a closing order whose answer was lost.
    private var cancelledBeforeAnswer: [Order] = []
    /// The preview got no answer, or could not be asked for: the same question can be put again (A95).
    public private(set) var canAskAgain = false
    /// The orders that a closing order waited for have ended after it was given up: it can be reviewed anew (`PRF-orders-8`).
    private(set) var canReviewAgain = false
    /// The refusal says itself what became of the order: `This order cannot be sent.` below it would not be true.
    private var isRefusalComplete = false

    /// The quote the order was written at; the warnings compare with it.
    private(set) var quoteAtReview: Quote?
    let heldAtReview: Decimal
    /// Orders that go when a position is closed.
    private(set) var cancelledOrders: [Order]
    private let cancelledAtReview: [Order]
    /// The position or the limit has changed so that IBKR has to be asked anew: the session does it, and takes this back.
    private var mustStartAnew = false
    /// Last freshness/presence regime of the underlying stock price in an exercise review (`A180`).
    private var lastExerciseStockPriceRegime: ExerciseStockPriceFreshness.Regime = .missing
    /// Whether the active 0.6 s arming delay was triggered by a stock-price regime change, and whether repeated flips occurred before it settled (`A180`).
    private var waitingForExercisePriceChange = false
    private var isExercisePriceUnsteady = false
    /// The user's other working orders on this contract.
    private(set) var otherOrders: [Order]
    /// Orders of another program on the contract of a closing order: Keel cannot cancel them, so they go on working.
    private(set) var ordersElsewhere: [Order]
    /// A closing order for the same position is at work already.
    private(set) var hasClosingOrder: Bool
    let hasAttachedOrders: Bool
    /// Which orders are Keel's own.
    private let clientId: Int

    private init(
        kind: OrderReviewKind,
        environment: OrderTicketEnvironment,
        ticket: OrderTicketViewModel? = nil,
        combo: ComboReviewSubject? = nil,
        exercise: OptionExerciseRequest? = nil,
        cancelledOrders: [Order] = [],
        otherOrders: [Order] = [],
        ordersElsewhere: [Order] = [],
        hasClosingOrder: Bool = false,
        hasAttachedOrders: Bool = false,
        clientId: Int = 0
    ) {
        self.kind = kind
        self.environment = environment
        self.ticket = ticket
        self.combo = combo
        self.exercise = exercise
        self.quoteAtReview = environment.quote
        self.liveQuote = environment.quote
        self.heldAtReview = environment.heldQuantity
        self.cancelledOrders = cancelledOrders
        self.cancelledAtReview = cancelledOrders
        self.clientId = clientId
        self.otherOrders = otherOrders
        self.ordersElsewhere = ordersElsewhere
        self.hasClosingOrder = hasClosingOrder
        self.hasAttachedOrders = hasAttachedOrders
        self.arming = ReviewArmingState(warnings: [], previewPhase: .asking)
        if kind == .close, let ticket {
            closingPrice = ClosingPrice(side: ticket.draft.side, in: environment)
            isBeyondTheMarket = Self.isBeyondTheMarket(ticket.draft, in: environment) ?? false
        }
        restart()
    }

    /// Bid, ask and the rest below the chart of an option, as live as the head of the sheet.
    public var optionQuote: TicketOptionQuoteSection? {
        guard environment.contract.kind == .option else { return nil }
        return TicketOptionQuoteSection(of: liveQuote, contract: environment.contract, phrases: phrases, localizer: environment.localizer)
    }

    // MARK: - Opening

    /// Reviews what stands in an order window: a new order, or the change of a working one.
    public static func order(
        in ticket: OrderTicketViewModel,
        workingOrders: [Order] = [],
        clientId: Int = 0
    ) -> OrderReviewViewModel {
        guard !ticket.draft.isClosingPosition || ticket.isModifying else {
            return closing(ticket, workingOrders: workingOrders, clientId: clientId)
        }
        let others = competing(workingOrders, contract: ticket.draft.contract, reviewed: ticket.modifiedOrder)
        return OrderReviewViewModel(
            kind: ticket.isModifying ? .modify : .place,
            environment: ticket.environment,
            ticket: ticket,
            otherOrders: others,
            hasAttachedOrders: ticket.modifiedOrder.map { order in
                workingOrders.contains { $0.parentId == order.orderId && order.orderId != 0 && isLive($0) }
            } ?? false,
            clientId: clientId
        )
    }

    /// Closes the position of `environment`, all of it or a part, at a limit on the market's side. Closing all of it also
    /// cancels Keel's other working orders on the contract (`FEATURE-SPEC.md` §3).
    public static func close(
        quantity: Int? = nil,
        limitPrice: Double? = nil,
        environment: OrderTicketEnvironment,
        workingOrders: [Order] = [],
        clientId: Int = 0
    ) -> Result<OrderReviewViewModel, OrderReviewRefusal> {
        let localizer = environment.localizer
        let phrases = environment.phrases
        let held = environment.heldQuantity
        let name = phrases.contractLabel(environment.contract)
        guard held != 0 else {
            return .failure(OrderReviewRefusal(localizer.format("review.close.noPosition", name)))
        }
        if let reason = OrderDescriber.lessThanOneShareText(held: held, contract: environment.contract) {
            return .failure(OrderReviewRefusal(phrases.text(reason)))
        }
        let whole = abs(held.wholeShares)
        let size = quantity ?? whole
        guard (1...whole).contains(size) else {
            return .failure(OrderReviewRefusal(localizer.format("review.quantityRange", KeelFormat.integer(whole))))
        }
        guard !isClosing(environment.contract, in: workingOrders) else {
            return .failure(OrderReviewRefusal(localizer.format("review.close.working", name)))
        }
        var settled = environment
        settled.settings.attachBracketByDefault = false
        var draft = OrderTicketViewModel.freshDraft(side: held > 0 ? .sell : .buy, environment: settled)
        draft.sizeMode = .shares
        draft.quantity = size
        draft.isClosingPosition = true
        draft.isTouched = true
        draft.note = closingReference
        if let limitPrice, limitPrice.isFinite, limitPrice > 0 {
            draft.limitPrice = limitPrice
        } else {
            draft.proposedPrices = [.limit]
            draft.limitPrice = proposedLimit(for: draft, in: environment)
        }
        let ticket = OrderTicketViewModel(draft: draft, environment: environment)
        return .success(closing(ticket, workingOrders: workingOrders, clientId: clientId))
    }

    private static func closing(
        _ ticket: OrderTicketViewModel,
        workingOrders: [Order],
        clientId: Int
    ) -> OrderReviewViewModel {
        var ticket = ticket
        if ticket.draft.note?.isEmpty != false {
            var marked = ticket.draft
            marked.note = closingReference
            ticket.receive(draft: marked)
        }
        let isFull = ticket.metrics.shares >= abs(ticket.environment.heldQuantity.wholeShares)
        let contract = ticket.draft.contract
        let live = workingOrders.filter { $0.works(on: contract) }
        let cancelled = isFull ? ordersCancelled(byClosing: contract, among: workingOrders, clientId: clientId) : []
        return OrderReviewViewModel(
            kind: .close,
            environment: ticket.environment,
            ticket: ticket,
            cancelledOrders: cancelled,
            otherOrders: competing(live.filter { !cancelled.contains($0) }, contract: contract, reviewed: nil),
            ordersElsewhere: ordersStaying(afterClosing: contract, among: workingOrders, clientId: clientId),
            hasClosingOrder: isClosing(ticket.draft.contract, in: workingOrders),
            clientId: clientId
        )
    }

    private static func isClosing(_ contract: Contract, in workingOrders: [Order]) -> Bool {
        workingOrders.contains { $0.contract.holdingKey == contract.holdingKey && isLive($0) && $0.orderRef == closingReference }
    }

    /// The reference a closing order carries, so that a second one is not offered while it works.
    static let closingReference = "keel.close"

    public static func combination(
        _ subject: ComboReviewSubject,
        environment: OrderTicketEnvironment
    ) -> OrderReviewViewModel {
        OrderReviewViewModel(kind: .combo, environment: environment, combo: subject)
    }

    /// Exercises a held long option, or lets it lapse. IB takes the instruction without a preview.
    public static func exercise(
        _ action: OptionExerciseAction,
        quantity: Int? = nil,
        environment: OrderTicketEnvironment,
        workingOrders: [Order] = []
    ) -> Result<OrderReviewViewModel, OrderReviewRefusal> {
        let held = environment.heldQuantity.wholeShares
        if let reason = exerciseReason(contract: environment.contract, held: held, localizer: environment.localizer) {
            return .failure(OrderReviewRefusal(reason))
        }
        let size = quantity ?? held
        guard (1...held).contains(size) else {
            return .failure(OrderReviewRefusal(
                environment.localizer.format("review.quantityRange", KeelFormat.integer(held))
            ))
        }
        return .success(OrderReviewViewModel(
            kind: .exercise,
            environment: environment,
            exercise: OptionExerciseRequest(
                accountId: environment.account.accountId,
                contract: environment.contract,
                action: action,
                quantity: size
            ),
            otherOrders: competing(workingOrders, contract: environment.contract, reviewed: nil)
        ))
    }

    /// Why a contract cannot be exercised; nil for a held long option.
    public static func exerciseReason(contract: Contract, held: Int, localizer: Localizer) -> String? {
        guard contract.kind == .option else { return localizer.string("review.exercise.notOption") }
        if held < 0 { return localizer.string("review.exercise.short") }
        return held == 0 ? localizer.string("review.exercise.none") : nil
    }

    private static func isLive(_ order: Order) -> Bool {
        order.status.isWorking && order.remainingQuantity > 0
    }

    /// The working orders that can fill beside the reviewed one. Orders that wait for their entry order cannot yet, and of
    /// a group that cancels itself only one can.
    static func competing(_ workingOrders: [Order], contract: Contract, reviewed: Order?) -> [Order] {
        let live = workingOrders.filter(isLive)
        let parents = Set(live.map(\.orderId).filter { $0 != 0 })
        var groups = Set([reviewed?.ocaGroup].compactMap(\.self).filter { !$0.isEmpty })
        return live.filter { order in
            guard order.works(on: contract), order.id != reviewed?.id else { return false }
            if let parent = order.parentId, parents.contains(parent) { return false }
            guard let group = order.ocaGroup, !group.isEmpty else { return true }
            return groups.insert(group).inserted
        }
    }

    // MARK: - State

    private var phrases: TradingPhrases { environment.phrases }
    private var localizer: Localizer { environment.localizer }

    private func t(_ key: String, _ arguments: String...) -> String {
        localizer.format(key, arguments: arguments)
    }

    /// The order with its size in whole shares or contracts.
    var reviewedDraft: OrderDraft? {
        guard let ticket else { return combo?.draft }
        var draft = ticket.draft
        if draft.sizeMode != .shares {
            draft.quantity = ticket.metrics.shares
            draft.sizeMode = .shares
        }
        return draft
    }

    /// What is still to be filled of it: during a change the rest is in the position, and in the account, already.
    var remainingDraft: OrderDraft? {
        guard var draft = reviewedDraft else { return nil }
        if kind == .modify { draft.quantity = max(1, draft.quantity - (ticket?.modifiedOrder?.filledQuantity.wholeShares ?? 0)) }
        return draft
    }

    /// Asks again from the start: a new preview, the 0.6 seconds, and the warnings. A warning that did not change keeps
    /// its tick.
    private mutating func restart() {
        isRefusalComplete = false
        wasRefusedAsSent = false
        hasFailedAsSent = false
        canAskAgain = false
        canReviewAgain = false
        waitingForExercisePriceChange = false
        isExercisePriceUnsteady = false
        lastExerciseStockPriceRegime = exerciseStockPriceRegime
        let ticked = Set(arming.warnings.filter { arming.tickedWarningIds.contains($0.id) })
        let warnings = makeWarnings()
        answer = kind == .exercise ? .notNeeded : .asking
        arming = ReviewArmingState(
            warnings: warnings,
            tickedWarningIds: Set(warnings.filter(ticked.contains).map(\.id)),
            previewPhase: kind == .exercise ? .ready : .asking,
            tradingBlockedReason: environment.gate.isAllowed ? nil : environment.gate.reason
        )
        arming.problems = [listProblem, limitProblem].compactMap(\.self)
    }

    /// The position or the limit has changed: the sheet asks IBKR again, and the waiting time of Confirm runs once more.
    mutating func takeMustStartAnew() -> Bool {
        defer { mustStartAnew = false }
        return mustStartAnew
    }

    /// The number in the field changed. `nil`: it cannot be sent, and the review stays with the last good one.
    mutating func reviewExercise(of quantity: Int?) {
        guard let former = exercise else { return }
        let stale = arming.problems.first { $0 == t("review.stale.position", phrases.contractLabel(environment.contract)) }
        if let quantity {
            exercise = OptionExerciseRequest(
                accountId: former.accountId, contract: former.contract, action: former.action, quantity: quantity,
                overrideAutomaticAction: former.overrideAutomaticAction
            )
        }
        restart()
        arming.problems = [stale, listProblem, contractsProblem].compactMap(\.self)
    }

    /// What IBKR is asked to preview; nil for an exercise.
    public var previewRequest: BrokerOrderRequest? {
        guard let draft = remainingDraft, !isWithoutLimit else { return nil }
        var request = BrokerOrderRequest(
            draft: draft,
            resolvedQuantity: draft.quantity,
            accountId: environment.account.accountId,
            bracketStopType: environment.settings.defaultBracketStopType.rawValue,
            // What a change or a closing order takes the place of. IBKR's preview counts it all the same (`warnOfRefusedPreview`). One that is
            // gone from the list by now is named too: the broker holds the closing order back when it has filled.
            cancelsWorkingOrderIds: (kind == .modify ? ticket?.modifiedOrder.map { [$0.id] } : nil) ?? cancelledAtReview.map(\.id)
        )
        request.acceptsUnknownOrders = acceptsUnknownOrders
        return request
    }

    /// Takes the trade gate, the position and the working orders as they are now. The order itself stays as it was.
    public mutating func receive(
        _ newEnvironment: OrderTicketEnvironment, workingOrders: [Order]? = nil, finishedOrders: [CompletedOrder]? = nil, positions: [Position]? = nil
    ) {
        guard newEnvironment.contract.id == environment.contract.id else { return }
        let beforeStale = staleQuoteWarning
        environment.gate = newEnvironment.gate
        environment.now = newEnvironment.now
        liveQuote = newEnvironment.quote
        environment.localizer = newEnvironment.localizer
        let wasHalted = environment.isHalted
        environment.isHalted = newEnvironment.isHalted
        environment.arePositionsKnown = newEnvironment.arePositionsKnown
        environment.reasonForNoPrice = newEnvironment.reasonForNoPrice
        environment.quoteTime = newEnvironment.quoteTime
        environment.waitsForCancels = newEnvironment.waitsForCancels
        if kind == .place || kind == .modify || kind == .combo {
            environment.frozenSince = newEnvironment.frozenSince
            environment.areServersAway = newEnvironment.areServersAway
            environment.conditionQuotes = newEnvironment.conditionQuotes
        }
        takeListOfOrders(of: newEnvironment)
        arming.tradingBlockedReason = environment.gate.isAllowed ? nil : environment.gate.reason
        if let workingOrders { renewChange(of: workingOrders) }
        if let workingOrders { compare(with: workingOrders, finishedOrders: finishedOrders) }
        followTheWord(in: newEnvironment)
        countAnew(in: newEnvironment, wasHalted: wasHalted)
        if kind == .place || kind == .modify || kind == .combo, !arming.isSending, !isAnswerUnknown, staleQuoteWarning != beforeStale {
            makeWarningsAnew()
        }
        takePosition(of: newEnvironment, positions: positions, workingOrders: workingOrders)
        let hadNoLimit = isWithoutLimit
        followTheMarket(in: newEnvironment)
        if hadNoLimit, !isWithoutLimit {
            mustStartAnew = true
            restart()
        }
        arming.problems = [
            staleReason(held: newEnvironment.heldQuantity, workingOrders: workingOrders)
                ?? problemOfGoneOrders(cancelledAtReview, workingOrders: workingOrders, finishedOrders: finishedOrders),
            listProblem, limitProblem, contractsProblem
        ].compactMap(\.self)
        followExercise(in: newEnvironment)
    }

    /// What an exercise gives away goes along with the prices of the option and of its stock (A104, A180). The amounts of a ticked line
    /// change without a new tick; a price that arrives, leaves, or changes freshness unticks the loss line and waits 0.6 seconds again.
    private mutating func followExercise(in newEnvironment: OrderTicketEnvironment) {
        guard kind == .exercise, !arming.isSending, !isAnswerUnknown else { return }
        let beforeRegime = lastExerciseStockPriceRegime
        quoteAtReview = newEnvironment.quote
        environment.frozenSince = newEnvironment.frozenSince
        environment.schedule = newEnvironment.schedule
        environment.stockSchedule = newEnvironment.stockSchedule
        environment.conditionContracts = newEnvironment.conditionContracts
        environment.conditionQuotes = newEnvironment.conditionQuotes
        environment.exercisesSentToday = newEnvironment.exercisesSentToday
        environment.areExercisesOfToday = newEnvironment.areExercisesOfToday
        let afterRegime = exerciseStockPriceRegime
        lastExerciseStockPriceRegime = afterRegime
        let regimeChanged = afterRegime != beforeRegime
        let warnings = makeWarnings()
        let warningsChanged = warnings != arming.warnings
        guard regimeChanged || warningsChanged else { return }
        if warningsChanged {
            let before = arming.warnings.filter { arming.tickedWarningIds.contains($0.id) }
            arming.warnings = warnings
            arming.tickedWarningIds = Set(warnings.filter { warning in
                if before.contains(warning) { return true }
                if warning.id == "exerciseLoss", regimeChanged { return false }
                return Self.exerciseLinesWithPrices.contains(warning.id) && before.contains { $0.id == warning.id && $0.mustTick }
            }.map(\.id))
        }
        if regimeChanged {
            arming.tickedWarningIds.remove("exerciseLoss")
            arming.tickedWarningIds.remove(Self.exerciseNoStockPriceId)
            if waitingForExercisePriceChange && !arming.hasWaitedArmingDelay {
                isExercisePriceUnsteady = true
            }
            waitingForExercisePriceChange = true
            arming.elapsedSeconds = 0
            mustStartAnew = true
        }
    }

    /// The warnings of a new order, a change or a combination rest on what is held. When that changes they are made anew: a line that says
    /// something else has to be ticked again, and Confirm waits its 0.6 seconds once more (JN3-S-X1). A closing order is reviewed again instead.
    private mutating func takePosition(of newEnvironment: OrderTicketEnvironment, positions: [Position]?, workingOrders: [Order]?) {
        guard kind == .place || kind == .modify || kind == .combo, !arming.isSending, !isAnswerUnknown else { return }
        var hasChanged = newEnvironment.heldQuantity != environment.heldQuantity
        if let positions, let combo, let renewed = combo.beside(positions: positions, workingOrders: workingOrders ?? []) {
            self.combo = renewed
            if renewed.legs != combo.legs || Self.workingOrdersOnLegs(renewed) != Self.workingOrdersOnLegs(combo) || renewed.builder?.callsLeftNaked != combo.builder?.callsLeftNaked { hasChanged = true }
        }
        guard hasChanged else { return }
        environment.position = newEnvironment.position
        if var changed = ticket {
            var beside = changed.environment
            beside.position = newEnvironment.position
            changed.receive(beside, isUnderReview: true)
            ticket = changed
        }
        // What IBKR has refused as it was sent stays refused.
        guard !isRefusalComplete else { return }
        mustStartAnew = true
        restart()
    }

    /// IBKR's word about an order of this contract came while the review stands there: its line says so, and has to be ticked anew.
    private mutating func followTheWord(in newEnvironment: OrderTicketEnvironment) {
        guard !arming.isSending, !isAnswerUnknown, newEnvironment.ordersWithoutWord != environment.ordersWithoutWord
            || newEnvironment.ordersArrivedBeside != environment.ordersArrivedBeside else { return }
        environment.ordersWithoutWord = newEnvironment.ordersWithoutWord
        environment.ordersArrivedBeside = newEnvironment.ordersArrivedBeside
        let lines = withoutWordWarning, before = arming.warnings
        let changed = Set([Self.withoutWordId, Self.arrivedBesideId]).filter { id in lines.first { $0.id == id } != before.first { $0.id == id } }
        arming.tickedWarningIds.subtract(changed)
        arming.warnings = lines + before.filter { $0.id != Self.withoutWordId && $0.id != Self.arrivedBesideId }
    }

    /// The list of open orders has come, or is gone with the connection: the line about it goes or comes. The comparison names what it says.
    private mutating func takeListOfOrders(of newEnvironment: OrderTicketEnvironment) {
        let known = (environment.areOrdersKnown, environment.lastKnownPrice), wasSilent = environment.areOrdersSilent
        environment.areOrdersKnown = newEnvironment.areOrdersKnown
        environment.areOrdersSilent = newEnvironment.areOrdersSilent
        environment.lastKnownPrice = newEnvironment.lastKnownPrice
        guard !arming.isSending, !isAnswerUnknown, known.0 != environment.areOrdersKnown
            || wasSilent != environment.areOrdersSilent || (known.1 == nil) != (environment.lastKnownPrice == nil) else { return }
        makeWarningsAnew()
    }

    /// Makes the lines again. One that says the same keeps its tick, another one has to be ticked.
    private mutating func makeWarningsAnew() {
        let ticked = arming.warnings.filter { arming.tickedWarningIds.contains($0.id) }
        let warnings = makeWarnings() + arming.warnings.filter { $0.id == Self.previewWarningId }
        arming.warnings = warnings
        arming.tickedWarningIds = Set(warnings.filter(ticked.contains).map(\.id))
    }

    private static let withoutWordId = "withoutWord"
    private static let arrivedBesideId = "arrivedBeside"

    /// The exercises sent and the calls sold since the review opened (A106). A line with another number has to be ticked anew.
    private mutating func countAnew(in newEnvironment: OrderTicketEnvironment, wasHalted: Bool) {
        guard !arming.isSending, !isAnswerUnknown, newEnvironment.exercisesSentToday != environment.exercisesSentToday
            || newEnvironment.areExercisesOfToday != environment.areExercisesOfToday
            || newEnvironment.soldCallCover != environment.soldCallCover || newEnvironment.isHalted != wasHalted
            || newEnvironment.sharesBesideExercise != environment.sharesBesideExercise
            || newEnvironment.heldCalls != environment.heldCalls else { return }
        environment.heldCalls = newEnvironment.heldCalls
        environment.sharesBesideExercise = newEnvironment.sharesBesideExercise
        environment.exercisesSentToday = newEnvironment.exercisesSentToday
        environment.areExercisesOfToday = newEnvironment.areExercisesOfToday
        environment.soldCallCover = newEnvironment.soldCallCover
        let ticked = arming.warnings.filter { arming.tickedWarningIds.contains($0.id) }
        let warnings = makeWarnings() + arming.warnings.filter { $0.id == Self.previewWarningId }
        arming.warnings = warnings
        arming.tickedWarningIds = Set(warnings.filter(ticked.contains).map(\.id))
    }

    /// The limit that Keel proposed for a closing order goes along with the market. A price the user set stays, and so does one whose
    /// quote stands still; the lines above the preview say what is to be said about it.
    private mutating func followTheMarket(in newEnvironment: OrderTicketEnvironment) {
        guard kind == .close, !arming.isSending, !isAnswerUnknown, var followed = ticket else { return }
        let price = ClosingPrice(side: followed.draft.side, in: newEnvironment)
        // The first price is taken as it is, also one that stands still.
        let staysWithoutTheOtherSide = price.isNobody && followed.draft.limitPrice.map { ClosingPrice.isWithin($0, followed.draft.side, newEnvironment.quote) } == true
        if price.isMoving && !staysWithoutTheOtherSide || followed.draft.limitPrice == nil, followed.draft.orderType == "LMT", followed.draft.follows(.limit) {
            var draft = followed.draft
            draft.limitPrice = Self.proposedLimit(for: draft, in: newEnvironment) ?? draft.limitPrice
            followed.receive(newEnvironment, isUnderReview: true)
            followed.receive(draft: draft)
        }
        let isBeyond = Self.isBeyondTheMarket(followed.draft, in: newEnvironment) ?? false
        guard followed.draft.limitPrice != ticket?.draft.limitPrice || price != closingPrice || isBeyond != isBeyondTheMarket else { return }
        if followed.draft.limitPrice != ticket?.draft.limitPrice { quoteAtReview = newEnvironment.quote }
        ticket = followed
        closingPrice = price
        isBeyondTheMarket = isBeyond
        // The same words with another price keep their tick: a line that has to be ticked anew at every price could never be.
        let ticked = arming.warnings.filter { arming.tickedWarningIds.contains($0.id) }
        let warnings = makeWarnings() + arming.warnings.filter { $0.id == Self.previewWarningId }
        arming.warnings = warnings
        arming.tickedWarningIds = Set(warnings.filter { warning in
            ticked.contains(warning) || Self.staysTickedWhilePricesMove(warning.id) && ticked.contains { $0.id == warning.id }
        }.map(\.id))
    }

    /// Confirm was pressed at a limit that the market has left since the sheet was drawn. `true`: nothing may be sent now, and the
    /// review says why. A limit whose waiting was ticked goes out as it stands.
    mutating func holdBackClosing(
        _ newEnvironment: OrderTicketEnvironment, workingOrders: [Order], finishedOrders: [CompletedOrder]? = nil
    ) -> Bool {
        guard kind == .close, let before = ticket?.draft, Self.isBeyondTheMarket(before, in: newEnvironment) == true else { return false }
        hasMovedAtConfirm = before.follows(.limit)
        receive(newEnvironment, workingOrders: workingOrders, finishedOrders: finishedOrders)
        return ticket?.draft.limitPrice != before.limitPrice || !arming.isArmed
    }

    /// Orders come and go while the review is open, also from other programs. One that can fill beside this order gets its line, with
    /// the box to tick; one that is gone takes its line along, and Keel does not cancel it any more. A line that stays as it was
    /// keeps its tick.
    private mutating func compare(with workingOrders: [Order], finishedOrders: [CompletedOrder]?) {
        guard kind == .close || kind == .place || kind == .modify || kind == .exercise, !arming.isSending, !isAnswerUnknown else { return }
        // The stop of a trailing order moves with the market: as large as before, it is the same one, in the same words. Another order
        // with a new price or size is named anew.
        func words(_ order: Order) -> [String] {
            [KeelFormat.quantity(order.remainingQuantity), order.orderType.hasPrefix("TRAIL") ? "" : title(of: order)]
        }
        func same(_ orders: [Order], as earlier: [Order]) -> [Order] {
            orders.map { order in earlier.first { $0.id == order.id && words($0) == words(order) } ?? order }
        }
        let live = workingOrders.filter { $0.works(on: environment.contract) }
        let cancelled = same(cancelledAtReview.compactMap { order in live.first { $0.id == order.id } }, as: cancelledAtReview)
        let beside = live.filter { order in !cancelled.contains { $0.id == order.id } }
        let others = same(
            Self.competing(beside, contract: environment.contract, reviewed: ticket?.modifiedOrder), as: otherOrders
        )
        let elsewhere = kind == .close ? same(live.filter { !$0.isPlacedByKeel(clientId: clientId) }, as: ordersElsewhere) : []
        let isClosing = kind == .close && Self.isClosing(environment.contract, in: workingOrders)
        guard cancelled != cancelledOrders || others != otherOrders || elsewhere != ordersElsewhere
            || isClosing != hasClosingOrder else { return }
        // One that is gone without an end that Keel knows has probably filled, and the position comes later (A114).
        let mayHaveFilled = (kind == .place || kind == .modify) && otherOrders.contains { gone in
            !others.contains { $0.id == gone.id } && !workingOrders.contains { $0.id == gone.id }
                && finishedOrders?.contains { $0.order.id == gone.id && $0.order.filledQuantity == gone.filledQuantity } != true
        }
        cancelledOrders = cancelled
        otherOrders = others
        ordersElsewhere = elsewhere
        hasClosingOrder = isClosing
        let ticked = arming.warnings.filter { arming.tickedWarningIds.contains($0.id) }
        let warnings = makeWarnings() + arming.warnings.filter { $0.id == Self.previewWarningId }
        arming.warnings = warnings
        arming.tickedWarningIds = Set(warnings.filter(ticked.contains).map(\.id))
        if mayHaveFilled, !isRefusalComplete {
            mustStartAnew = true
            restart()
        }
    }

    /// The order that is being changed as it stands now: another program may have changed it, and a part may have filled (A114).
    private mutating func renewChange(of workingOrders: [Order]) {
        guard kind == .modify, !arming.isSending, !isAnswerUnknown, var changed = ticket, let id = changed.modifiedOrder?.id,
              let order = workingOrders.first(where: { $0.id == id && Self.isLive($0) }), changed.renew(modified: order) else { return }
        ticket = changed
        guard !isRefusalComplete else { return }
        mustStartAnew = true
        restart()
    }

    /// Why the order in the sheet no longer fits the account.
    private func staleReason(held: Decimal, workingOrders: [Order]?) -> String? {
        switch kind {
        case .close, .exercise:
            guard held != heldAtReview else { return nil }
            return t("review.stale.position", phrases.contractLabel(environment.contract))
        case .modify:
            guard let workingOrders, let order = ticket?.modifiedOrder else { return nil }
            return workingOrders.contains { $0.id == order.id && Self.isLive($0) } ? nil : t("review.stale.order")
        case .place, .combo:
            return nil
        }
    }

    // MARK: - Preview

    public mutating func receive(preview: OrderWhatIfPreview) {
        guard kind != .exercise else { return }
        if let reason = preview.rejectReason, !reason.isEmpty {
            guard !countsWhatItReplaces else { return warnOfRefusedPreview(reason, preview) }
            refuse(OrderPreviewRefusal(
                code: nil, text: t("review.rejected", Self.withoutStop(reason)), suggestedSize: preview.suggestedSize
            ))
            return
        }
        answer = .ready(preview)
        arming.previewPhase = .ready
        arming.refusalText = nil
        arming.warnings.removeAll { $0.id == Self.previewWarningId }
        if let text = preview.warningText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            arming.warnings.append(ReviewWarning(
                id: Self.previewWarningId,
                text: t(isDemo ? "review.preview.demo.warning" : "review.warning.preview", phrases.text(text)),
                mustTick: !Self.isRoutine(text)
            ))
        }
    }

    static let previewWarningId = "preview"

    /// A change, or a closing order that cancels others first: IBKR previews both beside the orders they take the place of.
    private var countsWhatItReplaces: Bool { kind == .modify || kind == .close && !cancelledOrders.isEmpty }

    /// The note that comes with every order that waits for its time, sentence by sentence as IBKR begins them. It says nothing about this
    /// order, so it is shown without a box to tick (`REH-O18`). With one more sentence that is not here the text keeps its box.
    private static let routineNote = [
        "If your order is not immediately executable, ", "If this happens, you will not receive a fill",
        "This is a control designed to ensure that we comply with our regulatory obligations"
    ]

    static func isRoutine(_ warning: String) -> Bool {
        let sentences = warning.replacingOccurrences(of: "\n", with: ". ").components(separatedBy: ". ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }.filter { !$0.isEmpty }
        return sentences.contains { $0.hasPrefix(routineNote[0]) } && sentences.allSatisfy { sentence in routineNote.contains(where: sentence.hasPrefix) }
    }

    /// IBKR previews a change as a new order beside the one that works, so it can refuse for its margin or its shares what it would
    /// take as a change. A closing order is previewed beside the stop that it cancels first, as a second sale of the same shares.
    /// IBKR judges the order itself: this is said, and does not stand in the way.
    private mutating func warnOfRefusedPreview(_ reason: String, _ preview: OrderWhatIfPreview) {
        answer = .ready(preview)
        arming.previewPhase = .ready
        arming.refusalText = nil
        arming.warnings.removeAll { $0.id == Self.previewWarningId }
        arming.warnings.append(ReviewWarning(
            id: Self.previewWarningId,
            text: kind == .close
                ? t("review.warning.closePreviewRefused", Self.withoutStop(reason), names(of: cancelledOrders))
                : t("review.warning.changePreviewRefused", Self.withoutStop(reason)),
            mustTick: true
        ))
    }

    /// Takes the reason why IBKR sent no preview. A stock that IBKR does not trade 24/7 comes with the hours that work (10378); a Gateway
    /// that cannot preview combinations (360) leaves them to Keel's own figures.
    public mutating func receive(previewFailure error: any Error) {
        guard kind != .exercise else { return }
        if kind == .combo, case .comboWhatIfUnsupported? = error as? BrokerError {
            answer = .estimated
            arming.previewPhase = .ready
            arming.refusalText = nil
            return
        }
        if countsWhatItReplaces, case .orderRejected(201?, let reason)? = error as? BrokerError {
            warnOfRefusedPreview(reason, OrderWhatIfPreview())
            return
        }
        var choices: [TradingHoursChoice] = []
        var code: Int?
        if case .notTradedAroundTheClock(let refusedCode, _, let suggested)? = error as? BrokerError {
            code = refusedCode
            choices = kind == .modify ? [] : suggested
        }
        refuse(OrderPreviewRefusal(code: code, text: Self.message(for: error, phrases: phrases), suggestedHoursChoices: choices))
        canAskAgain = (error as? BrokerError)?.isWithoutAnswer ?? (error is KeelStoreOrderGateError)
    }

    /// The same question once more. False when there was an answer, or the order has left.
    mutating func askAgain() -> Bool {
        guard canAskAgain || canReviewAgain, !arming.isSending, !isAnswerUnknown else { return false }
        restart()
        return true
    }

    private mutating func refuse(_ refusal: OrderPreviewRefusal) {
        answer = .refused(refusal)
        arming.previewPhase = .refused
        arming.refusalText = refusal.text
    }

    /// An error of the broker or the trade gate in the user's words. IBKR's own messages stay as they are.
    public static func message(for error: any Error, phrases: TradingPhrases) -> String {
        let localizer = phrases.localizer
        if case .blocked(let gate)? = error as? KeelStoreOrderGateError { return gate.reason }
        if let refusal = error as? OrderReviewRefusal { return refusal.text }
        guard let error = error as? BrokerError else { return localizer.string("review.refused") }
        switch error {
        case .orderNotFound: return localizer.string("review.stale.order")
        case .orderRejected(103?, _): return localizer.string("review.numberTaken")
        case .orderRejected(_, let reason): return localizer.format("review.rejected", withoutStop(reason))
        case .changeRefused(_, _, let reason): return localizer.format("review.fact.changeRefused", withoutStop(reason))
        case .closeStopped(let blocking, let reason, let cancelled):
            let name = name(of: blocking, phrases: phrases)
            if blocking.filledQuantity > 0, blocking.status != .filled, !blocking.status.isWorking {
                // A part of it has filled, and what is left of the position stands without the rest of it.
                let others = cancelled.filter { $0.id != blocking.id }
                let part = localizer.format(
                    "close.fact.stoppedInPart", KeelFormat.quantity(blocking.filledQuantity), KeelFormat.quantity(blocking.totalQuantity), name
                )
                return sentences(
                    [part, blocking.isProtectiveStopOrder ? localizer.string("close.fact.restWithoutStop") : nil,
                     others.isEmpty ? nil : cancelledBefore(others, phrases: phrases)].compactMap(\.self),
                    localizer
                )
            }
            let why = blocking.filledQuantity > 0 && blocking.status == .filled
                ? localizer.format("review.fact.closeStoppedFilled", name)
                : reason.map { localizer.format("review.fact.closeStoppedBecause", name, withoutStop(phrases.text($0))) }
                    ?? localizer.format("review.fact.closeStopped", name)
            return cancelled.isEmpty ? why : sentences([why, cancelledBefore(cancelled, phrases: phrases)], localizer)
        case .closeRefused(let code, let reason, let cancelled):
            return sentences(
                [message(for: BrokerError.orderRejected(code: code, reason: reason), phrases: phrases), cancelledBefore(cancelled, phrases: phrases)],
                localizer
            )
        case .closeNotSent(let why, let cancelled):
            return sentences([message(for: why, phrases: phrases), cancelledBefore(cancelled, phrases: phrases)], localizer)
        case .answerUnknown(_, _, let cancelled) where !cancelled.isEmpty:
            return sentences([phrases.text(error.description), cancelledBefore(cancelled, phrases: phrases)], localizer)
        case .anotherAccount(let number): return localizer.format("review.anotherAccount", accountName(number, localizer))
        case .accountNotReachable(let number): return localizer.format("account.unreachable.title", accountName(number, localizer))
        default: return phrases.text(error.description)
        }
    }

    private static func accountName(_ number: AccountNumber, _ localizer: Localizer) -> String {
        PhraseBook(localizer: localizer).accountName(number)
    }

    private static func sentences(_ all: [String], _ localizer: Localizer) -> String {
        all.joined(separator: localizer.language == .simplifiedChinese ? "" : " ")
    }

    /// The protection that went before a closing order, each named like its row: `Stop 172.00 × 300 NVDA`.
    static func cancelledBefore(_ orders: [Order], phrases: TradingPhrases) -> String {
        phrases.localizer.format("review.fact.cancelledBefore", phrases.localizer.sentenceList(orders.map { name(of: $0, phrases: phrases) }))
    }

    static func name(of order: Order, phrases: TradingPhrases) -> String {
        let title = phrases.title(of: OrderTicketViewModel.draft(for: order), quote: nil)
        return "\(title) \u{00D7} \(KeelFormat.quantity(order.totalQuantity)) \(phrases.contractLabel(order.contract))"
    }

    static func withoutStop(_ reason: String) -> String {
        reason.hasSuffix(".") ? String(reason.dropLast()) : reason
    }

    // MARK: - Actions

    /// Whether `after` differs from `before` only in the live-price figures of price-following warning lines (`A188`).
    static func hasOnlyPriceTextChange(
        kind: OrderReviewKind,
        from before: [OrderReviewWarningRow],
        to after: [OrderReviewWarningRow]
    ) -> Bool {
        guard before.count == after.count else { return false }
        for (old, new) in zip(before, after) {
            if old == new { continue }
            guard old.id == new.id,
                  old.mustTick == new.mustTick,
                  old.isTicked == new.isTicked,
                  old.isBlocking == new.isBlocking else { return false }
            switch kind {
            case .exercise:
                guard exerciseLinesWithPrices.contains(old.id) else { return false }
            case .close:
                guard staysTickedWhilePricesMove(old.id) else { return false }
            case .place, .modify, .combo:
                return false
            }
        }
        return true
    }

    /// Everything in the review that alters what is sent or what the user reads (`A188`).
    struct ContentFingerprint: Equatable, Sendable {
        let kind: OrderReviewKind
        let title: String
        let sentence: String
        let submission: OrderReviewSubmission?
        let contractsText: String?
        let contractsProblem: String?
        let warnings: [OrderReviewWarningRow]
        let preview: OrderReviewPreviewSection
        let hours: OrderReviewHoursSection?
        let changes: [OrderChangeRow]
        let legs: [OrderReviewLeg]
        let impactCells: [TicketImpactCell]
        let tradingBlockedReason: String?
        let problems: [String]
        let previewPhase: ReviewArmingState.PreviewPhase
        let isSending: Bool
        let isAnswerUnknown: Bool
        let canAskAgain: Bool
        let canReviewAgain: Bool
        let isExercisePriceUnsteady: Bool
        let confirmTitle: String
    }

    var contentFingerprint: ContentFingerprint {
        ContentFingerprint(
            kind: kind,
            title: title,
            sentence: sentence,
            submission: submission,
            contractsText: contractsText,
            contractsProblem: contractsProblem,
            warnings: warnings,
            preview: preview,
            hours: hours,
            changes: changes,
            legs: legs,
            impactCells: impactCells,
            tradingBlockedReason: arming.tradingBlockedReason,
            problems: arming.problems,
            previewPhase: arming.previewPhase,
            isSending: arming.isSending,
            isAnswerUnknown: isAnswerUnknown,
            canAskAgain: canAskAgain,
            canReviewAgain: canReviewAgain,
            isExercisePriceUnsteady: isExercisePriceUnsteady,
            confirmTitle: footer.confirmTitle
        )
    }

    /// Moves the arming clock.
    public mutating func advanceTime(by seconds: Double) {
        arming.advanceTime(by: seconds)
        if arming.hasWaitedArmingDelay {
            waitingForExercisePriceChange = false
            isExercisePriceUnsteady = false
        }
    }

    /// Resets the 0.6 s arming delay so Confirm waits anew after a mismatched review is redrawn (`A188`).
    mutating func resetArmingDelay() {
        guard !arming.isSending else { return }
        arming.elapsedSeconds = 0
    }

    public mutating func toggleWarning(_ id: String) {
        guard !arming.isSending else { return }
        arming.toggleTick(warningId: id)
    }

    /// Repairs the 10378 refusal: the same order in other trading hours, previewed again. False when not offered.
    @discardableResult
    public mutating func useHours(_ choice: TradingHoursChoice) -> Bool {
        guard case .refused(let refusal) = answer, refusal.suggestedHoursChoices.contains(choice), var changed = ticket else {
            return false
        }
        changed.chooseHours(choice)
        guard changed.draft.tradingHours == choice else { return false }
        ticket = changed
        restart()
        return true
    }

    /// The size IBKR suggested, when it is smaller than the order's.
    var suggestedQuantity: Int? {
        let suggested: Double? = switch answer {
        case .ready(let preview): preview.suggestedSize
        case .refused(let refusal): refusal.suggestedSize
        default: nil
        }
        guard kind == .place, let size = suggested, let quantity = reviewedDraft?.quantity, size >= 1, size < Double(quantity) else { return nil }
        return Int(size.rounded(.down))
    }

    /// Takes the suggested size and reviews again. False when IBKR suggested none.
    @discardableResult
    public mutating func useSuggestedSize() -> Bool {
        guard !arming.isSending, let size = suggestedQuantity, var changed = ticket else { return false }
        changed.receive(draft: changed.draft.editing { draft in
            draft.sizeMode = .shares
            draft.quantity = size
        })
        ticket = changed
        restart()
        return true
    }

    /// Confirms the order: only an armed review returns something to send, and only once.
    public mutating func confirm() -> OrderReviewSubmission? {
        guard arming.isArmed, let submission else { return nil }
        arming.isSending = true
        return submission
    }

    var submission: OrderReviewSubmission? {
        switch kind {
        case .exercise:
            return exercise.map { exercise in
                var request = exercise
                request.acceptsUnknownOrders = acceptsUnknownOrders
                return .exercise(request)
            }
        case .modify:
            guard let ticket, let order = ticket.modifiedOrder, !ticket.patch.isEmpty else { return nil }
            return .modify(orderId: order.id, patch: ticket.patch)
        case .place, .close, .combo:
            return previewRequest.map(OrderReviewSubmission.place)
        }
    }

    /// The order was not taken: the sheet stays open and says why.
    public mutating func sendingFailed(_ error: any Error) {
        arming.isSending = false
        canAskAgain = false
        hasFailedAsSent = true
        switch error as? BrokerError {
        case .answerUnknown(_, _, let cancelled):
            isAnswerUnknown = true
            isRefusalComplete = true
            cancelledBeforeAnswer = cancelled
        case .exerciseNotAllowed(let reason) where reason == BrokerError.exerciseUnanswered:
            // It may have arrived: no second one goes out of this sheet (A106).
            isAnswerUnknown = true
            isRefusalComplete = true
        case .changeRefused, .changeUnconfirmed:
            isRefusalComplete = true
        case .orderRejected, .closeRefused:
            wasRefusedAsSent = true
            isRefusalComplete = true
            // What the preview said of an order that has its answer says nothing more (`PRF-strategies-9`, A122).
            arming.warnings.removeAll { $0.id == Self.previewWarningId }
        default:
            break
        }
        refuse(OrderPreviewRefusal(code: nil, text: Self.message(for: error, phrases: phrases)))
    }

    /// An order that this closing order was to take the place of is gone now, after the closing order was given up. `text` says so in place of
    /// "did not confirm in time"; with the last of them the closing order can be reviewed anew. `false` for another review.
    mutating func replacedOrderEnded(_ id: String, text: String, isLast: Bool) -> Bool {
        guard waitsForEnd(of: id) else { return false }
        refuse(OrderPreviewRefusal(code: nil, text: text))
        canReviewAgain = isLast
        return true
    }

    /// The closing order was given up, and the end of this order decides how it goes on.
    func waitsForEnd(of id: String) -> Bool {
        kind == .close && hasFailedAsSent && !arming.isSending && !isAnswerUnknown && cancelledAtReview.contains { $0.id == id }
    }

    /// IBKR never got it. The order is the user's again, to change or to review once more.
    mutating func didNotArrive() {
        isAnswerUnknown = false
        var texts = [t(kind == .modify ? "review.fact.changeNotArrived" : "review.fact.orderNotArrived")]
        if !cancelledBeforeAnswer.isEmpty { texts.append(Self.cancelledBefore(cancelledBeforeAnswer, phrases: phrases)) }
        refuse(OrderPreviewRefusal(code: nil, text: Self.sentences(texts, environment.localizer)))
    }

    /// `"Sent to IBKR: Sell 600 NVDA, stop 172.00, …"`; a change is told as one, with the old and the new value.
    public var sentText: String {
        guard kind == .modify, let order = ticket?.modifiedOrder, !changes.isEmpty else { return t("review.sent", sentence) }
        let what = phrases.localizer.list(changes.map { "\($0.label) \($0.before) \u{2192} \($0.after)" })
        return t("review.changed", Self.name(of: order, phrases: phrases), what)
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, confirm, cancel
    }

    /// Return confirms, but only an armed review and never a key repeat; Esc cancels and loses nothing.
    public func handleKey(_ event: KeyInputEvent) -> KeyOutcome {
        guard event.modifiers.isEmpty else { return .ignored }
        switch event.key {
        case .return: return !event.isRepeat && arming.isArmed ? .confirm : .ignored
        case .escape: return arming.isSending && !canBeLeft ? .ignored : .cancel
        default: return .ignored
        }
    }
}

// MARK: - Warnings

extension OrderReviewViewModel {
    private func makeWarnings() -> [ReviewWarning] {
        withoutWordWarning + ordersNotKnownWarning + haltedWarning + soldCallsWarning + soldCallsWithoutLongWarning + warningsOfKind() + longCallCoverLine
    }

    /// An order of this contract is out and nobody knows yet whether it arrived: this one could be the second of the same.
    private var withoutWordWarning: [ReviewWarning] {
        guard kind == .place || kind == .close || kind == .combo else { return [] }
        return [
            (Self.withoutWordId, "sent.review.withoutWord", environment.ordersWithoutWord),
            (Self.arrivedBesideId, "sent.review.arrived", environment.ordersArrivedBeside)
        ].filter { !$0.2.isEmpty }.map { id, key, names in ReviewWarning(id: id, text: t(key, names.joined(separator: "; ")), mustTick: true) }
    }

    private func warningsOfKind() -> [ReviewWarning] {
        switch kind {
        case .place, .modify, .close:
            guard let draft = remainingDraft else { return [] }
            let context = ReviewWarningContext(
                accountNetLiquidation: environment.account.netLiquidation,
                accountMode: environment.account.mode,
                ordersCancelledByClose: cancelledOrders,
                priceIncrementRule: environment.priceIncrementRule,
                now: kind == .modify ? nil : environment.now,
                schedule: environment.schedule
            )
            var warnings = OrderDescriber.warnings(
                draft,
                quoteAtReview: quoteAtReview,
                position: environment.position,
                context: context
            ).map(translated)
            if let working = workingOrdersWarning(draft, hasShortWarning: warnings.contains { $0.id == "short" }) {
                warnings.append(working)
            }
            warnings += exerciseBesideSaleWarning(draft)
            warnings += saleBesidePutExerciseWarning(draft)
            warnings += limitWithoutPriceWarning(draft)
            if kind != .close { warnings += staleQuoteWarning }
            guard kind == .close else { return warnings }
            let price = closingPrice.map { closingPriceLines(draft, $0, moved: hasMovedAtConfirm, isBeyond: isBeyondTheMarket) } ?? []
            let others = warnings.filter { !$0.id.hasPrefix("cancel-") }
            return closingBlocks(draft) + cancelledOrdersWarning + price + others + ordersElsewhereWarning
        case .combo:
            return comboWarnings
        case .exercise:
            guard environment.isLive else { return exerciseWarnings + moneyForSharesWarning }
            return exerciseWarnings + moneyForSharesWarning + [ReviewWarning(id: "live", text: phrases.text(OrderDescriber.liveAccountWarning), mustTick: true)]
        }
    }

    /// Exercising out of the money pays more than the market asks, or sells for less than it bids; letting an option in the money
    /// lapse gives its value away.
    private var exerciseWarnings: [ReviewWarning] {
        (environment.exercisesSentToday > 0 ? [exerciseSentWarning] : []) + sharesOfExerciseWarning + saleBesideExerciseWarning + exerciseLossWarnings + soldInsteadWarning
    }

    var exerciseLossWarnings: [ReviewWarning] {
        guard let exercise, let option = exercise.contract.option else { return [] }
        let symbol = exercise.contract.symbol
        let isLapse = exercise.action == .lapse
        guard let stock = stockPriceForExercise(symbol) else {
            let key = isLapse ? "review.exercise.lapseNoStockPrice" : "review.exercise.noStockPrice"
            return [ReviewWarning(id: Self.exerciseNoStockPriceId, text: t(key, symbol), mustTick: true)]
        }
        let last = stock.value
        let inTheMoney = option.right == .call ? last - option.strike : option.strike - last
        let loss = (isLapse ? inTheMoney : -inTheMoney) * Double(exercise.quantity * option.multiplier)
        guard loss >= 0.005 else { return [] }
        return [ReviewWarning(
            id: "exerciseLoss",
            text: exerciseLossText(symbol: symbol, stock: stock, right: option.right, isLapse: isLapse, loss: loss),
            mustTick: true
        )]
    }

    /// What makes a closing order more than one: it is not sent.
    private func closingBlocks(_ draft: OrderDraft) -> [ReviewWarning] {
        var texts = [TicketCalculator.closingProblem(of: draft, units: draft.quantity, held: heldAtReview).map(phrases.text)]
        if hasClosingOrder { texts.append(t("review.close.working", phrases.contractLabel(environment.contract))) }
        return texts.compactMap(\.self).enumerated().map { index, text in
            ReviewWarning(id: "closing-\(index)", text: text, mustTick: false, isBlocking: true)
        }
    }

    /// The orders of other programs that go on after the position is closed, and where they can be cancelled.
    private var ordersElsewhereWarning: [ReviewWarning] {
        guard !ordersElsewhere.isEmpty else { return [] }
        return [ReviewWarning(
            id: "elsewhere",
            text: t(ordersElsewhere.count == 1 ? "review.warning.elsewhere" : "review.warning.elsewhereMany", names(of: ordersElsewhere)),
            mustTick: true
        )]
    }

    func names(of orders: [Order]) -> String {
        localizer.list(orders.map { order in
            let name = "\(title(of: order)) \u{00D7} \(KeelFormat.quantity(order.remainingQuantity))"
            guard order.isCombo else { return name }
            let legs = Self.legNames(of: order, phrases: phrases)
            // Chinese has brackets of its own, without a space before them.
            return localizer.language == .simplifiedChinese ? "\(name)\u{FF08}\(legs)\u{FF09}" : "\(name) (\(legs))"
        })
    }

    /// The orders that go for the closing order, all in one line to tick (A87, REH-O33): the protective stops first.
    private var cancelledOrdersWarning: [ReviewWarning] {
        guard let first = cancelledOrders.first else { return [] }
        let contract = phrases.contractLabel(environment.contract)
        let isStop = { (order: Order) in order.side == self.reviewedDraft?.side && order.isProtectiveStopOrder }
        let named = (cancelledOrders.filter(isStop) + cancelledOrders.filter { !isStop($0) }).map { names(of: [$0]) }
        let text = named.count == 1 && first.isCombo
            ? t("close.warning.cancelsStrategy", names(of: [first]))
            : named.count == 1
            ? t("review.warning.cancels", title(of: first), KeelFormat.quantity(first.remainingQuantity), contract)
            : t("review.warning.cancelsMany", KeelFormat.integer(named.count), contract) + "\n" + named.joined(separator: "\n")
        return [ReviewWarning(id: Self.cancelledOrdersId, text: text, mustTick: true)]
    }

    static let cancelledOrdersId = "cancels"

    /// The same warning in the user's words.
    private func translated(_ warning: ReviewWarning) -> ReviewWarning {
        ReviewWarning(id: warning.id, text: phrases.text(warning.text), mustTick: warning.mustTick, isBlocking: warning.isBlocking)
    }

    private func title(of order: Order) -> String {
        phrases.title(of: OrderTicketViewModel.draft(for: order), quote: quoteAtReview)
    }

    /// Each order fits the position, but together with the working ones it does not.
    private func workingOrdersWarning(_ draft: OrderDraft, hasShortWarning: Bool) -> ReviewWarning? {
        guard !hasShortWarning else { return nil }
        let contract = environment.contract
        let same = otherOrders.filter { $0.remaining(draft.side, of: contract) > 0 }
        // Beside a closing order the orders of other programs have a line of their own.
        guard kind != .close || !same.allSatisfy(ordersElsewhere.contains) else { return nil }
        let working = same.reduce(Decimal.zero) { $0 + $1.remaining(draft.side, of: contract) }
        let held = environment.heldQuantity
        guard working > 0, draft.side == .sell ? held > 0 : held < 0 else { return nil }
        let excess = Decimal(draft.quantity) + working - abs(held)
        guard excess > 0 else { return nil }
        let key = draft.side == .buy ? "workingLong" : draft.isOption ? "workingShortOption" : "workingShort"
        return ReviewWarning(
            id: "working",
            text: localizer.format("review.warning.\(key)", arguments: [names(of: same), KeelFormat.quantity(excess)]),
            mustTick: true
        )
    }

    private var comboWarnings: [ReviewWarning] {
        guard let combo else { return [] }
        var warnings = combo.summary.warnings.enumerated().map { index, text in
            ReviewWarning(id: "strategy-\(index)", text: phrases.text(text), mustTick: text == StrategySummary.unlimitedLossWarning)
        }
        // One leg is an order like any other, with everything that is asked before such an order.
        guard combo.draft.isCombo else {
            let ofTheOrder = OrderDescriber.warnings(
                combo.draft, quoteAtReview: quoteAtReview, position: environment.position,
                context: ReviewWarningContext(
                    accountNetLiquidation: environment.account.netLiquidation, accountMode: environment.account.mode,
                    priceIncrementRule: environment.priceIncrementRule, now: environment.now, schedule: environment.schedule
                )
            ).map(translated)
            let known = Set(warnings.map(\.text))
            return warnings + ofTheOrder.filter { !known.contains($0.text) }
                + [netWarning(combo), workingOrdersWarning(combo.draft, hasShortWarning: ofTheOrder.contains { $0.id == "short" })]
                .compactMap(\.self) + exerciseBesideSaleWarning(combo.draft) + staleQuoteWarning
        }
        if let large = largeCombination(combo) { warnings.append(large) }
        warnings += workingOrdersOnLegsWarnings
        if combo.draft.orderType == "MKT" {
            warnings.append(ReviewWarning(id: "W1", text: phrases.text(TicketCalculator.marketOrderNotice), mustTick: true))
        } else if let net = netWarning(combo) {
            warnings.append(net)
        }
        warnings += staleQuoteWarning
        if environment.isLive {
            warnings.append(ReviewWarning(id: "live", text: phrases.text(OrderDescriber.liveAccountWarning), mustTick: true))
        }
        return warnings
    }

    static let staleQuoteWarningId = "staleQuote"

    /// Must-tick warning for `.place`, `.modify`, and `.combo` whenever a quote the review uses is delayed or frozen (`A231`).
    private var staleQuoteWarning: [ReviewWarning] {
        guard kind == .place || kind == .modify || kind == .combo, !environment.isReplaying else { return [] }
        var usedQuotes: [Quote] = [quoteAtReview, liveQuote].compactMap(\.self)
        if let draft = reviewedDraft {
            for condition in draft.allConditions.0 where condition.kind == .price {
                if let symbol = condition.symbol,
                   let contract = environment.conditionContracts.first(where: { $0.symbol == symbol && $0.kind != .option }),
                   let quote = environment.conditionQuotes[contract.id] {
                    usedQuotes.append(quote)
                }
            }
        }
        if kind == .combo, let combo {
            for leg in combo.draft.comboLegs {
                if let contract = leg.contract, let quote = environment.conditionQuotes[contract.id] {
                    usedQuotes.append(quote)
                }
            }
        }
        let isDelayed = usedQuotes.contains { $0.feedKind.isDelayed }
            || (kind == .combo && combo?.builder?.hasDelayedLeg == true)
        if isDelayed {
            return [ReviewWarning(id: Self.staleQuoteWarningId, text: localizer.string("ticket.mark.delayedHelp"), mustTick: true)]
        }
        let standstill = usedQuotes.compactMap(\.standstill).min { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
            ?? (kind == .combo ? combo?.builder?.standing : nil)
        let isFrozen = environment.frozenSince != nil || standstill != nil || usedQuotes.contains { $0.feedKind.isFrozen }
        guard isFrozen else { return [] }
        let text: String
        if let standstill {
            text = localizer.standingHelp(standstill, now: environment.now)
        } else if let since = environment.frozenSince {
            text = localizer.format(environment.areServersAway ? "ticket.mark.serversAwayHelp" : "ticket.mark.frozenHelp", since)
        } else {
            text = localizer.string("common.frozenHelp")
        }
        return [ReviewWarning(id: Self.staleQuoteWarningId, text: text, mustTick: true)]
    }

    /// What a combination can lose, or the buying power it takes when that has no limit, beside the account: the line of a large order.
    private func largeCombination(_ combo: ComboReviewSubject) -> ReviewWarning? {
        let atRisk = combo.summary.unlimitedLoss ? combo.summary.buyingPower : abs(combo.summary.maxLoss ?? 0)
        let whole = environment.account.netLiquidation
        guard whole > 0, atRisk / whole > 0.25 else { return nil }
        let text = "Large order: \(KeelFormat.decimal(atRisk / whole * 100, decimals: 1))% of net liquidation."
        return ReviewWarning(id: "size", text: phrases.text(text), mustTick: true)
    }

    /// A net price more than a tenth away from the market's. It must be ticked when it is to the user's disadvantage.
    private func netWarning(_ combo: ComboReviewSubject) -> ReviewWarning? {
        let market = combo.marketPrice
        if combo.isMarketOnOtherSide, let limit = combo.draft.limitPrice.map(abs) {
            let isDebit = combo.draft.side == .buy
            return ReviewWarning(
                id: "net",
                text: t(isDebit ? "review.warning.netTurnedCredit" : "review.warning.netTurnedDebit", phrases.offset(market), phrases.offset(limit)),
                mustTick: isDebit
            )
        }
        guard let limit = combo.draft.limitPrice.map(abs), limit > 0, market >= 0.01 else { return nil }
        let share = (limit - market) / market
        guard abs(share) > 0.10 + 1e-9 else { return nil }
        let isDebit = combo.draft.side == .buy
        let key = "\(isDebit ? "netDebit" : "netCredit")\(share > 0 ? "Above" : "Below")"
        return ReviewWarning(
            id: "net",
            text: localizer.format("review.warning.\(key)", arguments: [
                phrases.offset(limit),
                KeelFormat.percent(abs(share) * 100, decimals: 0, signed: false),
                phrases.offset(market)
            ]),
            mustTick: isDebit == (share > 0)
        )
    }
}

// MARK: - What the Sheet Shows

extension OrderReviewViewModel {
    public var title: String { exercise?.action == .lapse ? t("exercise.title.lapse") : t("review.title.\(kind.rawValue)") }
    public var accountText: String { environment.accountText }
    /// The account the review was opened in: its orders go there or nowhere.
    var accountNumber: AccountNumber { environment.account.accountId }
    public var isLive: Bool { environment.isLive }
    public var isDemo: Bool { environment.isDemo }
    public var modeTag: String { environment.modeTag }

    /// The whole order in one sentence.
    public var sentence: String {
        if let exercise { return exerciseSentence(exercise) }
        guard let draft = reviewedDraft else { return "" }
        return phrases.sentence(
            for: draft,
            quantity: Decimal(draft.quantity),
            quote: isWithoutLimit ? nil : quoteAtReview,
            rule: environment.priceIncrementRule,
            schedule: environment.schedule,
            now: environment.now,
            wording: environment.settings.orderWording
        )
    }

    /// The rows an order type adds: what it does now, what follows, what triggers it (`ORDER-WINDOW-TYPES.md` §4.2).
    public var details: [OrderReviewRow] {
        guard let draft = reviewedDraft, kind == .place || kind == .modify else { return [] }
        func rows(_ quote: Quote?) -> [ReviewDetailRow] {
            OrderDescriber.reviewRows(
                draft,
                context: OrderDescriptionContext(quote: quote, now: environment.now, schedule: environment.schedule),
                rule: environment.priceIncrementRule
            )
        }
        // What says `Now` follows the quote; the rest is the order as it was written.
        // So do the distances from the last price, as long as the prices themselves are the ones written (A114).
        let isTrailing = draft.orderType.hasPrefix("TRAIL")
        let live = liveQuote.map(rows) ?? []
        func follows(_ label: String) -> Bool { label == "Now" || !isTrailing && ["Stop", "Limit", "Trigger"].contains(label) }
        var result = rows(quoteAtReview).map { row in follows(row.label) ? live.first { $0.label == row.label } ?? row : row }.enumerated().map { index, row in
            OrderReviewRow(id: "detail-\(index)", label: phrases.text(row.label), value: phrases.text(row.value))
        }
        // Good after & time conditions show the order's own clock, and add a New York reference row when not in New York time (`TIME.md` §5, A161).
        let loc = environment.localizer
        if let gat = draft.goodAfterTime, !gat.isEmpty, let instant = TypedTime.moment(of: gat, now: environment.now) {
            let shown = loc.clock.isDefault ? t("ticket.when.time", phrases.timeWithDay(gat)) : phrases.convertedGoodAfter(gat)
            result.append(OrderReviewRow(id: "detail-goodAfter", label: t("ticket.field.goodAfterTime"), value: shown))
            if !loc.clock.isNewYork {
                result.append(OrderReviewRow(id: "detail-goodAfter-ny", label: t("review.newYorkTime"), value: loc.formattedNewYorkReference(for: instant)))
            }
        }
        if !loc.clock.isNewYork {
            let todayET = EasternWallTime(date: environment.now).calendarDate
            let (conditions, isCancel) = draft.allConditions
            for (idx, cond) in conditions.enumerated() where cond.kind == .time {
                guard let watched = cond.watchedTime else { continue }
                let instant = (watched.day ?? todayET).easternDate(minuteOfDay: watched.minute)
                result.append(OrderReviewRow(
                    id: "detail-timeCond-\(idx)",
                    label: t("ticket.condition.what.time"),
                    value: phrases.condition(cond, isCancel: isCancel)
                ))
                result.append(OrderReviewRow(
                    id: "detail-timeCond-ny-\(idx)",
                    label: t("review.newYorkTime"),
                    value: loc.formattedNewYorkReference(for: instant)
                ))
            }
        }
        return result
    }

    /// The lines of the order on the chart. A mark at the market follows the quote; the lines of the order stand where it was written.
    public var chart: TicketChartSection? {
        guard let ticket else { return nil }
        let chart = ticket.chart
        guard let liveQuote, chart.line(.marker) != nil else { return chart }
        var market = ticket, environment = ticket.environment
        environment.quote = liveQuote
        market.receive(environment, isUnderReview: true)
        guard let mark = market.chart.line(.marker) else { return chart }
        return TicketChartSection(lines: chart.lines.map { $0.id == .marker ? mark : $0 }, zones: chart.zones, cornerNote: chart.cornerNote)
    }

    /// What a change changes. Empty for everything else.
    public var changes: [OrderChangeRow] { ticket?.changes ?? [] }

    /// Lines below the sentence: what is sent along, cancelled or realized with the order.
    public var notes: [String] {
        var notes: [String] = []
        if kind == .place, let attached = attachedOrdersText {
            notes.append(ticket?.withStopLimitNote(attached) ?? attached)
        }
        if kind == .place, let outcome = outcomeText { notes.append(outcome) }
        if let realized = realizedPnL {
            notes.append(t("review.realized", KeelFormat.usd(realized, signed: true)))
        }
        if kind == .modify {
            if hasAttachedOrders, let quantity = ticket?.patch.quantity {
                notes.append(t("review.modify.attached", KeelFormat.integer(quantity)))
            }
            notes.append(phrases.text(HoursSentences.workingOrderKeepsHours))
        }
        return notes
    }

    private var attachedOrdersText: String? {
        guard let draft = reviewedDraft, draft.hasBracket else { return nil }
        let exitKey = draft.side == .buy ? "ticket.title.sell" : "ticket.title.buy"
        // The limit of an attached stop limit is the one that is sent with it.
        let stopLimit = previewRequest?.bracket?.stopLimitPrice
        let stop = draft.bracketStopPrice.map { price in
            t(exitKey, stopLimit.map { t("review.bracket.stopLimit", phrases.price(price), phrases.price($0)) }
                ?? t("ticket.what.stop", phrases.price(price)))
        }
        let target = draft.bracketTargetPrice.map { t(exitKey, t("ticket.what.limit", phrases.price($0))) }
        switch (stop, target) {
        case (let stop?, let target?): return t("review.bracket.both", stop, target)
        case (let only?, nil), (nil, let only?): return t("review.bracket.one", only)
        case (nil, nil): return nil
        }
    }

    private var outcomeText: String? {
        guard let ticket, ticket.draft.hasBracket else { return nil }
        let parts = [
            ticket.metrics.riskDollars.map { t("review.outcome.stop", KeelFormat.usd(-abs($0))) },
            ticket.metrics.rewardDollars.map { t("review.outcome.target", KeelFormat.usd(abs($0), signed: true)) }
        ].compactMap(\.self)
        let isLimit = ticket.draft.menuEntryId == .limit
        return parts.isEmpty ? nil : t(isLimit ? "review.outcome.noteLimit" : "review.outcome.note", parts.joined(separator: " \u{00B7} "))
    }

    /// Profit or loss of closing at the order's price, before commission.
    var realizedPnL: Double? {
        guard kind == .close, let position = environment.position, let draft = reviewedDraft,
              let price = draft.limitPrice else { return nil }
        let direction = position.quantity > 0 ? 1.0 : -1.0
        return (price - position.averagePrice) * Double(draft.quantity * position.contract.multiplier) * direction
    }

    // MARK: Combination

    public var legs: [OrderReviewLeg] {
        (combo?.legs ?? []).enumerated().map { index, leg in
            OrderReviewLeg(
                id: index,
                side: leg.side,
                isHeld: leg.isHeld,
                sideText: t(leg.isHeld ? "options.leg.held" : leg.side == .buy ? "ticket.side.buy" : "ticket.side.sell"),
                // A sold leg that is held has its minus, as in the list of positions: the line above or below it buys it back.
                quantityText: KeelFormat.integer(leg.isHeld ? leg.quantity : abs(leg.quantity)),
                instrumentText: phrases.legName(leg),
                priceText: leg.price.map { price in
                    guard leg.kind == .option else { return phrases.offset(price) }
                    // The steps that are known are those of the one contract that is reviewed.
                    let isOne = environment.contract.kind == .option
                    return phrases.legPrice(ofOption: price, contract: environment.contract, rule: isOne ? environment.priceIncrementRule : nil)
                } ?? KeelFormat.emDash
            )
        }
    }

    /// Net debit or credit, largest loss and largest gain of the combination.
    public var comboFigures: [OrderReviewRow] {
        guard let summary = combo?.summary else { return [] }
        let unlimited = t("review.combo.unlimited")
        // What it closes was opened before: nothing here knows what was won or lost on it.
        let isClosing = combo?.legs.onlyCloseWhatIsHeld == true
        return [
            OrderReviewRow(
                id: "net",
                label: t(summary.netKind == .credit ? "review.combo.netCredit" : "review.combo.netDebit"),
                value: KeelFormat.usd(abs(summary.net))
            ),
            OrderReviewRow(
                id: "loss",
                label: t("review.combo.largestLoss"),
                value: isClosing ? KeelFormat.emDash : summary.unlimitedLoss ? unlimited : summary.maxLoss.map { KeelFormat.usd(-abs($0)) } ?? KeelFormat.emDash
            ),
            OrderReviewRow(
                id: "gain",
                label: t("review.combo.largestGain"),
                value: isClosing ? KeelFormat.emDash : summary.unlimitedProfit
                    ? unlimited
                    : summary.maxProfit.map { KeelFormat.usd(abs($0), signed: true) } ?? KeelFormat.emDash
            )
        ]
    }

    // MARK: Exercise

    private func exerciseSentence(_ request: OptionExerciseRequest) -> String {
        let name = phrases.contractLabel(request.contract)
        let size = KeelFormat.integer(request.quantity)
        guard request.action == .exercise, let option = request.contract.option else {
            return t("review.exercise.lapse", size, name)
        }
        let shares = KeelFormat.integer(request.quantity * option.multiplier)
        return t(
            option.right == .call ? "review.exercise.buys" : "review.exercise.sells",
            size, name, shares, request.contract.symbol, phrases.price(option.strike)
        )
    }

    /// The instruction, and on a line of its own what it does to shares and cash.
    public var exerciseRows: [OrderReviewRow] {
        guard let exercise, let option = exercise.contract.option else { return [] }
        let isLapse = exercise.action == .lapse
        let shares = exercise.quantity * option.multiplier
        let effect = isLapse ? t("review.exercise.lapseEffect") : t(
            option.right == .call ? "review.exercise.buyEffect" : "review.exercise.sellEffect",
            KeelFormat.integer(shares),
            exercise.contract.symbol,
            phrases.price(option.strike),
            KeelFormat.usd(Double(shares) * option.strike)
        )
        return [OrderReviewRow(
            id: "instruction",
            label: t(isLapse ? "review.exercise.actionLapse" : "review.exercise.actionExercise"),
            value: "\(t("review.exercise.instruction"))\n\(effect)"
        )]
    }

    // MARK: Hours

    /// The trade-date bar and when the order works. A combination and an exercise have none.
    public var hours: OrderReviewHoursSection? {
        guard let draft = reviewedDraft, kind != .combo else { return nil }
        let schedule = environment.schedule
        let coverage = schedule.coverage(
            for: draft.fillingHours, tif: draft.tif, tradeDate: schedule.workingDay(for: draft.fillingHours, from: environment.now),
            now: environment.now
        )
        let isOpen = coverage.nowPosition.map { position in
            coverage.segments.contains { $0.isCovered && $0.from <= position && position < $0.to }
        } ?? false
        let timing = OrderDescriber.timing(of: draft, schedule: schedule, now: environment.now)
        return OrderReviewHoursSection(
            bar: draft.isOption ? nil : phrases.coverageBar(of: draft, hours: draft.tradingHours, schedule: schedule, now: environment.now),
            status: hasFailedAsSent && kind != .modify
                ? t(isAnswerUnknown ? "review.hours.unknown" : "review.hours.notWorking")
                : environment.statusInHalt(phrases.text(timing.sentence), of: timing.sentence),
            isWaiting: hasFailedAsSent || environment.isHalted || !isOpen || timing.waitsForTime || draft.tif == .opg
        )
    }

    // MARK: Preview and Buttons

    public var warnings: [OrderReviewWarningRow] {
        arming.warnings.map {
            OrderReviewWarningRow(
                id: $0.id,
                text: $0.text,
                mustTick: $0.mustTick,
                isTicked: arming.tickedWarningIds.contains($0.id),
                isBlocking: $0.isBlocking
            )
        }
    }

    public var preview: OrderReviewPreviewSection {
        var marginRows: [OrderReviewMarginRow] = []
        var lines: [OrderReviewRow] = []
        var outside: String?
        var refusal: OrderPreviewRefusal?
        func commission(_ low: Double?, _ high: Double?) -> OrderReviewRow {
            OrderReviewRow(id: "commission", label: t("ticket.impact.commission"), value: phrases.commission(low, high))
        }
        switch answer {
        case .asking:
            break
        case .refused(let reason):
            refusal = reason
        case .notNeeded:
            lines.append(OrderReviewRow(
                id: "commission",
                label: t("ticket.impact.commission"),
                value: exercise?.action == .lapse ? t("review.preview.none") : t("review.preview.about", KeelFormat.usd(0))
            ))
        case .estimated:
            lines.append(OrderReviewRow(
                id: "buyingPower",
                label: t("review.preview.buyingPower"),
                value: KeelFormat.usd(combo?.summary.buyingPower ?? 0)
            ))
            if let draft = reviewedDraft {
                let estimate = TicketCalculator.estimateWhatIf(draft, quote: quoteAtReview, account: environment.account, now: environment.now)
                lines.append(commission(estimate.commissionMin, estimate.commissionMax))
            }
        case .ready(let preview):
            marginRows = self.marginRows(preview)
            lines.append(commission(preview.commissionMin ?? preview.commission, preview.commissionMax ?? preview.commission))
            if marginRows.isEmpty {
                lines.append(OrderReviewRow(id: "margin", label: t("review.preview.margin"), value: t("review.preview.noMargin")))
            }
            if kind != .combo, let draft = reviewedDraft, !draft.isOption, draft.fillingHours != .regular {
                outside = preview.initMarginAfterOutsideRth.map { t("review.preview.outside", KeelFormat.usd($0)) }
            }
            if kind == .modify, !marginRows.isEmpty {
                outside = Self.sentences([outside, t("review.preview.countsTwice")].compactMap(\.self), environment.localizer)
            }
        }
        return OrderReviewPreviewSection(
            caption: wasRefusedAsSent ? t("review.refusedAsSent")
                : hasFailedAsSent && refusal != nil ? t("review.failedAsSent")
                : answer == .estimated ? t("review.preview.comboCaption")
                // IBKR gives no preview of an exercise: what stands there is Keel's own.
                : answer == .notNeeded ? t("phrase.estimate") : environment.previewName,
            askingText: answer == .asking ? t(isWithoutLimit ? "close.preview.waits" : "review.preview.asking") : nil,
            marginHeads: marginRows.isEmpty ? [] : ["before", "change", "after"].map { t("review.preview.\($0)") },
            marginRows: marginRows,
            lines: lines,
            outsideHoursText: outside,
            refusalText: refusal?.text,
            fixes: (refusal?.suggestedHoursChoices ?? []).map {
                OrderReviewFix(id: $0, title: t("review.fix.\($0.rawValue)"))
            },
            askAgainTitle: refusal == nil ? nil : canReviewAgain ? t("late.reviewAgain") : canAskAgain ? t("sent.preview.askAgain") : nil,
            askAgainText: refusal != nil && canAskAgain ? t("sent.preview.nothingSent") : nil,
            cannotSendText: !isRefusalComplete && !canAskAgain && !canReviewAgain && refusal.map { $0.suggestedHoursChoices.isEmpty } == true && suggestedQuantity == nil
                ? t("review.preview.cannotSend") : nil,
            suggestionText: suggestedQuantity.map { t("review.preview.suggested", KeelFormat.integer($0)) },
            useSuggestionTitle: suggestedQuantity == nil ? nil : t("review.preview.useSuggested"),
            isSuggestionEnabled: !arming.isSending
        ).offering(canEnterClosingPrice ? (t("notKnown.close.enterPrice"), t("notKnown.close.enterPriceText")) : nil)
    }

    /// `If it fills` below the review. Once IB has answered, its figure stands in both places under its name; until then the
    /// figure is Keel's and says so. What the form left to the preview is filled in with the answer, or said to be missing.
    public var impactCells: [TicketImpactCell] {
        // What the form leaves to its place under the margin stands here under each figure that IBKR's answer replaces.
        let cells = (ticket?.footer.cells ?? []).map { cell in
            guard ["buyingPower", "commission"].contains(cell.id), cell.detail.isEmpty, cell.value != KeelFormat.emDash else { return cell }
            return TicketImpactCell(id: cell.id, title: cell.title, value: cell.value, detail: t("phrase.estimate"), tone: cell.tone)
        }
        let preview: OrderWhatIfPreview?
        switch answer {
        case .ready(let ready): preview = ready
        case .refused: preview = nil
        case .asking, .notNeeded, .estimated: return cells
        }
        func filled(_ cell: TicketImpactCell, _ value: String?) -> TicketImpactCell {
            TicketImpactCell(
                id: cell.id,
                title: cell.title,
                value: value ?? KeelFormat.emDash,
                detail: value != nil ? environment.previewName : preview == nil ? "" : t("review.impact.noFigure"),
                tone: cell.tone
            )
        }
        let change = preview.flatMap { OrderEstimates.change($0.initMarginChange, $0.initMarginBefore, $0.initMarginAfter) }
        let shown = cells.map { cell in
            switch cell.id {
            case "margin":
                guard change != nil || cell.value == t("ticket.impact.inReview") else { return cell }
                return filled(cell, change.map { KeelFormat.signed($0) })
            case "buyingPower":
                // Without an answer Keel's own estimate stays. With one it goes, also when IBKR left out what it could be reckoned from.
                guard let preview else { return cell }
                return filled(cell, OrderEstimates.buyingPower(of: environment.account, after: preview).map { KeelFormat.decimal($0) })
            case "commission":
                let low = preview?.commissionMin ?? preview?.commission, high = preview?.commissionMax ?? preview?.commission
                guard low != nil || high != nil else { return cell }
                return filled(cell, phrases.commission(low, high))
            default:
                return cell
            }
        }
        // IBKR sends it for few orders: the line comes with the figure, and before that nothing promises one (`REH-O16`).
        guard let ticket, ticket.draft.tradingHours != .regular, !cells.isEmpty, let outside = preview?.initMarginAfterOutsideRth else { return shown }
        return shown + [TicketImpactCell(
            id: "outsideMargin", title: t("ticket.impact.outsideMargin"), value: KeelFormat.usd(outside), detail: environment.previewName, tone: .neutral
        )]
    }

    private func marginRows(_ preview: OrderWhatIfPreview) -> [OrderReviewMarginRow] {
        func row(_ id: String, _ before: Double?, _ change: Double?, _ after: Double?) -> OrderReviewMarginRow? {
            guard let change = OrderEstimates.change(change, before, after) else { return nil }
            return OrderReviewMarginRow(
                id: id,
                label: t("review.preview.\(id)"),
                before: KeelFormat.decimal(before),
                change: KeelFormat.signed(change),
                after: KeelFormat.decimal(after)
            )
        }
        return [
            row("initial", preview.initMarginBefore, preview.initMarginChange, preview.initMarginAfter),
            row("maintenance", preview.maintMarginBefore, preview.maintMarginChange, preview.maintMarginAfter),
            row("equity", preview.equityWithLoanBefore, preview.equityWithLoanChange, preview.equityWithLoanAfter)
        ].compactMap(\.self)
    }

    public var footer: OrderReviewFooterSection {
        let isArmed = arming.isArmed
        let isWaitingInDemo = isDemo && arming.previewPhase == .asking && arming.statusReason.hasPrefix("Waiting for the IB preview")
        let isWaitingInUnsteadyPrice = kind == .exercise && isExercisePriceUnsteady
            && !arming.isSending && arming.tradingBlockedReason == nil && arming.refusalText == nil
            && !arming.hasBlockingWarning && arming.problems.isEmpty && arming.previewPhase == .ready
            && !arming.hasWaitedArmingDelay
        let status = isArmed ? ""
            : arming.isSending && kind == .close && !cancelledOrders.isEmpty ? t("close.sending", names(of: cancelledOrders))
            : isWaitingInDemo ? t("review.preview.demo.waiting")
            : isWaitingInUnsteadyPrice ? t("review.exercise.priceUnsteady", environment.contract.symbol)
            : phrases.text(arming.statusReason)
        return OrderReviewFooterSection(
            statusText: arming.refusalText == nil ? status : "",
            cancelTitle: t(canBeLeft ? "closing.action.leave" : "review.action.cancel"),
            confirmTitle: t(arming.isSending
                ? "review.action.sending"
                : isLive ? "review.action.confirmLive" : "review.action.confirm"),
            confirmHelp: isArmed ? t("review.action.confirmHelp") : status,
            isConfirmEnabled: isArmed,
            isCancelEnabled: !arming.isSending || canBeLeft,
            isLive: isLive
        )
    }
}
