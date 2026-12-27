import Foundation
import KeelDomain

/// Cause of a transition into the locked state (`LOCK-SPEC.md` §6).
public enum LockTriggerReason: String, Sendable, Hashable, Codable, CaseIterable {
    case launch
    case manual
    case idleTimeout
    case systemSleep
}

/// Semantic styling tone for the single fixed message line below/above the 6 PIN cells (`LOCK-SPEC.md` §4, `lock.js` line 125).
public enum LockMessageTone: String, Sendable, Hashable, Codable, CaseIterable {
    case neutral
    case note
    case warning
    case error
}

/// Priority-ordered lock-screen status/error message (`LOCK-SPEC.md` §4, `lock.js` line 104).
///
/// Priority order (`LOCK-SPEC.md` §4):
/// 1. `"Too many attempts. Try again in M:SS"` (after 5+ wrong PINs: 30 s doubling up to 15 min)
/// 2. `"Incorrect PIN"`
/// 3. `"Caps Lock is on"`
/// 4. `"Spaces can’t be used"`
/// 5. `"Touch ID did not unlock Keel. Enter your PIN."`
/// 6. `"Enter 6-character PIN"` (default label)
public enum LockMessage: Sendable, Hashable, Codable {
    case lockout(remainingSeconds: Int)
    case incorrectPIN
    case capsLockOn
    case spacesNotAllowed
    case biometricFailed
    case prompt
    /// The file of the PIN cannot be read: nobody can say whether a PIN is right.
    case unreadable
    /// The PIN could not be removed, so nothing else was.
    case notReset

    public var text: String {
        switch self {
        case .lockout(let remainingSeconds):
            return "Too many attempts. Try again in \(Self.formatCountdown(remainingSeconds))"
        case .incorrectPIN:
            return "Incorrect PIN"
        case .capsLockOn:
            return "Caps Lock is on"
        case .spacesNotAllowed:
            return "Spaces can\u{2019}t be used"
        case .biometricFailed:
            return "Touch ID did not unlock Keel. Enter your PIN."
        case .prompt:
            return "Enter 6-character PIN"
        case .unreadable:
            return "Keel cannot read its PIN file. Keel stays locked."
        case .notReset:
            return "Keel cannot delete its PIN file. Nothing was reset."
        }
    }

    public var tone: LockMessageTone {
        switch self {
        case .lockout, .incorrectPIN, .unreadable, .notReset:
            return .error
        case .capsLockOn:
            return .warning
        case .spacesNotAllowed, .biometricFailed:
            return .note
        case .prompt:
            return .neutral
        }
    }

    /// Formats `seconds` as `"M:SS"` (`30` -> `"0:30"`, `60` -> `"1:00"`, `900` -> `"15:00"`, `lock.js` `mmss`).
    public static func formatCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        let paddedSecs = secs < 10 ? "0\(secs)" : "\(secs)"
        return "\(mins):\(paddedSecs)"
    }
}

internal enum LockTransientIssue: String, Sendable, Hashable, Codable {
    case incorrectPIN
    case spacesNotAllowed
    case biometricFailed
    case notReset
}

/// Visual state of one of the 6 PIN character cells (`LOCK-SPEC.md` §3, `lock.js` line 102).
public struct LockPinCellState: Sendable, Hashable, Codable, Identifiable {
    public let index: Int
    public let isFilled: Bool
    public let hasCursor: Bool

    public init(index: Int, isFilled: Bool, hasCursor: Bool) {
        self.index = index
        self.isFilled = isFilled
        self.hasCursor = hasCursor
    }

    public var id: Int { index }
}

/// Tab-focusable controls on the Lock Screen (`LOCK6-REVIEW.md` F2, `lock.js` `ring`).
/// When `nil`, focus sits on the 6 PIN cells themselves.
public enum LockControlFocus: String, Sendable, Hashable, Codable, CaseIterable {
    case stockPicker = "pick"
    case touchID = "touch"
    case forgotPIN = "forgot"
}

/// Formatted 2-digit hour clock and date line for the Lock Screen (`LOCK-SPEC.md` §2, `lock.js` line 7).
public struct LockClockDisplay: Sendable, Hashable, Codable {
    private static let weekdayNames = [
        "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"
    ]
    private static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    public let twoDigitHour: String
    public let twoDigitMinute: String
    public let period: String
    public let dateText: String

    public init(twoDigitHour: String, twoDigitMinute: String, period: String, dateText: String) {
        self.twoDigitHour = twoDigitHour
        self.twoDigitMinute = twoDigitMinute
        self.period = period
        self.dateText = dateText
    }

    public var accessibilityLabel: String {
        period.isEmpty ? "\(twoDigitHour):\(twoDigitMinute)" : "\(twoDigitHour):\(twoDigitMinute) \(period)"
    }

    public static func format(date: Date, clock: ShownClock) -> LockClockDisplay {
        let wall = clock.wallTime(of: date)
        let rawHour = wall.hour
        let minute = wall.minute
        let hh: String
        let period: String
        if clock.is24Hour {
            hh = rawHour < 10 ? "0\(rawHour)" : "\(rawHour)"
            period = ""
        } else {
            period = rawHour >= 12 ? "PM" : "AM"
            let hour12 = (rawHour % 12 == 0) ? 12 : (rawHour % 12)
            hh = hour12 < 10 ? "0\(hour12)" : "\(hour12)"
        }
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"
        let weekdayIndex = max(0, min(6, wall.date.weekday.rawValue - 1))
        let monthIndex = max(0, min(11, wall.date.month - 1))
        let dateText = "\(weekdayNames[weekdayIndex]), \(monthNames[monthIndex]) \(wall.date.day)"
        return LockClockDisplay(twoDigitHour: hh, twoDigitMinute: mm, period: period, dateText: dateText)
    }

    public static func format(date: Date, timeZone: TimeZone = TradeDate.easternTimeZone) -> LockClockDisplay {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.hour, .minute, .weekday, .month, .day], from: date)
        let rawHour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let period = rawHour >= 12 ? "PM" : "AM"
        let hour12 = (rawHour % 12 == 0) ? 12 : (rawHour % 12)
        let hh = hour12 < 10 ? "0\(hour12)" : "\(hour12)"
        let mm = minute < 10 ? "0\(minute)" : "\(minute)"

        let weekdayIndex = max(1, min(7, comps.weekday ?? 1)) - 1
        let monthIndex = max(1, min(12, comps.month ?? 1)) - 1
        let day = comps.day ?? 1
        let dateText = "\(weekdayNames[weekdayIndex]), \(monthNames[monthIndex]) \(day)"
        return LockClockDisplay(twoDigitHour: hh, twoDigitMinute: mm, period: period, dateText: dateText)
    }
}

