import Foundation
import KeelDomain
import KeelStorage

// A stop or a target of another size than the entry it belongs to (A87, REH-O3), and a stop that is gone with its entry (A106). It is Keel
// that sees this, not IBKR: the notice says so and stands under Needs Action until it is no longer true. What IBKR does with the parts of an
// entry whose size is changed, or that ends with a part filled, is not measured: Keel looks at them, whichever way it goes.

/// An entry whose stop and target are looked at some seconds after something has happened to it.
struct WatchedEntry: Sendable {
    var since: Date
    /// It works no more: one look is left.
    var hasEnded = false
}

extension KeelStore {
    /// A stop that ends within this time of its entry has gone with it.
    static let secondsWithTheEntry = 60.0
    private static let partsPrefix = "parts-"
    private static let partsFilledPrefix = "parts-filled-"
    private static let stopGonePrefix = "stop-gone-"

    /// Whether an order is the stop or the target of this entry. The finished orders of IBKR name their entry by its permanent number only.
    static func isPart(_ order: Order, of entry: Order) -> Bool {
        guard order.contract.holdingKey == entry.contract.holdingKey else { return false }
        if let parent = order.parentPermId, let own = entry.permId { return parent == own }
        return entry.orderId != 0 && order.parentId == entry.orderId && order.clientId == entry.clientId
    }

    /// Every order that hangs on this entry, also one that has ended.
    private func family(of entry: Order) -> [CompletedOrder] {
        let open = liveOpenOrders.filter { Self.isPart($0, of: entry) && $0.status.isWorking }
        // The outcome of an open one is never asked.
        return open.map { CompletedOrder(order: $0) } + liveCompletedOrders.filter { ended in
            Self.isPart(ended.order, of: entry) && !open.contains { $0.id == ended.order.id }
        }
    }

    /// The stops and targets at work that wait for this entry, or that it has set free.
    func parts(of entry: Order) -> [Order] { family(of: entry).map(\.order).filter(\.status.isWorking) }

    /// A part that would not fit: while the entry works the one for another size than the entry, afterwards one that would close more or
    /// less than what is left of what filled.
    private func partOfAnotherSize(of entry: Order) -> Order? {
        if entry.status.isWorking { return parts(of: entry).first { $0.totalQuantity != entry.totalQuantity } }
        let left = leftToProtect(of: entry)
        return parts(of: entry).first { $0.remainingQuantity != left }
    }

    /// How much of what an entry bought or sold its own stop and target have not closed again.
    private func leftToProtect(of entry: Order) -> Decimal {
        entry.filledQuantity - family(of: entry).reduce(0) { $0 + $1.order.filledQuantity }
    }

    /// The size of this entry is being changed, or the entry has ended with a part filled: what becomes of its stop and target is seen
    /// in the lists some seconds later.
    func watchParts(of id: String, in account: AccountNumber) {
        trading.watchedEntries[id] = WatchedEntry(since: clock.now)
        lookAtPartsLater(in: account)
    }

