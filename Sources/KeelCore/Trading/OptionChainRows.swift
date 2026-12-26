import KeelDomain

/// Raw numeric candidate for the widest formatted figure in a column (`A159` R3): stores the number and its exact
/// formatted character count so text is only formatted and measured in Menlo when character count actually grows.
public struct OptionChainFigureCandidate: Sendable, Hashable {
    public let value: Double
    public let decimals: Int
    public let characterCount: Int

    public init(value: Double, decimals: Int) {
        self.value = value
        self.decimals = decimals
        self.characterCount = Self.characterCount(of: value, decimals: decimals)
    }

    public init(value: Double, decimals: Int, characterCount: Int) {
        self.value = value
        self.decimals = decimals
        self.characterCount = characterCount
    }

    public func formatted() -> String {
        KeelFormat.decimal(value, decimals: decimals)
    }

    /// Character count of `KeelFormat.decimal(value, decimals: decimals)` computed purely from `value` without allocating a `String`.
    public static func characterCount(of value: Double, decimals: Int) -> Int {
        guard value.isFinite else { return 1 }
        let d = max(0, min(6, decimals))
        let scale: Double = switch d {
        case 0: 1
        case 1: 10
        case 2: 100
        case 3: 1_000
        case 4: 10_000
        case 5: 100_000
        default: 1_000_000
        }
        let mag = abs(value)
        let product = mag * scale
        // Match `KeelFormat.roundedDigits` decimal rounding when binary64 sits just below a `.5` midpoint (e.g. `9.995`).
        let scaled = (product + max(1e-12, product * 1e-12)).rounded(.toNearestOrAwayFromZero)
        if scaled == 0 {
            return 1 + (d > 0 ? 1 + d : 0)
        }
        let whole = (scaled / scale).rounded(.down)
        var intDigits = 1
        var threshold = 10.0
        while whole >= threshold && intDigits < 15 {
            intDigits += 1
            threshold *= 10.0
        }
        let commas = (intDigits - 1) / 3
        let sign = value < 0 ? 1 : 0
        let frac = d > 0 ? (1 + d) : 0
        return sign + intDigits + commas + frac
    }
}

/// Widest raw numeric bounds across all rows of an option chain (`A159` R3), derived from raw quote numbers without
/// materializing any `OptionStrikeRow`.
public struct OptionChainFigureBounds: Sendable, Hashable {
    public let price: OptionChainFigureCandidate?
    public let strike: OptionChainFigureCandidate?
    public let spotText: String
    /// Bitmask of shown price columns (`1 = bid`, `2 = ask`, `4 = last`, `8 = mark`).
    public let priceColumnMask: UInt8

    public static let empty = OptionChainFigureBounds(price: nil, strike: nil, spotText: "", priceColumnMask: 0)

    public init(
        price: OptionChainFigureCandidate?,
        strike: OptionChainFigureCandidate?,
        spotText: String,
        priceColumnMask: UInt8
    ) {
        self.price = price
        self.strike = strike
        self.spotText = spotText
        self.priceColumnMask = priceColumnMask
    }

    /// Inline zero-allocation tracker keeping one widest positive and one widest negative candidate per decimal count (`0...4`).
    public struct PriceTracker: Sendable {
        private var pos0 = -1.0, pos1 = -1.0, pos2 = -1.0, pos3 = -1.0, pos4 = -1.0
        private var neg0 = -1.0, neg1 = -1.0, neg2 = -1.0, neg3 = -1.0, neg4 = -1.0

        public init() {}

        @inline(__always)
        public mutating func consider(_ value: Double?, decimals: Int = 2) {
            guard let value, value.isFinite else { return }
            let d = min(4, max(0, decimals))
            let mag = abs(value)
            if value < 0 {
                switch d {
                case 0: if mag > neg0 { neg0 = mag }
                case 1: if mag > neg1 { neg1 = mag }
                case 2: if mag > neg2 { neg2 = mag }
                case 3: if mag > neg3 { neg3 = mag }
                default: if mag > neg4 { neg4 = mag }
                }
            } else {
                switch d {
                case 0: if mag > pos0 { pos0 = mag }
                case 1: if mag > pos1 { pos1 = mag }
                case 2: if mag > pos2 { pos2 = mag }
                case 3: if mag > pos3 { pos3 = mag }
                default: if mag > pos4 { pos4 = mag }
                }
            }
        }

