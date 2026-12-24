import Foundation
import KeelDomain
import KeelStorage

// The person chooses the market (`PLAN.md` H02): the simulated one, or an IB Gateway at an address that they type. What they chose stands in
// `config/gateway.json` and counts when Keel opens. Beside it stands Keel's own switch to view only.

/// How this run was opened: what the person had chosen, and what only a real Gateway has.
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
    case market(GatewayChoice.Market)
    case host(String)
    case port(Int)
    case clientId(Int)
    case viewOnly(Bool)

    /// For the log: never the address.
    var nameInLog: String {
        switch self {
        case .market(let market): "market \(market.rawValue)"
        case .host: "host"
        case .port: "port"
        case .clientId: "client number"
        case .viewOnly(let isOn): "view only \(isOn ? "on" : "off")"
        }
    }

    func applied(to choice: GatewayChoice) -> GatewayChoice {
        var next = choice
        switch self {
        case .market(let market): next.market = market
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

    init(_ run: GatewayRun) {
        choice = run.choice
        control = run.control
        isForced = run.isForced
        placeInUse = run.control == nil ? nil : run.choice.gatewayAtStart
    }
}

extension KeelStore {
    /// What Settings shows, and what the next start goes by.
    public var gatewayChoice: GatewayChoice { gatewayDesk.choice }
    /// This run works with an IB Gateway and not with the simulated market.
    public var isOnGateway: Bool { gatewayDesk.control != nil }
    public var isForcedToRead: Bool { gatewayDesk.isForced }
    public var isGatewayChoiceUnsaved: Bool { gatewayDesk.isUnsaved }

    /// The choice is another one than this run was opened with.
    public var gatewayWaitsForNextStart: Bool {
        let next = gatewayDesk.choice.gatewayAtStart
        return isOnGateway ? next != gatewayDesk.placeInUse : next != nil
    }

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

    /// Writes one change, and lets it count: the switch at once, an address at the next attempt while there is no connection, everything else
    /// when Keel opens again. `false` when it was refused or not written.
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
        let isWritten = await log.attempt("keep the choice of the market") { try await diskStore.saveGatewayChoice(next) } != nil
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
            "market": next.market.rawValue, "hasAddress": next.place != nil, "viewOnly": next.isReadOnly, "isWritten": isWritten,
            "waitsForNextStart": gatewayWaitsForNextStart
        ])
        if next.isReadOnly != last.isReadOnly, isOnGateway, isStarted, !isAwaitingFirstConnection { await flushBrokerEvents() }
        if next.place != last.place { await useNewPlace() }
        bumpVersion()
        return isWritten
    }

    /// Another address, while this run has no connection: the next attempt takes it. One that is on its way begins anew.
    private func useNewPlace() async {
        guard hasOtherPlace, !connectionState.isConnected, !firstConnectionDesk.isTakingOver else { return }
        if firstConnectionDesk.isAsking {
            firstConnectionDesk.endAttempt()
            await broker.disconnect()
        }
        await takeTypedPlace()
        // After Reset Keel the person connects.
        guard !isAwaitingConnectionAfterReset, firstConnectionDesk.state != .afterReset else { return }
        // What was refused was the other place: nothing of it is said of this one, not for a moment.
        if isAwaitingFirstConnection { firstConnectionDesk.state = .connecting }
        Task { [weak self] in await self?.reconnectNow() }
    }

    /// Another place was typed than the one this run looks at.
    private var hasOtherPlace: Bool {
        gatewayDesk.control != nil && gatewayDesk.choice.gatewayAtStart.map { $0 != gatewayDesk.placeInUse } == true
    }

    /// Every attempt goes to the place that stands in Settings, also when it was typed at a moment that could not take it.
    func takeTypedPlace() async {
        guard hasOtherPlace, let control = gatewayDesk.control, let place = gatewayDesk.choice.gatewayAtStart else { return }
        let isTaken: Void? = await log.attempt("use the new address") { try await control.use(place) }
        if isTaken != nil { gatewayDesk.placeInUse = place }
    }

    // MARK: - Reconnect Automatically

    /// The switch counts at once: for the first connection here, for a lost one at the broker.
    func followAutoReconnect() {
        let isOn = settings.autoReconnect
        // Pressed twice in a row, the last word counts.
        if let control = gatewayDesk.control { Task { [weak self] in if let self { await control.setAutoReconnect(self.settings.autoReconnect) } } }
        guard case .refused(let error) = firstConnectionDesk.state else { return }
        if !isOn {
            firstConnectionDesk.retry?.cancel()
            firstConnectionDesk.retry = nil
        } else if Self.isWorthAnotherAttempt(error), firstConnectionDesk.retry == nil, !firstConnectionDesk.isAsking {
            Task { [weak self] in await self?.connect() }
        }
    }

    /// Somebody looks for a lost connection: Keel, or the invented market, which has no such switch.
    var isLookingForConnection: Bool { !isOnGateway || settings.autoReconnect }

    /// Reset Keel has deleted the file: the next start is in the simulated market, and until then this run reads only.
    func forgetGatewayChoice() async {
        gatewayDesk.choice = GatewayChoice()
        gatewayDesk.isUnsaved = false
        await gatewayDesk.control?.setReadOnly(true)
    }

    // MARK: - Why There Is No Connection

    /// One sentence for each reason, in the language of the person.
    public func sentence(for problem: GatewayProblem) -> String { sentence(for: problem, isInSettings: false) }

    /// In Settings itself no sentence sends anybody to Settings.
    func sentence(for problem: GatewayProblem, isInSettings: Bool) -> String {
        let hasOwnWords = [.refused, .unknownName, .clientNumberInUse].contains(problem)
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
        let since = lastDisconnectedAt.map(PhraseBook.easternClockLabel(for:))
        return .lost(
            sinceTimeText: since ?? "",
            attempt: 1,
            title: since.map(phraseBook.lostConnection(since:)) ?? localizer.string("start.notConnected"),
            body: gatewayInfo?.problem.map(sentence) ?? phraseBook.ordersStayLive,
            attemptSubtitle: "",
            reconnectButtonTitle: phraseBook.reconnectNow,
            settingsButtonTitle: phraseBook.connectionSettings
        )
    }
}
