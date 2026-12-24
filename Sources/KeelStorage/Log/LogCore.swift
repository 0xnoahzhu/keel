import Darwin
import Foundation
import Synchronization
import KeelDomain

/// The inside of `LogWriter`: the buffer, the thread and the file. The thread holds it, so that a writer nobody needs any more
/// can end its thread.
///
/// Two locks. `state` is held for a few steps only, by every caller. `file` is held while lines are cleaned and written.
/// `state` may be taken inside `file`, never the other way round, and nothing from outside is called while one of them is held.
final class LogCore: Sendable {
    /// What is counted, compared or limited together.
    private struct Subject: Hashable, Comparable {
        let kind: LogKind
        let event: String
        let name: String?

        static func < (left: Subject, right: Subject) -> Bool {
            (left.kind.rawValue, left.event, left.name ?? "") < (right.kind.rawValue, right.event, right.name ?? "")
        }
    }

    private struct Counted {
        var count = 1
        let first: LogFields
        var last: LogFields
        let from: Date
        var to: Date

        mutating func add(_ fields: LogFields, at time: Date) {
            count += 1
            last = fields
            to = time
        }
    }

    /// What was counted in five minutes. It becomes lines on the writer's thread; their numbers are kept free for them.
    private struct Minute {
        let firstNumber: Int
        let time: Date
        let seconds: Double
        let broker: LogBroker
        let counts: [Subject: Counted]
        let leftOut: [Subject: Int]
    }

    private enum Waiting {
        case line(LogWaiting)
        case minute(Minute)
    }

    private struct State {
        var waiting: [Waiting] = []
        /// Everything before this one is written already.
        var next = 0
        var number = 0
        var broker = LogBroker.none
        var minute = Int.min
        var countedMinutes = Int.min
        var counts: [Subject: Counted] = [:]
        var lines: [Subject: Int] = [:]
        var leftOut: [Subject: Int] = [:]
        var remembered: [Subject: (fields: LogFields, unchanged: Int)] = [:]
        var dropped = 0
        /// The clock of the Mac without the time that has passed. It moves when somebody sets the clock.
        var clockOrigin: Double?
        var lastUptime = 0.0
        /// The clock was set by more than a day: nobody can say how old a file is.
        var isAgeUnknown = false
        var isAwake = false
        var isEnded = false
        /// Callers waited too long several times in a row: from then on they hand over only. Once alone it was a busy computer.
        var handsOver = false
        var longWaits = 0
        var lastLook = -Double.infinity
        var timeZone = ""
        var observers: [(kinds: Set<LogKind>, tell: @Sendable (LogWritten) -> Void)] = []
        var observed: Set<LogKind> = []
        var written: [LogWritten] = []
        var tellTrouble: (@Sendable (LogTrouble) -> Void)?
        var trouble: LogTrouble?
        var firstTrouble: LogTrouble?
        var isTroubleTold = false
        var closers: [@Sendable () -> Void] = []
        var threadSeconds = 0.0

        var hasWaiting: Bool { next < waiting.count }
        var isCounting: Bool { !counts.isEmpty || !leftOut.isEmpty }
    }

    private struct Output {
        var file: LogFile
        var encoder: LogEncoder
        var why = "start"
        /// A file of a later day exists already in this run; it never goes back.
        var day = ""
        var trouble: LogTrouble?
        var tryAgainAt = 0.0
        var lost = 0
        /// The limit is reached, and only the file of today is left.
        var isFull = false
        var unseen = Int.max
        var bytesByKind: [LogKind: Int] = [:]
        var isDayTooLarge = false
        /// How long files were opened during the last writing. It happens once a day, and does not count as waiting.
        var opening = Duration.zero
        var mark: Int32 = -1
    }

    let folder: URL
    let run = String(format: "%08x", UInt32.random(in: 1...UInt32.max))
    let cleaner: LogCleaner
    let unfinishedRuns: [String]
    private let about: LogAbout
    private let macClock: any KeelClock
    private let limits: LogLimits
    private let timeZone: @Sendable () -> String
    private let began: Date
    private let beganAt: Double
    private let state = Mutex(State())
    private let output: Mutex<Output>
    private let keelClock = Mutex<(any KeelClock)?>(nil)
    private let numbers = Atomic<Int>(0)
    private let bell = DispatchSemaphore(value: 0)

