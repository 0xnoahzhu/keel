import Foundation
import KeelDomain
import KeelStorage

/// What the store remembers about the risks of held options that it has told (`PLAN.md` G03).
@MainActor
final class OptionRiskWatch {
    /// The risks are looked at once in this time at the most, however fast the prices come.
    static let pause: TimeInterval = 1

    fileprivate struct HeldOption: Equatable {
        let positionId: String
        let quantity: Decimal
    }

    /// The notices of this run and whether they were urgent. The notifications that are kept know it after a restart; this knows
    /// it of one that the person has deleted or that Keel does not keep.
    fileprivate var told: [String: Bool] = [:]
    /// The held options of the last look; `nil` before the first one.
    fileprivate var held: [HeldOption]?
    fileprivate var lastLook: Date?
    fileprivate var isLooking = false
    /// Something changed within the pause: the next price of any symbol looks, or the clock of the alerts (`alertClockTicked`).
    fileprivate(set) var isDue = false
    /// The day of the last look at the clock: the days to an expiry are counted by the calendar, not by trade dates.
    private var day: TradeDate?

    /// Whether another calendar day has begun in New York since the last call.
    func hasDayChanged(to today: TradeDate) -> Bool {
        defer { day = today }
        return day.map { $0 != today } ?? false
    }
}

/// A held option may be assigned, expires, or stands at its strike before the expiry. Each of these is told once for each account,
/// contract and calendar day in New York, and once more when it becomes urgent (`FEATURE-SPEC.md` 1, 6 and 7).
extension KeelStore {
    /// One risk of one contract in one account. Its notice of a day has the same id every time, so a more urgent one takes
    /// the place of the earlier one, in the lists and in Notification Center.
    private struct RiskOfPosition {
        let alert: RiskAlert
        let position: Position

        var stem: String { "\(KeelStore.noticeStem(of: position))\(alert.kind.rawValue)-" }
    }

    nonisolated private static func noticeStem(of position: Position) -> String {
        "\(noticeStem(in: position.accountId))\(position.contract.id)-"
    }

    /// With the whole number: two accounts can hold the same contract, and their masked numbers can be the same.
    nonisolated private static func noticeStem(in account: AccountNumber) -> String { "risk-\(account.text)-" }

    // MARK: - When to Look

    /// Called when the positions came (`contractId` is `nil`) or a quote did. The answer is `true` when the notifications changed.
    func optionRisksMayHaveChanged(byQuoteOf contractId: String? = nil) async -> Bool {
        let watch = optionRiskWatch
        let options = livePositions.filter { $0.contract.kind == .option }
        let held = options.map { OptionRiskWatch.HeldOption(positionId: $0.id, quantity: $0.quantity) }
        if let contractId, held == watch.held, !watch.isDue {
            guard options.contains(where: { equityOrIndexContract(forSymbol: $0.contract.symbol)?.id == contractId }) else { return false }
        }
        watch.held = held
        let sinceLastLook = watch.lastLook.map { clock.now.timeIntervalSince($0) } ?? .infinity
        guard !watch.isLooking, !(0..<OptionRiskWatch.pause).contains(sinceLastLook) else {
            watch.isDue = true
            return false
        }
        return await lookAtOptionRisks()
    }

    // MARK: - Looking

    /// A price counts when it came on the line that is open now and is not frozen: a risk neither begins nor ends on an old one.
    private func hasPriceOfNow(_ position: Position) -> Bool {
        guard let underlying = equityOrIndexContract(forSymbol: position.contract.symbol),
              alertWatch.contractsWithLiveQuote.contains(underlying.id),
              let quote = liveQuote(for: underlying), quote.last != nil else { return false }
        return quote.feedKind == .live || quote.feedKind == .delayed
    }