/// Modal **Forgot PIN? -> Reset Keel?** confirmation state (`LOCK-SPEC.md` §5, `lock.html` lines 11–18).
public struct ResetKeelDialogState: Sendable, Hashable, Codable {
    public static let requiredConfirmationToken = "RESET"

    public let isOpen: Bool
    public let confirmationText: String

    public init(isOpen: Bool = false, confirmationText: String = "") {
        self.isOpen = isOpen
        self.confirmationText = confirmationText
    }

    public var canConfirm: Bool {
        isOpen && confirmationText == Self.requiredConfirmationToken
    }

    public var title: String { "Reset Keel?" }
    public var bodyText: String {
        "Your PIN can\u{2019}t be recovered. Resetting returns Keel to a fresh install: you\u{2019}ll reconnect to IB Gateway and set a new PIN."
    }
    public var clearsSummaryText: String {
        "Clears all settings, cached market data, logs and your PIN."
    }
    public var keepsSummaryText: String {
        "Keeps your IBKR account, positions and orders at IB, and the data folder (lists, alerts, notification history)."
    }
    public var inputPlaceholder: String { "Type RESET to confirm" }
    public var cancelButtonTitle: String { "Cancel" }
    public var confirmButtonTitle: String { "Reset Keel" }
}

/// Complete immutable value snapshot of Keel's lock cover, PIN entry, exponential lockout, stock picker, and Reset Keel dialog.
public struct LockState: Sendable, Hashable, Codable {
    public let isLocked: Bool
    public let hasPIN: Bool
    public let lockReason: LockTriggerReason?
    public let typedPinCount: Int
    public let cells: [LockPinCellState]
    public let areCellsInert: Bool
    public let isShaking: Bool
    public let failedAttempts: Int
    public let remainingLockoutSeconds: Int
    public let lockoutUntil: Date?
    public let isCapsLockOn: Bool
    public let message: LockMessage
    public let showTouchIDButton: Bool
    public let isTouchIDEnabled: Bool
    public let isAuthenticatingBiometrics: Bool
    public let focusedControl: LockControlFocus?
    public let activeSymbol: String
    public let activeSymbolName: String
    public let isPickerMenuOpen: Bool
    public let highlightedPickerIndex: Int
    public let pickerItems: [LockPickerItem]
    public let resetDialog: ResetKeelDialogState
    public let clockDisplay: LockClockDisplay
    public let unlockMethod: UnlockMethodChoice
    public let autoLockTimeout: AutoLockTimeoutChoice
    public let lockSoundEnabled: Bool
    /// The file of the PIN cannot be read: Keel is locked, and `Try Again` stands in the place of Touch ID.
    public let isPINUnreadable: Bool

    public init(
        isLocked: Bool,
        hasPIN: Bool,
        lockReason: LockTriggerReason?,
        typedPinCount: Int,
        cells: [LockPinCellState],
        areCellsInert: Bool,
        isShaking: Bool,
        failedAttempts: Int,
        remainingLockoutSeconds: Int,
        lockoutUntil: Date?,
        isCapsLockOn: Bool,
        message: LockMessage,
        showTouchIDButton: Bool,
        isTouchIDEnabled: Bool,
        isAuthenticatingBiometrics: Bool,
        focusedControl: LockControlFocus?,
        activeSymbol: String,
        activeSymbolName: String,
        isPickerMenuOpen: Bool,
        highlightedPickerIndex: Int,
        pickerItems: [LockPickerItem],
        resetDialog: ResetKeelDialogState,
        clockDisplay: LockClockDisplay,
        unlockMethod: UnlockMethodChoice,
        autoLockTimeout: AutoLockTimeoutChoice,
        lockSoundEnabled: Bool,
        isPINUnreadable: Bool = false
    ) {
        self.isLocked = isLocked
        self.hasPIN = hasPIN
        self.lockReason = lockReason
        self.typedPinCount = typedPinCount
        self.cells = cells
        self.areCellsInert = areCellsInert
        self.isShaking = isShaking
        self.failedAttempts = failedAttempts
        self.remainingLockoutSeconds = remainingLockoutSeconds
        self.lockoutUntil = lockoutUntil
        self.isCapsLockOn = isCapsLockOn
        self.message = message
        self.showTouchIDButton = showTouchIDButton
        self.isTouchIDEnabled = isTouchIDEnabled
        self.isAuthenticatingBiometrics = isAuthenticatingBiometrics
        self.focusedControl = focusedControl
        self.activeSymbol = activeSymbol
        self.activeSymbolName = activeSymbolName
        self.isPickerMenuOpen = isPickerMenuOpen
        self.highlightedPickerIndex = highlightedPickerIndex
        self.pickerItems = pickerItems
        self.resetDialog = resetDialog
        self.clockDisplay = clockDisplay
        self.unlockMethod = unlockMethod
        self.autoLockTimeout = autoLockTimeout
        self.lockSoundEnabled = lockSoundEnabled
        self.isPINUnreadable = isPINUnreadable
    }

    /// What the lock screen shows when the lock itself gives no answer: closed, with the way to ask again.
    public static func closed(now: Date) -> LockState {
        LockState(
            isLocked: true, hasPIN: true, lockReason: nil, typedPinCount: 0,
            cells: (0..<LockManager.pinLength).map { LockPinCellState(index: $0, isFilled: false, hasCursor: false) },
            areCellsInert: true, isShaking: false, failedAttempts: 0, remainingLockoutSeconds: 0, lockoutUntil: nil,
            isCapsLockOn: false, message: .unreadable, showTouchIDButton: true, isTouchIDEnabled: true,
            isAuthenticatingBiometrics: false, focusedControl: nil,
            activeSymbol: LockSymbolList.fallbackSymbol, activeSymbolName: "", isPickerMenuOpen: false, highlightedPickerIndex: 0,
            pickerItems: [], resetDialog: ResetKeelDialogState(isOpen: false, confirmationText: ""),
            clockDisplay: LockClockDisplay.format(date: now, timeZone: TradeDate.easternTimeZone),
            unlockMethod: .pinOnly, autoLockTimeout: .minutes15, lockSoundEnabled: false, isPINUnreadable: true
        )
    }

    public var isLockedOut: Bool { remainingLockoutSeconds > 0 }
    public var messageText: String { message.text }
    public var messageTone: LockMessageTone { message.tone }

    public var touchIDButtonTitle: String {
        isAuthenticatingBiometrics ? "Touch ID\u{2026}" : "Unlock with Touch ID"
    }

    public var pickerAccessibilityLabel: String {
        "Chart on the lock screen: \(activeSymbol), \(activeSymbolName). Choose a stock"
    }

