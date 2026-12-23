import Darwin
import Foundation
import Synchronization
import KeelDomain

/// How much the log may keep and how long a caller may wait for it.
public struct LogLimits: Sendable, Hashable {
    public var days: Int
    /// Everything in `logs/`, what is put aside there too.
    public var bytes: Int
    /// An ordinary day stays below this. A day that does not has a `fault` that names the kinds.
    public var bytesOfADay: Int
    /// A caller that waited longer than this hands its lines over from then on.
    public var longestWait: Duration
    /// Lines that wait for the disk; what comes then is counted.
    public var waiting: Int

    public init(
        days: Int = 30, bytes: Int = 500_000_000, bytesOfADay: Int = 15_000_000,
        longestWait: Duration = .milliseconds(5), waiting: Int = 20_000
    ) {
        self.days = days
        self.bytes = bytes
        self.bytesOfADay = bytesOfADay
        self.longestWait = longestWait
        self.waiting = waiting
    }
}

/// What the head of each file says about Keel and the Mac.
public struct LogAbout: Sendable, Hashable {
    public var version: String
    public var commit: String
    public var system: String
    public var language: String

    public init(version: String, commit: String, system: String, language: String) {
        self.version = version
        self.commit = commit
        self.system = system
        self.language = language
    }

    /// The version out of the app's `Info.plist` and the commit out of `commit.txt`, which `scripts/make-app.sh` puts beside
    /// the other resources. A program that runs out of the build folder has neither.
    public init(bundle: Bundle = .main, language: String = Locale.preferredLanguages.first ?? "?") {
        let commit = bundle.url(forResource: "commit", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        self.init(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            commit: commit ?? "?",
            system: ProcessInfo.processInfo.operatingSystemVersionString,
            language: language
        )
    }
}

/// A line that stands in the file, for whoever does something about it: for example, puts the last minutes aside.
public struct LogWritten: Sendable, Hashable {
    public let kind: LogKind
    public let event: String
    public let number: Int
    /// The line as it stands in the file, cleaned.
    public let text: String
}

/// What `logs/` holds.
public struct LogUsage: Sendable, Hashable {
    public let bytes: Int
    public let days: Int

    public init(bytes: Int, days: Int) {
        (self.bytes, self.days) = (bytes, days)
    }
}

/// Writes the log: a JSON object in each line, a file for each day of New York, in `logs/` of Keel's root folder.
///
/// Whoever has something to say calls `log`. The call puts the values into a buffer and returns; a thread of the writer's own
/// cleans them, makes JSON of them and appends them to the file. Clicks, orders and faults are appended by the caller itself,
/// together with what waits before them, because a crash often follows them at once: a `write` that has returned survives it.
/// There is no `fsync`, so a power failure may cost the last seconds. When nothing can be written, Keel goes on without it.
///
/// `docs/dev/LOG.md` describes the file and how to ask it.
public final class LogWriter: Sendable, LogSink {
    /// The number of the form of the file. It changes when a reader of today could no longer read it.
    public static let form = 1

    private let core: LogCore

    /// Opens the log of this run. It never fails: see `whenItCannotBeWritten`.
    ///
    /// - Parameters:
    ///   - rootDirectory: Keel's own folder, never the one of the sample day, which is emptied at each start.
    ///   - macClock: The clock of the Mac. Only a test hands in another one; Keel's own goes to `KeelLog.setKeelClock`.
    public convenience init(
        rootDirectory: URL, about: LogAbout = LogAbout(), macClock: any KeelClock = SystemClock(), limits: LogLimits = LogLimits()
    ) {
        self.init(
            rootDirectory: rootDirectory, about: about, macClock: macClock, limits: limits,
            homeDirectory: NSHomeDirectory(), timeZone: Self.timeZoneOfTheMac,
            write: { Darwin.write($0, $1.baseAddress, $1.count) }
        )
    }

    /// For tests: a disk that is full or slow, another home folder, another time zone.
    package init(
        rootDirectory: URL, about: LogAbout, macClock: any KeelClock, limits: LogLimits, homeDirectory: String,
        timeZone: @escaping @Sendable () -> String,
        write: @escaping @Sendable (Int32, UnsafeRawBufferPointer) -> Int
    ) {
        core = LogCore(
            folder: rootDirectory.appending(path: "logs", directoryHint: .isDirectory),
            cleaner: LogCleaner(
                accountsFile: rootDirectory.appending(path: "data/log-accounts.json"), homeDirectory: homeDirectory
            ),
            about: about, macClock: macClock, limits: limits, timeZone: timeZone, write: write
        )
        core.start()
    }