    /// Lines the thread writes in one go. A caller that comes meanwhile waits for these at most.
    private static let batch = 32
    private static let secondsBetweenTries = 10.0
    static let longWaitsInARow = 3

    init(
        folder: URL, cleaner: LogCleaner, about: LogAbout, macClock: any KeelClock, limits: LogLimits,
        timeZone: @escaping @Sendable () -> String, write: @escaping LogFile.Write
    ) {
        self.folder = folder
        self.cleaner = cleaner
        self.about = about
        self.macClock = macClock
        self.limits = limits
        self.timeZone = timeZone
        began = macClock.now
        beganAt = macClock.uptime
        unfinishedRuns = LogFolder.collectUnfinishedRuns(in: folder)
        output = Mutex(Output(file: LogFile(folder: folder, write: write), encoder: LogEncoder(run: run, cleaner: cleaner)))
        let zone = timeZone()
        state.withLock { $0.timeZone = zone }
    }

    /// The first file is opened here and not by the first click: at a start the disk is slow.
    func start() {
        output.withLock { output in
            let folderIsThere = (try? LogFolder.create(folder)) != nil
            if folderIsThere {
                output.mark = (try? LogFolder.openAndHold(
                    folder.appending(path: "run-\(run).running"), O_WRONLY, LOCK_EX
                )) ?? -1
            }
            _ = prepare(&output, for: macClock.now)
        }
        let thread = Thread { [self] in work() }
        thread.name = "app.nevorix.keel.log"
        // A caller may wait for the lock that this thread holds, so it must not stand behind everything else.
        thread.qualityOfService = .userInitiated
        thread.start()
        ring()
    }

    var trouble: LogTrouble? { state.withLock { $0.trouble } }
    var threadSeconds: Double { state.withLock { $0.threadSeconds } }

    func nextNumber() -> Int {
        numbers.add(1, ordering: .relaxed).newValue
    }

    func setKeelClock(_ clock: (any KeelClock)?) {
        keelClock.withLock { $0 = clock }
    }

    func setBroker(_ broker: LogBroker) {
        state.withLock { state in
            guard state.broker != broker else { return }
            closeMinute(&state)
            state.broker = broker
            // The same value from another broker is news.
            state.remembered = [:]
        }
        ring()
    }

    func whenItCannotBeWritten(_ tell: @escaping @Sendable (LogTrouble) -> Void) {
        state.withLock { $0.tellTrouble = tell }
        ring()
    }

    func whenWritten(_ kinds: Set<LogKind>, _ tell: @escaping @Sendable (LogWritten) -> Void) {
        state.withLock { state in
            state.observers.append((kinds, tell))
            state.observed.formUnion(kinds)
        }
    }

    func beforeReset(_ close: @escaping @Sendable () -> Void) {
        state.withLock { $0.closers.append(close) }
    }

    // MARK: - Handing over

    func take(_ entry: LogEntry) {
        let keelNow = keelClock.withLock { $0 }?.now
        let subject = Subject(kind: entry.kind, event: entry.event, name: entry.subject)
        let (shouldWrite, shouldRing) = state.withLock { state -> (Bool, Bool) in
            guard !state.isEnded else { return (false, false) }
            let (now, uptime) = readClocks()
            notice(now, uptime, &state)

            switch entry.way {
            case .counted:
                if state.counts[subject]?.add(entry.fields, at: now) == nil {
                    state.counts[subject] = Counted(first: entry.fields, last: entry.fields, from: now, to: now)
                }
                return (false, wakes(&state))
            case .whenChanged:
                if state.remembered[subject]?.fields == entry.fields {
                    state.remembered[subject]?.unchanged += 1
                    return (false, false)
                }
            case .written:
                break
            }

            if let limit = entry.limitPerMinute {
                let count = state.lines[subject, default: 0] + 1
                state.lines[subject] = count
                if count > limit {
                    state.leftOut[subject, default: 0] += 1
                    return (false, wakes(&state))
                }
            }
            var fields = entry.fields
            if entry.way == .whenChanged {
                if let name = entry.subject, fields["of"] == nil {
                    fields = LogFields([.init(key: "of", value: .text(name))]).with(fields)
                }
                if let unchanged = state.remembered[subject]?.unchanged, unchanged > 0 {
                    fields["unchanged"] = .integer(unchanged)
                }
                if state.remembered.count > 10_000 { state.remembered = [:] }
                state.remembered[subject] = (entry.fields, 0)
            }
            append(entry.kind, entry.event, fields, now, uptime, keelNow, &state)

            guard entry.isWrittenAtOnce, !state.handsOver else { return (false, wakes(&state)) }
            // The thread still has to look after the limits and the time zone from time to time.
            return (true, uptime - state.lastLook > 1 && wakes(&state))
        }
        if shouldWrite { writeAtOnce() }
        if shouldRing { bell.signal() }
    }

