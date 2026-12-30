import Foundation
import KeelDomain
import KeelStorage

// Protective stops last seen working for each account (`config/watched-stops.json`, A220 points 3 and 4).
// Keeps the set of working protective stops covering held positions across runs, together with whether the user asked Keel to cancel
// one by hand without a confirmed end yet. Written only when the set changes, and never while the lists are incomplete.

/// Since when a protective stop is seen at work with this time in force. One that is changed to a day order begins anew.
struct StopSeenSince: Sendable, Hashable {
    let date: Date
    let tif: TimeInForce
    let goodTillDate: String?
}

extension KeelStore {
    /// Loads the protective stops kept on disk for the shown account once per connection/account visit, then waits for complete lists.
    func loadWatchedStops() async {
        guard let account = shownAccount, trading.loadedWatchedStops == nil,
              !trading.hasJudgedWatchedStops, !trading.isJudgingWatchedStops else { return }
        let accountsDisk = accountsDisk
        let kept = (try? await accountsDisk.watchedStops(of: account)) ?? []
        guard account == shownAccount, trading.loadedWatchedStops == nil,
              !trading.hasJudgedWatchedStops, !trading.isJudgingWatchedStops else { return }
        trading.loadedWatchedStops = kept
        trading.lastSavedWatchedStops = kept
        await followWatchedStops()
    }

    /// How long to wait after positions and open orders are known before judging watched stops: 2 s once finished orders
    /// have answered, or 10 s when finished orders stay silent (`A240`), so silent finished orders neither block forever nor cause early guessing.
    private var watchedStopsWaitSeconds: Double {
        areFinishedOrdersKnown ? StopOfAFailedClose.secondsForThePosition : StopOfAFailedClose.secondsWithoutFinishedOrders
    }

    /// Waits for complete positions and open orders of this connection (plus 2 s when finished orders are known, or 10 s while
    /// finished orders stay silent; A216, A240) before judging what went while Keel was closed. Once judged, keeps the disk record
    /// aligned with the live working protective stops.
    func followWatchedStops() async {
        guard let account = shownAccount else { return }
        guard connectionState.isConnected, connectionState.accountId == account,
              arePositionsKnown, areOrdersKnown else {
            trading.watchedStopsReadySince = nil
            trading.watchedStopsTask?.cancel()
            trading.watchedStopsTask = nil
            return
        }
        if trading.loadedWatchedStops == nil, !trading.hasJudgedWatchedStops, !trading.isJudgingWatchedStops {
            await loadWatchedStops()
            return
        }
        if !trading.hasJudgedWatchedStops {
            guard !trading.isJudgingWatchedStops else { return }
            let kept = trading.loadedWatchedStops ?? []
            if kept.isEmpty {
                trading.hasJudgedWatchedStops = true
                trading.loadedWatchedStops = nil
                await syncWatchedStops()
                return
            }
            let since = trading.watchedStopsReadySince ?? clock.now
            trading.watchedStopsReadySince = since
            let elapsed = clock.now.timeIntervalSince(since)
            if elapsed < watchedStopsWaitSeconds {
                scheduleWatchedStopsCheck()
                return
            }
            trading.watchedStopsTask?.cancel()
            trading.watchedStopsTask = nil
            trading.watchedStopsReadySince = nil
            trading.isJudgingWatchedStops = true
            let done = await judgeWatchedStops(kept, in: account)
            trading.isJudgingWatchedStops = false
            guard done else { return }
        }
        await syncWatchedStops()
    }

