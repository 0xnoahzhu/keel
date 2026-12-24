import Foundation
import Testing
import KeelDomain
@testable import KeelStorage

/// The last minutes, what is put aside, a Keel that hangs or is ended by force, and the file for somebody else (`docs/dev/LOG.md`).
@Suite("A53: the last minutes and the export of the log", .timeLimit(.minutes(2)))
struct LastMinutesTests {
    private static func root() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "keel-minutes-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func writer(_ root: URL) -> LogWriter {
        LogWriter(
            rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"),
            limits: LogLimits(longestWait: .seconds(60))
        )
    }

    private static func frame(_ number: Int, bytes: Int = 100) -> LastMinutesMessage {
        LastMinutesMessage(
            time: Date(timeIntervalSince1970: 1_000 + Double(number)), direction: number.isMultiple(of: 2) ? .in : .out, connection: 1,
            content: .frame(Data(repeating: UInt8(number % 251), count: bytes), serverVersion: 228)
        )
    }

    @Test("Two files take turns: the newest messages are always there, in order, and never more than two files")
    func turns() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer, limits: LastMinutesLimits(fileBytes: 2_000))
        // Bytes without a pattern: nothing can be packed, so the sizes are those of the messages.
        var random = SystemRandomNumberGenerator()
        for number in 0..<99 {
            minutes.keep(LastMinutesMessage(
                time: Date(timeIntervalSince1970: 1_000 + Double(number)), direction: .in, connection: 1,
                content: .frame(Data((0..<100).map { _ in UInt8.random(in: 0...255, using: &random) }), serverVersion: 228)
            ))
        }
        minutes.keep(Self.frame(99))
        let folder = try #require(await minutes.putAsideNow([:]))
        let kept = try LastMinutesRecord.readFolder(folder)
        #expect(kept.count > 12 && kept.count < 40)
        #expect(kept.map { Int($0.time.timeIntervalSince1970) - 1_000 } == Array((100 - kept.count)..<100))
        #expect(kept.last?.content == .frame(Data(repeating: 99, count: 100), serverVersion: 228) && kept.last?.direction == .out)
        for name in LogFolder.names(in: writer.folder) where name.hasSuffix(".bin") {
            #expect(try Data(contentsOf: writer.folder.appending(path: name)).count <= 2_000)
        }
        minutes.end()
        writer.end(why: "test")
    }

    @Test("A103: prices that repeat themselves take a fraction of their size, are all read again in order, and a file of before is still read")
    func packed() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        for number in 0..<5_000 { minutes.keep(Self.frame(number)) }
        let folder = try #require(await minutes.putAsideNow([:]))
        let kept = try LastMinutesRecord.readFolder(folder)
        #expect(kept.map { Int($0.time.timeIntervalSince1970) - 1_000 } == Array(0..<5_000))
        #expect(kept[17].content == .frame(Data(repeating: 17, count: 100), serverVersion: 228) && kept[17].direction == .out)
        #expect(LogFolder.bytes(in: folder) < 5_000 * 118 / 5)
        minutes.end()
        writer.end(why: "test")

        // One message as `KEELMIN1` had it: length, time, in, a frame, connection 1, version 2, one byte.
        let old = root.appending(path: "old.bin")
        let message: [UInt8] = [15, 0, 0, 0, 0x40, 0x42, 0x0F, 0, 0, 0, 0, 0, 1, 0, 1, 0, 2, 0, 77]
        try Data(Array("KEELMIN1".utf8) + message).write(to: old)
        let records = try LastMinutesRecord.read(old)
        #expect(records.map(\.content) == [.frame(Data([77]), serverVersion: 2)] && records.first?.time == Date(timeIntervalSince1970: 1))
    }

    @Test("A103: without anybody asking, a message is in the file after two seconds")
    func packsAreWritten() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        minutes.keep(Self.frame(3))
        let file = writer.folder.appending(path: "last-\(writer.run)-0.bin")
        while ((try? LastMinutesRecord.read(file)) ?? []).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try LastMinutesRecord.read(file).count == 1)
        minutes.end()
        writer.end(why: "test")
    }

    @Test("An event of the simulated broker is kept with cleaned fields; nothing private is written")
    func events() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        minutes.keep(LastMinutesMessage(direction: .event, connection: 0, content: .fields("event") {
            ["event": "orderUpdated", "account": "U7654321", "orderNote": "Quitten", "symbol": "AAPL"]
        }))
        let folder = try #require(await minutes.putAsideNow([:]))
        guard case .fields(let json)? = try LastMinutesRecord.readFolder(folder).first?.content else { Issue.record("no event"); return }
        let text = String(decoding: json, as: UTF8.self)
        #expect(text.contains("\"symbol\":\"AAPL\"") && text.contains("U0000000") && !text.contains("7654321") && !text.contains("Quitten"))
        minutes.end()
        writer.end(why: "test")
    }

    @Test("A date among the figures of an account is not taken for its number")
    func dateOfAnAccount() throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        writer.log.write(.state, "figures", ["account": ["number": "7654321", "tradeDate": "2026-12-04"] as LogFields])
        writer.log.write(.state, "after", ["folder": "2026-12-04T10.00.00-noted"])
        writer.writeWhatWaits()
        let lines = LogReader(rootDirectory: root).lines(kind: .state)
        #expect(lines.first?["account"]?.fields?["tradeDate"]?.text == "2026-12-04" && lines.first?["account"]?.fields?["number"]?.text != "7654321")
        #expect(lines.last?["folder"]?.text == "2026-12-04T10.00.00-noted")
        writer.end(why: "test")
    }

    @Test("At most five are kept: the oldest that Keel put aside goes first, what the person noted stays, and one reason does not repeat itself")
    func atMostFive() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        minutes.keep(Self.frame(1))
        let noted = try #require(await minutes.putAsideNow([:]))
        for reason in ["a", "b", "c", "d", "e", "e", "e"] { minutes.putAside(why: reason, [:]) }
        minutes.writeWhatWaits()
        let left = LastMinutes.aside(in: writer.folder)
        #expect(left.count == 5 && left.map(\.lastPathComponent).contains(noted.lastPathComponent))
        #expect(!left.contains { $0.lastPathComponent.hasSuffix("-a") } && left.count { $0.lastPathComponent.contains("-e") } == 1)
        // Two hundred megabytes, whatever their number.
        let small = LastMinutes(writer: writer, limits: LastMinutesLimits(copiedBytes: 1))
        _ = await small.putAsideNow([:])
        #expect(LastMinutes.aside(in: writer.folder).count == 1)
        small.end()
        minutes.end()
        writer.end(why: "test")
    }

    @Test("A fault puts the last minutes aside by itself")
    func fault() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        minutes.keep(Self.frame(1))
        writer.log.write(.fault, "positions-differ", ["symbol": "NVDA"])
        while LastMinutes.aside(in: writer.folder).isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        minutes.writeWhatWaits()
        let folder = try #require(LastMinutes.aside(in: writer.folder).first)
        #expect(folder.lastPathComponent.hasSuffix("-fault"))
        #expect(try String(contentsOf: folder.appending(path: "why.json"), encoding: .utf8).contains("positions-differ"))
        minutes.end()
        writer.end(why: "test")
    }

    @Test("Reset Keel takes the last minutes and what was put aside with it, and the next message begins again")
    func reset() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        let minutes = LastMinutes(writer: writer)
        for number in 0..<5 { minutes.keep(Self.frame(number)) }
        _ = await minutes.putAsideNow([:])
        try writer.beginAgain()
        #expect(LastMinutes.aside(in: writer.folder).isEmpty)
        #expect(!LogFolder.names(in: writer.folder).contains { $0.hasSuffix(".bin") })
        minutes.keep(Self.frame(7))
        let folder = try #require(await minutes.putAsideNow([:]))
        #expect(try LastMinutesRecord.readFolder(folder).count == 1)
        minutes.end()
        writer.end(why: "test")
    }

    // MARK: - Hanging and ending by force

    @Test("Ended by force: the next start puts the last minutes of that run aside; those of a run that ended in order just go")
    func endedByForce() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let killed = try await LogBench.runProbe([root.path(percentEncoded: false), "minutes"])
        #expect(killed.wasEndedByForce)
        let writer = Self.writer(root)
        #expect(writer.unfinishedRuns == [killed.run])
        let minutes = LastMinutes(writer: writer)
        let folder = try #require(LastMinutes.aside(in: writer.folder).first)
        #expect(folder.lastPathComponent.hasSuffix("-unfinished"))
        let kept = try LastMinutesRecord.readFolder(folder)
        #expect(kept.count >= 199 && kept.first?.direction == .in)
        minutes.keep(Self.frame(1))
        minutes.end()
        writer.end(why: "test")

        let next = Self.writer(root)
        let nextMinutes = LastMinutes(writer: next)
        #expect(LastMinutes.aside(in: next.folder).count == 1)
        #expect(!LogFolder.names(in: next.folder).contains { $0.hasSuffix(".bin") })
        nextMinutes.end()
        next.end(why: "test")
    }

    @Test("Keel hangs for longer than five seconds: a line with the command before it, the last minutes, what the main thread did, and how long it took")
    func hang() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = try await LogBench.runProbe([root.path(percentEncoded: false), "hang"])
        #expect(probe.status == 0)
        let lines = LogReader(rootDirectory: root).lines(run: probe.run)
        let hangs = try #require(lines.first { $0.event == "hangs" })
        #expect(hangs["afterEvent"]?.text == "open-chain")
        let hung = try #require(lines.first { $0.event == "hung" })
        #expect((hung["took"]?.number ?? 0) >= 7.5, "\(String(describing: hung["took"]))")
        #expect(lines.filter { $0.event == "hangs" }.count == 1 && lines.contains { $0.event == "sampled" })
        let folder = try #require(LastMinutes.aside(in: root.appending(path: "logs")).first)
        #expect(folder.lastPathComponent.hasSuffix("-hang"))
        let sample = try String(contentsOf: folder.appending(path: "sample.txt"), encoding: .utf8)
        #expect(sample.contains("Call graph") && sample.split(separator: "\n").prefix(10).contains { $0.contains("theLongWait") }, "\(sample)")
        #expect(!sample.contains(NSHomeDirectory()))
    }

    @Test("Ended by force while it hangs: the line and the last minutes are there")
    func hangAndForce() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = try await LogBench.runProbe([root.path(percentEncoded: false), "hang-force"])
        #expect(probe.wasEndedByForce)
        let lines = LogReader(rootDirectory: root).lines(run: probe.run)
        #expect(lines.contains { $0.event == "hangs" } && !lines.contains { $0.event == "hung" })
        #expect(LastMinutes.aside(in: root.appending(path: "logs")).contains { $0.lastPathComponent.hasSuffix("-hang") })
    }

    @Test("After a run without an end the new reports of macOS are named once, and only those about Keel")
    func macReports() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let killed = try await LogBench.runProbe([root.path(percentEncoded: false), "force"])
        let reports = root.appending(path: "reports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        for name in ["Keel-2026-12-04-101500.ips", "Keel_2026-12-04-111500_Quittens-Mac.cpu_resource.diag", "KeelOther-2026-12-04-101500.ips", "Keel-2026-12-04.txt", "Mail-2026-12-04-101500.ips"] {
            try Data("{}".utf8).write(to: reports.appending(path: name))
        }
        let writer = Self.writer(root)
        #expect(writer.unfinishedRuns == [killed.run])
        for _ in 0..<2 {
            MacReports.nameNewOnes(of: "Keel", in: reports, to: writer)
            writer.writeWhatWaits()
        }
        let named = LogReader(rootDirectory: root).lines(run: writer.run).filter { $0.event == "mac-report" }
        // Without the name of the Mac, which macOS puts into some of them.
        #expect(Set(named.compactMap { $0["file"]?.text }) == ["Keel-2026-12-04-101500.ips", "Keel_2026-12-04-111500.cpu_resource.diag"] && named.count == 2)
        writer.end(why: "test")
    }

    // MARK: - The file for somebody else

    @Test("The file holds seven days, what was put aside, the reports and the page, and nothing else of Keel's folder")
    func export() async throws {
        let root = try Self.root()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = Self.writer(root)
        writer.writeWhatWaits()
        let today = try #require(LogFolder.days(in: writer.folder).last)
        for ago in 1...9 {
            let day = try #require(NewYorkTime.day(today, minus: ago))
            try Data("{}\n".utf8).write(to: writer.folder.appending(path: LogFolder.fileName(ofDay: day)))
        }
        for (folder, file) in [("config", "settings.json"), ("config/lock", "verifier.json"), ("data", "alerts.json")] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
            try Data("Quitten-\(file)".utf8).write(to: root.appending(path: "\(folder)/\(file)"))
        }
        writer.learn(.account("U7654321"))
        writer.log.write(.mark, "problem", ["sentence": "The chart of U7654321 is empty"])
        let minutes = LastMinutes(writer: writer)
        minutes.keep(Self.frame(1))
        _ = await minutes.putAsideNow([:])
        let report = root.appending(path: "Keel_2026-12-04-111500_Quittens-Mac.diag")
        try Data("path \(NSHomeDirectory())/Keel of U7654321".utf8).write(to: report)
        let target = root.appending(path: "target", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        let export = LogExport(writer: writer, macReports: [report], page: writer.page([("Keel", ["version": "1", "gatewayHost": "10.11.12.13"])]))
        let file = try export.write(into: target, name: "Keel Log Dec 4")
        #expect(file.lastPathComponent == "Keel Log Dec 4.zip")
        #expect(try export.write(into: target, name: "Keel Log Dec 4").lastPathComponent == "Keel Log Dec 4 2.zip")

        let open = root.appending(path: "open", directoryHint: .isDirectory)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path(percentEncoded: false), open.path(percentEncoded: false)]
        try unzip.run()
        while unzip.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        let content = open.appending(path: "Keel Log Dec 4", directoryHint: .isDirectory)
        let names = try FileManager.default.contentsOfDirectory(atPath: content.path(percentEncoded: false)).sorted()
        #expect(names.filter { $0.hasSuffix(".jsonl") }.count == 7 && names.contains("About.txt") && names.contains("aside") && names.contains("macOS"))
        #expect(names.count == 10)
        #expect(try FileManager.default.contentsOfDirectory(atPath: content.appending(path: "macOS").path(percentEncoded: false)) == ["Keel_2026-12-04-111500.diag"])
        var all = Data()
        let files = FileManager.default.enumerator(at: content, includingPropertiesForKeys: nil)
        while let next = files?.nextObject() as? URL { all.append((try? Data(contentsOf: next)) ?? Data()) }
        for word in ["7654321", "Quitten", NSHomeDirectory(), "10.11.12.13"] { #expect(all.firstRange(of: Data(word.utf8)) == nil, "\(word)") }
        #expect(all.firstRange(of: Data("The chart of U0000000 is empty".utf8)) != nil)
        #expect(!FileManager.default.fileExists(atPath: content.appending(path: "config").path(percentEncoded: false)))
        minutes.end()
        writer.end(why: "test")
    }
}
