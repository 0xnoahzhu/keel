import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

/// The PIN without the Keychain: files that only the user may open, and what the lock does when they cannot be read (Rule 21).
@Suite("KeelStorage — the files of the lock")
struct FileSecretStoreTests {
    private let hasher = PBKDF2PinHasher(iterations: PBKDF2PinHasher.minimumIterations)
    private let fm = FileManager.default

    /// A folder as Keel has it, and a lock that starts on it as often as it is asked for.
    private func withRoot(_ body: (_ files: FileSecretStore, _ start: () throws -> LockManager) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-lock-files")
        let files = FileSecretStore(folder: try DiskStore(rootDirectory: root).lockDirectory)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: files.folder.path(percentEncoded: false))
            try? fm.removeItem(at: root)
        }
        try await body(files) {
            LockManager(
                diskStore: try DiskStore(rootDirectory: root), secretStore: files, biometricAuth: MockBiometricAuth(),
                clock: TestClock(), pinHasher: hasher
            )
        }
    }

    private func path(_ files: FileSecretStore, _ name: String = "pin.json") -> String {
        files.folder.appendingPathComponent(name).path(percentEncoded: false)
    }

    private func rights(_ path: String) throws -> Int? {
        (try fm.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
    }

    @Test("The files belong to the user alone, hold no PIN in words, and leave nothing else behind")
    func rightsAndContents() async throws {
        try await withRoot { files, start in
            #expect(try files.readData(forKey: SecretStoreKeys.pinRecord) == nil)
            _ = try await start().setInitialPIN("Kq7#z9")
            #expect(try rights(path(files)) == 0o600)
            #expect(try rights(files.folder.path(percentEncoded: false)) == 0o700)
            let written = try #require(fm.contents(atPath: path(files)))
            #expect(!String(decoding: written, as: UTF8.self).contains("Kq7#z9"))

            // A second PIN takes the place of the first in one step, with the same rights, also over a file that others could read.
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path(files))
            let lock = try start()
            #expect(try await lock.enterText("Kq7#z9").isLocked == false)
            _ = try await lock.changePIN(currentPIN: "Kq7#z9", newPIN: "123456", confirmNewPIN: "123456")
            #expect(try rights(path(files)) == 0o600)
            #expect(try fm.contentsOfDirectory(atPath: files.folder.path(percentEncoded: false)) == ["pin.json"])
        }
    }

    @Test("The PIN and the count of wrong ones outlive a restart")
    func restart() async throws {
        try await withRoot { files, start in
            _ = try await start().setInitialPIN("123456")
            let second = try start()
            #expect(try await second.state().isLocked)
            for _ in 1...3 { _ = try await second.enterText("000000") }
            #expect(try rights(path(files, "wrong-pins.json")) == 0o600)
            let third = try start()
            #expect(try await third.state().failedAttempts == 3)
            for _ in 1...2 { _ = try await third.enterText("000000") }
            #expect(try await start().state().remainingLockoutSeconds == 30)
        }
    }

    @Test("A PIN file that cannot be read keeps Keel locked until it can; one of a later version until Reset Keel", arguments: [true, false])
    func unreadable(isHidden: Bool) async throws {
        try await withRoot { files, start in
            _ = try await start().setInitialPIN("123456")
            if isHidden {
                try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: path(files))
            } else {
                let later = SaltedPinRecord(algorithm: "later", iterations: 20_000, salt: Data([1]), derivedKey: Data(count: 32), updatedAt: .distantPast)
                try files.writeCodable(later, forKey: SecretStoreKeys.pinRecord)
            }
            let lock = try start()
            let state = try await lock.state()
            #expect(state.isLocked && state.isPINUnreadable && state.message == .unreadable && state.areCellsInert)
            #expect(try await lock.enterText("123456").isLocked)
            #expect(try await lock.readPINAgain().isLocked)
            if isHidden {
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path(files))
                #expect(try await lock.readPINAgain().message == .prompt)
                #expect(try await lock.enterText("123456").isLocked == false)
            } else {
                #expect(try await lock.resetKeel(confirmationText: "RESET"))
                #expect(!fm.fileExists(atPath: files.folder.path(percentEncoded: false)))
                #expect(try await start().state().isLocked == false)
            }
        }
    }

    @Test("Numbers that make no sense are not worked through")
    func nonsenseRecord() {
        func record(_ iterations: Int, salt: Data = Data([1]), key: Int = 32) -> SaltedPinRecord {
            SaltedPinRecord(iterations: iterations, salt: salt, derivedKey: Data(count: key), updatedAt: .distantPast)
        }
        #expect(record(PBKDF2PinHasher.defaultIterations).isUsable)
        for bad in [record(0), record(.max), record(20_000, salt: Data()), record(20_000, key: 1), record(20_000, key: 32_768)] {
            #expect(!bad.isUsable)
            #expect(!PBKDF2PinHasher.verifyPin("123456", against: bad))
        }
    }

    @Test("A count of wrong PINs with numbers that make no sense counts as five, and Keel starts", arguments: [
        #"{"failedAttempts": 5, "lockoutUntil": "2026-12-04T19:00:00Z", "startedAtUptime": -1e300}"#,
        #"{"failedAttempts": 9223372036854775807}"#, #"{"failedAttempts": -1}"#
    ])
    func nonsenseCount(json: String) async throws {
        try await withRoot { files, start in
            _ = try await start().setInitialPIN("123456")
            try files.writeData(Data(json.utf8), forKey: SecretStoreKeys.lockoutRecord)
            let state = try await start().state()
            #expect(state.isLocked && state.failedAttempts == 5 && state.remainingLockoutSeconds == 30)
        }
    }

    @Test("A reset with a folder that stays behind takes the PIN all the same")
    func resetInAnUnwritableFolder() async throws {
        try await withRoot { files, start in
            _ = try await start().setInitialPIN("123456")
            let config = files.folder.deletingLastPathComponent().path(percentEncoded: false)
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: config)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: config) }
            #expect(try await start().resetKeel(confirmationText: "RESET"))
            #expect(!fm.fileExists(atPath: path(files)))
        }
    }

    @Test("A file that cannot be deleted stops the reset")
    func resetRefused() async throws {
        try await withRoot { files, start in
            _ = try await start().setInitialPIN("123456")
            let lock = try start()
            _ = try await lock.state()
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: files.folder.path(percentEncoded: false))
            await #expect(throws: StorageError.self) { try await lock.resetKeel(confirmationText: "RESET") }
            let state = try await lock.state()
            #expect(state.isLocked && state.message == .notReset)
            #expect(fm.fileExists(atPath: path(files)))
            #expect(try await start().state().isLocked)
            #expect(try await lock.enterText("123456").isLocked == false)
        }
    }

    @Test("Only a plain name is a file of the lock", arguments: ["", "../pin", "a/b", ".pin", "Pin", "pin.json"])
    func names(key: String) {
        let files = FileSecretStore(folder: fm.temporaryDirectory.appendingPathComponent("keel-no-such-folder", isDirectory: true))
        #expect(throws: StorageError.self) { try files.writeData(Data(), forKey: key) }
        #expect(throws: StorageError.self) { try files.readData(forKey: key) }
    }
}
