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
        var (x, y) = (Double(event.scrollingDeltaX), Double(event.scrollingDeltaY))
        // Shift turns the wheel sideways. macOS does that itself for most devices, and not for all.
        if x == 0, event.modifierFlags.contains(.shift) { (x, y) = (y, 0) }
        self.init(deltaX: x, deltaY: y, part: part, countsPoints: event.hasPreciseScrollingDeltas)
    }

    /// The points of one notch of a wheel that does not count points itself. However slowly it is turned, a notch is a whole one.
    static let pointsPerNotch = 40.0

    var isOver: Bool { part == .momentumEnds }

    /// The same turn in points.
    func inPoints() -> (x: Double, y: Double) {
        guard !countsPoints else { return (deltaX, deltaY) }
        func points(_ delta: Double) -> Double { delta == 0 ? 0 : (delta < 0 ? -1 : 1) * max(1, abs(delta)) * Self.pointsPerNotch }
        return (points(deltaX), points(deltaY))
    }
}

/// Tells whether a gesture goes sideways or up and down, and keeps to it until the fingers and their momentum are gone.
struct ChartSwipe {
    enum Move: Equatable {
        case none
        /// Points to the right.
        case sideways(Double)
        /// Points up.
        case upAndDown(Double)
    }

    private enum Axis { case sideways, upAndDown }

    /// Points a gesture goes before it counts as sideways or as up and down; a slow finger does not go straight.
    private static let decision = 2.0

    private var axis: Axis?
    private var undecided = (x: 0.0, y: 0.0)

    mutating func take(_ scroll: ChartScroll) -> Move {
        var (x, y) = scroll.inPoints()
        switch scroll.part {
        case .single:
            self = ChartSwipe()
            if abs(x) > abs(y) { return .sideways(x) }
            return y == 0 ? .none : .upAndDown(y)
        case .begins:
            self = ChartSwipe()
        case .goesOn, .ends, .momentum, .momentumEnds:
            break
        }
        // The momentum that may follow belongs to the gesture; the next one begins anew.
        defer { if scroll.isOver { self = ChartSwipe() } }
        if axis == nil {
            undecided = (undecided.x + x, undecided.y + y)
            (x, y) = undecided
            guard max(abs(x), abs(y)) >= Self.decision, abs(x) != abs(y) else { return .none }
            axis = abs(x) > abs(y) ? .sideways : .upAndDown
            undecided = (0, 0)
        }
        switch axis {
        case .sideways: return x == 0 ? .none : .sideways(x)
        case .upAndDown: return y == 0 ? .none : .upAndDown(y)
        case nil: return .none
        }
    }
}