    deinit {
        core.end(why: "released")
    }

    /// What everybody gets who has something to say.
    public var log: KeelLog { KeelLog(sink: self) }

    /// The number of this run, as it stands in each of its lines.
    public var run: String { core.run }

    public var folder: URL { core.folder }

    /// The runs before this one that did not end in order: a crash, an end by force, a power failure. Each is named once.
    public var unfinishedRuns: [String] { core.unfinishedRuns }

    /// Why nothing can be written at the moment.
    public var trouble: LogTrouble? { core.trouble }

    /// How much `logs/` holds, for Settings. It looks at every file there.
    public func usage() -> LogUsage {
        LogUsage(bytes: LogFolder.bytes(in: folder), days: LogFolder.days(in: folder).count)
    }

    /// Called once in a run, on the writer's thread, when the log cannot be written. It is called too when that was so before
    /// anybody asked.
    public func whenItCannotBeWritten(_ tell: @escaping @Sendable (LogTrouble) -> Void) {
        core.whenItCannotBeWritten(tell)
    }

    /// Called on the writer's thread after each line of these kinds stands in the file.
    public func whenWritten(_ kinds: Set<LogKind>, _ tell: @escaping @Sendable (LogWritten) -> Void) {
        core.whenWritten(kinds, tell)
    }

    /// Called before Reset Keel empties the folder, for whoever keeps a file of its own there: it has to be closed first.
    public func beforeReset(_ close: @escaping @Sendable () -> Void) {
        core.beforeReset(close)
    }

    /// Writes everything that waits, the counts of the running minute too, before it returns.
    public func writeWhatWaits() {
        core.writeWhatWaits()
    }

    /// The last line of a run that ends in order. What is handed over afterwards is dropped.
    public func end(why: String) {
        core.end(why: why)
    }

    /// Reset Keel: deletes the log, what waits too, and begins a new file. Files that another copy of Keel holds stay.
    public func beginAgain() throws(StorageError) {
        try core.beginAgain()
    }

    // MARK: - LogSink

    public func take(_ entry: LogEntry) { core.take(entry) }
    public func learn(_ secret: LogPrivate) { core.cleaner.learn(secret) }
    public func cleaned(_ text: String) -> String { core.cleaner.cleaned(text) }
    public func setBroker(_ broker: LogBroker) { core.setBroker(broker) }
    public func setKeelClock(_ clock: (any KeelClock)?) { core.setKeelClock(clock) }
    public func nextNumber() -> Int { core.nextNumber() }

    /// For a file beside the log whose fields are cleaned by the same rules (`LastMinutes`).
    func makeEncoder() -> LogEncoder { LogEncoder(run: core.run, cleaner: core.cleaner) }

    /// Fields as lines that a person can read, `key: value`, cleaned like a line of the log.
    public func page(_ sections: [(title: String, fields: LogFields)]) -> String {
        var encoder = makeEncoder()
        return sections.map { section in
            let lines = section.fields.map { field -> String in
                var bytes: [UInt8] = []
                encoder.append([field.key: field.value] as LogFields, in: .state, to: &bytes)
                // `{"key":value}`
                return "\(field.key): " + String(decoding: bytes.dropFirst(field.key.utf8.count + 4).dropLast(), as: UTF8.self)
            }
            return ([section.title] + lines).joined(separator: "\n") + "\n"
        }.joined(separator: "\n")
    }

    /// Processor time that the writer's own thread has used, for the test of what the log costs.
    var threadSeconds: Double { core.threadSeconds }

    /// Foundation remembers the time zone and hears of a new one only when an event loop runs; the link says it at once.
    private static func timeZoneOfTheMac() -> String {
        var buffer = [UInt8](repeating: 0, count: 1_024)
        let count = readlink("/etc/localtime", &buffer, buffer.count)
        let path = String(decoding: buffer.prefix(max(0, count)), as: UTF8.self)
        guard let mark = path.range(of: "zoneinfo/") else { return TimeZone.autoupdatingCurrent.identifier }
        return String(path[mark.upperBound...])
    }
}
