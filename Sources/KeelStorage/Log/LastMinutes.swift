import Darwin
import Dispatch
import Foundation
import Synchronization
import KeelDomain

/// How much the last minutes may take.
public struct LastMinutesLimits: Sendable, Hashable {
    /// Each of the two files that take turns.
    public var fileBytes: Int
    public var copies: Int
    public var copiedBytes: Int
    /// The same reason puts nothing aside again before this has passed: one that comes in a loop would drive out all the others.
    public var secondsBetweenCopies: TimeInterval
    /// Messages that wait for the disk; what comes then is counted.
    public var waiting: Int

    public init(
        fileBytes: Int = 32_000_000, copies: Int = 5, copiedBytes: Int = 200_000_000, secondsBetweenCopies: TimeInterval = 600,
        waiting: Int = 50_000
    ) {
        self.fileBytes = fileBytes
        self.copies = copies
        self.copiedBytes = copiedBytes
        self.secondsBetweenCopies = secondsBetweenCopies
        self.waiting = waiting
    }
}

/// The last minutes, complete: every message between Keel and IB Gateway, or every event of the simulated broker, in two files in
/// `logs/` that take turns. When one is full, the other is emptied. What was private was taken out before.
///
/// `docs/dev/LOG.md` describes the form. Everything happens on one queue of its own; the messages of two seconds are packed and written
/// together (`A103`), so an end by force costs two seconds at most.
public final class LastMinutes: LastMinutesKeeper {
    /// The folder in `logs/` that holds what was put aside.
    public static let folderName = "aside"
    /// `KEELMIN1` had no packed records.
    static let magic = Array("KEELMIN2".utf8)
    static let magics = [Array("KEELMIN1".utf8), magic]
    private static let secondsInAPack = 2
    /// Why something was put aside when the person asked for it: it stays longer than what Keel put aside by itself.
    public static let notedReason = "noted"

    private struct State {
        var files: [Int32] = [-1, -1]
        var current = 0
        var size = 0
        /// Records that wait to be packed and written together, and the time of the first.
        var pack: [UInt8] = []
        var packTime: UInt64 = 0
        var isPackDue = false
        var lastCopies: [String: Date] = [:]
        var lost = 0
        var encoder: LogEncoder
    }

    private let writer: LogWriter
    private let limits: LastMinutesLimits
    private let macClock: any KeelClock
    private let queue = DispatchQueue(label: "app.nevorix.keel.last-minutes", qos: .utility)
    private let waiting = Atomic<Int>(0)
    private let state: Mutex<State>
    private let isEnded = Atomic<Bool>(false)

    public init(writer: LogWriter, limits: LastMinutesLimits = LastMinutesLimits(), macClock: any KeelClock = SystemClock()) {
        self.writer = writer
        self.limits = limits
        self.macClock = macClock
        state = Mutex(State(encoder: writer.makeEncoder()))
        collectEarlierRuns()
        writer.beforeReset { [weak self] in self?.empty() }
        writer.whenWritten([.fault]) { [weak self] line in
            self?.putAside(why: "fault", ["line": line.number, "event": line.event])
        }
    }

    deinit { state.withLock { Self.close(&$0) } }

    public var asideFolder: URL { writer.folder.appending(path: Self.folderName, directoryHint: .isDirectory) }

    // MARK: - Keeping

    public func keep(_ message: LastMinutesMessage) {
        guard !isEnded.load(ordering: .relaxed) else { return }
        guard waiting.wrappingAdd(1, ordering: .relaxed).newValue <= limits.waiting else {
            waiting.wrappingSubtract(1, ordering: .relaxed)
            state.withLock { $0.lost += 1 }
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            waiting.wrappingSubtract(1, ordering: .relaxed)
            state.withLock { state in
                if state.lost > 0 {
                    let lost = state.lost
                    state.lost = 0
                    self.append(LastMinutesMessage(direction: .event, connection: 0, content: .fields("lost") { ["count": lost] }), &state)
                }
                self.append(message, &state)
            }
        }
    }