        public func best() -> OptionChainFigureCandidate? {
            var winner: OptionChainFigureCandidate?
            func check(_ mag: Double, negative: Bool, decimals: Int) {
                guard mag >= 0 else { return }
                let val = negative ? -mag : mag
                let cand = OptionChainFigureCandidate(value: val, decimals: decimals)
                if let current = winner {
                    if cand.characterCount > current.characterCount
                        || (cand.characterCount == current.characterCount && abs(cand.value) > abs(current.value)) {
                        winner = cand
                    }
                } else {
                    winner = cand
                }
            }
            check(pos0, negative: false, decimals: 0)
            check(pos1, negative: false, decimals: 1)
            check(pos2, negative: false, decimals: 2)
            check(pos3, negative: false, decimals: 3)
            check(pos4, negative: false, decimals: 4)
            check(neg0, negative: true, decimals: 0)
            check(neg1, negative: true, decimals: 1)
            check(neg2, negative: true, decimals: 2)
            check(neg3, negative: true, decimals: 3)
            check(neg4, negative: true, decimals: 4)
            return winner
        }
    }

    public static func priceColumnMask(for columns: [OptionChainColumn]) -> UInt8 {
        var mask: UInt8 = 0
        for col in columns {
            switch col {
            case .bid: mask |= 1
            case .ask: mask |= 2
            case .last: mask |= 4
            case .mark: mask |= 8
            default: break
            }
        }
        return mask
    }

    /// Finds the widest price candidate across all `rows` for the shown price columns, keeping one candidate per decimal count.
    public static func widestPrice(
        in rows: [OptionChainRow],
        columns: [OptionChainColumn],
        decimalsForPrice: ((Double) -> Int)? = nil
    ) -> OptionChainFigureCandidate? {
        let mask = priceColumnMask(for: columns)
        guard mask != 0 else { return nil }
        let hasBid = (mask & 1) != 0
        let hasAsk = (mask & 2) != 0
        let hasLast = (mask & 4) != 0
        let hasMark = (mask & 8) != 0
        var tracker = PriceTracker()
        if let decimalsForPrice {
            for row in rows {
                if hasBid {
                    if let v = row.call.bid { tracker.consider(v, decimals: decimalsForPrice(v)) }
                    if let v = row.put.bid { tracker.consider(v, decimals: decimalsForPrice(v)) }
                }
                if hasAsk {
                    if let v = row.call.ask { tracker.consider(v, decimals: decimalsForPrice(v)) }
                    if let v = row.put.ask { tracker.consider(v, decimals: decimalsForPrice(v)) }
                }
                if hasLast {
                    if let v = row.call.last { tracker.consider(v, decimals: decimalsForPrice(v)) }
                    if let v = row.put.last { tracker.consider(v, decimals: decimalsForPrice(v)) }
                }
                if hasMark {
                    if let v = row.call.mark { tracker.consider(v, decimals: decimalsForPrice(v)) }
                    if let v = row.put.mark { tracker.consider(v, decimals: decimalsForPrice(v)) }
                }
            }
        } else {
            for row in rows {
                if hasBid {
                    tracker.consider(row.call.bid)
                    tracker.consider(row.put.bid)
                }
                if hasAsk {
                    tracker.consider(row.call.ask)
                    tracker.consider(row.put.ask)
                }
                if hasLast {
                    tracker.consider(row.call.last)
                    tracker.consider(row.put.last)
                }
                if hasMark {
                    tracker.consider(row.call.mark)
                    tracker.consider(row.put.mark)
                }
            }
        }
        return tracker.best()
    }
}

/// Raw snapshot enabling `OptionChainRows` to detect changed rows without calling `strikeRow` (`A159` R3).
struct OptionChainRowsDiffSnapshot: Sendable {
    struct Shared: Sendable, Equatable {
        let symbol: String
        let language: SupportedLanguage
        let nowDay: TradeDate
        let expiry: OptionExpirationSpec
        let columns: [OptionChainColumn]
        let legs: [String: Int]
        let held: [String: Int]
        let working: Set<String>
        let firstInside: Int?
        let lastInside: Int?
        let decimals: Int
        let day: String
    }

