import Foundation
import KeelDomain
import KeelWire

/// Orders and fills.
extension IBBroker {
    // MARK: - Reading

    public func openOrders(of number: AccountNumber) async -> [Order] { number == account?.accountId ? registry.open : [] }

    public func unshownOpenOrders(of number: AccountNumber) async -> [UnshownOrder] {
        number == account?.accountId ? registry.unshownOpen : []
    }

    public func completedOrders(of number: AccountNumber) async -> [CompletedOrder] {
        number == account?.accountId ? registry.finished : []
    }

    /// The lists of orders as the app is told them. Nothing before the account is known.
    var orderLists: [BrokerEvent] {
        account.map {
            [
                .ordersSnapshot(accountId: $0.accountId, open: registry.open, completed: registry.finished),
                .unshownOrdersUpdated(accountId: $0.accountId, orders: registry.unshownOpen)
            ]
        } ?? []
    }

    /// Publishes the current unshown open orders whenever the active account's set changes (`A230`).
    func publishUnshownIfChanged() {
        guard isLoaded, let accountId = account?.accountId else { return }
        let current = registry.unshownOpen
        guard current != lastUnshownOrders else { return }
        lastUnshownOrders = current
        hub.publish(.unshownOrdersUpdated(accountId: accountId, orders: current))
    }

    public func executions(of number: AccountNumber) async -> [OrderExecution] {
        guard number == account?.accountId else { return [] }
        let now = clock.now
        return fillOrder.compactMap { fills[$0]?.execution }
            .filter { $0.isOfRunningDay(at: now) }
            .sorted { $0.timestamp > $1.timestamp }
    }

    /// The quote at the moment of a fill: the last one IB's history has up to then.
    public func quoteAtFill(contract: Contract, at moment: Date) async -> BidAskSnapshot? {
        guard connection.isConnected, let known = try? await resolved(contract) else { return nil }
        let reqId = await client.allocateRequestId()
        let request = IBHistoricalTicksRequest(
            reqId: reqId, contract: IBContractMapper.wire(known), startDateTime: "", endDateTime: IBTimeText.utc(moment.addingTimeInterval(1)),
            numberOfTicks: 10, whatToShow: "BID_ASK", useRTH: false, ignoreSize: false
        )
        let answer = try? await ask(.reqHistoricalTicks(request), reqId: reqId) { event in
            guard case .historicalTicksBidAsk(let ticks) = event, ticks.reqId == reqId else { return .pass }
            return ticks.isDone ? .takeLast : .take
        }
        let ticks = (answer ?? []).flatMap { event -> [IBHistoricalTickBidAsk] in
            if case .historicalTicksBidAsk(let ticks) = event { ticks.ticks } else { [] }
        }
        guard let tick = ticks.last(where: { Double($0.time) <= moment.timeIntervalSince1970 }) ?? ticks.first,
              tick.priceBid > 0, tick.priceAsk > 0 else { return nil }
        return BidAskSnapshot(
            timestamp: Date(timeIntervalSince1970: TimeInterval(tick.time)), bid: tick.priceBid, ask: tick.priceAsk,
            bidSize: IBOrderMapper.whole(tick.sizeBid) ?? 0, askSize: IBOrderMapper.whole(tick.sizeAsk) ?? 0
        )
    }

    // MARK: - Fills

    @discardableResult
    func readFills() async -> Bool {
        cancelLater(.executions)
        guard clientState.isUpstreamHealthy else { return false }
        let number = loadNumber
        while let running = fillsAsk {
            let isRead = await running.task.value
            if running.loadNumber == number { return isRead }
            guard number == loadNumber, clientState.isUpstreamHealthy else { return false }
        }
        let id = UUID()
        let started = listSequence
        let startedAt = clock.now
        let task = Task {
            let isRead = await self.performFillsRead(for: number, started: started)
            self.endFillsAsk(id)
            return isRead
        }
        fillsAsk = ListAsk(id: id, loadNumber: number, startedAt: startedAt, task: task)
        return await task.value
    }

    private func endFillsAsk(_ id: UUID) {
        if fillsAsk?.id == id { fillsAsk = nil }
    }

    private func performFillsRead(for number: Int, started: Int) async -> Bool {
        guard number == loadNumber, clientState.isUpstreamHealthy else { return false }
        let reqId = await client.allocateRequestId()
        guard number == loadNumber, clientState.isUpstreamHealthy else { return false }
        // Without a filter IB answers with the fills since midnight in New York.
        let answer = try? await ask(.reqExecutions(IBExecutionRequest(reqId: reqId, filter: IBWireExecutionFilter())), reqId: reqId) { event in
            if case .executionDetailsEnd(let end) = event, end.reqId == reqId { return .end }
            return .pass
        }
        guard number == loadNumber else { return false }
        await catchUp()
        guard number == loadNumber else { return false }
        if answer != nil {
            needsFillsRetry = false
            hasReadFills = true
            fillsReadSequence = max(fillsReadSequence, started)
            resolveReadyLostAnswers()
        } else if clientState.isUpstreamHealthy {
            needsFillsRetry = true
        }
        return answer != nil
    }

    /// The part of a fill's id that a correction keeps, and the number of the correction.
    static func fillKey(_ execId: String) -> (key: String, correction: Int) {
        guard let dot = execId.lastIndex(of: "."), let number = Int(execId[execId.index(after: dot)...]) else { return (execId, 0) }
        return (String(execId[..<dot]), number)
    }

    func fillCame(_ event: IBExecutionDetailsEvent) {
        let wire = event.execution
        guard let accountId = account?.accountId, wire.acctNumber == accountId.text else {
            // A Gateway of several accounts tells the fills of all of them.
            log.writeWhenChanged(.order, "fill-of-another-account", of: wire.execId, ["execId": wire.execId, "orderId": wire.orderId])
            return
        }
        // IB reports the fill of a combination once as a whole and once for every leg: the legs are the user-facing fills,
        // while the BAG execution records the combo's own quantity and net price for order reconciliation (`A240`).
        if event.contract.secType.uppercased() == "BAG" {
            guard let moment = IBTimeText.moment(wire.time), let quantity = IBOrderMapper.quantity(wire.shares) else { return }
            registry.learn(permId: wire.permId, clientId: wire.clientId, orderId: wire.orderId)
            let (key, correction) = Self.fillKey(wire.execId)
            if let old = comboFills[key], old.correction > correction { return }
            comboFills[key] = ComboFill(
                permId: wire.permId, clientId: wire.clientId, orderId: wire.orderId, quantity: quantity, price: wire.price,
                timestamp: moment, correction: correction
            )
            reconcileFillsWithRegistry(permId: wire.permId, clientId: wire.clientId, orderId: wire.orderId)
            return
        }
        guard let contract = try? book.resolve(event.contract), let moment = IBTimeText.moment(wire.time),
              let quantity = IBOrderMapper.quantity(wire.shares) else {
            log.missed("a fill that Keel does not take", ["execId": wire.execId, "orderId": wire.orderId, "symbol": event.contract.symbol])
            return
        }
        registry.learn(permId: wire.permId, clientId: wire.clientId, orderId: wire.orderId)
        let (key, correction) = Self.fillKey(wire.execId)
        let old = fills[key]
        // Told again, by a list or with a correction, it is no new one.
        if old == nil { noteFill(of: contract, at: moment) }
        if let old, old.correction > correction { return }
        let schedule = contract.sessionSchedule()
        let isSame = old?.correction == correction
        guard let execution = try? OrderExecution(
            execId: wire.execId, orderId: Int(wire.orderId), clientId: Int(wire.clientId), accountId: accountId, contract: contract,
            side: wire.side.uppercased().hasPrefix("B") ? .buy : .sell, quantity: quantity, price: wire.price, venue: wire.exchange,
            timestamp: moment, session: schedule.session(at: moment).rawValue,
            tradeDayOffset: schedule.tradeDate(at: moment).calendarDays(from: schedule.tradeDate(at: clock.now)),
            commission: isSame ? old?.execution.commission : nil, realizedPnL: isSame ? old?.execution.realizedPnL : nil,
            isLiquidation: wire.isLiquidation, pendingPriceRevision: wire.isPriceRevisionPending
        ) else {
            log.missed("a fill that Keel does not take", ["execId": wire.execId, "orderId": wire.orderId, "symbol": event.contract.symbol])
            return
        }
        if old == nil { fillOrder.append(key) }
        // A fill from before the connection opened is no news, and neither is the correction of one the app has. IB counts in seconds.
        let isNews = moment.addingTimeInterval(1) > firstLoad && (isLoaded || outage != nil)
        fills[key] = Fill(execution: execution.withPermId(Int(wire.permId)), correction: correction, isPublished: old?.isPublished ?? !isNews, told: old?.told)
        reconcileFillsWithRegistry(permId: wire.permId, clientId: wire.clientId, orderId: wire.orderId)
        if fills[key]?.isPublished == false {
            later(.fill(key), after: configuration.commissionSeconds)
        } else if old != nil || isAnnounced {
            // Corrected, or a pre-load fill arriving late after the account was already announced (`A237`).
            publishFill(key, announceUnseen: old == nil && isAnnounced)
            later(.positions)
        }
    }

    /// Whether a fill matches an order identity: by `permId` first, else by `(clientId, orderId)` (`A240`).
    private static func fillMatches(
        entryPermId: Int64?, entryClientId: Int32?, entryOrderId: Int32?,
        fillPermId: Int64?, fillClientId: Int32, fillOrderId: Int32
    ) -> Bool {
        if let entryPermId, entryPermId != 0 {
            if let fillPermId, fillPermId != 0 { return fillPermId == entryPermId }
        }
        guard let entryClientId, let entryOrderId, entryOrderId != 0, fillOrderId != 0 else { return false }
        return entryClientId == fillClientId && entryOrderId == fillOrderId
    }