    private func append(_ message: LastMinutesMessage, _ state: inout State) {
        let (form, version, payload): (UInt8, Int, [UInt8]) = switch message.content {
        case .frame(let data, let serverVersion): (0, serverVersion, [UInt8](data))
        case .fields(let name, let fields): (1, 0, state.encoder.json(name, fields()))
        }
        let time = UInt64(bitPattern: Int64((message.time.timeIntervalSince1970 * 1_000_000).rounded()))
        let record = Self.record(
            time: time, direction: message.direction.rawValue, form: form, connection: UInt16(truncatingIfNeeded: message.connection),
            version: UInt16(clamping: version), payload
        )
        let most = max(1, min(256_000, limits.fileBytes / 4))
        if !state.pack.isEmpty, state.pack.count + record.count > most { writePack(&state) }
        if state.pack.isEmpty { state.packTime = time }
        state.pack += record
        if state.pack.count >= most { return writePack(&state) }
        guard !state.isPackDue else { return }
        state.isPackDue = true
        queue.asyncAfter(deadline: .now() + .seconds(Self.secondsInAPack)) { [weak self] in
            guard let self else { return }
            self.state.withLock { state in
                state.isPackDue = false
                self.writePack(&state)
            }
        }
    }

    private static func record(time: UInt64, direction: UInt8, form: UInt8, connection: UInt16, version: UInt16, _ payload: [UInt8]) -> [UInt8] {
        var record: [UInt8] = []
        record.reserveCapacity(18 + payload.count)
        add(UInt32(14 + payload.count), to: &record)
        add(time, to: &record)
        record.append(direction)
        record.append(form)
        add(connection, to: &record)
        add(version, to: &record)
        return record + payload
    }

    /// What was kept since the last time, as one record: prices repeat themselves, so it takes a fraction of the room.
    private func writePack(_ state: inout State) {
        guard !state.pack.isEmpty else { return }
        let whole = state.pack
        state.pack = []
        let packed = LastMinutesPack.packed(whole).map {
            Self.record(time: state.packTime, direction: LastMinutesMessage.Direction.event.rawValue, form: LastMinutesPack.form, connection: 0, version: 0, $0)
        }
        write(packed.flatMap { $0.count < whole.count ? $0 : nil } ?? whole, &state)
    }

    private func write(_ record: [UInt8], _ state: inout State) {
        if state.files[state.current] < 0 { open(state.current, &state) }
        if state.size > Self.magic.count, state.size + record.count > limits.fileBytes {
            state.current = 1 - state.current
            if state.files[state.current] >= 0 { Darwin.close(state.files[state.current]) }
            open(state.current, &state)
        }
        guard state.files[state.current] >= 0 else { return }
        let written = record.withUnsafeBytes { Darwin.write(state.files[state.current], $0.baseAddress, $0.count) }
        if written == record.count {
            state.size += written
        } else {
            // Half a message would make the rest unreadable. A full disk costs the last minutes, nothing else.
            if written > 0 { ftruncate(state.files[state.current], off_t(state.size)) }
        }
    }

    private static func add<T: FixedWidthInteger>(_ value: T, to bytes: inout [UInt8]) {
        withUnsafeBytes(of: value.littleEndian) { bytes += $0 }
    }

    private func file(_ index: Int, of run: String? = nil) -> URL { writer.folder.appending(path: "last-\(run ?? writer.run)-\(index).bin") }

