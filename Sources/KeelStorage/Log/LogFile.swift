import Darwin
import Foundation
import KeelDomain

/// Why nothing can be written at the moment.
public struct LogTrouble: Error, Sendable, Hashable {
    /// The error number of macOS; `EDQUOT` when the log has reached its own limit.
    public let code: Int32

    public init(code: Int32) {
        self.code = code
    }

    public var isDiskFull: Bool { code == ENOSPC }
    public var isLimitReached: Bool { code == EDQUOT }
    public var text: String { String(cString: strerror(code)) }
}

/// The files in `logs/`: `keel-2026-12-23.jsonl` for each day of New York, `run-<number>.running` for each copy of Keel that
/// runs, and what others put aside there.
///
/// Whoever writes into a file holds a shared `flock` on it for as long as it is open; macOS lets go of it when a process ends,
/// however it ends. A file that is held by somebody is never deleted.
enum LogFolder {
    static func fileName(ofDay day: String) -> String { "keel-\(day).jsonl" }

    static func day(ofFileName name: String) -> String? {
        guard name.hasPrefix("keel-"), name.hasSuffix(".jsonl") else { return nil }
        let day = String(name.dropFirst(5).dropLast(6))
        return day.count == 10 && NewYorkTime.day(day, minus: 0) == day ? day : nil
    }

    /// Only the person can open it.
    static func create(_ folder: URL) throws(LogTrouble) {
        let path = folder.path(percentEncoded: false)
        var code = mkdir(path, 0o700) == 0 ? 0 : errno
        if code == ENOENT {
            // Keel's own folder is not there yet.
            try? FileManager.default.createDirectory(
                at: folder.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            code = mkdir(path, 0o700) == 0 ? 0 : errno
        }
        guard code == 0 || code == EEXIST else { throw LogTrouble(code: code) }
        var info = stat()
        guard stat(path, &info) == 0 else { throw LogTrouble(code: errno) }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw LogTrouble(code: ENOTDIR) }
        if info.st_mode & 0o777 != 0o700 { chmod(path, 0o700) }
    }

    /// The days that have a file, the oldest first.
    static func days(in folder: URL) -> [String] {
        names(in: folder).compactMap(day(ofFileName:)).sorted()
    }

    static func names(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
    }

    /// Everything in the folder, whoever wrote it.
    static func bytes(in folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var sum = 0
        while let file = files?.nextObject() as? URL {
            sum += (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        return sum
    }

    /// Deletes the file unless a running copy holds it.
    ///
    /// - Parameter patience: Milliseconds to wait for a hold that passes. A program that Keel starts has all its files open
    ///   for a moment, until its own code runs, and holds with them.
    @discardableResult
    static func remove(_ file: URL, patience: Int = 0) -> Bool {
        let path = file.path(percentEncoded: false)
        let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        // Not to be opened, for example a link: nobody of ours holds it.
        guard descriptor >= 0 else { return errno == ENOENT || unlink(path) == 0 }
        defer { close(descriptor) }
        var waited = 0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard waited < patience else { return false }
            waited += 1
            usleep(1_000)
        }
        return unlink(path) == 0
    }

    /// Deletes what is older than `days` days, and then the oldest days until everything fits into `bytes`.
    ///
    /// - Returns: The size of what is left.
    static func tidy(_ folder: URL, today: String, limits: LogLimits, byAge: Bool) -> Int {
        // One line after the other was rewritten into this one, before there was a file for each day.
        remove(folder.appending(path: "keel.log"))
        var days = days(in: folder)
        if byAge, let oldest = NewYorkTime.day(today, minus: limits.days - 1) {
            for day in days where day < oldest { remove(folder.appending(path: fileName(ofDay: day))) }
            days.removeAll { $0 < oldest }
        }
        var size = bytes(in: folder)
        for day in days where size > limits.bytes && day != today {
            let file = folder.appending(path: fileName(ofDay: day))
            let length = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if remove(file) { size -= length }
        }
        return size
    }

    /// Empties the folder for Reset Keel, but for what a running copy holds.
    static func removeAll(in folder: URL) throws(StorageError) {
        let path = folder.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return }
        for name in names(in: folder) {
            let entry = folder.appending(path: name)
            var info = stat()
            guard lstat(entry.path(percentEncoded: false), &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                do { try FileManager.default.removeItem(at: entry) } catch {
                    throw .ioFailure(path: entry.path(percentEncoded: false), detail: error.localizedDescription)
                }
            } else {
                remove(entry, patience: 50)
            }
        }
        // It stays when something is left in it.
        rmdir(path)
    }

