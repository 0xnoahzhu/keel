import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// The lock screen when something does not go well, and Reset Keel (`PLAN.md` `A36`).
@Suite("Using the app: the lock")
@MainActor
struct UsingTheLockTests {
    /// Where a picture of the window goes when its author wants to see it.
    private func picture(_ name: String, of user: AppUser) throws {
        guard let folder = ProcessInfo.processInfo.environment["KEEL_PICTURES"] else { return }
        try user.takesPicture(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @Test("Reset Keel: the account is gone when the lock screen goes, and Reconnect Now brings it back")
    func resetKeel() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            try await user.click("Filled")
            #expect(await user.nowSees(.kind(PortfolioTableView.self)))
            await user.press("l", .command)
            #expect(await user.nowSees("Forgot PIN?"))
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees("Reset Keel?"))
            await user.type("RESET")
            try await user.click("Reset Keel")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            try picture("after-reset", of: user)
            #expect(!user.store.connectionState.isConnected)
            #expect(await user.nowMisses(.row("NVDA", in: PortfolioTableView.self)))
            #expect(!user.sees("DU0000000"))
            // Nobody knows the account now: neither paper nor live.
            #expect(!user.sees("LIVE") && !user.sees("PAPER"))
            try await user.click("Filled")
            await user.settle()
            try picture("after-reset-filled", of: user)
            #expect(user.controller.portfolioPageViewController.tableView.portfolioViewModel.filledTab.daySections.isEmpty)
            for page in ["Trade", "Charts", "Notifications", "Portfolio"] {
                try await user.click(.named(page))
                await user.settle()
                try picture("after-reset-\(page)", of: user)
            }

            try await user.click("Reconnect Now")
            #expect(await user.waits { user.store.connectionState.isConnected })
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            try picture("reconnected", of: user)
            #expect(await user.nowMisses("Reconnect Now"))
            #expect(user.sees("PAPER"))
        }
    }

    @Test("A Keychain that does not answer: the reason, no way in with a PIN, and Try Again")
    func keychainDoesNotAnswer() async throws {
        let secrets = InMemorySecretStore()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-using")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: root), secretStore: secrets, biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")
        let keychain = RefusingSecretStore(.everything, over: secrets)
        try await AppUser.opensKeel(secrets: keychain) { user in
            #expect(user.store.isLocked)
            #expect(await user.nowSees("The Keychain does not answer. Keel stays locked."))
            try picture("keychain", of: user)
            await user.type("123456")
            #expect(user.store.isLocked)
            try await user.click("Try Again")
            await user.settle()
            #expect(user.sees("Try Again"))
            // The reset cannot take the PIN away either, and says so.
            try await user.click("Forgot PIN?")
            await user.type("RESET")
            try await user.click("Reset Keel")
            #expect(await user.nowSees("The Keychain does not answer. Nothing was reset."))
            #expect(user.store.isLocked && user.store.connectionState.isConnected)

            keychain.refuse([])
            // By keyboard: the stock, then Try Again.
            await user.press(.tab)
            await user.press(.tab)
            await user.press(.return)
            #expect(await user.nowSees("Unlock with Touch ID"))
            #expect(await user.nowSees("Enter 6-character PIN"))
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
        }
    }

    @Test("The app opens its window, locked, although the Keychain gives nothing")
    func appOpensLocked() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-delegate")
        defer { try? FileManager.default.removeItem(at: root) }
        let silent = SystemEffects.silent()
        let app = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            customClock: TestClock(),
            customEffects: SystemEffects(
                sound: silent.sound,
                notifier: silent.notifier,
                pasteboard: silent.pasteboard,
                secretStore: RefusingSecretStore(.everything),
                biometricAuth: silent.biometricAuth
            ),
            isolateSampleDay: true
        )
        await app.bootstrapWorkspace()
        #expect(app.mainWindowController != nil)
        #expect(app.store?.isLocked == true)
        #expect(app.store?.lockState?.isKeychainSilent == true)
        _ = await app.performGracefulQuit()
    }

    @Test("A wrong PIN stays wrong while the Keychain takes nothing")
    func wrongPINWithoutKeychain() async throws {
        let keychain = RefusingSecretStore()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-using")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: root), secretStore: keychain, biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")
        try await AppUser.opensKeel(secrets: keychain) { user in
            keychain.refuse([.writing, .removing])
            await user.type("000000")
            await user.settle()
            #expect(user.store.isLocked)
            #expect(user.sees("Incorrect PIN"))
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
        }
    }
}

/// What an earlier day did (`PLAN.md` `A36`).
@Suite("Using the app: fills of earlier days")
@MainActor
struct UsingTheRecordTests {
    @Test("Replay This Moment on a fill of Monday opens Monday, whatever day it was called today on")
    func replayOfMonday() async throws {
        try await AppUser.opensKeel { user in
            let moment = TradeDate(year: 2026, month: 11, day: 30).easternDate(hour: 10, minute: 15)
            _ = try await user.store.orderLedger.recordExecutions([try OrderExecution(
                id: "a36.1", execId: "a36.0001.01", orderId: 7, accountId: "DU0000000", contract: try Contract.stock("DIS"),
                side: .buy, quantity: 100, price: 112, venue: "NYSE", timestamp: moment, tradeDayOffset: 0, source: .recordedByKeel
            )])
            user.store.portfolioState.fillRange = .all
            try await user.click("Orders 4")
            try await user.click("Filled")
            try await user.rightClick(.row("DIS", in: PortfolioTableView.self))
            try await user.click(.row("Replay This Moment"))
            #expect(await user.waits { user.store.replayEngine.state.isReplaying })
            #expect(user.store.replayEngine.moment.tradeDate == TradeDate(year: 2026, month: 11, day: 30))
            #expect(user.store.replayEngine.moment.relativeMinuteET == 615)
        }
    }
}
