import AppKit
import Testing
@testable import KeelDomain
@testable import KeelUI

/// `PLAN.md` `G07`: a slow swipe goes as far as a quick one.
@Suite("Chart swipe")
struct ChartSwipeTests {
    private func bars(_ scrolls: [ChartScroll], pointsPerBar: Double = 4.2) -> [Int] {
        var swipe = ChartSwipe()
        return scrolls.map { if case .bars(let count) = swipe.take($0, pointsPerBar: pointsPerBar) { count } else { 0 } }
    }

    private func gesture(_ deltas: [(Double, Double)], momentum: [Double] = []) -> [ChartScroll] {
        [ChartScroll(deltaX: 0, deltaY: 0, part: .begins)]
            + deltas.map { ChartScroll(deltaX: $0.0, deltaY: $0.1, part: .goesOn) }
            + [ChartScroll(deltaX: 0, deltaY: 0, part: .ends)]
            + momentum.map { ChartScroll(deltaX: $0, deltaY: 0, part: .momentum) }
    }

    @Test("Forty events of one point go as far as one of forty, with and without a gesture")
    func slowAndQuick() {
        let slow = Array(repeating: ChartScroll(deltaX: 1, deltaY: 0), count: 40)
        #expect(bars(slow).reduce(0, +) == 9)
        #expect(bars([ChartScroll(deltaX: 40, deltaY: 0)]) == [9])
        #expect(bars(gesture(Array(repeating: (1, 0), count: 40))).reduce(0, +) == 9)
        #expect(bars(gesture([(40, 0)])).reduce(0, +) == 9)
        // Fractions of a point add up to whole candles too.
        #expect(bars(Array(repeating: ChartScroll(deltaX: -0.1, deltaY: 0), count: 420)).reduce(0, +) == -10)
    }

    @Test("Turned round, the rest is forgotten: to and fro ends where it began")
    func toAndFro() {
        let there = Array(repeating: ChartScroll(deltaX: 1, deltaY: 0), count: 20)
        let back = Array(repeating: ChartScroll(deltaX: -1, deltaY: 0), count: 20)
        #expect(bars(there + back).reduce(0, +) == 0)
        #expect(bars(there).reduce(0, +) == 4)
    }

    @Test("The momentum goes on with the rest of the fingers, and the next gesture begins without it")
    func momentum() {
        #expect(bars(gesture([(3, 0)], momentum: [3, 3])).reduce(0, +) == 2)
        #expect(bars(gesture([(3, 0)]) + gesture([(3, 0)])).reduce(0, +) == 0)
    }

    @Test("A finger that does not go straight does not zoom on its way, and one that goes up does not move the chart")
    func axis() {
        var swipe = ChartSwipe()
        var zooms = 0, moved = 0
        for scroll in gesture([(1, 1), (1, 0), (2, 1), (1, 2), (3, 0), (1, 1)]) {
            switch swipe.take(scroll, pointsPerBar: 4.2) {
            case .zoom: zooms += 1
            case .bars(let count): moved += count
            case .none: break
            }
        }
        #expect(zooms == 0 && moved == 2)
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: 0, part: .begins), pointsPerBar: 4.2) == .none)
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: 3, part: .goesOn), pointsPerBar: 4.2) == .zoom(3))
        #expect(swipe.take(ChartScroll(deltaX: 5, deltaY: 1, part: .goesOn), pointsPerBar: 4.2) == .zoom(1))
    }

    @Test("A wheel with steps moves at least one candle a step")
    func wheel() {
        #expect(bars([ChartScroll(deltaX: 0.1, deltaY: 0, countsPoints: false)]) == [1])
        #expect(bars([ChartScroll(deltaX: -1, deltaY: 0, countsPoints: false)], pointsPerBar: 30) == [-1])
        #expect(bars([ChartScroll(deltaX: 1, deltaY: 0, countsPoints: false)], pointsPerBar: 5) == [2])
    }
}
