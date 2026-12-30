import Foundation
import KeelDomain
import KeelStorage

// Keel is a client of IB Gateway (`PLAN.md` H02, A112). The person types where it is; that stands in `config/gateway.json`, beside Keel's own
// switch to view only, and Keel connects when the person presses `Connect` (`A120`). The simulated market is opened by tests, pictures and hidden copies
// alone: nothing in a file and nothing in the window leads there.

/// How this run was opened: what the person had typed, and what only a real Gateway has.
public struct GatewayRun: Sendable {
    public let choice: GatewayChoice
    /// `nil` in the simulated market.
    public let control: (any BrokerGatewayControl)?
    /// Opened for reading only. Nothing in the app undoes it.
    public let isForced: Bool

    public init(choice: GatewayChoice = GatewayChoice(), control: (any BrokerGatewayControl)? = nil, isForced: Bool = false) {
        self.choice = choice
        self.control = control
        self.isForced = isForced
    }
}

/// One thing changed in Settings > Connection.
public enum GatewayChange: Sendable, Hashable {
    case host(String)
    case port(Int)
    case clientId(Int)
    case viewOnly(Bool)

    /// For the log: never the address.
    var nameInLog: String {
        switch self {
        case .host: "host"
        case .port: "port"
        case .clientId: "client number"
        case .viewOnly(let isOn): "view only \(isOn ? "on" : "off")"
        }
    }

    func applied(to choice: GatewayChoice) -> GatewayChoice {
        var next = choice
        switch self {
        case .host(let host): next.host = host
        case .port(let port): next.port = port
        case .clientId(let clientId): next.clientId = clientId
        case .viewOnly(let isOn): next.isReadOnly = isOn
        }
        return next
    }
}

struct GatewayDesk {
    /// As it stands on the disk, or as it holds for this run when the disk did not take it.
    var choice: GatewayChoice
    let control: (any BrokerGatewayControl)?
    let isForced: Bool
    /// Where this run looks for the Gateway.
    var placeInUse: GatewayPlace?
    /// The last change was not written.
    var isUnsaved = false
    /// The changes go one after the other: each begins with what the one before it left.
    var lastChange: Task<Bool, Never>?
    /// Keel looks for a Gateway again that refused a connection which was not the first one. A lost one is looked for by the broker.
    var retry: Task<Void, Never>?
    var refusals = 0
    /// `Connect` for another address was pressed and is on its way there.
    var isLeaving = false
    /// The person asked for the address that stands in Settings. Keel's own attempts stay with the one in use (`A120`).
    var isTypedPlaceWanted = false
    /// Every such attempt has a number; one that is not the latest any more changes nothing.
    var attempt = 0

    init(_ run: GatewayRun) {
        choice = run.choice
        control = run.control
        isForced = run.isForced
        placeInUse = run.control == nil ? nil : run.choice.place
    }

    mutating func endRetry() {
        retry?.cancel()
        retry = nil
    }
}

extension KeelStore {
    /// What Settings shows, and what the next attempt goes by.
    public var gatewayChoice: GatewayChoice { gatewayDesk.choice }
    /// This run works with an IB Gateway and not with the simulated market.
    public var isOnGateway: Bool { gatewayDesk.control != nil }
    public var isForcedToRead: Bool { gatewayDesk.isForced }
    public var isGatewayChoiceUnsaved: Bool { gatewayDesk.isUnsaved }

    /// Nobody has typed a whole address yet: nothing is tried, and this is the reason.
    public var lacksGatewayAddress: Bool { isOnGateway && gatewayDesk.choice.place == nil }
    public var gatewayAddressAsked: String { localizer.string("gateway.typeAddress") }

    /// Another address was typed while a connection stands: that one goes on until the person presses `Connect`.
    public var isConnectedToFormerAddress: Bool { hasOtherPlace && connectionState.isConnected }

    /// Where this run looks for IB Gateway: the address of the last `Connect`, or the one it was opened with.
    public var gatewayPlaceInUse: GatewayPlace? { gatewayDesk.placeInUse }

    /// An attempt is on its way: the first connection of this run, or one that the person asked for.
    public var isTryingToConnect: Bool { firstConnectionDesk.state == .connecting || outageDesk.ownTry == .running || gatewayDesk.isLeaving }

