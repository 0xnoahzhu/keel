import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

@Suite("KeelCore A176 — PostPinKeyGuard & Store Unlock Paths")
@MainActor
struct PostPinKeyGuardCoreA176Tests {

    private func info(
        keyCode: UInt16 = 11,
        at timestamp: TimeInterval,
        isRepeat: Bool = false,
        isCommandQAlone: Bool = false
    ) -> PostPinKeyGuard.KeyEventInfo {
        PostPinKeyGuard.KeyEventInfo(
            keyCode: keyCode,
            timestamp: timestamp,
            isRepeat: isRepeat,
            isCommandQAlone: isCommandQAlone
        )
    }

    @Test("Guard swallows until 0.3 s rest (0.29 no, 0.31 yes) and caps at 1.0 s by event time, never by processing time")
    func timingRestAndCapByEventTime() throws {
        let clock = TestClock()
        let logDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a176-core-timing")
        defer { try? FileManager.default.removeItem(at: logDir) }
        let writer = LogWriter(rootDirectory: logDir, limits: LogLimits(longestWait: .seconds(60)))

        let guardObj = PostPinKeyGuard(clock: clock, log: writer.log, eventClockNow: { clock.uptime })
        let t0 = clock.uptime

        // Never locked -> passes immediately.
        #expect(!guardObj.shouldSwallow(info(at: t0)))

        // Arm on PIN unlock.
        guardObj.arm()
        #expect(guardObj.isArmed)
        #expect(clock.pendingSleeperCount == 0, "Guard must not register any timer on clock")

        // 0.29 s -> swallowed; 0.58 s -> swallowed; 0.89 s (0.31 s after 0.58) -> passes!
        guardObj.noteKeyDown(keyCode: 11)
        #expect(guardObj.shouldSwallow(info(keyCode: 11, at: t0 + 0.29)))
        guardObj.noteKeyUp(keyCode: 11, timestamp: t0 + 0.29)

        guardObj.noteKeyDown(keyCode: 11)
        #expect(guardObj.shouldSwallow(info(keyCode: 11, at: t0 + 0.58)))
        guardObj.noteKeyUp(keyCode: 11, timestamp: t0 + 0.58)

        guardObj.noteKeyDown(keyCode: 11)
        #expect(!guardObj.shouldSwallow(info(keyCode: 11, at: t0 + 0.89)))
        guardObj.noteKeyUp(keyCode: 11, timestamp: t0 + 0.89)
        #expect(!guardObj.isArmed)

        // Continuous typing without pause: capped at 1.00 s.
        clock.advance(by: .seconds(5))
        let t1 = clock.uptime
        guardObj.arm()
        for ms in [150, 300, 450, 600, 750, 900, 990] {
            let ts = t1 + Double(ms) / 1_000.0
            guardObj.noteKeyDown(keyCode: 1)
            #expect(guardObj.shouldSwallow(info(keyCode: 1, at: ts)))
            guardObj.noteKeyUp(keyCode: 1, timestamp: ts)
        }
        guardObj.noteKeyDown(keyCode: 1)
        #expect(!guardObj.shouldSwallow(info(keyCode: 1, at: t1 + 1.00)))
        guardObj.noteKeyUp(keyCode: 1, timestamp: t1 + 1.00)

        // Event timestamp vs processing time: clock stalls 0.50 s before delivering key at t2 + 0.10.
        clock.advance(by: .seconds(5))
        let t2 = clock.uptime
        guardObj.arm()
        clock.advance(by: .milliseconds(500))
        guardObj.noteKeyDown(keyCode: 2)
        #expect(guardObj.shouldSwallow(info(keyCode: 2, at: t2 + 0.10)))
        guardObj.noteKeyUp(keyCode: 2, timestamp: t2 + 0.10)
        // Next event at t2 + 0.41 is 0.31 s after t2 + 0.10 -> allowed!
        guardObj.noteKeyDown(keyCode: 2)
        #expect(!guardObj.shouldSwallow(info(keyCode: 2, at: t2 + 0.41)))
        guardObj.noteKeyUp(keyCode: 2, timestamp: t2 + 0.41)

        writer.writeWhatWaits()
        writer.end(why: "test")
        let lines = LogReader(rootDirectory: logDir).lines(run: writer.run)
            .filter { $0.kind == .app && $0.event == "unlock-keys-dropped" }
        #expect(lines.map { $0["count"]?.integer } == [2, 7, 1])
    }