    /// Deduplicated known fills for `entry` (`A240`): `BAG` executions (or leg-ratio minimum fallback) for combos, `fills` for single orders.
    func fillSummary(for entry: IBOrderRegistry.Entry) -> IBOrderRegistry.FillSummary? {
        if entry.isCombo {
            let matchedBags = comboFills.values.filter {
                Self.fillMatches(
                    entryPermId: entry.permId, entryClientId: entry.clientId, entryOrderId: entry.orderId,
                    fillPermId: $0.permId, fillClientId: $0.clientId, fillOrderId: $0.orderId
                )
            }
            if !matchedBags.isEmpty {
                let totalQty = matchedBags.reduce(Decimal.zero) { $0 + $1.quantity }
                guard totalQty > 0 else { return nil }
                let notional = matchedBags.reduce(0.0) { $0 + NSDecimalNumber(decimal: $1.quantity).doubleValue * $1.price }
                let avg = notional / NSDecimalNumber(decimal: totalQty).doubleValue
                return IBOrderRegistry.FillSummary(
                    filled: totalQty, averagePrice: avg.isFinite && avg > 0 ? avg : nil, latestAt: matchedBags.map(\.timestamp).max()
                )
            }
            // Fallback when only leg executions were received without a BAG summary fill.
            guard !entry.contract.comboLegs.isEmpty else { return nil }
            let matchedLegs = fills.values.map(\.execution).filter {
                Self.fillMatches(
                    entryPermId: entry.permId, entryClientId: entry.clientId, entryOrderId: entry.orderId,
                    fillPermId: $0.permId.map(Int64.init), fillClientId: Int32(clamping: $0.clientId), fillOrderId: Int32(clamping: $0.orderId)
                )
            }
            guard !matchedLegs.isEmpty else { return nil }
            var perLegCounts: [Decimal] = []
            for leg in entry.contract.comboLegs where leg.ratio > 0 {
                let legQty = matchedLegs.filter { $0.contract.conId == Int(leg.conId) }.reduce(Decimal.zero) { $0 + $1.quantity }
                perLegCounts.append(Decimal(NSDecimalNumber(decimal: legQty / Decimal(leg.ratio)).intValue))
            }
            guard let whole = perLegCounts.min(), whole > 0 else { return nil }
            return IBOrderRegistry.FillSummary(filled: whole, averagePrice: nil, latestAt: matchedLegs.map(\.timestamp).max())
        }
        let matched = fills.values.map(\.execution).filter {
            Self.fillMatches(
                entryPermId: entry.permId, entryClientId: entry.clientId, entryOrderId: entry.orderId,
                fillPermId: $0.permId.map(Int64.init), fillClientId: Int32(clamping: $0.clientId), fillOrderId: Int32(clamping: $0.orderId)
            )
        }
        guard !matched.isEmpty else { return nil }
        let totalQty = matched.reduce(Decimal.zero) { $0 + $1.quantity }
        guard totalQty > 0 else { return nil }
        let notional = matched.reduce(0.0) { $0 + NSDecimalNumber(decimal: $1.quantity).doubleValue * $1.price }
        let avg = notional / NSDecimalNumber(decimal: totalQty).doubleValue
        return IBOrderRegistry.FillSummary(
            filled: totalQty, averagePrice: avg.isFinite && avg > 0 ? avg : nil, latestAt: matched.map(\.timestamp).max()
        )
    }

    func fillSummary(forPermId permId: Int64?, clientId: Int32?, orderId: Int32?) -> IBOrderRegistry.FillSummary? {
        if let entry = registry.entry(permId: permId, clientId: clientId, orderId: orderId) {
            return fillSummary(for: entry)
        }
        let matched = fills.values.map(\.execution).filter {
            Self.fillMatches(
                entryPermId: permId, entryClientId: clientId, entryOrderId: orderId,
                fillPermId: $0.permId.map(Int64.init), fillClientId: Int32(clamping: $0.clientId), fillOrderId: Int32(clamping: $0.orderId)
            )
        }
        guard !matched.isEmpty else { return nil }
        let totalQty = matched.reduce(Decimal.zero) { $0 + $1.quantity }
        guard totalQty > 0 else { return nil }
        let notional = matched.reduce(0.0) { $0 + NSDecimalNumber(decimal: $1.quantity).doubleValue * $1.price }
        let avg = notional / NSDecimalNumber(decimal: totalQty).doubleValue
        return IBOrderRegistry.FillSummary(
            filled: totalQty, averagePrice: avg.isFinite && avg > 0 ? avg : nil, latestAt: matched.map(\.timestamp).max()
        )
    }

    /// Corrects an order that was already ended unseen (or ended by fills) when late or corrected fills arrive, with no second message (`A240`).
    private func reconcileFillsWithRegistry(permId: Int64, clientId: Int32, orderId: Int32) {
        guard let entry = registry.entry(permId: permId, clientId: clientId, orderId: orderId),
              let summary = fillSummary(for: entry) else { return }
        guard registry.reconcileFills(
            permId: permId, clientId: clientId, orderId: orderId, summary: summary, at: clock.now, book: book
        ) else { return }
        if isLoaded, isAnnounced, connection.isConnected {
            hub.publish(orderLists)
        }
    }

    func commissionCame(_ report: IBWireCommissionReport) {
        let (key, correction) = Self.fillKey(report.execId)
        guard let fill = fills[key], fill.correction == correction, report.currency.isEmpty || report.currency == "USD",
              let execution = try? OrderExecution(
                id: fill.execution.id, execId: fill.execution.execId, orderId: fill.execution.orderId, clientId: fill.execution.clientId,
                accountId: fill.execution.accountId, contract: fill.execution.contract, side: fill.execution.side,
                quantity: fill.execution.quantity, price: fill.execution.price, venue: fill.execution.venue,
                timestamp: fill.execution.timestamp, session: fill.execution.session, tradeDayOffset: fill.execution.tradeDayOffset,
                commission: report.commissionAndFees, realizedPnL: report.realizedPNL, isLiquidation: fill.execution.isLiquidation,
                pendingPriceRevision: fill.execution.pendingPriceRevision
              ) else {
            log.write(.order, "commission-not-taken", ["execId": report.execId, "knowsTheFill": fills[key] != nil, "currency": report.currency])
            return
        }
        fills[key]?.execution = execution.withPermId(fill.execution.permId)
        publishFill(key)
        later(.positions)
    }

    func publishFill(_ key: String, announceUnseen: Bool = false) {
        guard isLoaded, connection.isConnected, let fill = fills[key], fill.told != fill.execution else { return }
        fills[key]?.told = fill.execution
        guard fill.isPublished else {
            cancelLater(.fill(key))
            fills[key]?.isPublished = true
            hub.publish(.executionRecorded(fill.execution))
            return
        }
        // A fill from before the connection was read by the app with the list of the fills, unless it arrived late (`A237`).
        if fill.told != nil || announceUnseen { hub.publish(.executionUpdated(fill.execution)) }
    }

    /// What the fills of today earned on a contract, from their commission reports. `nil` without one.
    func realizedToday(_ contract: Contract) -> Double? {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        let earned = fills.values.filter {
            $0.execution.contract.id == contract.id && SessionSchedule.usEquities.tradeDate(at: $0.execution.timestamp) == today
        }.compactMap(\.execution.realizedPnL)
        return earned.isEmpty ? nil : earned.reduce(0, +)
    }

    // MARK: - Lists of orders

    /// Asks for the open orders of every program and looks which ones are gone.
    ///
    /// A list that is running in was asked for before the caller had a question: it is answered by the next one, together with
    /// everybody else who asks in the meantime.
    @discardableResult
    func sweepOpenOrders() async -> Bool {
        if let last = lastSweep, !last.hasBegun { return await last.task.value }
        let (id, before) = (UUID(), lastSweep?.task)
        let task = Task {
            _ = await before?.value
            self.beginSweep(id)
            let isRead = await self.readOpenOrders()
            self.endSweep(id)
            return isRead
        }
        lastSweep = Sweep(id: id, task: task)
        return await task.value
    }

    private func beginSweep(_ id: UUID) { if lastSweep?.id == id { lastSweep?.hasBegun = true } }
    private func endSweep(_ id: UUID) { if lastSweep?.id == id { lastSweep = nil } }

    private func readOpenOrders() async -> Bool {
        // While IBKR's servers are away nobody answers, and whoever asks next would wait behind this question (A114).
        guard canReadOrders, clientState.isUpstreamHealthy, let clientId = session?.clientId else { return false }
        let number = loadNumber
        let started = listSequence
        // Only a list that was asked for after IB's words can settle what they meant.
        let doubtful = Set(doubts.filter { clock.now.timeIntervalSince($0.value.at) >= Self.doubtSeconds }.keys)
        let answer: [IBEvent]
        do {
            answer = try await ask(.reqAllOpenOrders, failsWhenReadOnly: true) { event in
                switch event {
                case .openOrder: .take
                case .openOrdersEnd: .end
                default: .pass
                }
            }
        } catch BrokerError.readOnlyAPI {
            // A Gateway in Read-Only mode does not show orders. Asking again would only repeat its message.
            if number == loadNumber { noteOrdersAreHidden() }
            return false
        } catch {
            return false
        }
        guard number == loadNumber else { return false }
        await catchUp()
        guard number == loadNumber else { return false }
        let listed = answer.compactMap { event -> IBOpenOrderEvent? in if case .openOrder(let order) = event { order } else { nil } }
        let result = registry.sweep(
            listed: listed, ownClientId: clientId, at: clock.now, book: book,
            fills: { self.fillSummary(for: $0) }, excluding: Set(lostAnswers.flatMap(\.ids)), endMissing: false
        )
        if !result.gone.isEmpty {
            for done in result.gone {
                cancelsAsked.remove(done.id)
                arrive(.cancellation(done.id))
            }
            registry.explainSiblings()
            publishEnds(onlyDueKnownEnds: true)
            scheduleKnownEnds()
        }
        publishUnshownIfChanged()
        if isLoaded, listed.contains(where: { (try? book.isGuess(book.resolve($0.contract))) == true }) { later(.positions) }
        var stillMissing = result.isMissing
        if stillMissing, isLoaded, isAnnounced, connection.isConnected {
            if fillsAsk == nil {
                let fillsMark = Milestone.mark(UUID())
                await reach(fillsMark, within: configuration.finishedOrdersSeconds) {
                    await self.readFills()
                    await self.arrive(fillsMark)
                }
            }
            guard number == loadNumber else { return false }
            let filledByFills = registry.finalizeFilledMissing(
                excluding: Set(lostAnswers.flatMap(\.ids)), at: clock.now, book: book, fills: { self.fillSummary(for: $0) }
            )
            if !filledByFills.isEmpty {
                for done in filledByFills {
                    cancelsAsked.remove(done.id)
                    arrive(.cancellation(done.id))
                }
                registry.explainSiblings()
                publishEnds(onlyDueKnownEnds: true)
                scheduleKnownEnds()
                stillMissing = registry.hasMissingOpenOrders
            }
            if stillMissing, finishedOrdersAsk == nil {
                let finishedMark = Milestone.mark(UUID())
                await reach(finishedMark, within: configuration.finishedOrdersSeconds) {
                    await self.readFinishedOrders()
                    await self.arrive(finishedMark)
                }
            }
        }
        guard number == loadNumber else { return false }
        settleDoubts(doubtful)
        ordersReadSequence = max(ordersReadSequence, started)
        noteOrdersAreRead()
        resolveReadyLostAnswers()
        settleUnseenEnds()
        return true
    }

