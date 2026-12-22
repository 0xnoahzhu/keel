import Foundation

/// Single broker boundary separating `KeelCore` and `KeelApp` from any transport or IB wire implementation (`RULES.md` Rule 12, `PLAN.md` §1.2).
///
/// `KeelCore` and `KeelApp` never import `KeelWire` or `KeelIB`; both `SimulatedBroker` (`KeelSimulate`)
/// and `IBBroker` (`KeelIB`) conform to `KeelBroker`.
public protocol KeelBroker: Sendable {
    func connect() async throws
    func disconnect() async
    func events() -> AsyncStream<BrokerEvent>

    func connectionState() async -> BrokerConnectionState
    func gatewayInfo() async -> GatewayInfoSnapshot
    func accountFigures() async -> AccountFigures
    func positions() async -> [Position]
    func openOrders() async -> [Order]
    func completedOrders() async -> [CompletedOrder]
    func executions(lastNDays: Int) async -> [OrderExecution]
    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot?

    func subscribeQuotes(_ contracts: [Contract]) async
    func unsubscribeQuotes(_ contracts: [Contract]) async
    func subscribeDepth(_ contract: Contract, rows: Int) async
    func unsubscribeDepth(_ contract: Contract) async
    func subscribeTimeAndSales(_ contract: Contract) async
    func unsubscribeTimeAndSales(_ contract: Contract) async

    func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> [Bar]
    func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async
    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket]
    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec]
    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot
    func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) async throws -> OptionModelQuote

    func newsProviders() async -> [NewsProvider]
    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline]
    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody
    func bulletins() async -> [ExchangeBulletin]
    func scannerDescriptors() async -> [ScannerDescriptor]
    func runScanner(code: String, limit: Int) async throws -> [ScannerRow]
    func searchSymbols(query: String) async throws -> [SymbolSearchMatch]
    func contractMetadata(for contract: Contract) async throws -> ContractMetadata

    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview
    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order
    func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order
    func cancelOrder(id: String) async throws
    func cancelAllOrders() async throws
    func exerciseOption(_ request: OptionExerciseRequest) async throws
}

/// Snapshot of deterministic simulation controls exposed for the `Simulate` menu (`PLAN.md` §1.2, `chrome.js`).
public struct BrokerSimulationState: Sendable, Hashable, Codable {
    public let tick: Int
    public let holdPrices: Bool
    public let isConnectionUp: Bool
    public let isReadOnly: Bool

    public init(
        tick: Int = 0,
        holdPrices: Bool = false,
        isConnectionUp: Bool = true,
        isReadOnly: Bool = false
    ) {
        self.tick = max(0, tick)
        self.holdPrices = holdPrices
        self.isConnectionUp = isConnectionUp
        self.isReadOnly = isReadOnly
    }
}

/// Deterministic simulation control interface implemented by `SimulatedBroker` for the `Simulate` menu and deterministic tests (`PLAN.md` §1.2).
public protocol BrokerSimulationControl: Sendable {
    func stepTick() async
    func setHoldPrices(_ hold: Bool) async
    func setConnectionUp(_ up: Bool) async
    func setReadOnly(_ readOnly: Bool) async
    func resetToCanonicalMoment() async
}

extension BrokerSimulationControl {
    /// Advances `count` deterministic simulation ticks sequentially.
    public func stepTicks(_ count: Int) async {
        guard count > 0 else { return }
        for _ in 0..<count {
            await stepTick()
        }
    }
}