    /// The caller writes what waits, its own line last. It waits a few milliseconds at most for whoever writes at the moment;
    /// its own `write` can take longer only once.
    private func writeAtOnce() {
        let clock = ContinuousClock()
        let start = clock.now
        var waited = Duration.zero
        var isWritten = false
        while !isWritten, waited <= limits.longestWait {
            let opening = output.withLockIfAvailable { output -> Duration in
                output.opening = .zero
                while writeSome(&output, atMost: .max) {}
                return output.opening
            }
            isWritten = opening != nil
            waited = start.duration(to: clock.now) - (opening ?? .zero)
            if !isWritten { usleep(20) }
        }
        let shouldRing = state.withLock { state in
            state.longWaits = waited > limits.longestWait ? state.longWaits + 1 : 0
            if state.longWaits >= Self.longWaitsInARow, !state.handsOver {
                state.handsOver = true
                say("hand-over", ["waited": waited, "times": state.longWaits], &state)
            }
            let hasNews = !state.written.isEmpty || (state.firstTrouble != nil && !state.isTroubleTold)
            return (state.hasWaiting || hasNews) && wakes(&state)
        }
        if shouldRing { bell.signal() }
    }

    func writeWhatWaits() {
        state.withLock { closeMinute(&$0) }
        output.withLock { output in while writeSome(&output, atMost: .max) {} }
        ring()
    }

    func end(why: String) {
        let isFirst = state.withLock { state in
            guard !state.isEnded else { return false }
            closeMinute(&state)
            say("end", ["why": why, "ran": macClock.uptime - beganAt], &state)
            state.isEnded = true
            return true
        }
        guard isFirst else { return }
        output.withLock { output in
            while writeSome(&output, atMost: .max) {}
            output.file.close()
            if output.mark >= 0 {
                unlink(folder.appending(path: "run-\(run).running").path(percentEncoded: false))
                close(output.mark)
                output.mark = -1
            }
        }
        bell.signal()
    }

    func beginAgain() throws(StorageError) {
        for close in state.withLock({ $0.closers }) { close() }
        let failure = output.withLock { output -> StorageError? in
            state.withLock { state in
                state.waiting = []
                state.next = 0
                state.counts = [:]
                state.lines = [:]
                state.leftOut = [:]
                state.remembered = [:]
                state.dropped = 0
                state.trouble = nil
            }
            output.file.close()
            output.trouble = nil
            output.why = "reset"
            output.isFull = false
            output.lost = 0
            output.bytesByKind = [:]
            output.isDayTooLarge = false
            output.tryAgainAt = 0
            do throws(StorageError) {
                try LogFolder.removeAll(in: folder)
                return nil
            } catch {
                return error
            }
        }
        // The thread opens the new file.
        ring()
        if let failure { throw failure }
    }

    // MARK: - Inside `state`

    private func wakes(_ state: inout State) -> Bool {
        guard !state.isAwake else { return false }
        state.isAwake = true
        return true
    }

    private func ring() {
        if state.withLock({ wakes(&$0) }) { bell.signal() }
    }