    /// Underlying main window accessibility tree must be hidden whenever `isLocked` is true (`LOCK6-REVIEW.md` F12, `PLAN.md` A09).
    public var hidesUnderlyingAccessibilityTree: Bool { isLocked }

    /// While locked, all shortcuts and menu items outside `Keel › Lock Keel` and `Quit` are disabled/swallowed (`LOCK-SPEC.md` §6).
    public var swallowsWorkspaceShortcuts: Bool { isLocked }
}

/// Logical key symbols accepted by `LockManager.handleKey(_:)` while Keel is locked.
public enum LockKey: Sendable, Hashable {
    case character(Character)
    case backspace
    case deleteForward
    case tab
    case enter
    case space
    case escape
    case arrowUp
    case arrowDown
    case modifiersOnly
}

/// Platform-neutral keyboard event routed to `LockManager` while the lock cover is active (`lock.js` `key`).
public struct LockKeyEvent: Sendable, Hashable {
    public let key: LockKey
    public let isShift: Bool
    public let isCommand: Bool
    public let isControl: Bool
    public let isOption: Bool
    public let isCapsLockOn: Bool?

    public init(
        key: LockKey,
        isShift: Bool = false,
        isCommand: Bool = false,
        isControl: Bool = false,
        isOption: Bool = false,
        isCapsLockOn: Bool? = nil
    ) {
        self.key = key
        self.isShift = isShift
        self.isCommand = isCommand
        self.isControl = isControl
        self.isOption = isOption
        self.isCapsLockOn = isCapsLockOn
    }

    public var hasCommandControlOrOption: Bool {
        isCommand || isControl || isOption
    }
}

/// Result of dispatching a `LockKeyEvent` to `LockManager`.
public enum LockKeyOutcome: Sendable, Hashable {
    case passThroughWhenUnlocked
    case swallowed
    case unlocked
}

