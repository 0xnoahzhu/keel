import Foundation
import Synchronization

/// What a message does at IBKR (`H01`).
public enum IBRequestEffect: Sendable, Hashable, CaseIterable {
    /// It asks, follows or ends what Keel follows.
    case reads
    /// It asks what an order would do, and places nothing.
    case previews
    /// It places, changes, cancels or exercises, or changes the Gateway itself.
    case changes
}

extension IBRequest {
    /// Decided for every message by hand: a new one does not compile before somebody has done so. There is no `default` here, and there
    /// must never be one.
    public var effect: IBRequestEffect {
        switch self {
        case .placeOrder(let request): request.isPreview ? .previews : .changes
        case .cancelOrder, .reqGlobalCancel, .exerciseOptions, .updateConfig, .setServerLogLevel, .reqAutoOpenOrders: .changes
        case .startApi, .reqIds, .reqCurrentTime, .reqCurrentTimeInMillis, .reqManagedAccts, .reqUserInfo, .reqConfig: .reads
        case .reqContractData, .cancelContractData, .reqMatchingSymbols, .reqSecDefOptParams, .reqMarketRule: .reads
        case .reqMarketDataType, .reqMktData, .cancelMktData, .reqMktDepth, .cancelMktDepth, .reqMktDepthExchanges, .reqSmartComponents,
             .reqTickByTickData, .cancelTickByTickData, .calculateImpliedVolatility, .cancelCalculateImpliedVolatility,
             .calculateOptionPrice, .cancelCalculateOptionPrice: .reads
        case .reqHistoricalData, .cancelHistoricalData, .reqRealTimeBars, .cancelRealTimeBars, .reqHeadTimestamp, .cancelHeadTimestamp,
             .reqHistogramData, .cancelHistogramData, .reqHistoricalTicks, .cancelHistoricalTicks, .reqScannerParameters,
             .reqScannerSubscription, .cancelScannerSubscription, .reqNewsProviders, .reqNewsArticle, .reqHistoricalNews,
             .reqNewsBulletins, .cancelNewsBulletins: .reads
        case .reqOpenOrders, .reqAllOpenOrders, .reqCompletedOrders, .reqExecutions: .reads
        case .reqAcctData, .reqPositions, .cancelPositions, .reqPositionsMulti, .cancelPositionsMulti, .reqAccountSummary,
             .cancelAccountSummary, .reqAccountUpdatesMulti, .cancelAccountUpdatesMulti, .reqPnL, .cancelPnL, .reqPnLSingle,
             .cancelPnLSingle, .reqFamilyCodes: .reads
        }
    }
}

extension IBPlaceOrderRequest {
    /// Only an order that says so itself is a preview, and only alone: what is attached to it would be placed.
    public var isPreview: Bool { order.whatIf == true && attachedOrders == nil }
}

/// Keel's own switch "view only", and whether this run was opened for reading only. One of them serves a client for all its connections.
public final class IBReadOnlySwitch: Sendable {
    /// Nothing undoes this.
    public let isForced: Bool
    private let own: Mutex<Bool>

    /// On, unless somebody says otherwise.
    public init(isOn: Bool = true, isForced: Bool = false) {
        own = Mutex(isOn)
        self.isForced = isForced
    }

    /// What the person chose. A forced run keeps it as it was.
    public var isOwnOn: Bool { own.withLock { $0 } }
    /// Whether Keel may only read.
    public var isOn: Bool { isForced || isOwnOn }

    /// Counts for the next message already. Without effect in a forced run.
    public func set(_ isOn: Bool) {
        guard !isForced else { return }
        own.withLock { $0 = isOn }
    }
}

/// Why the lock kept a message back.
public enum IBSendLockError: Error, Sendable, Equatable {
    /// Keel may only read, or nobody has checked the accounts of this connection yet.
    case readOnly
    /// This connection was given up.
    case ended
}

/// The lock on one connection. It is shut from the start; `IBClient` opens it after it has checked the accounts.
public final class IBSendLock: Sendable {
    private enum State { case shut, open, ended }

    private let state = Mutex(State.shut)
    private let readOnly: IBReadOnlySwitch

    init(readOnly: IBReadOnlySwitch) { self.readOnly = readOnly }

    /// Only for `IBClient`, once every account of the Gateway is known and allowed (`accept.sh`).
    package func open() { state.withLock { if $0 == .shut { $0 = .open } } }

    public func shut() { state.withLock { if $0 == .open { $0 = .shut } } }

    /// Nothing leaves over this connection any more, not even a question.
    public func end() { state.withLock { $0 = .ended } }

    /// Throws when `request` must not leave now.
    public func check(_ request: IBRequest) throws(IBSendLockError) {
        let state = state.withLock { $0 }
        guard state != .ended else { throw .ended }
        guard request.effect == .changes else { return }
        guard state == .open, !readOnly.isOn else { throw .readOnly }
    }
}
