import Foundation
import KeelDomain
import KeelStorage

// One account is on show, and nothing of another ever stands beside it (`PLAN.md` A49, `FEATURE-SPEC.md` 9.8). Which one, the login of
// IB Gateway says; Keel offers no way to another (`PLAN.md` A62, `design/r13/ACCOUNT.md`).
//
// Where it is decided what goes when the account changes. Whoever adds something of an account adds it there:
//  - `KeelStore.leaveAccount(for:with:)`: everything the store holds in memory;
//  - `TradingWorkspace.leaveAccount()`, `PeekWorkspaceState.leaveAccount()`, `AlertWatching.leaveAccount()`, `TradeHistory.leaveAccount()`:
//    their parts of it;
//  - `BrokerEvent.accountId`: whose a message of the broker is; one of another account is dropped in `processBrokerEvent`;
//  - `NotificationKind.belongsToAccount` and `AlertRule.belongsToAccount`: whose a stored notice or alert is.

/// What the store knows about the accounts beyond the one on show.
public struct AccountDesk: Sendable {
    /// Those that were on show, the last one first (`config/accounts.json`). A start without a connection shows the first; none of them is
    /// offered.
    var seen: [BrokerAccount] = []
    /// The accounts of the login, as the broker has named them in this session.
    public internal(set) var login: [AccountNumber] = []
    /// What to say after IB Gateway was signed in to another one.
    public internal(set) var note: AccountChangeNote?
    /// The first run with IB Gateway, and the demo market has alerts (`KeelStore+Markets.swift`).
    var tellsOfSimulatedAlerts = false
    /// Another account of the same login, taken in the menu; Keel is not there yet.
    var wanted: AccountNumber?
    var isChanging = false
    /// The orders that were being written when their account went, by the id of the contract. In memory only.
    var keptOrders: [AccountNumber: [String: OrderDraft]] = [:]
    var ordersOnTheirWay = 0
    var waitingForAnswers: [CheckedContinuation<Void, Never>] = []
    /// The accounts whose excess liquidity is below zero, and when that was told last (`KeelStore+MarginWatch.swift`).
    var belowZero: [AccountNumber: MarginBelowZero] = [:]
}

/// IB Gateway was signed in to another account.
public struct AccountChangeNote: Sendable, Hashable {
    public let account: AccountNumber
    /// How many more accounts the login has.
    public var others = 0
    /// The account of before, and how many orders that were being written are kept with it.
    public var former: AccountNumber?
    public var kept = 0
    /// How many are back with the account that is on show now.
    public var stillHere = 0
}

extension KeelStore {
    public static let accountMenuId = "account"

    // MARK: - Which Account It Is

    /// Keel's own market, no account of IBKR: it is called DEMO and shows no number.
    public var isDemo: Bool { simulationControl != nil }

    /// PAPER, LIVE or DEMO.
    public func modeText(of number: AccountNumber) -> String {
        isDemo && number == shownAccount ? localizer.string("toolbar.demo") : phraseBook.accountModeLabel(number.mode)
    }

    /// `PAPER DU\u{2022}\u{2022}\u{2022}4821`; the demo market is `DEMO` alone.
    public func fullName(of number: AccountNumber) -> String {
        isDemo && number == shownAccount ? modeText(of: number) : phraseBook.accountName(number)
    }

    /// More than one: only then is there anything to choose.
    public var accountsOfLogin: [AccountNumber] {
        !isDemo && connectionState.isConnected && accountDesk.login.count > 1 ? accountDesk.login : []
    }

    /// Every number that has been seen: a picture that is kept for a problem hides them.
    public var knownAccounts: [AccountNumber] {
        let all = accountDesk.login + accountDesk.seen.map(\.number) + tradeHistory.accounts + [shownAccount].compactMap(\.self)
        return Array(Set(all)).sorted()
    }

    /// An invented day keeps its accounts in its own folder, which every start empties.
    var accountsDisk: DiskStore { marketDisk.passing }

    func seenAccounts() async -> [BrokerAccount] {
        (await log.attempt("read the accounts") { try await accountsDisk.loadAccounts() }) ?? []
    }

    private func rememberAccounts() async {
        await readLogin()
        guard let shownAccount, connectionState.accountId == shownAccount else { return }
        let place = await broker.accounts().first { $0.number == shownAccount } ?? gatewayInfo.map {
            BrokerAccount(number: shownAccount, host: $0.host, port: $0.port)
        }
        guard let place, accountDesk.seen.first != place else { return }
        accountDesk.seen = [place] + accountDesk.seen.filter { $0.number != shownAccount }
        await log.attempt("save the accounts") { try await accountsDisk.saveAccounts(accountDesk.seen) }
    }

