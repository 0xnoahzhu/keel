import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import KeelDomain
import Security
import Synchronization

/// Well-known secret storage keys wiped on **Forgot PIN? -> Reset Keel** (`LOCK-SPEC.md` §5, `PLAN.md` §1.5).
public enum SecretStoreKeys {
    public static let pinRecord = "keel.lock.pin-record"
    public static let lockoutRecord = "keel.lock.lockout-state"
}

/// Abstract secret persistence boundary isolating macOS Keychain from deterministic unit tests and headless snapshots (Rule 15).
public protocol SecretStore: Sendable {
    func readData(forKey key: String) throws(StorageError) -> Data?
    func writeData(_ data: Data, forKey key: String) throws(StorageError)
    func removeValue(forKey key: String) throws(StorageError)
    func removeAllValues() throws(StorageError)
}

extension SecretStore {
    /// Decodes a JSON-encoded secret record for `key`, returning `nil` if absent.
    public func readCodable<T: Decodable>(_ type: T.Type, forKey key: String) throws(StorageError) -> T? {
        guard let raw = try readData(forKey: key) else {
            return nil
        }
        do {
            return try DiskStore.makeJSONDecoder().decode(T.self, from: raw)
        } catch {
            throw .corruptedData(path: "secret:\(key)", detail: error.localizedDescription)
        }
    }

    /// Atomically encodes and stores a JSON secret record under `key`.
    public func writeCodable<T: Encodable>(_ value: T, forKey key: String) throws(StorageError) {
        let encoded: Data
        do {
            encoded = try DiskStore.makeJSONEncoder(prettyPrinted: false).encode(value)
        } catch {
            throw .corruptedData(path: "secret:\(key)", detail: error.localizedDescription)
        }
        try writeData(encoded, forKey: key)
    }
}

/// Silent in-memory `SecretStore` for unit tests and `--snapshot` mode (Rule 15: zero macOS Keychain prompts or disk side effects).
public final class InMemorySecretStore: SecretStore, Sendable {
    private let entries: Mutex<[String: Data]>

    public init(initialEntries: [String: Data] = [:]) {
        self.entries = Mutex(initialEntries)
    }

    public func readData(forKey key: String) throws(StorageError) -> Data? {
        let cleaned = try Self.validateKey(key)
        return entries.withLock { $0[cleaned] }
    }

    public func writeData(_ data: Data, forKey key: String) throws(StorageError) {
        let cleaned = try Self.validateKey(key)
        entries.withLock { $0[cleaned] = data }
    }

    public func removeValue(forKey key: String) throws(StorageError) {
        let cleaned = try Self.validateKey(key)
        _ = entries.withLock { $0.removeValue(forKey: cleaned) }
    }

    public func removeAllValues() throws(StorageError) {
        entries.withLock { $0.removeAll() }
    }

    /// Returns all currently stored secret keys (for deterministic test inspection).
    public var allKeys: Set<String> {
        entries.withLock { Set($0.keys) }
    }

    /// Returns whether `key` currently holds stored secret bytes.
    public func containsValue(forKey key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.withLock { $0[trimmed] != nil }
    }

    /// Returns an immutable copy of all stored key/data pairs (useful for simulating app relaunch).
    public func snapshotEntries() -> [String: Data] {
        entries.withLock { $0 }
    }

    private static func validateKey(_ raw: String) throws(StorageError) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .invalidPathComponent("SecretStore key must not be empty.")
        }
        return trimmed
    }
}

/// Production macOS Keychain `SecretStore` scoped to an application service identifier.
///
/// Never instantiated or called in unit tests or headless `--snapshot` runs (Rule 15).
public struct KeychainSecretStore: SecretStore, Sendable {
    public let service: String

    public init(service: String = "app.keel.macos.lock") {
        let trimmed = service.trimmingCharacters(in: .whitespacesAndNewlines)
        self.service = trimmed.isEmpty ? "app.keel.macos.lock" : trimmed
    }

    public func readData(forKey key: String) throws(StorageError) -> Data? {
        let account = try validateKey(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw .ioFailure(path: "keychain:\(service)/\(account)", detail: "OSStatus \(status)")
        }
        guard let data = item as? Data else {
            throw .corruptedData(path: "keychain:\(service)/\(account)", detail: "Unexpected Keychain payload type.")
        }
        return data
    }

