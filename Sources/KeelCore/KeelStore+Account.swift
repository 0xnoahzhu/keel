import Foundation
import KeelDomain
import KeelStorage

// One account is on show, and nothing of another ever stands beside it (`PLAN.md` A49, `FEATURE-SPEC.md` 9.8).
//
// Where it is decided what goes when the account changes. Whoever adds something of an account adds it there:
//  - `KeelStore.leaveAccount(for:with:)`: everything the store holds in memory;
//  - `TradingWorkspace.leaveAccount()`, `PeekWorkspaceState.leaveAccount()`, `AlertWatching.leaveAccount()`, `TradeHistory.leaveAccount()`:
//    their parts of it;
//  - `BrokerEvent.accountId`: whose a message of the broker is; one of another account is dropped in `processBrokerEvent`;
//  - `NotificationKind.belongsToAccount` and `AlertRule.belongsToAccount`: whose a stored notice or alert is.

/// What the store knows about the accounts beyond the one on show.
public struct AccountDesk: Sendable {
    /// Those IB Gateway has named, the last one first (`config/accounts.json`).
    var seen: [BrokerAccount] = []
    /// Those the Gateway in reach can show.
    var offered: [BrokerAccount] = []
    /// What to say after a change that IB Gateway made.
    public internal(set) var note: AccountChangeNote?
    /// The first run with IB Gateway, and the simulated market has alerts (`KeelStore+Markets.swift`).
    var tellsOfSimulatedAlerts = false
    /// Picked by the person; Keel is not there yet.
    var picked: AccountNumber?
    /// The person comes from the note of an import and wants to see the trades.
    var goesToHistory = false
    var isChanging = false
    /// The account on show, when no Gateway answers for it.
    public internal(set) var unreachable: AccountNumber?
    var ordersOnTheirWay = 0
    var waitingForAnswers: [CheckedContinuation<Void, Never>] = []
}

/// IB Gateway was signed in to another account.
public struct AccountChangeNote: Sendable, Hashable {
    public let account: AccountNumber
    /// An order was being written, and went with the account it was for.
    public let closedOrder: Bool
}

/// One row of the popover at the title and of the menu Keel › Account.
public struct AccountChoice: Sendable, Hashable, Codable, Identifiable {
    public let number: AccountNumber
    /// PAPER or LIVE.
    public let modeText: String
    public let placeText: String
    public let isShown: Bool

    public var id: AccountNumber { number }
    public var menuTitle: String { "\(modeText) \(number.masked)" }
}

extension KeelStore {
    public static let accountPopoverId = "account"

    // MARK: - Which Accounts There Are

    /// The accounts Keel knows: named by IB Gateway now or earlier, or by an imported statement.
    public var accountChoices: [AccountChoice] {
        let places = Dictionary((accountDesk.offered + accountDesk.seen).map { ($0.number, $0) }) { first, _ in first }
        let numbers = Set(places.keys).union(tradeHistory.accounts).union(shownAccount.map { [$0] } ?? [])
        return numbers.sorted { ($0.mode == .paper ? 0 : 1, $0) < ($1.mode == .paper ? 0 : 1, $1) }.map { number in
            AccountChoice(
                number: number,
                modeText: phraseBook.accountModeLabel(number.mode),
                placeText: placeText(of: places[number]),
                isShown: number == shownAccount
            )
        }
    }

    private func placeText(of account: BrokerAccount?) -> String {
        guard let account else { return localizer.string("account.place.statement") }
        return account.isOnThisMac
            ? localizer.format("account.place.thisMac", String(account.port))
            : localizer.format("account.place.other", account.host, String(account.port))
    }

    public func fullName(of number: AccountNumber) -> String {
        phraseBook.accountName(number)
    }

    /// An invented day keeps its accounts in its own folder, which every start empties.
    var accountsDisk: DiskStore { marketDisk.passing }

    func seenAccounts() async -> [BrokerAccount] {
        (await log.attempt("read the accounts") { try await accountsDisk.loadAccounts() }) ?? []
    }

    private func rememberAccounts() async {
        accountDesk.offered = await broker.accounts()
        guard let shownAccount, connectionState.accountId == shownAccount else { return }
        let place = accountDesk.offered.first { $0.number == shownAccount } ?? gatewayInfo.map {
            BrokerAccount(number: shownAccount, host: $0.host, port: $0.port)
        }
        guard let place, accountDesk.seen.first != place else { return }
        accountDesk.seen = [place] + accountDesk.seen.filter { $0.number != shownAccount }
        await log.attempt("save the accounts") { try await accountsDisk.saveAccounts(accountDesk.seen) }
    }

