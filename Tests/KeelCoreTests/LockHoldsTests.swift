import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// The lock when the Keychain or the clock of the Mac does not do its part (`PLAN.md` `A36`).
@Suite("KeelCore A36 — the lock holds")
@MainActor
struct LockHoldsTests {
    private let hasher = PBKDF2PinHasher(iterations: PBKDF2PinHasher.minimumIterations)

    private func withStore(
        secrets: RefusingSecretStore = RefusingSecretStore(),
        refusing: RefusingSecretStore.Refusal = [],
        _ body: @MainActor (KeelStore, TestClock) async throws -> Void
    ) async throws {
        let silent = SystemEffects.silent()
        let effects = SystemEffects(
            sound: silent.sound, notifier: silent.notifier, pasteboard: silent.pasteboard,
            secretStore: secrets, biometricAuth: MockBiometricAuth()
        )
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, lockOnLaunch: true, effects: effects)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.lockManager.load()
        secrets.refuse(refusing)
        try await store.start()
        try await body(store, clock)
        await store.shutdown()
    }

    /// A lock of its own on the secrets of `secrets`, as after a start of the app.
    private func withLock(_ secrets: any SecretStore, clock: TestClock, _ body: (LockManager) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-lock")
        defer { try? FileManager.default.removeItem(at: root) }
        let lock = LockManager(
            diskStore: try DiskStore(rootDirectory: root), secretStore: secrets, biometricAuth: MockBiometricAuth(),
            clock: clock, pinHasher: hasher
        )
        try await body(lock)
    }

    // MARK: A Keychain that does not answer

    @Test("A Keychain that gives nothing at the start: Keel starts, is locked, says why, and opens after Try Again and the PIN")
    func keychainGivesNothingAtTheStart() async throws {
        let secrets = InMemorySecretStore()
        let clock = TestClock()
        try await withLock(secrets, clock: clock) { _ = try await $0.setInitialPIN("123456") }
        let keychain = RefusingSecretStore(.reading, over: secrets)
        let silent = SystemEffects.silent()
        let effects = SystemEffects(
            sound: silent.sound, notifier: silent.notifier, pasteboard: silent.pasteboard,
            secretStore: keychain, biometricAuth: MockBiometricAuth()
        )
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, initialPIN: nil, effects: effects)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        #expect(store.isStarted)
        #expect(store.isLocked)
        let model = LockScreenViewModel(store: store)
        #expect(model.message.text == "The Keychain does not answer. Keel stays locked.")
        #expect(model.message.tone == .error)
        #expect(model.areCellsInert)
        // Neither a PIN nor a finger opens what Keel cannot check.
        _ = await store.enterLockPINText("123456")
        #expect(await store.unlockWithTouchID() == false)
        #expect(store.isLocked)
        #expect(model.showsTouchID && model.touchIDTitle == "Try Again" && model.isTouchIDEnabled)
        await model.unlockWithTouchID()
        #expect(store.isLocked && model.message.tone == .error)

        keychain.refuse([])
        await model.unlockWithTouchID()
        #expect(store.isLocked)
        #expect(model.message.text == "Enter 6-character PIN")
        #expect(model.touchIDTitle == "Unlock with Touch ID")
        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)
        await store.shutdown()
    }

    @Test("A PIN record that cannot be read keeps Keel locked; Reset Keel is the way out")
    func brokenPINRecord() async throws {
        let secrets = InMemorySecretStore(initialEntries: [SecretStoreKeys.pinRecord: Data("nonsense".utf8)])
        try await withLock(secrets, clock: TestClock()) { (lock: LockManager) async throws in
            let state = try await lock.state()
            #expect(state.isLocked && state.areCellsInert)
            #expect(try await lock.resetKeel(confirmationText: "RESET"))
            #expect(try await lock.state().isLocked == false)
            #expect(secrets.allKeys.isEmpty)
        }
    }

    @Test("A count of wrong PINs that cannot be read counts as five of them, with the wait of five")
    func brokenLockoutRecord() async throws {
        let secrets = InMemorySecretStore()
        let clock = TestClock()
        try await withLock(secrets, clock: clock) { _ = try await $0.setInitialPIN("123456") }
        try secrets.writeData(Data("nonsense".utf8), forKey: SecretStoreKeys.lockoutRecord)
        try await withLock(secrets, clock: clock) { (lock: LockManager) async throws in
            #expect(try await lock.state().remainingLockoutSeconds == 30)
            clock.advance(seconds: 30)
            #expect(try await lock.enterText("123456").isLocked == false)
        }
    }

    @Test("A Keychain that takes nothing does not open the lock: a wrong PIN is wrong, the right one opens")
    func keychainTakesNothing() async throws {
        try await withStore(refusing: [.writing, .removing]) { store, _ in
            #expect(store.isLocked)
            _ = await store.enterLockPINText("000000")
            #expect(store.isLocked)
            #expect(store.lockState?.message == .incorrectPIN)
            for character in "111111" { _ = await store.handleKeyEvent(KeyInputEvent(key: .character(String(character)))) }
            #expect(store.isLocked)
            #expect(store.lockState?.failedAttempts == 2)
            for character in "123456" { _ = await store.handleKeyEvent(KeyInputEvent(key: .character(String(character)))) }
            #expect(!store.isLocked)
        }
    }

    // MARK: The clock of the Mac

    @Test("Setting the clock forward does not end the wait after wrong PINs, nor does a new start of Keel")
    func waitAfterWrongPINs() async throws {
        let secrets = InMemorySecretStore()
        let clock = TestClock()
        try await withLock(secrets, clock: clock) { (lock: LockManager) async throws in
            _ = try await lock.setInitialPIN("123456", lockImmediately: true)
            for attempt in 1...9 {
                _ = try await lock.enterText("000000")
                if attempt < 9 { clock.advance(seconds: Double(LockManager.lockoutDurationSeconds(forFailedAttempts: attempt))) }
            }
            #expect(try await lock.state().remainingLockoutSeconds == 480)
            clock.advance(seconds: 60)
            clock.setWallClock(to: clock.now.addingTimeInterval(900))
            let typed = try await lock.enterCharacter("1")
            #expect(typed.areCellsInert && typed.typedPinCount == 0)
            #expect(typed.remainingLockoutSeconds == 420)
        }
        // The next start, with the clock another day ahead.
        clock.setWallClock(to: clock.now.addingTimeInterval(86_400))
        try await withLock(secrets, clock: clock) { (lock: LockManager) async throws in
            #expect(try await lock.state().remainingLockoutSeconds == 420)
            clock.advance(seconds: 419)
            #expect(try await lock.state().remainingLockoutSeconds == 1)
            clock.advance(seconds: 1)
            #expect(try await lock.enterText("123456").isLocked == false)
        }
    }

    @Test("After a restart of the Mac the wait goes on with what surely has passed: the time since that restart")
    func waitAcrossARestartOfTheMac() async throws {
        let secrets = InMemorySecretStore()
        let before = TestClock(uptime: 5_000)
        try await withLock(secrets, clock: before) { (lock: LockManager) async throws in
            _ = try await lock.setInitialPIN("123456", lockImmediately: true)
            for _ in 1...5 { _ = try await lock.enterText("000000") }
            #expect(try await lock.state().remainingLockoutSeconds == 30)
        }
        let after = TestClock(now: before.now.addingTimeInterval(86_400), uptime: 12)
        try await withLock(secrets, clock: after) { (lock: LockManager) async throws in
            #expect(try await lock.state().remainingLockoutSeconds == 18)
        }
    }

    @Test("Setting the clock back does not keep Keel open past its idle time")
    func idleTimeWithTheClockSetBack() async throws {
        let clock = TestClock()
        try await withLock(InMemorySecretStore(), clock: clock) { (lock: LockManager) async throws in
            _ = try await lock.setInitialPIN("123456")
            clock.setWallClock(to: clock.now.addingTimeInterval(-7_200))
            clock.advance(seconds: 899)
            #expect(try await !lock.evaluateIdleAutoLock())
            clock.advance(seconds: 1)
            #expect(try await lock.evaluateIdleAutoLock())
        }
    }
}