    /// The accounts of the login, once more: they can be others although the account on show is the same.
    func readLogin() async {
        let named = await broker.accounts().map(\.number)
        guard !named.isEmpty, named != accountDesk.login else { return }
        for number in named { log.learn(.account(number.text)) }
        accountDesk.login = named
        bumpVersion()
    }

    /// The account that belongs on show: the one that is, or the one used last, when the login has it; else the first of the login. The
    /// broker is told when it stands at another one.
    private func accountOfLogin() async -> AccountNumber? {
        guard let named = await broker.connectionState().accountId else { return nil }
        await readLogin()
        let used = [shownAccount].compactMap(\.self) + accountDesk.seen.map(\.number)
        guard let last = used.first(where: accountDesk.login.contains), last != named else { return named }
        do {
            try await broker.showAccount(last)
            return last
        } catch {
            return await broker.connectionState().accountId
        }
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
        accountDesk.isChanging = true
        defer { accountDesk.isChanging = false }
        if let named = await accountOfLogin() {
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

    // MARK: - One of the Same Login

    /// A row of the menu at the title. Only an account that the login names can be taken.
    public func changeAccount(to number: AccountNumber) async {
        let why = isLocked ? "Keel is locked" : !accountDesk.login.contains(number) ? "it is not of this login"
            : number == shownAccount && accountDesk.wanted == nil && !accountDesk.isChanging ? "it is on show" : nil
        if let why { return logAccountChange(from: shownAccount, to: number, by: "person", step: "refused", why: why) }
        accountDesk.wanted = number
        if accountDesk.ordersOnTheirWay > 0, connectionState.isConnected {
            logAccountChange(from: shownAccount, to: number, by: "person", step: "waits", why: "an order has no answer yet")
        }
        await settleAccount()
    }

    // MARK: - The Change

    /// Brings the store to the account that was taken in the menu, or that IB Gateway is signed in to. One change after the other: whoever
    /// comes while one is on its way leaves it to that one.
    func settleAccount() async {
        guard !accountDesk.isChanging else { return }
        accountDesk.isChanging = true
        defer { accountDesk.isChanging = false }
        while true {
            if let next = accountDesk.wanted {
                await ordersAnswered()
                guard accountDesk.wanted == next else { continue }
                accountDesk.wanted = nil
                await show(next)
            } else if let named = await accountOfLogin(), named != shownAccount, accountDesk.wanted == nil {
                await follow(named)
            } else if accountDesk.wanted == nil {
                return
            }
        }
    }

    private func show(_ next: AccountNumber) async {
        // The login may have changed while an order was on its way.
        guard next != shownAccount, accountDesk.login.contains(next) else { return }
        let former = shownAccount
        await leave(for: next)
        accountDesk.note = nil
        do {
            try await broker.showAccount(next)
            logAccountChange(from: former, to: next, by: "person", step: "done")
        } catch {
            logAccountChange(from: former, to: next, by: "person", step: "refused", why: String(describing: error))
        }
        await arrive()
    }

    /// IB Gateway is signed in to another account: Keel shows that one, and one line says so.
    private func follow(_ named: AccountNumber) async {
        let former = shownAccount
        logAccountChange(from: former, to: named, by: "gateway", step: "done")
        await leave(for: named)
        accountDesk.note = former.map {
            AccountChangeNote(
                account: named, others: accountDesk.login.count - 1, former: $0, kept: accountDesk.keptOrders[$0]?.count ?? 0,
                stillHere: parkedOrderDraftsByKey.count
            )
        }
        if accountDesk.note != nil { anotherMac.dismissDone() }
        await arrive()
    }

    /// The numbers of the old account go in one step; what is stored of the next one is read before it.
    private func leave(for next: AccountNumber) async {
        let former = shownAccount
        await saveRunningAlertValues()
        // One question that nobody can answer is told at the first change of the login, not at every one (`A107`).
        let lost = trading.unanswered.filter { !$0.value.wasToldAsLost }
        // Another account of the same login still hears of its exercises. A position that is not known says nothing.
        let positions = arePositionsKnown ? livePositions : nil
        let exercises = accountDesk.login.contains { $0 == former } ? [] : openExercises(of: former) { contract in
            positions.map { $0.first { $0.contract.id == contract.id }?.quantity ?? 0 }
        }
        let openCancels = ordersWithOpenCancel
        let alerts = (await log.attempt("read the alerts") { try await keptAlerts(of: next) }) ?? []
        await undoStack.clearAll()
        let failedClose = trading.failedClose
        let closings = trading.closingsOnTheDisk.filter { $0.value.account == former }.keys
        leaveAccount(for: next, with: alerts)
        // Once more, for a note that was on its way there.
        await undoStack.clearAll()
        if let former {
            for (id, lost) in lost {
                await tellOfLostAnswer(lost.order, in: former, cancelled: lost.cancelled)
                await noteQuestionWasTold(id, of: former)
            }
        }
        if let former, let failedClose { await tell(failedClose, in: former) }
        // Back there, only what became of their stops is new.
        if let former { for id in closings.sorted() { await noteQuestionWasTold(id, of: former) } }
        await tellOfLeftExercises(exercises)
        for order in openCancels {
            await tellOfLostAnswer(
                OrderTicketViewModel.draft(for: order), in: order.accountId, detail: "cancel.fact.accountChanged", quantity: order.totalQuantity, cancelled: []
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

    // MARK: - Orders That Were Being Written

    /// What was typed stays with its account and opens for no other one. Returns what the next account had. An order that was sent and waits
    /// for its answer is none of these: it stays the open question of its account.
    func keepOrders(for next: AccountNumber) -> [String: OrderDraft] {
        var written = parkedOrderDraftsByKey
        if let draft = draftThatStays, trading.review?.review.arming.isSending != true {
            written[draft.contract.id] = draft
        }
        if let shownAccount { accountDesk.keptOrders[shownAccount] = written.isEmpty ? nil : written }
        return accountDesk.keptOrders.removeValue(forKey: next) ?? [:]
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
        _ order: OrderDraft?, in account: AccountNumber, id: String? = nil, detail key: String = "review.fact.accountChanged", quantity: Decimal? = nil,
        cancelled: [Order]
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
                id: id ?? nextGeneratedNotificationId(prefix: "ord"),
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
        // A collective notice is about alerts of one kind only: all of the account, or none.
        let ids = delivery.alertId.map { [$0] } ?? delivery.collectedAlertIds
        return rules.contains { ids.contains($0.id) && $0.belongsToAccount } ? .account(account) : .everyone
    }

    // MARK: - What Is Said

    /// One line above the pages: IB Gateway is signed in to another account.
    var accountBanner: ConnectionBannerState? {
        guard connectionState.isConnected, let note = accountDesk.note else { return nil }
        let name = fullName(of: note.account), more = KeelFormat.integer(note.others)
        return .accountChanged(
            title: note.others > 0 ? localizer.format("account.changed.titleMore", name, more) : localizer.format("account.changed.title", name),
            body: ordersKeptText(note),
            dismissButtonTitle: phraseBook.dismiss
        )
    }

    /// Only when an order was being written there is anything to say about one.
    private func ordersKeptText(_ note: AccountChangeNote) -> String {
        if note.kept > 0, let former = note.former {
            return note.kept == 1 ? localizer.format("account.changed.kept", former.masked)
                : localizer.format("account.changed.keptMany", KeelFormat.integer(note.kept), former.masked)
        }
        return switch note.stillHere {
        case 0: ""
        case 1: localizer.string("account.changed.stillHere")
        default: localizer.format("account.changed.stillHereMany", KeelFormat.integer(note.stillHere))
        }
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
        failedClose = nil
        stopsOfFailedClose = [:]
        cancelsSent = []
        stopWatch?.cancel()
        stopWatch = nil
        loadedWatchedStops = nil
        hasJudgedWatchedStops = false
        isJudgingWatchedStops = false
        lastSavedWatchedStops = nil
        watchedStopsReadySince = nil
        watchedStopsTask?.cancel()
        watchedStopsTask = nil
        handCancelledStops = []
        stopsSeenSince = [:]
        closingsLookedFor.subtract(closingsOnTheDisk.keys)
        closingsOnTheDisk = [:]
        goneOfFailedClose = []
        contractToClose = nil
        sentStrategy = nil
        strategyAgain = nil
        contractFocusingPriceInTicket = nil
        sentOrderId = nil
        sentNote = nil
        unanswered = [:]
        withoutWord = [:]
        writtenDownNow = []
        arrivedBesideReview = []
        found = []
        answers.forget()
        replacedOrders = [:]
        (watchedEntries, judgedEntries, toldPartSizes, toldEnds, ordersInCancelAll, unshownOrdersInCancelAll) = ([:], [], [], [], [], [])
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
        openNewsArticle = nil
    }
}

extension AlertWatching {
    mutating func leaveAccount() {
        (hasLiveAccount, hasLiveDayPnL, hasLivePositions, hasLiveOrders) = (false, false, false, false)
        (havePositionsCome, haveOrdersCome) = (false, false)
        ordersAwaitedSince = nil
        positionsSeen = []
        // "No market data permissions" is said to a login: the next one is asked anew.
        withoutHistory = []
        // It looks back for the alerts of the former account. The gap stays, and is asked for again when the next one is there.
        search?.cancel()
        search = nil
    }
}