    // MARK: - What Is Stored

    /// What Keel stored before it knew the number of an account belongs to the first one that connects.
    private func claimStored(for account: AccountNumber) async {
        await log.attempt("claim the notifications") { try await notificationStore.claim(for: account) }
        await log.attempt("claim the alerts") { try await marketDisk.alerts.claimAlerts(for: account) }
        await log.attempt("claim the risk per trade") { try await settingsStore.claimRiskPerTrade(for: account) }
        if let settings = (await log.attempt("read the settings") { try await settingsStore.current() }) { adoptSettings(settings) }
    }

    // MARK: - The First One

    /// The connection of a start: the account IB Gateway names is on show from the first moment.
    func beginWithConnectedAccount() async {
        // The person may have picked an account before any connection stood (`goToPicked`).
        let isPicked = accountDesk.isChanging
        accountDesk.isChanging = true
        defer { accountDesk.isChanging = isPicked }
        if let named = connectionState.accountId {
            await claimStored(for: named)
            beginAccount(named, with: (await log.attempt("read the alerts") { try await keptAlerts(of: named) }) ?? alertEngineState.rules)
            if !firstStart.alerts.isEmpty { await log.attempt("save alerts") { try await saveAlertRules() } }
            if !firstStart.notifications.isEmpty, (try? await notificationStore.allEntries(for: named))?.isEmpty == true {
                await log.attempt("keep the notifications") { try await notificationStore.appendAll(firstStart.notifications, for: named, asOf: clock.now) }
            }
        }
        await tellOfSimulatedAlerts()
        await readAccount()
        await rememberAccounts()
        market.track { [weak self] in await self?.tradeHistory.load() }
    }

    // MARK: - The Person Picks One

    /// An order that a change of the account would close: open, or kept for later.
    var isOrderBeingWritten: Bool {
        (activeOrderDraft != nil && trading.review?.review.arming.isSending != true) || !parkedOrderDraftsByKey.isEmpty
    }

    /// A row of the popover, of the menu, or the button beside an imported statement. Keel asks before LIVE, and before it closes an
    /// order that is being written.
    public func chooseAccount(_ number: AccountNumber, forHistory: Bool = false) {
        guard !isLocked, !isAwaitingConnectionAfterReset else {
            return logAccountChange(
                from: shownAccount, to: number, by: "person", step: "refused", why: isLocked ? "Keel is locked" : "Keel was reset"
            )
        }
        if canOnlyLook(at: number) || (number == shownAccount && tradeHistory.lookedAt != nil) {
            closePopover()
            Task { [weak self] in await self?.lookAtHistory(of: number == self?.shownAccount ? nil : number) }
            return
        }
        guard number != shownAccount || accountDesk.picked != nil else {
            logAccountChange(from: shownAccount, to: number, by: "person", step: "refused", why: "it is on show")
            closePopover()
            return
        }
        accountDesk.goesToHistory = forHistory
        let hasOrder = isOrderBeingWritten
        guard number.mode == .live || hasOrder else {
            closePopover()
            Task { [weak self] in await self?.changeAccount(to: number) }
            return
        }
        logAccountChange(from: shownAccount, to: number, by: "person", step: "asked", why: hasOrder ? "an order is being written" : "it is a live one")
        let isLive = number.mode == .live
        let message = localizer.string(isLive ? "account.ask.live.text" : "account.ask.paper.text")
        let order = localizer.string("account.ask.order")
        let gap = localizer.language == .simplifiedChinese ? "" : " "
        openAccountAlert(ConfirmationAlertOverlay(
            kind: .changeAccount(number),
            title: localizer.string(isLive ? "account.ask.live.title" : "account.ask.paper.title"),
            message: hasOrder ? message + gap + order : message,
            buttons: [
                AlertButtonSpec(id: "cancel", title: localizer.string("account.ask.cancel"), role: .cancel),
                // Not the button of the Return key: Return has just chosen the row, and a second one shall not go to LIVE.
                AlertButtonSpec(
                    id: "changeAccount", title: localizer.format("account.ask.go", phraseBook.accountModeLabel(number.mode))
                )
            ]
        ))
    }