    // MARK: - Reading Only

    /// Each cause that is on now; empty when Keel may send. The simulated market knows only the switch of its Gateway.
    public var readOnlyReasons: Set<ReadOnlyReason> {
        guard isOnGateway else {
            return connectionState.isReadOnly || gatewayInfo?.isReadOnlyAPI == true ? [.gateway] : []
        }
        var reasons: Set<ReadOnlyReason> = []
        if gatewayDesk.isForced { reasons.insert(.forced) }
        if gatewayDesk.choice.isReadOnly { reasons.insert(.keel) }
        if gatewayInfo?.isReadOnlyAPI == true { reasons.insert(.gateway) }
        // What the broker says of itself holds too, whatever stands here.
        return reasons.isEmpty && connectionState.isReadOnly ? gatewayInfo?.readOnlyReasons ?? [.gateway] : reasons
    }

    /// Orders, Filled and Cancelled when the Gateway keeps its orders to itself: an empty list does not mean that there are none.
    public var ordersHiddenText: String? {
        gatewayInfo?.showsOrders == false ? localizer.string("portfolio.ordersHidden") : nil
    }

    /// Where no working order is shown: IB Gateway keeps them to itself, or has not sent its list yet. Nil when there really is none.
    var ordersNotKnownText: String? {
        let isAwaited = connectionState.isConnected && !areOrdersKnown && !replayEngine.isReplaying
        return ordersHiddenText ?? (isAwaited ? localizer.string("portfolio.ordersAwaited") : nil)
    }

    /// The page without a position: there is none, or IB Gateway has not named them yet.
    var noPositionsText: String {
        if replayEngine.isReplaying {
            return localizer.string(replayEngine.arePositionsKnown ? "portfolio.emptyPositionsThen" : "portfolio.positionsThenUnknown")
        }
        let isAwaited = connectionState.isConnected && !arePositionsKnown
        return localizer.string(isAwaited ? "portfolio.positionsAwaited" : "portfolio.emptyPositionsNone")
    }

    // MARK: - Changing It

    /// Writes one change. The switch counts at once; an address waits for `connectToTypedAddress`, because leaving a field connects nothing
    /// (`A120`). `false` when it was refused or not written.
    @discardableResult
    public func changeGateway(_ change: GatewayChange) async -> Bool {
        let act = LoggedAct(log, "change-gateway", ["change": change.nameInLog]); defer { act.end() }
        let before = gatewayDesk.lastChange
        let work = Task { @MainActor [weak self] in
            _ = await before?.value
            return await self?.take(change) ?? false
        }
        gatewayDesk.lastChange = work
        return act.said(await work.value)
    }

    private func take(_ change: GatewayChange) async -> Bool {
        // The run is the one that says so; what the file says for later runs is not changed behind the person's back either.
        if case .viewOnly = change, gatewayDesk.isForced { return false }
        let next = change.applied(to: gatewayDesk.choice)
        guard next != gatewayDesk.choice || gatewayDesk.isUnsaved else { return true }
        // Before it stands anywhere: from here on the log writes a word instead of it.
        if !next.host.isEmpty { log.learn(.gateway(next.host)) }
        let isWritten = await log.attempt("keep the address of IB Gateway") { try await diskStore.saveGatewayChoice(next) } != nil
        gatewayDesk.isUnsaved = !isWritten
        // Only one thing counts without being written: that Keel sends nothing any more.
        guard isWritten || change == .viewOnly(true) else {
            bumpVersion()
            return false
        }
        let last = gatewayDesk.choice
        // The lock first, then what the pages show: a button never promises more than Keel lets out.
        if next.isReadOnly != last.isReadOnly { await gatewayDesk.control?.setReadOnly(next.isReadOnly) }
        gatewayDesk.choice = next
        bumpVersion()
        log.write(.gateway, "choice", [
            "hasAddress": next.place != nil, "viewOnly": next.isReadOnly, "isWritten": isWritten,
            "isConnectedToFormer": isConnectedToFormerAddress
        ])
        if next.isReadOnly != last.isReadOnly, isOnGateway, isStarted, !isAwaitingFirstConnection { await flushBrokerEvents() }
        return isWritten
    }