/// `Forgot PIN?` and the word RESET.
@Suite("KeelCore A36 — Reset Keel does what its question promises")
@MainActor
struct ResetKeelTests {
    private func withLockedStore(
        secrets: RefusingSecretStore = RefusingSecretStore(), _ body: @MainActor (KeelStore, LockScreenViewModel) async throws -> Void
    ) async throws {
        let silent = SystemEffects.silent()
        let effects = SystemEffects(sound: silent.sound, notifier: silent.notifier, secretStore: secrets, biometricAuth: MockBiometricAuth())
        let (store, root) = try await KeelStore.makeInMemoryTestStore(effects: effects)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await store.changeSetting(.theme(.dark))
        #expect(await store.lockWorkspace())
        try await body(store, LockScreenViewModel(store: store))
        await store.shutdown()
    }

    private func expectNothingOfTheAccount(in store: KeelStore) async {
        #expect(store.liveAccount == nil && store.liveAccountPnL == nil && store.gatewayInfo == nil)
        #expect(store.livePositions.isEmpty && store.liveOpenOrders.isEmpty)
        #expect(store.liveCompletedOrders.isEmpty && store.liveExecutions.isEmpty)
        #expect(store.liveQuotesByContractId.isEmpty)
        #expect(store.parkedOrderDraftsByKey.isEmpty && store.activeOrderDraft == nil)
        let page = await store.portfolioViewModel()
        #expect(page.positionsTab.rows.isEmpty)
        #expect(await store.shownFillGroups(range: .all, currentTradeDate: .canonicalMockToday).isEmpty)
        #expect(store.toolbarStatus.accountId != "DU0000000")
    }

