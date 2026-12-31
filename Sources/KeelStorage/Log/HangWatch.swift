import Darwin
import Dispatch
import Foundation
import Synchronization
import KeelDomain

/// Asks the main thread once a second whether it still answers, from a thread of its own.
///
/// After half a second without an answer a line says so, with the command that came before. After three seconds the last minutes are
/// put aside, and `MainThreadStack` writes down what the main thread does: at most three times a day. Another line has the whole duration
/// when Keel answers again. A Mac that sleeps does not count: the clock stands still with it.
public final class HangWatch: Sendable {
    public struct Limits: Sendable, Hashable {
        public var pause: TimeInterval
        public var toSayIt: TimeInterval
        public var toSample: TimeInterval
        public var samplesOfADay: Int

        public init(pause: TimeInterval = 1, toSayIt: TimeInterval = 0.5, toSample: TimeInterval = 3, samplesOfADay: Int = 3) {
            self.pause = pause
            self.toSayIt = toSayIt
            self.toSample = toSample
            self.samplesOfADay = samplesOfADay
        }
    }

    private struct State {
        var command: LogWritten?
        var samples: [String: Int] = [:]
        var mainThread: thread_act_t?
    }

    static let reason = "hang"
    static let sampleName = "sample.txt"

    private let writer: LogWriter
    private let minutes: LastMinutes?
    private let limits: Limits
    private let macClock: any KeelClock
    /// Who else has to know that Keel was held up (`A246`).
    private let standstill: Standstill?
    private let state = Mutex(State())
    private let isEnded = Atomic<Bool>(false)

    public init(
        writer: LogWriter,
        minutes: LastMinutes?,
        limits: Limits = Limits(),
        macClock: any KeelClock = SystemClock(),
        standstill: Standstill? = nil
    ) {
        self.macClock = macClock
        self.standstill = standstill
        self.writer = writer
        self.minutes = minutes
        self.limits = limits
        writer.whenWritten([.press, .do]) { [weak self] line in self?.state.withLock { $0.command = line } }
    }

    public func start() {
        if pthread_main_np() != 0 { learnMainThread() } else { DispatchQueue.main.async { [weak self] in self?.learnMainThread() } }
        let thread = Thread { [weak self] in
            while let self, !self.isEnded.load(ordering: .relaxed) { self.askOnce() }
        }
        thread.name = "app.nevorix.keel.hang-watch"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func learnMainThread() {
        let thread = pthread_mach_thread_np(pthread_self())
        state.withLock { $0.mainThread = thread }
    }

    public func end() { isEnded.store(true, ordering: .relaxed) }

    private func askOnce() {
        let clock = SuspendingClock()
        let asked = clock.now
        let answer = DispatchSemaphore(value: 0)
        let answered = Mutex<SuspendingClock.Instant?>(nil)
        DispatchQueue.main.async {
            answered.withLock { $0 = clock.now }
            answer.signal()
        }
        if answer.wait(timeout: .now() + limits.toSayIt) == .success {
            Thread.sleep(forTimeInterval: limits.pause)
            return
        }
        guard !isEnded.load(ordering: .relaxed) else { return }
        standstill?.begins()
        defer { standstill?.ends(at: macClock.uptime) }
        let command = state.withLock { $0.command }
        var fields: LogFields = [:]
        if let command {
            fields = ["afterLine": command.number, "afterKind": command.kind.rawValue, "afterEvent": command.event]
        }
        writer.log.write(.app, "hangs", fields, atOnce: true)
        if answer.wait(timeout: .now() + max(0, limits.toSample - limits.toSayIt)) == .timedOut {
            sample(state.withLock { $0.mainThread }, fields) { answered.withLock { $0 == nil } }
            answer.wait()
        }
        writer.log.write(.app, "hung", (["took": asked.duration(to: answered.withLock { $0 } ?? clock.now)] as LogFields).with(fields), atOnce: true)
    }

    /// `stillHangs`: what the thread does after it went on is no part of the hang.
    func sample(_ thread: thread_act_t?, _ fields: LogFields, _ looks: MainThreadStack.Limits = MainThreadStack.Limits(), while stillHangs: () -> Bool) {
        var clock = NewYorkTime()
        let day = String(clock.text(of: macClock.now).prefix(10))
        let folder = minutes?.putAsideAndWait(why: Self.reason, fields)
        // Those of an earlier run of the same day count too.
        let earlier = LastMinutes.aside(in: writer.folder).count {
            $0.lastPathComponent.hasPrefix(day)
                && FileManager.default.fileExists(atPath: $0.appending(path: Self.sampleName).path(percentEncoded: false))
        }
        let count = state.withLock { state in
            let count = max(state.samples[day, default: 0], earlier) + 1
            state.samples = [day: count]
            return count
        }
        guard count <= limits.samplesOfADay, let folder else { return }
        do throws(MainThreadStack.Failure) {
            guard let thread else { throw .thread }
            let seen = try MainThreadStack.looks(at: thread, looks, while: stillHangs)
            write(seen, looks, to: folder)
        } catch {
            writer.log.write(.app, "not-sampled", ["why": error.rawValue], atOnce: true)
        }
    }

    private func write(_ seen: [MainThreadStack.Look], _ looks: MainThreadStack.Limits, to folder: URL) {
        do {
            try Data(writer.cleaned(MainThreadStack.text(of: seen, looks)).utf8).write(to: folder.appending(path: Self.sampleName))
            writer.log.write(.app, "sampled", ["folder": folder.lastPathComponent, "looks": seen.count], atOnce: true)
        } catch {
            writer.log.write(.app, "not-sampled", ["error": LogFields(error: error)], atOnce: true)
        }
    }
}

/// What macOS wrote down when Keel crashed or hung.
public enum MacReports {
    public static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports", directoryHint: .isDirectory)
    }

    private static let kinds: Set<String> = ["ips", "crash", "hang", "spin", "diag"]

    /// The name of a report without the name of this Mac, which some of them carry and which often is the one of a person:
    /// `Keel_2026-12-04-101500_Somebodys-Mac.cpu_resource.diag`.
    public static func name(of report: URL) -> String {
        report.lastPathComponent.replacing(/^(.+?[-_]\d{4}-\d\d-\d\d-\d{6})_[^.]*/) { $0.output.1 }
    }

    /// The reports about a program since a moment, the oldest first.
    public static func of(_ program: String, in folder: URL = folder, since: Date) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { file -> (URL, Date)? in
            let name = file.lastPathComponent
            guard kinds.contains(file.pathExtension), name.hasPrefix(program + "-") || name.hasPrefix(program + "_"),
                  let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, changed >= since
            else { return nil }
            return (file, changed)
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// After a run without an end: a line for each report of the last seven days that no line of the log names yet.
    public static func nameNewOnes(of program: String, in folder: URL = folder, to writer: LogWriter) {
        guard !writer.unfinishedRuns.isEmpty else { return }
        let reports = of(program, in: folder, since: Date(timeIntervalSinceNow: -7 * 86_400))
        guard !reports.isEmpty else { return }
        writer.writeWhatWaits()
        let days = LogFolder.days(in: writer.folder).compactMap {
            try? Data(contentsOf: writer.folder.appending(path: LogFolder.fileName(ofDay: $0)), options: .alwaysMapped)
        }
        for report in reports {
            let name = name(of: report)
            guard !days.contains(where: { $0.firstRange(of: Data(name.utf8)) != nil }) else { continue }
            writer.log.write(.app, "mac-report", ["file": name, "afterRuns": writer.unfinishedRuns.joined(separator: ", ")])
        }
    }
}
