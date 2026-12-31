import Darwin
import Foundation
import Synchronization
import Testing
import KeelDomain
@testable import KeelStorage

/// The work of the threads below. The names stand in the records, so nothing here is private or inlined.
enum LookedAt {
    static let answer: UInt64 = sum(1)

    @inline(never) static func sum(_ start: UInt64) -> UInt64 {
        var value = start
        for number in 0..<20_000 as Range<UInt64> { value = (value &* 6_364_136_223_846_793_005) &+ number }
        return value
    }

    /// The same sum again and again: a register that came back wrong would give another one.
    /// Until the looks are taken: after a fixed time the thread can have ended before a busy Mac lets the first look at it (`.thread`).
    @inline(never) static func addsUpForAWhile(until isOver: borrowing Atomic<Bool>) -> Bool {
        var isRight = true
        while !isOver.load(ordering: .relaxed) { isRight = isRight && sum(1) == answer }
        return isRight
    }

    @inline(never) static func sleepsForAWhile(_ microseconds: UInt32) -> Bool { usleep(microseconds) == 0 }

    @inline(never) static func sleepsForAWhile(until isOver: borrowing Atomic<Bool>) -> Bool {
        var isRight = true
        while !isOver.load(ordering: .relaxed) { isRight = usleep(300_000) == 0 && isRight }
        return isRight
    }

    @inline(never) static func goesDown(_ steps: Int, then work: () -> Bool) -> Bool {
        steps == 0 ? work() : goesDown(steps - 1, then: work) && steps > 0
    }

    @inline(never) static func addsUpInATask(_ thread: borrowing Mutex<thread_act_t?>, until isOver: borrowing Atomic<Bool>) async -> Bool {
        thread.withLock { $0 = mach_thread_self() }
        return addsUpForAWhile(until: isOver)
    }

    @inline(never) static func takesAndFreesMemory(until isOver: borrowing Atomic<Bool>) -> Bool {
        var number = 1
        while !isOver.load(ordering: .relaxed) {
            number = number % 4_000 + 7
            free(malloc(number * 16))
            var some = [Int](repeating: number, count: number)
            some.append(number)
            if some.count != number + 1 { return false }
        }
        return true
    }
}

/// A thread that does one thing, with a reference to its name in the kernel that outlives it.
final class LookedAtThread: Sendable {
    private let port = Mutex<thread_act_t?>(nil)
    private let result = Mutex<Bool?>(nil)

    init(_ work: @escaping @Sendable () -> Bool) {
        let thread = Thread { [self] in
            port.withLock { $0 = mach_thread_self() }
            let answer = work()
            result.withLock { $0 = answer }
        }
        thread.stackSize = 4 << 20
        thread.start()
    }

    deinit { port.withLock { if let port = $0 { mach_port_deallocate(task_self_trap(), port) } } }

    var thread: thread_act_t {
        get async throws {
            while true {
                if let port = port.withLock({ $0 }) { return port }
                try await Task.sleep(for: .milliseconds(1))
            }
        }
    }

    var answer: Bool {
        get async throws {
            while true {
                if let result = result.withLock({ $0 }) { return result }
                try await Task.sleep(for: .milliseconds(1))
            }
        }
    }
}

@Suite("A126: Keel's own record of a hang", .timeLimit(.minutes(2)))
struct MainThreadStackTests {
    typealias Limits = MainThreadStack.Limits

    /// The looks block the thread that takes them: one of their own, not one that other tests wait for.
    private static func looks(
        at thread: thread_act_t, _ limits: Limits = Limits()
    ) async -> Result<[MainThreadStack.Look], MainThreadStack.Failure> {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                do throws(MainThreadStack.Failure) {
                    continuation.resume(returning: .success(try MainThreadStack.looks(at: thread, limits)))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
    }

    private static func root() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "keel-stack-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func writer(_ root: URL, clock: any KeelClock = SystemClock()) -> LogWriter {
        LogWriter(
            rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"), macClock: clock,
            limits: LogLimits(longestWait: .seconds(60))
        )
    }

