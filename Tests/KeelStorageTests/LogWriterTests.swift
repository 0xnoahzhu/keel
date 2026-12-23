import Darwin
import Foundation
import Synchronization
import Testing
import KeelDomain
@testable import KeelStorage

@Suite("The file of the log")
struct LogWriterTests {
    // MARK: - The form

    @Test("A line says when, which run, which broker, what and with what, and the first one says what Keel it was")
    func formOfALine() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.view, "page", ["page": "trade"])
        writer.log.setBroker(.paper)
        writer.log.setKeelClock(TestClock(now: LogBench.morning.addingTimeInterval(0.5)))
        bench.clock.advance(by: .milliseconds(1_250))
        writer.log.write(.do, "close", ["what": "a \"sheet\"\nof two lines \u{1}", "price": 184.35, "none": Double.nan])
        writer.log.setKeelClock(TestClock(now: TestClock.canonicalNow))
        writer.log.write(.do, "again")

        let text = try String(contentsOf: bench.folder.appending(path: "keel-2026-12-23.jsonl"), encoding: .utf8)
        let lines = text.split(separator: "\n")
        #expect(lines.count == 4)
        #expect(lines[2] == """
            {"time":"2026-12-23T10:00:01.250-05:00","run":"\(writer.run)","n":2,"up":1.25,"broker":"paper","kind":"do",\
            "event":"close","fields":{"what":"a \\"sheet\\"\\nof two lines \\u0001","price":184.35,"none":"nan"}}
            """)

        let read = bench.reader.lines()
        #expect(read.map(\.number) == [0, 1, 2, 3])
        #expect(read[0].kind == .log)
        #expect(read[0].event == "head")
        #expect(read[0]["form"]?.integer == 1)
        #expect(read[0]["version"]?.text == "1.0")
        #expect(read[0]["commit"]?.text == "abc1234")
        #expect(read[0]["macOS"]?.text == "macOS 27")
        #expect(read[0]["language"]?.text == "en")
        #expect(read[0]["timeZone"]?.text == "America/New_York")
        #expect(read[1].broker == .none)
        #expect(read[2].keelTime == nil)
        #expect(read[3].keelTime == "2026-12-04T13:52:00.000-05:00")
        #expect(read[2]["what"]?.text == "a \"sheet\"\nof two lines \u{1}")
    }

    @Test("The time of New York is right over the changes of the clocks")
    func newYorkTime() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/New_York")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"
        var newYork = NewYorkTime()
        // Some hours around both changes of 2026, minute by minute, and the whole year in steps of nine hours.
        let changes = [1_772_953_200.0, 1_793_512_800].flatMap { middle in (-300...300).map { middle + Double($0) * 60 } }
        let year = (0..<1_000).map { 1_772_300_000 + Double($0) * 32_437 }
        for seconds in changes + year {
            let date = Date(timeIntervalSince1970: seconds + 0.125)
            let text = newYork.text(of: date)
            guard text == formatter.string(from: date), text.hasPrefix(newYork.day(of: date)) else {
                Issue.record("\(text) instead of \(formatter.string(from: date))")
                return
            }
        }
        #expect(newYork.day(of: .distantPast).count == 10)
    }

    @Test("Only the person can read it")
    func permissions() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.do, "x", ["account": "DU7654321"])
        var info = stat()
        stat(bench.folder.path(percentEncoded: false), &info)
        #expect(info.st_mode & 0o777 == 0o700)
        for name in ["logs/keel-2026-12-23.jsonl", "data/log-accounts.json"] {
            #expect(stat(bench.root.appending(path: name).path(percentEncoded: false), &info) == 0)
            #expect(info.st_mode & 0o777 == 0o600)
        }
    }

    @Test("Version and commit come from the app")
    func about() throws {
        let bench = try LogBench()
        let resources = bench.root.appending(path: "Sample.app/Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "1.2", "CFBundleIdentifier": "app.nevorix.sample"], format: .xml, options: 0
        )
        try plist.write(to: resources.deletingLastPathComponent().appending(path: "Info.plist"))
        try Data("199b4d3+".utf8).write(to: resources.appending(path: "commit.txt"))
        let bundle = try #require(Bundle(url: bench.root.appending(path: "Sample.app")))
        let about = LogAbout(bundle: bundle, language: "zh-Hans")
        #expect(about.version == "1.2")
        #expect(about.commit == "199b4d3+")
        #expect(about.language == "zh-Hans")
        #expect(!about.system.isEmpty)
    }

    // MARK: - When it is written

    @Test("What a person does is in the file when the call returns, with everything before it")
    func atOnce() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for index in 1...20 {
            writer.log.write(.view, "scroll", ["index": index])
            writer.log.write(.press, "click", ["index": index])
            #expect(bench.reader.lines().last?["index"]?.integer == index)
        }
        #expect(bench.reader.lines().map(\.number) == Array(0...40))
    }

    @Test("Everything else is written by the thread of the writer, without anybody waiting for it")
    func byTheThread() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.view, "page", ["page": "trade"])
        #expect(await LogBench.until { bench.reader.lines(kind: .view).count == 1 })
    }

    @Test("Many callers at the same time lose nothing and mix nothing")
    func manyCallers() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        await withTaskGroup(of: Void.self) { group in
            for caller in 0..<8 {
                group.addTask {
                    for index in 0..<250 {
                        writer.log.write(index % 5 == 0 ? .order : .out, "step", ["caller": caller, "index": index])
                    }
                }
            }
        }
        writer.end(why: "test")
        let lines = bench.reader.lines()
        #expect(lines.map(\.number) == Array(0...2_001))
        for caller in 0..<8 {
            #expect(lines.filter { $0["caller"]?.integer == caller }.compactMap { $0["index"]?.integer } == Array(0..<250))
        }
    }

    @Test("A caller that waited longer than allowed hands over from then on, and a line says so")
    func slowDisk() async throws {
        let bench = try LogBench()
        let writer = bench.writer(limits: LogLimits(longestWait: .milliseconds(5)))
        bench.disk.withLock { $0 = .slow(.milliseconds(30)) }
        writer.log.write(.do, "first")
        let clock = ContinuousClock()
        let waits = (0..<20).map { index in clock.measure { writer.log.write(.do, "next", ["index": index]) } }
        // Not the longest: a busy computer can stop a thread for that long anywhere.
        #expect(waits.sorted()[10] < .milliseconds(5))
        #expect(await LogBench.until { bench.reader.lines(kind: .do).count == 21 })
        let said = bench.reader.lines(kind: .log, event: "hand-over")
        #expect(said.count == 1)
        #expect((said.first?["waited"]?.number ?? 0) >= 0.005)
    }

    @Test("A caller does not wait for somebody else's slow writing")
    func slowNeighbour() async throws {
        let bench = try LogBench()
        let writer = bench.writer(limits: LogLimits(longestWait: .milliseconds(5)))
        writer.writeWhatWaits()
        bench.disk.withLock { $0 = .slow(.seconds(2)) }
        writer.log.write(.view, "written by the thread")
        // Until the thread is in the middle of it.
        try await Task.sleep(for: .milliseconds(200))
        bench.disk.withLock { $0 = .fine }
        let waited = ContinuousClock().measure { writer.log.write(.do, "click") }
        #expect(waited < .seconds(1))
        #expect(await LogBench.until { bench.reader.lines(kind: .do).count == 1 })
    }

    // MARK: - What is counted

    @Test("Prices are counted by contract and minute, with the first and the last")
    func countedByMinute() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for second in 0..<90 {
            for (symbol, price) in [("NVDA", 184.0), ("TSM", 201.0)] {
                writer.log.count(.broker, "quote", of: symbol, ["last": price + Double(second)])
            }
            bench.clock.advance(by: .seconds(1))
        }
        writer.writeWhatWaits()
        let lines = bench.reader.lines(kind: .broker, event: "quote")
        #expect(lines.map { $0["of"]?.text } == ["NVDA", "TSM", "NVDA", "TSM"])
        #expect(lines.map { $0["count"]?.integer } == [60, 60, 30, 30])
        #expect(lines[0]["from"]?.text == "2026-12-23T10:00:00.000-05:00")
        #expect(lines[0]["to"]?.text == "2026-12-23T10:00:59.000-05:00")
        #expect(lines[0]["first"]?.fields?["last"]?.number == 184)
        #expect(lines[0]["last"]?.fields?["last"]?.number == 243)
        #expect(lines[2]["first"]?.fields?["last"]?.number == 244)
        #expect(bench.reader.lines().map(\.number) == Array(0...4))
    }

    @Test("The counts of a minute are written although nobody calls any more")
    func minuteEndsByItself() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.count(.broker, "quote", of: "NVDA", ["last": 184.0])
        bench.clock.advance(by: .seconds(61))
        #expect(await LogBench.until { bench.reader.lines(kind: .broker).count == 1 })
        #expect(bench.reader.lines(kind: .broker).first?["last"] == nil && bench.reader.lines(kind: .broker).first?["to"] == nil)
        withExtendedLifetime(writer) {}
    }

    @Test("What is counted and stays the same is said once, with how often and until when")
    func countedWithoutChange() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for _ in 0..<5 {
            writer.log.count(.broker, "quote", of: "NVDA", ["last": 184.0])
            bench.clock.advance(by: .seconds(1))
        }
        writer.writeWhatWaits()
        let line = try #require(bench.reader.lines(kind: .broker).first)
        #expect(line["count"]?.integer == 5 && line["to"]?.text == "2026-12-23T10:00:04.000-05:00")
        #expect(line["first"]?.fields?["last"]?.number == 184 && line["last"] == nil)
    }

    @Test("A repeated value is written when it changes, and the line says how often it did not")
    func onlyChanges() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for value in [5, 5, 5, 6, 6, 5] { writer.log.writeWhenChanged(.state, "account", of: "cash", ["value": value]) }
        writer.log.writeWhenChanged(.state, "account", of: "margin", ["value": 5])
        writer.log.setBroker(.live)
        writer.log.writeWhenChanged(.state, "account", of: "margin", ["value": 5])
        writer.writeWhatWaits()
        let lines = bench.reader.lines(kind: .state)
        #expect(lines.map { $0["value"]?.integer } == [5, 6, 5, 5, 5])
        #expect(lines.map { $0["unchanged"]?.integer } == [nil, 2, 1, nil, nil])
        #expect(lines.map { $0["of"]?.text } == ["cash", "cash", "cash", "margin", "margin"])
    }

    @Test("A loop does not fill the file: a line says how many were left out, and orders are never among them")
    func limitPerMinute() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for _ in 0..<1_500 { writer.log.write(.view, "flood") }
        for _ in 0..<1_500 { writer.log.write(.out, "message") }
        for _ in 0..<25 { writer.log.write(.in, "unknown", atMostPerMinute: 10, per: "message 77") }
        bench.clock.advance(by: .seconds(60))
        writer.log.write(.view, "flood")
        writer.writeWhatWaits()
        #expect(bench.reader.lines(kind: .view).count == 1_001)
        #expect(bench.reader.lines(kind: .out).count == 1_500)
        #expect(bench.reader.lines(kind: .in).count == 10)
        let left = bench.reader.lines(kind: .log, event: "left-out")
        #expect(left.map { $0["line"]?.text } == ["in unknown", "view flood"])
        #expect(left.map { $0["lines"]?.integer } == [15, 500])
    }

    // MARK: - Days and clocks

    @Test("A new day of New York begins a new file with a head of its own")
    func midnight() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        bench.clock.advance(by: .seconds(13 * 3_600 + 3_599.9))
        writer.log.write(.view, "before")
        bench.clock.advance(by: .milliseconds(200))
        writer.log.write(.view, "after")
        writer.writeWhatWaits()
        #expect(bench.reader.days == ["2026-12-23", "2026-12-24"])
        #expect(bench.reader.lines(day: "2026-12-23").map(\.event) == ["head", "before"])
        let next = bench.reader.lines(day: "2026-12-24")
        #expect(next.map(\.event) == ["head", "after"])
        #expect(next.first?["why"]?.text == "day")
        #expect(next.last?.time == "2026-12-24T00:00:00.100-05:00")
    }

    @Test("A clock that is set back while Keel runs has a line, and the run stays in its file")
    func clockSetBack() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.do, "before")
        bench.clock.advance(by: .seconds(5))
        bench.clock.setWallClock(to: LogBench.morning.addingTimeInterval(-2 * 86_400))
        writer.log.write(.do, "after")
        #expect(bench.reader.days == ["2026-12-23"])
        let lines = bench.reader.lines()
        #expect(lines.map(\.event) == ["head", "before", "clock-set", "after"])
        #expect(lines[2]["by"]?.number == -172_805)
        #expect(lines[2]["before"]?.text == "2026-12-23T10:00:05.000-05:00")
        #expect(lines[3].time == "2026-12-21T10:00:00.000-05:00")
        #expect(lines[3].seconds == 5)
    }

    @Test("A clock that runs away by itself is no news, time that passes neither")
    func timePasses() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        for _ in 0..<5 {
            bench.clock.advance(by: .seconds(7_200))
            bench.clock.setWallClock(to: bench.clock.now.addingTimeInterval(0.8))
            writer.log.write(.do, "step")
        }
        // A night asleep.
        bench.clock.advance(by: .seconds(36_000))
        bench.clock.setWallClock(to: bench.clock.now.addingTimeInterval(-3))
        writer.log.write(.do, "step")
        #expect(bench.reader.lines(kind: .log, event: "clock-set").isEmpty)
    }

    @Test("A new time zone has a line")
    func timeZone() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.view, "before")
        #expect(await LogBench.until { bench.reader.lines(kind: .view).count == 1 })
        bench.zone.withLock { $0 = "Asia/Shanghai" }
        writer.log.write(.view, "after")
        #expect(await LogBench.until { !bench.reader.lines(kind: .log, event: "time-zone").isEmpty })
        let line = bench.reader.lines(kind: .log, event: "time-zone").first
        #expect(line?["from"]?.text == "America/New_York")
        #expect(line?["to"]?.text == "Asia/Shanghai")
    }

    @Test("The time zone of this Mac is found without asking Foundation")
    func timeZoneOfTheMac() throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        writer.writeWhatWaits()
        let zone = LogReader(rootDirectory: root).lines().first?["timeZone"]?.text
        #expect(zone.flatMap { TimeZone(identifier: $0) } != nil)
    }

    // MARK: - The limits

    @Test("Thirty days are kept")
    func keepsThirtyDays() async throws {
        let bench = try LogBench()
        for day in ["2026-11-22", "2026-11-23", "2026-11-24", "2026-12-22"] { try bench.put("{}\n", inDay: day) }
        try Data("old".utf8).write(to: bench.folder.appending(path: "keel.log"))
        try Data("other".utf8).write(to: bench.folder.appending(path: "somebody else.txt"))
        let writer = bench.writer()
        #expect(await LogBench.until { bench.reader.days.first == "2026-11-24" })
        #expect(bench.reader.days == ["2026-11-24", "2026-12-22", "2026-12-23"])
        #expect(!LogFolder.names(in: bench.folder).contains("keel.log"))
        #expect(LogFolder.names(in: bench.folder).contains("somebody else.txt"))
        #expect(writer.usage().days == 3)
        #expect(writer.usage().bytes == LogFolder.bytes(in: bench.folder))
    }

    @Test("Above the limit the oldest days go, and what others put there counts too")
    func keepsTheSize() async throws {
        let bench = try LogBench()
        for day in ["2026-12-19", "2026-12-20", "2026-12-21", "2026-12-22"] {
            try bench.put(String(repeating: "x", count: 10_000) + "\n", inDay: day)
        }
        let aside = bench.folder.appending(path: "aside")
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10_000).write(to: aside.appending(path: "last-minutes"))
        let writer = bench.writer(limits: LogLimits(bytes: 35_000, longestWait: .seconds(60)))
        #expect(await LogBench.until { bench.reader.days.first == "2026-12-21" })
        #expect(bench.reader.days == ["2026-12-21", "2026-12-22", "2026-12-23"])
        #expect(FileManager.default.fileExists(atPath: aside.appending(path: "last-minutes").path(percentEncoded: false)))
        withExtendedLifetime(writer) {}
    }

    @Test("When today alone reaches the limit the log stops until tomorrow, and says so")
    func todayFillsTheLimit() async throws {
        let bench = try LogBench()
        let writer = bench.writer(limits: LogLimits(bytes: 40_000, longestWait: .seconds(60)))
        let troubles = Mutex<[LogTrouble]>([])
        writer.whenItCannotBeWritten { trouble in troubles.withLock { $0.append(trouble) } }
        let filling = String(repeating: "x", count: 1_000)
        for _ in 0..<60 {
            writer.log.write(.view, "large", ["filling": filling])
            writer.writeWhatWaits()
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(await LogBench.until { troubles.withLock { $0 } == [LogTrouble(code: EDQUOT)] })
        #expect(writer.trouble?.isLimitReached == true)
        let before = bench.reader.lines().count
        writer.log.write(.do, "lost")
        #expect(bench.reader.lines().count == before)

        bench.clock.advance(by: .seconds(86_400))
        writer.log.write(.do, "tomorrow")
        #expect(bench.reader.lines(day: "2026-12-24", kind: .do).map(\.event) == ["tomorrow"])
        writer.writeWhatWaits()
        #expect((bench.reader.lines(day: "2026-12-24", kind: .log, event: "again").first?["lost"]?.integer ?? 0) >= 1)
        #expect(writer.trouble == nil)
    }

    @Test("A day that is larger than an ordinary one has a fault with the kinds that made it so")
    func dayTooLarge() async throws {
        let bench = try LogBench()
        let writer = bench.writer(limits: LogLimits(bytesOfADay: 5_000, longestWait: .seconds(60)))
        for _ in 0..<40 { writer.log.write(.view, "scroll", ["filling": String(repeating: "x", count: 200)]) }
        #expect(await LogBench.until { !bench.reader.lines(kind: .fault, event: "too-much").isEmpty })
        writer.log.write(.view, "scroll")
        writer.writeWhatWaits()
        let faults = bench.reader.lines(kind: .fault, event: "too-much")
        #expect(faults.count == 1)
        #expect((faults.first?["bytesByKind"]?.fields?["view"]?.integer ?? 0) > 4_000)
    }

    @Test("What waits has a limit too")
    func waitingIsLimited() async throws {
        let bench = try LogBench()
        let writer = bench.writer(limits: LogLimits(longestWait: .milliseconds(1), waiting: 100))
        writer.writeWhatWaits()
        bench.disk.withLock { $0 = .slow(.seconds(2)) }
        writer.log.write(.view, "first")
        try await Task.sleep(for: .milliseconds(200))
        for _ in 0..<500 { writer.log.write(.out, "message") }
        bench.disk.withLock { $0 = .fine }
        #expect(await LogBench.until { bench.reader.lines(kind: .out).count >= 100 })
        writer.log.write(.view, "last")
        writer.writeWhatWaits()
        let written = bench.reader.lines(kind: .out).count
        let dropped = bench.reader.lines(kind: .log, event: "dropped").compactMap { $0["lines"]?.integer }.reduce(0, +)
        #expect(dropped > 0)
        #expect(written + dropped == 500)
    }

    // MARK: - When it cannot be written

    @Test("On a full disk Keel goes on, one notice says so, and the file is whole again afterwards")
    func fullDisk() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let troubles = Mutex<[LogTrouble]>([])
        writer.whenItCannotBeWritten { trouble in troubles.withLock { $0.append(trouble) } }
        writer.log.write(.do, "before")
        bench.disk.withLock { $0 = .full(after: 60) }
        writer.log.write(.do, "cut in the middle")
        for _ in 0..<10 { writer.log.write(.do, "lost") }
        #expect(await LogBench.until { troubles.withLock { $0.count } == 1 })
        #expect(writer.trouble?.isDiskFull == true)

        bench.disk.withLock { $0 = .fine }
        bench.clock.advance(by: .seconds(11))
        writer.log.write(.do, "after")
        writer.writeWhatWaits()
        #expect(bench.reader.lines(kind: .do).map(\.event) == ["before", "after"])
        let again = bench.reader.lines(kind: .log, event: "again").first
        #expect(again?["lost"]?.integer == 11)
        #expect(again?["code"]?.integer == Int(ENOSPC))
        #expect(writer.trouble == nil)
        bench.disk.withLock { $0 = .full(after: 0) }
        writer.log.write(.do, "lost")
        try await Task.sleep(for: .milliseconds(50))
        #expect(troubles.withLock { $0.count } == 1)
    }

    @Test("In a folder without permission Keel goes on, and somebody who asks later is told too")
    func noPermission() async throws {
        let bench = try LogBench()
        chmod(bench.root.path(percentEncoded: false), 0o500)
        let writer = bench.writer()
        writer.log.write(.do, "lost", ["account": "DU7654321"])
        #expect(writer.trouble == LogTrouble(code: EACCES))
        let troubles = Mutex<[LogTrouble]>([])
        writer.whenItCannotBeWritten { trouble in troubles.withLock { $0.append(trouble) } }
        #expect(await LogBench.until { troubles.withLock { $0 } == [LogTrouble(code: EACCES)] })

        chmod(bench.root.path(percentEncoded: false), 0o700)
        bench.clock.advance(by: .seconds(11))
        writer.log.write(.do, "after")
        #expect(bench.reader.lines(kind: .do).map(\.event) == ["after"])
        #expect(bench.reader.lines().first?["why"]?.text == "start")
    }

    @Test("A folder that somebody deletes while Keel runs comes back")
    func deletedByHand() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.do, "before")
        // The writer's thread may put a new file into it while it is being deleted.
        while (try? FileManager.default.removeItem(at: bench.folder)) == nil {}
        writer.log.write(.do, "after")
        #expect(bench.reader.lines().map(\.event) == ["head", "after"])
        #expect(bench.reader.lines().first?["why"]?.text == "missing")
    }

    @Test("Somebody who deletes the folder again and again never stops the log")
    func deletedWhileWriting() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let eraser = Task.detached { [folder = bench.folder] in
            for _ in 0..<300 {
                try? FileManager.default.removeItem(at: folder)
                await Task.yield()
            }
        }
        for index in 0..<300 {
            writer.log.write(.out, "message", ["index": index])
            await Task.yield()
        }
        await eraser.value
        writer.log.write(.do, "last")
        #expect(writer.trouble == nil, "\(writer.trouble?.text ?? "")")
        #expect(bench.reader.lines(kind: .do).map(\.event) == ["last"])
    }

    // MARK: - Begin and end

    @Test("Reset Keel deletes everything, what waits too, and begins a new file")
    func reset() async throws {
        let bench = try LogBench()
        try bench.put("{}\n", inDay: "2026-12-22")
        let aside = bench.folder.appending(path: "aside")
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        let writer = bench.writer()
        let isClosed = Mutex(false)
        writer.beforeReset { isClosed.withLock { $0 = true } }
        writer.log.write(.do, "before", ["account": "DU7654321"])
        writer.log.count(.broker, "quote", of: "NVDA")
        let disk = try DiskStore(rootDirectory: bench.root, logWriter: writer)
        try await disk.resetConfigurationAndCaches()
        #expect(isClosed.withLock { $0 })
        writer.log.write(.do, "after", ["account": "DU7654321"])
        #expect(bench.reader.days == ["2026-12-23"])
        #expect(bench.reader.lines().map(\.event) == ["head", "after"])
        #expect(bench.reader.lines().first?["why"]?.text == "reset")
        #expect(!FileManager.default.fileExists(atPath: aside.path(percentEncoded: false)))
        // The account keeps its invented number.
        #expect(bench.reader.lines(kind: .do).first?["account"]?.text == "DU0000000")
    }

    @Test("The last line of a run says that it ended in order, and nothing comes behind it")
    func endInOrder() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.count(.broker, "quote", of: "NVDA")
        writer.end(why: "quit")
        writer.log.write(.do, "late")
        writer.end(why: "twice")
        #expect(bench.reader.lines().map(\.event) == ["head", "quote", "end"])
        #expect(bench.reader.lines().last?["why"]?.text == "quit")
        #expect(LogFolder.names(in: bench.folder) == ["keel-2026-12-23.jsonl"])
        #expect(bench.writer().unfinishedRuns.isEmpty)
    }

    @Test("A writer that nobody holds any more ends by itself")
    func releasedWriter() throws {
        let bench = try LogBench()
        do {
            let writer = bench.writer()
            writer.log.write(.view, "page")
        }
        #expect(bench.reader.lines().map(\.event) == ["head", "page", "end"])
    }

    @Test("Whoever asked is told of a line after it stands in the file, and gets it cleaned")
    func observers() async throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let told = Mutex<[LogWritten]>([])
        writer.whenWritten([.fault, .mark]) { line in told.withLock { $0.append(line) } }
        writer.log.write(.do, "step")
        writer.log.write(.fault, "positions", ["account": "DU7654321"])
        #expect(await LogBench.until { told.withLock { $0.count } == 1 })
        let line = try #require(told.withLock { $0.first })
        #expect(line.event == "positions")
        #expect(line.number == 2)
        #expect(LogLine(json: Array(line.text.utf8))?["account"]?.text == "DU0000000")
    }

    // MARK: - By force, and two at once

    @Test("What was written before an end by force is there, and the next start knows of it")
    func byForce() async throws {
        let bench = try LogBench()
        let (run, _, wasEndedByForce) = try await LogBench.runProbe([bench.root.path(percentEncoded: false), "force"])
        #expect(wasEndedByForce)
        #expect(bench.reader.lines(run: run).map(\.number) == Array(0...1_000))
        let next = bench.writer(clock: SystemClock())
        #expect(next.unfinishedRuns == [run])
        #expect(bench.reader.lines(run: next.run).first?["unfinished"]?.list == [.text(run)])
        next.end(why: "test")
        #expect(bench.writer().unfinishedRuns.isEmpty)
    }

    @Test("Half a line at the end is skipped, and the next start begins on a new one")
    func halfALine() async throws {
        let bench = try LogBench()
        let (run, _, wasEndedByForce) = try await LogBench.runProbe([bench.root.path(percentEncoded: false), "half"])
        #expect(wasEndedByForce)
        let file = try #require(bench.reader.days.first)
        let data = try Data(contentsOf: bench.folder.appending(path: "keel-\(file).jsonl"))
        #expect(data.last != 0x0A)
        #expect(bench.reader.lines(run: run).map(\.event) == ["head", "step"])

        let next = bench.writer(clock: SystemClock())
        next.log.write(.do, "next")
        #expect(bench.reader.lines(run: run).count == 2)
        #expect(bench.reader.lines(run: next.run).map(\.event) == ["head", "next"])
        #expect(next.unfinishedRuns == [run])
    }

    @Test("Two copies at once write into one file and mix no line")
    func twoCopies() async throws {
        let bench = try LogBench()
        let path = bench.root.path(percentEncoded: false)
        async let first = LogBench.runProbe([path, "many", "one"])
        async let second = LogBench.runProbe([path, "many", "two"])
        let results = try await [first, second]
        #expect(results.allSatisfy { $0.status == 0 && !$0.wasEndedByForce })
        for (result, word) in zip(results, ["one", "two"]) {
            let lines = bench.reader.lines(run: result.run, kind: .out)
            #expect(lines.compactMap { $0["index"]?.integer } == Array(1...2_000))
            #expect(lines.allSatisfy { $0["filling"]?.text == String(repeating: word, count: 40) })
        }
        #expect(bench.reader.lines().allSatisfy { line in results.contains { $0.run == line.run } })
    }

    @Test("Nobody deletes a file that another running copy writes")
    func heldByAnotherCopy() async throws {
        let bench = try LogBench()
        let (process, input, output) = try LogBench.startProbe([bench.root.path(percentEncoded: false), "hold"])
        var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        let run = LogBench.run(in: try await lines.next() ?? "")
        let day = try #require(bench.reader.days.first)

        // For this copy it is five weeks later.
        bench.clock.setWallClock(to: Date(timeIntervalSinceNow: 35 * 86_400))
        let writer = bench.writer()
        #expect(writer.unfinishedRuns.isEmpty)
        writer.log.write(.do, "step")
        writer.writeWhatWaits()
        try await Task.sleep(for: .milliseconds(100))
        try writer.beginAgain()
        #expect(bench.reader.days.first == day)
        #expect(bench.reader.lines(run: run).map(\.event) == ["head", "step"])

        try input.fileHandleForWriting.close()
        while process.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(process.terminationStatus == 0)
        writer.end(why: "test")
        let later = bench.writer()
        #expect(await LogBench.until { bench.reader.days.first != day })
        withExtendedLifetime(later) {}
    }

    // MARK: - What it costs

    @Test("A thousand prices a second cost less than one percent of a core, and next to nothing for the caller")
    func costOfPrices() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let symbols = (0..<50).map { "SYM\($0)" }
        writer.writeWhatWaits()
        // Sixty seconds of the market.
        let caller = Self.threadSeconds {
            for second in 0..<60 {
                for index in 0..<1_000 {
                    writer.log.count(.broker, "quote", of: symbols[index % 50], ["last": 184.0 + Double(index) / 100])
                }
                _ = second
                bench.clock.advance(by: .seconds(1))
            }
        }
        writer.writeWhatWaits()
        #expect(bench.reader.lines(kind: .broker).compactMap { $0["count"]?.integer }.reduce(0, +) == 60_000)
        let own = writer.threadSeconds
        print("log: \(caller / 60_000 * 1_000_000) microseconds a price for the caller, \(own) s for the writer's thread")
        #expect(caller + own < 0.6)
    }

    private static func threadSeconds(_ work: () -> Void) -> Double {
        func now() -> Double {
            var time = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
            return Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000
        }
        let start = now()
        work()
        return now() - start
    }

    // MARK: - Reading it

    @Test("The lines of an order and of a symbol are found, whoever wrote them")
    func asking() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let log = writer.log
        let order = log.nextNumber()
        let option = try Contract(
            symbol: "TSLA", kind: .option, option: OptionSpec(expiry: "20261218", strike: 340, right: .put)
        )
        log.write(.order, "opened", LogFields(contract: option).with(["order": order]))
        log.write(.order, "opened", ["order": log.nextNumber(), "symbol": "NVDA"])
        log.write(.order, "sent", ["order": order, "orderId": "41"])
        log.write(.in, "orderStatus", ["orderId": 41, "permId": 9_001, "status": "Filled"])
        log.write(.in, "orderStatus", ["orderId": 42, "status": "Submitted"])
        log.write(.order, "filled", ["order": order, "permId": 9_001])
        log.write(.in, "commission", ["permId": 9_001])
        log.count(.broker, "quote", of: option.id)
        log.count(.broker, "quote", of: "stock:TSLA")
        writer.writeWhatWaits()
        #expect(bench.reader.lines(run: writer.run, order: order).map(\.event)
            == ["opened", "sent", "orderStatus", "filled", "commission"])
        #expect(bench.reader.lines(symbol: "tsla").map(\.event) == ["opened", "quote", "quote"])
        #expect(bench.reader.lines(symbol: "TSL").isEmpty)
        #expect(bench.reader.lines(kind: .order, event: "opened").count == 2)
    }
}