    @Test("Held key from before unlock stays blocked past 1 s, repeats do not extend rest, Command-Q always works")
    func heldKeyAndCommandQ() throws {
        let clock = TestClock()
        let guardObj = PostPinKeyGuard(clock: clock, log: .silent, eventClockNow: { clock.uptime })

        // Key 11 pressed BEFORE unlock and stays held.
        guardObj.noteKeyDown(keyCode: 11)
        let t0 = clock.uptime
        guardObj.arm()

        // Command-Q alone always passes even immediately at t0.
        #expect(!guardObj.shouldSwallow(info(keyCode: 12, at: t0, isCommandQAlone: true)))

        // Repeats of key 11 at 0.10, 0.20, 0.25 are swallowed and do not extend rest.
        for ms in [100, 200, 250] {
            let ts = t0 + Double(ms) / 1_000.0
            #expect(guardObj.shouldSwallow(info(keyCode: 11, at: ts, isRepeat: true)))
        }

        // Another key at 0.31 s works immediately because repeats did not count as new presses.
        guardObj.noteKeyDown(keyCode: 19)
        #expect(!guardObj.shouldSwallow(info(keyCode: 19, at: t0 + 0.31)))
        guardObj.noteKeyUp(keyCode: 19, timestamp: t0 + 0.31)

        // Key 11 STILL blocked at 1.0 s, 2.0 s, 3.0 s until released.
        for sec in [1.0, 2.0, 3.0] {
            #expect(guardObj.shouldSwallow(info(keyCode: 11, at: t0 + sec, isRepeat: true)))
        }

        // Release key 11, then press fresh -> works!
        guardObj.noteKeyUp(keyCode: 11, timestamp: t0 + 3.05)
        #expect(!guardObj.isArmed)
        guardObj.noteKeyDown(keyCode: 11)
        #expect(!guardObj.shouldSwallow(info(keyCode: 11, at: t0 + 3.10)))

        // Lost keyUp: key 11 held from before unlock, repeats blocked for 3 s, NO keyUp arrives,
        // yet a fresh non-repeat press at 3.10 s proves it was released and works at once (and its repeats work too).
        clock.advance(by: .seconds(5))
        let t1 = clock.uptime
        guardObj.noteKeyDown(keyCode: 11)
        guardObj.arm()
        #expect(guardObj.wouldSwallow(info(keyCode: 11, at: t1 + 0.10, isRepeat: true)))
        #expect(guardObj.shouldSwallow(info(keyCode: 11, at: t1 + 0.10, isRepeat: true)))
        #expect(guardObj.shouldSwallow(info(keyCode: 11, at: t1 + 3.00, isRepeat: true)))
        #expect(!guardObj.wouldSwallow(info(keyCode: 11, at: t1 + 3.10, isRepeat: false)))
        #expect(!guardObj.shouldSwallow(info(keyCode: 11, at: t1 + 3.10, isRepeat: false)))
        #expect(!guardObj.shouldSwallow(info(keyCode: 11, at: t1 + 3.20, isRepeat: true)))
    }

    @Test("KeelStore arms guard ONLY on PIN unlock, never on Touch ID, Reset Keel, or wrong PIN; re-lock disarms")
    func storeUnlockPathsOnlyArmForPIN() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            initialPIN: "123456"
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()

        // Starts unlocked (never locked) -> guard is NOT armed.
        #expect(!store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed)

        // 1. Lock -> unlock by Touch ID -> guard stays disarmed.
        #expect(await store.lockWorkspace())
        #expect(store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed)
        let bio = try #require(store.effects.biometricAuth as? MockBiometricAuth)
        bio.setAvailable(true)
        bio.setDefaultResult(.authenticated)
        #expect(await store.unlockWithTouchID())
        #expect(!store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed, "Touch ID unlock must not arm post-PIN guard")

        // 2. Lock -> unlock by PIN via handleKeyEvent -> guard IS armed!
        #expect(await store.lockWorkspace())
        #expect(store.isLocked)
        for ch in "123456" {
            _ = await store.handleKeyEvent(KeyInputEvent(key: .character(String(ch))))
        }
        #expect(!store.isLocked)
        #expect(store.postPinKeyGuard.isArmed, "PIN unlock via handleKeyEvent must arm post-PIN guard")

        // Re-locking immediately disarms the guard.
        #expect(await store.lockWorkspace())
        #expect(store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed, "Re-locking must disarm post-PIN guard")

        // 3. Unlock by PIN via enterLockPINText -> guard IS armed!
        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)
        #expect(store.postPinKeyGuard.isArmed, "PIN unlock via enterLockPINText must arm post-PIN guard")

        // 4. Lock -> Touch ID via Return on focused Touch ID control -> guard stays disarmed.
        #expect(await store.lockWorkspace())
        // Tab from PIN cells -> Stock Picker -> Touch ID.
        _ = await store.handleKeyEvent(KeyInputEvent(key: .tab))
        _ = await store.handleKeyEvent(KeyInputEvent(key: .tab))
        #expect(store.lockState?.focusedControl == .touchID)
        _ = await store.handleKeyEvent(KeyInputEvent(key: .return))
        #expect(!store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed, "Keyboard-activated Touch ID must not arm post-PIN guard")

        // 5. Lock -> Forgot PIN? -> Reset Keel -> ends in unlock, guard stays disarmed.
        #expect(await store.lockWorkspace())
        _ = await store.updateLock { try await $0.openResetDialog() }
        _ = await store.updateLock { try await $0.updateResetConfirmationText("RESET") }
        #expect(await store.resetKeelFromLock())
        #expect(!store.isLocked)
        #expect(!store.postPinKeyGuard.isArmed, "Reset Keel unlock must not arm post-PIN guard")

        await store.shutdown()
    }
}
