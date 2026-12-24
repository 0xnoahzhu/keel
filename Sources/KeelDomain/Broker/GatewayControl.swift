import Foundation

/// Where an IB Gateway is. The person types it; it never goes into a log, an export or an error.
public struct GatewayPlace: Sendable, Hashable {
    public let host: String
    public let port: Int
    public let clientId: Int

    public init(host: String, port: Int, clientId: Int) {
        self.host = host
        self.port = port
        self.clientId = clientId
    }
}

extension GatewayPlace: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Without the address, however it comes into a text.
    public var description: String { "a place of IB Gateway" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Why Keel sends no orders. Several can hold at once.
public enum ReadOnlyReason: Sendable, Hashable, Codable, CaseIterable {
    /// Keel's own switch.
    case keel
    /// This copy was opened for reading only; nothing in the app undoes it.
    case forced
    /// The Read-Only API of IB Gateway.
    case gateway
}

/// Why there is no connection. No case carries an address or an account.
public enum GatewayProblem: Sendable, Hashable, Codable, CaseIterable {
    // Worth another attempt
    case refused
    case noAnswer
    case unknownName
    case localNetwork
    case endedAtOnce
    case namedNoAccount
    /// IB Gateway is there, and its own connection to IBKR is not (1100, 2110). It comes back without an attempt.
    case serversAway
    // Not by itself
    case clientNumberInUse
    case notPaper
    case tooOld
    case notInDollars

    /// Whether another attempt would end the same way until the person has changed something.
    public var isFinal: Bool {
        switch self {
        case .refused, .noAnswer, .unknownName, .localNetwork, .endedAtOnce, .namedNoAccount, .serversAway: false
        case .clientNumberInUse, .notPaper, .tooOld, .notInDollars: true
        }
    }
}

/// What only a real Gateway has. The simulated broker does not conform.
public protocol BrokerGatewayControl: Sendable {
    /// Keel's own switch. It takes effect at once, and has none in a run that is forced to read only.
    func setReadOnly(_ isOn: Bool) async
    /// Another place for the next attempt. Only while there is no connection.
    func use(_ place: GatewayPlace) async throws
    /// Ends the connection that stands, because the person goes to another address (`A112`). It is an outage like any other: the next
    /// connection ends it and says what was missed. Nobody looks for this one again.
    func leaveConnection() async
    /// Whether Keel looks for a lost connection by itself (`A94`). It counts at once.
    func setAutoReconnect(_ isOn: Bool) async
}
