import Foundation
import KeelDomain
import KeelIB
import KeelWire

/// The market behind a real IB Gateway or TWS. The one place that puts a broker over it together (`docs/dev/PLAN.md`, `H01`).
public enum GatewayMarket {
    /// Everybody begins with 100 lines, for all programs of a login together. Error 101 says when others hold more than the rest, and
    /// lowers it (`A201`; 50 until the first trial).
    static let linesAtFirst = BrokerDataBudget.defaultSoftMarketDataLinesCeiling
    /// The first trial measures how many one-time quotes the login has, and raises this one.
    static let quotesAtOnceAtFirst = 30

    /// Makes the broker and connects nothing: the app says when.
    /// - Parameters:
    ///   - isReadOnly: Keel's own switch as it stands now.
    ///   - isForced: whether this run was opened for reading only. Nothing undoes that.
    ///   - rehearsal: a run of the hidden hand on the mock gateway of this Mac. It gets no transport to any other place.
    public static func broker(
        place: GatewayPlace, isReadOnly: Bool, isForced: Bool, autoReconnect: Bool, clock: any KeelClock, log: KeelLog,
        lastMinutes: (any LastMinutesKeeper)? = nil, listings: (any OptionListingKeeper)? = nil, rehearsal: Rehearsal? = nil
    ) -> any KeelBroker & BrokerGatewayControl {
        var session = IBClientConfiguration()
        session.isReadOnly = isReadOnly
        session.isForcedReadOnly = isForced
        session.admitsLiveAccounts = !isForced && rehearsal == nil
        if rehearsal?.maySend == true { session.onlyAccounts = Rehearsal.accounts }
        session.budget.softMarketDataLinesLimit = linesAtFirst
        session.standstill = .ofThisProgram
        var configuration = IBBrokerConfiguration(host: place.host, port: place.port)
        configuration.autoReconnect = autoReconnect
        configuration.quotesAtOnce = quotesAtOnceAtFirst
        let client = IBClient(
            place: place,
            transportTo: { place in
                // No socket is made: it ends as a login does that is not a paper one.
                if let rehearsal, !rehearsal.admits(place) { throw IBClientError.notPaper }
                return SocketTransport(host: place.host, port: place.port, clock: clock)
            },
            configuration: session, clock: clock, log: log, lastMinutes: lastMinutes
        )
        return IBBroker(client: client, configuration: configuration, listingKeeper: listings)
    }
}
