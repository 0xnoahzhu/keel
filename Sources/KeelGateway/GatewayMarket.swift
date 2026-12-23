import Foundation
import KeelDomain
import KeelIB
import KeelWire

/// The market behind a real IB Gateway. The one place that puts a broker over it together (`docs/dev/PLAN.md`, `H01`).
public enum GatewayMarket {
    /// The first trial measures how many lines and one-time quotes the login has, and raises these two.
    static let linesAtFirst = 50
    static let quotesAtOnceAtFirst = 30

    /// Makes the broker and connects nothing: the app says when.
    /// - Parameters:
    ///   - isReadOnly: Keel's own switch as it stands now.
    ///   - isForced: whether this run was opened for reading only. Nothing undoes that.
    public static func broker(
        place: GatewayPlace, isReadOnly: Bool, isForced: Bool, autoReconnect: Bool, clock: any KeelClock, log: KeelLog,
        lastMinutes: (any LastMinutesKeeper)? = nil
    ) -> any KeelBroker & BrokerGatewayControl {
        var session = IBClientConfiguration()
        session.isReadOnly = isReadOnly
        session.isForcedReadOnly = isForced
        session.budget.softMarketDataLinesLimit = linesAtFirst
        var configuration = IBBrokerConfiguration(host: place.host, port: place.port)
        configuration.autoReconnect = autoReconnect
        configuration.quotesAtOnce = quotesAtOnceAtFirst
        let client = IBClient(
            place: place, transportTo: { SocketTransport(host: $0.host, port: $0.port, clock: clock) }, configuration: session,
            clock: clock, log: log, lastMinutes: lastMinutes
        )
        return IBBroker(client: client, configuration: configuration)
    }
}
