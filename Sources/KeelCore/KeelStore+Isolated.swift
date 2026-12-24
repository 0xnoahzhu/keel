import Foundation
import KeelDomain
import KeelStorage

/// The store of the tests and the pictures: a folder of its own, silent effects, and any broker (`RULES.md` rule 15, `PLAN.md` `A22`).
extension KeelStore {
    /// Creates a `KeelStore` in a temporary folder on `clock`. Who calls it chooses the broker and what a first start holds.
    /// `keepsMarketsApart`: as in the app, a simulated market has folders of its own, and a folder of before is put in order. Otherwise all
    /// of the folder belongs to `broker`.
    /// `symbolPause`: the seconds that a chart waits before it asks for another symbol. None here: the clock of a picture stands still.
    public static func makeIsolated(
        broker: any KeelBroker,
        simulationControl: (any BrokerSimulationControl)? = nil,
        clock: TestClock,
        rootDirectory: URL? = nil,
        logWriter: LogWriter? = nil,
        initialSettings: KeelSettings? = nil,
        initialPIN: String? = "123456",
        lockOnLaunch: Bool = false,
        effects: SystemEffects = .silent(),
        firstStart: FirstStartContent = .empty,
        refreshInterval: Duration = .zero,
        waitsForFirstAnswers: Bool = false,
        keepsMarketsApart: Bool = false,
        gateway: GatewayRun = GatewayRun(),
        symbolPause: TimeInterval = 0
    ) async throws -> (store: KeelStore, rootDirectory: URL) {
        let rootURL = try rootDirectory ?? DiskStore.makeTemporaryRootDirectory(prefix: "keel-core-store")
        let disk = try DiskStore(rootDirectory: rootURL, clock: clock, logWriter: logWriter)
        if let initialSettings {
            try await disk.writeJSON(initialSettings, to: disk.settingsFileURL)
        }
        if !keepsMarketsApart, simulationControl == nil { try await disk.noteMarketsAreApart() }
        let broker = broker.logged(by: disk.log, clock: clock)
        let undo = UndoStack(log: disk.log)
        let settingsStore = SettingsStore(diskStore: disk, undoStack: undo)
        let lockSymbols = LockSymbolList(
            diskStore: disk, undoStack: undo,
            defaultUserSymbols: simulationControl == nil ? [] : LockSymbolList.canonicalDefaultUserSymbols, hasInventedNumbers: simulationControl != nil
        )
        let lockManager = LockManager(
            diskStore: disk,
            secretStore: effects.secretStore,
            biometricAuth: effects.biometricAuth,
            clock: clock,
            settingsStore: settingsStore,
            lockSymbolList: lockSymbols,
            undoStack: undo,
            // As little work as the file allows: five hundred tests make a PIN each, and none of these PINs guards anything.
            pinHasher: PBKDF2PinHasher(iterations: PBKDF2PinHasher.minimumIterations)
        )
        if let initialPIN {
            _ = try await lockManager.setInitialPIN(initialPIN, lockImmediately: lockOnLaunch)
        }
        var marketConfiguration = MarketHubConfiguration()
        marketConfiguration.symbolPauseSeconds = symbolPause
        let store = try KeelStore(
            broker: broker,
            simulationControl: simulationControl,
            clock: clock,
            diskStore: disk,
            settingsStore: settingsStore,
            lockManager: lockManager,
            lockSymbolList: lockSymbols,
            undoStack: undo,
            effects: effects,
            firstStart: firstStart,
            useIsolatedSampleDayFolder: keepsMarketsApart && simulationControl != nil,
            refreshInterval: refreshInterval,
            gateway: gateway,
            marketConfiguration: marketConfiguration
        )
        store.waitsForFirstAnswers = waitsForFirstAnswers
        return (store, rootURL)
    }
}
