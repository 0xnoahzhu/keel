import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("KeelStorage T08 — Lock State, PIN Security, Lockout, Reset Keel, and Lock Symbol List")
struct LockAndPinTests {

    // MARK: - Helpers

    /// Fast PBKDF2 iteration floor (`10_000`) keeping unit tests brisk while exercising real salted PBKDF2-HMAC-SHA256.
    private let testHasher = PBKDF2PinHasher(iterations: PBKDF2PinHasher.minimumIterations)

    private func makeIsolatedDiskStore(function: String = #function) throws -> (DiskStore, URL) {
        let sanitized = function.filter { $0.isLetter || $0.isNumber }
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t08-\(sanitized)")
        let store = try DiskStore(rootDirectory: rootURL)
        return (store, rootURL)
    }

    private func cleanupTempRoot(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func hexData(_ hex: String) -> Data {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            if let byte = UInt8(hex[index..<next], radix: 16) {
                bytes.append(byte)
            }
            index = next
        }
        return Data(bytes)
    }

    // MARK: - 1. Salted PBKDF2 Hashing, RFC Vector, SecretStore Isolation, & Change PIN

    @Test("Salted PBKDF2-HMAC-SHA256 matches RFC 7914 vector, salts uniquely, never stores plaintext PIN, and validates Change PIN")
    func saltedPBKDF2VerificationAndChangePinLifecycle() async throws {
        // 1. Published RFC 7914 §11 PBKDF2-HMAC-SHA256 test vectors ("passwd", "salt", c=1 and c=80_000, dkLen=32).
        let rfcC1 = try PBKDF2PinHasher.derivePBKDF2SHA256(
            password: Data("passwd".utf8),
            salt: Data("salt".utf8),
            iterations: 1,
            keyByteCount: 32
        )
        #expect(rfcC1 == hexData("55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"))

        let rfcC80k = try PBKDF2PinHasher.derivePBKDF2SHA256(
            password: Data("Password".utf8),
            salt: Data("NaCl".utf8),
            iterations: 80_000,
            keyByteCount: 32
        )
        #expect(rfcC80k == hexData("4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56"))

        // 2. Letters, digits, and printable symbols are valid; spaces, newlines, and non-6 lengths are rejected.
        let recordA = try testHasher.hashPin("K3#p!9", at: TestClock.canonicalNow)
        let recordB = try testHasher.hashPin("K3#p!9", at: TestClock.canonicalNow)
        #expect(recordA.salt.count == 32)
        #expect(recordA.derivedKey.count == 32)
        #expect(recordA.salt != recordB.salt)
        #expect(recordA.derivedKey != recordB.derivedKey)
        #expect(PBKDF2PinHasher.verifyPin("K3#p!9", against: recordA))
        #expect(PBKDF2PinHasher.verifyPin("K3#p!9", against: recordB))
        #expect(!PBKDF2PinHasher.verifyPin("k3#p!9", against: recordA))
        #expect(!PBKDF2PinHasher.verifyPin("123456", against: recordA))

        #expect(throws: PinFormatIssue.spacesNotAllowed) {
            try PBKDF2PinHasher.validatePin("12 456")
        }
        #expect(throws: PinFormatIssue.controlCharactersNotAllowed) {
            try PBKDF2PinHasher.validatePin("12\n456")
        }
        #expect(throws: PinFormatIssue.invalidLength(expected: 6, actual: 5)) {
            try PBKDF2PinHasher.validatePin("12345")
        }
        #expect(throws: PinFormatIssue.invalidLength(expected: 6, actual: 7)) {
            try PBKDF2PinHasher.validatePin("1234567")
        }

        // 3. SecretStore stores only salted PBKDF2 record (never plaintext) and supports Change PIN while unlocked.
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
        let clock = TestClock()
        let undoStack = UndoStack()
        let settingsStore = SettingsStore(diskStore: diskStore, undoStack: undoStack)
        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            settingsStore: settingsStore,
            undoStack: undoStack,
            pinHasher: testHasher
        )

        let freshState = try await lockManager.load()
        #expect(!freshState.hasPIN)
        #expect(!freshState.isLocked)

        _ = try await lockManager.setInitialPIN("Ab9$xZ", confirmation: "Ab9$xZ")
        let rawStoredPinData = try #require(try secretStore.readData(forKey: SecretStoreKeys.pinRecord))
        let rawStoredString = String(decoding: rawStoredPinData, as: UTF8.self)
        #expect(!rawStoredString.contains("Ab9$xZ"))

        // Cannot call setInitialPIN again once configured, nor changePIN with wrong current PIN or mismatched confirmation.
        await #expect(throws: StorageError.self) {
            _ = try await lockManager.setInitialPIN("123456")
        }
        await #expect(throws: StorageError.self) {
            _ = try await lockManager.changePIN(currentPIN: "000000", newPIN: "123456", confirmNewPIN: "123456")
        }
        await #expect(throws: StorageError.self) {
            _ = try await lockManager.changePIN(currentPIN: "Ab9$xZ", newPIN: "123456", confirmNewPIN: "123459")
        }

        // Cannot change PIN while locked.
        #expect(try await lockManager.lock())
        await #expect(throws: StorageError.self) {
            _ = try await lockManager.changePIN(currentPIN: "Ab9$xZ", newPIN: "123456", confirmNewPIN: "123456")
        }

        // Unlock with original PIN, then change PIN to "123456"; verify non-undoable settings note ("PIN cannot be recovered").
        let unlocked = try await lockManager.enterText("Ab9$xZ")
        #expect(!unlocked.isLocked)
        _ = try await lockManager.changePIN(currentPIN: "Ab9$xZ", newPIN: "123456", confirmNewPIN: "123456")
        #expect(await undoStack.note(for: .settings)?.text == "PIN changed.")
        #expect(await undoStack.canUndo == false)

        // Old PIN no longer unlocks; new PIN unlocks on 6th character.
        #expect(try await lockManager.lock())
        let failedOld = try await lockManager.enterText("Ab9$xZ")
        #expect(failedOld.isLocked)
        #expect(failedOld.message == .incorrectPIN)
        let openedNew = try await lockManager.enterText("123456")
        #expect(!openedNew.isLocked)
    }

    // MARK: - 2. 6th-Char Auto-Submit, Space Rejection, Caps Lock, BiometricAuth, & Message Priority

    @Test("6th-character auto-submit unlocks without Return, rejects spaces, tracks Caps Lock, mocks Touch ID, and enforces message priority")
    func sixthCharacterAutoSubmitTouchIDAndMessagePriority() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth(isAvailable: true, defaultResult: .failed(reason: "No match"))
        let clock = TestClock()
        let settingsStore = SettingsStore(diskStore: diskStore)
        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            settingsStore: settingsStore,
            pinHasher: testHasher
        )

        _ = try await lockManager.load()
        _ = try await lockManager.setInitialPIN("123456", lockImmediately: true)

        // Verify canonical clock display (two-digit hour "01:52 PM", "Friday, December 4", LOCK-SPEC.md §2).
        var st = try await lockManager.state()
        #expect(st.isLocked)
        #expect(st.clockDisplay.twoDigitHour == "01")
        #expect(st.clockDisplay.twoDigitMinute == "52")
        #expect(st.clockDisplay.period == "PM")
        #expect(st.clockDisplay.dateText == "Friday, December 4")
        #expect(st.message == .prompt)
        #expect(st.messageText == "Enter 6-character PIN")
        #expect(st.hidesUnderlyingAccessibilityTree)
        #expect(st.swallowsWorkspaceShortcuts)
        // Touch ID must never fire automatically on lock or launch (`LOCK-SPEC.md` §3).
        #expect(biometric.authenticateCallCount == 0)

        // Priority level 5: explicit Touch ID failure -> "Touch ID did not unlock Keel. Enter your PIN."
        let bioAttempt1 = try await lockManager.requestTouchIDUnlock()
        #expect(!bioAttempt1)
        #expect(biometric.authenticateCallCount == 1)
        st = try await lockManager.state()
        #expect(st.message == .biometricFailed)
        #expect(st.messageText == "Touch ID did not unlock Keel. Enter your PIN.")

        // Typing 3 characters fills cells 0..2, puts cursor on cell 3, and clears biometric failure back to default prompt.
        st = try await lockManager.enterText("123")
        #expect(st.typedPinCount == 3)
        #expect(st.cells.map(\.isFilled) == [true, true, true, false, false, false])
        #expect(st.cells.map(\.hasCursor) == [false, false, false, true, false, false])
        #expect(st.message == .prompt)

        // Priority level 4: typing a space leaves the 3 typed characters intact and displays "Spaces can’t be used".
        let spaceOutcome = try await lockManager.handleKey(LockKeyEvent(key: .space))
        #expect(spaceOutcome == .swallowed)
        st = try await lockManager.state()
        #expect(st.typedPinCount == 3)
        #expect(st.message == .spacesNotAllowed)
        #expect(st.messageText == "Spaces can\u{2019}t be used")

        // Priority level 3: turning Caps Lock ON outranks "Spaces can’t be used" (`LOCK-SPEC.md` §4).
        st = try await lockManager.setCapsLock(true)
        #expect(st.isCapsLockOn)
        #expect(st.message == .capsLockOn)
        #expect(st.messageText == "Caps Lock is on")

        // Priority level 2: submitting a wrong 6-char PIN while Caps Lock is ON outranks "Caps Lock is on", shakes, and clears cells.
        st = try await lockManager.enterText("000")
        #expect(st.isLocked)
        #expect(st.typedPinCount == 0)
        #expect(st.isShaking)
        #expect(st.failedAttempts == 1)
        #expect(st.message == .incorrectPIN)
        #expect(st.messageText == "Incorrect PIN")

        // Typing 1 character clears "Incorrect PIN" and reveals the still-active "Caps Lock is on" warning; Backspace removes it.
        st = try await lockManager.enterCharacter("9")
        #expect(st.typedPinCount == 1)
        #expect(!st.isShaking)
        #expect(st.message == .capsLockOn)
        st = try await lockManager.deleteBackward(capsLock: false)
        #expect(st.typedPinCount == 0)
        #expect(st.message == .prompt)

        // Workspace shortcuts (e.g. ⌘K, ⌘1) are swallowed while locked (`LOCK-SPEC.md` §6).
        let cmdK = try await lockManager.handleKey(LockKeyEvent(key: .character("k"), isCommand: true))
        #expect(cmdK == .swallowed)
        #expect(try await lockManager.state().typedPinCount == 0)

        // 6th character of "123456" auto-submits and unlocks immediately without pressing Return!
        for digit in ["1", "2", "3", "4", "5"] as [Character] {
            let stepOutcome = try await lockManager.handleKey(LockKeyEvent(key: .character(digit)))
            #expect(stepOutcome == .swallowed)
            #expect(try await lockManager.state().isLocked)
        }
        let sixthOutcome = try await lockManager.handleKey(LockKeyEvent(key: .character("6")))
        #expect(sixthOutcome == .unlocked)
        st = try await lockManager.state()
        #expect(!st.isLocked)
        #expect(st.failedAttempts == 0)

        // When Settings › Unlock with is `.pinOnly`, Touch ID button is hidden and Touch ID requests are refused without calling BiometricAuth.
        _ = try await settingsStore.setUnlockMethod(.pinOnly)
        #expect(try await lockManager.lock())
        st = try await lockManager.state()
        #expect(!st.showTouchIDButton)
        #expect(!st.isTouchIDEnabled)
        let prevBioCalls = biometric.authenticateCallCount
        #expect(try await lockManager.requestTouchIDUnlock() == false)
        #expect(biometric.authenticateCallCount == prevBioCalls)

        // Switch back to `.touchIDOrPIN`, Tab to `.touchID`, and press Space to unlock via mocked Touch ID.
        _ = try await lockManager.enterText("123456")
        _ = try await settingsStore.setUnlockMethod(.touchIDOrPIN)
        biometric.setDefaultResult(.authenticated)
        #expect(try await lockManager.lock())
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab)) // .stockPicker
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab)) // .touchID
        #expect(try await lockManager.state().focusedControl == .touchID)
        let touchKeyOutcome = try await lockManager.handleKey(LockKeyEvent(key: .space))
        #expect(touchKeyOutcome == .unlocked)
        #expect(try await lockManager.state().isLocked == false)
    }

    // MARK: - 3. 5-Attempt Exponential Lockout (30 s -> 60 s .. 15 m) Surviving Reload

    @Test("5 wrong PINs trigger 30 s -> 60 s -> 120 s -> 240 s -> 480 s -> 15 m exponential lockout surviving app reload")
    func fiveAttemptExponentialLockoutSurvivesReload() async throws {
        // Pure curve check first.
        #expect((0...4).map(LockManager.lockoutDurationSeconds(forFailedAttempts:)) == [0, 0, 0, 0, 0])
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 5) == 30)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 6) == 60)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 7) == 120)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 8) == 240)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 9) == 480)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 10) == 900)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 11) == 900)
        #expect(LockManager.lockoutDurationSeconds(forFailedAttempts: 500) == 900)

        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth(isAvailable: true, defaultResult: .authenticated)
        let clock = TestClock()

        let manager1 = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            pinHasher: testHasher
        )
        _ = try await manager1.load()
        _ = try await manager1.setInitialPIN("123456", lockImmediately: true)
        _ = try await manager1.setCapsLock(true)

        // First 4 wrong attempts: no lockout yet.
        for attempt in 1...4 {
            let st = try await manager1.enterText("000000")
            #expect(st.failedAttempts == attempt)
            #expect(!st.isLockedOut)
            #expect(st.remainingLockoutSeconds == 0)
            #expect(st.message == .incorrectPIN)
        }

        // 5th wrong attempt: 30 s lockout (outranks both "Incorrect PIN" and "Caps Lock is on").
        let after5 = try await manager1.enterText("000000")
        #expect(after5.failedAttempts == 5)
        #expect(after5.isLockedOut)
        #expect(after5.remainingLockoutSeconds == 30)
        #expect(after5.areCellsInert)
        #expect(!after5.isTouchIDEnabled)
        #expect(after5.messageText == "Too many attempts. Try again in 0:30")

        // Correct PIN and Touch ID are both inert while locked out.
        let blockedPin = try await manager1.enterText("123456")
        #expect(blockedPin.isLocked)
        #expect(blockedPin.typedPinCount == 0)
        #expect(try await manager1.requestTouchIDUnlock() == false)
        #expect(biometric.authenticateCallCount == 0)

        // Advance 11 s, then simulate quitting and relaunching Keel with a fresh LockManager over the persisted stores!
        clock.advance(seconds: 11)
        let reloadedManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            pinHasher: testHasher
        )
        let reloadedMidLockout = try await reloadedManager.load()
        #expect(reloadedMidLockout.isLocked)
        #expect(reloadedMidLockout.lockReason == .launch)
        #expect(reloadedMidLockout.failedAttempts == 5)
        #expect(reloadedMidLockout.remainingLockoutSeconds == 19)
        #expect(reloadedMidLockout.messageText == "Too many attempts. Try again in 0:19")

        // Advance remaining 19 s: lockout wait clears back to prompt, while failedAttempts == 5 remains persisted!
        clock.advance(seconds: 19)
        let afterFirstWait = try await reloadedManager.state()
        #expect(!afterFirstWait.isLockedOut)
        #expect(afterFirstWait.remainingLockoutSeconds == 0)
        #expect(afterFirstWait.failedAttempts == 5)
        #expect(afterFirstWait.message == .prompt)

        // Verify doubling steps 6..11 (60 s -> 120 s -> 240 s -> 480 s -> 900 s -> 900 s cap), including reload after wait expiry!
        let expectedSteps: [(attempt: Int, seconds: Int, formatted: String)] = [
            (6, 60, "Too many attempts. Try again in 1:00"),
            (7, 120, "Too many attempts. Try again in 2:00"),
            (8, 240, "Too many attempts. Try again in 4:00"),
            (9, 480, "Too many attempts. Try again in 8:00"),
            (10, 900, "Too many attempts. Try again in 15:00"),
            (11, 900, "Too many attempts. Try again in 15:00")
        ]

        var activeManager = reloadedManager
        for step in expectedSteps {
            let st = try await activeManager.enterText("000000")
            #expect(st.failedAttempts == step.attempt)
            #expect(st.remainingLockoutSeconds == step.seconds)
            #expect(st.messageText == step.formatted)

            clock.advance(seconds: Double(step.seconds))
            // Relaunch after the 120 s wait to verify failedAttempts persists even after lockout timer expires.
            if step.attempt == 7 {
                activeManager = LockManager(
                    diskStore: diskStore,
                    secretStore: secretStore,
                    biometricAuth: biometric,
                    clock: clock,
                    pinHasher: testHasher
                )
                let postExpiryReload = try await activeManager.load()
                #expect(!postExpiryReload.isLockedOut)
                #expect(postExpiryReload.failedAttempts == 7)
            }
        }

        // Entering the valid PIN after the 15-minute lockout clears failedAttempts and wipes the lockout key from SecretStore.
        let unlocked = try await activeManager.enterText("123456")
        #expect(!unlocked.isLocked)
        #expect(unlocked.failedAttempts == 0)
        #expect(!secretStore.containsValue(forKey: SecretStoreKeys.lockoutRecord))
    }

    // MARK: - 4. Stock Picker, Letter-Jump, & Digit Pass-Through During Lockout

    @Test("Lock screen stock picker, letter-jump cycling, and digit pass-through work cleanly during and after lockout")
    func stockPickerLetterJumpAndDigitPassThroughDuringLockout() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
        let clock = TestClock()
        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            pinHasher: testHasher
        )
        _ = try await lockManager.load()
        _ = try await lockManager.setInitialPIN("123456", lockImmediately: true)

        // Trigger 5-attempt 30 s lockout.
        for _ in 1...5 {
            _ = try await lockManager.enterText("999999")
        }
        var st = try await lockManager.state()
        #expect(st.isLockedOut)
        #expect(st.activeSymbol == "NVDA")

        // Tab ring during lockout omits Touch ID: [nil -> .stockPicker -> .forgotPIN -> nil].
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab))
        #expect(try await lockManager.state().focusedControl == .stockPicker)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab))
        #expect(try await lockManager.state().focusedControl == .forgotPIN)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab, isShift: true))
        #expect(try await lockManager.state().focusedControl == .stockPicker)

        // Press Space on focused picker to open the menu DURING lockout (`LOCK6-REVIEW.md` F8).
        _ = try await lockManager.handleKey(LockKeyEvent(key: .space))
        st = try await lockManager.state()
        #expect(st.isPickerMenuOpen)
        #expect(st.pickerItems.count == 11) // 9 built-in + AMD + SPY
        // Separator appears strictly on index 9 (first user symbol AMD).
        #expect(st.pickerItems.enumerated().filter { $0.element.hasSeparatorBefore }.map(\.offset) == [9])
        #expect(st.pickerItems[st.highlightedPickerIndex].symbol == "NVDA")

        // Letter-jump 'm' cycles META -> MSFT -> META without closing the menu (`LOCK-SYMBOLS.md` §2).
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("m")))
        st = try await lockManager.state()
        #expect(st.isPickerMenuOpen)
        #expect(st.pickerItems[st.highlightedPickerIndex].symbol == "META")

        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("m")))
        st = try await lockManager.state()
        #expect(st.pickerItems[st.highlightedPickerIndex].symbol == "MSFT")

        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("m")))
        st = try await lockManager.state()
        #expect(st.pickerItems[st.highlightedPickerIndex].symbol == "META")

        // From META (index 4), letter-jump 'a' scans forward and wraps: AMD (index 9) -> AAPL (0) -> AMZN (1) -> AVGO (2) -> AMD (9).
        var aMatches: [String] = []
        for _ in 1...5 {
            _ = try await lockManager.handleKey(LockKeyEvent(key: .character("a")))
            let cur = try await lockManager.state()
            aMatches.append(cur.pickerItems[cur.highlightedPickerIndex].symbol)
        }
        #expect(aMatches == ["AMD", "AAPL", "AMZN", "AVGO", "AMD"])

        // ArrowDown from AMD (index 9) -> SPY (index 10) -> wraps to AAPL (index 0); ArrowUp wraps back to SPY (index 10).
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowDown))
        #expect(try await lockManager.state().highlightedPickerIndex == 10)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowDown))
        #expect(try await lockManager.state().highlightedPickerIndex == 0)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowUp))
        #expect(try await lockManager.state().highlightedPickerIndex == 10)

        // Return chooses SPY while preserving the 30 s lockout!
        _ = try await lockManager.handleKey(LockKeyEvent(key: .enter))
        st = try await lockManager.state()
        #expect(!st.isPickerMenuOpen)
        #expect(st.activeSymbol == "SPY")
        #expect(st.isLockedOut)
        #expect(st.remainingLockoutSeconds == 30)

        // Reopen menu during lockout and type digit '1': closes menu, and lockout keeps PIN cells inert at 0 typed chars!
        _ = try await lockManager.openStockPickerMenu()
        #expect(try await lockManager.state().isPickerMenuOpen)
        let lockedOutDigit = try await lockManager.handleKey(LockKeyEvent(key: .character("1")))
        #expect(lockedOutDigit == .swallowed)
        st = try await lockManager.state()
        #expect(!st.isPickerMenuOpen)
        #expect(st.typedPinCount == 0)
        #expect(st.isLockedOut)

        // Advance past the 30 s lockout, open menu, and type digit '1': closes menu AND enters '1' directly into cell 0!
        clock.advance(seconds: 30)
        _ = try await lockManager.openStockPickerMenu()
        let firstDigitOutcome = try await lockManager.handleKey(LockKeyEvent(key: .character("1")))
        #expect(firstDigitOutcome == .swallowed)
        st = try await lockManager.state()
        #expect(!st.isPickerMenuOpen)
        #expect(st.typedPinCount == 1)

        // Remaining digits "23456" auto-submit and unlock, retaining chosen symbol "SPY".
        st = try await lockManager.enterText("23456")
        #expect(!st.isLocked)
        #expect(st.activeSymbol == "SPY")
    }

    // MARK: - 5. Launch, Idle, and Sleep Auto-Lock + Reset Keel (`Type RESET` Preserving `data/`)

    @Test("Launch/idle/sleep auto-lock and Reset Keel ('Type RESET') wiping config, caches, logs, and PIN while preserving data/")
    func autoLockAndResetKeelPreservesDataDirectory() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
        let clock = TestClock()
        let undoStack = UndoStack()
        let settingsStore = SettingsStore(diskStore: diskStore, undoStack: undoStack)
        let watchlistStore = WatchlistStore(diskStore: diskStore, undoStack: undoStack)
        let notificationStore = NotificationStore(diskStore: diskStore, undoStack: undoStack)
        let orderLedger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        let lockSymbolList = LockSymbolList(diskStore: diskStore, undoStack: undoStack)

        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            settingsStore: settingsStore,
            lockSymbolList: lockSymbolList,
            undoStack: undoStack,
            pinHasher: testHasher
        )

        // 1. Fresh launch with no PIN starts unlocked; configure PIN, 5-minute idle auto-lock, and dark theme.
        #expect(try await lockManager.load().isLocked == false)
        _ = try await lockManager.setInitialPIN("123456")
        _ = try await settingsStore.setAutoLockTimeout(.minutes5)
        _ = try await settingsStore.setTheme(.dark)

        // Idle auto-lock: 240 s + activity reset + 240 s stays unlocked; + 60 s (300 s idle) locks automatically!
        clock.advance(seconds: 240)
        #expect(try await lockManager.state().isLocked == false)
        try await lockManager.recordUserActivity()
        clock.advance(seconds: 240)
        #expect(try await lockManager.state().isLocked == false)
        clock.advance(seconds: 60)
        let idleLocked = try await lockManager.state()
        #expect(idleLocked.isLocked)
        #expect(idleLocked.lockReason == .idleTimeout)

        // Unlock, set `Never` idle timeout -> advancing 2 hours stays unlocked, while system sleep locks immediately!
        _ = try await lockManager.enterText("123456")
        _ = try await settingsStore.setAutoLockTimeout(.never)
        clock.advance(seconds: 7_200)
        #expect(try await lockManager.state().isLocked == false)
        #expect(try await lockManager.handleSystemWillSleep())
        #expect(try await lockManager.state().lockReason == .systemSleep)

        // Unlock and populate both `data/` (must survive Reset) and `config/` + `caches/` + `logs/` (must be wiped).
        _ = try await lockManager.enterText("123456")
        let customList = try await watchlistStore.createList(name: "Earnings Watch", symbols: ["NVDA", "TSM"])
        _ = try await lockSymbolList.addSymbol("brk.b")
        _ = try await notificationStore.append(
            NotificationItem(
                id: "n-reset-survive",
                timestamp: clock.now,
                kind: .priceAlert,
                symbol: "NVDA",
                title: "NVDA crossed above 185.00",
                body: "Last price 185.04."
            ),
            asOf: clock.now
        )
        let nvdaStock = try Contract.stock("NVDA", conId: 481_574, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        let sampleAlert = try AlertRule(
            id: "a-reset-survive",
            subject: .symbol(nvdaStock),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(185.0)]),
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            note: "",
            createdAt: clock.now
        )
        try await diskStore.saveAlerts([sampleAlert])
        _ = try await orderLedger.recordExecution(
            try OrderExecution(
                execId: "EX-T08-1",
                orderId: 601,
                accountId: "DU0000000",
                contract: nvdaStock,
                side: .buy,
                quantity: 100,
                price: 184.35,
                venue: "NASDAQ",
                timestamp: clock.now
            )
        )

        // Populate `caches/` and `logs/`.
        try await diskStore.cacheContract(nvdaStock, timeZoneId: "US/Eastern", at: clock.now)
        try await diskStore.cacheMarketRule(
            try PriceIncrementRule(ruleId: 26, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)]),
            at: clock.now
        )
        try await diskStore.cacheLockBars(
            symbol: "NVDA",
            bars: [Bar(timestamp: clock.now, open: 185.0, high: 185.2, low: 184.3, close: 184.35, volume: 12_000, interval: .minute15)],
            at: clock.now
        )
        try await diskStore.appendLogLine("Pre-reset diagnostic entry", at: clock.now)

        // Relaunch with PIN present -> launch auto-lock + trigger 5-attempt lockout, then open Forgot PIN? -> Reset Keel.
        let launchedLocked = try await lockManager.load()
        #expect(launchedLocked.isLocked)
        #expect(launchedLocked.lockReason == .launch)
        for _ in 1...5 {
            _ = try await lockManager.enterText("000000")
        }
        #expect(try await lockManager.state().isLockedOut)

        _ = try await lockManager.openResetDialog()
        #expect(try await lockManager.state().resetDialog.isOpen)
        #expect(try await lockManager.state().resetDialog.canConfirm == false)

        // Lowercase "reset" or partial "RESE" must NOT enable or trigger Reset Keel!
        _ = try await lockManager.updateResetConfirmationText("reset")
        #expect(try await lockManager.state().resetDialog.canConfirm == false)
        #expect(try await lockManager.confirmResetKeel() == false)
        #expect(FileManager.default.fileExists(atPath: diskStore.settingsFileURL.path(percentEncoded: false)))
        #expect(secretStore.containsValue(forKey: SecretStoreKeys.pinRecord))

        // Exact uppercase "RESET" wipes config/, caches/, logs/, and SecretStore while preserving all of data/!
        _ = try await lockManager.updateResetConfirmationText("RESET")
        #expect(try await lockManager.state().resetDialog.canConfirm)
        #expect(try await lockManager.confirmResetKeel())

        let postReset = try await lockManager.state()
        #expect(!postReset.isLocked)
        #expect(!postReset.hasPIN)
        #expect(postReset.failedAttempts == 0)
        #expect(!postReset.isLockedOut)
        #expect(!postReset.resetDialog.isOpen)
        #expect(!secretStore.containsValue(forKey: SecretStoreKeys.pinRecord))
        #expect(!secretStore.containsValue(forKey: SecretStoreKeys.lockoutRecord))

        // Wiped folders (`config/`, `caches/`, `logs/`) are gone and SettingsStore reverted to defaults.
        #expect(!FileManager.default.fileExists(atPath: diskStore.configDirectory.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: diskStore.cachesDirectory.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: diskStore.logsDirectory.path(percentEncoded: false)))
        #expect(try await diskStore.cachedLockBars(symbol: "NVDA") == nil)
        #expect(try await diskStore.allCachedContracts().isEmpty)
        #expect(try await diskStore.readLog().isEmpty)
        #expect(try await settingsStore.current().theme == .auto)
        #expect(try await settingsStore.current().launchPage == .portfolio)
        #expect(try await settingsStore.current().autoLockTimeout == .minutes15)

        // Preserved `data/` files (`watchlists.json`, `alerts.json`, `notifications.json`, `lock-symbols.json`, `ledger/`) remain intact!
        let survivingWatchlists = try await WatchlistStore(diskStore: diskStore).load()
        #expect(survivingWatchlists.lists.contains { $0.id == customList.id && $0.symbols == ["NVDA", "TSM"] })
        #expect(try await diskStore.loadAlerts()?.map(\.id) == ["a-reset-survive"])
        #expect(try await NotificationStore(diskStore: diskStore).load().map(\.id) == ["n-reset-survive"])
        let survivingLockSymbols = try await LockSymbolList(diskStore: diskStore).load()
        #expect(survivingLockSymbols.userSymbols.map(\.symbol) == ["AMD", "SPY", "BRK B"])
        let survivingFills = try await OrderLedger(diskStore: diskStore, accountId: "DU0000000")
            .allExecutions(currentTradeDate: .canonicalMockToday)
        #expect(survivingFills.map(\.execId) == ["EX-T08-1"])
    }

    // MARK: - 6. LockSymbolList: 9 Built-In, 20-Cap, BRK.B->BRK B, NVDA Fallback, Offline Guard, & Undo/Redo

    @Test("LockSymbolList enforces 9 built-in stocks, 20-symbol cap, BRK.B->BRK B, NVDA fallback, offline guard, Settings-only editing, and Undo/Redo")
    func lockSymbolListCapNormalizationFallbackOfflineAndUndoRedo() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
        let clock = TestClock()
        let undoStack = UndoStack()
        let lockSymbolList = LockSymbolList(diskStore: diskStore, undoStack: undoStack)
        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: biometric,
            clock: clock,
            lockSymbolList: lockSymbolList,
            undoStack: undoStack,
            pinHasher: testHasher
        )

        _ = try await lockManager.load()
        var snap = try await lockSymbolList.snapshot()

        // 1. 9 built-in stocks in exact order + initial AMD & SPY user symbols + NVDA default active symbol.
        #expect(snap.builtInSymbols.map(\.symbol) == ["AAPL", "AMZN", "AVGO", "GOOGL", "META", "MSFT", "NVDA", "TSLA", "TSM"])
        #expect(snap.userSymbols.map(\.symbol) == ["AMD", "SPY"])
        #expect(snap.activeSymbol == "NVDA")
        #expect(snap.countText == "2 of 20")

        // Built-in stocks cannot be removed or re-added; indices and options are rejected.
        for builtIn in snap.builtInSymbols {
            await #expect(throws: StorageError.self) {
                _ = try await lockSymbolList.removeSymbol(builtIn.symbol)
            }
            await #expect(throws: StorageError.self) {
                _ = try await lockSymbolList.addSymbol(builtIn.symbol)
            }
        }
        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.addSymbol("SPX", name: "S&P 500 Index", primaryExchange: "CBOE", kind: .index)
        }
        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.addSymbol("VOD", name: "Vodafone", primaryExchange: "LSE", kind: .stock)
        }

        // 2. Search normalizes BRK.B / BRK-B / BRK/B -> BRK B, dims existing entries with "In the list", and uses curly quotes for no-match.
        #expect(LockSymbolList.normalizeSearchQuery("  brk.b ") == "BRK B")
        #expect(LockSymbolList.normalizeSearchQuery("brk-b") == "BRK B")
        #expect(LockSymbolList.normalizeSearchQuery("BRK/B") == "BRK B")
        #expect(LockSymbolList.noMatchMessage(for: "xyz") == "No US stock or ETF matches \u{201C}xyz\u{201D}")

        let brkMatches = try await lockSymbolList.search("brk.b")
        #expect(brkMatches.first?.symbol == "BRK B")
        #expect(brkMatches.first?.canAdd == true)
        #expect(brkMatches.first?.trailingLabel == "NYSE")

        let nvdaMatches = try await lockSymbolList.search("NVDA")
        #expect(nvdaMatches.first?.isInList == true)
        #expect(nvdaMatches.first?.trailingLabel == "In the list")
        #expect(nvdaMatches.first?.tooltipText == "NVDA is in the list already.")

        // 3. Add "brk.b" -> normalized to "BRK B", selected in Settings, undoable note recorded; choose "BRK B" for lock screen.
        snap = try await lockSymbolList.addSymbol("brk.b")
        #expect(snap.userSymbols.map(\.symbol) == ["AMD", "SPY", "BRK B"])
        #expect(snap.userSymbols.last?.keyIdentifier == "BRK_B")
        #expect(snap.selectedSettingsSymbol == "BRK B")
        #expect(await undoStack.note(for: .settings)?.text == "BRK B added to Lock Screen Stocks.")

        _ = try await lockManager.choosePickerStock(symbol: "brk-b")
        #expect(try await lockSymbolList.snapshot().activeSymbol == "BRK B")

        // 4. Settings-only editing invariant: locking Keel blocks addSymbol / removeSymbol while keeping choosePickerStock active!
        _ = try await lockManager.setInitialPIN("123456", lockImmediately: true)
        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.addSymbol("QQQ")
        }
        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.removeSymbol("BRK B")
        }
        _ = try await lockManager.choosePickerStock(symbol: "AMD")
        #expect(try await lockManager.state().activeSymbol == "AMD")

        // Unlock to return to Settings editing.
        _ = try await lockManager.enterText("123456")

        // 5. Offline guard: losing IB Gateway connection disables `+` add while `-` remove still works AND falls back active "AMD" -> "NVDA"!
        snap = try await lockSymbolList.setGatewayConnected(false)
        #expect(!snap.canAddSymbol)
        #expect(snap.statusLine == "Connect to IB Gateway to add a symbol.")
        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.addSymbol("QQQ")
        }

        _ = try await lockSymbolList.selectSettingsRow("AMD")
        snap = try await lockSymbolList.removeSelectedSymbol()
        #expect(snap.userSymbols.map(\.symbol) == ["SPY", "BRK B"])
        // Active lock symbol was "AMD" -> automatically falls back to "NVDA" (`ANSWERS.md` Q3, `LOCK-SYMBOLS.md` §2)!
        #expect(snap.activeSymbol == "NVDA")
        // Selection advances to the row taking AMD's place ("SPY" at index 0).
        #expect(snap.selectedSettingsSymbol == "SPY")
        #expect(await undoStack.note(for: .settings)?.text == "AMD removed from Lock Screen Stocks.")

        // `⌘Z` Undo restores "AMD" at its original index 0 and selects it; `⇧⌘Z` Redo removes it again!
        let undoneRemove = try await undoStack.undo()
        #expect(undoneRemove?.label == "Remove Symbol")
        snap = try await lockSymbolList.snapshot()
        #expect(snap.userSymbols.map(\.symbol) == ["AMD", "SPY", "BRK B"])
        #expect(snap.selectedSettingsSymbol == "AMD")

        let redoneRemove = try await undoStack.redo()
        #expect(redoneRemove?.label == "Remove Symbol")
        #expect(try await lockSymbolList.snapshot().userSymbols.map(\.symbol) == ["SPY", "BRK B"])

        // Removing the tail selected row ("BRK B") shifts selection to the preceding row ("SPY"); removing "SPY" leaves empty state.
        _ = try await lockSymbolList.selectSettingsRow("BRK B")
        snap = try await lockSymbolList.removeSelectedSymbol()
        #expect(snap.selectedSettingsSymbol == "SPY")
        snap = try await lockSymbolList.removeSelectedSymbol()
        #expect(snap.isEmpty)
        #expect(snap.selectedSettingsSymbol == nil)
        #expect(snap.countText == "0 of 20")
        #expect(!snap.canRemoveSelectedSymbol)
        #expect(snap.pickerItems().allSatisfy { !$0.hasSeparatorBefore })

        // 6. Reconnect and fill to exact 20-symbol cap in added order, rejecting the 21st symbol!
        _ = try await lockSymbolList.setGatewayConnected(true)
        let twentySymbols = [
            "AMD", "ARM", "BAC", "BRK B", "COST", "CRM", "DIA", "DIS", "INTC", "IWM",
            "JPM", "LLY", "MRVL", "MU", "NFLX", "ORCL", "PFE", "PLD", "PLTR", "QCOM"
        ]
        for sym in twentySymbols {
            snap = try await lockSymbolList.addSymbol(sym)
        }
        #expect(snap.userSymbols.map(\.symbol) == twentySymbols)
        #expect(snap.isFull)
        #expect(!snap.canAddSymbol)
        #expect(snap.countText == "20 of 20")
        #expect(snap.statusLine == "The list is full. Remove a symbol to add another.")

        await #expect(throws: StorageError.self) {
            _ = try await lockSymbolList.addSymbol("QQQ")
        }

        // Reload fresh LockSymbolList from DiskStore to verify atomic persistence of all 20 symbols in added order.
        let reloaded = try await LockSymbolList(diskStore: diskStore).load()
        #expect(reloaded.userSymbols.map(\.symbol) == twentySymbols)
        #expect(reloaded.activeSymbol == "NVDA")
    }
}
