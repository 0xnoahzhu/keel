import Darwin
import Foundation
import Synchronization
import Testing
@testable import KeelStorage

/// A233 (finding 9): `DiskStore.writeProtectedData` creates the file with permissions `0o600`
/// from the very first byte via a `0o600` temporary file in the same folder moved into place,
/// never exposing account numbers as group- or world-readable for even a moment.
@Suite("A233: writeProtectedData creates 0600 from first byte")
struct ProtectedWriteA233Tests {
    private static func posixMode(of path: String) -> mode_t? {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0 else { return nil }
        return info.st_mode & 0o777
    }

    private static func inode(of path: String) -> UInt64? {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0 else { return nil }
        return info.st_ino
    }

    @Test("Neither the staging file nor the destination is ever readable by group or others during write")
    func neverReadableByOthersDuringWrite() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a233-protected")
        let exportFolder = root.appendingPathComponent("exports", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)

        // Confirm default file creation on this host would expose group/other bits if unprotected.
        let probe = exportFolder.appendingPathComponent("probe.bin")
        try Data("x".utf8).write(to: probe, options: .atomic)
        let defaultMode = try #require(Self.posixMode(of: probe.path(percentEncoded: false)))
        try FileManager.default.removeItem(at: probe)
        #expect((defaultMode & 0o077) != 0, "Expected default umask to leave group/other bits visible for probe")

        let diskStore = try DiskStore(rootDirectory: root)
        let payload = Data(repeating: 0x41, count: 4 * 1024 * 1024)
        let stop = Mutex(false)
        let leaks = Mutex<[(String, mode_t)]>([])
        let observed = Mutex(0)
        let folderPath = exportFolder.path(percentEncoded: false)

        let watcher = Task.detached(priority: .high) {
            while !stop.withLock({ $0 }) {
                guard let dir = Darwin.opendir(folderPath) else { continue }
                defer { Darwin.closedir(dir) }
                while let entry = Darwin.readdir(dir) {
                    let name = withUnsafePointer(to: entry.pointee.d_name) {
                        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                            String(cString: $0)
                        }
                    }
                    if name == "." || name == ".." { continue }
                    let fullPath = folderPath + "/" + name
                    if let mode = Self.posixMode(of: fullPath) {
                        observed.withLock { $0 += 1 }
                        if (mode & 0o077) != 0 {
                            leaks.withLock { $0.append((name, mode)) }
                        }
                    }
                }
            }
        }

        for index in 0..<8 {
            let destination = exportFolder.appendingPathComponent("export-\(index).keel")
            let ok = await diskStore.writeProtectedData(payload, to: destination)
            #expect(ok)
            #expect(Self.posixMode(of: destination.path(percentEncoded: false)) == 0o600)
        }
        stop.withLock { $0 = true }
        await watcher.value

        #expect(observed.withLock { $0 } > 0, "Watcher should have inspected files during writes")
        let foundLeaks = leaks.withLock { $0 }
        #expect(foundLeaks.isEmpty, "Observed non-0600 file during writeProtectedData: \(foundLeaks.prefix(5))")

        let remaining = try FileManager.default.contentsOfDirectory(atPath: folderPath)
        #expect(remaining.filter { $0.hasSuffix(".tmp") }.isEmpty, "No staging .tmp files should remain")
    }

    @Test("Replaces an existing 0644 file atomically with a new 0600 inode, supports empty data, and cleans up on failure")
    func atomicReplacementEmptyAndFailureCleanup() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a233-protected-edge")
        let folder = root.appendingPathComponent("out", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let diskStore = try DiskStore(rootDirectory: root)
        let target = folder.appendingPathComponent("settings.keel")
        let targetPath = target.path(percentEncoded: false)
        try Data("old".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: targetPath)
        let oldInode = try #require(Self.inode(of: targetPath))

        let updated = Data("protected-account-payload".utf8)
        #expect(await diskStore.writeProtectedData(updated, to: target))
        #expect(Self.posixMode(of: targetPath) == 0o600)
        #expect(try Data(contentsOf: target) == updated)
        #expect(Self.inode(of: targetPath) != oldInode, "Expected atomic rename of a freshly created 0600 inode")

        // Empty payload
        let emptyTarget = folder.appendingPathComponent("empty.keel")
        #expect(await diskStore.writeProtectedData(Data(), to: emptyTarget))
        #expect(Self.posixMode(of: emptyTarget.path(percentEncoded: false)) == 0o600)
        #expect(try Data(contentsOf: emptyTarget).isEmpty)

        // Failure when destination is a directory leaves no temporary file behind
        let blockerDir = folder.appendingPathComponent("blocker.keel", isDirectory: true)
        try FileManager.default.createDirectory(at: blockerDir, withIntermediateDirectories: true)
        #expect(await diskStore.writeProtectedData(updated, to: blockerDir) == false)
        let leftoverTmp = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasSuffix(".tmp") }
        #expect(leftoverTmp.isEmpty, "Failed write must unlink its staging file: \(leftoverTmp)")
    }
}