    /// Goes to an account without asking. Of two quick picks the last one counts.
    public func changeAccount(to number: AccountNumber) async {
        accountDesk.picked = number
        if accountDesk.ordersOnTheirWay > 0, connectionState.isConnected {
            logAccountChange(from: shownAccount, to: number, by: "person", step: "waits", why: "an order has no answer yet")
        }
        await settleAccount()
    }

    // MARK: - The Change

    /// Brings the store to the account that was picked, or that IB Gateway is signed in to. One change after the other: whoever comes
    /// while one is on its way leaves it to that one.
    func settleAccount() async {
        guard !accountDesk.isChanging else { return }
        accountDesk.isChanging = true
        defer { accountDesk.isChanging = false }
        while true {
            if let next = accountDesk.picked {
                await ordersAnswered()
                guard accountDesk.picked == next else { continue }
                accountDesk.picked = nil
                await goToPicked(next)
            } else if let named = await broker.connectionState().accountId, named != shownAccount, accountDesk.picked == nil {
                await follow(named)
            } else if accountDesk.picked == nil {
                return
            }
        }
    }

    private func goToPicked(_ next: AccountNumber) async {
        let showsHistory = accountDesk.goesToHistory
        accountDesk.goesToHistory = false
        guard next != shownAccount || accountDesk.unreachable == next else { return }
        let (former, start, why) = (shownAccount, ContinuousClock.now, firstConnectionDesk.whyInLog)
        if next != shownAccount {
            await leave(for: next)
            accountDesk.note = nil
        }
        let isFirst = isAwaitingFirstConnection
        if isFirst { firstConnectionDesk.endAttempt() }
        do {
            try await broker.showAccount(next)
            accountDesk.unreachable = nil
            logAccountChange(from: former, to: next, by: "person", step: "done")
            if isFirst { await takeOverConnection() }
            if isAwaitingFirstConnection {
                connectionWasRefused(Self.serversAway, after: start.duration(to: .now))
            } else if isFirst {
                firstConnectionStands(after: start.duration(to: .now), why: why)
            }
        } catch {
            accountDesk.unreachable = next
            logAccountChange(from: former, to: next, by: "person", step: "refused", why: String(describing: error))
        }
        await arrive()
        if showsHistory {
            await navigate(to: .history)
        }
    }

    /// IB Gateway is signed in to another account: Keel shows that one, and one line says so.
    private func follow(_ named: AccountNumber) async {
        let isFirst = shownAccount == nil
        logAccountChange(from: shownAccount, to: named, by: "gateway", step: "done")
        let closedOrder = isOrderBeingWritten
        await leave(for: named)
        accountDesk.unreachable = nil
        accountDesk.note = isFirst ? nil : AccountChangeNote(account: named, closedOrder: closedOrder)
        if accountDesk.note != nil { anotherMac.dismissDone() }
        await arrive()
    }

    /// The numbers of the old account go in one step; what is stored of the next one is read before it.
    private func leave(for next: AccountNumber) async {
        let former = shownAccount
        await saveRunningAlertValues()
        let lost = trading.unanswered.values.map(\.order)
        let openCancels = ordersWithOpenCancel
        let alerts = (await log.attempt("read the alerts") { try await keptAlerts(of: next) }) ?? []
        await undoStack.clearAll()
        leaveAccount(for: next, with: alerts)
        // Once more, for a note that was on its way there.
        await undoStack.clearAll()
        if let former { for order in lost { await tellOfLostAnswer(order, in: former) } }
        for order in openCancels {
            await tellOfLostAnswer(
                OrderTicketViewModel.draft(for: order), in: order.accountId, detail: "cancel.fact.accountChanged", quantity: order.totalQuantity
            )
        }
    }

    private func arrive() async {
        if let shownAccount, accountDesk.seen.isEmpty, await broker.connectionState().accountId == shownAccount {
            await claimStored(for: shownAccount)
            if let alerts = (await log.attempt("read the alerts") { try await keptAlerts(of: shownAccount) }) { changeAlertEngine { $0.rules = alerts } }
        }
        await readAccount()
        alertsOfAccountCame()
        await rememberAccounts()
        await findKeptOrders()
        await tradeHistory.load()
        await refreshNotificationsAndUndoState()
        updateMarketNeeds()
        tradingDidChange()
    }

    // MARK: - Orders on Their Way