    private func lookAtPartsLater(in account: AccountNumber) {
        let clock = clock
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: .seconds(OrderAnswers.patience))) != nil, let self,
                  // Without a connection the next lists bring the look with them.
                  connectionState.isConnected, await readOrders(of: account) else { return }
            await followPartsOfAnotherSize()
            bumpVersion()
        }
    }

    /// Called after every message about orders: tells of parts of another size and of stops that went with their entry, and a notice is over
    /// when the sizes agree or nothing is left that could differ. A filled entry whose stop is still for another size is told again,
    /// because now that stop can be changed.
    func followPartsOfAnotherSize() async {
        await followPartNotices()
        for ended in liveCompletedOrders where OrderTally(ended.order).isInPart {
            let id = ended.order.id
            guard trading.watchedEntries[id] == nil, !trading.judgedEntries.contains(id), !family(of: ended.order).isEmpty else { continue }
            watchParts(of: id, in: ended.order.accountId)
        }
        guard connectionState.isConnected else { return }
        for (id, watched) in trading.watchedEntries.sorted(by: { $0.key < $1.key }) {
            if let entry = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }) {
                guard isDue(watched), let other = partOfAnotherSize(of: entry) else { continue }
                await tellPartsOfWorkingEntry(entry, other)
            } else if let ended = liveCompletedOrders.first(where: { $0.order.id == id }) {
                guard watched.hasEnded else {
                    // It has just ended: IBKR may still be working on its parts.
                    trading.watchedEntries[id] = WatchedEntry(since: clock.now, hasEnded: true)
                    lookAtPartsLater(in: ended.order.accountId)
                    continue
                }
                // Whether it has a stop is seen when the positions are there too.
                guard isDue(watched), alertWatch.hasLivePositions, alertWatch.hasLiveOrders else { continue }
                trading.watchedEntries[id] = nil
                trading.judgedEntries.insert(id)
                await judge(ended)
            }
        }
    }

    private func isDue(_ watched: WatchedEntry) -> Bool { clock.now.timeIntervalSince(watched.since) >= OrderAnswers.patience - 0.001 }

    /// The last look at an entry that has ended.
    private func judge(_ ended: CompletedOrder) async {
        let entry = ended.order
        guard entry.filledQuantity > 0 else { return }
        if let other = partOfAnotherSize(of: entry) { return await tellPartsAfterFill(of: entry, other) }
        // Its target has closed it: the stop went for the target, and there is nothing left that it should protect.
        guard leftToProtect(of: entry) > 0 else { return }
        // A stop that ended long after its entry was cancelled by somebody, and did not go with it. Without a time nobody knows.
        let stops = family(of: entry).filter { part in
            guard part.order.isProtectiveStopOrder, !part.order.status.isWorking, part.outcome != .filled, part.order.filledQuantity == 0,
                  let its = part.completedAt, let the = ended.completedAt else { return false }
            return abs(its.timeIntervalSince(the)) <= Self.secondsWithTheEntry
        }
        guard let stop = stops.first?.order, isHeldWithoutStop(entry.contract, exit: stop.side) == true,
              // Whoever has heard that the sizes differ has seen to the parts since, perhaps before a start of Keel.
              !isTold(Self.stopGonePrefix, about: entry), !isTold(Self.partsFilledPrefix, about: entry) else { return }
        var notice = OrderNotice(
            .stopGone, OrderTicketViewModel.draft(for: entry), quote: quote(for: entry.contract), tellsOrder: false, orderQuantity: entry.totalQuantity
        )
        notice.take(OrderTally(entry))
        notice.stopsGone = [OrderTicketViewModel.draft(for: stop)]
        await tell(notice, id: Self.stopGonePrefix + entry.id, about: entry, goingTo: entry, destination: "chart")
    }

    // MARK: - The Notices

    private func followPartNotices() async {
        for notice in notificationEntries where notice.id.hasPrefix(Self.partsPrefix) && !notice.isOver && notice.item.needsAction {
            let isAboutFill = notice.id.hasPrefix(Self.partsFilledPrefix)
            let named = String(notice.id.dropFirst(isAboutFill ? Self.partsFilledPrefix.count : Self.partsPrefix.count))
            func isIt(_ order: Order) -> Bool {
                if let told = notice.item.order?.permId, let own = order.permId { return told == own }
                return order.id == named
            }
            if let entry = liveOpenOrders.first(where: { isIt($0) && $0.status.isWorking }) {
                if partOfAnotherSize(of: entry) == nil { await settleParts(notice.id) }
                continue
            }
            // Not in the lists of this moment: nothing is known, and nothing is taken back.
            guard let entry = liveCompletedOrders.first(where: { isIt($0.order) })?.order else { continue }
            let other = partOfAnotherSize(of: entry)
            if isAboutFill, other != nil { continue }
            await settleParts(notice.id)
            guard let other, entry.filledQuantity > 0 else { continue }
            trading.watchedEntries[entry.id] = nil
            trading.judgedEntries.insert(entry.id)
            await tellPartsAfterFill(of: entry, other)
        }
    }

    /// Told already, perhaps before a start of Keel, when the order had another id.
    private func isTold(_ prefix: String, about entry: Order) -> Bool {
        notificationEntries.contains { told in
            guard told.id.hasPrefix(prefix) else { return false }
            if let number = told.item.order?.permId, let own = entry.permId { return number == own }
            return told.id == prefix + entry.id
        }
    }

    private func settleParts(_ id: String) async {
        await log.attempt("settle a notice about a stop of another size") { try await notificationStore.setOver([id: true], in: shownAccount) }
        await refreshNotificationsAndUndoState()
    }

    private func tellPartsOfWorkingEntry(_ entry: Order, _ other: Order) async {
        // Each size is told once: whoever has put the notice away knows it.
        guard trading.toldPartSizes.insert("\(entry.id) \(entry.totalQuantity) \(other.totalQuantity)").inserted else { return }
        let detail = Localizer.english.format(
            "notifications.fact.partsSize", KeelFormat.quantity(other.totalQuantity), KeelFormat.quantity(entry.totalQuantity)
        )
        await tellParts(id: Self.partsPrefix + entry.id, about: entry, goingTo: entry, detail: detail)
    }

    private func tellPartsAfterFill(of entry: Order, _ other: Order) async {
        guard !isTold(Self.partsFilledPrefix, about: entry) else { return }
        let detail = Localizer.english.format(
            "notifications.fact.partsAfterFill", KeelFormat.quantity(entry.filledQuantity), KeelFormat.quantity(other.remainingQuantity)
        )
        await tellParts(id: Self.partsFilledPrefix + entry.id, about: entry, goingTo: other, detail: detail)
    }

    private func tellParts(id: String, about entry: Order, goingTo order: Order, detail: String) async {
        let notice = OrderNotice(
            .partsDiffer, OrderTicketViewModel.draft(for: entry), quote: quote(for: entry.contract), tellsOrder: false, detail: detail,
            orderQuantity: entry.totalQuantity
        )
        await tell(notice, id: id, about: entry, goingTo: order, destination: "orders")
    }

    private func tell(_ notice: OrderNotice, id: String, about entry: Order, goingTo order: Order, destination: String) async {
        var notice = notice
        notice.permId = entry.permId
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        await deliverCategoryNotification(
            preferenceKind: .reject,
            soundCue: .reject,
            owner: .account(entry.accountId),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .order,
                symbol: entry.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: destination,
                actionLabel: destination == "chart" ? "Show Chart" : "Show in Orders",
                facts: Self.orderIdFacts(order),
                needsAction: true,
                isUnread: true,
                order: notice
            )
        )
    }

    // MARK: - Before the Cancel

    /// What the question before the cancel of an order says about its filled part and about its stop and target.
    func wordsBeforeCancel(of order: Order) -> String? {
        let phrases = tradingPhrases
        let names = OrderReviewViewModel.names(of: parts(of: order), phrases: phrases)
        let tally = OrderTally(order)
        let (filled, total) = (KeelFormat.quantity(tally.filled), KeelFormat.quantity(tally.total))
        switch (tally.filled > 0, names.isEmpty) {
        case (false, true): return nil
        case (false, false): return localizer.format("became.cancel.goesToo", names)
        case (true, true): return localizer.format("became.cancel.filled", filled, total)
        case (true, false):
            return phrases.together(
                [localizer.format("became.cancel.filled", filled, total), localizer.format("became.cancel.notKnown", names)],
                isFullWidth: localizer.language == .simplifiedChinese
            )
        }
    }
}