    public func writeData(_ data: Data, forKey key: String) throws(StorageError) {
        let account = try validateKey(key)
        let lookupQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(lookupQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw .ioFailure(path: "keychain:\(service)/\(account)", detail: "OSStatus \(updateStatus)")
        }

        var addQuery = lookupQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw .ioFailure(path: "keychain:\(service)/\(account)", detail: "OSStatus \(addStatus)")
        }
    }

    public func removeValue(forKey key: String) throws(StorageError) {
        let account = try validateKey(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .ioFailure(path: "keychain:\(service)/\(account)", detail: "OSStatus \(status)")
        }
    }

    public func removeAllValues() throws(StorageError) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        // On macOS file-based Keychain, SecItemDelete without looping removes only the first matching entry.
        for _ in 0..<256 {
            let status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound {
                return
            }
            if status != errSecSuccess {
                throw .ioFailure(path: "keychain:\(service)", detail: "OSStatus \(status)")
            }
        }
    }

    private func validateKey(_ raw: String) throws(StorageError) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .invalidPathComponent("Keychain account key must not be empty.")
        }
        return trimmed
    }
}

/// Validation failure reasons for a 6-character Keel PIN (`LOCK-SPEC.md` §3, §4, `lock.js`).
public enum PinFormatIssue: Error, Sendable, Hashable, CustomStringConvertible {
    case spacesNotAllowed
    case controlCharactersNotAllowed
    case invalidLength(expected: Int, actual: Int)

    public var description: String {
        switch self {
        case .spacesNotAllowed:
            return "Spaces can\u{2019}t be used"
        case .controlCharactersNotAllowed:
            return "Control characters can\u{2019}t be used"
        case .invalidLength:
            return "Enter 6-character PIN"
        }
    }
}

/// Salted PBKDF2-HMAC-SHA256 verifier persisted inside `SecretStore` (never storing the plaintext PIN).
public struct SaltedPinRecord: Sendable, Hashable, Codable {
    public static let algorithmIdentifier = "pbkdf2-hmac-sha256"

    public let algorithm: String
    public let iterations: Int
    public let salt: Data
    public let derivedKey: Data
    public let updatedAt: Date

    public init(
        algorithm: String = SaltedPinRecord.algorithmIdentifier,
        iterations: Int,
        salt: Data,
        derivedKey: Data,
        updatedAt: Date
    ) {
        self.algorithm = algorithm
        self.iterations = iterations
        self.salt = salt
        self.derivedKey = derivedKey
        self.updatedAt = updatedAt
    }
}

/// Exponential lockout state persisted in `SecretStore` so app restarts cannot clear failed-attempt counters (`LOCK-SPEC.md` §4).
public struct PersistedLockoutRecord: Sendable, Hashable, Codable {
    public let failedAttempts: Int
    public let lockoutUntil: Date?
    /// `KeelClock.uptime` when the wait began. A record from before `A36` has none.
    public let startedAtUptime: TimeInterval?

    public init(failedAttempts: Int, lockoutUntil: Date?, startedAtUptime: TimeInterval? = nil) {
        self.startedAtUptime = startedAtUptime
        self.failedAttempts = max(0, failedAttempts)
        self.lockoutUntil = lockoutUntil
    }
}

/// Salted PBKDF2-HMAC-SHA256 6-character PIN hasher and constant-time verifier (`LOCK-SPEC.md` §3).
public struct PBKDF2PinHasher: Sendable, Hashable {
    public static let requiredPinLength = 6
    public static let defaultIterations = 210_000
    public static let minimumIterations = 10_000
    public static let saltByteCount = 32
    public static let derivedKeyByteCount = 32

    public let iterations: Int

    public init(iterations: Int = PBKDF2PinHasher.defaultIterations) {
        self.iterations = max(Self.minimumIterations, iterations)
    }

