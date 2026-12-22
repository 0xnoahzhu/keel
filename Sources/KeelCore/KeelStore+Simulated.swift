import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage

/// The store of the tests and the snapshots: the simulated broker with the content of its sample day (`PLAN.md` `A18`, `A22`).
extension KeelStore {
    /// Creates a fully isolated, temporary-directory, silent-effects `KeelStore` backed by `SimulatedBroker` on `TestClock` (`RULES.md` Rule 15).
    public static func makeInMemoryTestStore(
        clock: TestClock = TestClock(),
        broker: (any KeelBroker)? = nil,
        rootDirectory: URL? = nil,
        initialSettings: KeelSettings? = nil,
        initialPIN: String? = "123456",
        lockOnLaunch: Bool = false,
        effects: SystemEffects = .silent(),
        seedCanonicalData: Bool = true,
        refreshInterval: Duration = .zero
    ) async throws -> (store: KeelStore, rootDirectory: URL) {
        let rootURL = try rootDirectory ?? DiskStore.makeTemporaryRootDirectory(prefix: "keel-core-store")
        let disk = try DiskStore(rootDirectory: rootURL)
        if let initialSettings {
            try await disk.writeJSON(initialSettings, to: disk.settingsFileURL)
        }
        let undo = UndoStack()
        let settingsStore = SettingsStore(diskStore: disk, undoStack: undo)
        let lockSymbols = LockSymbolList(diskStore: disk, undoStack: undo)
        let lockManager = LockManager(
            diskStore: disk,
            secretStore: effects.secretStore,
            biometricAuth: effects.biometricAuth,
            clock: clock,
            settingsStore: settingsStore,
            lockSymbolList: lockSymbols,
            undoStack: undo
        )
        if let initialPIN {
            _ = try await lockManager.setInitialPIN(initialPIN, lockImmediately: lockOnLaunch)
        }
        let resolvedBroker = broker ?? SimulatedBroker(clock: clock)
        let store = try KeelStore(
            broker: resolvedBroker,
            clock: clock,
            diskStore: disk,
            settingsStore: settingsStore,
            lockManager: lockManager,
            lockSymbolList: lockSymbols,
            undoStack: undo,
            effects: effects,
            firstStart: seedCanonicalData ? DemoContent.sampleDay : .empty,
            refreshInterval: refreshInterval
        )
        store.waitsForFirstAnswers = broker == nil
        return (store, rootURL)
    }
}