    @Test("After RESET the broker is disconnected and nothing of the account is left before the lock screen goes; connecting begins the day again")
    func resetDisconnects() async throws {
        try await withLockedStore { store, model in
            #expect(store.livePositions.count == 8)
            // Whoever sees the store without its lock sees no account.
            var wasOpenWithAccount = false
            let observer = store.addObserver { [weak store] in
                guard let store, !store.isLocked else { return }
                if store.connectionState.isConnected || !store.livePositions.isEmpty || store.liveAccount != nil { wasOpenWithAccount = true }
            }
            await model.openReset()
            await model.typeResetText("RESET")
            #expect(await model.confirmReset())
            #expect(!wasOpenWithAccount)
            store.removeObserver(observer)

            #expect(!store.isLocked)
            #expect(store.lockState?.hasPIN == false)
            #expect(await store.broker.connectionState() == .disconnected)
            #expect(!store.connectionState.isConnected)
            await expectNothingOfTheAccount(in: store)
            #expect(store.settings == KeelSettings())
            #expect(store.navigation.page == .portfolio)
            // What the question keeps.
            #expect(!store.watchlists.isEmpty && !store.alertEngineState.rules.isEmpty)
            #expect(store.connectionBanner?.body == "Keel was reset. Reconnect to see your account again.")
            // Nobody connects but the person.
            await store.flushBrokerEvents()
            await expectNothingOfTheAccount(in: store)

            await store.selectSymbol("MSFT")
            await store.reconnectNow()
            #expect(store.connectionState.isConnected && store.connectionBanner == nil)
            #expect(store.livePositions.count == 8 && store.liveOpenOrders.count == 4)
            #expect(store.liveAccount != nil)
            #expect(store.navigation.activeSymbol == "MSFT")
            #expect(await !store.shownFillGroups(range: .all, currentTradeDate: .canonicalMockToday).isEmpty)
            #expect(store.liveQuotesByContractId.isEmpty == false)
            await store.setSimulatedConnection(up: false)
            #expect(!store.connectionState.isConnected)
            #expect(store.livePositions.count == 8)
        }
    }

    @Test("A Keychain that keeps the PIN stops the reset before anything else is gone")
    func refusedReset() async throws {
        let secrets = RefusingSecretStore()
        try await withLockedStore(secrets: secrets) { store, model in
            secrets.refuse(.removing)
            await model.openReset()
            await model.typeResetText("RESET")
            #expect(await model.confirmReset() == false)
            #expect(store.isLocked && store.connectionState.isConnected)
            #expect(store.livePositions.count == 8)
            #expect(store.settings.theme == .dark)
            #expect(FileManager.default.fileExists(atPath: store.diskStore.settingsFileURL.path(percentEncoded: false)))
            #expect(model.resetForm == nil)
            #expect(model.message.text == "The Keychain does not answer. Nothing was reset.")
            _ = await store.enterLockPINText("123456")
            #expect(!store.isLocked)
        }
    }

    @Test("The alerts of before a reset are measured on nothing until the new connection has brought its own numbers")
    func alertsAfterTheReset() async throws {
        try await withLockedStore { store, model in
            #expect(!store.alertEngineState.rules.isEmpty)
            #expect(!store.makeCurrentAlertMarketSnapshot().quotesBySymbol.isEmpty)
            await model.openReset()
            await model.typeResetText("RESET")
            _ = await model.confirmReset()
            let snapshot = store.makeCurrentAlertMarketSnapshot()
            #expect(snapshot.quotesBySymbol.isEmpty && snapshot.positionsById.isEmpty && snapshot.account == nil)
            #expect(!store.alertEngineState.rules.isEmpty)
            await store.reconnectNow()
            await store.flushBrokerEvents()
            let after = store.makeCurrentAlertMarketSnapshot()
            #expect(!after.quotesBySymbol.isEmpty && !after.positionsById.isEmpty && after.account != nil)
        }
    }

    @Test("What a person arranges between the reset and the connection is kept")
    func arrangedBeforeConnecting() async throws {
        try await withLockedStore { store, model in
            await model.openReset()
            await model.typeResetText("RESET")
            _ = await model.confirmReset()
            store.setWatchlistSidebarWidth(260)
            try await store.changeSetting(.theme(.light))
            await store.reconnectNow()
            #expect(store.watchlistUIState.sidebarWidth == 260 && store.settings.theme == .light)
            await store.saveWorkspaceLayout()
            let saved = try String(contentsOf: store.diskStore.layoutFileURL, encoding: .utf8)
            #expect(saved.contains("\"sidebarWidth\" : 260"))
        }
    }
}
