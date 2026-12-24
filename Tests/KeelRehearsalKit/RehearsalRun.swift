import Foundation
import KeelDomain
import KeelGateway
import KeelMock

/// The program of a rehearsal: a mock gateway that lives, behind a socket of this Mac, for as long as another process runs.
package enum RehearsalRun {
    /// How long the file with the number of the process may take to come.
    static let patience: TimeInterval = 60

    /// Returns when the process has ended. The port stands in the file when somebody listens; behind it, in a line of its own, the word
    /// for `KEEL_TEST_CLOCK` when a moment was asked for.
    package static func run(_ plan: RehearsalPlan) async throws {
        let clock = plan.start.map { Rehearsal.clock(from: $0) } ?? SystemClock()
        let gateway = await plan.makeGateway(clock: clock)
        let listener = plan.words.contains(.shut) ? nil : try await SocketListener(.gateway(gateway, atMost: 65_536), host: plan.host, port: plan.port)
        let port = if let listener { listener.port } else { try await SocketListener.freePort() }
        try write("\(port)\n" + (plan.start.map { Rehearsal.word(for: $0) + "\n" } ?? ""), to: plan.portFile)
        let begun = ContinuousClock.now
        var process: pid_t?
        while true {
            if process == nil { process = Self.process(named: plan.process) }
            if let process { if kill(process, 0) != 0, errno == ESRCH { break } } else if begun.duration(to: .now) > .seconds(patience) { break }
            await gateway.live()
            if let ask = plan.askFile, let answer = plan.answerFile, let lines = try? String(contentsOfFile: ask, encoding: .utf8) {
                try? FileManager.default.removeItem(atPath: ask)
                var said: [String] = []
                for line in lines.split(separator: "\n") { said.append(await RehearsalCommands.run(String(line), on: gateway)) }
                try write(said.joined(separator: "\n") + "\n", to: answer)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        await listener?.end()
        await gateway.shutDown()
    }

    /// The number itself, or the one that stands in the file of this name, as soon as it is there.
    private static func process(named text: String) -> pid_t? {
        let number = pid_t(text) ?? (try? String(contentsOfFile: text, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return number.flatMap { $0 > 1 ? $0 : nil }
    }

    /// In one move: who waits for the file never reads half of it.
    private static func write(_ text: String, to path: String) throws {
        try text.write(toFile: path + ".new", atomically: false, encoding: .utf8)
        guard rename(path + ".new", path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
