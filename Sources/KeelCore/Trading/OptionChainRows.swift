import KeelDomain

/// The rows of an option chain: every strike of the expiry and, among them, the line of the current price.
///
/// A busy expiry has hundreds of strikes and a page shows thirty, and with every quote all of them are new. So a row is worked out
/// when somebody looks at it, never before.
public struct OptionChainRows: RandomAccessCollection, Sendable {
    /// The strikes from the lowest to the highest.
    public let strikes: [Double]
    /// Where the line of the current price stands. Nil without a chain.
    public let spotIndex: Int?
    private let spot: OptionSpotRow?
    /// The row the page opens at where there is no line of the current price.
    public let openingIndex: Int?
    private let strikeRow: @Sendable (Int) -> OptionStrikeRow

    /// `spotPlace` is the number of strikes below the line of the current price.
    init(
        strikes: [Double],
        spotPlace: Int?,
        spot: OptionSpotRow?,
        openingPlace: Int? = nil,
        strikeRow: @escaping @Sendable (Int) -> OptionStrikeRow
    ) {
        self.strikes = strikes
        self.spotIndex = spotPlace
        self.spot = spot
        self.openingIndex = openingPlace
        self.strikeRow = strikeRow
    }

    /// No chain, no rows.
    public init() {
        strikes = []
        spotIndex = nil
        spot = nil
        openingIndex = nil
        strikeRow = { _ in
            OptionStrikeRow(
                id: 0, strikeText: "", tags: [], isAtTheMoney: false, isInsideExpectedMove: false, isFirstInside: false,
                isLastInside: false, help: nil, calls: [], puts: []
            )
        }
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { strikes.count + (spot == nil ? 0 : 1) }

    public subscript(position: Int) -> OptionChainRowItem {
        if let spot, position == spotIndex { return .spot(spot) }
        return .strike(strikeRow(place(of: position)))
    }

    private func place(of index: Int) -> Int { index > (spotIndex ?? .max) ? index - 1 : index }

    /// The strike of a row, nil for the line of the current price.
    public func strike(at index: Int) -> Double? {
        index == spotIndex ? nil : strikes[place(of: index)]
    }

    /// The row of a strike, nil when the expiry does not have it. An adjusted contract stands right beside the standard one, under a
    /// name of its own (`OptionChainRow.place`): the exact name goes first.
    public func index(ofStrike strike: Double) -> Int? {
        guard let place = strikes.firstIndex(of: strike) ?? strikes.firstIndex(where: { abs($0 - strike) < 1e-6 }) else { return nil }
        return place >= (spotIndex ?? .max) ? place + 1 : place
    }
}
