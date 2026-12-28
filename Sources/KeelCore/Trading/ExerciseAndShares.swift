import Foundation
import KeelDomain

// The shares that an exercise buys or sells (A114): what is held of them, and which orders trade them as well. And the words about an
// exercise that was sent, or of which nobody knows whether it arrived.

/// What else touches the shares of an option that is exercised.
struct SharesBesideExercise: Sendable, Hashable {
    var held = Decimal.zero
    /// The working orders that sell these shares, and those that buy them.
    var selling: [Order] = []
    var buying: [Order] = []
    /// What the exercises of puts will sell in the evening that were sent already.
    var soldByPuts = Decimal.zero
    /// The calls of this symbol that were sold, and what stands behind them.
    var cover: SoldCallCover?
}

extension KeelStore {
    func sharesBesideExercise(of contract: Contract) -> SharesBesideExercise {
        let symbol = contract.symbol
        let positions = effectivePositions
        let orders = effectiveOpenOrders.filter { $0.status.isWorking && $0.isOnShares && !$0.isCombo && $0.contract.symbol == symbol }
            .sorted { $0.id < $1.id }
        let puts = openExercises(of: shownAccount) { option in
            positions.first { $0.contract.holdingKey == option.holdingKey }?.quantity ?? (arePositionsKnown ? 0 : nil)
        }.filter { $0.request.action == .exercise && $0.request.contract.symbol == symbol && $0.request.contract.option?.right == .put }
        return SharesBesideExercise(
            held: positions.filter { $0.contract.symbol == symbol && $0.contract.kind != .option }.reduce(0) { $0 + $1.quantity },
            selling: orders.filter { $0.side == .sell },
            buying: orders.filter { $0.side == .buy },
            soldByPuts: puts.reduce(0) { $0 + Decimal($1.request.quantity * ($1.request.contract.option?.multiplier ?? 100)) },
            cover: SoldCallCover(of: symbol, positions: positions, workingOrders: effectiveOpenOrders)
        )
    }
}

extension OrderReviewViewModel {
    private func say(_ id: String, _ key: String, _ arguments: String...) -> ReviewWarning {
        ReviewWarning(id: id, text: environment.localizer.format(key, arguments: arguments), mustTick: true)
    }

    /// A put sells the shares: more than are held make a short position, and orders that sell them too, or calls that count on them, are
    /// named. A call bought against a short position is the mirror.
    var sharesOfExerciseWarning: [ReviewWarning] {
        guard let exercise, exercise.action == .exercise, let option = exercise.contract.option else { return [] }
        let beside = environment.sharesBesideExercise, symbol = exercise.contract.symbol
        let shares = Decimal(exercise.quantity * option.multiplier)
        var lines: [ReviewWarning] = []
        if option.right == .put {
            let held = max(0, beside.held)
            // The orders come on top of what the exercise alone does.
            let sold = shares + beside.soldByPuts, short = min(shares, sold - held)
            if short > 0 {
                lines.append(say(
                    "exerciseShort", "exercise.put.short", KeelFormat.quantity(shares), symbol, KeelFormat.quantity(beside.held), KeelFormat.quantity(short)
                ))
            }
            let selling = beside.selling.reduce(Decimal.zero) { $0 + $1.remainingQuantity }
            if selling > 0, sold + selling > held {
                lines.append(say(
                    "exerciseWorking", "exercise.put.working", Self.names(of: beside.selling, phrases: environment.phrases),
                    KeelFormat.quantity(sold + selling - held)
                ))
            }
            let calls = beside.cover?.callsLeftNaked(after: [.stock(quantity: -shares.wholeShares, price: nil, symbol: symbol)]) ?? 0
            if calls > 0 {
                lines.append(say("exerciseCalls", calls == 1 ? "became.calls.one" : "became.calls.many", KeelFormat.integer(calls), symbol))
            }
        } else if beside.held < 0 {
            let buying = beside.buying.reduce(Decimal.zero) { $0 + $1.remainingQuantity }
            if buying > 0, shares + buying > -beside.held {
                lines.append(say(
                    "exerciseWorking", "exercise.call.working", Self.names(of: beside.buying, phrases: environment.phrases),
                    KeelFormat.quantity(shares + buying + beside.held)
                ))
            }
        }
        return lines
    }