    private func append(
        _ kind: LogKind, _ event: String, _ fields: LogFields, _ now: Date, _ uptime: Double, _ keelNow: Date?,
        _ state: inout State
    ) {
        guard state.waiting.count - state.next < limits.waiting else {
            state.dropped += 1
            return
        }
        if state.dropped > 0 {
            let dropped = state.dropped
            state.dropped = 0
            append(.log, "dropped", ["lines": dropped], now, uptime, nil, &state)
        }
        state.number += 1
        let isKeelElsewhere = keelNow.map { abs($0.timeIntervalSince(now)) > 1 } ?? false
        state.waiting.append(.line(LogWaiting(
            number: state.number, time: now, seconds: uptime - beganAt, keelTime: isKeelElsewhere ? keelNow : nil,
            broker: state.broker, kind: kind, event: event, fields: fields
        )))
    }

    /// A line of the log about itself.
    private func say(_ event: String, _ fields: LogFields, kind: LogKind = .log, _ state: inout State) {
        append(kind, event, fields, macClock.now, macClock.uptime, nil, &state)
    }

    /// Both clocks of the same moment. When Keel or the whole Mac stood still between the two, it would look as if somebody
    /// had set one of them.
    private func readClocks() -> (now: Date, uptime: Double) {
        var uptime = macClock.uptime
        var now = macClock.now
        for _ in 0..<5 {
            let after = macClock.uptime
            if after - uptime < 0.2 { break }
            uptime = after
            now = macClock.now
        }
        return (now, uptime)
    }

    /// Sees a new minute and a clock that was set.
    private func notice(_ now: Date, _ uptime: Double, _ state: inout State) {
        let origin = now.timeIntervalSince1970 - uptime
        let before = state.clockOrigin ?? began.timeIntervalSince1970 - beganAt
        // Two clocks that nobody touches go apart too, by some seconds in a night without a line.
        let tolerance = max(1, (uptime - (state.clockOrigin == nil ? beganAt : state.lastUptime)) * 0.000_2)
        state.clockOrigin = origin
        state.lastUptime = uptime
        let isSet = abs(origin - before) > tolerance
        let minute = Int((now.timeIntervalSince1970 / 60).rounded(.down))
        if minute != state.minute || isSet {
            state.lines.removeAll(keepingCapacity: true)
            state.minute = minute
        }
        // A line for each subject and minute was most of a day's log (`A103`); the last minutes hold every message.
        let counted = minute / Self.minutesOfACount
        if counted != state.countedMinutes || isSet {
            closeMinute(&state)
            state.countedMinutes = counted
        }
        guard isSet else { return }
        if abs(origin - before) > 86_400 { state.isAgeUnknown = true }
        append(
            .log, "clock-set", ["by": origin - before, "before": now.addingTimeInterval(before - origin)],
            now, uptime, nil, &state
        )
    }

    private static let minutesOfACount = 5

    private func closeMinute(_ state: inout State) {
        state.lines.removeAll(keepingCapacity: true)
        guard state.isCounting else { return }
        state.waiting.append(.minute(Minute(
            firstNumber: state.number + 1, time: macClock.now, seconds: macClock.uptime - beganAt, broker: state.broker,
            counts: state.counts, leftOut: state.leftOut
        )))
        state.number += state.counts.count + state.leftOut.count
        state.counts = [:]
        state.leftOut = [:]
    }

    // MARK: - Inside `output`

    /// Writes up to `limit` things that wait, in their order.
    ///
    /// - Returns: Whether there was something.
    private func writeSome(_ output: inout Output, atMost limit: Int) -> Bool {
        let (waiting, observed) = state.withLock { state -> (ArraySlice<Waiting>, Set<LogKind>) in
            guard state.hasWaiting else { return ([], []) }
            let end = min(state.waiting.count, state.next + min(limit, state.waiting.count))
            let part = state.waiting[state.next..<end]
            state.next = end
            if state.next == state.waiting.count {
                state.waiting = []
                state.next = 0
            } else if state.next > 4_096 {
                state.waiting.removeFirst(state.next)
                state.next = 0
            }
            return (part, state.observed)
        }
        guard !waiting.isEmpty else { return false }

        var buffer: [UInt8] = []
        var written: [LogWritten] = []
        for thing in waiting {
            for line in Self.lines(of: thing) {
                let day = max(output.day, output.encoder.newYork.day(of: line.time))
                if !buffer.isEmpty, day != output.day {
                    write(&buffer, &written, &output)
                }
                guard !buffer.isEmpty || prepare(&output, for: line.time) else {
                    output.lost += 1
                    continue
                }
                let start = buffer.count
                output.encoder.append(line, to: &buffer)
                output.bytesByKind[line.kind, default: 0] += buffer.count - start
                if observed.contains(line.kind) {
                    written.append(LogWritten(
                        kind: line.kind, event: line.event, number: line.number,
                        text: String(decoding: buffer[start..<(buffer.count - 1)], as: UTF8.self)
                    ))
                }
            }
        }
        write(&buffer, &written, &output)
        return true
    }

