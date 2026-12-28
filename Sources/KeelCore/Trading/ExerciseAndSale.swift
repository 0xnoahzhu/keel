import Foundation
import KeelDomain
import KeelStorage

// An exercise and a sale of the same contracts (A104): what an exercise gives away, which sale it stands in the way of, and the word in
// the row of the position until IBKR has worked on it.

/// Freshness of the underlying stock price backing an exercise review (`A180`).
enum ExerciseStockPriceFreshness: Sendable, Hashable {
    enum Regime: Sendable, Hashable {
        case missing
        case live
        case delayed(hasTime: Bool)
        case old(hasTime: Bool)
    }

    case live
    case delayed(Date?)
    case old(Date?)

    var regime: Regime {
        switch self {
        case .live: .live
        case .delayed(let moment): .delayed(hasTime: moment != nil)
        case .old(let moment): .old(hasTime: moment != nil)
        }
    }
}

/// Stock price and freshness used by the exercise review comparison (`A180`).
struct ExerciseStockPrice: Sendable, Hashable {
    let value: Double
    let freshness: ExerciseStockPriceFreshness
}

extension OrderReviewViewModel {
    /// The lines of an exercise whose amounts follow the market. Their tick stays while only the amounts change.
    static let exerciseLinesWithPrices: Set<String> = ["exerciseLoss", "exerciseSale", "exerciseMoney"]

    /// Warning shown whenever Keel has no usable stock price to compare an exercise or lapse with (`A180`).
    public static let exerciseNoStockPriceId = "exerciseNoStockPrice"

    private func words(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }

    /// Orders that sell the same contracts go on working at IBKR while the exercise waits for the evening.
    var saleBesideExerciseWarning: [ReviewWarning] {
        guard let exercise, exercise.action == .exercise else { return [] }
        // The leg of a strategy sells them as well.
        let sales = otherOrders.filter { $0.remaining(.sell, of: exercise.contract) > 0 }
        let selling = sales.reduce(Decimal.zero) { $0 + $1.remaining(.sell, of: exercise.contract) }
        let excess = Decimal(exercise.quantity + environment.exercisesSentToday) + selling - heldAtReview
        guard selling > 0, excess > 0 else { return [] }
        return [ReviewWarning(
            id: "exerciseOnSale",
            text: words("review.exercise.onSale", Self.names(of: sales, phrases: environment.phrases), KeelFormat.quantity(excess)),
            mustTick: true
        )]
    }

    /// What the same contracts bring when they are sold at the bid, beside what the exercise makes of them. The bid is no price of an order:
    /// nothing is sent with it.
    var soldInsteadWarning: [ReviewWarning] {
        guard let exercise, let option = exercise.contract.option else { return [] }
        guard let quote = quoteAtReview, let bid = quote.bid, bid.isFinite, bid > 0 else {
            return [ReviewWarning(id: "exerciseSale", text: words("review.exercise.noBid"), mustTick: false)]
        }
        let units = Double(exercise.quantity * option.multiplier)
        let brings = bid * units
        // After the close of the options the bid is the one of their last session, whether or not IBKR marks it.
        let isOfNow = quote.standstill == nil && !quote.feedKind.isFrozen && environment.schedule.session(at: environment.now).isOpen
        let sold = words(
            isOfNow ? "review.exercise.sold" : "review.exercise.soldLast",
            KeelFormat.price(bid, isOption: true), KeelFormat.usd(brings)
        )
        let effect: String
        var gives = true
        if exercise.action == .lapse {
            effect = words("review.exercise.soldLapse")
        } else if let last = priceOfStock(exercise.contract.symbol) {
            let worth = max(0, option.right == .call ? last - option.strike : option.strike - last) * units
            gives = brings - worth >= 0.005
            effect = gives
                ? words("review.exercise.soldExercise", KeelFormat.usd(worth), KeelFormat.usd(brings - worth))
                : words("review.exercise.soldNoMore", KeelFormat.usd(worth))
        } else {
            // Without the price of the stock nobody can say whether that is a loss.
            effect = words("review.exercise.soldUnknown")
            gives = false
        }
        // The line above asks for a tick already when the exercise loses money against the stock.
        if !exerciseLossWarnings.isEmpty { gives = false }
        let since = quote.standstill.map { environment.localizer.standingHelp($0, now: environment.now) }
        let gap = environment.localizer.language == .simplifiedChinese ? "" : " "
        return [ReviewWarning(id: "exerciseSale", text: [sold, effect, since].compactMap(\.self).joined(separator: gap), mustTick: gives)]
    }

