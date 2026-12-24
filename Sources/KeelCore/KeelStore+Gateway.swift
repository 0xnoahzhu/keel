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

    /// The page without a position: there is none, or IB Gateway has not named them yet.
    var noPositionsText: String {
        let isAwaited = connectionState.isConnected && !alertWatch.hasLivePositions && !replayEngine.isReplaying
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
        guard let control = gatewayDesk.control, let place = gatewayDesk.choice.gatewayAtStart, place != gatewayDesk.placeInUse,
              !connectionState.isConnected, !firstConnectionDesk.isTakingOver else { return }
        let wasAsking = firstConnectionDesk.isAsking
        if wasAsking {
            firstConnectionDesk.endAttempt()
            await broker.disconnect()
        }
        let isTaken: Void? = await log.attempt("use the new address") { try await control.use(place) }
        if isTaken != nil { gatewayDesk.placeInUse = place }
        if wasAsking { Task { [weak self] in await self?.connect() } }
    }

    /// Reset Keel has deleted the file: the next start is in the simulated market, and until then this run reads only.
    func forgetGatewayChoice() async {
        gatewayDesk.choice = GatewayChoice()
        gatewayDesk.isUnsaved = false
        await gatewayDesk.control?.setReadOnly(true)
    }

    // MARK: - Why There Is No Connection

    /// One sentence for each reason, in the language of the person.
    public func sentence(for problem: GatewayProblem) -> String {
        let key = "gateway.problem.\(problem)"
        guard problem == .clientNumberInUse else { return localizer.string(key) }
        return localizer.format(key, String(gatewayDesk.placeInUse?.clientId ?? gatewayDesk.choice.clientId))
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