    private func write(_ buffer: inout [UInt8], _ told: inout [LogWritten], _ output: inout Output) {
        guard !buffer.isEmpty else { return }
        let (written, trouble) = output.file.append(buffer)
        if let trouble {
            // What is lost: the lines whose end did not reach the file.
            output.lost += buffer[written...].count { $0 == 0x0A }
            fail(trouble, &output)
        } else if !told.isEmpty {
            let news = told
            state.withLock { $0.written += news }
        }
        output.unseen = output.unseen > .max - written ? .max : output.unseen + written
        buffer.removeAll(keepingCapacity: true)
        told = []
    }

    /// Makes sure that the file of the day is open, with its head.
    ///
    /// - Returns: Whether lines can be written.
    private func prepare(_ output: inout Output, for time: Date) -> Bool {
        let day = max(output.day, output.encoder.newYork.day(of: time))
        if output.trouble == nil, !output.isFull, output.file.isReady(for: day) { return true }
        if output.isFull {
            guard day != output.day else { return false }
            output.isFull = false
        } else if output.trouble != nil, macClock.uptime < output.tryAgainAt {
            return false
        }
        let start = ContinuousClock.now
        defer { output.opening += start.duration(to: .now) }
        let isFirst = output.day.isEmpty
        let why = output.why != "" ? output.why : (day != output.day ? "day" : (output.trouble == nil ? "missing" : "again"))
        if day != output.day {
            output.bytesByKind = [:]
            output.isDayTooLarge = false
        }
        do throws(LogTrouble) {
            try output.file.open(day: day)
        } catch {
            fail(error, &output)
            return false
        }
        output.day = day
        output.unseen = .max
        guard writeHead(why, isFirst: isFirst, time, &output) else { return false }
        output.why = ""
        if let trouble = output.trouble {
            output.trouble = nil
            let lost = output.lost
            output.lost = 0
            state.withLock { state in
                state.trouble = nil
                say("again", ["lost": lost, "code": trouble.code, "error": trouble.text], &state)
            }
        }
        return true
    }

    private func writeHead(_ why: String, isFirst: Bool, _ time: Date, _ output: inout Output) -> Bool {
        var fields: LogFields = [
            "form": LogWriter.form, "why": why, "version": about.version, "commit": about.commit, "macOS": about.system,
            "language": about.language, "timeZone": timeZone(), "began": began
        ]
        if isFirst, !unfinishedRuns.isEmpty { fields["unfinished"] = unfinishedRuns.logValue }
        var buffer: [UInt8] = []
        // A head is made where the file is opened. It has no number of its own, so that a gap in them means a missing line.
        output.encoder.append(
            LogWaiting(
                number: 0, time: time, seconds: macClock.uptime - beganAt, keelTime: nil,
                broker: state.withLock { $0.broker }, kind: .log, event: "head", fields: fields
            ),
            to: &buffer
        )
        if let trouble = output.file.append(buffer).trouble {
            fail(trouble, &output)
            return false
        }
        return true
    }

    private func fail(_ trouble: LogTrouble, _ output: inout Output) {
        output.file.close()
        output.trouble = trouble
        output.tryAgainAt = macClock.uptime + Self.secondsBetweenTries
        state.withLock { state in
            state.trouble = trouble
            if state.firstTrouble == nil { state.firstTrouble = trouble }
        }
    }

