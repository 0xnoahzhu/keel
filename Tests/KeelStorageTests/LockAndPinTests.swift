import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport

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
        #expect(st.pickerItems.count == 9) // 7 built-in + AMD + SPY
        // Separator appears strictly on index 7 (first user symbol AMD).
        #expect(st.pickerItems.enumerated().filter { $0.element.hasSeparatorBefore }.map(\.offset) == [7])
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

        // From META (index 3), letter-jump 'a' scans forward and wraps: AMD (index 7) -> AAPL (0) -> AMZN (1) -> AMD (7).
        var aMatches: [String] = []
        for _ in 1...4 {
            _ = try await lockManager.handleKey(LockKeyEvent(key: .character("a")))
            let cur = try await lockManager.state()
            aMatches.append(cur.pickerItems[cur.highlightedPickerIndex].symbol)
        }
        #expect(aMatches == ["AMD", "AAPL", "AMZN", "AMD"])

        // ArrowDown from AMD (index 7) -> SPY (index 8) -> wraps to AAPL (index 0); ArrowUp wraps back to SPY (index 8).
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowDown))
        #expect(try await lockManager.state().highlightedPickerIndex == 8)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowDown))
        #expect(try await lockManager.state().highlightedPickerIndex == 0)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowUp))
        #expect(try await lockManager.state().highlightedPickerIndex == 8)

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
        try await diskStore.saveAlerts([sampleAlert], for: .sample)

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
        // The log of a run that is over; a running one is in `StorageAndUndoTests` and `LogWriterTests`.
        let logReader = LogReader(rootDirectory: diskStore.rootDirectory)
        let logWriter = LogWriter(rootDirectory: diskStore.rootDirectory)
        logWriter.log.write(.do, "step", ["said": "Pre-reset diagnostic entry"])
        logWriter.end(why: "test")
        #expect(logReader.lines(kind: .do).count == 1)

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
        #expect(logReader.lines().isEmpty)
        #expect(try await settingsStore.current().theme == .auto)
        #expect(try await settingsStore.current().launchPage == .portfolio)
        #expect(try await settingsStore.current().autoLockTimeout == .minutes15)

        // Preserved `data/` files (`watchlists.json`, `alerts.json`, `notifications.json`, `lock-symbols.json`) remain intact!
        let survivingWatchlists = try await WatchlistStore(diskStore: diskStore).load()
        #expect(survivingWatchlists.lists.contains { $0.id == customList.id && $0.symbols == ["NVDA", "TSM"] })
        #expect(try await diskStore.loadAlerts(for: .sample)?.map(\.id) == ["a-reset-survive"])
        #expect(try await NotificationStore(diskStore: diskStore).load().map(\.id) == ["n-reset-survive"])
        let survivingLockSymbols = try await LockSymbolList(diskStore: diskStore).load()
        #expect(survivingLockSymbols.userSymbols.map(\.symbol) == ["AMD", "SPY", "BRK B"])
    }

    // MARK: - 6. LockSymbolList: 9 Built-In, 20-Cap, BRK.B->BRK B, NVDA Fallback, Offline Guard, & Undo/Redo

    @Test("A stock that was built in until December 2026 stays on the lock screen of whoever had chosen it, as one of their own")
    func formerBuiltInStockStays() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }
        func write(_ active: String, own: String) throws {
            let file = diskStore.lockSymbolsFileURL
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"schemaVersion":1,"activeSymbol":"\#(active)","userSymbols":[\#(own)]}"#.utf8).write(to: file)
        }
        try write("TSM", own: "")
        let list = LockSymbolList(diskStore: diskStore, defaultUserSymbols: [])
        var snap = try await list.load()
        #expect(snap.activeSymbol == "TSM" && snap.userSymbols.map(\.symbol) == ["TSM"] && snap.userSymbols.allSatisfy { !$0.isBuiltIn })
        // Taken out like any other, it is gone for good.
        snap = try await list.removeSymbol("TSM")
        #expect(snap.activeSymbol == "NVDA" && snap.userSymbols.isEmpty)
        snap = try await LockSymbolList(diskStore: diskStore, defaultUserSymbols: []).load()
        #expect(snap.activeSymbol == "NVDA" && snap.userSymbols.isEmpty)
        // Who had chosen another one gets nothing added.
        try write("AAPL", own: "")
        snap = try await LockSymbolList(diskStore: diskStore, defaultUserSymbols: []).load()
        #expect(snap.activeSymbol == "AAPL" && snap.userSymbols.isEmpty)
    }

    @Test("LockSymbolList enforces 7 built-in stocks, 20-symbol cap, BRK.B->BRK B, NVDA fallback, offline guard, Settings-only editing, and Undo/Redo")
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

        // 1. 7 built-in stocks in exact order + initial AMD & SPY user symbols + NVDA default active symbol.
        #expect(snap.builtInSymbols.map(\.symbol) == ["AAPL", "AMZN", "GOOGL", "META", "MSFT", "NVDA", "TSLA"])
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

    // MARK: - 7. Lockout Expiry Across Reset Dialog, Caps Lock Reset After Unlock, & Modal Picker Guards

    @Test("Lockout expiry clears Incorrect PIN across Reset dialog cancel, unlock resets Caps Lock, and modal Reset blocks picker mutations")
    func lockoutExpiryAcrossResetDialogCapsLockResetAndModalPickerIsolation() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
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
        _ = try await lockManager.setInitialPIN("123456")
        _ = try await settingsStore.setAutoLockTimeout(.minutes5)

        // Changing PIN at 290 s of a 300 s idle timeout refreshes user activity so 20 s later Keel stays unlocked.
        clock.advance(seconds: 290)
        _ = try await lockManager.changePIN(currentPIN: "123456", newPIN: "654321", confirmNewPIN: "654321")
        clock.advance(seconds: 20)
        #expect(try await lockManager.state().isLocked == false)

        // Lock and trigger 5-attempt 30 s lockout.
        #expect(try await lockManager.lock())
        for _ in 1...5 {
            _ = try await lockManager.enterText("000000")
        }
        var st = try await lockManager.state()
        #expect(st.isLockedOut)
        #expect(st.isShaking)
        #expect(st.activeSymbol == "NVDA")

        // Open Reset Keel? dialog during lockout: background stock-picker mutations must be blocked while modal is open.
        st = try await lockManager.openResetDialog()
        #expect(st.resetDialog.isOpen)
        _ = try await lockManager.openStockPickerMenu()
        #expect(try await lockManager.state().isPickerMenuOpen == false)
        st = try await lockManager.choosePickerStock(symbol: "AAPL")
        #expect(st.activeSymbol == "NVDA")

        // Escape cancels Reset Keel? dialog without resetting or unlocking.
        let escReset = try await lockManager.handleKey(LockKeyEvent(key: .escape))
        #expect(escReset == .swallowed)
        #expect(try await lockManager.state().resetDialog.isOpen == false)
        #expect(try await lockManager.state().isLockedOut)

        // Re-open Reset Keel? dialog, let the 30 s lockout expire while reading, then click Cancel:
        // must reconcile expired lockout and return cleanly to "Enter 6-character PIN" without shaking!
        _ = try await lockManager.openResetDialog()
        clock.advance(seconds: 35)
        st = try await lockManager.cancelResetDialog()
        #expect(!st.resetDialog.isOpen)
        #expect(!st.isLockedOut)
        #expect(!st.isShaking)
        #expect(st.failedAttempts == 5)
        #expect(st.message == .prompt)
        #expect(st.messageText == "Enter 6-character PIN")

        // Turn Caps Lock ON and unlock with valid PIN "654321": unlocking resets tracked Caps Lock (`lock.js` line 48)
        // so a later idle auto-lock does not display a stale "Caps Lock is on" warning.
        st = try await lockManager.enterText("654321", capsLock: true)
        #expect(!st.isLocked)
        #expect(!st.isCapsLockOn)
        clock.advance(seconds: 300)
        let reLockedOnIdle = try await lockManager.state()
        #expect(reLockedOnIdle.isLocked)
        #expect(reLockedOnIdle.lockReason == .idleTimeout)
        #expect(!reLockedOnIdle.isCapsLockOn)
        #expect(reLockedOnIdle.message == .prompt)
    }

    // MARK: - 8. Concurrent Touch ID Isolation, DST Transitions, Backward Clock Cap, & Full SecretStore Reset

    private actor SuspendingBiometricAuthSpy: BiometricAuth {
        private(set) var authenticateCallCount = 0
        private var isAvailable = true
        private var continuation: CheckedContinuation<BiometricAuthResult, Never>?
        private var startedContinuation: CheckedContinuation<Void, Never>?

        func isBiometryAvailable() async -> Bool {
            isAvailable
        }

        func waitUntilPromptStarted() async {
            if authenticateCallCount > 0 {
                return
            }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                startedContinuation = cont
            }
        }

        func authenticate(localizedReason: String) async -> BiometricAuthResult {
            authenticateCallCount += 1
            let started = startedContinuation
            startedContinuation = nil
            started?.resume()
            return await withCheckedContinuation { (cont: CheckedContinuation<BiometricAuthResult, Never>) in
                continuation = cont
            }
        }

        func resume(with result: BiometricAuthResult) {
            let cont = continuation
            continuation = nil
            cont?.resume(returning: result)
        }
    }

    private func easternDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int = 0
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TradeDate.easternTimeZone
        var comps = DateComponents()
        comps.timeZone = TradeDate.easternTimeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return try #require(calendar.date(from: comps))
    }

    @Test("Concurrent Touch ID requests prompt once, DST & backward clock jumps keep lockouts bounded, and resetKeel wipes all secrets")
    func concurrentTouchIDIsolationDstTransitionsBackwardClockCapAndResetAllSecrets() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        // 1. Two-digit LockClockDisplay across 12:05 AM, 09:04 AM, 12:00 PM, and 01:52 PM ET (`LOCK-SPEC.md` §2).
        let midnight = LockClockDisplay.format(date: try easternDate(year: 2026, month: 12, day: 4, hour: 0, minute: 5))
        #expect(midnight.accessibilityLabel == "12:05 AM")
        let morning = LockClockDisplay.format(date: try easternDate(year: 2026, month: 12, day: 4, hour: 9, minute: 4))
        #expect(morning.accessibilityLabel == "09:04 AM")
        let noon = LockClockDisplay.format(date: try easternDate(year: 2026, month: 12, day: 4, hour: 12, minute: 0))
        #expect(noon.accessibilityLabel == "12:00 PM")

        // 2. Concurrent Touch ID requests invoke BiometricAuth.authenticate strictly once; Reset mid-prompt invalidates stale unlock.
        let secretStore = InMemorySecretStore()
        try secretStore.writeData(Data("extra-secret".utf8), forKey: "keel.lock.auxiliary")
        let spy = SuspendingBiometricAuthSpy()
        let springClock = TestClock(now: try easternDate(year: 2026, month: 3, day: 8, hour: 1, minute: 55))
        let lockManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: spy,
            clock: springClock,
            pinHasher: testHasher
        )
        _ = try await lockManager.load()
        _ = try await lockManager.setInitialPIN("123456", lockImmediately: true)

        let task1 = Task { try await lockManager.requestTouchIDUnlock() }
        await spy.waitUntilPromptStarted()
        let task2 = Task { try await lockManager.requestTouchIDUnlock() }
        #expect(try await task2.value == false)
        #expect(await spy.authenticateCallCount == 1)

        let midBioState = try await lockManager.state()
        #expect(midBioState.isAuthenticatingBiometrics)
        #expect(midBioState.touchIDButtonTitle == "Touch ID\u{2026}")
        #expect(midBioState.areCellsInert)

        // One-step resetKeel rejects lowercase "reset" and wipes ALL SecretStore keys on "RESET".
        #expect(try await lockManager.resetKeel(confirmationText: "reset") == false)
        #expect(try await lockManager.resetKeel(confirmationText: "RESET") == true)
        #expect(secretStore.allKeys.isEmpty)

        // Set a fresh PIN and lock; when the old suspended Touch ID prompt resolves `.authenticated`, it MUST NOT unlock the new session!
        _ = try await lockManager.setInitialPIN("999999", lockImmediately: true)
        await spy.resume(with: .authenticated)
        #expect(try await task1.value == false)
        #expect(try await lockManager.state().isLocked == true)

        // 3. Unavailable Touch ID hardware falls back cleanly to `.biometricFailed` without calling `authenticate`.
        let unavailableBio = MockBiometricAuth(isAvailable: false)
        let dstManager = LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: unavailableBio,
            clock: springClock,
            pinHasher: testHasher
        )
        _ = try await dstManager.load()
        #expect(try await dstManager.requestTouchIDUnlock() == false)
        #expect(unavailableBio.authenticateCallCount == 0)
        #expect(try await dstManager.state().message == .biometricFailed)

        // 4. US DST spring-forward (2026-03-08 01:55 EST -> +15 min = 03:10 EDT) and backward NTP clock jump cap.
        for _ in 1...5 {
            _ = try await dstManager.enterText("000000")
        }
        #expect(try await dstManager.state().remainingLockoutSeconds == 30)

        // Simulate NTP stepping the system wall clock BACKWARD by 2 hours mid-lockout: remaining wait must clamp to <= 30 s!
        springClock.setNow(springClock.now.addingTimeInterval(-7_200))
        let clampedAfterBackwardJump = try await dstManager.state()
        #expect(clampedAfterBackwardJump.remainingLockoutSeconds == 30)
        #expect(clampedAfterBackwardJump.messageText == "Too many attempts. Try again in 0:30")

        // Restore to 01:55 EST on 2026-03-08, push to 15-minute lockout (10 fails), and cross the 2:00 AM -> 3:00 AM DST spring-forward jump.
        springClock.setNow(try easternDate(year: 2026, month: 3, day: 8, hour: 1, minute: 55))
        _ = try await dstManager.state()
        springClock.advance(seconds: 30)
        for expected in [60, 120, 240, 480, 900] {
            let st = try await dstManager.enterText("000000")
            #expect(st.remainingLockoutSeconds == expected)
            if expected < 900 {
                springClock.advance(seconds: Double(expected))
            }
        }
        // At 01:55 + 14m30s = 03:09:30 EDT -> advancing 899 s leaves 1 s; +1 s reaches 900 s across DST jump!
        springClock.advance(seconds: 899)
        #expect(try await dstManager.state().remainingLockoutSeconds == 1)
        springClock.advance(seconds: 1)
        let postSpringLockout = try await dstManager.state()
        #expect(!postSpringLockout.isLockedOut)
        #expect(postSpringLockout.clockDisplay.twoDigitHour == "03")
        #expect(postSpringLockout.clockDisplay.period == "AM")

        // 5. US DST fall-back (2026-11-01 01:55 EDT -> +15 min = 01:10 EST) 15-minute idle auto-lock + corrupted lockout sanitization.
        springClock.setNow(try easternDate(year: 2026, month: 11, day: 1, hour: 1, minute: 55))
        _ = try await dstManager.enterText("999999")
        #expect(try await dstManager.state().isLocked == false)
        springClock.advance(seconds: 899)
        #expect(try await dstManager.evaluateIdleAutoLock() == false)
        springClock.advance(seconds: 1)
        #expect(try await dstManager.evaluateIdleAutoLock() == true)
        #expect(try await dstManager.state().lockReason == .idleTimeout)

        // Persisted lockout record with failedAttempts < 5 and stale future lockoutUntil is sanitized to unlocked-out on load.
        try secretStore.writeCodable(
            PersistedLockoutRecord(failedAttempts: 2, lockoutUntil: springClock.now.addingTimeInterval(600)),
            forKey: SecretStoreKeys.lockoutRecord
        )
        let sanitizedLoad = try await LockManager(
            diskStore: diskStore,
            secretStore: secretStore,
            biometricAuth: unavailableBio,
            clock: springClock,
            pinHasher: testHasher
        ).load()
        #expect(sanitizedLoad.failedAttempts == 2)
        #expect(!sanitizedLoad.isLockedOut)
        #expect(sanitizedLoad.remainingLockoutSeconds == 0)
    }

    // MARK: - 9. Character Key Canonicalization, Escape Stack, Pointer Hover, & NFC/NFD Unicode PINs

    @Test("Character key events canonicalize to control keys, Escape unwinds focus/picker, hover shares highlight, and NFC/NFD PINs match")
    func characterKeyCanonicalizationEscapeStackPointerHoverAndUnicodeNFCPin() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let secretStore = InMemorySecretStore()
        let biometric = MockBiometricAuth()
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
        // Set 6-character PIN using precomposed NFC "Caf\u{00E9}s!" and verify decomposed NFD "Cafe\u{0301}s!" unlocks cleanly.
        _ = try await lockManager.setInitialPIN("Caf\u{00E9}s!", lockImmediately: true)
        let nfdUnlocked = try await lockManager.enterText("Cafe\u{0301}s!")
        #expect(!nfdUnlocked.isLocked)

        #expect(try await lockManager.lock())

        // Control characters passed to enterCharacter (e.g. "\t", "\n") are ignored without showing "Spaces can’t be used",
        // whereas non-breaking space "\u{00A0}" shows "Spaces can’t be used".
        var st = try await lockManager.enterCharacter("\t")
        #expect(st.typedPinCount == 0)
        #expect(st.message == .prompt)
        st = try await lockManager.enterCharacter("\u{00A0}")
        #expect(st.typedPinCount == 0)
        #expect(st.message == .spacesNotAllowed)

        // Character("\t") in handleKey cycles Tab focus ring -> .stockPicker; Character(" ") opens picker menu!
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("\t")))
        #expect(try await lockManager.state().focusedControl == .stockPicker)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character(" ")))
        #expect(try await lockManager.state().isPickerMenuOpen)

        // Pointer hover (`LOCK6-REVIEW.md` F1) moves the single shared highlight; modifier combos inside menu are swallowed;
        // Character("\r") chooses the hovered stock!
        st = try await lockManager.hoverPickerIndex(2) // GOOGL
        #expect(st.pickerItems.filter(\.isHighlighted).map(\.symbol) == ["GOOGL"])
        _ = try await lockManager.handleKey(LockKeyEvent(key: .arrowDown, isOption: true))
        #expect(try await lockManager.state().highlightedPickerIndex == 2)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("\r")))
        st = try await lockManager.state()
        #expect(!st.isPickerMenuOpen)
        #expect(st.activeSymbol == "GOOGL")
        #expect(st.focusedControl == .stockPicker)

        // Escape clears focusedControl back to PIN cells cursor (`nil`); switching to `.pinOnly` clears `.touchID` focus ring.
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("\u{1B}")))
        #expect(try await lockManager.state().focusedControl == nil)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab)) // .stockPicker
        _ = try await lockManager.handleKey(LockKeyEvent(key: .tab)) // .touchID
        #expect(try await lockManager.state().focusedControl == .touchID)
        _ = try await settingsStore.setUnlockMethod(.pinOnly)
        #expect(try await lockManager.state().focusedControl == nil)

        // Character("\u{7F}") acts as Backspace on typed PIN cells.
        _ = try await lockManager.enterText("Ca")
        #expect(try await lockManager.state().typedPinCount == 2)
        _ = try await lockManager.handleKey(LockKeyEvent(key: .character("\u{7F}")))
        #expect(try await lockManager.state().typedPinCount == 1)
    }

    // MARK: - 10. Index Rejection Without Kind, Locked Undo Guard, Settings Row Keys, & 16-Row Company Search

    @Test("LockSymbolList rejects index symbols without kind, blocks locked Undo mutations, navigates rows, and matches S&P / hyphenated names up to 16 rows")
    func indexRejectionLockedUndoProtectionSettingsRowNavigationAndCompanySearch() async throws {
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

        // 1. Read-only US indices are rejected even when `kind` is omitted (`LOCK-SYMBOLS.md` §4, `ANSWERS.md` Q5).
        for indexSym in ["SPX", "NDX", "RUT", "VIX", "DJX", "XSP"] {
            await #expect(throws: StorageError.self) {
                _ = try await lockSymbolList.addSymbol(indexSym)
            }
        }

        // 2. Settings keyboard row movement (`moveSettingsSelection`) clamps at top and bottom of Added by You (`["AMD", "SPY"]`).
        var snap = try await lockSymbolList.moveSettingsSelection(by: 1)
        #expect(snap.selectedSettingsSymbol == "AMD")
        snap = try await lockSymbolList.moveSettingsSelection(by: 1)
        #expect(snap.selectedSettingsSymbol == "SPY")
        snap = try await lockSymbolList.moveSettingsSelection(by: 1)
        #expect(snap.selectedSettingsSymbol == "SPY")
        snap = try await lockSymbolList.moveSettingsSelection(by: -1)
        #expect(snap.selectedSettingsSymbol == "AMD")
        snap = try await lockSymbolList.selectSettingsRow(nil)
        #expect(snap.selectedSettingsSymbol == nil)

        // 3. UndoStack closures must refuse to mutate LockSymbolList while Keel is locked (`ANSWERS.md` Q3).
        _ = try await lockSymbolList.addSymbol("QQQ")
        _ = try await lockManager.setInitialPIN("123456", lockImmediately: true)
        await #expect(throws: StorageError.self) {
            _ = try await undoStack.undo()
        }
        #expect(try await lockSymbolList.snapshot().userSymbols.map(\.symbol) == ["AMD", "SPY", "QQQ"])
        _ = try await lockManager.enterText("123456")

        // 4. Company-name & ticker search rules (`locklist.js` `search`):
        // - Single-letter query "c" matches ticker prefixes only (COST, CRM), never company words ("Corp", "Co").
        let singleC = try await lockSymbolList.search("c")
        #expect(singleC.map(\.symbol) == ["COST", "CRM"])

        // - Multi-character punctuation queries ("S&P", "Chase & Co", "Alphabet Inc Class", hyphenated "Coca-Cola" / "Cola").
        let spMatches = try await lockSymbolList.search("S&P")
        #expect(spMatches.map(\.symbol).contains("SPY"))
        let chaseMatches = try await lockSymbolList.search("Chase & Co")
        #expect(chaseMatches.map(\.symbol) == ["JPM"])
        let classMatches = try await lockSymbolList.search("Inc Class")
        #expect(classMatches.map(\.symbol).contains("GOOGL"))

        let customCatalog: [LockSymbolEntry] = try [
            LockSymbolEntry(symbol: "KO", name: "The Coca-Cola Co", primaryExchange: "NYSE", kind: .stock)
        ] + (1...20).map { i in
            let suffix = Character(UnicodeScalar(64 + i)!)
            return try LockSymbolEntry(symbol: "T\(suffix)", name: "TechGroup \(i) Corp", primaryExchange: "NASDAQ", kind: .stock)
        } + [
            try LockSymbolEntry(symbol: "T", name: "AT&T Inc", primaryExchange: "NYSE", kind: .stock)
        ]
        #expect(try await lockSymbolList.search("Cola", catalog: customCatalog).map(\.symbol) == ["KO"])
        #expect(try await lockSymbolList.search("Coca-Cola", catalog: customCatalog).map(\.symbol) == ["KO"])
        #expect(try await lockSymbolList.search("AT&T", catalog: customCatalog).map(\.symbol) == ["T"])

        // - Exact ticker "T" ranks first ahead of "TA".."TO", and results cap strictly at 16 (`LOCK-SYMBOLS.md` §3–4).
        let tMatches = try await lockSymbolList.search("T", catalog: customCatalog)
        #expect(tMatches.count == 16)
        #expect(tMatches.first?.symbol == "T")
    }
}