    let shared: Shared
    let atmIndex: Int
    let cursor: OptionChainCursor?
    let rawRows: [OptionChainRow]
}

/// The rows of an option chain: every strike of the expiry and, among them, the line of the current price.
///
/// A busy expiry has hundreds of strikes and a page shows thirty, and with every quote all of them are new. So a row is worked out
/// when somebody looks at it, never before.
public struct OptionChainRows: RandomAccessCollection, Sendable {
    /// Changed rows relative to an earlier snapshot of the same chain, computed without materializing unseen rows (`A159` R3).
    public enum RowChanges: Sendable, Equatable {
        case all
        case indices([Int])
    }

    /// The strikes from the lowest to the highest.
    public let strikes: [Double]
    /// Where the line of the current price stands. Nil without a chain.
    public let spotIndex: Int?
    private let spot: OptionSpotRow?
    /// The row the page opens at where there is no line of the current price.
    public let openingIndex: Int?
    /// Widest raw numeric bounds across all rows (`nil` when constructed without raw quote metadata).
    public let figureBounds: OptionChainFigureBounds?
    private let diffSnapshot: OptionChainRowsDiffSnapshot?
    private let strikeRow: @Sendable (Int) -> OptionStrikeRow

    /// Formatted spot price text when present (`""` otherwise), read directly without materializing any strike row.
    public var spotPriceText: String { spot?.priceText ?? "" }

    /// `spotPlace` is the number of strikes below the line of the current price.
    init(
        strikes: [Double],
        spotPlace: Int?,
        spot: OptionSpotRow?,
        openingPlace: Int? = nil,
        figureBounds: OptionChainFigureBounds? = nil,
        diffSnapshot: OptionChainRowsDiffSnapshot? = nil,
        strikeRow: @escaping @Sendable (Int) -> OptionStrikeRow
    ) {
        self.strikes = strikes
        self.spotIndex = spotPlace
        self.spot = spot
        self.openingIndex = openingPlace
        self.figureBounds = figureBounds
        self.diffSnapshot = diffSnapshot
        self.strikeRow = strikeRow
    }

    /// No chain, no rows.
    public init() {
        strikes = []
        spotIndex = nil
        spot = nil
        openingIndex = nil
        figureBounds = nil
        diffSnapshot = nil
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

    /// Determines which row indices changed from `old` using raw `OptionChainRow` values without invoking `strikeRow`.
    /// Returns `nil` when either value was built without a raw snapshot (callers may fall back to element comparison).
    public func rowChanges(from old: OptionChainRows) -> RowChanges? {
        guard let snap = diffSnapshot, let oldSnap = old.diffSnapshot,
              snap.rawRows.count == oldSnap.rawRows.count else {
            return nil
        }
        guard snap.shared == oldSnap.shared else {
            return .all
        }
        let cursorChanged = snap.cursor != oldSnap.cursor
        let atmChanged = snap.atmIndex != oldSnap.atmIndex
        var changed: [Int] = []
        for i in 0..<count {
            if i == spotIndex {
                if spot != old.spot { changed.append(i) }
                continue
            }
            let p = place(of: i)
            if snap.rawRows[p] != oldSnap.rawRows[p]
                || (atmChanged && (p == snap.atmIndex || p == oldSnap.atmIndex))
                || (cursorChanged && (strikes[p] == snap.cursor?.strike || strikes[p] == oldSnap.cursor?.strike)) {
                changed.append(i)
            }
        }
        return .indices(changed)
    }

    /// Returns a copy that notifies `onBuild` whenever `strikeRow` materializes a strike index (zero cost when unused).
    public func observingRowBuilds(_ onBuild: @escaping @Sendable (Int) -> Void) -> OptionChainRows {
        let base = strikeRow
        return OptionChainRows(
            strikes: strikes,
            spotPlace: spotIndex,
            spot: spot,
            openingPlace: openingIndex,
            figureBounds: figureBounds,
            diffSnapshot: diffSnapshot
        ) { index in
            onBuild(index)
            return base(index)
        }
    }
}