    /// The runs that ended without saying so. Each is named once: its mark goes.
    static func collectUnfinishedRuns(in folder: URL) -> [String] {
        names(in: folder).filter { $0.hasPrefix("run-") && $0.hasSuffix(".running") }.sorted().compactMap { name in
            remove(folder.appending(path: name), patience: 5) ? String(name.dropFirst(4).dropLast(8)) : nil
        }
    }

    /// Opens and holds a file. Between the opening and the holding somebody may have deleted it: then once more.
    static func openAndHold(_ file: URL, _ flags: Int32, _ hold: Int32) throws(LogTrouble) -> Int32 {
        for attempt in 0..<20 {
            let descriptor = open(file.path(percentEncoded: false), flags | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { throw LogTrouble(code: errno) }
            if flock(descriptor, hold | LOCK_NB) == 0 {
                if isStillThere(descriptor) { return descriptor }
            } else if attempt == 19 || errno != EWOULDBLOCK {
                // A volume without locks: better a line that nobody guards than no line.
                return descriptor
            }
            close(descriptor)
            usleep(200)
        }
        throw LogTrouble(code: EAGAIN)
    }

    static func isStillThere(_ descriptor: Int32) -> Bool {
        var info = stat()
        return fstat(descriptor, &info) == 0 && info.st_nlink > 0
    }
}

/// The file that is written at the moment.
struct LogFile {
    typealias Write = @Sendable (Int32, UnsafeRawBufferPointer) -> Int

    let folder: URL
    let write: Write
    private(set) var day = ""
    private var descriptor: Int32 = -1
    /// Half a line stands at the end, from a run that ended while it was written, or from a full disk.
    private var endsInHalfALine = false
    private(set) var size = 0

    init(folder: URL, write: @escaping Write) {
        self.folder = folder
        self.write = write
    }

    var isOpen: Bool { descriptor >= 0 }

    /// Whether the next line can go into this file: it is of that day, and nobody deleted it meanwhile.
    func isReady(for day: String) -> Bool {
        isOpen && day == self.day && LogFolder.isStillThere(descriptor)
    }

    mutating func open(day: String) throws(LogTrouble) {
        close()
        let file = folder.appending(path: LogFolder.fileName(ofDay: day))
        var attempts = 0
        while !isOpen {
            attempts += 1
            do throws(LogTrouble) {
                try LogFolder.create(folder)
                descriptor = try LogFolder.openAndHold(file, O_RDWR | O_APPEND, LOCK_SH)
            } catch {
                // Somebody deletes the folder at this moment, and it went between the two steps or is about to go.
                guard error.code == ENOENT || error.code == EINVAL, attempts < 20 else { throw error }
                usleep(200)
            }
        }
        self.day = day
        var info = stat()
        size = fstat(descriptor, &info) == 0 ? Int(info.st_size) : 0
        var last: UInt8 = 0x0A
        if size > 0 { pread(descriptor, &last, 1, off_t(size - 1)) }
        endsInHalfALine = last != 0x0A
    }

    mutating func close() {
        guard isOpen else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    /// Appends whole lines in one `write`. macOS puts it behind everything that others appended meanwhile.
    ///
    /// - Returns: How many bytes of `lines` are in the file; fewer than all of them together with the trouble.
    mutating func append(_ lines: [UInt8]) -> (written: Int, trouble: LogTrouble?) {
        let extra = endsInHalfALine ? 1 : 0
        let bytes = extra == 0 ? lines : [0x0A] + lines
        var done = 0
        var trouble: LogTrouble?
        bytes.withUnsafeBytes { buffer in
            while done < buffer.count {
                let count = write(descriptor, UnsafeRawBufferPointer(rebasing: buffer[done...]))
                if count > 0 { done += count; continue }
                if count < 0, errno == EINTR { continue }
                trouble = LogTrouble(code: count < 0 ? errno : EIO)
                return
            }
        }
        if done > 0 { endsInHalfALine = bytes[done - 1] != 0x0A }
        size += done
        return (max(0, done - extra), trouble)
    }
}
