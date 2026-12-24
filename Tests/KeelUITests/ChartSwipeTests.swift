import AppKit
import Testing
@testable import KeelDomain
@testable import KeelUI

/// `PLAN.md` `G07` and `A119`: every point counts, and a gesture keeps to the way it began.
@Suite("Chart swipe")
struct ChartSwipeTests {
    private func sideways(_ scrolls: [ChartScroll]) -> Double {
        var swipe = ChartSwipe()
        return scrolls.reduce(0) { sum, scroll in if case .sideways(let points) = swipe.take(scroll) { sum + points } else { sum } }
    }

    private func gesture(_ deltas: [(Double, Double)], momentum: [Double] = []) -> [ChartScroll] {
        [ChartScroll(deltaX: 0, deltaY: 0, part: .begins)]
            + deltas.map { ChartScroll(deltaX: $0.0, deltaY: $0.1, part: .goesOn) }
            + [ChartScroll(deltaX: 0, deltaY: 0, part: .ends)]
            + momentum.map { ChartScroll(deltaX: $0, deltaY: 0, part: .momentum) }
    }

    @Test("Forty events of one point go as far as one of forty, with and without a gesture")
    func slowAndQuick() {
        #expect(sideways(Array(repeating: ChartScroll(deltaX: 1, deltaY: 0), count: 40)) == 40)
        #expect(sideways([ChartScroll(deltaX: 40, deltaY: 0)]) == 40)
        #expect(sideways(gesture(Array(repeating: (1, 0), count: 40))) == 40)
        #expect(sideways(gesture([(40, 0)])) == 40)
        // Fractions of a point add up too.
        #expect(abs(sideways(Array(repeating: ChartScroll(deltaX: -0.1, deltaY: 0), count: 420)) + 42) < 1e-9)
    }

    @Test("Turned round: to and fro ends where it began")
    func toAndFro() {
        let there = Array(repeating: ChartScroll(deltaX: 1, deltaY: 0), count: 20)
        let back = Array(repeating: ChartScroll(deltaX: -1, deltaY: 0), count: 20)
        #expect(sideways(there + back) == 0)
        #expect(sideways(there) == 20)
    }

    @Test("The momentum goes on, and the next gesture begins without what the last one had not decided")
    func momentum() {
        #expect(sideways(gesture([(3, 0)], momentum: [3, 3])) == 9)
        #expect(sideways(gesture([(1, 0)]) + gesture([(1, 0)])) == 0)
    }

    @Test("A finger that does not go straight does not zoom on its way, and one that goes up does not move the chart")
    func axis() {
        var swipe = ChartSwipe()
        var zooms = 0, moved = 0.0
        for scroll in gesture([(1, 1), (1, 0), (2, 1), (1, 2), (3, 0), (1, 1)]) {
            switch swipe.take(scroll) {
            case .upAndDown: zooms += 1
            case .sideways(let points): moved += points
            case .none: break
            }
        }
        #expect(zooms == 0 && moved == 9)
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: 0, part: .begins)) == .none)
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: 3, part: .goesOn)) == .upAndDown(3))
        #expect(swipe.take(ChartScroll(deltaX: 5, deltaY: 1, part: .goesOn)) == .upAndDown(1))
    }

    @Test("A notch of a wheel that counts no points is forty of them, however slowly it is turned")
    func wheel() {
        var swipe = ChartSwipe()
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: 0.1, countsPoints: false)) == .upAndDown(40))
        #expect(swipe.take(ChartScroll(deltaX: 0, deltaY: -1, countsPoints: false)) == .upAndDown(-40))
        #expect(swipe.take(ChartScroll(deltaX: -2, deltaY: 0, countsPoints: false)) == .sideways(-80))
    }
}