    @Test("A thread that works: its function stands in the first lines and in the tree, and it ends with the right result")
    func namedFunction() async throws {
        let isOver = Flag()
        let worker = LookedAtThread { LookedAt.addsUpForAWhile(until: isOver.isSet) }
        let limits = Limits(looks: 20)
        let looked = try await Self.looks(at: worker.thread, limits)
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await worker.answer)
        let looks = try looked.get()
        #expect(looks.count > 1)
        let text = MainThreadStack.text(of: looks, limits)
        let parts = text.components(separatedBy: "Call graph")
        #expect(parts.count == 2 && parts.allSatisfy { $0.contains("addsUpForAWhile") }, "\(text)")
        #expect(text.contains("LookedAtThread.init") && text.contains("_pthread_start  (in libsystem_pthread.dylib)"), "\(text)")
        // Names of images and functions only.
        #expect(!text.contains("/Volumes") && !text.contains("/usr/") && !text.contains("/System/") && !text.contains(NSHomeDirectory()))
    }

    @Test("A thread that sleeps in the kernel: the function that only the link register knows is there, and none is there twice")
    func linkRegister() async throws {
        let isOver = Flag()
        let worker = LookedAtThread { LookedAt.sleepsForAWhile(until: isOver.isSet) }
        let thread = try await worker.thread
        try await Task.sleep(for: .milliseconds(50))
        let limits = Limits(looks: 5)
        let looked = await Self.looks(at: thread, limits)
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await worker.answer)
        let text = MainThreadStack.text(of: try looked.get(), limits)
        let first = try #require(text.components(separatedBy: "Call graph").first)
        for name in ["sleepsForAWhile", " usleep ", " nanosleep "] {
            #expect(first.components(separatedBy: name).count == 2, "\(name) in \(first)")
        }
    }

    @Test("A function of a task: the async function that called it is there")
    func task() async throws {
        let port = Port(), isOver = Flag()
        let work = Task.detached { await LookedAt.addsUpInATask(port.thread, until: isOver.isSet) }
        while port.thread.withLock({ $0 == nil }) { try await Task.sleep(for: .milliseconds(1)) }
        let thread = try #require(port.thread.withLock { $0 })
        let limits = Limits(looks: 10)
        let looks = await Self.looks(at: thread, limits)
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(await work.value)
        mach_port_deallocate(task_self_trap(), thread)
        let text = MainThreadStack.text(of: try looks.get(), limits)
        #expect(text.contains("addsUpForAWhile") && text.contains("addsUpInATask"), "\(text)")
    }

    private final class Port: Sendable { let thread = Mutex<thread_act_t?>(nil) }

    @Test("More functions than a look takes: the inner ones are there, it says so, and the text keeps to its 200 lines")
    func deep() async throws {
        let isOver = Flag()
        let worker = LookedAtThread { LookedAt.goesDown(400) { LookedAt.addsUpForAWhile(until: isOver.isSet) } }
        let limits = Limits(looks: 10)
        let looked = try await Self.looks(at: worker.thread, limits)
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await worker.answer)
        let looks = try looked.get()
        #expect(looks.contains { $0.isCut && $0.callers.count == 127 } && looks.allSatisfy { $0.callers.count <= 127 })
        let text = MainThreadStack.text(of: looks, limits)
        #expect(text.contains("addsUpForAWhile") && text.contains("the outer functions are left out"), "\(text)")
        #expect(text.split(separator: "\n", omittingEmptySubsequences: false).count <= 201)
        let short = MainThreadStack.text(of: looks, Limits(looks: 10, lines: 30)).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(short.count == 31 && short[29].contains("more lines are left out"))
    }

    @Test("Equal stacks are counted, the most frequent first")
    func counted() throws {
        // Addresses of functions that every Mac has.
        func address(_ name: String) -> UInt { UInt(bitPattern: dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)) }
        let (outer, often, seldom) = (address("getenv") + 4, address("strlen") + 4, address("atoi") + 4)
        func look(_ inner: UInt) -> MainThreadStack.Look { MainThreadStack.Look(position: inner, link: 0, callers: [outer]) }
        let text = MainThreadStack.text(of: [look(seldom), look(often), look(often), look(often), look(seldom)])
        let tree = try #require(text.components(separatedBy: "Call graph").last).split(separator: "\n").dropFirst()
        #expect(tree.map { $0.split(separator: " ").first } == ["5", "3", "2"], "\(text)")
        #expect(tree.first?.contains("getenv") == true && tree.last?.contains("atoi") == true)
        #expect(text.contains("(3 of 5)"))
    }

    @Test("A thread that takes and frees memory without a pause: two hundred records in a row, and nothing stands still")
    func memory() async throws {
        let isOver = Flag()
        let worker = LookedAtThread { LookedAt.takesAndFreesMemory(until: isOver.isSet) }
        let thread = try await worker.thread
        let records = Flag()
        // It takes no memory itself. Were the thread left standing with the lock of malloc, this one would let it go on, and the test fails.
        let watchdog = LookedAtThread {
            var (last, since) = (-1, DispatchTime.now().uptimeNanoseconds)
            while !isOver.isSet.load(ordering: .relaxed) {
                usleep(20_000)
                let (count, now) = (records.count.load(ordering: .relaxed), DispatchTime.now().uptimeNanoseconds)
                if count != last { (last, since) = (count, now) }
                if now - since > 10_000_000_000 {
                    thread_resume(thread)
                    return false
                }
            }
            return true
        }
        let limits = Limits(looks: 5, pause: 0.000_5)
        let withNames: Int = try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result {
                    var named = 0
                    for _ in 0..<200 {
                        let text = MainThreadStack.text(of: try MainThreadStack.looks(at: thread, limits), limits)
                        if text.contains("takesAndFreesMemory") { named += 1 }
                        records.count.add(1, ordering: .relaxed)
                    }
                    return named
                })
            }
        }
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await watchdog.answer, "no record for ten seconds")
        #expect(try await worker.answer)
        // Only the first can be taken before the thread has come to its work.
        #expect(withNames >= 199)
    }

    private final class Flag: Sendable {
        let isSet = Atomic(false)
        let count = Atomic(0)
    }

    @Test("A thread that ends in the middle of the looks, before them, or is the one that asks: a record or a reason, no crash")
    func ends() async throws {
        for microseconds in [0, 100, 500, 2_000, 5_000, 10_000, 20_000] as [UInt32] {
            for _ in 0..<5 {
                let worker = LookedAtThread { LookedAt.sleepsForAWhile(microseconds) }
                let thread = try await worker.thread
                switch await Self.looks(at: thread, Limits(looks: 5_000, pause: 0.001)) {
                case .success(let looks): #expect(!MainThreadStack.text(of: looks).isEmpty && looks.count < 5_000)
                case .failure(let failure): #expect(failure == .thread)
                }
                #expect(try await worker.answer)
            }
        }
        let worker = LookedAtThread { true }
        let thread = try await worker.thread
        #expect(try await worker.answer)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await Self.looks(at: thread) == .failure(.thread))

        let own = LookedAtThread {
            let own = mach_thread_self()
            defer { mach_port_deallocate(task_self_trap(), own) }
            return (try? MainThreadStack.looks(at: own)) == nil
        }
        #expect(try await own.answer)
    }

    @Test("Three records a day, those of an earlier run too; the next day has three of its own")
    func threeADay() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = TestClock()
        let isOver = Flag()
        let worker = LookedAtThread {
            while !isOver.isSet.load(ordering: .relaxed) { usleep(5_000) }
            return true
        }
        let thread = try await worker.thread
        let limits = Limits(looks: 2, pause: 0.001)
        func records(_ times: Int) -> (sampled: Int, files: Int) {
            let writer = Self.writer(root, clock: clock)
            let minutes = LastMinutes(writer: writer, macClock: clock)
            let watch = HangWatch(writer: writer, minutes: minutes, macClock: clock)
            for _ in 0..<times {
                watch.sample(thread, [:], limits) { true }
                clock.advance(by: .seconds(60))
            }
            minutes.end()
            writer.end(why: "test")
            let lines = LogReader(rootDirectory: root).lines(run: writer.run)
            let files = LastMinutes.aside(in: root.appending(path: "logs")).count {
                FileManager.default.fileExists(atPath: $0.appending(path: "sample.txt").path(percentEncoded: false))
            }
            return (lines.count { $0.event == "sampled" && $0["looks"]?.number == 2 }, files)
        }
        #expect(records(2) == (2, 2))
        #expect(records(2) == (1, 3))
        #expect(records(1) == (0, 3))
        clock.advance(by: .seconds(86_400))
        #expect(records(4).sampled == 3)
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await worker.answer)
    }

    @Test("Nothing to look at: not-sampled says why, and the last minutes are put aside all the same")
    func notSampled() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        let watch = HangWatch(writer: writer, minutes: minutes)
        // It lives until both are written: putting the minutes aside can take longer than any fixed time.
        let isOver = Flag()
        let worker = LookedAtThread {
            while !isOver.isSet.load(ordering: .relaxed) { usleep(5_000) }
            return true
        }
        let thread = try await worker.thread
        watch.sample(thread, [:]) { false }
        watch.sample(nil, [:]) { true }
        isOver.isSet.store(true, ordering: .relaxed)
        #expect(try await worker.answer)
        minutes.end()
        writer.end(why: "test")
        let lines = LogReader(rootDirectory: root).lines(run: writer.run)
        #expect(lines.filter { $0.event == "not-sampled" }.map { $0["why"]?.text }
            == ["the thread went on before the first look", "the thread could not be stopped"])
        #expect(!lines.contains { $0.event == "sampled" } && LastMinutes.aside(in: root.appending(path: "logs")).count == 2)
    }

    @Test("Whoever judges the silence of the Gateway hears of a hang while it lasts and after it (`A246`)")
    @MainActor
    func hangIsNoted() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let standstill = Standstill()
        let watch = HangWatch(writer: writer, minutes: nil, limits: .init(pause: 0.01, toSayIt: 0.1, toSample: 30), standstill: standstill)
        watch.start()
        try await Task.sleep(for: .milliseconds(50))
        // The main thread is held on purpose, and looks for itself.
        let end = Date().addingTimeInterval(5)
        var seen: TimeInterval?
        while seen == nil, Date() < end {
            usleep(20_000)
            seen = standstill.age(at: SystemClock().uptime)
        }
        #expect(seen == 0)
        watch.end()
        var age: TimeInterval = 0
        for _ in 0..<200 where age == 0 {
            try await Task.sleep(for: .milliseconds(20))
            age = standstill.age(at: SystemClock().uptime) ?? 0
        }
        #expect(age > 0)
        writer.end(why: "test")
    }

    @Test("Keel starts no other program: macOS would ask the person about it")
    func noOtherProgram() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        #expect(files.count > 100)
        // The one exception (A193): the helper out of the same signed Keel, which puts a new version in place once Keel has closed. No program can
        // exchange itself while it runs, and macOS asks nobody about a program that lies in the app itself.
        #expect(files.contains { $0.path.hasSuffix("Sources/KeelUpdate/HelperLink.swift") })
        for file in files where !file.path.hasSuffix("Sources/KeelUpdate/HelperLink.swift") {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in [/\bProcess\(/, /\bProcess\.(?:init|run)\b/, /\bNSTask\b/, /\bposix_spawnp?\b/, /\bpopen\(/, /\bexecvp?e?\(/, /\bNSUserUnixTask\b/] where text.contains(word) {
                Issue.record("\(file.lastPathComponent) starts a program")
            }
        }
    }
}