    private func open(_ index: Int, _ state: inout State) {
        guard (try? LogFolder.create(writer.folder)) != nil else { return }
        let path = file(index).path(percentEncoded: false)
        state.files[index] = Darwin.open(path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
        state.size = 0
        guard state.files[index] >= 0 else { return }
        let count = Self.magic.withUnsafeBytes { Darwin.write(state.files[index], $0.baseAddress, $0.count) }
        state.size = max(0, count)
    }

    private static func close(_ state: inout State) {
        for index in state.files.indices where state.files[index] >= 0 {
            Darwin.close(state.files[index])
            state.files[index] = -1
        }
        state.size = 0
        state.pack = []
    }

    /// Reset Keel: the files go with the rest of the folder.
    private func empty() {
        queue.sync {
            state.withLock { state in
                Self.close(&state)
                for index in 0...1 { unlink(file(index).path(percentEncoded: false)) }
                state.lastCopies = [:]
            }
        }
    }

    /// Waits until everything that was handed over is in the files.
    public func writeWhatWaits() { queue.sync { state.withLock { writePack(&$0) } } }

    /// The last thing: a run that ends in order leaves nothing to be put aside.
    public func end() {
        isEnded.store(true, ordering: .relaxed)
        queue.sync {
            state.withLock { state in
                writePack(&state)
                Self.close(&state)
            }
        }
    }

    // MARK: - Putting aside

    public func putAside(why reason: String, _ fields: LogFields) {
        queue.async { [weak self] in _ = self?.copy(why: reason, fields, isAsked: false) }
    }

    /// For the person who noted a problem: always, and the folder is there when this returns, so that the pictures can go into it.
    public func putAsideNow(why reason: String = LastMinutes.notedReason, _ fields: LogFields) async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: copy(why: reason, fields, isAsked: true)) }
        }
    }

    /// For a thread of its own that may wait, such as the one that watches the main thread.
    func putAsideAndWait(why reason: String, _ fields: LogFields) -> URL? {
        queue.sync { copy(why: reason, fields, isAsked: true) }
    }

    private func copy(why reason: String, _ fields: LogFields, isAsked: Bool) -> URL? {
        let now = macClock.now
        let files: [URL] = state.withLock { state in
            if !isAsked, let last = state.lastCopies[reason], now.timeIntervalSince(last) < limits.secondsBetweenCopies { return [] }
            state.lastCopies[reason] = now
            writePack(&state)
            // The older one first.
            return [1 - state.current, state.current].filter { state.files[$0] >= 0 }.map { file($0) }
        }
        guard !files.isEmpty || isAsked else { return nil }
        return store(files, why: reason, fields, at: now, run: writer.run, moves: false)
    }

    private func store(_ files: [URL], why reason: String, _ fields: LogFields, at now: Date, run: String, moves: Bool) -> URL? {
        var clock = NewYorkTime()
        let stamp = String(clock.text(of: now).prefix(19)).replacing(":", with: ".")
        var folder = asideFolder.appending(path: "\(stamp)-\(reason)", directoryHint: .isDirectory)
        var number = 2
        while FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            folder = asideFolder.appending(path: "\(stamp)-\(reason)-\(number)", directoryHint: .isDirectory)
            number += 1
        }
        do {
            try LogFolder.create(writer.folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for (place, file) in files.enumerated() {
                let target = folder.appending(path: "minutes-\(place + 1).bin")
                // On the same volume this is a clone: it takes no time and no room until the original changes.
                if moves { try FileManager.default.moveItem(at: file, to: target) } else { try FileManager.default.copyItem(at: file, to: target) }
            }
            let about: LogFields = (["why": reason, "time": now, "run": run] as LogFields).with(fields)
            let json = state.withLock { $0.encoder.json("aside", about) }
            try Data(json).write(to: folder.appending(path: "why.json"))
        } catch {
            // No fault: that would ask for the next copy.
            writer.log.write(.data, "not-put-aside", ["why": reason, "error": LogFields(error: error)], atMostPerMinute: 2)
            return nil
        }
        writer.log.write(.data, "put-aside", (["why": reason, "folder": folder.lastPathComponent, "ofRun": run] as LogFields).with(fields))
        tidy(but: folder)
        return folder
    }

    /// At most five, and 200 MB. The oldest goes first, and what the person noted goes last.
    private func tidy(but newest: URL) {
        let folders = Self.aside(in: writer.folder)
        var left = folders.map { (folder: $0, bytes: LogFolder.bytes(in: $0)) }
        func isNoted(_ folder: URL) -> Bool { folder.lastPathComponent.contains("-\(Self.notedReason)") }
        while left.count > 1, left.count > limits.copies || left.reduce(0, { $0 + $1.bytes }) > limits.copiedBytes {
            let others = left.indices.filter { left[$0].folder.lastPathComponent != newest.lastPathComponent }
            guard let place = others.first(where: { !isNoted(left[$0].folder) }) ?? others.first else { return }
            let gone = left.remove(at: place)
            try? FileManager.default.removeItem(at: gone.folder)
        }
    }

    /// What is put aside in a folder `logs/`, the oldest first.
    public static func aside(in logs: URL) -> [URL] {
        let folder = logs.appending(path: folderName, directoryHint: .isDirectory)
        return LogFolder.names(in: folder).filter { !$0.hasPrefix(".") }.sorted().map {
            folder.appending(path: $0, directoryHint: .isDirectory)
        }
    }

    /// The files of runs that are over: those of a run that did not end in order are put aside, the others go.
    private func collectEarlierRuns() {
        let unfinished = Set(writer.unfinishedRuns)
        var runs: [String: [URL]] = [:]
        for name in LogFolder.names(in: writer.folder) where name.hasPrefix("last-") && name.hasSuffix(".bin") {
            let run = String(name.dropFirst(5).dropLast(6))
            if run != writer.run { runs[run, default: []].append(writer.folder.appending(path: name)) }
        }
        for (run, files) in runs {
            func changed(_ file: URL) -> Date {
                (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            }
            if unfinished.contains(run) {
                let ordered = files.sorted { changed($0) < changed($1) }
                _ = store(ordered, why: "unfinished", [:], at: ordered.last.map(changed) ?? macClock.now, run: run, moves: true)
            } else if !FileManager.default.fileExists(atPath: writer.folder.appending(path: "run-\(run).running").path(percentEncoded: false)) {
                for file in files { try? FileManager.default.removeItem(at: file) }
            }
        }
    }
}

