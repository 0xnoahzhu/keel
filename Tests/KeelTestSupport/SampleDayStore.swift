import Foundation
import KeelCore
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
        gatewayRun: GatewayRun = GatewayRun()
    ) async throws -> (store: KeelStore, rootDirectory: URL) {
        let resolvedBroker = broker ?? SimulatedBroker(clock: clock, log: logWriter?.log ?? .silent)
        return try await makeIsolated(
            broker: resolvedBroker,
            simulationControl: resolvedBroker as? SimulatedBroker,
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
