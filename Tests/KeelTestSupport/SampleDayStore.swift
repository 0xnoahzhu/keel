import Foundation
@testable import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage

extension KeelStore {
    /// A store of its own on the simulated broker and the test clock, with the lists, alerts and notifications of the sample
    /// day, or on `broker` (`RULES.md` rule 15).
    public static func makeInMemoryTestStore(
        clock: TestClock = TestClock(),
        broker: (any KeelBroker)? = nil,
        rootDirectory: URL? = nil,
        logWriter: LogWriter? = nil,
        initialSettings: KeelSettings? = nil,
        initialPIN: String? = "123456",
        lockOnLaunch: Bool = false,
        effects: SystemEffects = .silent(),
        seedCanonicalData: Bool = true,
        refreshInterval: Duration = .zero,
        gatewayRun: GatewayRun = GatewayRun(),
        // As with IB Gateway: PAPER or LIVE and the number, and no knobs of a simulated market.
        isLikeGateway: Bool = false
    ) async throws -> (store: KeelStore, rootDirectory: URL) {
        let resolvedBroker = broker ?? SimulatedBroker(clock: clock, log: logWriter?.log ?? .silent)
        return try await makeIsolated(
            broker: resolvedBroker,
            simulationControl: isLikeGateway ? nil : resolvedBroker as? SimulatedBroker,
            clock: clock,
            rootDirectory: rootDirectory,
            logWriter: logWriter,
            initialSettings: initialSettings,
            initialPIN: initialPIN,
            lockOnLaunch: lockOnLaunch,
            effects: effects,
            firstStart: seedCanonicalData ? DemoContent.sampleDay : .empty,
            refreshInterval: refreshInterval,
            waitsForFirstAnswers: broker == nil,
            gateway: gatewayRun
        )
    }
}

extension GatewayRun {
    /// A run that works with IB Gateway, for a store over the simulated broker: its switches are there, and nothing stands behind them.
    public static let likeGateway = GatewayRun(
        choice: GatewayChoice(host: "gateway.example", port: 4_002, isReadOnly: false), control: SilentGatewayControl()
    )
}

private struct SilentGatewayControl: BrokerGatewayControl {
    func setReadOnly(_ isOn: Bool) async {}
    func use(_ place: GatewayPlace) async throws {}
    func leaveConnection() async {}
    func setAutoReconnect(_ isOn: Bool) async {}
}

extension KeelStore {
    /// Somebody signs the invented Gateway in; returns when Keel stands at the account that follows from it.
    public func gatewaySignsIn(to accounts: [AccountNumber]) async {
        // With a log the broker stands behind another one, and the control is still itself.
        if let broker = broker as? SimulatedBroker { await broker.signIn(to: accounts) } else { await simulationControl?.signIn(to: accounts) }
        await flushBrokerEvents()
        await settleAccount()
        await flushBrokerEvents()
    }
}