    private func scheduleWatchedStopsCheck() {
        guard trading.watchedStopsTask == nil, let account = shownAccount else { return }
        let clock = clock
        trading.watchedStopsTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, !trading.hasJudgedWatchedStops, let since = trading.watchedStopsReadySince {
                let left = watchedStopsWaitSeconds - clock.now.timeIntervalSince(since)
                let pause = left > 0 ? min(1, max(0.02, left)) : 0.02
                guard (try? await clock.sleep(for: .seconds(pause))) != nil, !Task.isCancelled else { return }
                guard account == shownAccount, connectionState.accountId == account, connectionState.isConnected else { break }
                if clock.now.timeIntervalSince(since) >= watchedStopsWaitSeconds {
                    await followWatchedStops()
                    bumpVersion()
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.trading.watchedStopsTask = nil
        }
    }

    /// Compares the stops last seen working in an earlier run against the complete lists of this connection.
    /// Returns `false` if the connection or lists were lost before the judgement ran, leaving the record intact for the next connection (5b).
    private func judgeWatchedStops(_ kept: [WatchedStop], in account: AccountNumber) async -> Bool {
        let closingQuestions = (try? await accountsDisk.orderQuestions(of: account))?.filter(\.isClosingUnderWay) ?? []
        guard account == shownAccount, connectionState.isConnected, connectionState.accountId == account,
              arePositionsKnown, areOrdersKnown else { return false }
        let ownedByClosing: [Order] = closingQuestions.flatMap { $0.cancelled ?? [] }
            + trading.replacedOrders.values.joined()
            + trading.sentTimes.filter { $0.account == account }.compactMap(\.closing).flatMap(\.replaced)

        // Prioritize stops that IBKR's completed orders explicitly report as cancelled, so if two stops of the same contract went
        // while Keel was closed, the one with a known reason speaks for the position.
        let ordered = kept.sorted { lhs, rhs in
            let leftEnded = liveCompletedOrders.contains { lhs.matches($0.order) && $0.outcome == .cancelled }
            let rightEnded = liveCompletedOrders.contains { rhs.matches($0.order) && $0.outcome == .cancelled }
            return leftEnded && !rightEnded
        }
        struct PendingWarning {
            let order: Order
            let coverage: StopCoverageState
            let entryId: String
            let isFromElsewhere: Bool
            let isKnownCancelled: Bool
            let brokerWords: String?
        }
        var toDeliver: [PendingWarning] = []
        var toldKeys: Set<String> = []
        for watched in ordered {
            if ownedByClosing.contains(where: { watched.matches($0) }) { continue }
            // Skip any stop already cancelled by Keel or tracked live during the startup wait of this run.
            if trading.cancelsSent.contains(watched.order.id)
                || trading.stopsOfFailedClose.values.contains(where: { watched.matches($0.order) }) { continue }
            if let open = liveOpenOrders.first(where: { watched.matches($0) && $0.status.isWorking }) {
                // Point 3: cancelled by hand before quitting, still working now -> follow like A216 and tell nothing.
                if watched.cancelAsked, isHeld(open.contract, exit: open.side) {
                    trading.stopsOfFailedClose[open.id] = StopOfAFailedClose(
                        order: open, isOfClosing: false, wasSaidToWork: true, checksFullCoverage: true
                    )
                    trading.handCancelledStops.insert(open.id)
                }
                continue
            }
            let ended = liveCompletedOrders.first { watched.matches($0.order) }
            if let ended, ended.outcome == .filled || ended.outcome == .rejected || ended.outcome == .expired { continue }
            // Point 5c: only skip as filled when executions make up the stop's whole size (partial fill + cancel still leaves the rest uncovered).
            let filledByExecutions = filledQuantityInExecutions(for: watched.order)
            let totalSize = max(ended?.order.totalQuantity ?? 0, watched.order.totalQuantity)
            let filledQty = max(ended?.order.filledQuantity ?? 0, filledByExecutions)
            if totalSize > 0, filledQty >= totalSize { continue }
            if ended == nil, watched.hasRunOut(at: clock.now, schedule: orderSchedule(of: watched.order.contract)) { continue }
            if let ended {
                if wentWithAnother(ended) { continue }
            } else if wentWithAnotherOrder(watched.order) {
                continue
            }
            guard let coverage = stopCoverage(of: watched.order.contract, exit: watched.order.side), coverage != .covered else { continue }

            // Changed and listed under another number while closed: a new working stop not in `kept` that keeps at least the same cover.
            let currentStops = liveOpenOrders.filter {
                $0.isProtectiveStopOrder && !OrderWaitingReason.hasChildHold($0.whyHeld)
                    && $0.remaining(watched.order.side, of: watched.order.contract) > 0
            }
            let hasReplacement = currentStops.contains { open in !kept.contains { $0.matches(open) } }
            if hasReplacement {
                let before = Self.stopCoverageSum(
                    among: kept.map(\.order), contract: watched.order.contract, exit: watched.order.side
                )
                if coverage.coveredQuantity >= before { continue }
            }

            let key = "\(watched.order.contract.holdingKey)|\(watched.order.side.rawValue)"
            guard toldKeys.insert(key).inserted else { continue }
            let orderToTell = ended?.order ?? watched.order
            let isKnownCancelled = ended?.outcome == .cancelled && ended?.isEndedUnseen == false
            let isFromElsewhere = !watched.cancelAsked && isKnownCancelled
            let day = Int((ended?.completedAt ?? clock.now).timeIntervalSince1970 / 86_400)
            let entryId = "ord-end-\(orderToTell.id)-\(day)"
            trading.toldEnds.insert(entryId)
            toDeliver.append(PendingWarning(
                order: orderToTell,
                coverage: coverage,
                entryId: entryId,
                isFromElsewhere: isFromElsewhere,
                isKnownCancelled: isKnownCancelled,
                brokerWords: isFromElsewhere ? ended.flatMap(Self.reasonOfEnd) : nil
            ))
        }
        // Judged against a complete snapshot: mark done before delivering so no concurrent/later run repeats it.
        trading.hasJudgedWatchedStops = true
        trading.loadedWatchedStops = nil
        for warning in toDeliver {
            await deliverStopWarning(
                order: warning.order,
                coverage: warning.coverage,
                id: warning.entryId,
                isOfClosing: false,
                isFromElsewhere: warning.isFromElsewhere,
                isKnownCancelled: warning.isKnownCancelled,
                isUnseenAfterOutage: false,
                brokerWords: warning.brokerWords
            )
        }
        return true
    }

    /// Notes since when each working protective stop is seen with the time in force it has.
    func rememberWorkingStops(among orders: [Order]? = nil) {
        for order in orders ?? liveOpenOrders where order.status.isWorking && order.isProtectiveStopOrder {
            let since = noted(order) ?? StopSeenSince(date: clock.now, tif: order.tif, goodTillDate: order.goodTillDate)
            for key in Self.keys(of: order) { trading.stopsSeenSince[key] = since }
        }
    }

    private static func keys(of order: Order) -> [String] {
        [order.permId.map { "perm:\($0)" }, "id:\(order.id)"].compactMap(\.self)
    }

    private func noted(_ order: Order) -> StopSeenSince? {
        Self.keys(of: order).compactMap { trading.stopsSeenSince[$0] }
            .filter { $0.tif == order.tif && $0.goodTillDate == order.goodTillDate }.min { $0.date < $1.date }
    }

    /// Since when `order` is seen at work with its time in force, in this run or in the record on the disk. The first time counts and not
    /// the last: after a night Keel's own book still names a day order until it was missing from two lists, and it is one of yesterday.
    func seenSince(_ order: Order) -> Date? {
        if let noted = noted(order) { return noted.date }
        let saved = trading.lastSavedWatchedStops?.first { $0.matches(order) || $0.order.id == order.id }
        if let saved, saved.order.tif == order.tif, saved.order.goodTillDate == order.goodTillDate { return saved.seenAt }
        return ordersCameAt[order.id]
    }

    /// Whether a stop's own time in force (DAY, GTD, OPG, IOC, FOK) has run out by now, from when it was first seen at work.
    func hasStopRunOut(_ order: Order) -> Bool {
        guard let seenAt = seenSince(order) else { return false }
        return WatchedStop(account: order.accountId, order: order, seenAt: seenAt)
            .hasRunOut(at: clock.now, schedule: orderSchedule(of: order.contract))
    }

    /// Writes the current set of working protective stops for the shown account when it differs from what was last written.
    func syncWatchedStops() async {
        guard let account = shownAccount,
              connectionState.isConnected, connectionState.accountId == account,
              arePositionsKnown, areOrdersKnown,
              trading.hasJudgedWatchedStops, !trading.isJudgingWatchedStops else { return }
        // Drop hand-cancel marks once the stop is neither open nor followed nor awaiting a cancel answer.
        trading.handCancelledStops = trading.handCancelledStops.filter { id in
            liveOpenOrders.contains { $0.id == id && $0.status.isWorking }
                || trading.stopsOfFailedClose[id] != nil
                || trading.answers.questions.contains { $0.orders.contains { $0.id == id } }
        }
        let previous = trading.lastSavedWatchedStops ?? []
        let current = currentWatchedStops(for: account, preservingFrom: previous)
        guard !Self.sameWatchedStops(current, previous) else { return }
        trading.lastSavedWatchedStops = current
        let accountsDisk = accountsDisk
        await log.attempt("keep the protective stops that are at work") {
            try await accountsDisk.saveWatchedStops(current, for: account)
        }
    }

    /// Marks working protective stops as hand-cancelled on disk immediately when their cancel leaves (point 3).
    func noteHandCancelAsked(for orders: [Order]) async {
        let stops = orders.filter { $0.isProtectiveStopOrder && (isHeld($0.contract, exit: $0.side) || !arePositionsKnown) }
        guard !stops.isEmpty, let account = stops.first?.accountId, account == shownAccount else { return }
        for order in stops { trading.handCancelledStops.insert(order.id) }
        var updated: [WatchedStop]
        if let saved = trading.lastSavedWatchedStops {
            updated = saved
        } else {
            updated = (try? await accountsDisk.watchedStops(of: account)) ?? []
        }
        for order in stops {
            if let index = updated.firstIndex(where: { $0.matches(order) || $0.order.id == order.id }) {
                updated[index] = WatchedStop(account: account, order: order, seenAt: updated[index].seenAt, cancelAsked: true)
            } else {
                updated.append(WatchedStop(account: account, order: order, seenAt: seenSince(order) ?? clock.now, cancelAsked: true))
            }
        }
        updated.sort { ($0.order.permId ?? 0, $0.order.id) < ($1.order.permId ?? 0, $1.order.id) }
        guard !Self.sameWatchedStops(updated, trading.lastSavedWatchedStops ?? []) else { return }
        trading.lastSavedWatchedStops = updated
        if var loaded = trading.loadedWatchedStops {
            for order in stops {
                if let index = loaded.firstIndex(where: { $0.matches(order) || $0.order.id == order.id }) {
                    loaded[index].cancelAsked = true
                } else {
                    loaded.append(WatchedStop(account: account, order: order, seenAt: seenSince(order) ?? clock.now, cancelAsked: true))
                }
            }
            trading.loadedWatchedStops = loaded
        }
        let accountsDisk = accountsDisk
        await log.attempt("note a hand-cancelled stop on disk") {
            try await accountsDisk.saveWatchedStops(updated, for: account)
        }
    }

    /// Removes the hand-cancel mark when a cancel failed synchronously on the spot without leaving Keel.
    func unmarkHandCancelAsked(for ids: Set<String>) async {
        guard !ids.isEmpty else { return }
        let removed = trading.handCancelledStops.intersection(ids)
        guard !removed.isEmpty else { return }
        trading.handCancelledStops.subtract(removed)
        if trading.hasJudgedWatchedStops {
            await syncWatchedStops()
        } else if let account = shownAccount, var saved = trading.lastSavedWatchedStops {
            for index in saved.indices where removed.contains(saved[index].order.id) { saved[index].cancelAsked = false }
            trading.lastSavedWatchedStops = saved
            let accountsDisk = accountsDisk
            await log.attempt("clear a refused hand-cancel mark on disk") {
                try await accountsDisk.saveWatchedStops(saved, for: account)
            }
        }
    }

    private func currentWatchedStops(for account: AccountNumber, preservingFrom previous: [WatchedStop]) -> [WatchedStop] {
        liveOpenOrders.compactMap { order -> WatchedStop? in
            guard order.accountId == account,
                  order.status.isWorking,
                  order.isProtectiveStopOrder,
                  !OrderWaitingReason.hasChildHold(order.whyHeld),
                  !order.isUnconfirmed,
                  order.remaining(order.side, of: order.contract) > 0,
                  isHeld(order.contract, exit: order.side) else { return nil }
            // The record of an earlier run knows it longer than this run does.
            let prior = previous.first { $0.matches(order) && $0.order.tif == order.tif && $0.order.goodTillDate == order.goodTillDate }
            let seenAt = min(prior?.seenAt ?? clock.now, seenSince(order) ?? clock.now)
            return WatchedStop(account: account, order: order, seenAt: seenAt, cancelAsked: trading.handCancelledStops.contains(order.id))
        }.sorted { ($0.order.permId ?? 0, $0.order.id) < ($1.order.permId ?? 0, $1.order.id) }
    }

    private static func sameWatchedStops(_ lhs: [WatchedStop], _ rhs: [WatchedStop]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            left.account == right.account
                && left.cancelAsked == right.cancelAsked
                && left.order == right.order
                && EasternWallTime(date: left.seenAt).calendarDate == EasternWallTime(date: right.seenAt).calendarDate
        }
    }
}
