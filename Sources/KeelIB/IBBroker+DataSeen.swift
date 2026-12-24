import KeelDomain
import KeelWire

/// What the login may see, from what its lines have brought (`A94`). IB has no question for it: a price says live or delayed, and a refusal
/// names the subscription. Stocks and options are sold apart, so they are told apart.
struct IBDataSeen: Sendable, Hashable {
    enum Kind: Sendable, Hashable { case stocks, options }

    enum Answer: Sendable, Hashable { case live, delayed, refused }

    /// The last answer about each instrument of this connection.
    private var answers: [Kind: [String: Answer]] = [:]

    /// Returns whether the kind reads differently now.
    mutating func note(_ answer: Answer, of kind: Kind, about key: String) -> Bool {
        guard answers[kind]?[key] != answer else { return false }
        let before = permission(of: kind)
        answers[kind, default: [:]][key] = answer
        return permission(of: kind) != before
    }

    /// One live price shows that the login has the subscription; an instrument of another exchange can still be delayed.
    func permission(of kind: Kind) -> BrokerMarketDataPermission {
        let all = Set((answers[kind] ?? [:]).values)
        return all.contains(.live) ? .streaming : all.contains(.delayed) ? .delayed : all.contains(.refused) ? .unsubscribed : .unknown
    }
}

extension IBClassifiedError {
    /// The refusal of a price line that is about a subscription and nothing else.
    var isAboutSubscription: Bool { [354, 10_089, 10_090, 10_091, 10_168, 10_186].contains(code) }
}

extension IBBroker {
    func permission(of kind: IBDataSeen.Kind) -> BrokerMarketDataPermission {
        !connection.isConnected ? .unknown : isPausedByCompetingSession ? .competingSessionPaused : dataSeen.permission(of: kind)
    }

    func noteSeen(_ answer: IBDataSeen.Answer, on target: IBSubscriptionTarget) {
        guard let kind: IBDataSeen.Kind = target.isOption ? .options : target.isStockOrETF ? .stocks : nil,
              dataSeen.note(answer, of: kind, about: target.key) else { return }
        log.write(.gateway, "data-seen", ["kind": String(describing: kind), "now": permission(of: kind).rawValue])
        guard connection.isConnected else { return }
        hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
    }
}
