import Darwin
import Foundation
import Synchronization
import KeelDomain
@testable import KeelStorage

/// A folder of its own, a clock that the test moves, a disk that does what the test wants.
final class LogBench: Sendable {
    /// Wednesday, December 23, 2026, 10:00:00 in New York.
    static let morning = Date(timeIntervalSince1970: 1_798_038_000)

    enum Disk: Sendable {
        case fine
        /// So many bytes still fit.
        case full(after: Int)
        case slow(Duration)
    }

    let root: URL
    let clock = TestClock(now: LogBench.morning)
    let zone = Mutex("America/New_York")
    let disk = Mutex(Disk.fine)
    let home = "/Homes/somebody"

    init() throws {
        root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log")
    }

    deinit {
        chmod(root.path(percentEncoded: false), 0o700)
        try? FileManager.default.removeItem(at: root)
    }

    var reader: LogReader { LogReader(rootDirectory: root) }
    var folder: URL { root.appending(path: "logs") }

    /// With its usual limits it waits long: a computer that is busy must not make it hand over.
    func writer(limits: LogLimits = LogLimits(longestWait: .seconds(60)), clock: (any KeelClock)? = nil) -> LogWriter {
        LogWriter(
            rootDirectory: root, about: LogAbout(version: "1.0", commit: "abc1234", system: "macOS 27", language: "en"),
            macClock: clock ?? self.clock, limits: limits, homeDirectory: home,
            timeZone: { [self] in zone.withLock { $0 } },
            write: { [self] descriptor, buffer in write(descriptor, buffer) }
        )
    }

    private func write(_ descriptor: Int32, _ buffer: UnsafeRawBufferPointer) -> Int {
        var room = buffer.count
        var pause: Duration?
        disk.withLock { disk in
            switch disk {
            case .fine: break
            case .full(let left):
                room = min(room, left)
                disk = .full(after: left - room)
            case .slow(let duration): pause = duration
            }
        }
        if let pause { usleep(UInt32(pause / .microseconds(1))) }
        guard room > 0 else {
            errno = ENOSPC
            return -1
        }
        return Darwin.write(descriptor, buffer.baseAddress, room)
    }

    /// Everything that stands in `logs/`, as text.
    func everything() -> String {
        LogFolder.names(in: folder).sorted().map { name in
            let data = (try? Data(contentsOf: folder.appending(path: name))) ?? Data()
            return name + "\n" + String(decoding: data, as: UTF8.self)
        }.joined()
    }

    func put(_ text: String, inDay day: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: "keel-\(day).jsonl"))
    }

    /// Waits for something that the writer's own thread does.
    static func until(_ isTrue: () -> Bool) async -> Bool {
        for _ in 0..<2_000 {
            if isTrue() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return isTrue()
    }

    // MARK: - The program that is ended by force

    static func startProbe(_ arguments: [String]) throws -> (process: Process, input: Pipe, output: Pipe) {
        var image = Dl_info()
        dladdr(#dsohandle, &image)
        var folder = URL(filePath: String(cString: image.dli_fname))
        var probe = folder
        repeat {
            folder.deleteLastPathComponent()
            probe = folder.appending(path: "KeelLogProbe")
        } while !FileManager.default.isExecutableFile(atPath: probe.path(percentEncoded: false)) && folder.pathComponents.count > 2
        let process = Process()
        process.executableURL = probe
        process.arguments = arguments
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        return (process, input, output)
    }

    /// Runs it to its end and gives back the number of its run.
    static func runProbe(_ arguments: [String]) async throws -> (run: String, status: Int32, wasEndedByForce: Bool) {
        let (process, _, output) = try startProbe(arguments)
        var text = ""
        for try await line in output.fileHandleForReading.bytes.lines { text += line + "\n" }
        while process.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        return (run(in: text), process.terminationStatus, process.terminationReason == .uncaughtSignal)
    }

    static func run(in text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
    }
}