    /// The price of the stock behind an option: its own quote, else the one IBKR reckoned the option from.
    func priceOfStock(_ symbol: String) -> Double? {
        stockPriceForExercise(symbol)?.value
    }

    /// The stock price used to judge an exercise or lapse, together with whether it is live, delayed, or old and its real moment (`A180`).
    func stockPriceForExercise(_ symbol: String) -> ExerciseStockPrice? {
        let stock = environment.conditionContracts.first { $0.symbol == symbol && $0.kind != .option }
        if let quote = stock.flatMap({ environment.conditionQuotes[$0.id] }),
           let last = quote.last, last.isFinite, last > 0 {
            let schedule = environment.stockSchedule ?? stock?.sessionSchedule() ?? .usEquities
            return ExerciseStockPrice(
                value: last,
                freshness: Self.freshness(of: quote, schedule: schedule, now: environment.now, isFrozen: environment.frozenSince != nil)
            )
        }
        if let optionQuote = quoteAtReview,
           let last = optionQuote.greeks?.underlyingPrice, last.isFinite, last > 0 {
            return ExerciseStockPrice(
                value: last,
                freshness: Self.freshnessOfOptionUnderlying(
                    of: optionQuote, schedule: environment.schedule, now: environment.now, isFrozen: environment.frozenSince != nil
                )
            )
        }
        return nil
    }

    /// Regime of the stock price currently backing an exercise review; changes here require re-arming (`A180`).
    var exerciseStockPriceRegime: ExerciseStockPriceFreshness.Regime {
        guard let symbol = exercise?.contract.symbol else { return .missing }
        return stockPriceForExercise(symbol)?.freshness.regime ?? .missing
    }

    /// How old the price of the stock is that an exercise is judged by, for the chart that shows the same price beside it: the longer text
    /// first, none for a price of now. `stands` says that the price is marked as frozen there (`A184`).
    public func exerciseStockPriceAge(stands: Bool) -> [String] {
        guard let symbol = exercise?.contract.symbol, let freshness = stockPriceForExercise(symbol)?.freshness else { return [] }
        switch freshness {
        case .live: return []
        case .delayed: return [words("phrase.delayed")]
        case .old(let moment):
            return (moment.map { [words("phrase.asOf", environment.localizer.standingTime($0, now: environment.now))] } ?? [])
                + (stands ? [words("phrase.frozen")] : [])
        }
    }

    /// Classifies whether a stock quote's price is live, delayed, or old from what Keel really knows without inventing a time (`A180`).
    static func freshness(
        of quote: Quote, schedule: SessionSchedule, now: Date, isFrozen: Bool
    ) -> ExerciseStockPriceFreshness {
        if quote.feedKind.isDelayed {
            // For delayed data, standstill arrival time is not when the delayed trade happened; only lastTradeTimestamp is real.
            return .delayed(quote.lastTradeTimestamp)
        }
        let knownMoment = quote.lastTradeTimestamp ?? quote.standstill?.since
        if quote.feedKind.isFrozen || quote.standstill != nil || isFrozen {
            return .old(knownMoment)
        }
        let sessionNow = schedule.session(at: now)
        if !sessionNow.isOpen {
            return .old(quote.lastTradeTimestamp)
        }
        if let tradeTime = quote.lastTradeTimestamp, tradeTime < now,
           schedule.tradeDate(at: tradeTime) < schedule.tradeDate(at: now) || schedule.session(at: tradeTime) != sessionNow {
            return .old(tradeTime)
        }
        return .live
    }