    /// Ends orders that have been missing from two complete open-order lists in a row for `unseenEndSeconds` without
    /// finished orders answering, and schedules the next wakeup when any missing-twice order is still within its window (`A240`).
    func settleUnseenEnds() {
        guard isLoaded, isAnnounced, connection.isConnected else {
            cancelLater(.unseenEnds)
            return
        }
        let inDoubt = Set(lostAnswers.flatMap(\.ids))
        let cutoff = clock.now.addingTimeInterval(-configuration.unseenEndSeconds + 1e-6)
        let ended = registry.finalizeMissing(
            dueBefore: cutoff,
            excluding: inDoubt,
            keepUnansweredInDoubt: !hasReadFinishedOrders,
            at: clock.now,
            book: book,
            fills: { self.fillSummary(for: $0) }
        )
        if !ended.isEmpty {
            if !hasReadFinishedOrders || ended.contains(where: \.isEndedUnseen) {
                needsFinishedOrdersRetry = true
            }
            registry.explainSiblings()
            publishEnds(onlyDueKnownEnds: true)
            scheduleKnownEnds()
        }
        scheduleUnseenEnds()
    }

    /// Publishes known order ends (`orderStatus` / `openOrder` terminal states) that reached `finishedOrdersSeconds`
    /// (or `reasonSeconds` for refusals without a reason) even while `reqCompletedOrders` is still silent (`A242`).
    func settleKnownEnds() {
        knownEndsDueAt = nil
        guard isLoaded, isAnnounced, connection.isConnected else {
            cancelLater(.knownEnds)
            return
        }
        registry.explainSiblings()
        let now = clock.now
        let lost = lostIds
        let hadDueKnownEnd = registry.finished.contains { finished in
            guard let entry = registry[finished.id], entry.knownEndAt != nil,
                  let deadline = endPublishDeadline(for: entry, lost: lost) else { return false }
            return deadline <= now.addingTimeInterval(1e-6)
        }
        if publishEnds(onlyDueKnownEnds: true), hadDueKnownEnd {
            needsFinishedOrdersRetry = true
        }
        scheduleKnownEnds()
    }

    func scheduleKnownEnds() {
        guard isLoaded, isAnnounced, connection.isConnected else {
            cancelLater(.knownEnds)
            return
        }
        guard let earliest = earliestKnownEndDeadline() else {
            cancelLater(.knownEnds)
            return
        }
        let remaining = earliest.timeIntervalSince(clock.now)
        if remaining <= 1e-6 {
            cancelLater(.knownEnds)
            settleKnownEnds()
            return
        }
        if let scheduled = knownEndsDueAt, scheduled <= earliest.addingTimeInterval(1e-6), isScheduled(.knownEnds) {
            return
        }
        cancelLater(.knownEnds)
        knownEndsDueAt = earliest
        later(.knownEnds, after: remaining)
    }

    /// The earliest moment at which `entry`'s end may be published without waiting longer for `reqCompletedOrders`
    /// or a refusal's reason (`A242`). `nil` when `entry` is not eligible yet (already published, lost, or in doubt).
    private func endPublishDeadline(for entry: IBOrderRegistry.Entry, lost: Set<String>) -> Date? {
        guard let finished = entry.finished, !entry.isEndPublished, !lost.contains(entry.id),
              // What IB said about it is told with its end: `settleDoubts`.
              entry.isKnownToIB && !(finished.outcome == .rejected && entry.rejectReason == nil)
                || entry.orderId.map({ doubts[$0] == nil }) ?? true else { return nil }
        let rejectDue: Date? = (finished.outcome == .rejected && entry.rejectReason == nil)
            ? finished.completedAt?.addingTimeInterval(Self.reasonSeconds)
            : nil
        let knownDue: Date? = entry.knownEndAt?.addingTimeInterval(configuration.finishedOrdersSeconds)
        switch (rejectDue, knownDue) {
        case (let a?, let b?): return max(a, b)
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (nil, nil): return .distantPast
        }
    }

    private func earliestKnownEndDeadline() -> Date? {
        let lost = lostIds
        return registry.finished.compactMap { finished -> Date? in
            guard let entry = registry[finished.id],
                  let deadline = endPublishDeadline(for: entry, lost: lost) else { return nil }
            return deadline == .distantPast ? nil : deadline
        }.min()
    }

    func scheduleUnseenEnds() {
        guard isLoaded, isAnnounced, connection.isConnected else {
            cancelLater(.unseenEnds)
            return
        }
        let inDoubt = Set(lostAnswers.flatMap(\.ids))
        guard let earliest = registry.earliestMissingTwice(
            excluding: inDoubt,
            keepUnansweredInDoubt: !hasReadFinishedOrders
        ) else {
            cancelLater(.unseenEnds)
            return
        }
        let remaining = earliest.addingTimeInterval(configuration.unseenEndSeconds).timeIntervalSince(clock.now)
        if remaining <= 1e-6 {
            cancelLater(.unseenEnds)
            settleUnseenEnds()
            return
        }
        later(.unseenEnds, after: remaining)
    }

    /// Reads the finished orders and tells the app about every order whose end it has not heard of.
    /// Never runs two `reqCompletedOrders` questions at the same moment, and guards against answers from an earlier load (`A237`).
    @discardableResult
    func readFinishedOrders() async -> Bool {
        // This question answers the one that was to follow as well.
        cancelLater(.completedOrders)
        guard canReadOrders, clientState.isUpstreamHealthy else {
            publishEnds(onlyDueKnownEnds: false)
            scheduleKnownEnds()
            return false
        }
        let number = loadNumber
        while let running = finishedOrdersAsk {
            let isRead = await running.task.value
            if running.loadNumber == number { return isRead }
            guard number == loadNumber, canReadOrders, clientState.isUpstreamHealthy else { return false }
        }
        let id = UUID()
        let started = listSequence
        let startedAt = clock.now
        let task = Task {
            let isRead = await self.performFinishedOrdersRead(for: number, started: started, startedAt: startedAt)
            self.endFinishedOrdersAsk(id)
            return isRead
        }
        finishedOrdersAsk = ListAsk(id: id, loadNumber: number, startedAt: startedAt, task: task)
        return await task.value
    }

    private func endFinishedOrdersAsk(_ id: UUID) {
        if finishedOrdersAsk?.id == id { finishedOrdersAsk = nil }
    }

    private func performFinishedOrdersRead(for number: Int, started: Int, startedAt: Date) async -> Bool {
        var isRead = false
        let finishedBefore = registry.finished
        var didPublishLists = false
        if canReadOrders, clientState.isUpstreamHealthy, number == loadNumber {
            do {
                _ = try await ask(.reqCompletedOrders(IBCompletedOrdersRequest(apiOnly: false)), failsWhenReadOnly: true) { event in
                    if case .completedOrdersEnd = event { .end } else { .pass }
                }
                isRead = true
            } catch BrokerError.readOnlyAPI {
                if number == loadNumber { noteOrdersAreHidden() }
            } catch {}
            guard number == loadNumber else { return false }
            await catchUp()
            guard number == loadNumber else { return false }
            if isRead {
                registry.clearKnownEnd(atOrBefore: startedAt)
                registry.explainSiblings()
                let inDoubt = Set(lostAnswers.flatMap(\.ids))
                _ = registry.finalizeMissing(
                    dueBefore: .distantFuture,
                    excluding: inDoubt,
                    keepUnansweredInDoubt: false,
                    at: clock.now,
                    book: book,
                    fills: { self.fillSummary(for: $0) }
                )
                needsFinishedOrdersRetry = registry.hasUnconfirmedKnownEnd
                finishedOrdersReadSequence = max(finishedOrdersReadSequence, started)
                didPublishLists = noteFinishedOrdersAreRead()
            } else if canReadOrders, clientState.isUpstreamHealthy {
                needsFinishedOrdersRetry = true
            }
        }
        guard number == loadNumber else { return false }
        if isRead { resolveReadyLostAnswers() }
        if publishEnds(onlyDueKnownEnds: true) { didPublishLists = true }
        // A late finished-orders list may upgrade an already-published row: publish updated lists without a second message (`A240`, `A242`).
        if isRead, !didPublishLists, isLoaded, isAnnounced, connection.isConnected, registry.finished != finishedBefore {
            hub.publish(orderLists)
        }
        scheduleUnseenEnds()
        scheduleKnownEnds()
        if isRead, registry.finished.contains(where: { registry[$0.id]?.knownEndAt != nil && registry[$0.id]?.isEndPublished == false }) {
            later(.completedOrders, after: min(configuration.settleSeconds, configuration.finishedOrdersSeconds))
        }
        return isRead
    }

    /// Asks again for any initial or needed list that was given up earlier, once with the regular poll and never two at once (`A237`).
    func askForMissingLists() {
        guard clientState.isUpstreamHealthy, connection.isConnected else { return }
        let neededSequence = lostAnswers.map(\.afterSequence).max() ?? 0
        let needsFinished = !hasReadFinishedOrders || needsFinishedOrdersRetry
            || (neededSequence > 0 && finishedOrdersReadSequence < neededSequence)
        if needsFinished, canReadOrders, finishedOrdersAsk == nil {
            Task { await self.readFinishedOrders() }
        }
        let needsFills = !hasReadFills || needsFillsRetry
            || (neededSequence > 0 && fillsReadSequence < neededSequence)
        if needsFills, fillsAsk == nil {
            Task { await self.readFills() }
        }
    }

    /// Orders of which nobody knows yet whether they ever arrived.
    private var lostIds: Set<String> { Set(lostAnswers.filter { $0.change == nil }.flatMap(\.ids)) }

    @discardableResult
    private func publishEnds(onlyDueKnownEnds: Bool = true) -> Bool {
        guard isLoaded else { return false }
        let now = clock.now
        let lost = lostIds
        let news = registry.finished.filter { finished in
            guard let entry = registry[finished.id],
                  let deadline = endPublishDeadline(for: entry, lost: lost) else { return false }
            if onlyDueKnownEnds {
                return deadline <= now.addingTimeInterval(1e-6)
            }
            // IB says why a little after the order came back.
            if finished.outcome == .rejected, entry.rejectReason == nil, let ended = finished.completedAt,
               now.timeIntervalSince(ended) + 1e-6 < Self.reasonSeconds {
                return false
            }
            return true
        }
        guard !news.isEmpty else { return false }
        // Publish `orderLists` first so `liveCompletedOrders` has `isEndedUnseen`/outcome before `.orderUpdated` drives `SentOrderNote` (`A240`).
        var events: [BrokerEvent] = orderLists
        events += news.map { .orderUpdated($0.order) }
        for finished in news {
            registry.markEndPublished(finished.id)
            cancelsAsked.remove(finished.id)
            arrive(.cancellation(finished.id))
            switch finished.outcome {
            case .filled: break
            case .cancelled, .expired:
                events.append(.orderCancelled(
                    accountId: finished.order.accountId, orderId: finished.id, reason: finished.statusText, timestamp: finished.completedAt ?? clock.now
                ))
            case .rejected:
                events.append(.orderRejected(
                    accountId: finished.order.accountId, orderId: finished.id, code: nil,
                    reason: finished.order.rejectReason ?? finished.statusText
                ))
            }
        }
        hub.publish(events)
        return true
    }

