import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import LocalAuthentication
import KeelDomain
import Synchronization

/// What the lock keeps, each in a file of this name; **Forgot PIN? -> Reset Keel** wipes both (`LOCK-SPEC.md` §5, `PLAN.md` §1.5).
public enum SecretStoreKeys {
    public static let pinRecord = "pin"
    public static let lockoutRecord = "wrong-pins"
}

/// Where the lock keeps its secrets: in files (`FileSecretStore`), or in memory for tests and snapshots (Rule 15).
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

/// Silent in-memory `SecretStore` for unit tests and `--snapshot` mode (Rule 15: nothing on the disk).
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

/// The secrets of the opened app: a small file for each, in a folder that only this user of the Mac may open. What stands there is
/// the salted check value of the PIN, never the PIN, and the count of wrong ones. Keel does not use the Keychain (Rule 21).
public struct FileSecretStore: SecretStore {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func readData(forKey key: String) throws(StorageError) -> Data? {
        let file = try file(forKey: key)
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw .ioFailure(path: file.path(percentEncoded: false), detail: error.localizedDescription)
        }
    }

    /// The new file belongs to this user alone from its first moment, and takes the place of the old one in one step.
    public func writeData(_ data: Data, forKey key: String) throws(StorageError) {
        let path = try file(forKey: key).path(percentEncoded: false)
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
        // A name that `DiskStore.cleanupInterruptedWrites` knows, should Keel end between the two steps.
        let fresh = folder.appendingPathComponent(".\(key).json.\(UUID().uuidString).tmp", isDirectory: false).path(percentEncoded: false)
        let descriptor = Darwin.open(fresh, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw .ioFailure(path: path, detail: Self.reason(errno)) }
        let written = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        var problem = written < 0 || Darwin.fsync(descriptor) != 0 ? errno : written < data.count ? ENOSPC : 0
        Darwin.close(descriptor)
        if problem == 0, Darwin.rename(fresh, path) != 0 { problem = errno }
        guard problem == 0 else {
            Darwin.unlink(fresh)
            throw .ioFailure(path: path, detail: Self.reason(problem))
        }
    }

    public func removeValue(forKey key: String) throws(StorageError) {
        try remove(file(forKey: key))
    }

    /// The PIN goes last, and an empty folder that stays does no harm: when this throws, the PIN is still there.
    public func removeAllValues() throws(StorageError) {
        let pin = try file(forKey: SecretStoreKeys.pinRecord)
        let path = folder.path(percentEncoded: false)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] where name != pin.lastPathComponent {
            try remove(folder.appendingPathComponent(name, isDirectory: false))
        }
        try remove(pin)
        try? FileManager.default.removeItem(at: folder)
    }

    private func remove(_ item: URL) throws(StorageError) {
        do {
            try FileManager.default.removeItem(at: item)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            throw .ioFailure(path: item.path(percentEncoded: false), detail: error.localizedDescription)
        }
    }

    private func file(forKey key: String) throws(StorageError) -> URL {
        let isName = key.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
        guard isName, !key.isEmpty else { throw .invalidPathComponent("\(key) is no name for a secret.") }
        return folder.appendingPathComponent("\(key).json", isDirectory: false)
    }

    private static func reason(_ code: Int32) -> String { String(cString: strerror(code)) }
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

    /// Whether this Keel can check a PIN against it. The record of a later version, or one with numbers that make no sense, cannot be
    /// used, and Keel stays locked.
    public var isUsable: Bool {
        algorithm == Self.algorithmIdentifier
            && (PBKDF2PinHasher.minimumIterations...PBKDF2PinHasher.maximumIterations).contains(iterations)
            && !salt.isEmpty && derivedKey.count == PBKDF2PinHasher.derivedKeyByteCount
    }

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

    /// Whether Keel can have written these numbers. A record with others counts as one that cannot be read.
    public var isUsable: Bool { (0...100_000).contains(failedAttempts) && (startedAtUptime ?? 0) >= 0 }

    public init(failedAttempts: Int, lockoutUntil: Date?, startedAtUptime: TimeInterval? = nil) {
        self.startedAtUptime = startedAtUptime
        self.failedAttempts = max(0, failedAttempts)
        self.lockoutUntil = lockoutUntil
    }
}

/// Salted PBKDF2-HMAC-SHA256 6-character PIN hasher and constant-time verifier (`LOCK-SPEC.md` §3).
public struct PBKDF2PinHasher: Sendable, Hashable {
    public static let requiredPinLength = 6
    /// Whoever copies the file can try PINs without the lock: every try takes this many rounds.
    public static let defaultIterations = 600_000
    public static let minimumIterations = 10_000
    public static let maximumIterations = 10_000_000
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
        guard record.isUsable else { return false }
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
