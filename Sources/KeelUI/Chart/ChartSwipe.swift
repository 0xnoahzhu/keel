import AppKit

/// One turn of the wheel or one step of a swipe, as `NSEvent` tells of it (`PLAN.md` `G07`).
struct ChartScroll {
    enum Part {
        /// A device that says nothing about gestures.
        case single
        case begins, goesOn, ends
        /// It rolls on after the fingers have left.
        case momentum, momentumEnds
    }

    var deltaX: Double
    var deltaY: Double
    var part = Part.single
    /// A trackpad counts points, a wheel its steps.
    var countsPoints = true

    init(deltaX: Double, deltaY: Double, part: Part = .single, countsPoints: Bool = true) {
        self.deltaX = deltaX.isFinite ? deltaX : 0
        self.deltaY = deltaY.isFinite ? deltaY : 0
        self.part = part
        self.countsPoints = countsPoints
    }

    @MainActor
    init(_ event: NSEvent) {
        let part: Part
        if !event.momentumPhase.isEmpty {
            part = event.momentumPhase.isDisjoint(with: [.ended, .cancelled]) ? .momentum : .momentumEnds
        } else if event.phase.isEmpty {
            part = .single
        } else if !event.phase.isDisjoint(with: [.began, .mayBegin]) {
            part = .begins
        } else {
            part = event.phase.isDisjoint(with: [.ended, .cancelled]) ? .goesOn : .ends
        }
        self.init(
            deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY), part: part,
            countsPoints: event.hasPreciseScrollingDeltas
        )
    }
}

/// Adds up a swipe, so that a slow one moves the chart as far as a quick one of the same length.
struct ChartSwipe {
    enum Move: Equatable {
        case none
        /// Whole candles, to the right.
        case bars(Int)
        /// Points up and down.
        case zoom(Double)
    }

    private enum Axis { case sideways, upAndDown }

    /// Points a gesture goes before it counts as sideways or as up and down; a slow finger does not go straight.
    private static let decision = 2.0
    /// The points of a line, as macOS counts them for a wheel.
    private static let pointsPerWheelStep = 10.0

    private var axis: Axis?
    private var undecided = (x: 0.0, y: 0.0)
    /// The part of a candle that has not moved the chart yet.
    private var rest = 0.0

    mutating func take(_ scroll: ChartScroll, pointsPerBar: Double) -> Move {
        switch scroll.part {
        case .single:
            axis = nil
            undecided = (0, 0)
            if !scroll.countsPoints { rest = 0 }
            if abs(scroll.deltaX) > abs(scroll.deltaY) {
                return scroll.countsPoints ? sideways(scroll.deltaX, pointsPerBar) : wheelSteps(scroll.deltaX, pointsPerBar)
            }
            guard abs(scroll.deltaY) > 0.1 else { return .none }
            rest = 0
            return .zoom(scroll.deltaY)
        case .begins:
            self = ChartSwipe()
        case .goesOn, .ends, .momentum, .momentumEnds:
            break
        }
        // What is left when the fingers leave belongs to the momentum that may follow; the next gesture begins anew.
        defer { if scroll.part == .momentumEnds { self = ChartSwipe() } }
        var (x, y) = (scroll.deltaX, scroll.deltaY)
        if axis == nil {
            undecided = (undecided.x + x, undecided.y + y)
            (x, y) = undecided
            guard max(abs(x), abs(y)) >= Self.decision, abs(x) != abs(y) else { return .none }
            axis = abs(x) > abs(y) ? .sideways : .upAndDown
            undecided = (0, 0)
        }
        switch axis {
        case .sideways: return sideways(x, pointsPerBar)
        case .upAndDown: return abs(y) > 0.1 ? .zoom(y) : .none
        case nil: return .none
        }
    }

    private mutating func sideways(_ points: Double, _ pointsPerBar: Double) -> Move {
        guard points != 0 else { return .none }
        // Turned round: the finger starts from where the chart stands.
        if rest * points < 0 { rest = 0 }
        rest += points
        // Forty times a tenth is a little less than four.
        let bars = Int((rest / pointsPerBar + (rest > 0 ? 1e-6 : -1e-6)).rounded(.towardZero))
        rest -= Double(bars) * pointsPerBar
        return bars == 0 ? .none : .bars(bars)
    }

    private func wheelSteps(_ steps: Double, _ pointsPerBar: Double) -> Move {
        guard steps != 0 else { return .none }
        let bars = max(1, Int((abs(steps) * Self.pointsPerWheelStep / pointsPerBar).rounded()))
        return .bars(steps > 0 ? bars : -bars)
    }
}
