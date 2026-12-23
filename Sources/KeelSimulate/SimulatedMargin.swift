import KeelDomain

/// What a position holds back in the simulated account, or what a trade changes about it.
struct SimulatedMargin: Sendable, Equatable {
    var initial = 0.0
    var maintenance = 0.0

    init(initial: Double = 0, maintenance: Double = 0) {
        self.initial = initial
        self.maintenance = maintenance
    }

    /// What is opened asks for four fifths of its initial margin as long as it is held.
    init(opening initial: Double) {
        self.init(initial: initial, maintenance: initial * 0.8)
    }

    var rounded: (Double, Double) { (KDMath.r2(initial), KDMath.r2(maintenance)) }

    static func + (one: Self, other: Self) -> Self {
        Self(initial: one.initial + other.initial, maintenance: one.maintenance + other.maintenance)
    }

    static func - (one: Self, other: Self) -> Self {
        Self(initial: one.initial - other.initial, maintenance: one.maintenance - other.maintenance)
    }

    static func * (margin: Self, factor: Double) -> Self {
        Self(initial: margin.initial * factor, maintenance: margin.maintenance * factor)
    }
}