    /// Returns when every message about an order has its answer, or when the connection that would bring it is gone.
    func ordersAnswered() async {
        guard accountDesk.ordersOnTheirWay > 0, connectionState.isConnected else { return }
        await withCheckedContinuation { accountDesk.waitingForAnswers.append($0) }
    }

    func ordersAreAnswered() {
        let waiting = accountDesk.waitingForAnswers
        accountDesk.waitingForAnswers = []
        waiting.forEach { $0.resume() }
    }

    /// Nobody waits any more for the answer about an order of an account that Keel has left: its notices say where to look.
    func tellOfLostAnswer(
        _ order: OrderDraft?, in account: AccountNumber, detail key: String = "review.fact.accountChanged", quantity: Decimal? = nil,
        cancelled: [Order] = []
    ) async {
        let english = TradingPhrases(localizer: .english, now: clock.now)
        let detail = Localizer.english.string(key)
        let notice = order.map { OrderNotice(
            .answerLost, $0, detail: detail, cancelledBefore: cancelled.map(OrderTicketViewModel.draft(for:)), orderQuantity: quantity
        ) }
        await deliverCategoryNotification(
            preferenceKind: .order,
            soundCue: .order,
            owner: .account(account),
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "ord"),
                timestamp: clock.now,
                kind: .order,
                symbol: order?.contract.symbol,
                title: notice.map(english.title(of:)) ?? Localizer.english.string("notifications.fact.answerLost"),
                body: notice.map { english.body(of: $0, at: clock.now) } ?? detail,
                destination: "orders",
                actionLabel: "Show in Orders",
                needsAction: true,
                isUnread: true,
                order: notice
            )
        )
    }

    // MARK: - Whose an Alert's Notice Is

    func owner(of delivery: AlertNotificationDelivery, among rules: [AlertRule], in account: AccountNumber?) -> DataOwner {
        guard let account else { return .everyone }
        guard let id = delivery.alertId, let rule = rules.first(where: { $0.id == id }) else { return .everyone }
        return rule.belongsToAccount ? .account(account) : .everyone
    }

    // MARK: - What Is Said

    /// One line above the pages: IB Gateway changed the account, or none answers for the one that was picked.
    var accountBanner: ConnectionBannerState? {
        if connectionState.isConnected, let note = accountDesk.note {
            let gap = localizer.language == .simplifiedChinese ? "" : " "
            let shows = localizer.string("account.changed.text")
            return .accountChanged(
                title: localizer.format("account.changed.title", fullName(of: note.account)),
                body: note.closedOrder ? shows + gap + localizer.string("account.changed.order") : shows,
                dismissButtonTitle: phraseBook.dismiss
            )
        }
        if let banner = simulatedAlertsBanner { return banner }
        guard !connectionState.isConnected, let account = accountDesk.unreachable else { return nil }
        return .lost(
            sinceTimeText: "",
            attempt: 1,
            title: localizer.format("account.unreachable.title", fullName(of: account)),
            body: localizer.string("account.unreachable.text"),
            attemptSubtitle: "",
            reconnectButtonTitle: phraseBook.reconnectNow,
            settingsButtonTitle: phraseBook.connectionSettings
        )
    }
}

extension TradingWorkspace {
    /// What IBKR says about contracts and what the palette remembers is no matter of an account.
    @MainActor
    mutating func leaveAccount() {
        review?.abandon()
        review = nil
        reviewSheet = nil
        cancelAlertRestsOn = nil
        sentOrderId = nil
        sentNote = nil
        unanswered = [:]
        answers.forget()
        replacedOrders = [:]
        draftNoteOwner = nil
    }
}

extension PeekWorkspaceState {
    /// Where the panel floats and how it looks stays; what it shows goes.
    mutating func leaveAccount() {
        previewedOptionContract = nil
        isPreviewOfChain = false
        focusedChainCursor = nil
        multiSelectionAnchorId = nil
        sessionOrderPlacedAtById = [:]
        fillQuotes = [:]
        fillQuoteAskedFor = nil
        returnedReadings = [:]
    }
}

extension AlertWatching {
    mutating func leaveAccount() {
        (hasLiveAccount, hasLiveDayPnL, hasLivePositions) = (false, false, false)
        positionsSeen = []
        // It looks back for the alerts of the former account. The gap stays, and is asked for again when the next one is there.
        search?.cancel()
        search = nil
    }
}