    /// `isFromFinishedList`: the finished orders are being read at this moment, and nothing more is asked about this one.
    func publish(_ change: IBOrderRegistry.Change, isFromFinishedList: Bool = false) {
        if case .finished(let finished) = change {
            cancelsAsked.remove(finished.id)
            arrive(.cancellation(finished.id))
            // The word that it has filled can come before the fill itself.
            if finished.outcome == .filled {
                for contract in finished.order.isCombo ? finished.order.comboLegs.compactMap(\.contract) : [finished.order.contract] {
                    noteFill(of: contract, at: finished.completedAt ?? clock.now)
                }
            }
        }
        guard isLoaded else {
            // The whole list is told when everything is loaded.
            switch change {
            case .none: break
            case .updated(let order): log.write(.order, "held-back", ["id": order.id, "status": order.status, "why": "not loaded yet"])
            case .finished(let done): log.write(.order, "held-back", ["id": done.id, "status": done.order.status, "why": "not loaded yet"])
            }
            return
        }
        switch change {
        case .none: break
        case .updated(let order): hub.publish(.orderUpdated(order))
        case .finished(let finished):
            guard registry[finished.id]?.isEndPublished == false else {
                log.write(.order, "held-back", ["id": finished.id, "status": finished.order.status, "why": "its end was told already"])
                return
            }
            // The order leaves the list at once; why it ended is told when the finished orders have been read,
            // or at the latest after `finishedOrdersSeconds` (`A242`).
            hub.publish(.orderUpdated(finished.order))
            if !isFromFinishedList {
                later(.completedOrders, after: min(configuration.settleSeconds, configuration.finishedOrdersSeconds))
                scheduleKnownEnds()
            }
        }
    }

    // MARK: - Messages about orders

    /// How long the reason of a refusal may take: half a second was measured.
    private static let reasonSeconds: TimeInterval = 2

    /// An order that comes back inactive was refused: the answer is the reason, and that comes next. A change is answered by an order
    /// that shows it, or by the end of the order: IB also repeats the order as it was before it refuses a change.
    func answerOrder(_ orderId: Int32, clientId: Int32, status: String?, order: IBWireOrder? = nil) {
        guard status != IBOrderStatus.inactive.rawValue, clientId == session?.clientId, let waiters = orderWaiters[orderId] else { return }
        let hasEnded = status.flatMap(IBOrderStatus.init(rawValue:))?.isTerminal == true
        for (id, waiter) in waiters {
            if let change = waiter.change, !hasEnded {
                guard let order, !IBOrderMapper.isUnchanged(order, by: change) else { continue }
            }
            stopWaiting(for: orderId, id)
        }
    }

    /// The connection broke. What left Keel may have arrived; what is just leaving tells by itself how far it came.
    func loseOrderAnswers() {
        for (orderId, waiters) in orderWaiters {
            for (id, waiter) in waiters {
                noteNoAnswer(orderId: orderId, isChange: waiter.change != nil, why: "the connection was lost \(waiter.isSent ? "before the answer" : "while it was leaving")")
                if waiter.isSent {
                    stopWaiting(for: orderId, id, error: Self.unknown(orderId, waiter))
                } else {
                    orderWaiters[orderId]?[id]?.isLost = true
                }
            }
        }
    }

    /// Whether a number is that of an exercise: what IB says of it is about no order.
    func isExercise(_ orderId: Int32, clientId: Int32?) -> Bool {
        exercises[orderId] != nil && (clientId == nil || clientId == session?.clientId)
    }

    func isExercise(permId: Int64?) -> Bool {
        guard let permId, permId != 0 else { return false }
        return exercises.values.contains { $0.permId == permId }
    }

    func noteExercise(_ orderId: Int32, permId: Int64?) {
        if let permId, permId != 0 { exercises[orderId]?.permId = permId }
    }

    private static func unknown(_ orderId: Int32, _ waiter: OrderWaiter) -> BrokerError {
        .answerUnknown(id: "order-\(orderId)", isChange: waiter.change != nil)
    }