    /// Classifies `greeks.underlyingPrice` on an option quote without ever using the option's own `lastTradeTimestamp` (`A180`).
    static func freshnessOfOptionUnderlying(
        of quote: Quote, schedule: SessionSchedule, now: Date, isFrozen: Bool
    ) -> ExerciseStockPriceFreshness {
        if quote.feedKind.isDelayed {
            return .delayed(nil)
        }
        if quote.feedKind.isFrozen || quote.standstill != nil || isFrozen || !schedule.session(at: now).isOpen {
            return .old(quote.standstill?.since)
        }
        return .live
    }

    /// Formats the loss warning for an exercise or lapse, naming the real moment or delayed/unknown status for any old price (`A180`).
    func exerciseLossText(
        symbol: String, stock: ExerciseStockPrice, right: OptionRight, isLapse: Bool, loss: Double
    ) -> String {
        let price = environment.phrases.price(stock.value)
        let dollars = KeelFormat.usd(loss)
        switch stock.freshness {
        case .live:
            let key = isLapse ? "review.exercise.lapseLoss"
                : right == .call ? "review.exercise.buyLoss" : "review.exercise.sellLoss"
            return words(key, symbol, price, dollars)
        case .old(let moment):
            let clause = exerciseLossClause(right: right, isLapse: isLapse, dollars: dollars)
            if let moment {
                return words("review.exercise.oldAt", symbol, price, exercisePriceMoment(moment), clause)
            }
            return words("review.exercise.oldUnknownTime", symbol, price, clause)
        case .delayed(let moment):
            let clause = exerciseLossClause(right: right, isLapse: isLapse, dollars: dollars)
            if let moment {
                return words("review.exercise.delayedAt", symbol, price, exercisePriceMoment(moment), clause)
            }
            return words("review.exercise.delayedUnknownTime", symbol, price, clause)
        }
    }

    private func exerciseLossClause(right: OptionRight, isLapse: Bool, dollars: String) -> String {
        let key = isLapse ? "review.exercise.loss.lapse"
            : right == .call ? "review.exercise.loss.buy" : "review.exercise.loss.sell"
        return words(key, dollars)
    }

    private func exercisePriceMoment(_ since: Date) -> String {
        let loc = environment.localizer
        let then = loc.clock.wallTime(of: since)
        let today = loc.clock.wallTime(of: environment.now).date
        let time = loc.formattedTimeWithZone(of: since)
        if then.date == today {
            return words("review.exercise.moment.today", time)
        }
        let names = WorkspaceDayNames(language: loc.language)
        let isRecentPast = (1...6).contains { today.addingCalendarDays(-$0) == then.date }
        let day = isRecentPast
            ? names.longWeekday(then.date)
            : then.date.year == today.year
                ? names.date(then.date)
                : names.translated("\(then.date.shortLabel) \(then.date.year)")
        return words("review.exercise.moment.day", day, time)
    }

    /// Selling contracts whose exercise or lapse IBKR has not worked on yet: the row still shows all of them.
    func exerciseBesideSaleWarning(_ draft: OrderDraft) -> [ReviewWarning] {
        let sent = environment.exercisesSentToday
        guard sent > 0, draft.isOption, draft.side == .sell, environment.heldQuantity > 0,
              Decimal(draft.quantity + sent) > environment.heldQuantity else { return [] }
        return [exerciseSentWarning]
    }

    /// The position stays as it was until IBKR has worked on it: without this line a review would not say that it was sent before.
    var exerciseSentWarning: ReviewWarning {
        ReviewWarning(id: "exerciseSent", text: environment.exerciseSentText, mustTick: true)
    }
}

