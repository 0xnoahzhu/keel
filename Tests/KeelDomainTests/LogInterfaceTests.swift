import Foundation
import Synchronization
import Testing
@testable import KeelDomain

/// Keeps what is handed over.
private final class Collector: LogSink {
    private let state = Mutex<(entries: [LogEntry], number: Int)>(([], 0))

    var entries: [LogEntry] { state.withLock { $0.entries } }

    func take(_ entry: LogEntry) { state.withLock { $0.entries.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int {
        state.withLock { state in
            state.number += 1
            return state.number
        }
    }
}

private enum SampleError: Error { case torn(Int) }

private actor Counter {
    private var value = 0
    let log: KeelLog
    init(log: KeelLog) { self.log = log }

    func step(failing: Bool) async -> Int? {
        // Stays on this actor, as `try?` does: `value` could not be changed otherwise.
        await log.attempt("count a step") {
            await Task.yield()
            if failing { throw SampleError.torn(value) }
            value += 1
            return value
        }
    }
}

@Suite("The log as everybody sees it")
struct LogInterfaceTests {
    @Test("Where nobody hands in a log, not even the fields are made")
    func silentCostsNothing() {
        let made = Mutex(0)
        func fields() -> LogFields {
            made.withLock { $0 += 1 }
            return [:]
        }
        let log = KeelLog.silent
        log.write(.do, "step", fields())
        log.count(.broker, "quote", of: "NVDA", fields())
        log.writeWhenChanged(.state, "account", of: "cash", fields())
        log.missed("nothing", fields())
        log.failed("nothing", SampleError.torn(1), fields())
        #expect(log.attempt("nothing") { 3 } == 3)
        #expect(made.withLock { $0 } == 0)
        #expect(log.cleaned("DU7654321") == "-")
    }

    @Test("A field without a value is left out, and the types of Keel say what they are")
    func fieldsSayWhatIsSet() throws {
        let nothing: Double? = nil
        let limit: Double? = 184.35
        let option = try Contract(
            symbol: "TSLA", kind: .option, option: OptionSpec(expiry: "20261218", strike: 340, right: .put)
        )
        let fields: LogFields = [
            "limit": limit, "stop": nothing, "side": OrderSide.buy, "quantity": 100, "waited": Duration.milliseconds(1_250),
            "day": TradeDate(year: 2026, month: 12, day: 23), "prices": [1.5, 2.5], "contract": option, "sent": true
        ]
        #expect(fields.map(\.key) == ["limit", "side", "quantity", "waited", "day", "prices", "contract", "sent"])
        #expect(fields["limit"] == .number(184.35))
        #expect(fields["side"]?.text == OrderSide.buy.rawValue)
        #expect(fields["waited"] == .number(1.25))
        #expect(fields["day"]?.text == "2026-12-23")
        #expect(fields["prices"] == .list([.number(1.5), .number(2.5)]))
        #expect(fields["contract"]?.text == option.id)
        #expect(LogFields(contract: option)["symbol"]?.text == "TSLA")
        #expect(LogFields(contract: option).with(["symbol": "X"])["symbol"]?.text == "X")
    }

    @Test("The helper gives what try? gives, and the error has a line with its place")
    func attemptReadsAsBefore() async {
        let sink = Collector()
        let log = KeelLog(sink: sink)
        let found: String? = log.attempt("look it up") { () throws -> String? in nil }
        #expect(found == nil)
        #expect(sink.entries.isEmpty)

        let lost: Int? = log.attempt("read the lists", ["file": "lists"]) { throw SampleError.torn(7) }
        #expect(lost == nil)
        let line = sink.entries.last
        #expect(line?.kind == .fault)
        #expect(line?.event == "error")
        #expect(line?.isWrittenAtOnce == true)
        #expect(line?.limitPerMinute == KeelLog.limitPerPlace)
        #expect(line?.fields["what"]?.text == "read the lists")
        #expect(line?.fields["file"]?.text == "lists")
        #expect(line?.fields["at"]?.text?.hasPrefix("KeelDomainTests/LogInterfaceTests.swift:") == true)
        #expect(line?.fields["error"]?.fields?["text"]?.text == "torn(7)")

        let counter = Counter(log: log)
        #expect(await counter.step(failing: false) == 1)
        #expect(await counter.step(failing: true) == nil)
        #expect(sink.entries.last?.fields["error"]?.fields?["text"]?.text == "torn(1)")

        let before = sink.entries.count
        let sleeper = Task { await log.attempt("sleep") { try await Task.sleep(for: .seconds(60)) } }
        sleeper.cancel()
        #expect(await sleeper.value == nil)
        #expect(sink.entries.count == before)

        log.missed("a quote without a contract", ["id": 5])
        #expect(sink.entries.last?.event == "missed")
        #expect(sink.entries.last?.fields["id"]?.integer == 5)
    }

    @Test("A lost connection and a question without an answer are ordinary lines, not faults (A99)")
    func answerless() {
        let sink = Collector()
        let log = KeelLog(sink: sink)
        let ordinary: [BrokerError] = [.notConnected, .noAnswerInTime, .gatewayProblem(.noAnswer), .gatewayProblem(.serversAway), .gatewayError(code: 1100, message: "")]
        for error in ordinary {
            log.failed("read the bars", error)
            #expect(sink.entries.last?.kind == .gateway && sink.entries.last?.event == "unanswered", "\(error)")
            #expect(sink.entries.last?.fields["what"]?.text == "read the bars" && sink.entries.last?.fields["at"] != nil)
        }
        let faults: [BrokerError] = [.gatewayError(code: 200, message: "No security definition"), .gatewayProblem(.notPaper), .invalidOrderRequest("x")]
        for error in faults {
            log.failed("read the bars", error)
            #expect(sink.entries.last?.kind == .fault && sink.entries.last?.event == "error", "\(error)")
        }
    }

    @Test("An error of macOS has its domain and its number")
    func systemErrors() {
        let missing = URL(filePath: "/nowhere/at all")
        let sink = Collector()
        let data = KeelLog(sink: sink).attempt("read") { try Data(contentsOf: missing) }
        #expect(data == nil)
        let error = sink.entries.last?.fields["error"]?.fields
        #expect(error?["type"]?.text == NSCocoaErrorDomain)
        #expect(error?["code"]?.integer == NSFileReadNoSuchFileError)
    }

    @Test("Clicks, orders and faults are written by the caller, and orders are never left out")
    func kindsDecide() {
        let sink = Collector()
        let log = KeelLog(sink: sink)
        for kind in LogKind.allCases { log.write(kind, "x") }
        #expect(Set(sink.entries.filter(\.isWrittenAtOnce).map(\.kind)) == [.press, .do, .order, .fault, .mark])
        #expect(Set(sink.entries.filter { $0.limitPerMinute == nil }.map(\.kind)) == [.order, .in, .out, .mark, .log])
        log.write(.out, "placeOrder", atOnce: true)
        #expect(sink.entries.last?.isWrittenAtOnce == true)
        #expect(log.nextNumber() != log.nextNumber())
    }
}