    private static func lines(of thing: Waiting) -> [LogWaiting] {
        switch thing {
        case .line(let line):
            return [line]
        case .minute(let minute):
            var lines: [LogWaiting] = []
            func add(_ kind: LogKind, _ event: String, _ fields: LogFields) {
                lines.append(LogWaiting(
                    number: minute.firstNumber + lines.count, time: minute.time, seconds: minute.seconds, keelTime: nil,
                    broker: minute.broker, kind: kind, event: event, fields: fields
                ))
            }
            for (subject, counted) in minute.counts.sorted(by: { $0.key < $1.key }) {
                add(subject.kind, subject.event, [
                    "of": subject.name, "count": counted.count, "from": counted.from, "to": counted.count == 1 ? nil : counted.to,
                    "first": counted.first.isEmpty ? nil : counted.first,
                    // What did not change is said once: at night that is nearly everything.
                    "last": counted.last == counted.first || counted.last.isEmpty ? nil : counted.last
                ])
            }
            for (subject, count) in minute.leftOut.sorted(by: { $0.key < $1.key }) {
                add(.log, "left-out", ["lines": count, "of": subject.name, "line": "\(subject.kind.rawValue) \(subject.event)"])
            }
            return lines
        }
    }

    // MARK: - The thread

    private func work() {
        while true {
            let pause = state.withLock { state -> Double? in
                // A minute that was counted ends without anybody calling; a disk that was full is tried again.
                state.isCounting ? 1 : (state.trouble != nil ? Self.secondsBetweenTries : nil)
            }
            if let pause { _ = bell.wait(timeout: .now() + pause) } else { bell.wait() }
            let isEnded = state.withLock { state in
                state.isAwake = false
                return state.isEnded
            }
            if isEnded { tell(); return }
            autoreleasepool { workOnce() }
        }
    }

    private func workOnce() {
        let zone = timeZone()
        state.withLock { state in
            let (now, uptime) = readClocks()
            state.lastLook = uptime
            notice(now, uptime, &state)
            if zone != state.timeZone {
                say("time-zone", ["from": state.timeZone, "to": zone], &state)
                state.timeZone = zone
            }
        }
        repeat {} while output.withLock { writeSome(&$0, atMost: Self.batch) }
        lookAfterTheFolder()
        tell()
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        let seconds = Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
        state.withLock { $0.threadSeconds = seconds }
    }

    /// Opens the file when nothing opened it yet, and keeps the limits. The folder is searched without holding a lock.
    private func lookAfterTheFolder() {
        let step = max(1, min(8_000_000, limits.bytes / 50))
        let isAgeUnknown = state.withLock { $0.isAgeUnknown }
        let today = output.withLock { output -> String? in
            guard !state.withLock({ $0.isEnded }) else { return nil }
            _ = prepare(&output, for: macClock.now)
            let isTooLarge = output.file.isOpen && !output.isDayTooLarge && output.file.size > limits.bytesOfADay
            if isTooLarge {
                output.isDayTooLarge = true
                let kinds = LogFields(
                    output.bytesByKind.sorted { $0.value > $1.value }.map { .init(key: $0.key.rawValue, value: .integer($0.value)) }
                )
                state.withLock { state in
                    say("too-much", ["bytes": output.file.size, "bytesByKind": kinds], kind: .fault, &state)
                }
            }
            guard output.unseen >= step, output.file.isOpen else { return nil }
            output.unseen = 0
            return output.day
        }
        let size = today.map { LogFolder.tidy(folder, today: $0, limits: limits, byAge: !isAgeUnknown) } ?? 0
        output.withLock { output in
            if size > limits.bytes, output.day == today {
                fail(LogTrouble(code: EDQUOT), &output)
                output.isFull = true
            }
            while writeSome(&output, atMost: .max) {}
        }
    }

    /// Tells the others. No lock is held, so they may do what they like, but for waiting for the log.
    private func tell() {
        let (written, observers, tellTrouble, trouble) = state.withLock { state in
            let written = state.written
            state.written = []
            var tellTrouble: (@Sendable (LogTrouble) -> Void)?
            if !state.isTroubleTold, state.firstTrouble != nil, let handler = state.tellTrouble {
                state.isTroubleTold = true
                tellTrouble = handler
            }
            return (written, state.observers, tellTrouble, state.firstTrouble)
        }
        if let tellTrouble, let trouble { tellTrouble(trouble) }
        for line in written {
            for observer in observers where observer.kinds.contains(line.kind) { observer.tell(line) }
        }
    }
}