    /// The typed address, while there is no connection. An attempt that is on its way begins anew.
    private func useTypedPlace(_ act: LoggedAct) async {
        guard !firstConnectionDesk.isTakingOver else { act.no("a connection is being taken over"); return }
        guard hasOtherPlace else { return await connectWhereItWas(act) }
        gatewayDesk.isTypedPlaceWanted = true
        if firstConnectionDesk.isAsking {
            firstConnectionDesk.endAttempt()
            await broker.disconnect()
        } else if areServersAway {
            await gatewayDesk.control?.leaveConnection()
        } else if !isAwaitingFirstConnection, await broker.hasOpenSession() {
            // IB Gateway is loading at the former address: leave it for the typed place (`A237`).
            await gatewayDesk.control?.leaveConnection()
        } else if isWithoutServersFromStart {
            await broker.disconnect()
        }
        await takeTypedPlace()
        // What was refused was the other place: nothing of it is said of this one, not for a moment.
        if isAwaitingFirstConnection { firstConnectionDesk.state = .connecting }
        await connectWhereItWas(act)
    }

    /// Another place was typed than the one this run looks at.
    var hasOtherPlace: Bool {
        gatewayDesk.control != nil && gatewayDesk.choice.place.map { $0 != gatewayDesk.placeInUse } == true
    }

    /// An attempt that the person asked for goes to the place that stands in Settings.
    func takeTypedPlace() async {
        guard gatewayDesk.isTypedPlaceWanted else { return }
        gatewayDesk.isTypedPlaceWanted = false
        guard hasOtherPlace, let control = gatewayDesk.control, let place = gatewayDesk.choice.place else { return }
        let isTaken: Void? = await log.attempt("use the new address") { try await control.use(place) }
        if isTaken != nil { gatewayDesk.placeInUse = place }
    }

    /// `Connect` in Settings, for the first connection too. While another one stands, it ends and the one to the typed address is made; what
    /// follows is an outage like any other: the account is the one of the login there, and what was missed is said.
    public func connectToTypedAddress() async {
        let act = LoggedAct(log, "connect-to-typed-address"); defer { act.end() }
        // A field that was left this moment is still being written.
        _ = await gatewayDesk.lastChange?.value
        guard !lacksGatewayAddress, !gatewayDesk.isLeaving else { act.no("there is no address, or it is on its way"); return }
        guard connectionState.isConnected else { return await useTypedPlace(act) }
        guard hasOtherPlace, let control = gatewayDesk.control else { act.no("there is no other address"); return }
        // Pressed twice, the second one must not end the connection that the first one makes.
        gatewayDesk.isLeaving = true
        await control.leaveConnection()
        gatewayDesk.isTypedPlaceWanted = true
        await takeTypedPlace()
        await flushBrokerEvents()
        gatewayDesk.isLeaving = false
        await connectAgain(act)
    }

    /// An attempt that is not the first of this run. The broker looks by itself for a connection that it lost; when it has given that up, or
    /// never had one at this address, Keel tries again here.
    func connectAgain(_ act: LoggedAct) async {
        if !hasOtherPlace, await broker.hasOpenSession() { return }
        gatewayDesk.refusals = 0
        gatewayDesk.endRetry()
        await tryToReconnect { await askAgain(act) }
    }