extension OrderTicketEnvironment {
    /// `"An exercise or lapse of 3 of these contracts was already sent today. …"`
    var exerciseSentText: String {
        localizer.format(
            areExercisesOfToday ? "review.exercise.alreadySent" : "review.exercise.sentBefore", KeelFormat.integer(exercisesSentToday)
        )
    }
}

extension KeelStore {
    /// `Exercise sent` in the row of a position, until IBKR has worked on it, and what that means. `nil` for any other position, and while
    /// a past day is replayed.
    func exerciseTag(of contract: Contract, held: Decimal) -> (text: String, help: String)? {
        guard contract.kind == .option, !trading.sentExercises.isEmpty, !replayEngine.isReplaying else { return nil }
        let key = contract.holdingKey
        let sent = openExercises(of: shownAccount) { $0.holdingKey == key ? held : nil }.filter { $0.request.contract.holdingKey == key }
        guard !sent.isEmpty else { return nil }
        let count = sent.reduce(0) { $0 + $1.request.quantity }
        let word = sent.allSatisfy { $0.request.action == .lapse } ? "lapse" : "exercise"
        let today = EasternWallTime(date: clock.now).calendarDate
        let isToday = sent.allSatisfy { EasternWallTime(date: $0.sentAt).calendarDate == today }
        return (
            Decimal(count) >= held
                ? localizer.string("portfolio.tag.\(word)Sent") : localizer.format("portfolio.tag.\(word)SentSome", KeelFormat.integer(count)),
            localizer.format(isToday ? "review.exercise.alreadySent" : "review.exercise.sentBefore", KeelFormat.integer(count))
        )
    }
}

// MARK: - Prices of Legs

extension TradingPhrases {
    /// The price of one leg, in the steps of its contract where IBKR has told them, else to the cent: `9.68`, `0.74`.
    func legPrice(ofOption price: Double, contract: Contract?, rule: PriceIncrementRule?) -> String {
        var shown = OrderPriceGrid.snap(price, increment: 0.01)
        if let contract, let rule { shown = OrderPriceGrid.snap(price, contract: contract, rule: rule) }
        return KeelFormat.decimal(shown, decimals: 2)
    }
}

// MARK: - After a Strategy Was Sent

/// A strategy that has just gone out, for the builder that it came from.
public struct SentStrategy: Sendable, Hashable {
    public let orderId: String
    public let subject: ComboReviewSubject
}

extension KeelStore {
    /// The strategy that was sent last for `symbol`. It is given out once: the builder that takes it empties itself.
    public func takeSentStrategy(of symbol: String) -> SentStrategy? {
        guard let sent = trading.sentStrategy, sent.subject.draft.contract.symbol == symbol else { return nil }
        trading.sentStrategy = nil
        return sent
    }
}

extension StrategyBuilderViewModel {
    /// The strategy left for IBKR. Its legs go, so that they are not sent twice, and `Undo` brings them back as a draft. Legs that were
    /// changed since stay.
    public mutating func clear(after sent: SentStrategy) -> StrategyNote? {
        func traded(_ legs: [StrategyLeg]) -> [String] { legs.filter { !$0.isHeld }.map { "\($0.mergeKey) \($0.quantity)" }.sorted() }
        guard hasLegs, traded(legs) == traded(sent.subject.legs), let note = clear() else { return nil }
        return StrategyNote(text: environment.localizer.string("options.note.sent"), undoLabel: note.undoLabel, before: note.before)
    }
}

extension KeelStore {
    /// The note of `entry` goes, and its `Undo` with it, from the menu too: what it would bring back is older than what stands there now.
    public func forgetInlineNote(_ entry: Int, in area: UndoArea) async {
        await undoStack.forgetNote(entry, in: area)
        await refreshUndoSnapshot()
        bumpVersion()
    }
}