    func lookAtOptionRisks() async -> Bool {
        let watch = optionRiskWatch
        guard connectionState.isConnected, !watch.isLooking, let account = shownAccount else { return false }
        watch.isLooking = true
        defer { watch.isLooking = false }
        watch.isDue = false
        // Before the first price of now there was nothing to see: it does not wait for the pause.
        if livePositions.contains(where: { $0.contract.kind == .option && hasPriceOfNow($0) }) { watch.lastLook = clock.now }
        guard let kept = try? await notificationStore.allEntries(for: account), account == shownAccount else { return false }

        let today = newYorkDay
        let notices = kept.filter { $0.item.kind == .optionRisk }
        let options = livePositions.filter { $0.contract.kind == .option && $0.accountId == account }
        let watched = options.filter(hasPriceOfNow)
        let risks = positionRisks().compactMap { alert -> RiskOfPosition? in
            guard alert.kind != .concentration, let position = watched.first(where: { $0.id == alert.positionId }) else { return nil }
            return RiskOfPosition(alert: alert, position: position)
        }

        var hasChanged = false
        var toldNow: Set<String> = []
        for risk in risks {
            let id = risk.stem + today.yyyymmdd
            // A notice of the day about the same contract that does not come from here has said it too.
            let earlier = notices.first { $0.id == id } ?? notices.first {
                !Self.isFromHere($0) && Self.names(risk.position.contract, in: $0.item) && TradeDate(easternCalendarDateOf: $0.item.timestamp) == today
            }
            let wasUrgent = [watch.told[id], earlier?.originallyNeededAction].compactMap { $0 }.max { !$0 && $1 }
            guard wasUrgent == nil || (risk.alert.isUrgent && wasUrgent == false) else {
                watch.told[id] = wasUrgent
                continue
            }
            watch.told[id] = risk.alert.isUrgent
            toldNow.insert(id)
            await deliverCategoryNotification(
                preferenceKind: .optionRisk, soundCue: .optionRisk, owner: .account(account), item: notice(of: risk, id: id)
            )
            hasChanged = true
        }

        // What Needs Action follows the risk, without a sound: it leaves the list when there is nothing left to do.
        guard account == shownAccount else { return hasChanged }
        var isOver: [String: Bool] = [:]
        for entry in notices where entry.originallyNeededAction && !entry.isHandled && !toldNow.contains(entry.id) {
            guard let now = isOverNow(entry, today: today, options: options, watched: watched, risks: risks), now != entry.isOver else { continue }
            isOver[entry.id] = now
        }
        if !isOver.isEmpty {
            try? await notificationStore.setOver(isOver, in: account)
            await refreshNotificationsAndUndoState()
            hasChanged = true
        }
        return hasChanged
    }

    /// Whether what a notice warns of is over; `nil` while nobody knows.
    private func isOverNow(
        _ entry: StoredNotificationEntry, today: TradeDate, options: [Position], watched: [Position], risks: [RiskOfPosition]
    ) -> Bool? {
        let isFromHere = Self.isFromHere(entry)
        let position = options.first { position in
            isFromHere ? entry.id.hasPrefix(Self.noticeStem(of: position)) : Self.names(position.contract, in: entry.item)
        }
        guard let position else { return alertWatch.hasLivePositions ? true : nil }
        guard watched.contains(where: { $0.id == position.id }) else { return nil }
        // The notice of today says what is to be done; that of an earlier day has nothing to add.
        guard TradeDate(easternCalendarDateOf: entry.item.timestamp) == today else { return true }
        return !risks.contains { risk in
            guard risk.position.id == position.id else { return false }
            return isFromHere ? entry.id.hasPrefix(risk.stem) : risk.alert.kind != .expiration
        }
    }

    private static func isFromHere(_ entry: StoredNotificationEntry) -> Bool { entry.id.hasPrefix("risk-") }

    private static func names(_ contract: Contract, in item: NotificationItem) -> Bool {
        ([item.title] + item.facts.map(\.value)).contains { $0.hasSuffix(contract.displayLabel) || $0.contains("\(contract.displayLabel) ") }
    }

    // MARK: - The Notice

    private func notice(of risk: RiskOfPosition, id: String) -> NotificationItem {
        let position = risk.position
        let side = position.quantity < 0 ? "Short" : "Long"
        var facts = [NotificationFact(
            label: "Position",
            value: "\(side) \(KeelFormat.quantity(abs(position.quantity))) \u{00B7} \(position.contract.displayLabel)"
        )]
        let symbol = position.contract.symbol
        if let last = equityOrIndexContract(forSymbol: symbol).flatMap({ liveQuote(for: $0)?.last }) {
            facts.append(NotificationFact(label: "Underlying", value: "\(symbol) \(KeelFormat.price(last))"))
        }
        return risk.alert.toNotificationItem(timestamp: clock.now, id: id, facts: facts)
    }

    /// What macOS shows of a notification while Keel is open: with "No balances or positions" a risk names the stock only.
    func withoutPosition(_ item: NotificationItem) -> NotificationItem {
        guard item.kind == .optionRisk, let symbol = item.symbol,
              settings.hideBalancesInNotifications else { return item }
        let english = Localizer.english
        return NotificationItem(
            id: item.id,
            timestamp: item.timestamp,
            kind: item.kind,
            symbol: symbol,
            title: english.slotted("notifications.text.riskOutside", ["sym": symbol]),
            body: english.string("notifications.text.riskOutsideBody"),
            destination: item.destination,
            needsAction: item.needsAction,
            isUnread: item.isUnread
        )
    }
}