    private func askAgain(_ act: LoggedAct?) async -> Bool {
        gatewayDesk.attempt += 1
        let number = gatewayDesk.attempt
        do {
            try await broker.connect()
            return true
        } catch {
            act?.no("it was refused")
            log.failed("connect", error)
            let isGivenUp = await broker.connectionState() == .disconnected
            guard isGivenUp, number == gatewayDesk.attempt, isStarted, !isAwaitingFirstConnection, settings.autoReconnect, gatewayDesk.retry == nil,
                  Self.isWorthAnotherAttempt((error as? BrokerError) ?? .notConnected) else { return false }
            let pause = Self.connectionPauses[min(gatewayDesk.refusals, Self.connectionPauses.count - 1)]
            gatewayDesk.refusals += 1
            gatewayDesk.retry = Task { [weak self, clock] in
                do { try await clock.sleep(for: .seconds(pause)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.gatewayDesk.retry = nil
                guard self.isStarted, !self.connectionState.isConnected else { return }
                _ = await self.askAgain(nil)
                self.notifyT16StateChanged()
            }
            return false
        }
    }

    // MARK: - Reconnect Automatically

    /// The switch counts at once: for the first connection here, for a lost one at the broker.
    func followAutoReconnect() {
        let isOn = settings.autoReconnect
        // Pressed twice in a row, the last word counts.
        if let control = gatewayDesk.control { Task { [weak self] in if let self { await control.setAutoReconnect(self.settings.autoReconnect) } } }
        guard case .refused(let error) = firstConnectionDesk.state else {
            guard isOnGateway, !isAwaitingFirstConnection, connectionState == .disconnected else { return }
            if !isOn {
                gatewayDesk.endRetry()
            } else if gatewayDesk.retry == nil, gatewayInfo?.problem?.isFinal != true {
                Task { [weak self] in if let self { await self.connectWhereItWas(LoggedAct(self.log, "reconnect-by-itself")) } }
            }
            return
        }
        if !isOn {
            firstConnectionDesk.retry?.cancel()
            firstConnectionDesk.retry = nil
        } else if Self.isWorthAnotherAttempt(error), firstConnectionDesk.retry == nil, !firstConnectionDesk.isAsking {
            Task { [weak self] in await self?.connect() }
        }
    }

    /// Somebody looks for a lost connection: Keel, or the invented market, which has no such switch.
    var isLookingForConnection: Bool { !isOnGateway || settings.autoReconnect }

    /// Reset Keel has deleted the file: nobody has typed an address, and Keel reads only.
    func forgetGatewayChoice() async {
        gatewayDesk.choice = GatewayChoice()
        gatewayDesk.placeInUse = nil
        gatewayDesk.isUnsaved = false
        await gatewayDesk.control?.setReadOnly(true)
    }

    // MARK: - Why There Is No Connection

    /// One sentence for each reason, in the language of the person.
    public func sentence(for problem: GatewayProblem) -> String { sentence(for: problem, isInSettings: false) }

    /// In Settings itself no sentence sends anybody to Settings, and there is room to say where macOS keeps its switch.
    func sentence(for problem: GatewayProblem, isInSettings: Bool) -> String {
        let hasOwnWords = [.refused, .unknownName, .clientNumberInUse, .localNetwork].contains(problem)
        let key = "gateway.problem.\(problem)" + (isInSettings && hasOwnWords ? ".here" : "")
        guard problem == .clientNumberInUse else { return localizer.string(key) }
        return localizer.format(key, String(gatewayDesk.placeInUse?.clientId ?? gatewayDesk.choice.clientId))
    }

    func whyNotConnected(isInSettings: Bool) -> String? {
        firstConnectionSentence(isInSettings: isInSettings)
            ?? gatewayInfo?.problem.map { sentence(for: $0, isInSettings: isInSettings) }
    }

    /// The account in the title. A Gateway that is signed in to something Keel does not take is not the one of the last time.
    var titledAccount: AccountNumber? {
        guard isOnGateway, !connectionState.isConnected else { return shownAccount }
        let problem: GatewayProblem? = switch firstConnectionDesk.state {
        case .refused(.gatewayProblem(let problem)): problem
        case .refused(.accountNotInDollars): .notInDollars
        default: gatewayInfo?.problem
        }
        return problem == .notPaper || problem == .notInDollars ? nil : shownAccount
    }

    /// The line above the pages when a connection to a real Gateway has ended for good: the broker does not look for it any more.
    var endedConnectionBanner: ConnectionBannerState? {
        guard isOnGateway, connectionState == .disconnected, !isAwaitingFirstConnection, !isAwaitingConnectionAfterReset else { return nil }
        let since = lastDisconnectedAt.map { localizer.formattedTime(of: $0, seconds: true) }
        return .lost(
            sinceTimeText: since ?? "",
            attempt: 1,
            title: since.map(phraseBook.lostConnection(since:)) ?? localizer.string("start.notConnected"),
            body: gatewayInfo?.problem.map(sentence) ?? phraseBook.ordersStayLive,
            attemptSubtitle: outageDesk.ownTry == .running ? localizer.string("start.connecting")
                : gatewayDesk.retry != nil ? localizer.string("start.triesAgain") : "",
            reconnectButtonTitle: phraseBook.reconnectNow,
            settingsButtonTitle: phraseBook.connectionSettings
        )
    }
}
