import Foundation
@testable import KeelCore
import KeelDomain
import Testing

/// A76: while a day runs, only the end of the curve of its P&L is made again.
@Suite("A76: the curve of a running day")
struct ReplayCurveMemoryTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// `running`: the price of the last candle, which is not over yet.
    private static func bars(_ count: Int, from first: Int = 0, running: Double = 10) -> [Bar] {
        (first..<(first + count)).map { minute in
            let price = minute == first + count - 1 ? running : 10
            return Bar(timestamp: start.addingTimeInterval(Double(minute * 60)), open: 10, high: 12, low: 9, close: price, volume: 1)
        }
    }

    private struct Rig {
        var memory = ReplayCurveMemory()
        var made: [Int] = []

        mutating func ask(base: Int = 1, _ bars: [String: [Bar]?], until end: Int) -> [Double?] {
            var made: [Int] = []
            let curve = memory.curve(
                base: base, bars: bars, minutes: Array(stride(from: 0, through: end, by: 15)),
                instant: { ReplayCurveMemoryTests.start.addingTimeInterval(Double($0 * 60)) },
                point: { moment in
                    let minute = Int(moment.timeIntervalSince(ReplayCurveMemoryTests.start) / 60)
                    made.append(minute)
                    return Double(minute)
                }
            )
            self.made = made
            return curve
        }
    }

    @Test("New candles make the points again that stand after they began, and no other one")
    func onlyTheEnd() {
        var rig = Rig()
        #expect(rig.ask(["A": Self.bars(61), "B": Self.bars(62)], until: 60) == [0, 15, 30, 45, 60] && rig.made.count == 5)
        _ = rig.ask(["A": Self.bars(61), "B": Self.bars(62)], until: 60)
        #expect(rig.made.isEmpty, "The same candles: nothing to do.")
        _ = rig.ask(["A": Self.bars(62), "B": Self.bars(62)], until: 60)
        #expect(rig.made.isEmpty, "No point stands where the new candle is.")
        #expect(rig.ask(["A": Self.bars(76), "B": Self.bars(75)], until: 75) == [0, 15, 30, 45, 60, 75])
        #expect(rig.made == [75], "The candles after 60 were there already.")
    }

    @Test("A contract that hardly trades, or not at all, does not make the whole curve again; one that trades again only from there")
    func hardlyTraded() {
        var rig = Rig()
        _ = rig.ask(["A": Self.bars(61), "option": Self.bars(3), "quiet": [], "unknown": nil], until: 60)
        #expect(rig.made.count == 5)
        _ = rig.ask(["A": Self.bars(76), "option": Self.bars(3), "quiet": [], "unknown": nil], until: 75)
        #expect(rig.made == [75])
        _ = rig.ask(["A": Self.bars(76), "option": Self.bars(3) + Self.bars(1, from: 44), "quiet": [], "unknown": nil], until: 75)
        #expect(rig.made == [45, 60, 75], "A candle that comes late counts from its own minute on.")
    }

    @Test("What the running candle costs moves nothing until the next one is there; then the points since it began are made again")
    func runningCandle() {
        var rig = Rig()
        _ = rig.ask(["A": Self.bars(61, running: 10)], until: 60)
        _ = rig.ask(["A": Self.bars(61, running: 11)], until: 60)
        #expect(rig.made.isEmpty)
        _ = rig.ask(["A": Self.bars(61, running: 11) + Self.bars(15, from: 61)], until: 75)
        #expect(rig.made == [60, 75], "The candle of minute 60 became another one.")
        _ = rig.ask(["A": Self.bars(61, running: 11) + Self.bars(30, from: 61)], until: 90)
        #expect(rig.made == [90])
    }

    @Test("Other fills, a day that is loaded further back and a contract that gets its candles make it all again")
    func allOfIt() {
        var rig = Rig()
        _ = rig.ask(["A": Self.bars(61)], until: 60)
        _ = rig.ask(base: 2, ["A": Self.bars(61)], until: 60)
        #expect(rig.made.count == 5)
        _ = rig.ask(base: 2, ["A": Self.bars(90, from: -20)], until: 60)
        #expect(rig.made.count == 5)
        _ = rig.ask(base: 2, ["A": Self.bars(90, from: -20), "B": nil], until: 60)
        #expect(rig.made.count == 5)
        _ = rig.ask(base: 2, ["A": Self.bars(90, from: -20), "B": Self.bars(61)], until: 60)
        #expect(rig.made.count == 5)
    }
}
