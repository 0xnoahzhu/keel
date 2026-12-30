import Foundation
import KeelDomain
import KeelWire

/// What only a real Gateway has: Keel's own switch, the place of the Gateway, and why there is no connection (`H01`).
extension IBBroker: BrokerGatewayControl {
    // MARK: - Reading only

    /// Each cause that is on. While there is one, nothing is placed, changed, cancelled or exercised.
    nonisolated private var ownReasons: Set<ReadOnlyReason> {
        var reasons: Set<ReadOnlyReason> = client.readOnly.isForced ? [.forced] : []
        if client.readOnly.isOwnOn { reasons.insert(.keel) }
        return reasons
    }

    var readOnlyReasons: Set<ReadOnlyReason> { isGatewayReadOnly ? ownReasons.union([.gateway]) : ownReasons }

    var isReadOnly: Bool { !readOnlyReasons.isEmpty }

    /// What the lock kept back never left. It says which switch it was: Keel's own, or the one of the Gateway.
    package func told(_ error: any Error) -> any Error {
        guard error as? IBClientError == .readOnly, !client.readOnly.isOn else { return Self.brokerError(error) }
        return BrokerError.readOnlyAPI(code: 0, message: BrokerError.defaultReadOnlyMessage)
    }

    /// The switch itself is thrown before anything waits: a message that is on its way through Keel at this moment is stopped as well.
    public nonisolated func setReadOnly(_ isOn: Bool) async {
        let before = client.readOnly.isOwnOn
        client.readOnly.set(isOn)
        log.write(.gateway, "view-only", ["wanted": isOn, "before": before, "now": client.readOnly.isOwnOn, "forced": client.readOnly.isForced])
        await tellDetails()
    }

    private func tellDetails() {
        if connection.isConnected { publishConnectionDetails() } else { hub.publish(.gatewayInfoUpdated(makeGatewayInfo())) }
    }

    /// The Gateway refused to show orders: a list without orders does not mean that there are none.
    func noteOrdersAreHidden() {
        guard canReadOrders else { return }
        canReadOrders = false
        if isLoaded { publishConnectionDetails() }
    }

    /// The first whole list of open orders on this connection. When it comes later than the account, whoever waits for it is told.
    func noteOrdersAreRead() {
        guard !hasReadOrders else { return }
        hasReadOrders = true
        if isLoaded, connection.isConnected { hub.publish([.gatewayInfoUpdated(makeGatewayInfo())] + orderLists) }
    }

    /// The first whole list of finished orders on this connection (`A220`).
    /// Publishes `orderLists` before `.gatewayInfoUpdated` so the store's completed orders are already populated when
    /// `areFinishedOrdersKnown` turns true (`A240`).
    @discardableResult
    func noteFinishedOrdersAreRead() -> Bool {
        guard !hasReadFinishedOrders else { return false }
        hasReadFinishedOrders = true
        guard isLoaded, connection.isConnected else { return false }
        hub.publish(orderLists + [.gatewayInfoUpdated(makeGatewayInfo())])
        return true
    }

    // MARK: - The place

    public func use(_ place: GatewayPlace) async throws {
        guard !connection.isConnected else { throw Self.placeError(.placeInUse) }
        do { try await client.use(place) } catch { throw Self.placeError(error as? IBClientError ?? .unusablePlace) }
        configuration.host = place.host
        configuration.port = place.port
        // What was wrong was wrong with the other place.
        problem = nil
        hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
    }

    public func leaveConnection() async {
        guard connection.isConnected || outage != nil else { return }
        log.write(.gateway, "left-for-another-address")
        if connection.isConnected { connectionLost(isTransport: true, at: clock.now) }
        await endConnection()
    }

    // MARK: - Looking for it again

    /// Off: an attempt that is on its way ends as it will, and no other one follows. On in the middle of an outage: Keel looks again.
    public func setAutoReconnect(_ isOn: Bool) {
        guard configuration.autoReconnect != isOn else { return }
        configuration.autoReconnect = isOn
        log.write(.gateway, "reconnects-by-itself", ["now": isOn])
        if isOn { startReconnecting() }
        hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
    }

    private static func placeError(_ error: IBClientError) -> BrokerError {
        .gatewayError(code: 0, message: error == .placeInUse
            ? "The address can be changed only while there is no connection."
            : "The connection needs an address, a port from 1 to 65535 and a client number of at least 1.")
    }

    // MARK: - Why there is no connection

    static func problem(of reason: IBSessionDisconnectReason) -> GatewayProblem? {
        switch reason {
        case .clientRequested: nil
        case .transportClosed, .transportFailed: .endedAtOnce
        case .heartbeatTimedOut: .noAnswer
        case .fatalGatewayError(let code, _): code == 326 ? .clientNumberInUse : .endedAtOnce
        case .notPaper: .notPaper
        }
    }

    static func problem(of error: any Error) -> GatewayProblem? {
        switch error {
        case BrokerError.gatewayProblem(let problem): problem
        case BrokerError.accountNotInDollars: .notInDollars
        case let error as IBClientError:
            switch error {
            case .notPaper: .notPaper
            case .namedNoAccount: .namedNoAccount
            case .unsupportedServerVersion: .tooOld
            case .handshakeTimedOut, .heartbeatTimedOut, .answerTimedOut: .noAnswer
            case .sessionClosed(let reason): problem(of: reason)
            case .wireError, .schemaError: .endedAtOnce
            case .classifiedGatewayError(let error):
                switch error.category {
                case .clientIdInUse: .clientNumberInUse
                case .socketPortReset, .transportDisconnected: .endedAtOnce
                default: nil
                }
            case .transportError(let error):
                switch error {
                case .connectionRefused: .refused
                case .timedOut: .noAnswer
                case .unknownName: .unknownName
                case .noWay: .localNetwork
                case .connectionClosed, .notConnected, .ioFailure, .ended: .endedAtOnce
                case .alreadyConnected: nil
                }
            case .notConnected, .alreadyConnected, .missingTransportFactory, .readOnly, .unusablePlace, .placeInUse: nil
            }
        default: nil
        }
    }

    /// The error of an attempt to connect, with its reason. A connection that was lost while the account was read tells it itself.
    func failed(_ error: any Error) async -> any Error {
        // This one names the currency, and `problem` in the details says the rest.
        if case .accountNotInDollars? = error as? BrokerError { return error }
        if let problem = Self.problem(of: error) { return BrokerError.gatewayProblem(problem) }
        if error as? IBClientError == .unusablePlace { return Self.placeError(.unusablePlace) }
        if error is CancellationError { return error }
        if error as? BrokerError == .notConnected || error as? IBClientError == .notConnected,
           case .disconnected(let reason?) = await client.state, let problem = Self.problem(of: reason) {
            return BrokerError.gatewayProblem(problem)
        }
        return Self.brokerError(error)
    }

    func note(_ error: any Error) {
        problem = Self.problem(of: error)
        log.write(.gateway, "no-connection", ["problem": problem.map { String(describing: $0) }, "isFinal": problem?.isFinal])
    }

    /// Whether another attempt would end the same way. After an outage the Gateway frees the old client number late: that one is tried on.
    static func isFinal(_ error: any Error, isRecovery: Bool) -> Bool {
        guard let problem = problem(of: error) else { return false }
        return problem.isFinal && !(isRecovery && problem == .clientNumberInUse)
    }
}