/// One message as it stands in a file of the last minutes.
public struct LastMinutesRecord: Sendable, Hashable {
    public enum Content: Sendable, Hashable {
        case frame(Data, serverVersion: Int)
        /// JSON: `{"name":…,"fields":{…}}`
        case fields(Data)
    }

    public let time: Date
    public let direction: LastMinutesMessage.Direction
    public let connection: Int
    public let content: Content

    /// The messages of a file. Half a message at the end, from an end by force, is left out.
    public static func read(_ file: URL) throws -> [LastMinutesRecord] {
        let bytes = [UInt8](try Data(contentsOf: file))
        guard LastMinutes.magics.contains(where: bytes.starts) else { throw CocoaError(.fileReadCorruptFile) }
        return records(in: bytes, from: LastMinutes.magic.count)
    }

    private static func records(in bytes: [UInt8], from start: Int) -> [LastMinutesRecord] {
        var records: [LastMinutesRecord] = []
        var place = start
        func number(_ start: Int, _ count: Int) -> UInt64 {
            bytes[start..<(start + count)].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        while place + 18 <= bytes.count {
            let length = Int(number(place, 4))
            guard length >= 14, place + 4 + length <= bytes.count, let direction = LastMinutesMessage.Direction(rawValue: bytes[place + 12])
            else { break }
            let payload = Data(bytes[(place + 18)..<(place + 4 + length)])
            if bytes[place + 13] == LastMinutesPack.form {
                guard let whole = LastMinutesPack.unpacked([UInt8](payload)) else { break }
                records += Self.records(in: whole, from: 0)
                place += 4 + length
                continue
            }
            records.append(LastMinutesRecord(
                time: Date(timeIntervalSince1970: Double(Int64(bitPattern: number(place + 4, 8))) / 1_000_000), direction: direction,
                connection: Int(number(place + 14, 2)),
                content: bytes[place + 13] == 0 ? .frame(payload, serverVersion: Int(number(place + 16, 2))) : .fields(payload)
            ))
            place += 4 + length
        }
        return records
    }

    /// Everything in a folder that was put aside, in order.
    public static func readFolder(_ folder: URL) throws -> [LastMinutesRecord] {
        try LogFolder.names(in: folder).filter { $0.hasSuffix(".bin") }.sorted().flatMap { try read(folder.appending(path: $0)) }
    }
}

extension LogEncoder {
    /// `{"name":…,"fields":{…}}`, cleaned like a line. The keys of an event follow the rules of a line about the broker.
    mutating func json(_ name: String, _ fields: LogFields) -> [UInt8] {
        var buffer: [UInt8] = []
        append(["name": name, "fields": fields] as LogFields, in: .broker, to: &buffer)
        return buffer
    }
}
