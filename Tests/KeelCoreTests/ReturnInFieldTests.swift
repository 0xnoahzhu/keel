import Foundation
import KeelDomain
import Testing
@testable import KeelCore

@Suite("A54: what Return takes in a field of symbols")
struct ReturnInFieldTests {
    private static func rows(_ symbols: String...) -> [ReturnInField.Row] {
        // An x in front stands for a symbol that the list has already.
        symbols.map { .init(id: $0, symbol: $0.replacingOccurrences(of: "x", with: ""), canBeTaken: !$0.hasPrefix("x")) }
    }

    private func outcome(
        _ typed: String, _ rows: [ReturnInField.Row], pointedAt: String? = nil, _ answer: ReturnInField.Answer
    ) -> ReturnInField.Outcome {
        ReturnInField.outcome(typed: typed, rows: rows, pointedAt: pointedAt, answer: answer)
    }

    @Test("a row that was pointed at comes first, then the symbol that was typed")
    func order() {
        let rows = Self.rows("VIX", "V")
        #expect(outcome("v", rows, pointedAt: "VIX", .waiting) == .take(id: "VIX"))
        #expect(outcome("v", rows, .waiting) == .take(id: "V"))
        #expect(outcome(" v ", rows, .ready) == .take(id: "V"))
        #expect(outcome("brk.b", Self.rows("BRK A", "BRK B"), .ready) == .take(id: "BRK B"))
        #expect(outcome("v", rows, pointedAt: "VOO", .ready) == .take(id: "V"), "a row that has gone was not chosen")
    }

    @Test("without the symbol Return waits for the answer, and then takes the first row that can be taken")
    func waits() {
        #expect(outcome("v", Self.rows("VIX"), .waiting) == .wait)
        #expect(outcome("mu", [], .waiting) == .wait)
        #expect(outcome("vis", Self.rows("xVISA", "VISN"), .ready) == .take(id: "VISN"))
        #expect(outcome("zzz", [], .ready) == .nothing)
        #expect(outcome("vis", Self.rows("VISN"), .refused) == .take(id: "VISN"))
    }

    @Test("a symbol that the list has already does not give way to its neighbour")
    func alreadyThere() {
        #expect(outcome("v", Self.rows("xV", "VIX"), .ready) == .nothing)
        #expect(outcome("v", Self.rows("xV", "VIX"), .waiting) == .nothing)
        #expect(outcome("v", Self.rows("xV", "VIX"), pointedAt: "xV", .ready) == .nothing)
        #expect(ReturnInField.highlight(typed: "v", rows: Self.rows("xV", "VIX"), pointedAt: nil) == nil)
        #expect(ReturnInField.highlight(typed: "v", rows: Self.rows("VIX", "V"), pointedAt: nil) == "V")
    }

    @Test("the typed symbol is among the rows also when the list is cut off before it")
    func cutOff() {
        let symbols = ["VA", "VB", "VC", "V"]
        #expect(ReturnInField.firstRows(symbols, 3, typed: "v", symbol: \.self) == ["VA", "VB", "V"])
        #expect(ReturnInField.firstRows(symbols, 3, typed: "vb", symbol: \.self) == ["VA", "VB", "VC"])
        #expect(ReturnInField.firstRows(symbols, 9, typed: "v", symbol: \.self) == symbols)
    }

    @Test("a held Return ends after five seconds, with a refusal, and when its field has changed; it runs once")
    @MainActor
    func held() async throws {
        let clock = TestClock()
        let held = HeldReturn()
        var runs = 0
        var answer = ReturnInField.Answer.waiting
        var stands = true
        held.run = { work in Task { await work() } }
        @MainActor func hold() {
            answer = .waiting
            stands = true
            held.hold(in: .list, clock: clock, stands: { stands }, answer: { answer }, take: { runs += 1 })
        }
        func turns() async { for _ in 0..<50 { await Task.yield() } }

        hold()
        held.look()
        #expect(held.isHeld(in: .list) && !held.isHeld(in: .charts))
        answer = .ready
        held.look()
        held.look()
        await turns()
        #expect(runs == 1 && !held.isHeld(in: .list))

        hold()
        answer = .refused
        held.look()
        hold()
        stands = false
        answer = .ready
        held.look()
        await turns()
        #expect(runs == 1 && !held.isHeld(in: .list))

        hold()
        await clock.waitForSleepers(atLeast: 1)
        await turns()
        clock.advance(by: .milliseconds(4_900))
        await turns()
        #expect(held.isHeld(in: .list))
        clock.advance(by: .milliseconds(200))
        for _ in 0..<200 where held.isHeld(in: .list) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!held.isHeld(in: .list))
        answer = .ready
        held.look()
        await turns()
        #expect(runs == 1)
    }
}
