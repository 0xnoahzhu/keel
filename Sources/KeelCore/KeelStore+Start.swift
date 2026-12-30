import Foundation
import KeelDomain
import KeelStorage

// Keel opens with what it has kept, whatever the broker says; the connection comes afterwards (`PLAN.md` G04).
//
// `open()` reads the disk and nothing else. `connect()` makes the connection that names the account; until one stands, `firstConnection` says
// how it goes, and no page has a price, a position or an order to show. A connection that was lost later is another matter: the broker looks
// for it by itself, and what it had sent stays, frozen.

/// Where the first connection of this run is, as long as none has stood.
public enum FirstConnection: Sendable, Hashable {
    /// Nobody has typed where IB Gateway is: nothing is tried (`A112`).
    case withoutAddress
    /// After Reset Keel in the simulated market: the person connects.
    case afterReset
    case connecting
    /// It did not stand, and why.
    case refused(BrokerError)
}

/// The attempts at the first connection.
struct FirstConnectionDesk {
    var state: FirstConnection?
    /// Every attempt has a number; one that is not the latest any more changes nothing.
    var number = 0
    /// The question to the broker is on its way.
    var isAsking = false
    /// It stands, and the store is taking over what the broker has.
    var isTakingOver = false
    var refusals = 0
    var retry: Task<Void, Never>?
    /// The symbol and the selection that a start without a connection began with. They are chosen anew when positions are there, unless the
    /// person has gone elsewhere.
    var place: (symbol: String, selection: WorkspaceSelection?)?
    /// For the line of the log when it stands.
    var whyInLog = "start"

    mutating func endAttempt() {
        number += 1
        isAsking = false
        isTakingOver = false
        retry?.cancel()
        retry = nil
    }
}

extension KeelStore {
    /// Seconds before the next attempt by itself; the last one repeats.
    static let connectionPauses = [1.0, 2, 4, 8, 15, 30]

    /// `nil` as soon as a connection has stood in this run, or since the last reset.
    public var firstConnection: FirstConnection? { firstConnectionDesk.state }
    public var isAwaitingFirstConnection: Bool { firstConnectionDesk.state != nil }

    // MARK: - The Window First

    /// Loads what Keel keeps and is ready to be shown. The broker is asked for nothing.
    public func open() async {
        guard !isStarted else { return }
        await logged("kept-files") { await loadKept() }
        firstConnectionDesk.state = lacksGatewayAddress ? .withoutAddress : .connecting
        await beginWithoutConnection()
    }

    // MARK: - The Connection Afterwards

    /// The first connection. Returns when it stands or is refused; after a refusal Keel goes on trying by itself. Pressed once more while one
    /// is on its way without an open session, it begins anew; while a session already stands at the same address and is only loading, it is left alone (`A237`).
    public func connect() async {
        guard isStarted, isAwaitingFirstConnection, !firstConnectionDesk.isTakingOver, !lacksGatewayAddress else { return }
        if firstConnectionDesk.isAsking {
            if !hasOtherPlace, await broker.hasOpenSession() { return }
            guard isStarted, isAwaitingFirstConnection, !firstConnectionDesk.isTakingOver, !lacksGatewayAddress else { return }
        }
        let wasAsking = firstConnectionDesk.isAsking
        firstConnectionDesk.endAttempt()
        let number = firstConnectionDesk.number
        firstConnectionDesk.state = .connecting
        firstConnectionDesk.refusals = 0
        notifyT16StateChanged()
        if wasAsking {
            await broker.disconnect()
            guard number == firstConnectionDesk.number else { return }
        }
        await attemptConnection(number)
    }

    private func attemptConnection(_ number: Int) async {
        let (start, why) = (ContinuousClock.now, firstConnectionDesk.whyInLog)
        if let problem = await whatKeepsFromGateway() {
            guard number == firstConnectionDesk.number, isAwaitingFirstConnection else { return }
            return connectionWasRefused(.gatewayError(code: 0, message: problem.description), after: start.duration(to: .now))
        }
        await takeTypedPlace()
        guard number == firstConnectionDesk.number else { return }
        firstConnectionDesk.isAsking = true
        do {
            try await broker.connect()
            guard number == firstConnectionDesk.number else {
                // Keel was quit or reset meanwhile, and nobody wants this one.
                if !isStarted || firstConnectionDesk.state == .afterReset || firstConnectionDesk.state == .withoutAddress { await broker.disconnect() }
                return
            }
            firstConnectionDesk.isAsking = false
            await takeOverConnection()
            // IB Gateway is there, and IBKR behind it is not: nothing of the account has come.
            guard number == firstConnectionDesk.number else { return }
            if isAwaitingFirstConnection {
                connectionWasRefused(Self.serversAway, after: start.duration(to: .now))
            } else {
                firstConnectionStands(after: start.duration(to: .now), why: why)
            }
        } catch {
            guard number == firstConnectionDesk.number, isAwaitingFirstConnection else { return }
            firstConnectionDesk.isAsking = false
            connectionWasRefused((error as? BrokerError) ?? .gatewayError(code: 0, message: error.localizedDescription), after: start.duration(to: .now))
        }
    }

