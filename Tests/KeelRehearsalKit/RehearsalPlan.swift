import Foundation
import KeelDomain
import KeelGateway
import KeelMock

/// What the program of a rehearsal was asked for: `--port-file FILE --for PID|FILE [--stay FILE] [--ask FILE --answer FILE] [--at MOMENT]
/// [--client NUMBER] [--listen HOST:PORT] [word ...]`.
package struct RehearsalPlan: Sendable {
    /// What is different with this Gateway.
    package enum Word: String, Sendable, CaseIterable {
        /// No permission for prices, live or delayed.
        case noprices
        case delayed
        /// The profit of the account does not come until `profit on`, as in the moment after the start.
        case noprofit
        /// The Read-Only API of the Gateway.
        case readonly
        /// An account that does not start with D.
        case live
        case two
        /// An account kept in euros.
        case euro
        /// An older server version than Keel takes.
        case old
        /// Nobody listens.
        case shut
    }

    package struct Mistake: Error, Equatable {
        package let text: String
    }

    package var words: Set<Word> = []
    package var portFile = ""
    /// The process that the program lives for: its number, or the file that will hold it.
    package var process = ""
    /// While this file is there the gateway outlives the program, with its orders, and waits for the next one.
    package var stayFile: String?
    package var askFile: String?
    package var answerFile: String?
    package var host = Rehearsal.host
    package var port = 0
    package var clientId = 41
    package var start: (shown: Date, at: Date)?

    package init(arguments: [String], now: Date = Date()) throws {
        var rest = arguments[...]
        while let first = rest.popFirst() {
            guard first.hasPrefix("--") else {
                guard let word = Word(rawValue: first) else { throw Mistake(text: "unknown word: \(first)") }
                words.insert(word)
                continue
            }
            guard let value = rest.popFirst(), !value.isEmpty else { throw Mistake(text: "\(first) needs a value") }
            switch first {
            case "--port-file": portFile = value
            case "--for": process = value
            case "--stay": stayFile = value
            case "--ask": askFile = value
            case "--answer": answerFile = value
            case "--client":
                guard let number = Int(value), number > 0 else { throw Mistake(text: "no client number: \(value)") }
                clientId = number
            case "--at":
                guard let start = Rehearsal.start(from: value, now: now) else { throw Mistake(text: "no moment: \(value) (2026-12-22T10:30, New York time)") }
                self.start = start
            case "--listen":
                let parts = value.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, let number = Int(parts[1]) else { throw Mistake(text: "no address: \(value)") }
                (host, port) = (String(parts[0]), number)
            default: throw Mistake(text: "unknown: \(first)")
            }
        }
        guard !portFile.isEmpty, !process.isEmpty else { throw Mistake(text: "--port-file and --for are needed") }
        guard (askFile == nil) == (answerFile == nil) else { throw Mistake(text: "--ask and --answer go together") }
        if let reason = SocketListener.refusal(host: host, port: port) { throw Mistake(text: reason) }
    }

    package func makeGateway(clock: any KeelClock) async -> MockGateway {
        var scenario = WireScenarioBuilder.rehearsalDay(at: clock.now, clientId: clientId)
        if words.contains(.live) { scenario.accountId = "U0000000" }
        if words.contains(.two) { scenario.cashAccounts = [("DU0000001", 25_000)] }
        if words.contains(.euro) { scenario.account.currency = "EUR" }
        if words.contains(.noprices) || words.contains(.delayed) {
            for id in scenario.instruments.keys { scenario.instruments[id]?.access = words.contains(.noprices) ? .none : .delayed }
        }
        let gateway = MockGateway(scenario, serverVersion: words.contains(.old) ? 176 : 228, clock: clock, timing: .recorded)
        if words.contains(.readonly) { await gateway.setReadOnly(true) }
        if words.contains(.noprofit) { await gateway.holdBackProfit(true) }
        await gateway.startLiving()
        return gateway
    }
}
