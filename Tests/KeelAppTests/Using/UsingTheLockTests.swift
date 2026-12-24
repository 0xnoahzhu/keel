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

    @Test("Reset Keel: the account is gone when the lock screen goes, and Connect brings it back")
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
            #expect(!user.sees("DU\u{2022}\u{2022}\u{2022}0000"))
            // Nobody knows the account now: neither paper nor live.
            #expect(!user.sees("LIVE") && !user.sees("PAPER") && !user.sees("DEMO"))
            try await user.click("Filled")
            await user.settle()
            try picture("after-reset-filled", of: user)
            #expect(user.controller.portfolioPageViewController.tableView.portfolioViewModel.filledTab.daySections.isEmpty)
            for page in ["Trade", "Charts", "Notifications", "Portfolio"] {
                try await user.chooses("View", page)
                await user.settle()
                try picture("after-reset-\(page)", of: user)
            }

            try await user.click("Connect")
            #expect(await user.waits { user.store.connectionState.isConnected })
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            try picture("reconnected", of: user)
            #expect(await user.nowMisses("Connect"))
            #expect(user.sees("DEMO"))
        }
    }

    @Test("A PIN file that cannot be read: the reason, no way in with a PIN, and Try Again")
    func unreadablePINFile() async throws {
        let secrets = InMemorySecretStore()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-using")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: root), secretStore: secrets, biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")
        let files = RefusingSecretStore(.everything, over: secrets)
        try await AppUser.opensKeel(secrets: files) { user in
            #expect(user.store.isLocked)
            #expect(await user.nowSees("Keel cannot read its PIN file. Keel stays locked."))
            try picture("unreadable", of: user)
            await user.type("123456")
            #expect(user.store.isLocked)
            try await user.click("Try Again")
            await user.settle()
            #expect(user.sees("Try Again"))
            // The reset cannot take the PIN away either, and says so.
            try await user.click("Forgot PIN?")
            await user.type("RESET")
            try await user.click("Reset Keel")
            #expect(await user.nowSees("Keel cannot delete its PIN file. Nothing was reset."))
            #expect(user.store.isLocked && user.store.connectionState.isConnected)

            files.refuse([])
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

    @Test("N88: on the lock screen a new candle begins every fifteen minutes")
    func candlesGoOn() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            #expect(await user.nowSees("Enter 6-character PIN"))
            let contract = try #require(user.store.equityOrIndexContract(forSymbol: user.controller.lockScreenCoverView.viewModel.symbol))
            let key = MarketBarSeriesKey(contract: contract, interval: .minute15, extendedHours: true, isLive: true)
            @MainActor func newest() -> Int? {
                (user.store.market.bars(key).value?.last?.timestamp).map { EasternWallTime(date: $0).minuteOfDay }
            }
            #expect(await user.waits { newest() == 13 * 60 + 45 })
            await user.waits(.seconds(24 * 60))
            #expect(await user.waits { newest() == 14 * 60 + 15 }, "\(newest() ?? 0)")
        }
    }

    @Test("A47 point 7: Undo and Redo work in the field of Reset Keel, although the menus are empty while Keel is locked")
    func undoInResetField() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees(.kind(ResetKeelDialog.self)))
            await user.type("RES")
            #expect(user.keyboardOwner.text == "RES")
            var steps = 0
            while user.keyboardOwner.text != "", steps < 3 {
                await user.press("z", .command)
                steps += 1
            }
            #expect(user.keyboardOwner.text == "", "after \(steps) times Undo")
            for _ in 0..<steps { await user.press("z", [.command, .shift]) }
            #expect(user.keyboardOwner.text == "RES")
            #expect(user.store.isLocked)
        }
    }

    @Test("The app opens its window, locked, although the PIN file cannot be read")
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
        #expect(app.store?.lockState?.isPINUnreadable == true)
        _ = await app.performGracefulQuit()
    }

    @Test("A wrong PIN stays wrong while nothing can be written")
    func wrongPINWithoutWriting() async throws {
        let files = RefusingSecretStore()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-using")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: root), secretStore: files, biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")
        try await AppUser.opensKeel(secrets: files) { user in
            files.refuse([.writing, .removing])
            await user.type("000000")
            await user.settle()
            #expect(user.store.isLocked)
            #expect(user.sees("Incorrect PIN"))
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
        }
    }
}
