import Foundation

/// An invented activity statement, for the account of a simulated broker.
public struct SampleStatement: Sendable, Hashable {
    public let account: AccountNumber
    public let period: ClosedRange<TradeDate>
    public let generatedAt: Date
    public let trades: [RecordedTrade]

    public init(account: AccountNumber, period: ClosedRange<TradeDate>, generatedAt: Date, trades: [RecordedTrade]) {
        self.account = account
        self.period = period
        self.generatedAt = generatedAt
        self.trades = trades
    }
}

/// A simulated broker has trades to show in the history before the person has imported any. IB Gateway has none to give.
public protocol BrokerSampleHistory: Sendable {
    func sampleStatements() async -> [SampleStatement]
}