    func firstConnectionStands(after took: Duration, why: String) {
        log.write(.app, "started", ["part": "broker", "took": took])
        logState(why: why)
    }

    func connectionWasRefused(_ error: BrokerError, after took: Duration) {
        firstConnectionDesk.state = .refused(error)
        log.write(.app, "not-started", ["part": "broker", "took": took, "error": LogFields(error: error)])
        if triesAgain(after: error) {
            let pause = Self.connectionPauses[min(firstConnectionDesk.refusals, Self.connectionPauses.count - 1)]
            firstConnectionDesk.refusals += 1
            let number = firstConnectionDesk.number
            // The broker loads by itself when IBKR is back: that is looked for sooner than the next attempt comes (`JN4-F-X1`).
            let looksBetween = error == Self.serversAway
            firstConnectionDesk.retry = Task { [weak self, clock, broker] in
                let end = clock.now.addingTimeInterval(pause)
                repeat {
                    let left = max(0, end.timeIntervalSince(clock.now))
                    do { try await clock.sleep(for: .seconds(looksBetween ? min(left, 2) : left)) } catch { return }
                    if looksBetween, await broker.connectionState().isConnected { break }
                } while clock.now < end
                guard let self, !Task.isCancelled, number == self.firstConnectionDesk.number else { return }
                self.firstConnectionDesk.retry = nil
                await self.attemptConnection(number)
            }
        }
        notifyT16StateChanged()
    }

    /// What `BrokerConnectionState` says of a Gateway without the servers of IBKR (1100).
    static let serversAway = BrokerError.gatewayError(code: 1100, message: "")

    /// An account in another currency stays one, and a Gateway that is not signed in to paper accounts only is left alone (`H01`).
    static func isWorthAnotherAttempt(_ error: BrokerError) -> Bool {
        switch error {
        case .accountNotInDollars: false
        case .gatewayProblem(let problem): !problem.isFinal
        default: true
        }
    }

    private func triesAgain(after error: BrokerError) -> Bool {
        // While only IBKR is away Keel connects to nothing anew: it waits for what the line above the pages promises (`JN4-F2`).
        error == Self.serversAway || settings.autoReconnect && Self.isWorthAnotherAttempt(error)
    }

    // MARK: - What Is Said

    /// One line above the pages until the first connection stands.
    var firstConnectionBanner: ConnectionBannerState? {
        guard let state = firstConnectionDesk.state else { return nil }
        if state == .afterReset { return nil }
        // There is nothing to connect to yet: the one button leads to where the address is typed.
        if state == .withoutAddress, lacksGatewayAddress {
            return .lost(
                sinceTimeText: "", attempt: 1, title: localizer.string("start.notConnected"), body: gatewayAddressAsked, attemptSubtitle: "",
                reconnectButtonTitle: "", settingsButtonTitle: phraseBook.connectionSettings
            )
        }
        if let banner = marketsBanner { return banner }
        // IBKR's servers come back by themselves: there is nothing to press (`A99`).
        if state == .refused(Self.serversAway) {
            return .lost(
                sinceTimeText: "", attempt: 1, title: localizer.string("start.notConnected"), body: firstConnectionSentence ?? "",
                attemptSubtitle: localizer.string("outage.serversComeBack"), reconnectButtonTitle: "",
                settingsButtonTitle: phraseBook.connectionSettings
            )
        }
        let isTryingOn = if case .refused(let error) = state { triesAgain(after: error) } else { false }
        return .lost(
            sinceTimeText: "",
            attempt: 1,
            title: localizer.string("start.notConnected"),
            body: firstConnectionSentence ?? "",
            attemptSubtitle: isTryingOn ? localizer.string("start.triesAgain") : "",
            reconnectButtonTitle: localizer.string("start.connect"),
            settingsButtonTitle: phraseBook.connectionSettings
        )
    }

    /// Why no connection stands yet, in one sentence.
    public var firstConnectionSentence: String? { firstConnectionSentence(isInSettings: false) }

    func firstConnectionSentence(isInSettings: Bool) -> String? {
        switch firstConnectionDesk.state {
        case nil: nil
        case .withoutAddress: lacksGatewayAddress ? gatewayAddressAsked : localizer.string("start.pressConnect")
        case .afterReset: localizer.string("phrase.afterReset")
        case .connecting: localizer.string("start.connecting")
        case .refused(.notConnected): localizer.string("start.noAnswer")
        case .refused(Self.serversAway): localizer.string("start.serversAway")
        case .refused(.gatewayProblem(let problem)): sentence(for: problem, isInSettings: isInSettings)
        case .refused(let error): explained(error.description)
        }
    }