    /// Sends a request about an order and waits for IB's first word on it. No word in time is no refusal. The time counts from the
    /// moment the last part has left Keel: until then the connection has limits of its own.
    /// `endsNumberTurn`: the caller has taken the turn of the order numbers; it ends when the last part has left.
    private func send(
        _ requests: [IBRequest], awaiting orderId: Int32, change: IBOrderRegistry.Entry.Change? = nil, endsNumberTurn: Bool = false
    ) async throws {
        let id = UUID()
        let client = self.client
        doubts[orderId] = nil
        changeDoubts[orderId] = nil
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                orderWaiters[orderId, default: [:]][id] = OrderWaiter(change: change, continuation: continuation)
                Task {
                    var count = 0
                    do {
                        for request in requests {
                            try await client.send(request)
                            count += 1
                        }
                        if endsNumberTurn { await client.endNumberTurn() }
                        self.requestsLeft(for: orderId, id)
                    } catch {
                        if endsNumberTurn { await client.endNumberTurn() }
                        self.requestsFailed(for: orderId, id, afterFirst: count > 0, error)
                    }
                }
            }
        } onCancel: {
            // The order is on its way whether anybody still waits for it or not.
            Task { await self.stopWaiting(for: orderId, id) }
        }
    }

    private func requestsLeft(for orderId: Int32, _ id: UUID) {
        guard let waiter = orderWaiters[orderId]?[id] else { return }
        orderWaiters[orderId]?[id]?.isSent = true
        if waiter.isLost { return stopWaiting(for: orderId, id, error: Self.unknown(orderId, waiter)) }
        let clock = self.clock
        let seconds = configuration.orderAnswerSeconds
        orderWaiters[orderId]?[id]?.timer = Task { [weak self] in
            guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
            await self?.noteNoAnswer(orderId: orderId, isChange: waiter.change != nil, why: "no word in \(seconds) seconds")
            await self?.stopWaiting(for: orderId, id)
        }
    }

    private func requestsFailed(for orderId: Int32, _ id: UUID, afterFirst: Bool, _ error: any Error) {
        guard let waiter = orderWaiters[orderId]?[id] else { return }
        // The client says these three before it writes anything. Every other failure comes from the connection while it was written to.
        let isKeptBack = error as? IBClientError == .readOnly
        let neverLeft = isKeptBack || error is CancellationError || error as? IBClientError == .notConnected
        guard neverLeft, !afterFirst else { return stopWaiting(for: orderId, id, error: Self.unknown(orderId, waiter)) }
        stopWaiting(for: orderId, id, error: isKeptBack ? told(error) : BrokerError.notConnected)
    }

    private func stopWaiting(for orderId: Int32, _ id: UUID, error: (any Error)? = nil) {
        guard let waiter = orderWaiters[orderId]?.removeValue(forKey: id) else { return }
        waiter.timer?.cancel()
        if orderWaiters[orderId]?.isEmpty == true { orderWaiters[orderId] = nil }
        if let error { waiter.continuation.resume(throwing: error) } else { waiter.continuation.resume() }
    }

    /// After a new connection: the lists of IB tell what became of everything whose answer was lost. Nothing is said before all of
    /// them were really read, and this never holds up connection startup or recovery (`A237`).
    func resolveLostAnswers() async {
        guard !lostAnswers.isEmpty, isLoaded, connection.isConnected else { return }
        resolveReadyLostAnswers()
        if !lostAnswers.isEmpty { askForMissingLists() }
    }

    func resolveReadyLostAnswers() {
        guard !lostAnswers.isEmpty, isLoaded, connection.isConnected else { return }
        guard hasReadFills, hasReadOrders, hasReadFinishedOrders else { return }
        let readySequence = min(fillsReadSequence, ordersReadSequence, finishedOrdersReadSequence)
        let answers = lostAnswers.filter { $0.afterSequence <= readySequence }
        guard !answers.isEmpty else { return }
        lostAnswers.removeAll { $0.afterSequence <= readySequence }
        for lost in answers {
            guard let id = lost.ids.first, let entry = registry[id], let accountId = account?.accountId else { continue }
            if let change = lost.change {
                registry.forgetChange(id)
                hub.publish(.sentOrderResolved(
                    accountId: accountId, orderId: id, isChange: true, hasArrived: !IBOrderMapper.isUnchanged(entry.wire, by: change), order: entry.order
                ))
                continue
            }
            let order = entry.isKnownToIB ? entry.order : registry.namelessTwin(of: entry, since: lost.sentAt)
            // The entry arrived and a part of it did not: the position it opens would have no stop, or no target.
            let missing = order == nil ? [] : lost.ids.dropFirst().filter { id in
                registry[id].map { !$0.isKnownToIB && registry.namelessTwin(of: $0, since: lost.sentAt) == nil } ?? false
            }
            for id in lost.ids where registry[id]?.isKnownToIB == false && !missing.contains(id) { registry.forget(id) }
            hub.publish(orderLists + [
                .sentOrderResolved(accountId: accountId, orderId: id, isChange: false, hasArrived: order != nil, order: order)
            ])
            for id in missing { endRejected(id, code: nil, reason: BrokerError.partNeverArrived) }
        }
        publishEnds(onlyDueKnownEnds: true)
        scheduleKnownEnds()
    }

    /// Orders of an earlier run: IB names them by client and order number, and one that has ended only by what it is.
    public func findOrders(_ questions: [OrderQuestion], in number: AccountNumber) async throws -> [OrderFinding] {
        // A Gateway that does not show orders cannot be asked for them; nothing of it leaves every few seconds.
        guard connection.isConnected, canReadOrders, account?.accountId == number, let clientId = session?.clientId, await readFills(), await sweepOpenOrders(),
              await readFinishedOrders(), connection.isConnected, account?.accountId == number else { throw BrokerError.notConnected }
        return questions.map { finding(for: $0, clientId: clientId) }
    }

    private func finding(for question: OrderQuestion, clientId: Int32) -> OrderFinding {
        switch question.message {
        case .change(let before, _):
            let named = before.permId.flatMap { registry.entry(named: String($0), clientId: clientId) }
                ?? registry.entry(named: question.id, clientId: clientId)
                ?? registry.entry(clientId: Int32(clamping: before.clientId), orderId: Int32(clamping: before.orderId))
            return question.finding(about: named?.order)
        case .order(let request):
            guard let orderId = question.id.split(separator: "-").last.flatMap({ Int32($0) }) else { return .unknown }
            let clientId = question.clientId.map { Int32(clamping: $0) } ?? clientId
            if let entry = registry.entry(clientId: clientId, orderId: orderId), entry.isKnownToIB {
                return question.finding(about: entry.order)
            }
            guard var contract = try? IBOrderMapper.wireContract(for: request),
                  let wire = try? IBOrderMapper.wireOrder(for: request, account: request.accountId, now: question.sentAt) else { return .unknown }
            if contract.conId == nil, contract.comboLegs.isEmpty { contract.conId = book.conId(of: request.contract).map(Int32.init) }
            let sent = IBOrderRegistry.Entry(id: question.id, contract: contract, wire: wire, status: .pendingSubmit)
            // Its fills name the client and the number, and with them the permanent number under which it stands among the finished orders.
            if let permId = fills.values.first(where: {
                Int32(clamping: $0.execution.clientId) == clientId && Int32(clamping: $0.execution.orderId) == orderId && $0.execution.timestamp >= question.sentAt.addingTimeInterval(-60)
            })?.execution.permId {
                return registry.entry(named: String(permId), clientId: clientId).map { question.finding(about: $0.order) } ?? .unknown
            }
            // One that ended without a fill has lost its number. An equal order may be another one of the same person: nothing is claimed.
            return registry.namelessTwin(of: sent, since: question.sentAt) == nil ? .notArrived(nil) : .unknown
        }
    }

    func handle(_ error: IBClassifiedError) {
        if let exercise = exercises[error.id] { return exerciseAnswered(exercise, error) }
        guard let clientId = session?.clientId, error.id > 0, let entry = registry.entry(clientId: clientId, orderId: error.id) else {
            tellNotice(error)
            return
        }
        if error.category == .orderCancelledNotice {
            made("the reason of a cancellation", of: error, order: entry.id)
            let reason = Self.bare(error.message)
            registry.note(cancellation: reason.isEmpty || reason == error.message ? nil : reason, on: entry.id)
            return
        }
        if error.category == .marginWarningNotice {
            tellNotice(error)
            return
        }
        if error.isNonFailingNotice {
            tellNotice(error, about: entry.id)
            return
        }
        if error.category == .orderCancelRejected || isRefusalOfCancel(error, entry) {
            // It works on, or it ended by itself: the lists tell which.
            made("not cancelled", of: error, order: entry.id)
            let reason = Self.bare(error.message)
            noteCancelRefused(entry.id, code: error.code, reason: reason)
            cancelRefusals[entry.id] = reason
            cancelsAsked.remove(entry.id)
            if isAwaited(.cancellation(entry.id)) {
                later(.openOrders)
                arrive(.cancellation(entry.id))
            } else {
                // Beside the reading task: what is asked for here comes back through it.
                Task { [weak self] in await self?.tellCancelRefused(entry.id, code: error.code, reason: reason) }
            }
            return
        }
        let reason = Self.words(Self.refusal(error))
        // The same during a change: the changed order comes after a warning, and a list read at once can still show the old one.
        if !Self.isRefusal(error), orderWaiters[error.id]?.values.contains(where: { $0.change != nil }) == true {
            made("kept until the change shows or does not", of: error, order: entry.id)
            changeDoubts[error.id] = error
            return
        }
        // IB has not shown the order yet, and the code may be a warning: the order itself, or its absence from the lists, tells.
        if !Self.isRefusal(error), !entry.isKnownToIB, entry.finished == nil {
            made("kept until the order comes or is missing", of: error, order: entry.id)
            doubts[error.id] = Doubt(error: error, at: clock.now)
            if orderWaiters[error.id] == nil { later(.openOrders, after: Self.doubtSeconds) }
            return
        }
        if let waiters = orderWaiters[error.id] {
            made("the answer to what was just sent", of: error, order: entry.id)
            noteRefused(entry.id, code: error.code, reason: reason)
            if waiters.values.contains(where: { $0.change != nil }) {
                registry.forgetChange(entry.id)
                later(.openOrders)
            } else {
                // IB refuses the parts together with their entry. Nobody is told about a missing stop of an order that there is not.
                registry.forgetParts(of: error.id, clientId: clientId)
            }
            for (id, waiter) in waiters {
                var answer = Self.refusal(error)
                if waiter.change != nil, error.category != .readOnlyAPI {
                    answer = .changeRefused(id: entry.id, code: error.code, reason: reason)
                }
                stopWaiting(for: error.id, id, error: answer)
            }
            return
        }
        switch error.category {
        case .requestValidationError where !entry.isKnownToIB,
             .orderRejected, .priceIncrementViolation, .orderConditionRejected, .notTradedAroundTheClock, .earlyConditionUnsupported,
             .unknownContract, .readOnlyAPI, .orderModifyRejected:
            let isWaitingForRejectReason = entry.finished?.outcome == .rejected && !entry.isEndPublished && entry.rejectReason == nil
            guard entry.finished == nil || isWaitingForRejectReason else { return made("nothing: the order has ended", of: error, order: entry.id) }
            if entry.change != nil, !isWaitingForRejectReason {
                made("the change is refused", of: error, order: entry.id)
                noteRefused(entry.id, code: error.code, reason: reason)
                // The change is refused, although IB had shown it already. The order works on as it was.
                registry.forgetChange(entry.id)
                if let accountId = account?.accountId {
                    hub.publish(.orderChangeRefused(accountId: accountId, orderId: entry.id, code: error.code, reason: reason))
                }
                later(.openOrders)
            } else if (entry.wasChanged || error.category == .orderModifyRejected), !isWaitingForRejectReason {
                // About the order or about a change of it: only the lists tell.
                made("the lists will tell", of: error, order: entry.id)
                registry.note(rejection: reason, on: entry.id)
                later(.openOrders)
            } else {
                made("the order is refused", of: error, order: entry.id)
                noteRefused(entry.id, code: error.code, reason: reason)
                endRejected(entry.id, code: error.code, reason: reason)
            }
        default:
            tellNotice(error, about: entry.id)
        }
    }

    /// Whether an error can only mean that what was sent does not work. IB has more codes than those it explains, and some of them
    /// are warnings about an order that works.
    private static func isRefusal(_ error: IBClassifiedError) -> Bool {
        switch error.category {
        case .orderRejected, .priceIncrementViolation, .orderConditionRejected, .notTradedAroundTheClock, .earlyConditionUnsupported,
             .unknownContract, .readOnlyAPI, .requestValidationError, .orderModifyRejected, .comboWhatIfUnsupported: true
        default: false
        }
    }

    /// How long IB has to show an order after words that can be its refusal or a warning: the warning comes before the order.
    private static let doubtSeconds: TimeInterval = 1

    /// The order came after words that could have been its refusal: they were a notice. When it came back refused and without a reason,
    /// they are the reason, and are told with its end alone.
    private func tellDoubt(_ orderId: Int32) {
        guard let error = doubts.removeValue(forKey: orderId)?.error, let clientId = session?.clientId,
              let entry = registry.entry(clientId: clientId, orderId: orderId) else { return }
        guard entry.finished?.outcome == .rejected, !entry.isEndPublished else { return tellNotice(error, about: entry.id) }
        let reason = Self.words(Self.refusal(error))
        guard let told = entry.rejectReason else {
            made("the reason of its refusal", of: error, order: entry.id)
            noteRefused(entry.id, code: error.code, reason: reason)
            registry.forgetParts(of: orderId, clientId: clientId)
            return endRejected(entry.id, code: error.code, reason: reason)
        }
        if Self.bare(told) != reason { tellNotice(error, about: entry.id) }
    }

    /// After new lists: what IB spoke of and no list has was refused, and what they have works.
    private func settleDoubts(_ numbers: Set<Int32>) {
        // An entry comes before its parts: they go with it.
        for (orderId, doubt) in doubts.sorted(by: { $0.key < $1.key }) where numbers.contains(orderId) && orderWaiters[orderId] == nil {
            let error = doubt.error
            guard let clientId = session?.clientId, let entry = registry.entry(clientId: clientId, orderId: orderId) else {
                doubts[orderId] = nil
                continue
            }
            if entry.isKnownToIB {
                tellDoubt(orderId)
            } else if entry.timesMissing > 0 {
                doubts[orderId] = nil
                let reason = Self.words(Self.refusal(error))
                noteRefused(entry.id, code: error.code, reason: reason)
                registry.forgetParts(of: orderId, clientId: clientId)
                endRejected(entry.id, code: error.code, reason: reason)
            }
        }
    }

    /// IB's words about an exercise: a refusal ends the wait or is told later, anything else is only repeated.
    private func exerciseAnswered(_ exercise: SentExercise, _ error: IBClassifiedError) {
        let isRefused = Self.isRefusal(error)
        if isRefused, let waiters = orderWaiters[error.id] {
            made("the exercise is refused", of: error)
            for id in waiters.keys { stopWaiting(for: error.id, id, error: Self.refusal(error)) }
            return
        }
        // A refusal is always told: IBKR may work on it only after the trade date in which it was sent.
        guard isRefused || exercise.tradeDate == SessionSchedule.usEquities.tradeDate(at: clock.now) else {
            return made("not told: the exercise is of an earlier day", of: error)
        }
        made(isRefused ? "the exercise is refused later" : "a notice about an exercise", of: error)
        hub.publish(.exerciseAnswered(
            accountId: exercise.request.accountId, exercise: exercise.request, code: error.code, message: Self.bare(error.message),
            isRefused: isRefused
        ))
    }

    /// An error without a meaning of its own, about an order whose cancel is on its way.
    private func isRefusalOfCancel(_ error: IBClassifiedError, _ entry: IBOrderRegistry.Entry) -> Bool {
        guard cancelsAsked.contains(entry.id), entry.finished == nil, orderWaiters[error.id] == nil else { return false }
        return switch error.category {
        case .readOnlyAPI, .requestValidationError, .otherError: true
        // 135: "Can't find order with id".
        default: error.code == 135
        }
    }

    /// Reads the lists before it says that a cancel was refused: the order may have been filled a moment before.
    private func tellCancelRefused(_ id: String, code: Int?, reason: String) async {
        guard let number = account?.accountId else { return }
        _ = registry.takeCancelBack(id, book: book)
        await sweepOpenOrders()
        // Missing once can be a list from a moment before.
        if let entry = registry[id], entry.finished == nil, entry.timesMissing > 0 { await sweepOpenOrders() }
        // Lost in between: the lists of the next connection tell.
        guard connection.isConnected, account?.accountId == number else { return }
        hub.publish(orderLists + [.orderCancelRefused(accountId: number, orderId: id, code: code, reason: reason)])
    }

    /// The error with IB's reason alone: the app says itself that an order was rejected.
    static func refusal(_ error: IBClassifiedError) -> BrokerError {
        let known = error.toBrokerError()
        guard case .orderRejected(let code, let reason) = known else { return known }
        return .orderRejected(code: code, reason: bare(reason))
    }

    static func bare(_ message: String) -> String {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        for lead in ["Order rejected - reason:", "Order Canceled - reason:"] where text.lowercased().hasPrefix(lead.lowercased()) {
            text = String(text.dropFirst(lead.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while text.hasSuffix(".") { text.removeLast() }
        return text.isEmpty ? message : text
    }

    private static func words(_ error: BrokerError) -> String {
        if case .orderRejected(_, let reason) = error { return reason }
        return bare(error.description)
    }

    private func endRejected(_ id: String, code: Int?, reason: String) {
        guard case .finished(let finished) = registry.reject(id, reason: reason, at: clock.now, book: book) else { return }
        registry.markEndPublished(id)
        hub.publish([.orderUpdated(finished.order)] + orderLists + [
            .orderRejected(accountId: finished.order.accountId, orderId: id, code: code, reason: reason)
        ])
        scheduleKnownEnds()
    }

    /// A message about an order of the account on show: the registry knows no others.
    private func tellNotice(_ error: IBClassifiedError, about orderId: String) {
        guard let number = account?.accountId else { return }
        made("a notice", of: error, order: orderId)
        registry.hear(Self.words(Self.refusal(error)), on: orderId, at: clock.now, book: book)
        hub.publish(.orderNotice(
            accountId: number, orderId: orderId, code: error.code, message: error.message, timestamp: clock.now
        ))
    }

    /// A message that is about no request of Keel's.
    private func tellNotice(_ error: IBClassifiedError) {
        // A warning about the margin of the account counts at any time and with whatever number it comes.
        if error.category == .marginWarningNotice, let number = account?.accountId {
            made("a warning about the margin", of: error)
            hub.publish(.marginWarning(accountId: number, message: error.message, timestamp: clock.now))
            return
        }
        guard error.id == IBWireSentinels.noValidId, isLoaded else {
            return made(error.id == IBWireSentinels.noValidId ? "not told: nothing is loaded yet"
                : error.category.isAboutMarketData ? "about market data: whoever asked for it is told"
                : "not told here: it names no order that Keel knows", of: error)
        }
        switch error.category {
        case .dataFarmStatus, .dataFarmConnecting, .connectivityLost, .connectivityRestoredDataLost, .connectivityRestoredDataMaintained,
             .connectivityBrokenOnConnect, .readOnlyAPI, .competingLiveSession, .depthUnsubscribedExchangesNote: made("told by the state of the connection", of: error)
        default:
            made("a notice", of: error)
            hub.publish(.brokerNotice(code: error.code, message: error.message, timestamp: clock.now))
        }
    }

    // MARK: - Placing, previewing, changing and cancelling

    private func ofAnotherAccount(_ number: AccountNumber) -> BrokerError {
        log.write(.order, "not-sent", ["account": number, "why": "another account is connected"])
        return .anotherAccount(number)
    }

    /// An order goes out for the account it was made for, or not at all.
    private func requireTrading(in number: AccountNumber) throws {
        try requirePreviewing(in: number)
        let reasons = readOnlyReasons
        guard reasons.isEmpty else {
            throw reasons == [.gateway] ? BrokerError.readOnlyAPI() : BrokerError.readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage)
        }
    }

    /// A preview places nothing: it needs a connection and the right account, and goes out while Keel may only read.
    private func requirePreviewing(in number: AccountNumber) throws {
        try requireConnected()
        guard number == account?.accountId else { throw ofAnotherAccount(number) }
    }

    /// A request with IB's number on every contract in it, or the reason why it cannot be sent.
    private func prepared(_ request: BrokerOrderRequest) async throws -> BrokerOrderRequest {
        guard request.contract.isTradable else { throw BrokerError.scopeViolation(.indexNotTradable(symbol: request.contract.symbol)) }
        guard request.quantity >= 1 else { throw BrokerError.invalidOrderRequest("Order quantity must be at least 1.") }
        let type = OrderMenuEntryId.canonicalAPIOrderType(request.orderType)
        try Self.requireLimit(request, type: type)
        if !request.comboLegs.isEmpty {
            guard request.tradingHours == .regular else { throw BrokerError.invalidOrderRequest(OrderValidator.comboRegularOnlyReason) }
            guard ComboOrderKind(rawValue: type) != nil else { throw BrokerError.invalidOrderRequest(OrderValidator.comboAllowedTypesReason) }
            guard request.tif != .fok else { throw BrokerError.invalidOrderRequest(OrderValidator.comboNoFokReason) }
            guard request.tif != .opg else { throw BrokerError.invalidOrderRequest(OrderValidator.comboNoOpgReason) }
            guard request.bracket?.stopPrice == nil, request.bracket?.targetPrice == nil else {
                throw BrokerError.invalidOrderRequest(OrderValidator.comboNoBracketReason)
            }
        }
        if request.tradingHours.reachesEarlyVenue {
            guard request.contract.kind != .option else { throw BrokerError.invalidOrderRequest(HoursSentences.optionsNotAroundTheClock) }
            guard isEarlyVenueKnown else {
                throw BrokerError.invalidOrderRequest(HoursSentences.alwaysNeedsNewerGateway)
            }
        }
        var legs: [ComboOrderLeg] = []
        for leg in request.comboLegs {
            guard leg.conId > 0 || leg.contract != nil else {
                throw BrokerError.invalidOrderRequest("Every combination leg must specify a tradable US stock, ETF, or option contract.")
            }
            // The contract is what the person sees; a number beside it can be of another one.
            var known: Contract?
            if let contract = leg.contract { known = try await resolved(contract) }
            let conId = known?.conId ?? leg.conId
            guard conId > 0 else { throw BrokerError.unknownSymbol(leg.contract?.displayLabel ?? request.contract.symbol) }
            legs.append(try ComboOrderLeg(
                conId: conId, ratio: leg.ratio, side: leg.side, exchange: leg.exchange, contract: known, perLegPrice: leg.perLegPrice
            ))
        }
        var conditions: [OrderConditionSpec] = []
        for condition in request.conditions {
            var conId = condition.conId
            var exchange = condition.exchange
            if let symbol = condition.symbol {
                let watched = try await resolved(listing: symbol)
                conId = watched.conId
                // An index is listed on its own exchange and nowhere else.
                if watched.kind == .index { exchange = watched.exchange }
            }
            conditions.append(OrderConditionSpec(
                kind: condition.kind, operator: condition.operator, symbol: condition.symbol, conId: conId, exchange: exchange,
                threshold: condition.threshold, timeString: condition.timeString, conjunctionIsAnd: condition.conjunctionIsAnd
            ))
        }
        var prepared = BrokerOrderRequest(
            accountId: request.accountId, clientId: session.map { Int($0.clientId) } ?? request.clientId,
            contract: try await resolved(request.contract), comboLegs: legs, nonGuaranteedCombo: request.nonGuaranteedCombo,
            side: request.side, orderType: type, quantity: request.quantity, limitPrice: request.limitPrice, auxPrice: request.auxPrice,
            trailingPercent: request.trailingPercent, trailStopPrice: request.trailStopPrice, limitPriceOffset: request.limitPriceOffset,
            percentOffset: request.percentOffset, tif: request.tif, goodTillDate: request.goodTillDate, goodAfterTime: request.goodAfterTime,
            tradingHours: request.tradingHours, displaySize: request.displaySize, allOrNone: request.allOrNone,
            algoStrategy: request.algoStrategy, adaptivePriority: request.adaptivePriority, conditions: conditions,
            conditionsCancelOrder: request.conditionsCancelOrder, conditionsIgnoreRth: request.conditionsIgnoreRth,
            adjustableStop: request.adjustableStop, bracket: request.bracket, ocaGroup: request.ocaGroup, orderRef: request.orderRef,
            closesPosition: request.closesPosition, cancelsWorkingOrderIds: request.cancelsWorkingOrderIds
        )
        prepared.acceptsUnknownOrders = request.acceptsUnknownOrders
        return prepared
    }

    /// Asks IB what an order would do to the margin, without placing it. A combination that IB does not preview is refused with `360`:
    /// the review then shows Keel's own estimate and says so. 24/7 is refused with `10378` for a stock that IBKR does not trade around the clock.
    public func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        try requirePreviewing(in: request.accountId)
        let request = try await prepared(request)
        try requirePreviewing(in: request.accountId)
        do {
            let result = try await client.previewOrder(
                contract: try IBOrderMapper.wireContract(for: request),
                order: try IBOrderMapper.wireOrder(for: request, account: request.accountId, now: clock.now)
            )
            return Self.preview(from: result)
        } catch {
            throw Self.brokerError(error)
        }
    }

    static func preview(from result: IBOrderPreviewResult) -> OrderWhatIfPreview {
        let state = result.orderState
        return OrderWhatIfPreview(
            initMarginBefore: state.initMarginBefore, initMarginChange: state.initMarginChange, initMarginAfter: state.initMarginAfter,
            maintMarginBefore: state.maintMarginBefore, maintMarginChange: state.maintMarginChange, maintMarginAfter: state.maintMarginAfter,
            equityWithLoanBefore: state.equityWithLoanBefore, equityWithLoanChange: state.equityWithLoanChange,
            equityWithLoanAfter: state.equityWithLoanAfter,
            initMarginBeforeOutsideRth: state.initMarginBeforeOutsideRTH, initMarginChangeOutsideRth: state.initMarginChangeOutsideRTH,
            initMarginAfterOutsideRth: state.initMarginAfterOutsideRTH,
            maintMarginBeforeOutsideRth: state.maintMarginBeforeOutsideRTH, maintMarginChangeOutsideRth: state.maintMarginChangeOutsideRTH,
            maintMarginAfterOutsideRth: state.maintMarginAfterOutsideRTH,
            equityWithLoanBeforeOutsideRth: state.equityWithLoanBeforeOutsideRTH,
            equityWithLoanChangeOutsideRth: state.equityWithLoanChangeOutsideRTH,
            equityWithLoanAfterOutsideRth: state.equityWithLoanAfterOutsideRTH,
            commission: state.commissionAndFees, commissionMin: state.minCommissionAndFees, commissionMax: state.maxCommissionAndFees,
            suggestedSize: result.suggestedSize.map { NSDecimalNumber(decimal: $0).doubleValue },
            warningText: result.warnings.isEmpty ? nil : AccountNumber.masked(in: result.warnings.joined(separator: "\n")),
            rejectReason: result.trailingRejection201.map { bare($0.message) } ?? IBContractMapper.text(state.rejectReason)
        )
    }

    /// Sends an order, with its stop and target when it has them, and returns it as IB took it.
    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        try requireTrading(in: request.accountId)
        let request = try await prepared(request)
        try requireTrading(in: request.accountId)
        guard let clientId = session?.clientId else { throw BrokerError.notConnected }
        do {
            var contract = try IBOrderMapper.wireContract(for: request)
            var parent = try IBOrderMapper.wireOrder(for: request, account: request.accountId, now: clock.now)
            let childCount = IBOrderMapper.wireChildren(of: request, account: request.accountId, parentId: 0).count
            if contract.conId == nil, contract.comboLegs.isEmpty { contract.conId = book.conId(of: request.contract).map(Int32.init) }

            if request.closesPosition {
                try await requireLists(symbol: request.contract.symbol, acceptsUnknownOrders: request.acceptsUnknownOrders == true)
            }
            try await waitForPosition(behind: request)
            let cancelled = try await cancelSuperseded(request.cancelsWorkingOrderIds)
            // Whatever keeps the closing order from leaving now: the orders it takes the place of are gone, and that is told with it.
            func notSent(_ why: any Error) -> any Error {
                guard !cancelled.isEmpty else { return why }
                let known = Self.brokerError(why) as? BrokerError ?? .orderRejected(code: nil, reason: String(describing: why))
                return BrokerError.closeNotSent(why: known, cancelled: cancelled)
            }
            do { try await waitForPosition(behind: request) } catch { throw notSent(error) }
            // The number comes last: IB refuses one that is not above the last it saw, and a preview may have left while the cancels ran.
            await client.takeNumberTurn()
            let ids: [Int32]
            let children: [IBWireOrder]
            do {
                ids = try await client.allocateOrderIds(count: 1 + childCount)
                // On the disk before the first byte leaves (A95).
                await OrderDeparture.isAboutToLeave("order-\(ids[0])")
                // The account may have changed while IB answered, and the connection may be lost: then nothing more leaves (A114).
                // That Keel may only read by now is the business of the lock, which says how far it came.
                try requirePreviewing(in: request.accountId)
                try requirePosition(behind: request)
                var parts = IBOrderMapper.wireChildren(of: request, account: request.accountId, parentId: ids[0])
                parent.orderId = ids[0]
                // Nothing works before the last part is there: an entry must not fill while its stop is still on the way.
                parent.transmit = parts.isEmpty
                for place in parts.indices {
                    parts[place].orderId = ids[place + 1]
                    parts[place].transmit = place == parts.count - 1
                }
                children = parts
                // The registry knows them before the first byte leaves, so no answer can come too early.
                _ = try registry.register(orderId: ids[0], clientId: clientId, contract: contract, wire: parent, book: book)
                for (place, child) in children.enumerated() {
                    _ = try registry.register(orderId: ids[place + 1], clientId: clientId, contract: contract, wire: child, book: book)
                }
            } catch {
                await client.endNumberTurn()
                throw notSent(error)
            }
            let requests = ([parent] + children).enumerated().map { place, order in
                IBRequest.placeOrder(IBPlaceOrderRequest(orderId: ids[place], contract: contract, order: order))
            }
            let sentAt = clock.now
            do {
                try await send(requests, awaiting: ids[0], endsNumberTurn: true)
            } catch {
                if case BrokerError.answerUnknown = error {
                    listSequence += 1
                    lostAnswers.append(LostAnswer(ids: ids.map { "order-\($0)" }, change: nil, sentAt: sentAt, afterSequence: listSequence))
                    throw BrokerError.answerUnknown(id: "order-\(ids[0])", isChange: false, cancelled: cancelled)
                }
                for id in ids.dropFirst() { registry.forget("order-\(id)") }
                if case BrokerError.notConnected = error {
                    // Nothing of it left Keel.
                    registry.forget("order-\(ids[0])")
                    throw notSent(error)
                }
                if case BrokerError.readOnlyAPI(code: 0, let message) = error {
                    // Kept back in Keel: there never was such an order.
                    registry.forget("order-\(ids[0])")
                    if !cancelled.isEmpty { throw BrokerError.closeRefused(code: nil, reason: message, cancelled: cancelled) }
                    throw error
                }
                let reason = (error as? BrokerError).map(Self.words) ?? String(describing: error)
                let code: Int? = if case BrokerError.orderRejected(let code, _) = error { code } else { nil }
                endRejected("order-\(ids[0])", code: code, reason: reason)
                if !cancelled.isEmpty { throw BrokerError.closeRefused(code: code, reason: reason, cancelled: cancelled) }
                throw error
            }
            await catchUp()
            registry.doubtUnanswered(ids, book: book)
            let words = doubts[ids[0]]?.error
            if words != nil {
                // IB said something that can be a refusal or a warning. An order that it has not shown by now is looked for once.
                doubts[ids[0]]?.at = .distantPast
                if registry["order-\(ids[0])"]?.isKnownToIB == false, await !sweepOpenOrders() {
                    listSequence += 1
                    lostAnswers.append(LostAnswer(ids: ids.map { "order-\($0)" }, change: nil, sentAt: sentAt, afterSequence: listSequence))
                    throw BrokerError.answerUnknown(id: "order-\(ids[0])", isChange: false, cancelled: cancelled)
                }
                if let entry = registry["order-\(ids[0])"], entry.isKnownToIB {
                    if let words, entry.finished?.outcome == .rejected, entry.rejectReason == nil {
                        // They are the reason that IB left out, and the refusal below tells them.
                        doubts[ids[0]] = nil
                        registry.note(rejection: Self.words(Self.refusal(words)), on: entry.id)
                    } else {
                        tellDoubt(ids[0])
                    }
                }
            }
            if let entry = registry["order-\(ids[0])"], entry.finished?.outcome == .rejected {
                let reason = entry.rejectReason ?? entry.lastNotice ?? "IBKR gave no reason"
                // The words that were kept are the reason unless IB sent one with the order.
                let code = words.flatMap { Self.words(Self.refusal($0)) == reason ? $0.code : nil }
                for id in ids.dropFirst() { registry.forget("order-\(id)") }
                endRejected(entry.id, code: code, reason: reason)
                if !cancelled.isEmpty { throw BrokerError.closeRefused(code: code, reason: reason, cancelled: cancelled) }
                throw BrokerError.orderRejected(code: code, reason: reason)
            }
            let placed = ids.compactMap { registry["order-\($0)"]?.order }
            hub.publish(placed.filter { $0.status.isWorking }.map { .orderUpdated($0) }
                + orderLists)
            guard let order = placed.first else { throw BrokerError.orderNotFound(id: "order-\(ids[0])") }
            return order
        } catch {
            throw Self.brokerError(error)
        }
    }

    /// Cancels the orders a closing order takes the place of, all at once, and waits until each is gone: one that fills beside the
    /// closing order would open a position the other way round. Keel's own ones only. A stop or a target that is held for an entry goes with
    /// it, or it does not when a part of the entry has filled: it is waited for, cancelled itself when it stays, and named when it still
    /// works then (JN3-C2).
    private func cancelSuperseded(_ names: [String]) async throws -> [Order] {
        guard let clientId = session?.clientId else { throw BrokerError.notConnected }
        var orders: [Order] = []
        var held: [Order] = []
        for name in names {
            guard let entry = registry.entry(named: name, clientId: clientId), let order = entry.order, entry.clientId == clientId,
                  !(orders + held).contains(where: { $0.id == order.id }) else { continue }
            if entry.finished == nil, OrderWaitingReason.hasChildHold(order.whyHeld) { held.append(order) } else { orders.append(order) }
        }
        guard !orders.isEmpty || !held.isEmpty else { return [] }
        await withTaskGroup(of: Void.self) { group in
            for order in orders { group.addTask { await self.cancelAndWait(order.id) } }
        }
        if orders.contains(where: { registry[$0.id]?.finished == nil }) { await sweepOpenOrders() }
        // Gone, and nothing more of it was filled while it was being cancelled: the closing order was made for the position before.
        func isGone(_ order: Order) -> Bool {
            guard let ended = registry[order.id]?.finished else { return false }
            return ended.outcome != .filled && ended.order.filledQuantity == order.filledQuantity
        }
        if !held.isEmpty, connection.isConnected, orders.allSatisfy(isGone) { await cancelHeld(held, afterEntry: !orders.isEmpty) }
        orders += held
        let left = orders.filter { !isGone($0) }
        // One that has filled comes first, then one whose cancel has left and is not answered: nobody may say that it could not be
        // cancelled (JN3-C3). Whoever hears of it without a reason follows it.
        let blocking = left.first { registry[$0.id]?.finished != nil } ?? left.first { cancelRefusals[$0.id] == nil } ?? left.first
        let reason = blocking.flatMap { cancelRefusals[$0.id] }
        for order in orders { cancelRefusals[order.id] = nil }
        // One that filled in part and was cancelled then is gone too: what is left of the position stands without it (JN3-C-X3).
        let cancelled = orders.filter { order in
            order.status.isWorking && registry[order.id]?.finished.map { $0.outcome != .filled } == true
        }
        guard let stopping = blocking else {
            guard !connection.isConnected || Task.isCancelled else { return cancelled }
            // Every one of them is gone, and nothing takes their place.
            throw cancelled.isEmpty ? BrokerError.notConnected : BrokerError.closeNotSent(why: .notConnected, cancelled: cancelled)
        }
        throw BrokerError.closeStopped(
            blocking: registry[stopping.id]?.order ?? stopping, reason: reason, cancelled: cancelled
        )
    }

    /// The stops and targets of an entry that is gone. IBKR ends them with it when nothing of it has filled; what it does after a part has
    /// filled is not measured, so Keel looks, and cancels what is still there.
    private func cancelHeld(_ held: [Order], afterEntry: Bool) async {
        if afterEntry {
            let patience = min(1, configuration.cancelAnswerSeconds)
            await withTaskGroup(of: Void.self) { group in
                for order in held where registry[order.id]?.finished == nil {
                    group.addTask { await self.reach(.cancellation(order.id), within: patience) }
                }
            }
            if held.contains(where: { registry[$0.id]?.finished == nil }) { await sweepOpenOrders() }
        }
        await withTaskGroup(of: Void.self) { group in
            for order in held { group.addTask { await self.cancelAndWait(order.id, evenHeld: true) } }
        }
        if held.contains(where: { registry[$0.id]?.finished == nil }) { await sweepOpenOrders() }
    }

    private func cancelAndWait(_ id: String, evenHeld: Bool = false) async {
        guard registry[id]?.finished == nil else { return }
        cancelRefusals[id] = nil
        await reach(.cancellation(id), within: configuration.cancelAnswerSeconds) {
            do { try await self.cancelOwnOrder(id, evenHeld: evenHeld) } catch { await self.cancellationFailed(id, error) }
        }
    }

    private func cancellationFailed(_ id: String, _ error: any Error) {
        cancelRefusals[id] = (error as? BrokerError)?.description
        arrive(.cancellation(id))
    }

    private static let partialReason = "Only a part of this order reached IBKR: its stop or target is missing. Cancel it and send it again."
    private static let heldReason = "Held at IBKR until its entry order fills. Cancel the entry order to cancel it."

    /// One of Keel's own working orders, by its name.
    private func ownWorkingOrder(_ id: String) throws -> (entry: IBOrderRegistry.Entry, order: Order, orderId: Int32) {
        guard let clientId = session?.clientId, let entry = registry.entry(named: id, clientId: clientId), entry.finished == nil,
              entry.status.isWorking, let order = entry.order else { throw BrokerError.orderNotFound(id: id) }
        guard entry.clientId == clientId, let orderId = entry.orderId, orderId != 0 else {
            throw BrokerError.foreignClientOrderCannotModifyOrSingleCancel(orderId: order.id, clientId: order.clientId)
        }
        return (entry, order, orderId)
    }

    public func modifyOrder(id: String, patch: BrokerOrderPatch, in number: AccountNumber) async throws -> Order {
        try requireTrading(in: number)
        // On the disk before the change leaves (A95). What was true before is asked again behind it.
        let known = try ownWorkingOrder(id)
        // The change of an order that never arrived would be a new order.
        guard !known.order.isUnconfirmed else {
            throw BrokerError.orderNotModifiable(id: known.order.id, reason: "IBKR has not confirmed this order yet.")
        }
        await OrderDeparture.isAboutToLeave(known.entry.id)
        try requireTrading(in: number)
        let (entry, order, orderId) = try ownWorkingOrder(id)
        guard order.status != .pendingCancel else {
            throw BrokerError.orderNotModifiable(id: order.id, reason: "Cancel requested. May still fill until IBKR confirms.")
        }
        guard !OrderWaitingReason.hasChildHold(order.whyHeld) else {
            throw BrokerError.orderNotModifiable(id: order.id, reason: Self.heldReason)
        }
        guard !order.hasUnshownCondition else {
            throw BrokerError.orderNotModifiable(
                id: order.id, reason: "It waits for a condition Keel does not show. Change it in the program that placed it."
            )
        }
        // Its family was cut off on the way, and it waits at the Gateway for the rest: a change would let it work alone.
        guard order.transmit else {
            throw BrokerError.orderNotModifiable(id: order.id, reason: Self.partialReason)
        }
        var changed = try IBOrderMapper.applying(patch, to: entry.wire, of: order, contract: order.contract, now: clock.now)
        changed.orderId = orderId
        let change = IBOrderRegistry.Entry.Change(old: entry.wire, new: changed)
        registry.markChangeSent(entry.id, change)
        let sentAt = clock.now
        do {
            try await send(
                [.placeOrder(IBPlaceOrderRequest(orderId: orderId, contract: entry.contract, order: changed))], awaiting: orderId, change: change
            )
        } catch {
            let words = changeDoubts.removeValue(forKey: orderId)
            if case BrokerError.answerUnknown = error {
                if let words { tellNotice(words, about: entry.id) }
                listSequence += 1
                lostAnswers.append(LostAnswer(ids: [entry.id], change: change, sentAt: sentAt, afterSequence: listSequence))
                throw BrokerError.answerUnknown(id: entry.id, isChange: true)
            }
            registry.forgetChange(entry.id)
            throw Self.brokerError(error)
        }
        await catchUp()
        // Words of IB that can be a warning or the refusal: a notice when the change shows, the refusal when the list does not have it.
        var words = changeDoubts.removeValue(forKey: orderId)
        defer { if let words { tellNotice(words, about: entry.id) } }
        // No word in time, or none that shows the change: IB does not repeat an order for the closing auction. The list has it.
        if let now = registry[entry.id], now.finished == nil, IBOrderMapper.isUnchanged(now.wire, by: change) {
            let isListed = await sweepOpenOrders()
            if let now = registry[entry.id], now.finished == nil, IBOrderMapper.isUnchanged(now.wire, by: change) {
                if isListed, let refusal = words {
                    words = nil
                    let reason = Self.words(Self.refusal(refusal))
                    made("the change is refused: the list does not have it", of: refusal, order: entry.id)
                    noteRefused(entry.id, code: refusal.code, reason: reason)
                    registry.forgetChange(entry.id)
                    throw BrokerError.changeRefused(id: entry.id, code: refusal.code, reason: reason)
                }
                throw BrokerError.changeUnconfirmed(id: entry.id)
            }
        }
        guard let now = registry[entry.id], let updated = now.order,
              now.finished.map({ $0.outcome == .filled || !IBOrderMapper.isUnchanged(now.wire, by: change) }) ?? true else {
            throw BrokerError.orderNotModifiable(id: order.id, reason: "The order ended before the change arrived.")
        }
        hub.publish(.orderUpdated(updated))
        // The rest of the change is in, but the cap still stands: nobody may believe that it is gone.
        if patch.removesPriceCap, (updated.relevantPriceCap ?? 0) > 0 { throw BrokerError.changeUnconfirmed(id: entry.id) }
        return updated
    }

    public func cancelOrder(id: String, in number: AccountNumber) async throws {
        try requireTrading(in: number)
        try await cancelOwnOrder(id)
    }

    private func cancelOwnOrder(_ id: String, evenHeld: Bool = false) async throws {
        let (entry, order, orderId) = try ownWorkingOrder(id)
        guard evenHeld || !OrderWaitingReason.hasChildHold(order.whyHeld) else {
            throw BrokerError.orderNotModifiable(id: order.id, reason: Self.heldReason)
        }
        guard order.status != .pendingCancel else { return }
        cancelsAsked.insert(entry.id)
        do {
            try await client.send(.cancelOrder(IBCancelOrderRequest(orderId: orderId)))
        } catch {
            cancelsAsked.remove(entry.id)
            throw told(error)
        }
        // The refusal can be here already.
        guard cancelsAsked.contains(entry.id) else { return }
        if registry[entry.id]?.finished == nil { publish(registry.markCancelRequested(entry.id, book: book)) }
    }

    /// Cancels every order of the account, those of other programs included: IB has one request for that. It takes the orders of all
    /// accounts of the sign-in, so with several of them Keel cancels its own orders of this one, one by one.
    public func cancelAllOrders(in number: AccountNumber) async throws {
        try requireTrading(in: number)
        if let session, session.managedAccounts.count > 1 {
            var firstError: (any Error)?
            for order in registry.open where order.isPlacedByKeel(clientId: Int(session.clientId))
                && !OrderWaitingReason.hasChildHold(order.whyHeld) {
                // What stops one of them stops them all.
                try requireTrading(in: number)
                // Ended meanwhile, by a fill or with the other side of its group.
                guard registry[order.id].map({ $0.finished == nil && $0.status.isWorking }) == true else { continue }
                do { try await cancelOwnOrder(order.id) } catch {
                    switch error as? BrokerError {
                    case .readOnlyAPI, .notConnected, .anotherAccount: throw error
                    case .orderNotFound: continue
                    default: firstError = firstError ?? error
                    }
                }
            }
            if let firstError { throw firstError }
            return
        }
        let asked = Set(registry.open.map(\.id))
        cancelsAsked.formUnion(asked)
        do {
            try await client.send(.reqGlobalCancel(IBGlobalCancelRequest()))
        } catch {
            cancelsAsked.subtract(asked)
            throw told(error)
        }
        for order in registry.open where !OrderWaitingReason.hasChildHold(order.whyHeld) && cancelsAsked.contains(order.id) {
            publish(registry.markCancelRequested(order.id, book: book))
        }
    }

    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        try requireTrading(in: request.accountId)
        guard request.contract.kind == .option else {
            throw BrokerError.exerciseNotAllowed(reason: "Only an option contract can be exercised.")
        }
        guard request.quantity >= 1 else {
            throw BrokerError.exerciseNotAllowed(reason: "Exercise quantity must be at least 1 contract.")
        }
        do {
            try await requireLists(symbol: request.contract.symbol, acceptsUnknownOrders: request.acceptsUnknownOrders == true)
        } catch BrokerError.invalidOrderRequest(let reason) {
            throw BrokerError.exerciseNotAllowed(reason: reason)
        }
        try requireTrading(in: request.accountId)
        let held = currentPositions().first { $0.contract.id == request.contract.id }
        let size = held?.quantity ?? 0
        if size < 0 {
            throw BrokerError.exerciseNotAllowed(
                reason: "Only a long option can be exercised. You are short \(KeelFormat.quantity(abs(size))) \(request.contract.displayLabel): "
                    + "the holder decides, and IBKR assigns you if it is exercised."
            )
        }
        guard let held, size >= Decimal(request.quantity) else {
            throw BrokerError.exerciseNotAllowed(
                reason: "Only a long option can be exercised. You hold \(KeelFormat.quantity(size)) \(request.contract.displayLabel)."
            )
        }
        do {
            await client.takeNumberTurn()
            let orderId: Int32
            do {
                orderId = try await client.allocateOrderId()
                try requirePreviewing(in: request.accountId)
            } catch {
                await client.endNumberTurn()
                throw error
            }
            let wire = IBExerciseOptionsRequest(
                orderId: orderId, contract: IBContractMapper.wire(held.contract), exerciseAction: Int32(request.action.ibActionCode),
                exerciseQuantity: Int32(clamping: request.quantity), account: held.accountId.text, override: request.overrideAutomaticAction
            )
            // The number is known until the day is over: IB confirms nothing here, and a refusal can take its time.
            exercises[orderId] = SentExercise(request: request, tradeDate: SessionSchedule.usEquities.tradeDate(at: clock.now))
            try await send([.exerciseOptions(wire)], awaiting: orderId, endsNumberTurn: true)
        } catch {
            let error = Self.brokerError(error)
            if case BrokerError.gatewayError(_, let message) = error { throw BrokerError.exerciseNotAllowed(reason: message) }
            if case BrokerError.answerUnknown = error {
                throw BrokerError.exerciseNotAllowed(reason: BrokerError.exerciseUnanswered)
            }
            throw error
        }
        later(.positions)
    }
}
