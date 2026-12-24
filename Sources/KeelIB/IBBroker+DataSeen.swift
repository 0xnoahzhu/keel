import KeelDomain
import KeelWire

/// What the login may see, from what its lines have brought (`A94`). IB has no question for it: a price says live or delayed, and a refusal
/// names the subscription. Stocks and options are sold apart, so they are told apart.
struct IBDataSeen: Sendable, Hashable {
    enum Kind: Sendable, Hashable { case stocks, options, indexes }

    enum Answer: Sendable, Hashable { case live, delayed, refused }

    /// The last answer about each instrument of this connection.
    private var answers: [Kind: [String: Answer]] = [:]

    /// The exchanges that sent rows of a book, and what the notes of IBKR said of them (`A120`).
    private var bookVenues: Set<String> = []
    private var depthThere: Set<String> = []
    private var topOnly: Set<String> = []
    private var depthMissing: Set<String> = []
    private var isBookRefused = false

    /// Returns whether the kind reads differently now. The indexes are named one by one.
    mutating func note(_ answer: Answer, of kind: Kind, about key: String) -> Bool {
        guard answers[kind]?[key] != answer else { return false }
        let before = permission(of: kind)
        answers[kind, default: [:]][key] = answer
        return permission(of: kind) != before || kind == .indexes
    }

    /// A row came from an exchange. Returns whether that is new.
    mutating func noteRow(from venue: String) -> Bool {
        let before = depthVenues
        return bookVenues.insert(venue).inserted && depthVenues != before
    }

    mutating func noteDepth(there: [String], top: [String], missing: [String]) -> Bool {
        let before = (depthVenues, depthMissing)
        depthThere.formUnion(there)
        topOnly.formUnion(top)
        depthMissing.formUnion(missing)
        return before != (depthVenues, depthMissing)
    }

    /// The last book was refused whole, for want of a subscription, or not. Returns whether that is new.
    mutating func noteBook(isRefused: Bool) -> Bool {
        defer { isBookRefused = isRefused }
        return isBookRefused != isRefused
    }

    /// An exchange that gives its best bid and ask alone has rows in the book too.
    private var depthVenues: Set<String> { bookVenues.union(depthThere).subtracting(topOnly).subtracting(depthMissing) }

    var forSettings: BrokerDataSeen {
        func indexes(_ answer: Answer) -> [String] {
            let named = (answers[.indexes] ?? [:]).filter { $0.value == answer }.map(\.key)
            let order = Contract.builtInIndices.map(\.symbol)
            return order.filter(named.contains) + named.filter { !order.contains($0) }.sorted()
        }
        return BrokerDataSeen(
            liveIndexes: indexes(.live), delayedIndexes: indexes(.delayed), refusedIndexes: indexes(.refused),
            depthVenues: depthVenues.sorted(), missingDepthVenues: depthMissing.sorted(),
            isDepthRefused: isBookRefused && depthVenues.isEmpty
        )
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
        guard let kind: IBDataSeen.Kind = target.isOption ? .options : target.isStockOrETF ? .stocks : target.isIndex ? .indexes : nil,
              dataSeen.note(answer, of: kind, about: kind == .indexes ? target.symbol : target.key) else { return }
        log.write(.gateway, "data-seen", ["kind": String(describing: kind), "now": permission(of: kind).rawValue])
        guard connection.isConnected else { return }
        hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
    }

    func noteDepth(from venue: String) {
        // The rows of a book come by the hundred: only a new name says something.
        let isNew = dataSeen.noteBook(isRefused: false)
        if !venue.isEmpty && dataSeen.noteRow(from: venue) || isNew { depthSeen() }
    }

    func noteRefusedBook(_ error: IBClassifiedError) {
        if error.isAboutSubscription, dataSeen.noteBook(isRefused: true) { depthSeen() }
    }

    func noteDepth(there: [String], top: [String], missing: [String]) {
        if dataSeen.noteDepth(there: there, top: top, missing: missing) { depthSeen() }
    }

    private func depthSeen() {
        guard connection.isConnected else { return }
        hub.publish(.gatewayInfoUpdated(makeGatewayInfo()))
    }
}