    /// Selling shares that an exercise of puts sells as well this evening.
    func saleBesidePutExerciseWarning(_ draft: OrderDraft) -> [ReviewWarning] {
        let sold = environment.sharesBesideExercise.soldByPuts, held = environment.heldQuantity
        guard sold > 0, !draft.isOption, !draft.isCombo, draft.side == .sell, held > 0, Decimal(draft.quantity) + sold > held else { return [] }
        return [say(
            "putExercise", "exercise.sale.putSent", KeelFormat.quantity(sold), draft.contract.symbol,
            KeelFormat.quantity(Decimal(draft.quantity) + sold - held)
        )]
    }
}

extension KeelStore {
    /// IBKR confirms no exercise. The bell keeps that one was sent, and says when nobody knows whether it arrived.
    func tellOfExercise(_ exercise: OptionExerciseRequest, isLost: Bool) async {
        let english = Localizer.english
        let word = exercise.action == .lapse ? "lapse" : "exercise"
        await deliverCategoryNotification(
            preferenceKind: isLost ? .reject : .order,
            soundCue: isLost ? .reject : .order,
            owner: .account(exercise.accountId),
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "ex"),
                timestamp: clock.now,
                kind: .order,
                symbol: exercise.contract.symbol,
                title: english.format("notifications.fact.\(word)\(isLost ? "Lost" : "Sent")", exercise.name),
                body: english.string(isLost ? "exercise.lost.text" : "exercise.sent.text"),
                destination: "positions",
                actionLabel: "Show in Positions",
                needsAction: isLost,
                isUnread: true
            )
        )
    }

    /// `It is the only stop of your 400 AMD.` in the question before a stop is cancelled.
    func onlyStopWords(of order: Order) -> String? {
        // A stop whose cancel is on its way protects nothing any more.
        let going = ordersWithOpenCancel.map(\.id) + liveOpenOrders.filter { $0.status == .pendingCancel }.map(\.id)
        guard order.isProtectiveStopOrder, !OrderWaitingReason.hasChildHold(order.whyHeld),
              isHeldWithoutStop(order.contract, exit: order.side, besides: [order.id] + going) == true,
              let held = livePositions.first(where: { $0.contract.holdingKey == order.contract.holdingKey })?.quantity else { return nil }
        return localizer.format("cancelone.onlyStop", KeelFormat.quantity(abs(held)), tradingPhrases.contractLabel(order.contract))
    }

    /// All that the question before a cancel says besides what is cancelled. As long as the positions or the orders are not known, nobody
    /// can tell whether there is something to say.
    func warningBeforeCancel(of order: Order) -> CancelWarning {
        if let words = [wordsBeforeCancel(of: order), onlyStopWords(of: order)].compactMap(\.self).joined(separator: "\n\n").nilWhenEmpty {
            return .words(words)
        }
        return arePositionsKnown && areOrdersKnown ? .none : .unknown
    }

    /// How much more a working order of the other side trades than the position has. `nil` when it does not, and while nobody knows.
    func moreThanHeld(by order: Order) -> Decimal? {
        guard !order.isCombo, arePositionsKnown || replayEngine.isReplaying,
              let held = effectivePositions.first(where: { $0.contract.holdingKey == order.contract.holdingKey })?.quantity, held != 0,
              order.side == (held > 0 ? .sell : .buy) else { return nil }
        let excess = order.remainingQuantity - abs(held)
        return excess > 0 ? excess : nil
    }

    /// The list of this tab has not come after the connection: `0` would say that there is nothing.
    func isListAwaited(_ tab: PortfolioTabId) -> Bool {
        guard connectionState.isConnected, !replayEngine.isReplaying else { return false }
        return tab == .positions ? !arePositionsKnown : tab == .orders || tab == .cancelled ? !areOrdersKnown : false
    }
}

/// `none`: a plain cancel, the only kind that `Do not ask again today` is for (A171).
enum CancelWarning: Equatable {
    case none, unknown, words(String)

    var words: String? { if case .words(let words) = self { words } else { nil } }
}

extension String {
    var nilWhenEmpty: String? { isEmpty ? nil : self }
}