/// Actor coordinating PIN verification (`PBKDF2PinHasher` + `SecretStore`), Touch ID (`BiometricAuth`),
/// 5-attempt exponential lockout (30 s -> 15 m persisted across relaunch), message priority, launch/idle/sleep auto-lock,
/// lock-screen stock picker navigation, and **Forgot PIN? -> Reset Keel** (`LOCK-SPEC.md`, `r13/LOCK-SYMBOLS.md`).
public actor LockManager {
    public static let pinLength = PBKDF2PinHasher.requiredPinLength
    public static let lockoutThresholdAttempts = 5
    public static let initialLockoutSeconds = 30
    public static let maximumLockoutSeconds = 900

    private let diskStore: DiskStore
    private let secretStore: any SecretStore
    private let biometricAuth: any BiometricAuth
    private let clock: any KeelClock
    private let settingsStore: SettingsStore
    public nonisolated let lockSymbolList: LockSymbolList
    private let undoStack: UndoStack?
    private let pinHasher: PBKDF2PinHasher
    private let displayTimeZone: TimeZone

    private var hasLoaded: Bool = false
    private var pinRecord: SaltedPinRecord?
    /// The file of the PIN is there and cannot be read: Keel is locked and takes no PIN until it can.
    private var isPINUnreadable: Bool = false
    private var isLocked: Bool = false
    private var lockReason: LockTriggerReason?
    /// On `clock.uptime`, like the wait after wrong PINs: setting the clock of the Mac changes neither.
    private var lastActivityAt: TimeInterval

    // PIN input & lockout state
    private var typedPin: [Character] = []
    private var failedAttempts: Int = 0
    private var lockoutUntil: Date?
    private var lockoutStartedAt: TimeInterval?
    private var lockoutHadPendingIncorrectPinNotice: Bool = false
    private var transientIssue: LockTransientIssue?
    private var isShaking: Bool = false
    private var isCapsLockOn: Bool = false
    private var isAuthenticatingBiometrics: Bool = false
    private var lockSessionGeneration: UInt64 = 0

    // Focus, stock picker menu & Reset Keel dialog state
    private var focusedControl: LockControlFocus?
    private var isPickerMenuOpen: Bool = false
    private var highlightedPickerIndex: Int = 0
    private var isResetDialogOpen: Bool = false
    private var resetConfirmationText: String = ""

    public init(
        diskStore: DiskStore,
        secretStore: any SecretStore,
        biometricAuth: any BiometricAuth,
        clock: any KeelClock = SystemClock(),
        settingsStore: SettingsStore? = nil,
        lockSymbolList: LockSymbolList? = nil,
        undoStack: UndoStack? = nil,
        pinHasher: PBKDF2PinHasher = PBKDF2PinHasher(),
        displayTimeZone: TimeZone = TradeDate.easternTimeZone
    ) {
        self.diskStore = diskStore
        self.secretStore = secretStore
        self.biometricAuth = biometricAuth
        self.clock = clock
        self.undoStack = undoStack
        self.settingsStore = settingsStore ?? SettingsStore(diskStore: diskStore, undoStack: undoStack)
        self.lockSymbolList = lockSymbolList ?? LockSymbolList(diskStore: diskStore, undoStack: undoStack)
        self.pinHasher = pinHasher
        self.displayTimeZone = displayTimeZone
        self.lastActivityAt = clock.uptime
    }

    // MARK: - Exponential Lockout Curve (`LOCK-SPEC.md` §4, `lock.js` line 37)

    /// Returns the lockout wait duration in seconds after `failedAttempts` consecutive wrong PINs (`5 -> 30 s`, doubling up to `900 s` / 15 min).
    public static func lockoutDurationSeconds(forFailedAttempts failedAttempts: Int) -> Int {
        guard failedAttempts >= lockoutThresholdAttempts else {
            return 0
        }
        let exponent = min(failedAttempts - lockoutThresholdAttempts, 5)
        return min(maximumLockoutSeconds, initialLockoutSeconds * (1 << exponent))
    }

    // MARK: - Launch Initialization & State Snapshot

    /// Loads PIN & lockout state from `SecretStore`, settings, and `LockSymbolList`, locking immediately at launch whenever a PIN exists (`LOCK-SPEC.md` §6).
    @discardableResult
    public func load() async throws(StorageError) -> LockState {
        _ = try await settingsStore.load()
        _ = try await lockSymbolList.load()

        do {
            let record = try secretStore.readCodable(SaltedPinRecord.self, forKey: SecretStoreKeys.pinRecord)
            isPINUnreadable = record.map { !$0.isUsable } ?? false
            pinRecord = isPINUnreadable ? nil : record
        } catch {
            pinRecord = nil
            isPINUnreadable = true
        }
        loadLockout()

        typedPin.removeAll(keepingCapacity: true)
        transientIssue = nil
        isShaking = false
        isCapsLockOn = false
        isAuthenticatingBiometrics = false
        lockSessionGeneration &+= 1
        lockoutHadPendingIncorrectPinNotice = false
        focusedControl = nil
        isPickerMenuOpen = false
        isResetDialogOpen = false
        resetConfirmationText = ""
        lastActivityAt = clock.uptime

        if pinRecord != nil || isPINUnreadable {
            isLocked = true
            lockReason = .launch
        } else {
            isLocked = false
            lockReason = nil
        }
        await lockSymbolList.setEditingLocked(isLocked)
        hasLoaded = true

        reconcileClockTransitions()
        return try await buildState()
    }

    /// `Try Again`: reads the file of the PIN once more when it could not be read.
    @discardableResult
    public func readPINAgain() async throws(StorageError) -> LockState {
        guard isPINUnreadable else { return try await state() }
        return try await load()
    }

    /// Returns the current `LockState`, loading on first access and advancing any expired lockout or elapsed idle auto-lock on `clock`.
    public func state() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        return try await buildState()
    }

    // MARK: - PIN Setup & Change (`LOCK-SPEC.md` §3, `settings.js` line 138)

    /// Configures a new 6-character PIN when no PIN exists yet (fresh install or after **Reset Keel**).
    @discardableResult
    public func setInitialPIN(
        _ newPIN: String,
        confirmation: String? = nil,
        lockImmediately: Bool = false
    ) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        guard pinRecord == nil, !isPINUnreadable else {
            throw .validationFailed("A PIN is already set. Use Change PIN while Keel is unlocked.")
        }
        if let confirmation, newPIN != confirmation {
            throw .validationFailed("The two PIN entries do not match.")
        }
        let record = try pinHasher.hashPin(newPIN, at: clock.now)
        try secretStore.writeCodable(record, forKey: SecretStoreKeys.pinRecord)
        pinRecord = record
        endLockout()
        lastActivityAt = clock.uptime

        if lockImmediately {
            enterLockedState(reason: .manual)
        } else {
            isLocked = false
            lockReason = nil
        }
        await lockSymbolList.setEditingLocked(isLocked)
        return try await buildState()
    }

    /// Changes the 6-character PIN from `Settings › Privacy and Security › Change PIN…` while unlocked (`settings.js` line 138).
    ///
    /// Verifies `currentPIN` first, requires `newPIN == confirmNewPIN`, writes a freshly salted PBKDF2 record, and leaves a non-undoable `.settings` note (`"the PIN cannot be recovered"`).
    @discardableResult
    public func changePIN(
        currentPIN: String,
        newPIN: String,
        confirmNewPIN: String
    ) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard !isLocked else {
            throw .validationFailed("Unlock Keel before changing the PIN.")
        }
        guard let existingRecord = pinRecord else {
            throw .validationFailed("No PIN is set yet.")
        }
        guard PBKDF2PinHasher.verifyPin(currentPIN, against: existingRecord) else {
            throw .validationFailed("Incorrect PIN")
        }
        guard newPIN == confirmNewPIN else {
            throw .validationFailed("The new PIN entries do not match.")
        }
        let updatedRecord = try pinHasher.hashPin(newPIN, at: clock.now)
        try secretStore.writeCodable(updatedRecord, forKey: SecretStoreKeys.pinRecord)
        pinRecord = updatedRecord
        endLockout()
        lastActivityAt = clock.uptime
        lockSessionGeneration &+= 1
        await undoStack?.postNote(in: .settings, text: "PIN changed.", kind: .info)
        return try await buildState()
    }

    // MARK: - Manual, Idle, and Sleep Locking (`LOCK-SPEC.md` §6)

    /// Locks Keel immediately (`⌘L`, toolbar Lock button, or `Keel › Lock Keel`) when a PIN is configured.
    @discardableResult
    public func lock(reason: LockTriggerReason = .manual) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        reconcileClockTransitions()
        guard pinRecord != nil, !isLocked else {
            return false
        }
        enterLockedState(reason: reason)
        await lockSymbolList.setEditingLocked(true)
        return true
    }

    /// Records user keyboard/pointer activity while unlocked so the idle auto-lock timer resets to `clock.now`.
    public func recordUserActivity() async throws(StorageError) {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        if !isLocked {
            lastActivityAt = clock.uptime
        }
    }

    /// Checks whether the `Settings › Privacy and Security › Lock automatically` idle duration has elapsed on `clock`, locking if due.
    @discardableResult
    public func evaluateIdleAutoLock() async throws(StorageError) -> Bool {
        try await ensureLoaded()
        let wasLocked = isLocked
        try await reconcileAutoLockAndLockout()
        return !wasLocked && isLocked
    }

    /// Locks Keel immediately when macOS enters system or display sleep whenever a PIN is configured.
    @discardableResult
    public func handleSystemWillSleep() async throws(StorageError) -> Bool {
        try await lock(reason: .systemSleep)
    }

    // MARK: - Touch ID Unlock (`LOCK-SPEC.md` §3, §4, Rule 15)

    /// Explicitly prompts `BiometricAuth` (`"Unlock with Touch ID"` button).
    ///
    /// Never runs automatically without user interaction (`LOCK-SPEC.md` §3), refuses when `Unlock with` is `PIN only` or during an active PIN lockout (`lock.js` line 56), and sets `"Touch ID did not unlock Keel. Enter your PIN."` on failure/cancellation.
    @discardableResult
    public func requestTouchIDUnlock(localizedReason: String = "Unlock Keel") async throws(StorageError) -> Bool {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return false
        }
        guard currentRemainingLockoutSeconds() == 0, !isPINUnreadable else {
            return false
        }
        let expectedGeneration = lockSessionGeneration
        isAuthenticatingBiometrics = true
        defer {
            if lockSessionGeneration == expectedGeneration {
                isAuthenticatingBiometrics = false
            }
        }

        let settings = try await settingsStore.current()
        guard lockSessionGeneration == expectedGeneration,
              isLocked,
              !isResetDialogOpen,
              currentRemainingLockoutSeconds() == 0,
              settings.unlockMethod == .touchIDOrPIN else {
            return false
        }

        typedPin.removeAll(keepingCapacity: true)
        transientIssue = nil
        isShaking = false
        isPickerMenuOpen = false
        focusedControl = nil

        guard await biometricAuth.isBiometryAvailable() else {
            if lockSessionGeneration == expectedGeneration, isLocked {
                transientIssue = .biometricFailed
            }
            return false
        }
        guard lockSessionGeneration == expectedGeneration,
              isLocked,
              !isResetDialogOpen,
              currentRemainingLockoutSeconds() == 0 else {
            return false
        }

        let outcome = await biometricAuth.authenticate(localizedReason: localizedReason)

        guard lockSessionGeneration == expectedGeneration,
              isLocked,
              !isResetDialogOpen,
              currentRemainingLockoutSeconds() == 0 else {
            return false
        }

        switch outcome {
        case .authenticated:
            completeUnlock()
            await lockSymbolList.setEditingLocked(false)
            return true
        case .cancelled, .failed, .unavailable:
            transientIssue = .biometricFailed
            return false
        }
    }

    // MARK: - PIN Cell Input & 6th-Character Auto-Submit (`LOCK-SPEC.md` §3, §4, `lock.js` `cell`)

    /// Updates the tracked Caps Lock modifier state (`LOCK-SPEC.md` §4, `LOCK6-REVIEW.md` F7).
    @discardableResult
    public func setCapsLock(_ isOn: Bool) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        isCapsLockOn = isOn
        return try await buildState()
    }

    /// Clears the transient post-error cell shake animation flag without altering the `"Incorrect PIN"` message (`lock.js` line 44).
    @discardableResult
    public func clearShakeAnimation() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        isShaking = false
        return try await buildState()
    }

    /// Types a single character into the 6 PIN cells; rejects spaces with `"Spaces can’t be used"` and auto-submits on the 6th character (`LOCK-SPEC.md` §3).
    @discardableResult
    public func enterCharacter(
        _ character: Character,
        capsLock: Bool? = nil
    ) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        if let capsLock {
            isCapsLockOn = capsLock
        }
        guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        if isPickerMenuOpen {
            isPickerMenuOpen = false
        }
        try await applyCharacterToPinCells(character)
        return try await buildState()
    }

    /// Convenience helper feeding characters sequentially as typed keystrokes (stopping as soon as the 6th character auto-submits).
    @discardableResult
    public func enterText(
        _ text: String,
        capsLock: Bool? = nil
    ) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        if let capsLock {
            isCapsLockOn = capsLock
        }
        for ch in text {
            guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
                break
            }
            if isPickerMenuOpen {
                isPickerMenuOpen = false
            }
            let submitted = try await applyCharacterToPinCells(ch)
            if submitted {
                break
            }
        }
        return try await buildState()
    }

    /// Deletes the last typed character from the PIN cells (`Backspace`).
    @discardableResult
    public func deleteBackward(capsLock: Bool? = nil) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        if let capsLock {
            isCapsLockOn = capsLock
        }
        guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        guard currentRemainingLockoutSeconds() == 0 else {
            return try await buildState()
        }
        if !typedPin.isEmpty {
            typedPin.removeLast()
        }
        transientIssue = nil
        isShaking = false
        focusedControl = nil
        return try await buildState()
    }

    // MARK: - Lock Screen Stock Picker (`r13/LOCK-SYMBOLS.md` §2, `LOCK6-REVIEW.md` F1–F8, `lock.js`)

    /// Toggles the Lock Screen stock-picker menu open or closed (allowed during the 5-attempt PIN lockout per `LOCK6-REVIEW.md` F8).
    @discardableResult
    public func toggleStockPickerMenu() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        if isPickerMenuOpen {
            isPickerMenuOpen = false
        } else {
            try await openStockPickerMenuInternal()
        }
        return try await buildState()
    }

    @discardableResult
    public func openStockPickerMenu() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        try await openStockPickerMenuInternal()
        return try await buildState()
    }

    @discardableResult
    public func closeStockPickerMenu() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        isPickerMenuOpen = false
        return try await buildState()
    }

    /// Moves the single shared keyboard/pointer highlight in the open stock-picker menu, wrapping at both ends (`LOCK-SYMBOLS.md` §2).
    @discardableResult
    public func movePickerHighlight(by delta: Int) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, isPickerMenuOpen, !isAuthenticatingBiometrics, !isResetDialogOpen, delta != 0 else {
            return try await buildState()
        }
        let entries = try await lockSymbolList.snapshot().allEntries
        guard !entries.isEmpty else {
            return try await buildState()
        }
        let count = entries.count
        let clampedCurrent = max(0, min(count - 1, highlightedPickerIndex))
        let step = delta > 0 ? 1 : -1
        highlightedPickerIndex = (clampedCurrent + step + count) % count
        return try await buildState()
    }

    /// Updates the single menu highlight on pointer hover (`LOCK6-REVIEW.md` F1).
    @discardableResult
    public func hoverPickerIndex(_ index: Int) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, isPickerMenuOpen, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        let entries = try await lockSymbolList.snapshot().allEntries
        guard (0..<entries.count).contains(index) else {
            return try await buildState()
        }
        highlightedPickerIndex = index
        return try await buildState()
    }

    /// Jumps the open picker highlight to the next symbol starting with `letter` (wrapping around without closing the menu, `LOCK-SYMBOLS.md` §2).
    @discardableResult
    public func jumpPickerHighlight(startingWith letter: Character) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, isPickerMenuOpen, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        try await applyPickerLetterJump(letter)
        return try await buildState()
    }

    /// Chooses the currently highlighted row in the stock-picker menu and closes the menu (`Return`, `Space`, or click).
    @discardableResult
    public func chooseHighlightedPickerStock() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, isPickerMenuOpen, !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        let entries = try await lockSymbolList.snapshot().allEntries
        guard (0..<entries.count).contains(highlightedPickerIndex) else {
            return try await buildState()
        }
        _ = try await lockSymbolList.chooseLockSymbol(entries[highlightedPickerIndex].symbol)
        isPickerMenuOpen = false
        return try await buildState()
    }

    /// Directly chooses `symbol` from the lock-screen picker list (works while locked and during PIN lockout; never adds new symbols).
    @discardableResult
    public func choosePickerStock(symbol: String) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard !isAuthenticatingBiometrics, !isResetDialogOpen else {
            return try await buildState()
        }
        _ = try await lockSymbolList.chooseLockSymbol(symbol)
        isPickerMenuOpen = false
        return try await buildState()
    }

    // MARK: - Unified Keyboard Router While Locked (`lock.js` `key`, `LOCK-SPEC.md` §6)

    /// Routes every key press while locked (`lock.js` lines 70–92):
    /// - Updates Caps Lock state before menu/focus/cell handling (`LOCK6-REVIEW.md` F7).
    /// - When Reset dialog is open: `Escape` cancels it; other keys stay inside the confirmation field.
    /// - When Stock Picker menu is open: `Escape` closes, `↑/↓` wrap highlight, `Enter/Space` chooses, `a–z` jumps highlight to next matching symbol, and `0–9` closes the menu and passes straight through to PIN cells (honoring lockout if active).
    /// - Swallows all `⌘`/`⌃`/`⌥` shortcuts (`LOCK-SPEC.md` §6).
    /// - Cycles `Tab` / `Shift+Tab` across `[PIN cells, Picker, Touch ID (when enabled), Forgot PIN?]` and activates focused buttons on `Enter`/`Space`.
    public func handleKey(_ event: LockKeyEvent) async throws(StorageError) -> LockKeyOutcome {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked else {
            return .passThroughWhenUnlocked
        }

        if let caps = event.isCapsLockOn {
            isCapsLockOn = caps
        }
        let canonicalKey = Self.canonicalizeKey(event.key)

        if isResetDialogOpen {
            if canonicalKey == .escape && !event.hasCommandControlOrOption {
                isResetDialogOpen = false
                resetConfirmationText = ""
            }
            return .swallowed
        }

        if isPickerMenuOpen {
            if event.hasCommandControlOrOption {
                return .swallowed
            }
            switch canonicalKey {
            case .escape:
                isPickerMenuOpen = false
            case .arrowDown:
                _ = try await movePickerHighlight(by: 1)
            case .arrowUp:
                _ = try await movePickerHighlight(by: -1)
            case .enter, .space:
                _ = try await chooseHighlightedPickerStock()
            case .character(let ch):
                if ch.isASCII && ch.isNumber {
                    isPickerMenuOpen = false
                    _ = try await applyCharacterToPinCells(ch)
                    return isLocked ? .swallowed : .unlocked
                } else if ch.isASCII && ch.isLetter {
                    try await applyPickerLetterJump(ch)
                }
            default:
                break
            }
            return .swallowed
        }

        // Swallow every Command, Control, or Option shortcut while locked (`LOCK-SPEC.md` §6).
        if event.hasCommandControlOrOption {
            return .swallowed
        }

        guard !isAuthenticatingBiometrics else {
            return .swallowed
        }

        switch canonicalKey {
        case .modifiersOnly:
            return .swallowed

        case .tab:
            let ring = try await focusRing()
            let sanitizedCurrent: LockControlFocus? = ring.contains(focusedControl) ? focusedControl : nil
            let currentIndex = ring.firstIndex(of: sanitizedCurrent) ?? 0
            let nextIndex: Int
            if event.isShift {
                nextIndex = (currentIndex + ring.count - 1) % ring.count
            } else {
                nextIndex = (currentIndex + 1) % ring.count
            }
            focusedControl = ring[nextIndex]
            return .swallowed

        case .enter:
            let ring = try await focusRing()
            if let focused = focusedControl, ring.contains(focused) {
                return try await activateFocusedControl(focused)
            }
            return .swallowed

        case .space:
            let ring = try await focusRing()
            if let focused = focusedControl, ring.contains(focused) {
                return try await activateFocusedControl(focused)
            }
            _ = try await applyCharacterToPinCells(" ")
            return .swallowed

        case .escape:
            if focusedControl != nil {
                focusedControl = nil
            }
            return .swallowed

        case .backspace:
            _ = try await deleteBackward()
            return .swallowed

        case .deleteForward, .arrowUp, .arrowDown:
            return .swallowed

        case .character(let ch):
            _ = try await applyCharacterToPinCells(ch)
            return isLocked ? .swallowed : .unlocked
        }
    }

    // MARK: - Forgot PIN? -> Reset Keel (`LOCK-SPEC.md` §5, `lock.html` lines 11–18)

    /// Opens the **Reset Keel?** confirmation sheet (`Forgot PIN?` link, usable even during a 15-minute lockout).
    @discardableResult
    public func openResetDialog() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isLocked, !isAuthenticatingBiometrics else {
            return try await buildState()
        }
        isPickerMenuOpen = false
        isResetDialogOpen = true
        resetConfirmationText = ""
        return try await buildState()
    }

    /// Updates the text typed into the `"Type RESET to confirm"` confirmation field.
    @discardableResult
    public func updateResetConfirmationText(_ text: String) async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        guard isResetDialogOpen else {
            return try await buildState()
        }
        resetConfirmationText = text
        return try await buildState()
    }

    /// Cancels and closes the **Reset Keel?** dialog without touching disk or PIN state.
    @discardableResult
    public func cancelResetDialog() async throws(StorageError) -> LockState {
        try await ensureLoaded()
        try await reconcileAutoLockAndLockout()
        isResetDialogOpen = false
        resetConfirmationText = ""
        return try await buildState()
    }

    /// Executes **Reset Keel** if and only if the open dialog's confirmation field equals `"RESET"` (`LOCK-SPEC.md` §5).
    ///
    /// Wipes `config/` (`settings.json`), `caches/` (`contracts.json`, `market-rules.json`, `lock-bars.json`), `logs/`,
    /// and `SecretStore` PIN + lockout records while keeping `data/` (`watchlists.json`, `alerts.json`, `notifications.json`,
    /// `lock-symbols.json`, `ledger/`) completely intact.
    @discardableResult
    public func confirmResetKeel() async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard isResetDialogOpen,
              resetConfirmationText == ResetKeelDialogState.requiredConfirmationToken else {
            return false
        }
        try await performResetKeel()
        return true
    }

    /// Convenience one-step **Reset Keel** entry point requiring exact `"RESET"` confirmation text (`LOCK-SPEC.md` §5).
    @discardableResult
    public func resetKeel(confirmationText: String) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard confirmationText == ResetKeelDialogState.requiredConfirmationToken else {
            return false
        }
        try await performResetKeel()
        return true
    }

    // MARK: - Internal Mechanics

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoaded else { return }
        _ = try await load()
    }

    private func reconcileAutoLockAndLockout() async throws(StorageError) {
        reconcileClockTransitions()
        if !isLocked, pinRecord != nil {
            let settings = try await settingsStore.current()
            if let timeoutSeconds = settings.autoLockTimeout.durationSeconds,
               clock.uptime - lastActivityAt >= timeoutSeconds {
                enterLockedState(reason: .idleTimeout)
                await lockSymbolList.setEditingLocked(true)
            }
        }
    }

    private func reconcileClockTransitions() {
        guard lockoutStartedAt != nil, currentRemainingLockoutSeconds() == 0 else { return }
        lockoutUntil = nil
        lockoutStartedAt = nil
        // Once the lockout countdown finishes, clear the pre-lockout "Incorrect PIN" notice while keeping
        // failedAttempts persisted so another immediate wrong PIN doubles the wait (`lock.js` line 40).
        if lockoutHadPendingIncorrectPinNotice && transientIssue == .incorrectPIN {
            transientIssue = nil
        }
        lockoutHadPendingIncorrectPinNotice = false
        isShaking = false
        persistLockout()
    }

    private func currentRemainingLockoutSeconds() -> Int {
        guard let started = lockoutStartedAt else { return 0 }
        let rest = started + TimeInterval(Self.lockoutDurationSeconds(forFailedAttempts: failedAttempts)) - clock.uptime
        return max(0, Int(((rest * 1_000).rounded() / 1_000).rounded(.up)))
    }

    /// The wait goes on where it was, on the clock that nobody can set. After a restart of the Mac that clock starts again at
    /// zero: what it shows then has surely passed.
    private func loadLockout() {
        failedAttempts = 0
        lockoutUntil = nil
        lockoutStartedAt = nil
        // Without the PIN nothing can be typed; `Try Again` comes back here.
        guard !isPINUnreadable else { return }
        let record: PersistedLockoutRecord?
        do {
            record = try secretStore.readCodable(PersistedLockoutRecord.self, forKey: SecretStoreKeys.lockoutRecord)
            if let record, !record.isUsable {
                throw StorageError.corruptedData(path: SecretStoreKeys.lockoutRecord, detail: "numbers that Keel does not write")
            }
        } catch {
            // Nobody knows how many wrong PINs there were: as many as it takes to wait.
            failedAttempts = Self.lockoutThresholdAttempts
            startLockout(passed: 0)
            return
        }
        guard let record else { return }
        failedAttempts = max(0, record.failedAttempts)
        guard let until = record.lockoutUntil else { return }
        guard failedAttempts >= Self.lockoutThresholdAttempts else { return persistLockout() }
        if let started = record.startedAtUptime {
            startLockout(passed: clock.uptime >= started ? clock.uptime - started : clock.uptime)
        } else {
            // Written by a Keel that knew only the clock of the Mac.
            let wait = TimeInterval(Self.lockoutDurationSeconds(forFailedAttempts: failedAttempts))
            startLockout(passed: wait - min(wait, max(0, until.timeIntervalSince(clock.now))))
        }
    }

    private func startLockout(passed: TimeInterval) {
        let wait = TimeInterval(Self.lockoutDurationSeconds(forFailedAttempts: failedAttempts))
        lockoutStartedAt = clock.uptime - passed
        lockoutUntil = clock.now.addingTimeInterval(wait - passed)
        persistLockout()
    }

    /// A count that cannot be written does not stop the lock: it goes on in memory.
    private func persistLockout() {
        try? secretStore.writeCodable(
            PersistedLockoutRecord(failedAttempts: failedAttempts, lockoutUntil: lockoutUntil, startedAtUptime: lockoutStartedAt),
            forKey: SecretStoreKeys.lockoutRecord
        )
    }

    private func endLockout() {
        failedAttempts = 0
        lockoutUntil = nil
        lockoutStartedAt = nil
        lockoutHadPendingIncorrectPinNotice = false
        try? secretStore.removeValue(forKey: SecretStoreKeys.lockoutRecord)
    }

    private func enterLockedState(reason: LockTriggerReason) {
        isLocked = true
        lockReason = reason
        lockSessionGeneration &+= 1
        isAuthenticatingBiometrics = false
        typedPin.removeAll(keepingCapacity: true)
        transientIssue = nil
        isShaking = false
        focusedControl = nil
        isPickerMenuOpen = false
        isResetDialogOpen = false
        resetConfirmationText = ""
    }

    private func completeUnlock() {
        isLocked = false
        lockReason = nil
        lockSessionGeneration &+= 1
        isAuthenticatingBiometrics = false
        endLockout()
        typedPin.removeAll(keepingCapacity: true)
        transientIssue = nil
        isShaking = false
        isCapsLockOn = false
        focusedControl = nil
        isPickerMenuOpen = false
        isResetDialogOpen = false
        resetConfirmationText = ""
        lastActivityAt = clock.uptime
    }

    /// Returns `true` when the character caused a 6th-character PIN submission (either unlocking or recording a wrong attempt).
    @discardableResult
    private func applyCharacterToPinCells(_ character: Character) async throws(StorageError) -> Bool {
        guard currentRemainingLockoutSeconds() == 0, !isPINUnreadable else {
            return false
        }
        if character.isNewline
            || character.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return false
        }
        if character == " " || character.isWhitespace {
            transientIssue = .spacesNotAllowed
            isShaking = false
            return false
        }
        let nfc = String(character).precomposedStringWithCanonicalMapping
        guard nfc.count == 1,
              let canonicalChar = nfc.first,
              PBKDF2PinHasher.isAllowedPinCharacter(canonicalChar) else {
            return false
        }

        typedPin.append(canonicalChar)
        transientIssue = nil
        isShaking = false
        focusedControl = nil

        guard typedPin.count >= Self.pinLength else {
            return false
        }

        let candidate = String(typedPin.prefix(Self.pinLength))
        typedPin.removeAll(keepingCapacity: true)

        if let record = pinRecord, PBKDF2PinHasher.verifyPin(candidate, against: record) {
            completeUnlock()
            await lockSymbolList.setEditingLocked(false)
        } else {
            recordWrongPinAttempt()
        }
        return true
    }

    private func recordWrongPinAttempt() {
        failedAttempts += 1
        transientIssue = .incorrectPIN
        isShaking = true
        if Self.lockoutDurationSeconds(forFailedAttempts: failedAttempts) > 0 {
            lockoutHadPendingIncorrectPinNotice = true
            if focusedControl == .touchID {
                focusedControl = nil
            }
            startLockout(passed: 0)
        } else {
            lockoutUntil = nil
            lockoutStartedAt = nil
            lockoutHadPendingIncorrectPinNotice = false
            persistLockout()
        }
    }

    private func openStockPickerMenuInternal() async throws(StorageError) {
        let snap = try await lockSymbolList.snapshot()
        let entries = snap.allEntries
        if let activeIdx = entries.firstIndex(where: { $0.symbol == snap.activeSymbol }) {
            highlightedPickerIndex = activeIdx
        } else {
            highlightedPickerIndex = 0
        }
        if focusedControl != nil && focusedControl != .stockPicker {
            focusedControl = nil
        }
        isPickerMenuOpen = true
    }

    private func applyPickerLetterJump(_ rawLetter: Character) async throws(StorageError) {
        let upperTarget = String(rawLetter).uppercased()
        guard upperTarget.count == 1 else { return }
        let entries = try await lockSymbolList.snapshot().allEntries
        let count = entries.count
        guard count > 0 else { return }
        let start = max(0, min(count - 1, highlightedPickerIndex))
        for offset in 1...count {
            let candidateIndex = (start + offset) % count
            if entries[candidateIndex].symbol.hasPrefix(upperTarget) {
                highlightedPickerIndex = candidateIndex
                break
            }
        }
    }

    private func focusRing() async throws(StorageError) -> [LockControlFocus?] {
        let settings = try await settingsStore.current()
        let biometryAvailable = await biometricAuth.isBiometryAvailable()
        let includeTouchID = (settings.unlockMethod == .touchIDOrPIN)
            && biometryAvailable
            && (currentRemainingLockoutSeconds() == 0)
            || isPINUnreadable
        var ring: [LockControlFocus?] = [nil, .stockPicker]
        if includeTouchID {
            ring.append(.touchID)
        }
        ring.append(.forgotPIN)
        return ring
    }

    private func activateFocusedControl(_ control: LockControlFocus) async throws(StorageError) -> LockKeyOutcome {
        switch control {
        case .stockPicker:
            _ = try await toggleStockPickerMenu()
            return .swallowed
        case .touchID where isPINUnreadable:
            return try await readPINAgain().isLocked ? .swallowed : .unlocked
        case .touchID:
            let unlocked = try await requestTouchIDUnlock()
            return unlocked ? .unlocked : .swallowed
        case .forgotPIN:
            _ = try await openResetDialog()
            return .swallowed
        }
    }

    private func performResetKeel() async throws(StorageError) {
        // The PIN goes first: when its file cannot be deleted, Keel stays locked and everything is as it was.
        do {
            try secretStore.removeAllValues()
        } catch {
            isResetDialogOpen = false
            resetConfirmationText = ""
            transientIssue = .notReset
            throw error
        }
        await settingsStore.beginAgain()
        try? await diskStore.resetConfigurationAndCaches()
        await undoStack?.clearAll()

        lockSessionGeneration &+= 1
        pinRecord = nil
        isPINUnreadable = false
        isLocked = false
        lockReason = nil
        endLockout()
        typedPin.removeAll(keepingCapacity: true)
        transientIssue = nil
        isShaking = false
        isCapsLockOn = false
        isAuthenticatingBiometrics = false
        focusedControl = nil
        isPickerMenuOpen = false
        isResetDialogOpen = false
        resetConfirmationText = ""
        lastActivityAt = clock.uptime

        await lockSymbolList.setEditingLocked(false)
        _ = try await lockSymbolList.load()
    }

    private static func canonicalizeKey(_ key: LockKey) -> LockKey {
        guard case .character(let ch) = key else {
            return key
        }
        switch ch {
        case " ":
            return .space
        case "\t":
            return .tab
        case "\r", "\n", "\r\n":
            return .enter
        case "\u{1B}":
            return .escape
        case "\u{7F}", "\u{08}":
            return .backspace
        default:
            return key
        }
    }

    private func buildState() async throws(StorageError) -> LockState {
        let settings = try await settingsStore.current()
        let symbolSnapshot = try await lockSymbolList.snapshot()
        let entries = symbolSnapshot.allEntries
        let clampedHighlight = entries.isEmpty
            ? 0
            : max(0, min(entries.count - 1, highlightedPickerIndex))

        let waitSeconds = currentRemainingLockoutSeconds()
        let isWaiting = waitSeconds > 0
        let filledCount = typedPin.count
        let biometryAvailable = await biometricAuth.isBiometryAvailable()
        let showTouchID = (settings.unlockMethod == .touchIDOrPIN) && biometryAvailable || isPINUnreadable
        let sanitizedFocus = (focusedControl == .touchID && (!showTouchID || isWaiting)) ? nil : focusedControl
        let effectiveFocus = isPickerMenuOpen ? nil : sanitizedFocus

        let cells = (0..<Self.pinLength).map { index in
            let isFilled = index < filledCount
            let hasCursor = isLocked
                && !isPINUnreadable
                && (index == filledCount)
                && !isWaiting
                && !isAuthenticatingBiometrics
                && !isPickerMenuOpen
                && (effectiveFocus == nil)
                && !isResetDialogOpen
            return LockPinCellState(index: index, isFilled: isFilled, hasCursor: hasCursor)
        }

        let resolvedMessage = Self.resolveMessage(
            remainingLockoutSeconds: waitSeconds,
            transientIssue: transientIssue,
            isCapsLockOn: isCapsLockOn,
            isPINUnreadable: isPINUnreadable
        )

        return LockState(
            isLocked: isLocked,
            hasPIN: pinRecord != nil || isPINUnreadable,
            lockReason: isLocked ? lockReason : nil,
            typedPinCount: filledCount,
            cells: cells,
            areCellsInert: !isLocked || isWaiting || isAuthenticatingBiometrics || isPINUnreadable,
            isShaking: isShaking,
            failedAttempts: failedAttempts,
            remainingLockoutSeconds: waitSeconds,
            lockoutUntil: isWaiting ? lockoutUntil : nil,
            isCapsLockOn: isCapsLockOn,
            message: resolvedMessage,
            showTouchIDButton: showTouchID,
            isTouchIDEnabled: isLocked && showTouchID && !isWaiting && !isAuthenticatingBiometrics,
            isAuthenticatingBiometrics: isAuthenticatingBiometrics,
            focusedControl: effectiveFocus,
            activeSymbol: symbolSnapshot.activeSymbol,
            activeSymbolName: symbolSnapshot.activeEntry.name,
            isPickerMenuOpen: isPickerMenuOpen,
            highlightedPickerIndex: clampedHighlight,
            pickerItems: symbolSnapshot.pickerItems(highlightedIndex: isPickerMenuOpen ? clampedHighlight : nil),
            resetDialog: ResetKeelDialogState(
                isOpen: isResetDialogOpen,
                confirmationText: resetConfirmationText
            ),
            clockDisplay: LockClockDisplay.format(date: clock.now, timeZone: displayTimeZone),
            unlockMethod: settings.unlockMethod,
            autoLockTimeout: settings.autoLockTimeout,
            lockSoundEnabled: settings.lockSoundEnabled,
            isPINUnreadable: isPINUnreadable
        )
    }

    internal static func resolveMessage(
        remainingLockoutSeconds: Int,
        transientIssue: LockTransientIssue?,
        isCapsLockOn: Bool,
        isPINUnreadable: Bool = false
    ) -> LockMessage {
        if transientIssue == .notReset {
            return .notReset
        }
        if isPINUnreadable {
            return .unreadable
        }
        if remainingLockoutSeconds > 0 {
            return .lockout(remainingSeconds: remainingLockoutSeconds)
        }
        if transientIssue == .incorrectPIN {
            return .incorrectPIN
        }
        if isCapsLockOn {
            return .capsLockOn
        }
        if transientIssue == .spacesNotAllowed {
            return .spacesNotAllowed
        }
        if transientIssue == .biometricFailed {
            return .biometricFailed
        }
        return .prompt
    }
}