    // MARK: - Orders Without an Answer

    /// Keeps the question on the disk, before anything else happens. When the disk does not take it, a notice says where to look.
    func keepQuestion(_ question: OrderQuestion) async {
        do {
            try await accountsDisk.keepOrderQuestion(question)
        } catch {
            await tellOfLostAnswer(question.told, in: question.account, detail: "start.question.notKept", cancelled: question.cancelled ?? [])
        }
    }

    func forgetQuestion(_ id: String, of account: AccountNumber) async {
        defer { trading.writtenDownNow.remove(id) }
        await log.attempt("forget a question about an order") { try await accountsDisk.forgetOrderQuestion(id, of: account) }
    }

    /// Asks the lists of IBKR for the orders of the shown account whose answer an earlier run or an earlier visit lost. Those of this visit
    /// come from the broker by themselves.
    func findKeptOrders() async {
        // One whose answer was lost this moment is on its way to the disk.
        await ordersAnswered()
        await readSentExercises()
        await readSentTimes()
        await placeSentTimes()
        if connectionState.isConnected { await findClosingOrders() }
        await loadWatchedStops()
        guard let account = shownAccount, connectionState.accountId == account,
              let kept = (await log.attempt("read the questions about orders") { try await accountsDisk.orderQuestions(of: account) }), account == shownAccount else { return }
        let open = kept.filter { trading.unanswered[$0.id] == nil && trading.withoutWord[$0.id] == nil && !trading.writtenDownNow.contains($0.id) }
        findUnsentClosings(open.filter(\.isClosingUnderWay), in: account)
        let questions = open.filter { !$0.isClosingUnderWay }
        guard !questions.isEmpty else { return }
        for question in questions { trading.unanswered[question.id] = UnansweredOrder(question) }
        Task { [weak self] in await self?.find(questions, in: account) }
    }

    private func find(_ questions: [OrderQuestion], in account: AccountNumber) async {
        while account == shownAccount, isStarted {
            // Without a connection there are no lists; the next one asks again.
            guard connectionState.accountId == account else {
                for question in questions { trading.unanswered[question.id] = nil }
                return
            }
            if let findings = try? await broker.findOrders(questions, in: account) {
                for (question, finding) in zip(questions, findings) {
                    guard account == shownAccount else { return logLateAnswer("findOrders", account: account) }
                    // The broker knew it too, and was faster.
                    guard trading.unanswered[question.id] != nil else { continue }
                    let isTooOld = finding == .notArrived(nil) && !question.isChange && isBeyondLists(question.sentAt)
                    trading.found.append(FoundOrder(question, isTooOld ? .unknown : finding))
                    switch finding {
                    case .arrived(let order):
                        orderThreads.told("answer-came", orderId: question.id, ["isChange": question.isChange, "hasArrived": true])
                        await resolveUnansweredOrder(id: question.id, isChange: question.isChange, hasArrived: true, order: order)
                    case .notArrived(let order):
                        orderThreads.told("answer-came", orderId: question.id, ["isChange": question.isChange, "hasArrived": false])
                        await resolveUnansweredOrder(id: question.id, isChange: question.isChange, hasArrived: false, order: order)
                    case .unknown:
                        await leaveOrderUnknown(id: question.id)
                    }
                }
                await refreshT17NotificationsAndUndo()
                return
            }
            do { try await clock.sleep(for: .seconds(5)) } catch { return }
        }
    }

    /// The lists of IBKR hold the open orders, and what ended or was filled since midnight in New York.
    func isBeyondLists(_ sentAt: Date) -> Bool {
        EasternWallTime(date: sentAt).calendarDate < EasternWallTime(date: clock.now).calendarDate
    }
}

extension UnansweredOrder {
    /// One of an earlier run: no review is open on it.
    init(_ question: OrderQuestion) {
        self.init(draft: question.draft, sentence: "", order: question.told, sentAt: question.sentAt, cancelled: question.cancelled ?? [])
        wasToldAsLost = question.wasToldAsLost == true
    }

    var isOfEarlierRun: Bool { sentence.isEmpty }
}

extension KeelStore {
    /// When the connection was lost, or `nil` before a first connection.
    public func currentLostConnectionAt() -> Date? {
        if case .reconnecting(let lostAt, _) = connectionState { return lostAt }
        return lastDisconnectedAt
    }

    /// "1:52 PM ET" (or with the day on a later day), from the single formatter.
    internal func currentLostConnectionTimeText() -> String? {
        currentLostConnectionAt().map { localizer.standingTime($0, now: clock.now) }
    }

    /// "Frozen since 1:52 PM ET"; before the first connection there is no such time, and the line is "Frozen" alone.
    public func frozenLine() -> String {
        localizer.frozenSince(currentLostConnectionAt(), now: clock.now)
    }
}