    /// Returns whether `character` is a single allowed PIN character (printable letter, digit, or symbol; never space or control).
    public static func isAllowedPinCharacter(_ character: Character) -> Bool {
        if character == " " {
            return false
        }
        if character.isWhitespace || character.isNewline {
            return false
        }
        for scalar in character.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return false
            }
        }
        return true
    }

    /// Validates that `pin` contains no spaces or control characters and consists of exactly 6 characters (`LOCK-SPEC.md` §3).
    public static func validatePin(_ pin: String) throws(PinFormatIssue) {
        let normalized = pin.precomposedStringWithCanonicalMapping
        if normalized.contains(" ") {
            throw .spacesNotAllowed
        }
        for ch in normalized {
            if !isAllowedPinCharacter(ch) {
                if ch.isNewline || ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    throw .controlCharactersNotAllowed
                }
                if ch.isWhitespace {
                    throw .spacesNotAllowed
                }
                throw .controlCharactersNotAllowed
            }
        }
        let characterCount = normalized.count
        guard characterCount == requiredPinLength else {
            throw .invalidLength(expected: requiredPinLength, actual: characterCount)
        }
    }

    /// Generates a cryptographically random 256-bit salt using `CryptoKit` and derives a 256-bit PBKDF2-HMAC-SHA256 verifier.
    public func hashPin(
        _ pin: String,
        salt explicitSalt: Data? = nil,
        at timestamp: Date
    ) throws(StorageError) -> SaltedPinRecord {
        let normalizedPin = pin.precomposedStringWithCanonicalMapping
        do {
            try Self.validatePin(normalizedPin)
        } catch {
            throw .validationFailed(error.description)
        }

        let saltData: Data
        if let explicitSalt {
            guard explicitSalt.count >= 16 else {
                throw .validationFailed("PBKDF2 salt must be at least 16 bytes.")
            }
            saltData = explicitSalt
        } else {
            let randomKey = SymmetricKey(size: .bits256)
            saltData = randomKey.withUnsafeBytes { Data($0) }
        }

        let derived = try Self.derivePBKDF2SHA256(
            password: Data(normalizedPin.utf8),
            salt: saltData,
            iterations: iterations,
            keyByteCount: Self.derivedKeyByteCount
        )
        return SaltedPinRecord(
            algorithm: SaltedPinRecord.algorithmIdentifier,
            iterations: iterations,
            salt: saltData,
            derivedKey: derived,
            updatedAt: timestamp
        )
    }

    /// Verifies `candidate` against `record` using PBKDF2-HMAC-SHA256 and constant-time digest comparison.
    public static func verifyPin(_ candidate: String, against record: SaltedPinRecord) -> Bool {
        guard record.algorithm == SaltedPinRecord.algorithmIdentifier,
              record.iterations >= minimumIterations,
              !record.salt.isEmpty,
              !record.derivedKey.isEmpty else {
            return false
        }
        let normalizedCandidate = candidate.precomposedStringWithCanonicalMapping
        do {
            try validatePin(normalizedCandidate)
        } catch {
            return false
        }
        guard let derived = try? derivePBKDF2SHA256(
            password: Data(normalizedCandidate.utf8),
            salt: record.salt,
            iterations: record.iterations,
            keyByteCount: record.derivedKey.count
        ) else {
            return false
        }
        return constantTimeEqual(derived, record.derivedKey)
    }

    /// Low-level RFC 8018 PBKDF2-HMAC-SHA256 derivation exposed `internal` for vector testing.
    internal static func derivePBKDF2SHA256(
        password: Data,
        salt: Data,
        iterations: Int,
        keyByteCount: Int
    ) throws(StorageError) -> Data {
        guard iterations > 0, keyByteCount > 0, !salt.isEmpty else {
            throw .validationFailed("Invalid PBKDF2 parameters.")
        }
        var derivedBytes = [UInt8](repeating: 0, count: keyByteCount)
        let passwordBytes = [UInt8](password)
        let saltBytes = [UInt8](salt)

        let status: Int32 = derivedBytes.withUnsafeMutableBufferPointer { derivedBuf in
            saltBytes.withUnsafeBufferPointer { saltBuf in
                if passwordBytes.isEmpty {
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        nil,
                        0,
                        saltBuf.baseAddress,
                        saltBuf.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBuf.baseAddress,
                        derivedBuf.count
                    )
                } else {
                    return passwordBytes.withUnsafeBytes { rawPasswordBuf in
                        let charPtr = rawPasswordBuf.baseAddress?.assumingMemoryBound(to: Int8.self)
                        return CCKeyDerivationPBKDF(
                            CCPBKDFAlgorithm(kCCPBKDF2),
                            charPtr,
                            rawPasswordBuf.count,
                            saltBuf.baseAddress,
                            saltBuf.count,
                            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                            UInt32(iterations),
                            derivedBuf.baseAddress,
                            derivedBuf.count
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else {
            throw .validationFailed("PBKDF2 key derivation failed with CommonCrypto status \(status).")
        }
        return Data(derivedBytes)
    }

    /// Constant-time byte comparison backed by both `CryptoKit` `HMAC<SHA256>` MAC equality and branchless XOR reduction.
    internal static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        var xorAccumulator: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            xorAccumulator |= (a ^ b)
        }
        let comparisonKey = SymmetricKey(size: .bits256)
        let lhsMac = HMAC<SHA256>.authenticationCode(for: lhs, using: comparisonKey)
        let rhsMac = HMAC<SHA256>.authenticationCode(for: rhs, using: comparisonKey)
        return xorAccumulator == 0 && (lhsMac == rhsMac)
    }
}

/// Outcome of an explicit macOS Touch ID unlock request (`LOCK-SPEC.md` §3, §4).
public enum BiometricAuthResult: Sendable, Hashable {
    case authenticated
    case cancelled
    case failed(reason: String? = nil)
    case unavailable
}

/// Biometric authentication boundary isolating `LocalAuthentication` Touch ID prompts from tests and snapshots (Rule 15).
public protocol BiometricAuth: Sendable {
    /// Whether biometric authentication (Touch ID) is currently enrolled and available on this Mac.
    func isBiometryAvailable() async -> Bool

    /// Requests an explicit Touch ID verification from the user (`LOCK-SPEC.md` §3: never invoked automatically without user click).
    func authenticate(localizedReason: String) async -> BiometricAuthResult
}

/// Silent in-memory `BiometricAuth` mock for deterministic unit tests and headless `--snapshot` runs (Rule 15).
public final class MockBiometricAuth: BiometricAuth, Sendable {
    private struct State: Sendable {
        var isAvailable: Bool
        var defaultResult: BiometricAuthResult
        var queuedResults: [BiometricAuthResult]
        var availabilityCheckCount: Int = 0
        var authenticateCallCount: Int = 0
        var lastLocalizedReason: String?
    }

    private let state: Mutex<State>

    public init(
        isAvailable: Bool = true,
        defaultResult: BiometricAuthResult = .authenticated,
        queuedResults: [BiometricAuthResult] = []
    ) {
        self.state = Mutex(
            State(
                isAvailable: isAvailable,
                defaultResult: defaultResult,
                queuedResults: queuedResults
            )
        )
    }

    public func setAvailable(_ available: Bool) {
        state.withLock { $0.isAvailable = available }
    }

    public func setDefaultResult(_ result: BiometricAuthResult) {
        state.withLock { $0.defaultResult = result }
    }

    public func enqueueResult(_ result: BiometricAuthResult) {
        state.withLock { $0.queuedResults.append(result) }
    }

    public var availabilityCheckCount: Int {
        state.withLock { $0.availabilityCheckCount }
    }

    public var authenticateCallCount: Int {
        state.withLock { $0.authenticateCallCount }
    }

    public var lastLocalizedReason: String? {
        state.withLock { $0.lastLocalizedReason }
    }

    public func isBiometryAvailable() async -> Bool {
        state.withLock { state in
            state.availabilityCheckCount += 1
            return state.isAvailable
        }
    }

    public func authenticate(localizedReason: String) async -> BiometricAuthResult {
        state.withLock { state in
            state.authenticateCallCount += 1
            state.lastLocalizedReason = localizedReason
            guard state.isAvailable else {
                return .unavailable
            }
            if !state.queuedResults.isEmpty {
                return state.queuedResults.removeFirst()
            }
            return state.defaultResult
        }
    }
}

/// Production macOS Touch ID implementation using `LocalAuthentication.LAContext`.
///
/// Never instantiated or invoked in unit tests or headless `--snapshot` runs (Rule 15).
public struct LocalAuthenticationBiometricAuth: BiometricAuth, Sendable {
    public init() {}

    public func isBiometryAvailable() async -> Bool {
        let context = LAContext()
        var error: NSError?
        let canEvaluate = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return canEvaluate && context.biometryType == .touchID
    }

    public func authenticate(localizedReason: String) async -> BiometricAuthResult {
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) else {
            return .unavailable
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: localizedReason
            )
            return success ? .authenticated : .failed(reason: nil)
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .systemCancel, .appCancel, .userFallback:
                return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled:
                return .unavailable
            default:
                return .failed(reason: laError.localizedDescription)
            }
        } catch {
            return .failed(reason: error.localizedDescription)
        }
    }
}
